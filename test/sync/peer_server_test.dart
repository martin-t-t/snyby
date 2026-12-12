import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/data/repo/peer_repository.dart';
import 'package:snyby/library/content_store.dart';
import 'package:snyby/library/importer.dart';
import 'package:snyby/sync/change_codec.dart';
import 'package:snyby/sync/credentials.dart';
import 'package:snyby/sync/peer_client.dart';
import 'package:snyby/sync/peer_server.dart';
import 'package:snyby/sync/sync_domain.dart';

final _hash = '0123456789abcdef' * 4;
final _bytes = List<int>.generate(1000, (i) => i % 256);

void main() {
  late DeviceCredentials serverCreds;
  late DeviceCredentials clientCreds;
  late DeviceCredentials stranger;

  setUpAll(() {
    serverCreds = DeviceCredentials.generate('dev-s');
    clientCreds = DeviceCredentials.generate('dev-c');
    stranger = DeviceCredentials.generate('dev-x');
  });

  late Directory tmp;
  late AppDatabase db;
  late LibraryRepository repo;
  late PeerRepository peers;
  late ContentStore store;
  late PeerServer server;

  Future<void> pairClient() => peers.savePeer(
      deviceId: 'dev-c',
      name: 'Client',
      certDer: clientCreds.certDer,
      certFingerprint: clientCreds.fingerprint);

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('snyby_srv_');
    db = AppDatabase.memory();
    repo = LibraryRepository(db, HlcClock('dev-s'), deviceId: 'dev-s');
    peers = PeerRepository(db);
    store = ContentStore('${tmp.path}/lib');
    final library = LibraryService(db: db, repo: repo, store: store);
    server = PeerServer(
      db: db,
      credentials: serverCreds,
      resolvePath: library.resolvePath,
      address: InternetAddress.loopbackIPv4,
    );
  });
  tearDown(() async {
    await server.stop();
    await db.close();
    await tmp.delete(recursive: true);
  });

  /// GET as [who], pinning the server certificate. Returns (status, body,
  /// headers) or null when the TLS handshake itself was refused.
  Future<(int, List<int>, HttpHeaders)?> get(String path,
      {DeviceCredentials? who, Map<String, String> headers = const {}}) async {
    final ctx = who?.securityContext() ?? SecurityContext(withTrustedRoots: false);
    final client = HttpClient(context: ctx)
      ..connectionTimeout = const Duration(seconds: 5)
      ..badCertificateCallback = (cert, host, port) =>
          DeviceCredentials.fingerprintOf(cert.der) == serverCreds.fingerprint;
    try {
      final req = await client
          .getUrl(Uri.parse('https://127.0.0.1:${server.port}$path'));
      headers.forEach(req.headers.set);
      final res = await req.close();
      final body = await res.fold<List<int>>([], (a, b) => a..addAll(b));
      return (res.statusCode, body, res.headers);
    } on Object {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  test('does not listen while nothing is paired', () async {
    await server.start();
    expect(server.isListening, isFalse);
    await pairClient();
    await server.reloadTrust();
    expect(server.isListening, isTrue);
  });

  test('reloadTrust keeps the port', () async {
    await pairClient();
    await server.start();
    final port = server.port;
    await server.reloadTrust();
    expect(server.port, port);
  });

  test('GET /changes pages through the log in seq order', () async {
    await db.batch((b) => b.insertAll(db.changes, [
          for (var i = 0; i < 1100; i++)
            ChangesCompanion.insert(
                entity: 'playlists',
                entityId: 'p$i',
                hlc: Hlc(1000 + i, 0, 'dev-s').toString(),
                payload: '{"n":$i}',
                originDevice: 'dev-s'),
        ]));
    await pairClient();
    await server.start();

    var after = 0;
    final seen = <int>[];
    final sizes = <int>[];
    while (true) {
      final r = (await get('/changes?after=$after', who: clientCreds))!;
      expect(r.$1, 200);
      final page = jsonDecode(utf8.decode(r.$2)) as Map<String, dynamic>;
      final rows = (page['changes'] as List).cast<Map<String, dynamic>>();
      sizes.add(rows.length);
      seen.addAll(rows.map((c) => c['seq'] as int));
      after = page['nextAfter'] as int;
      if (page['more'] == false) break;
    }
    expect(sizes, [500, 500, 100]);
    expect(seen, List.generate(1100, (i) => i + 1));

    final empty = (await get('/changes?after=$after', who: clientCreds))!;
    final page = jsonDecode(utf8.decode(empty.$2)) as Map<String, dynamic>;
    expect(page['changes'], isEmpty);
    expect(page['nextAfter'], after);
    expect((await get('/changes?after=-1', who: clientCreds))!.$1, 400);
  });

  /// Restarts the server with only the syncs [on] turned on.
  Future<void> serveOnly(Set<SyncDomain> on, {String? episode}) async {
    await server.stop();
    server = PeerServer(
      db: db,
      credentials: serverCreds,
      resolvePath: server.resolvePath,
      address: InternetAddress.loopbackIPv4,
      serves: on.contains,
      resolveEpisode: (id, ep) async => episode,
    );
    await server.start();
  }

  Future<void> addChanges(List<String> entities, {String payload = '{}'}) =>
      db.batch((b) => b.insertAll(db.changes, [
            for (var i = 0; i < entities.length; i++)
              ChangesCompanion.insert(
                  entity: entities[i],
                  entityId: 'e$i',
                  hlc: Hlc(1000 + i, 0, 'dev-s').toString(),
                  payload: payload,
                  originDevice: 'dev-s'),
          ]));

  Future<List<String>> entitiesServed(String query) async {
    final r = (await get('/changes?$query', who: clientCreds))!;
    expect(r.$1, 200);
    final page = jsonDecode(utf8.decode(r.$2)) as Map<String, dynamic>;
    return [
      for (final c in (page['changes'] as List).cast<Map<String, dynamic>>())
        c['entity'] as String,
    ];
  }

  test('an older device (no domain) gets only the syncs on here', () async {
    await addChanges([
      SyncEntity.playlists,
      SyncEntity.animeShows,
      SyncEntity.trustedDevices,
    ]);
    await pairClient();
    await serveOnly({SyncDomain.music});
    expect(await entitiesServed('after=0'),
        [SyncEntity.playlists, SyncEntity.trustedDevices]);
    expect((await get('/changes?after=0&domain=anime', who: clientCreds))!.$1,
        409);

    await serveOnly({SyncDomain.anime});
    expect(await entitiesServed('after=0'),
        [SyncEntity.animeShows, SyncEntity.trustedDevices]);

    await serveOnly({SyncDomain.music, SyncDomain.anime});
    expect(await entitiesServed('after=0'), hasLength(3));
  });

  test('a page of long rows stops early, under the client limit', () async {
    final long = '{"n":"${'x' * 10000}"}';
    await addChanges(List.filled(600, SyncEntity.playlists), payload: long);
    await pairClient();
    await server.start();
    var after = 0;
    final sizes = <int>[];
    while (true) {
      final r = (await get('/changes?after=$after', who: clientCreds))!;
      expect(r.$1, 200);
      expect(r.$2.length, lessThan(kMaxChangePageBytes));
      final page = jsonDecode(utf8.decode(r.$2)) as Map<String, dynamic>;
      sizes.add((page['changes'] as List).length);
      after = page['nextAfter'] as int;
      if (page['more'] == false) break;
    }
    expect(sizes.first, lessThan(kChangePageSize));
    expect(sizes.fold<int>(0, (a, b) => a + b), 600);
    expect(after, 600);
  });

  group('refuses', () {
    setUp(() async {
      await pairClient();
      await server.start();
    });

    Future<void> expectRefused(DeviceCredentials? who) async {
      final r = await get('/changes?after=0', who: who);
      expect(r == null || r.$1 == HttpStatus.forbidden, isTrue,
          reason: 'got ${r?.$1}');
    }

    test('an unpaired certificate', () => expectRefused(stranger));
    test('no certificate', () => expectRefused(null));

    test('a revoked device, before the server even reloads', () async {
      await repo.revokeDevice('dev-c');
      await expectRefused(clientCreds);
    });

    test('a revoked device paired again is served again', () async {
      await repo.revokeDevice('dev-c');
      await expectRefused(clientCreds);
      await repo.trustDevice(
          deviceId: 'dev-c',
          certFingerprint: clientCreds.fingerprint,
          name: 'Client');
      final r = await get('/changes?after=0', who: clientCreds);
      expect(r?.$1, HttpStatus.ok);
    });

    test('a revoked device trusted again with another certificate, until '
        'paired again in person', () async {
      await repo.trustDevice(
          deviceId: 'dev-c',
          certFingerprint: clientCreds.fingerprint,
          name: 'Client');
      expect((await get('/changes?after=0', who: clientCreds))?.$1,
          HttpStatus.ok);
      // Stolen and unpaired; then dev-c is trusted again with a new
      // certificate (here: the stranger's).
      await repo.revokeDevice('dev-c');
      await repo.trustDevice(
          deviceId: 'dev-c',
          certFingerprint: stranger.fingerprint,
          name: 'Client');
      // The old (stolen) key is refused, before and after a reload...
      await expectRefused(clientCreds);
      await server.reloadTrust();
      expect(server.isListening, isFalse);
      // ...and the new one is served once paired again here.
      await peers.savePeer(
          deviceId: 'dev-c',
          name: 'Client',
          certDer: stranger.certDer,
          certFingerprint: stranger.fingerprint);
      await server.reloadTrust();
      expect((await get('/changes?after=0', who: stranger))?.$1,
          HttpStatus.ok);
      await expectRefused(clientCreds);
    });

    test('a device that was revoked through sync', () async {
      await peers.pause('dev-c', 'revoked');
      await expectRefused(clientCreds);
      await server.reloadTrust();
      expect(server.isListening, isFalse); // no active pairing left
    });
  });

  group('GET /files/<hash>', () {
    late String trackId;

    setUp(() async {
      final path = store.objectPath(_hash, 'mp3');
      await Directory(File(path).parent.path).create(recursive: true);
      await File(path).writeAsBytes(_bytes);
      await db.into(db.localFiles).insert(LocalFilesCompanion.insert(
          path: store.relativeObjectPath(_hash, 'mp3'),
          contentHash: _hash,
          source: 'store',
          size: _bytes.length,
          mtime: 0,
          missing: const Value(false)));
      trackId = (await repo.createTrack(NewTrack(
              contentHash: _hash, title: 'T', fileExt: 'mp3', fileSize: 1000)))
          .id;
      await pairClient();
      await server.start();
    });

    test('serves a live track', () async {
      final r = (await get('/files/$_hash', who: clientCreds))!;
      expect(r.$1, 200);
      expect(r.$2, _bytes);
      expect(r.$3.value(HttpHeaders.acceptRangesHeader), 'bytes');
    });

    test('resumes with Range: bytes=n-', () async {
      final r = (await get('/files/$_hash',
          who: clientCreds, headers: {'range': 'bytes=600-'}))!;
      expect(r.$1, 206);
      expect(r.$2, _bytes.sublist(600));
      expect(r.$3.value(HttpHeaders.contentRangeHeader), 'bytes 600-999/1000');
      final past = (await get('/files/$_hash',
          who: clientCreds, headers: {'range': 'bytes=1000-'}))!;
      expect(past.$1, 416);
    });

    test('404 for bad, unknown or deleted hashes', () async {
      for (final h in ['abc', 'Z' * 64, _hash.toUpperCase(), 'a' * 64, '..']) {
        expect((await get('/files/$h', who: clientCreds))!.$1, 404, reason: h);
      }
      await repo.deleteTrack(trackId);
      expect((await get('/files/$_hash', who: clientCreds))!.$1, 404);
    });

    test('never a song that plays from the iPhone Music library', () async {
      final hash = 'ab' * 32;
      final t = await repo.createTrack(NewTrack(
          contentHash: hash, title: 'M', fileExt: 'm4a', fileSize: 10));
      await db.into(db.deviceLibraryMatches).insert(
          DeviceLibraryMatchesCompanion.insert(
              trackId: t.id,
              contentHash: hash,
              persistentId: const Value('42'),
              matchedAt: 0));
      expect((await get('/files/$hash', who: clientCreds))!.$1, 404);
    });

    test('music files only while Music sync is on, episodes only while '
        'Anime sync is on', () async {
      final episode = File('${tmp.path}/ep.mkv');
      await episode.writeAsBytes(_bytes);
      await serveOnly({SyncDomain.anime}, episode: episode.path);
      expect((await get('/files/$_hash', who: clientCreds))!.$1, 409);
      final ep = (await get('/episodes/1/2', who: clientCreds))!;
      expect(ep.$1, 200);
      expect(ep.$2, _bytes);

      await serveOnly({SyncDomain.music}, episode: episode.path);
      expect((await get('/files/$_hash', who: clientCreds))!.$1, 200);
      expect((await get('/episodes/1/2', who: clientCreds))!.$1, 409);
    });

    test('not to an unpaired device', () async {
      final r = await get('/files/$_hash', who: stranger);
      expect(r == null || r.$1 == HttpStatus.forbidden, isTrue);
    });
  });

  group('isAllowedPeerAddress', () {
    bool allowed(String a, [List<String> local = const []]) =>
        isAllowedPeerAddress(InternetAddress(a),
            localAddresses: [for (final l in local) InternetAddress(l)]);

    test('private IPv4 and loopback', () {
      for (final a in [
        '10.1.2.3',
        '172.16.0.1',
        '172.31.255.254',
        '192.168.1.20',
        '169.254.10.10',
        '127.0.0.1',
        '::1',
        '::ffff:192.168.1.20',
      ]) {
        expect(allowed(a), isTrue, reason: a);
      }
    });

    test('public IPv4 refused', () {
      for (final a in ['8.8.8.8', '172.32.0.1', '192.169.0.1', '::ffff:8.8.8.8']) {
        expect(allowed(a), isFalse, reason: a);
      }
    });

    test('IPv6: link-local, or the same /64 as this device', () {
      expect(allowed('fe80::1234:5678'), isTrue);
      expect(allowed('2a01:cb00:1:2::99'), isFalse);
      expect(allowed('2a01:cb00:1:2::99', ['2a01:cb00:1:2::1']), isTrue);
      expect(allowed('2a01:cb00:1:3::99', ['2a01:cb00:1:2::1']), isFalse);
    });
  });
}
