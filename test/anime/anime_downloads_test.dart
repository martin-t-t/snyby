import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/anime/anime_downloads.dart';
import 'package:snyby/anime/aria2.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/episode_repository.dart';
import 'package:snyby/data/repo/library_repository.dart';

const _now = 1765400000000;

/// Just enough of aria2: magnets become a paused download once their
/// files are known; [finish] writes the selected files and completes it.
class FakeAria2 implements Aria2Rpc {
  final downloads = <String, Map<String, Object?>>{};
  final calls = <String>[];

  /// Files a magnet holds: name → size.
  Map<String, int> magnetFiles = const {};
  var _n = 0;

  String _gid() => (++_n).toRadixString(16).padLeft(16, '0');

  @override
  Future<Object?> call(String method, List<Object?> params) async {
    calls.add(method);
    switch (method) {
      case 'aria2.addUri':
        final uri = (params[0]! as List<Object?>).single! as String;
        final dir = (params[1]! as Map<String, String>)['dir']!;
        final gid = _gid();
        if (uri.startsWith('magnet:')) {
          final real = _gid();
          downloads[real] = {
            'status': 'paused',
            'dir': dir,
            'files': [
              for (final (i, e) in magnetFiles.entries.indexed)
                {'index': '${i + 1}', 'path': p.join(dir, e.key), 'length': '${e.value}', 'selected': 'true'}
            ],
          };
          downloads[gid] = {'status': 'complete', 'followedBy': [real], 'files': <Object?>[]};
        } else {
          downloads[gid] = {
            'status': 'active',
            'dir': dir,
            'files': [
              {'index': '1', 'path': p.join(dir, p.basename(uri)), 'length': '10', 'selected': 'true'}
            ],
          };
        }
        return gid;
      case 'aria2.tellStatus':
        final d = downloads[params[0]! as String]!;
        final files = (d['files']! as List<Object?>).cast<Map<String, String>>();
        final total = files
            .where((f) => f['selected'] == 'true')
            .fold<int>(0, (a, f) => a + int.parse(f['length']!));
        return {
          'gid': params[0],
          'status': d['status'],
          'totalLength': '$total',
          'completedLength': d['status'] == 'complete' ? '$total' : '${total ~/ 2}',
          'followedBy': d['followedBy'] ?? <String>[],
          'files': files,
          if (d['error'] != null) 'errorMessage': d['error'],
        };
      case 'aria2.changeOption':
        final d = downloads[params[0]! as String]!;
        final sel = ((params[1]! as Map<String, String>)['select-file']!)
            .split(',')
            .toSet();
        for (final f in (d['files']! as List<Object?>).cast<Map<String, String>>()) {
          f['selected'] = sel.contains(f['index']) ? 'true' : 'false';
        }
        return 'OK';
      case 'aria2.unpause':
        downloads[params[0]! as String]!['status'] = 'active';
        return params[0];
      case 'aria2.forceRemove':
      case 'aria2.removeDownloadResult':
        downloads[params[0]! as String]?['status'] = 'removed';
        return 'OK';
    }
    throw Aria2Exception('unknown $method');
  }

  /// The real (not metadata) download, active.
  String activeGid() => downloads.entries
      .firstWhere((e) => e.value['status'] == 'active')
      .key;

  /// Writes the selected files and completes [gid].
  void finish(String gid) {
    final d = downloads[gid]!;
    for (final f in (d['files']! as List<Object?>).cast<Map<String, String>>()) {
      if (f['selected'] != 'true') continue;
      File(f['path']!)
        ..createSync(recursive: true)
        ..writeAsBytesSync(List.filled(int.parse(f['length']!), 1));
    }
    d['status'] = 'complete';
  }
}

