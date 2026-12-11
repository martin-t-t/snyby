import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/episode_repository.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/sync/change_codec.dart';
import 'package:snyby/sync/merger.dart';

class _Device {
  _Device(this.id) {
    db = AppDatabase.memory();
    clock = HlcClock(id, nowMillis: () => now);
    repo = LibraryRepository(db, clock, deviceId: id, nowMillis: () => now);
    eps = EpisodeRepository(repo, nowMillis: () => now);
    merger = Merger(db, clock, nowMillis: () => now);
  }

  final String id;
  int now = 1765400000000;
  late final AppDatabase db;
  late final HlcClock clock;
  late final LibraryRepository repo;
  late final EpisodeRepository eps;
  late final Merger merger;

  Future<List<ChangeRow>> changes() async => [
        for (final c in await db.select(db.changes).get()
          ..sort((x, y) => x.seq.compareTo(y.seq)))
          ChangeRow.fromChange(c),
      ];

  Future<void> pull(_Device from) async {
    await merger.apply(await from.changes(), fromPeer: from.id);
  }
}

void main() {
  late _Device pc;
  late _Device phone;

  setUp(() async {
    pc = _Device('pc');
    phone = _Device('phone');
    for (final (d, other) in [(pc, 'phone'), (phone, 'pc')]) {
      await d.repo.trustDevice(
          deviceId: other, certFingerprint: 'a' * 64, name: other);
    }
  });
  tearDown(() async {
    await pc.db.close();
    await phone.db.close();
  });

  test('no other device writes this device\'s episode files', () async {
    // A row naming a file on the PC, sent by another device, would make
    // the PC serve or delete whatever path it says.
    await pc.eps.addEpisodeFile(
        mediaId: 7,
        episode: 1,
        path: r'D:\Anime\Show\Show - 01.mkv',
        size: 10,
        source: EpisodeSource.link);
    final mine = (await pc.changes())
        .lastWhere((c) => c.entity == SyncEntity.animeEpisodes);
    final hlc = phone.clock.send().toString();
    final forged = ChangeRow(
        seq: 999,
        entity: mine.entity,
        entityId: mine.entityId,
        hlc: hlc,
        originDevice: 'phone',
        payload: {
          ...mine.payload,
          'hlc': hlc,
          'path': r'C:\Users\me\.ssh\id_rsa',
        });
    await pc.merger.apply([forged], fromPeer: 'phone');
    final row = (await pc.db.select(pc.db.animeEpisodes).get()).single;
    expect(row.path, r'D:\Anime\Show\Show - 01.mkv');

    // Another device's own rows still arrive.
    await phone.eps.addEpisodeFile(
        mediaId: 7,
        episode: 2,
        path: '/var/Anime/7/ep2.mkv',
        size: 10,
        source: EpisodeSource.link);
    await pc.pull(phone);
    expect(await pc.db.select(pc.db.animeEpisodes).get(), hasLength(2));
  });

  test('a stop on the iPhone survives the PC\'s later progress', () async {
    final r = await pc.eps.addRequest(
        kind: RequestKind.magnet, link: 'magnet:?xt=urn:btih:x', title: 'x');
    await pc.eps.updateRequest(r.id,
        state: RequestState.downloading, runBy: 'pc');
    await phone.pull(pc);

    // The iPhone stops it; before that reaches the PC, the PC writes
    // progress, later.
    phone.now += 1000;
    await phone.eps.updateRequest(r.id, state: RequestState.stopped);
    pc.now += 5000;
    await pc.eps.updateRequest(r.id, sizeBytes: 1000, doneBytes: 400);

    await pc.pull(phone);
    await phone.pull(pc);
    for (final d in [pc, phone]) {
      final got = (await d.eps.watchRequests().first).single;
      expect(got.requestState, RequestState.stopped, reason: d.id);
      expect(got.doneBytes, 400, reason: d.id);
    }
  });

  test('a removal on the iPhone survives the PC\'s later progress', () async {
    final r = await pc.eps.addRequest(
        kind: RequestKind.magnet, link: 'magnet:?xt=urn:btih:x', title: 'x');
    await phone.pull(pc);
    phone.now += 1000;
    await phone.eps.removeRequest(r.id);
    pc.now += 5000;
    await pc.eps.updateRequest(r.id, sizeBytes: 1000, doneBytes: 10);
    await pc.pull(phone);
    await phone.pull(pc);
    expect(await pc.eps.watchRequests().first, isEmpty);
    expect(await phone.eps.watchRequests().first, isEmpty);
  });

  test('a feed turned off on the iPhone stays off after the PC checks it',
      () async {
    final f = await pc.eps.addFeed('Feed', 'https://example.org/rss');
    await phone.pull(pc);
    phone.now += 1000;
    await phone.eps.setFeedEnabled(f.id, false);
    pc.now += 5000;
    await pc.eps.feedChecked(f.id, matches: 3);
    await pc.pull(phone);
    await phone.pull(pc);
    for (final d in [pc, phone]) {
      final got = (await d.eps.feeds()).single;
      expect(got.enabled, isFalse, reason: d.id);
      expect(got.matches, 3, reason: d.id);
    }
  });

  test('progress alone leaves the state group untouched', () async {
    final r = await pc.eps.addRequest(
        kind: RequestKind.direct, link: 'https://example.org/a.mkv', title: 'a');
    final before = (await pc.eps.watchRequests().first).single;
    pc.now += 1000;
    await pc.eps.updateRequest(r.id, doneBytes: 5);
    final after = (await pc.eps.watchRequests().first).single;
    expect(after.hlc, before.hlc);
    expect(after.progressHlc, isNotNull);
    expect(after.doneBytes, 5);
  });
}
