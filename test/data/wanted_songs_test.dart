import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/core/ids.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/db/tables.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/sync/change_codec.dart';
import 'package:snyby/sync/merger.dart';
import 'package:snyby/sync/opt_out.dart';

import 'old_schema.dart';

/// One simulated device (as in merger_test.dart).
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

  Future<MergeResult> pull(Device from) async {
    final rows = [
      for (final c in (await from.db.select(from.db.changes).get())
        ..sort((x, y) => x.seq.compareTo(y.seq)))
        if (c.seq > (_watermarks[from.id] ?? 0)) ChangeRow.fromChange(c),
    ];
    final page = ChangeCodec.decodePage(
        ChangeCodec.encodePage(rows, nextAfter: 0, more: false),
        nowMillis: now);
    expect(page.rejected, isEmpty, reason: '${page.rejected}');
    if (rows.isNotEmpty) _watermarks[from.id] = rows.last.seq;
    return merger.apply(page.changes, fromPeer: from.id);
  }

  Future<List<String>> playable(String playlistId) async =>
      [
        for (final e in await repo.watchPlaylistTracks(playlistId).first)
          e.track.id
      ];
}

const _get = NewWanted(
    sourceKey: 'ytm:abc123',
    title: 'Get Lucky',
    artist: 'Daft Punk',
    album: 'Random Access Memories',
    durationMs: 369000,
    coverUrl: 'https://lh3.googleusercontent.com/cover.jpg');

NewTrack _file(String hash, String title) => NewTrack(
    contentHash: hash * 64,
    title: title,
    artist: 'Daft Punk',
    fileExt: 'opus',
    fileSize: 10);

