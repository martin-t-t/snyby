import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/anime/anime_downloads.dart';
import 'package:snyby/anime/aria2.dart';
import 'package:snyby/anime/phone_torrent_engine.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/episode_repository.dart';
import 'package:snyby/data/repo/library_repository.dart';

import 'anime_downloads_test.dart' show FakeAria2;

const _now = 1765400000000;

/// A one-file torrent, bencoded by hand (keys sorted, as bencode wants).
Uint8List _torrent() {
  String s(String v) => '${utf8.encode(v).length}:$v';
  final b = BytesBuilder()
    ..add(ascii.encode('d${s('announce')}${s('http://127.0.0.1:1/announce')}'
        '${s('info')}d${s('length')}i10e${s('name')}${s('Show - 01.mkv')}'
        '${s('piece length')}i16384e${s('pieces')}20:'))
    ..add(List.filled(20, 0))
    ..add(ascii.encode('ee'));
  return b.takeBytes();
}

void main() {
  group('the iPhone queue', () {
    late Directory tmp;
    late AppDatabase db;
    late EpisodeRepository eps;
    late FakeAria2 fake;
    late AnimeDownloads q;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('snyby_phone_');
      db = AppDatabase.memory();
      final repo = LibraryRepository(
          db, HlcClock('phone', nowMillis: () => _now),
          deviceId: 'phone', nowMillis: () => _now);
      eps = EpisodeRepository(repo, nowMillis: () => _now);
      fake = FakeAria2();
      final client = Aria2Client(fake);
      q = AnimeDownloads(
        episodes: eps,
        aria2: () async => client,
        animeRoot: p.join(tmp.path, 'Anime'),
        incomingRoot: p.join(tmp.path, 'incoming'),
        showTitle: (id) async => 'Show',
        takeUnclaimed: false,
        claimDelay: Duration.zero,
      );
    });
    tearDown(() async {
      await db.close();
      await tmp.delete(recursive: true);
    });

    test('leaves a request no device claimed to the PC', () async {
      await eps.addRequest(
          kind: RequestKind.direct,
          link: 'https://example.org/Show%20-%2001.mkv',
          title: 'Show 01',
          mediaId: 7,
          episodes: [1]);
      await q.tick();
      final r = (await eps.watchRequests().first).single;
      expect(r.requestState, RequestState.waiting);
      expect(r.runBy, isNull);
      expect(fake.calls, isEmpty);
    });

    test('runs a request meant for it', () async {
      await eps.addRequest(
          kind: RequestKind.direct,
          link: 'https://example.org/Show%20-%2001.mkv',
          title: 'Show 01',
          mediaId: 7,
          episodes: [1],
          runBy: 'phone');
      await q.tick();
      final r = (await eps.watchRequests().first).single;
      expect(r.requestState, RequestState.downloading);
      expect(r.runBy, 'phone');
      expect(fake.calls, contains('aria2.addUri'));
    });

    test('does nothing while held (in the background)', () async {
      await eps.addRequest(
          kind: RequestKind.direct,
          link: 'https://example.org/Show%20-%2001.mkv',
          title: 'Show 01',
          mediaId: 7,
          episodes: [1],
          runBy: 'phone');
      q.hold = true;
      await q.tick();
      expect((await eps.watchRequests().first).single.requestState,
          RequestState.waiting);
      expect(fake.calls, isEmpty);
    });
  });

  test('an engine that hangs never holds the queue', () async {
    // Moving a download to the PC and back: stopping it hung the iPhone's
    // engine, and the queue waited on it for ever ("waiting to start").
    final tmp = await Directory.systemTemp.createTemp('snyby_hang_');
    final db = AppDatabase.memory();
    addTearDown(() async {
      await db.close();
      await tmp.delete(recursive: true);
    });
    final repo = LibraryRepository(db, HlcClock('phone', nowMillis: () => _now),
        deviceId: 'phone', nowMillis: () => _now);
    final eps = EpisodeRepository(repo, nowMillis: () => _now);
    final engine = _HangingEngine();
    final q = AnimeDownloads(
      episodes: eps,
      aria2: () async => engine,
      animeRoot: p.join(tmp.path, 'Anime'),
      incomingRoot: p.join(tmp.path, 'incoming'),
      showTitle: (id) async => 'Show',
      takeUnclaimed: false,
      claimDelay: Duration.zero,
      engineTimeout: const Duration(milliseconds: 50),
    );
    final r = await eps.addRequest(
        kind: RequestKind.direct,
        link: 'https://example.org/Show%20-%2001.mkv',
        title: 'Show 01',
        mediaId: 7,
        episodes: [1],
        runBy: 'phone');
    await q.tick();
    expect((await eps.request(r.id))!.requestState, RequestState.downloading);

    // Let the PC download it: the iPhone lets go (its engine hangs).
    await eps.updateRequest(r.id,
        state: RequestState.waiting, clearRunBy: true);
    await q.tick();
    // Back on the iPhone: it starts again.
    await eps.updateRequest(r.id, runBy: 'phone');
    await q.tick();
    expect((await eps.request(r.id))!.requestState, RequestState.downloading);
    expect(engine.added, 2);
  });

  group('PhoneTorrentEngine links', () {
    late Directory tmp;
    late HttpServer server;
    late PhoneTorrentEngine engine;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('snyby_engine_');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final res = req.response;
        switch (req.uri.path) {
          case '/ep.mkv':
            res.headers.contentLength = 5;
            res.add([1, 2, 3, 4, 5]);
          case '/get':
            res.headers.contentType =
                ContentType('application', 'x-bittorrent');
            res.add(_torrent());
          case '/silent.mkv':
            res.headers.contentLength = 100;
            res.add([1, 2, 3]);
            await res.flush();
            await Future<void>.delayed(const Duration(seconds: 3));
          case '/unsized.mkv':
            // No length said: sent in chunks.
            res.bufferOutput = false;
            for (var i = 0; i < 4; i++) {
              res.add(List.filled(10, i));
              await res.flush();
            }
          case '/announced.mkv':
            res.headers.contentLength = 40;
            res.add(List.filled(40, 1));
          default:
            res.statusCode = 404;
        }
        try {
          await res.close();
        } on Object {
          // The engine went away.
        }
      });
      engine = PhoneTorrentEngine(
          metadataCache: p.join(tmp.path, 'meta'),
          linkStall: const Duration(milliseconds: 300),
          maxLinkBytes: 30);
    });
    tearDown(() async {
      await engine.close();
      await server.close(force: true);
      await tmp.delete(recursive: true);
    });

    Future<Aria2Status> settle(String gid) async {
      for (var i = 0; i < 100; i++) {
        final st = await engine.tellStatus(gid);
        if (st.status != 'active') return st;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      return engine.tellStatus(gid);
    }

    test('a direct link is saved in the folder', () async {
      final dir = p.join(tmp.path, 'r1');
      final gid = await engine.addUri(
          ['http://127.0.0.1:${server.port}/ep.mkv'], {'dir': dir});
      final st = await settle(gid);
      expect(st.status, 'complete');
      expect(st.totalLength, 5);
      expect(st.files.single.path, p.join(dir, 'ep.mkv'));
      expect(File(p.join(dir, 'ep.mkv')).readAsBytesSync(), [1, 2, 3, 4, 5]);
    });

    test('a link to a .torrent waits paused with its files', () async {
      final dir = p.join(tmp.path, 'r2');
      final gid = await engine.addUri(
          ['http://127.0.0.1:${server.port}/get'], {'dir': dir});
      final st = await settle(gid);
      expect(st.status, 'paused');
      expect(st.name, 'Show - 01.mkv');
      expect(st.files.single.index, 1);
      expect(st.files.single.length, 10);
      expect(p.basename(st.files.single.path), 'Show - 01.mkv');
      await engine.remove(gid);
      await expectLater(engine.tellStatus(gid),
          throwsA(isA<Aria2Exception>()
              .having((e) => e.message, 'message', contains('is not found'))));
    });

    test('a link that stops sending fails with a reason', () async {
      final gid = await engine.addUri(
          ['http://127.0.0.1:${server.port}/silent.mkv'],
          {'dir': p.join(tmp.path, 'r4')});
      final st = await settle(gid);
      expect(st.status, 'error');
      expect(st.errorMessage, contains('sent nothing'));
      expect(st.errorMessage, isNot(contains('Aria2Exception')));
    });

    test('a file larger than the cap is stopped', () async {
      final gid = await engine.addUri(
          ['http://127.0.0.1:${server.port}/unsized.mkv'],
          {'dir': p.join(tmp.path, 'r5')});
      final st = await settle(gid);
      expect(st.status, 'error');
      expect(st.errorMessage, contains('too large'));
    });

    test('a size said above the cap is refused at once', () async {
      final gid = await engine.addUri(
          ['http://127.0.0.1:${server.port}/announced.mkv'],
          {'dir': p.join(tmp.path, 'r6')});
      final st = await settle(gid);
      expect(st.status, 'error');
      expect(st.errorMessage, contains('too large'));
    });

    test('a failed link says why', () async {
      final gid = await engine.addUri(
          ['http://127.0.0.1:${server.port}/nothing'],
          {'dir': p.join(tmp.path, 'r3')});
      final st = await settle(gid);
      expect(st.status, 'error');
      expect(st.errorMessage, contains('404'));
    });
  });
}

/// An engine whose stop never ends, as the iPhone's could.
class _HangingEngine implements TorrentEngine {
  int added = 0;

  @override
  Future<String> addUri(List<String> uris, Map<String, String> options) async =>
      'g${++added}';

  @override
  Future<String> addTorrent(List<int> torrent, Map<String, String> options) async =>
      'g${++added}';

  @override
  Future<Aria2Status> tellStatus(String gid) async =>
      Aria2Status(gid: gid, status: 'active');

  @override
  Future<void> selectFiles(String gid, List<int> indexes) async {}

  @override
  Future<void> unpause(String gid) async {}

  @override
  Future<void> remove(String gid) => Completer<void>().future;
}
