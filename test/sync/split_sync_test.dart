// Music and Anime sync apart (after 0.7.9): each pulls only its own rows, from
// its own position in the other device's log, with its own switch and
// status. Pairing (the trust sets) rides with both.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/data/repo/episode_repository.dart';
import 'package:snyby/sync/change_codec.dart';
import 'package:snyby/sync/credentials.dart';
import 'package:snyby/sync/merger.dart';
import 'package:snyby/sync/peer_client.dart';
import 'package:snyby/sync/sync_service.dart';

import 'sync_service_test.dart' show Device, pair;

void main() {
  late DeviceCredentials credsA;
  late DeviceCredentials credsB;
  setUpAll(() {
    credsA = DeviceCredentials.generate('dev-a');
    credsB = DeviceCredentials.generate('dev-b');
  });

  late Directory tmp;
  late List<Device> devices;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('snyby_split_');
    devices = [];
  });
  tearDown(() async {
    for (final d in devices) {
      await d.dispose();
    }
    await tmp.delete(recursive: true);
  });

  Device device(String id, DeviceCredentials c) {
    final d = Device(id, c, tmp.path);
    devices.add(d);
    return d;
  }

  Future<int> playlists(Device d) async =>
      (await (d.db.select(d.db.playlists)..where((p) => p.deleted.equals(false)))
              .get())
          .length;

  Future<int> positions(Device d) async =>
      (await d.db.select(d.db.animeWatch).get()).length;

  Future<int> cursor(Device d, Device of, SyncDomain domain) =>
      d.sync.peers.seqFromThem(of.id, domain.wire);

  /// A playlist (music) and a watch position (anime) on [d].
  Future<void> seed(Device d) async {
    await d.repo.createPlaylist('Mix');
    await EpisodeRepository(d.repo)
        .savePosition(1, 1, positionMs: 60000, durationMs: 1400000);
  }

  test('every synced entity belongs to exactly one sync, or is shared', () {
    expect({...SyncEntity.music, ...SyncEntity.anime, ...SyncEntity.shared},
        SyncEntity.all);
    expect(SyncEntity.music.intersection(SyncEntity.anime), isEmpty);
    expect(SyncEntity.shared.intersection(SyncEntity.music), isEmpty);
    expect(SyncEntity.shared.intersection(SyncEntity.anime), isEmpty);
    for (final e in SyncEntity.shared) {
      expect(SyncDomain.music.carries, contains(e));
      expect(SyncDomain.anime.carries, contains(e));
    }
  });

  test('a domain page holds only that sync\'s rows (and pairing)', () async {
    final a = device('dev-a', credsA);
    final b = device('dev-b', credsB);
    await pair(a, b);
    await seed(a);
    final client = PeerClient(
        credentials: credsB,
        host: '127.0.0.1',
        port: a.sync.server.port!,
        peerFingerprint: credsA.fingerprint);
    try {
      for (final d in SyncDomain.values) {
        final page = await client.fetchChanges(0, domain: d);
        expect(page.domain, d.wire);
        expect(page.changes, isNotEmpty);
        expect(page.changes.map((c) => c.entity), everyElement(isIn(d.carries)));
        expect(page.changes.map((c) => c.entity),
            contains(isIn(d.entities)));
      }
      // Without a domain (a device on 0.7.9 or older): everything, as before.
      final all = await client.fetchChanges(0);
      expect(all.domain, isNull);
      expect(all.changes.map((c) => c.entity),
          containsAll([SyncEntity.playlists, SyncEntity.animeWatch]));
    } finally {
      client.close();
    }
  });

  test('a music-only run sends no anime rows, and the reverse; positions '
      'move apart', () async {
    final a = device('dev-a', credsA);
    final b = device('dev-b', credsB);
    await pair(a, b);
    await seed(a);
    final musicBefore = await cursor(b, a, SyncDomain.music);
    final animeBefore = await cursor(b, a, SyncDomain.anime);

    await b.sync.syncPeer('dev-a', domain: SyncDomain.music);
    expect(await playlists(b), 1);
    expect(await positions(b), 0);
    final music = await cursor(b, a, SyncDomain.music);
    expect(music, greaterThan(musicBefore));
    expect(await cursor(b, a, SyncDomain.anime), animeBefore);
    expect(b.statusOf(a)!.state, PeerState.upToDate);
    expect(b.statusOf(a, SyncDomain.anime), isNull);

    await b.sync.syncPeer('dev-a', domain: SyncDomain.anime);
    expect(await positions(b), 1);
    expect(await cursor(b, a, SyncDomain.anime), greaterThan(animeBefore));
    expect(await cursor(b, a, SyncDomain.music), music);
    expect(b.statusOf(a, SyncDomain.anime)!.state, PeerState.upToDate);
  });

  test('a sync turned off here loses nothing: on again, it catches up',
      () async {
    final a = device('dev-a', credsA);
    final b = device('dev-b', credsB);
    await pair(a, b);
    await b.sync.setEnabled(SyncDomain.anime, false);
    await seed(a);

    await b.sync.syncPeer('dev-a');
    expect(await playlists(b), 1);
    expect(await positions(b), 0);
    expect(b.statusOf(a, SyncDomain.anime)!.state, PeerState.off);
    // More music meanwhile moves only Music's position.
    await a.repo.createPlaylist('Later');
    await b.sync.syncPeer('dev-a');
    expect(await playlists(b), 2);

    await b.sync.setEnabled(SyncDomain.anime, true);
    await b.sync.settled;
    await b.sync.syncPeer('dev-a', domain: SyncDomain.anime);
    expect(await positions(b), 1);
    expect(b.statusOf(a, SyncDomain.anime)!.state, PeerState.upToDate);
  });

  test('a sync off on the other device says so; the other sync runs',
      () async {
    final a = device('dev-a', credsA);
    final b = device('dev-b', credsB);
    await pair(a, b);
    await a.sync.setEnabled(SyncDomain.anime, false);
    await seed(a);
    final animeBefore = await cursor(b, a, SyncDomain.anime);

    await b.sync.syncPeer('dev-a');
    expect(b.statusOf(a)!.state, PeerState.upToDate);
    expect(await playlists(b), 1);
    expect(b.statusOf(a, SyncDomain.anime)!.state, PeerState.paused);
    expect(b.statusOf(a, SyncDomain.anime)!.reason, kOffThere);
    expect(await positions(b), 0);
    expect(await cursor(b, a, SyncDomain.anime), animeBefore);
  });

  test('an older peer (one log, no domains) still syncs both, each from its '
      'own position', () async {
    final a = device('dev-a', credsA);
    final b = device('dev-b', credsB);
    await pair(a, b);
    b.asOldVersion = true;
    await seed(a);
    final animeBefore = await cursor(b, a, SyncDomain.anime);

    await b.sync.syncPeer('dev-a', domain: SyncDomain.music);
    expect(await playlists(b), 1);
    expect(await positions(b), 0); // sent, but not this sync's: left
    expect(await cursor(b, a, SyncDomain.anime), animeBefore);

    await b.sync.syncPeer('dev-a', domain: SyncDomain.anime);
    expect(await positions(b), 1);
    expect(b.statusOf(a)!.state, PeerState.upToDate);
    expect(b.statusOf(a, SyncDomain.anime)!.state, PeerState.upToDate);
  });

  test('deletions held back for review pause Music only', () async {
    final a = device('dev-a', credsA);
    final b = device('dev-b', credsB);
    await pair(a, b);
    final ids = [
      for (var i = 0; i < 60; i++) (await a.repo.createPlaylist('P$i')).id,
    ];
    await b.sync.syncPeer('dev-a');
    for (final id in ids) {
      await a.repo.deletePlaylist(id);
    }
    await EpisodeRepository(a.repo)
        .savePosition(1, 2, positionMs: 1000, durationMs: 1400000);

    await b.sync.syncPeer('dev-a');
    expect(b.statusOf(a)!.reason, PauseReason.bulkDelete);
    expect(await playlists(b), 60);
    expect(b.statusOf(a, SyncDomain.anime)!.state, PeerState.upToDate);
    expect(await positions(b), 1);
  });

  test('pending changes are counted per sync until the peer pulls them',
      () async {
    final a = device('dev-a', credsA);
    final b = device('dev-b', credsB);
    await pair(a, b);
    await b.sync.syncPeer('dev-a');
    Future<int> pending(SyncDomain d) async =>
        (await a.sync.peers.watchPending(d.wire, d.entities).first)['dev-b'] ??
        0;
    expect(await pending(SyncDomain.music), 0);
    expect(await pending(SyncDomain.anime), 0);

    await seed(a);
    expect(await pending(SyncDomain.music), greaterThan(0));
    expect(await pending(SyncDomain.anime), greaterThan(0));

    await b.sync.syncPeer('dev-a', domain: SyncDomain.music);
    expect(await pending(SyncDomain.music), 0);
    expect(await pending(SyncDomain.anime), greaterThan(0));
    expect((await b.sync.peers.domainState('dev-a', 'music'))!.syncedAt,
        isNotNull);

    await b.sync.syncPeer('dev-a', domain: SyncDomain.anime);
    expect(await pending(SyncDomain.anime), 0);
  });
}