void main() {
  late Device a;
  late Device b;

  setUp(() {
    a = Device('dev-a', 1000);
    b = Device('dev-b', 1000);
  });
  tearDown(() async {
    await a.db.close();
    await b.db.close();
  });

  group('repository', () {
    test('the same source added twice gives one wanted song', () async {
      final w1 = await a.repo.addWanted(_get);
      final w2 = await a.repo.addWanted(_get);
      expect(w2.id, w1.id);
      expect(w1.id, wantedIdForSource('ytm:abc123'));
      expect(w1.state, WantedState.wanted);
      expect(w1.addedBy, 'dev-a');
      expect(await a.db.select(a.db.wantedSongs).get(), hasLength(1));
      final changes = await a.db.select(a.db.changes).get();
      expect(changes.where((c) => c.entity == 'wanted_songs'), hasLength(1));
    });

    test('a pending item shows in the playlist rows but does not play',
        () async {
      final t = await a.repo.createTrack(_file('a', 'Intro'));
      final pl = await a.repo.createPlaylist('Mix');
      await a.repo.addToPlaylist(pl.id, t.id);
      final w = await a.repo.addWanted(_get);
      final item = await a.repo.addWantedToPlaylist(pl.id, w.id);
      expect(item.wantedId, w.id);
      expect(item.trackId, w.id); // placeholder: M2 peers hide it

      expect(await a.playable(pl.id), [t.id]);
      final rows = await a.repo.watchPlaylistRows(pl.id).first;
      expect(rows, hasLength(2));
      expect(rows[0].track?.id, t.id);
      expect(rows[1].pending, isTrue);
      expect(rows[1].wanted?.title, 'Get Lucky');
      expect(await a.repo.watchPendingWanted().first, hasLength(1));
    });

    test('resolving re-points every waiting item and keeps the order',
        () async {
      final before = await a.repo.createTrack(_file('a', 'Before'));
      final after = await a.repo.createTrack(_file('b', 'After'));
      final mix = await a.repo.createPlaylist('Mix');
      final road = await a.repo.createPlaylist('Road trip');
      final w = await a.repo.addWanted(_get);
      await a.repo.addToPlaylist(mix.id, before.id);
      final pending = await a.repo.addWantedToPlaylist(mix.id, w.id);
      await a.repo.addToPlaylist(mix.id, after.id);
      await a.repo.addWantedToPlaylist(road.id, w.id);

      final song = await a.repo.createTrack(_file('c', 'Get Lucky'));
      await a.repo.resolveWanted(w.id, song.id);

      expect(await a.playable(mix.id), [before.id, song.id, after.id]);
      expect(await a.playable(road.id), [song.id]);
      final items = await a.repo.watchPlaylistTracks(mix.id).first;
      final moved = items[1].item;
      expect(moved.id, pending.id);
      expect(moved.position, pending.position);
      expect(moved.wantedId, isNull);
      final resolved = (await a.repo.wantedById(w.id))!;
      expect(resolved.state, WantedState.resolved);
      expect(resolved.resolvedTrackId, song.id);
      expect(await a.repo.watchPendingWanted().first, isEmpty);
    });

    test('adding a resolved song to a playlist adds its track', () async {
      final w = await a.repo.addWanted(_get);
      final song = await a.repo.createTrack(_file('c', 'Get Lucky'));
      await a.repo.resolveWanted(w.id, song.id);
      final pl = await a.repo.createPlaylist('Mix');
      final item = await a.repo.addWantedToPlaylist(pl.id, w.id);
      expect(item.trackId, song.id);
      expect(item.wantedId, isNull);
    });

    test('a pending item can be removed like any item', () async {
      final pl = await a.repo.createPlaylist('Mix');
      final w = await a.repo.addWanted(_get);
      final item = await a.repo.addWantedToPlaylist(pl.id, w.id);
      await a.repo.removePlaylistItem(item.id);
      expect(await a.repo.watchPlaylistRows(pl.id).first, isEmpty);
      // The song itself is still wanted (it may be in the library only).
      expect((await a.repo.wantedById(w.id))!.deleted, isFalse);
    });

    test('removing a wanted song removes the items waiting for it', () async {
      final t = await a.repo.createTrack(_file('a', 'Intro'));
      final pl = await a.repo.createPlaylist('Mix');
      await a.repo.addToPlaylist(pl.id, t.id);
      final w = await a.repo.addWanted(_get);
      await a.repo.addWantedToPlaylist(pl.id, w.id);
      await a.repo.removeWanted(w.id);
      final rows = await a.repo.watchPlaylistRows(pl.id).first;
      expect(rows.single.track?.id, t.id);
      expect(await a.repo.watchPendingWanted().first, isEmpty);
      // Adding it again revives it.
      final again = await a.repo.addWanted(_get);
      expect(again.deleted, isFalse);
      expect(again.state, WantedState.wanted);
    });

    test('a resolved song keeps its state', () async {
      final w = await a.repo.addWanted(_get);
      await a.repo.setWantedState(w.id, WantedState.downloading,
          claimedBy: 'dev-a');
      expect((await a.repo.wantedById(w.id))!.claimedBy, 'dev-a');
      final song = await a.repo.createTrack(_file('c', 'Get Lucky'));
      await a.repo.resolveWanted(w.id, song.id);
      final after = await a.repo.setWantedState(w.id, WantedState.notFound);
      expect(after.state, WantedState.resolved);
      expect(after.claimedBy, isNull);
      expect(() => a.repo.setWantedState(w.id, WantedState.resolved),
          throwsArgumentError);
    });

    test('opt-out follows resolved songs', () async {
      final w = await a.repo.addWanted(_get);
      final pl = await a.repo.createPlaylist('Mix');
      // A pending item whose song resolved elsewhere (not re-pointed here).
      await a.repo.addWantedToPlaylist(pl.id, w.id);
      final song = await a.repo.createTrack(_file('c', 'Get Lucky'));
      await a.db.customStatement(
          "UPDATE wanted_songs SET state = 'resolved', resolved_track_id = ?",
          [song.id]);
      final optOut = OptOut(a.db, a.repo);
      await optOut.setKeepFullCopy(false);
      await optOut.setPlaylistKept(pl.id, false);
      expect(await optOut.unwantedTrackIds(), {song.id});
    });
  });

  group('sync', () {
    test('a wanted song and its pending item arrive on B', () async {
      final pl = await a.repo.createPlaylist('Mix');
      final w = await a.repo.addWanted(_get);
      await a.repo.addWantedToPlaylist(pl.id, w.id);
      await b.pull(a);
      final got = (await b.repo.wantedById(w.id))!;
      expect(got.title, 'Get Lucky');
      expect(got.coverUrl, _get.coverUrl);
      final rows = await b.repo.watchPlaylistRows(pl.id).first;
      expect(rows.single.wanted?.id, w.id);
    });

    test('a resolution on B reaches A with its items', () async {
      final pl = await a.repo.createPlaylist('Mix');
      final w = await a.repo.addWanted(_get);
      await a.repo.addWantedToPlaylist(pl.id, w.id);
      await b.pull(a);
      final song = await b.repo.createTrack(_file('c', 'Get Lucky'));
      await b.repo.resolveWanted(w.id, song.id);
      await a.pull(b);
      expect(await a.playable(pl.id), [song.id]);
      expect((await a.repo.wantedById(w.id))!.state, WantedState.resolved);
    });

    test('a move on A and a resolution on B both survive', () async {
      final t = await a.repo.createTrack(_file('a', 'Intro'));
      final pl = await a.repo.createPlaylist('Mix');
      await a.repo.addToPlaylist(pl.id, t.id);
      final w = await a.repo.addWanted(_get);
      final item = await a.repo.addWantedToPlaylist(pl.id, w.id);
      await b.pull(a);

      final song = await b.repo.createTrack(_file('c', 'Get Lucky'));
      await b.repo.resolveWanted(w.id, song.id);
      a.now = b.now = 5000; // A's move is the newer write
      await a.repo.movePlaylistItem(pl.id, item.id, 0);

      await a.pull(b);
      await b.pull(a);
      for (final d in [a, b]) {
        expect(await d.playable(pl.id), [song.id, t.id], reason: d.id);
        final i = (await d.repo.watchPlaylistTracks(pl.id).first).first.item;
        expect(i.wantedId, isNull, reason: d.id);
      }
    });

    test('resolved wins over a newer "not found"', () async {
      final w = await a.repo.addWanted(_get);
      await b.pull(a);
      final song = await b.repo.createTrack(_file('c', 'Get Lucky'));
      await b.repo.resolveWanted(w.id, song.id);
      a.now = 9000; // A's failure is stamped later
      await a.repo.setWantedState(w.id, WantedState.notFound);
      await a.pull(b);
      await b.pull(a);
      for (final d in [a, b]) {
        final got = (await d.repo.wantedById(w.id))!;
        expect(got.state, WantedState.resolved, reason: d.id);
        expect(got.resolvedTrackId, song.id, reason: d.id);
      }
    });

    test('a song whose track was deleted can be added again, on every '
        'device', () async {
      final w = await a.repo.addWanted(_get);
      final song = await a.repo.createTrack(_file('c', 'Get Lucky'));
      await a.repo.resolveWanted(w.id, song.id);
      await b.pull(a);
      a.now = b.now = 5000;
      await a.repo.deleteTrack(song.id);
      // Search no longer calls it "in library".
      expect(await a.repo.watchWanted().first, isEmpty);

      a.now = b.now = 9000;
      final again = await a.repo.addWanted(_get);
      expect(again.state, WantedState.wanted);
      expect(again.resolvedTrackId, isNull);
      await b.pull(a);
      expect((await b.repo.wantedById(w.id))!.state, WantedState.wanted);
      // And B's old resolution does not undo it on A.
      await a.pull(b);
      expect((await a.repo.wantedById(w.id))!.state, WantedState.wanted);
    });

    test('an item added before the resolution was seen still plays',
        () async {
      final w = await a.repo.addWanted(_get);
      await b.pull(a);
      final song = await b.repo.createTrack(_file('c', 'Get Lucky'));
      await b.repo.resolveWanted(w.id, song.id);
      // A adds the song to a playlist before hearing about the resolution.
      final pl = await a.repo.createPlaylist('Late');
      await a.repo.addWantedToPlaylist(pl.id, w.id);
      await a.pull(b);
      await b.pull(a);
      for (final d in [a, b]) {
        expect(await d.playable(pl.id), [song.id], reason: d.id);
        final rows = await d.repo.watchPlaylistRows(pl.id).first;
        expect(rows.single.pending, isFalse, reason: d.id);
      }
    });

    test('an M2 playlist item (no v3 fields) still decodes and merges',
        () async {
      final t = await a.repo.createTrack(_file('a', 'Intro'));
      await b.pull(a);
      final pl = await b.repo.createPlaylist('Mix');
      await a.pull(b);
      final h = Hlc(2000, 0, 'dev-old').toString();
      final page = ChangeCodec.decodePage(
          ChangeCodec.encodePage([
            ChangeRow(
              seq: 1,
              entity: 'playlist_items',
              entityId: 'item-1',
              hlc: h,
              originDevice: 'dev-old',
              payload: {
                'id': 'item-1',
                'hlc': h,
                'deleted': false,
                'playlistId': pl.id,
                'trackId': t.id,
                'position': 'a0',
              },
            ),
          ], nextAfter: 1, more: false),
          nowMillis: 3000);
      expect(page.rejected, isEmpty);
      await a.merger.apply(page.changes, fromPeer: 'dev-old');
      expect(await a.playable(pl.id), [t.id]);
    });
  });

  group('codec', () {
    Map<String, dynamic> payload(Map<String, dynamic> changes) {
      final h = Hlc(1000, 0, 'dev-a').toString();
      return {
        'id': wantedIdForSource('ytm:abc123'),
        'hlc': h,
        'deleted': false,
        'sourceKey': 'ytm:abc123',
        'title': 'Get Lucky',
        'artist': '',
        'album': '',
        'durationMs': 0,
        'coverUrl': null,
        'addedAt': 0,
        'addedBy': 'dev-a',
        'stateHlc': h,
        'state': WantedState.wanted,
        'claimedBy': null,
        'claimedAt': null,
        'resolvedTrackId': null,
        ...changes,
      };
    }

    Object decode(Map<String, dynamic> p, {String? id}) =>
        ChangeCodec.decodeRow({
          'seq': 1,
          'entity': 'wanted_songs',
          'id': id ?? p['id'],
          'hlc': p['hlc'],
          'origin': 'dev-a',
          'payload': p,
        }, nowMillis: 1000);

    RejectReason? reason(Object r) =>
        r is RejectedChange ? r.reason : null;

    test('a well-formed wanted song is accepted', () {
      expect(decode(payload({})), isA<ChangeRow>());
    });

    test('an id that does not derive from the source is refused', () {
      expect(reason(decode(payload({'sourceKey': 'ytm:other'}))),
          RejectReason.idMismatch);
    });

    test('an unknown state is refused', () {
      expect(reason(decode(payload({'state': 'stolen'}))),
          RejectReason.badPayload);
    });

    test('a cover that is not https is dropped, the song kept', () {
      final r = decode(payload({'coverUrl': 'file:///etc/passwd'}));
      expect(r, isA<ChangeRow>());
      expect((r as ChangeRow).payload['coverUrl'], isNull);
    });

    test('a pending item must use its wanted id as track id', () {
      final h = Hlc(1000, 0, 'dev-a').toString();
      final r = ChangeCodec.decodeRow({
        'seq': 1,
        'entity': 'playlist_items',
        'id': 'item-1',
        'hlc': h,
        'origin': 'dev-a',
        'payload': {
          'id': 'item-1',
          'hlc': h,
          'deleted': false,
          'playlistId': 'pl',
          'trackId': 'some-track',
          'position': 'a0',
          'targetHlc': h,
          'wantedId': 'w-1',
        },
      }, nowMillis: 1000);
      expect(reason(r), RejectReason.badPayload);
    });
  });

  group('migration', () {
    late Directory tmp;
    setUp(() async =>
        tmp = await Directory.systemTemp.createTemp('snyby_v3_'));
    tearDown(() => tmp.delete(recursive: true));

    test('v2 → current keeps playlist items and adds wanted songs', () async {
      final file = File('${tmp.path}/library.db');
      var db = AppDatabase.file(file);
      final repo = LibraryRepository(db, HlcClock('dev-a'), deviceId: 'dev-a');
      final t = await repo.createTrack(_file('a', 'Intro'));
      final pl = await repo.createPlaylist('Mix');
      final item = await repo.addToPlaylist(pl.id, t.id);
      await downgradeToV2(db);
      await db.close();

      db = AppDatabase.file(file);
      try {
        final v = await db.customSelect('PRAGMA user_version').getSingle();
        expect(v.data.values.single, db.schemaVersion);
        final items = await db.select(db.playlistItems).get();
        expect(items.single.id, item.id);
        expect(items.single.trackId, t.id);
        expect(items.single.wantedId, isNull);
        expect(items.single.targetHlc, isNull);
        final repo3 =
            LibraryRepository(db, HlcClock('dev-a'), deviceId: 'dev-a');
        final w = await repo3.addWanted(_get);
        await repo3.addWantedToPlaylist(pl.id, w.id);
        expect(await repo3.watchPlaylistRows(pl.id).first, hasLength(2));
      } finally {
        await db.close();
      }
    });
  });
}