void main() {
  late Directory tmp;
  late AppDatabase db;
  late EpisodeRepository eps;
  late FakeAria2 fake;
  late AnimeDownloads q;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('snyby_dl_');
    db = AppDatabase.memory();
    final repo = LibraryRepository(db, HlcClock('pc', nowMillis: () => _now),
        deviceId: 'pc', nowMillis: () => _now);
    eps = EpisodeRepository(repo, nowMillis: () => _now);
    fake = FakeAria2();
    final client = Aria2Client(fake);
    q = AnimeDownloads(
      episodes: eps,
      aria2: () async => client,
      animeRoot: p.join(tmp.path, 'Anime'),
      incomingRoot: p.join(tmp.path, 'incoming'),
      showTitle: (id) async => id == 7 ? 'Tidewater Signal: Act?' : null,
    );
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  Future<AnimeRequest> only() async => (await eps.watchRequests().first).single;

  test('a batch magnet downloads only the episode asked for and files it',
      () async {
    fake.magnetFiles = {
      '[G] Tidewater Signal - 05 [1080p].mkv': 100,
      '[G] Tidewater Signal - 06 [1080p].mkv': 200,
      'readme.txt': 1,
    };
    await eps.addRequest(
        kind: RequestKind.magnet,
        link: 'magnet:?xt=urn:btih:${'a' * 40}',
        title: 'Tidewater Signal batch',
        mediaId: 7,
        episodes: [6]);

    await q.tick(); // added
    expect((await only()).requestState, RequestState.downloading);
    expect((await only()).runBy, 'pc');
    await q.tick(); // the metadata became the real download
    await q.tick(); // files picked, unpaused
    final gid = fake.activeGid();
    final files = (fake.downloads[gid]!['files']! as List<Object?>)
        .cast<Map<String, String>>();
    expect([for (final f in files) f['selected']], ['false', 'true', 'false']);

    await q.tick(); // progress
    expect((await only()).share, closeTo(.5, 1e-9));

    fake.finish(gid);
    await q.tick(); // done
    final r = await only();
    expect(r.requestState, RequestState.done);
    final f = (await eps.fileHere(7, 6))!;
    expect(f.path,
        p.join(tmp.path, 'Anime', 'Tidewater Signal Act', 'Tidewater Signal Act - 06.mkv'));
    expect(File(f.path).lengthSync(), 200);
    expect(f.source, 'link');
    expect(Directory(p.join(tmp.path, 'incoming', r.id)).existsSync(), isFalse);
  });

  test('a torrent without the episode fails with a reason', () async {
    fake.magnetFiles = {'[G] Tidewater Signal - 05.mkv': 100};
    await eps.addRequest(
        kind: RequestKind.magnet,
        link: 'magnet:?xt=urn:btih:${'b' * 40}',
        title: 'x',
        mediaId: 7,
        episodes: [9]);
    await q.tick();
    await q.tick();
    await q.tick();
    final r = await only();
    expect(r.requestState, RequestState.failed);
    expect(r.error, contains('None of the episodes'));
  });

  test('at most two at a time; the third waits', () async {
    for (var i = 0; i < 3; i++) {
      await eps.addRequest(
          kind: RequestKind.direct,
          link: 'https://example.org/$i.mkv',
          title: '$i',
          mediaId: 7,
          episodes: [i + 1]);
    }
    await q.tick();
    final states = [
      for (final r in await eps.watchRequests().first) r.requestState
    ];
    expect(states.where((s) => s == RequestState.downloading), hasLength(2));
    expect(states.where((s) => s == RequestState.waiting), hasLength(1));
  });

  test('a direct link for one episode is filed under it', () async {
    await eps.addRequest(
        kind: RequestKind.direct,
        link: 'https://example.org/video.mp4',
        title: 'ep 3',
        mediaId: 7,
        episodes: [3]);
    await q.tick();
    fake.finish(fake.activeGid());
    await q.tick();
    expect((await eps.fileHere(7, 3))!.path, endsWith('Tidewater Signal Act - 03.mp4'));
  });

  test('aria2 errors fail the request; retry puts it back', () async {
    await eps.addRequest(
        kind: RequestKind.direct,
        link: 'https://example.org/a.mkv',
        title: 'a',
        mediaId: 7,
        episodes: [1]);
    await q.tick();
    final gid = fake.activeGid();
    fake.downloads[gid]!
      ..['status'] = 'error'
      ..['error'] = 'No peers';
    await q.tick();
    var r = await only();
    expect(r.requestState, RequestState.failed);
    expect(r.error, 'No peers');
    await q.retry(r.id);
    r = await only();
    expect(r.requestState, RequestState.waiting);
    expect(r.error, isNull);
  });

  test('requests another device runs are left alone', () async {
    final r = await eps.addRequest(
        kind: RequestKind.direct, link: 'https://example.org/a.mkv', title: 'a');
    await eps.updateRequest(r.id, runBy: 'other-pc');
    await q.tick();
    expect(fake.calls, isNot(contains('aria2.addUri')));
  });

  test('stop and remove', () async {
    final r = await eps.addRequest(
        kind: RequestKind.direct, link: 'https://example.org/a.mkv', title: 'a');
    await q.tick();
    await q.stop(r.id);
    expect((await only()).requestState, RequestState.stopped);
    await q.remove(r.id);
    expect(await eps.watchRequests().first, isEmpty);
  });

  group('helpers', () {
    test('pickFiles', () {
      Aria2File f(int i, String name) => Aria2File(
          index: i, path: name, length: 1, completedLength: 0, selected: true);
      final files = [
        f(1, 'Show - 01.mkv'),
        f(2, 'Show - 02.mkv'),
        f(3, 'Show - 02.ass'),
        f(4, 'Extras/NCOP.mkv'),
      ];
      expect([for (final x in AnimeDownloads.pickFiles(files, [2])) x.index], [2]);
      expect([for (final x in AnimeDownloads.pickFiles(files, const [])) x.index],
          [1, 2, 4]);
      expect(
          [for (final x in AnimeDownloads.pickFiles([f(1, 'movie.mkv')], [5])) x.index],
          [1]);
    });

    test('safeName', () {
      expect(safeName('Re: Life? <2>'), 'Re Life 2');
      expect(safeName('Show...'), 'Show');
      expect(safeName('  '), 'Show');
    });

    test('aria2 listens on localhost only, with a secret, no seeding', () {
      final a = aria2Args(
          port: 6800,
          secret: 's3cret',
          dir: 'D',
          sessionDir: 'S',
          settings: const TorrentSettings());
      expect(a, containsAll([
        '--enable-rpc=true',
        '--rpc-listen-all=false',
        '--rpc-listen-port=6800',
        '--rpc-secret=s3cret',
        '--pause-metadata=true',
        '--max-concurrent-downloads=2',
        '--seed-time=0',
      ]));
      final b = aria2Args(
          port: 1,
          secret: 's',
          dir: 'D',
          sessionDir: 'S',
          settings: const TorrentSettings(seedRatio: 1, downloadKiBs: 500));
      expect(b, containsAll(['--seed-ratio=1.0', '--max-overall-download-limit=500K']));
      expect(b, isNot(contains('--seed-time=0')));
    });

    test('torrent settings are kept as prefs', () async {
      final prefs = <String, String>{};
      await TorrentPrefs.save((k, v) async => prefs[k] = v,
          const TorrentSettings(downloadKiBs: 100, uploadKiBs: 20, seedRatio: 1));
      final s = await TorrentPrefs.load((k) async => prefs[k]);
      expect(s.downloadKiBs, 100);
      expect(s.uploadKiBs, 20);
      expect(s.seedRatio, 1);
      final none = await TorrentPrefs.load((k) async => null);
      expect(none.seedRatio, 0);
    });
  });
}
