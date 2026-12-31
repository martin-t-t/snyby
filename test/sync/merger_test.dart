import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/sync/change_codec.dart';
import 'package:snyby/player/loudness.dart';
import 'package:snyby/sync/merger.dart';

/// One simulated device: its own DB, clock, repository and merger.
class Device {
  Device(this.id, this.now) {
    db = AppDatabase.memory();
    clock = HlcClock(id, nowMillis: () => now);
    repo = LibraryRepository(db, clock, deviceId: id, nowMillis: () => now);
    merger = Merger(db, clock);
  }

  final String id;
  int now;
  late final AppDatabase db;
  late final HlcClock clock;
  late final LibraryRepository repo;
  late final Merger merger;
  final _watermarks = <String, int>{};

  Future<List<ChangeRow>> changesAfter(int seq) async {
    final rows = await db.select(db.changes).get();
    return [
      for (final c in rows..sort((a, b) => a.seq.compareTo(b.seq)))
        if (c.seq > seq) ChangeRow.fromChange(c),
    ];
  }

  /// Pulls what [from] has that this device has not seen yet, through the
  /// wire codec, as the peer client will.
  Future<MergeResult> pull(Device from,
      {bool Function(ChangeRow r)? only}) async {
    final rows = await from.changesAfter(_watermarks[from.id] ?? 0);
    final picked = only == null ? rows : rows.where(only).toList();
    final page = ChangeCodec.decodePage(
        ChangeCodec.encodePage(picked, nextAfter: 0, more: false),
        nowMillis: now);
    expect(page.rejected, isEmpty, reason: '${page.rejected}');
    if (only == null && rows.isNotEmpty) _watermarks[from.id] = rows.last.seq;
    return merger.apply(page.changes, fromPeer: from.id);
  }

  Future<Track> track(String id) async => (await repo.trackById(id))!;

  Future<Change> changeFor(String entity, String id) async =>
      (await db.select(db.changes).get())
          .singleWhere((c) => c.entity == entity && c.entityId == id);
}

NewTrack _sample([String hash = '']) => NewTrack(
    contentHash: hash.isEmpty ? 'a' * 64 : hash,
    title: 'Song',
    artist: 'Art',
    album: 'Alb',
    fileExt: 'mp3',
    fileSize: 10,
    durationMs: 1000);

void main() {
  late Device a;
  late Device b;
  late Device c;

  setUp(() {
    a = Device('dev-a', 1000);
    b = Device('dev-b', 1000);
    c = Device('dev-c', 1000);
  });
  tearDown(() async {
    await a.db.close();
    await b.db.close();
    await c.db.close();
  });

  test('a track created on A arrives identical on B, relayable from B',
      () async {
    final t = await a.repo.createTrack(_sample());
    await b.repo.createPlaylist('B first'); // B's own seq 1 is taken
    final r = await b.pull(a);
    expect(r.applied, 1);
    expect((await b.track(t.id)).toJson(), t.toJson());
    final change = await b.changeFor('tracks', t.id);
    final fromA = await a.changeFor('tracks', t.id);
    expect(change.seq, isNot(fromA.seq));
    expect(change.hlc, fromA.hlc);
    expect(change.originDevice, 'dev-a');
  });

  test('concurrent tag edits: the newer wins on both sides, any order',
      () async {
    final t = await a.repo.createTrack(_sample());
    await b.pull(a);
    a.now = 2000;
    await a.repo.updateTrackTags(t.id, title: 'From A');
    b.now = 3000;
    await b.repo.updateTrackTags(t.id, title: 'From B', genre: 'Jazz');
    await b.pull(a); // older edit arrives second on B: ignored
    await a.pull(b);
    for (final d in [a, b]) {
      final row = await d.track(t.id);
      expect(row.title, 'From B', reason: d.id);
      expect(row.genre, 'Jazz', reason: d.id);
    }
  });

  test('groups are independent; a null incoming group HLC loses', () async {
    final t = await a.repo.createTrack(_sample());
    await b.pull(a);
    // A's MusicBrainz lookup (M3) stamps only the mb group.
    final aRow = (await a.changesAfter(0)).single;
    final mb = ChangeRow(
      seq: 99,
      entity: 'tracks',
      entityId: t.id,
      hlc: Hlc(1500, 0, 'dev-a').toString(),
      originDevice: 'dev-a',
      payload: {
        ...aRow.payload,
        'mbHlc': Hlc(1500, 0, 'dev-a').toString(),
        'mbRecordingId': 'mb-1',
      },
    );
    b.now = 3000;
    await b.repo.updateTrackTags(t.id, title: 'Edited on B');
    await b.merger.apply([mb], fromPeer: 'dev-a');
    var row = await b.track(t.id);
    expect(row.title, 'Edited on B'); // older tags in the mb change ignored
    expect(row.mbRecordingId, 'mb-1');

    // A row without any mb stamp does not erase B's mb group.
    await b.merger.apply([aRow], fromPeer: 'dev-a');
    row = await b.track(t.id);
    expect(row.mbRecordingId, 'mb-1');
  });

  test('merging the same change twice writes nothing the second time',
      () async {
    final t = await a.repo.createTrack(_sample());
    final rows = await a.changesAfter(0);
    expect((await b.merger.apply(rows, fromPeer: 'dev-a')).applied, 1);
    final before = await b.changeFor('tracks', t.id);
    final again = await b.merger.apply(rows, fromPeer: 'dev-a');
    expect(again.applied, 0);
    expect(again.unchanged, 1);
    expect((await b.changeFor('tracks', t.id)).seq, before.seq);
    // And it does not bounce back: A pulling B's relay changes nothing.
    final seqOnA = (await a.changeFor('tracks', t.id)).seq;
    expect((await a.pull(b)).applied, 0);
    expect((await a.changeFor('tracks', t.id)).seq, seqOnA);
  });

  test('transitive A → B → C keeps A as origin', () async {
    final t = await a.repo.createTrack(_sample());
    a.now = 2000;
    await a.repo.updateTrackTags(t.id, title: 'Final');
    await b.pull(a);
    await c.pull(b);
    expect((await c.track(t.id)).title, 'Final');
    expect((await c.changeFor('tracks', t.id)).originDevice, 'dev-a');
  });

  test('a newer tombstone deletes, an older one does not', () async {
    final t = await a.repo.createTrack(_sample());
    await b.pull(a);
    a.now = 2000;
    await a.repo.deleteTrack(t.id);
    final r = await b.pull(a);
    expect(r.tombstones, 1);
    expect((await b.track(t.id)).deleted, isTrue);

    // An old tombstone (stamped before the creation) loses.
    final t2 = await a.repo.createTrack(_sample('b' * 64));
    await b.pull(a);
    final live = (await a.changesAfter(0)).firstWhere((x) => x.entityId == t2.id);
    final stale = Hlc(500, 0, 'dev-c').toString();
    final oldTombstone = ChangeRow(
        seq: 1,
        entity: 'tracks',
        entityId: t2.id,
        hlc: live.hlc,
        originDevice: 'dev-c',
        payload: {...live.payload, 'deleted': true, 'hlc': stale});
    final r2 = await b.merger.apply([oldTombstone], fromPeer: 'dev-c');
    expect(r2.tombstones, 0);
    expect((await b.track(t2.id)).deleted, isFalse);
  });

  test('a newer file rewrite does not bring a deleted song back (any order)',
      () async {
    for (final deleteFirst in [true, false]) {
      final hash = deleteFirst ? 'c' * 64 : 'd' * 64;
      final t = await a.repo.createTrack(_sample(hash));
      await b.pull(a);
      // The iPhone (B) deletes offline; later the PC (A) writes the tags
      // into the file (or upgrades it): a newer core-group change.
      b.now += 1000;
      await b.repo.deleteTrack(t.id);
      a.now += 2000;
      final rewrite = (await a.repo.replaceTrackFile(t.id,
              contentHash: 'e${deleteFirst ? 1 : 2}'.padRight(64, '0'),
              fileExt: 'mp3',
              fileSize: 11))
          .hlc;
      if (deleteFirst) {
        await a.pull(b);
        await b.pull(a);
      } else {
        await b.pull(a);
        await a.pull(b);
      }
      await b.pull(a);
      await a.pull(b);
      for (final d in [a, b]) {
        expect((await d.track(t.id)).deleted, isTrue,
            reason: '${d.id}, deleteFirst: $deleteFirst');
      }
      // Both relay the same deletion, stamped after the rewrite: a device
      // that only compares HLCs (0.5.0) deletes the song too.
      final kept = await a.changeFor('tracks', t.id);
      expect((await b.changeFor('tracks', t.id)).hlc, kept.hlc);
      expect(kept.payload, contains('"deleted":true'));
      expect(kept.hlc.compareTo(rewrite), greaterThan(0));
    }
  });

  test('a stale deletion still loses to a revival after it', () async {
    final t = await a.repo.createTrack(_sample());
    await b.pull(a);
    b.now = 2000;
    await b.repo.deleteTrack(t.id);
    await a.pull(b);
    expect((await a.track(t.id)).deleted, isTrue);
    a.now = 3000;
    await a.repo.createTrack(_sample()); // re-imported on the PC
    a.now = 4000;
    await a.repo.replaceTrackFile(t.id,
        contentHash: 'f' * 64, fileExt: 'mp3', fileSize: 11);
    await b.pull(a);
    await a.pull(b);
    for (final d in [a, b]) {
      expect((await d.track(t.id)).deleted, isFalse, reason: d.id);
      expect((await d.track(t.id)).contentHash, 'f' * 64, reason: d.id);
    }
  });

  test('a revival by a user re-import propagates (D1)', () async {
    final t = await a.repo.createTrack(_sample());
    await b.pull(a);
    a.now = 2000;
    await a.repo.deleteTrack(t.id);
    await b.pull(a);
    a.now = 3000;
    await a.repo.createTrack(_sample()); // user imports the file again
    final r = await b.pull(a);
    expect(r.applied, 1);
    expect(r.tombstones, 0);
    expect((await b.track(t.id)).deleted, isFalse);
  });

  test('play counts are per device and sum everywhere', () async {
    final t = await a.repo.createTrack(_sample());
    await b.pull(a);
    await a.repo.incrementPlayCount(t.id);
    await a.repo.incrementPlayCount(t.id);
    await b.repo.incrementPlayCount(t.id);
    await b.pull(a);
    await a.pull(b);
    expect(await a.repo.playCount(t.id), 3);
    expect(await b.repo.playCount(t.id), 3);
  });

  test('favorite and playback groups merge separately', () async {
    final t = await a.repo.createTrack(_sample());
    await b.pull(a);
    a.now = 2000;
    await a.repo.setFavorite(t.id, true);
    b.now = 3000;
    await b.repo.savePosition(t.id, 42000);
    await b.pull(a);
    await a.pull(b);
    for (final d in [a, b]) {
      final s = (await d.repo.statsFor(t.id))!;
      expect(s.favorite, isTrue, reason: d.id);
      expect(s.positionMs, 42000, reason: d.id);
    }
  });

  test('the clock moves past every accepted HLC', () async {
    a.now = 5000000;
    await a.repo.createTrack(_sample());
    final incoming = (await a.changesAfter(0)).single.hlc;
    await b.pull(a);
    final next = b.clock.send();
    expect(next.compareTo(Hlc.parse(incoming)), greaterThan(0));
  });

  test('the clock also moves past the HLCs inside the payload', () async {
    await a.repo.createTrack(_sample());
    final r = (await a.changesAfter(0)).single;
    // A group stamp later than the row's own HLC (as a relayed row can
    // carry): what is stored and compared is the payload's.
    final group = Hlc(1000 + 3600000, 7, 'dev-a');
    final row = ChangeRow(
        seq: r.seq,
        entity: r.entity,
        entityId: r.entityId,
        hlc: r.hlc,
        originDevice: r.originDevice,
        payload: {...r.payload, 'tagsHlc': group.toString()});
    await b.merger.apply([row], fromPeer: 'dev-a');
    expect(b.clock.send().compareTo(group), greaterThan(0));
  });

  test('a payload HLC from far in the future skips the row', () async {
    final t = await a.repo.createTrack(_sample());
    final r = (await a.changesAfter(0)).single;
    final row = ChangeRow(
        seq: r.seq,
        entity: r.entity,
        entityId: r.entityId,
        hlc: r.hlc,
        originDevice: r.originDevice,
        payload: {
          ...r.payload,
          'tagsHlc':
              Hlc(1000 + kMaxFutureMillis + 60000, 0, 'dev-a').toString(),
        });
    final res = await b.merger.apply([row], fromPeer: 'dev-a');
    expect(res.skipped, 1);
    expect(await b.repo.trackById(t.id), isNull);
  });

  test('a row from far in the future is skipped, not applied', () async {
    a.now = 1000 + kMaxFutureMillis + 60000;
    final t = await a.repo.createTrack(_sample());
    final r = await b.merger.apply(await a.changesAfter(0), fromPeer: 'dev-a');
    expect(r.skipped, 1);
    expect(await b.repo.trackById(t.id), isNull);
  });

  test('playlist items arriving before their track stay hidden until it does',
      () async {
    final t = await a.repo.createTrack(_sample());
    final pl = await a.repo.createPlaylist('Mix');
    await a.repo.addToPlaylist(pl.id, t.id);
    await b.pull(a, only: (r) => r.entity != 'tracks');
    expect(await b.repo.watchPlaylistTracks(pl.id).first, isEmpty);
    await b.pull(a);
    final entries = await b.repo.watchPlaylistTracks(pl.id).first;
    expect(entries.single.track.id, t.id);
  });

  test('trust entries from a peer B does not trust are refused', () async {
    await a.repo
        .trustDevice(deviceId: 'dev-x', certFingerprint: 'f' * 64, name: 'X');
    final r = await b.pull(a);
    expect(r.skipped, 1);
    expect(await b.db.select(b.db.trustedDevices).get(), isEmpty);
  });

  test('how loud a song is syncs apart from its tags', () async {
    final t = await a.repo.createTrack(_sample());
    await b.pull(a);
    a.now = 2000;
    await a.repo.setLoudness({t.id: Loudness(-8, 0, t.contentHash)});
    b.now = 3000;
    await b.repo.updateTrackTags(t.id, title: 'From B');
    await b.pull(a);
    await a.pull(b);
    for (final d in [a, b]) {
      final row = await d.track(t.id);
      expect(row.title, 'From B', reason: d.id);
      expect(row.loudness, '-8.0|0.0|${t.contentHash}', reason: d.id);
    }
    // A row from a device on 0.9.10 or older doesn't erase it.
    final old = ChangeRow.fromChange(await a.changeFor('tracks', t.id));
    await b.merger.apply([
      ChangeRow(
        seq: 99,
        entity: 'tracks',
        entityId: t.id,
        hlc: Hlc(9000, 0, 'dev-c').toString(),
        originDevice: 'dev-c',
        payload: {
          ...old.payload,
          'tagsHlc': Hlc(9000, 0, 'dev-c').toString(),
          'title': 'From an old device',
        }
          ..remove('loudnessHlc')
          ..remove('loudness'),
      )
    ], fromPeer: 'dev-c');
    final row = await b.track(t.id);
    expect(row.title, 'From an old device');
    expect(row.loudness, isNotNull);
  });

  test('playlist cover colours sync apart from the name', () async {
    final pl = await a.repo.createPlaylist('Road trip');
    await b.pull(a);

    // A picks colours while B renames: both changes survive, both sides.
    a.now = 2000;
    await a.repo.setPlaylistCover(pl.id, 7);
    b.now = 2500;
    await b.repo.renamePlaylist(pl.id, 'Road trip 2026');
    await b.pull(a);
    await a.pull(b);
    for (final d in [a, b]) {
      final row = await (d.db.select(d.db.playlists)
            ..where((p) => p.id.equals(pl.id)))
          .getSingle();
      expect(row.name, 'Road trip 2026', reason: d.id);
      expect(row.coverStyle, 7, reason: d.id);
    }

    // A row from a device without cover colours (no coverHlc) keeps them.
    final stripped = ChangeRow(
      seq: 99,
      entity: 'playlists',
      entityId: pl.id,
      hlc: Hlc(9000, 0, 'dev-c').toString(),
      originDevice: 'dev-c',
      payload: {
        ...ChangeRow.fromChange(await a.changeFor('playlists', pl.id)).payload,
        'hlc': Hlc(9000, 0, 'dev-c').toString(),
        'name': 'Renamed on an old device',
      }
        ..remove('coverHlc')
        ..remove('coverStyle'),
    );
    await b.merger.apply([stripped], fromPeer: 'dev-c');
    final row = await (b.db.select(b.db.playlists)
          ..where((p) => p.id.equals(pl.id)))
        .getSingle();
    expect(row.name, 'Renamed on an old device');
    expect(row.coverStyle, 7);
  });
}
