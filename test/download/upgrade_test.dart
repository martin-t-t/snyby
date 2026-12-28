import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/core/hashing.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/download/soulseek.dart';
import 'package:snyby/download/upgrade.dart';
import 'package:snyby/library/content_store.dart';
import 'package:snyby/library/importer.dart';
import 'package:snyby/library/tag_reader.dart';

const _lucky =
    UpgradeTarget(title: 'Get Lucky', artist: 'Daft Punk', durationMs: 369000);

SoulseekFile _file(String path,
        {int? length = 369,
        int? bitDepth,
        int? bitRate,
        bool? vbr,
        int size = 4000}) =>
    SoulseekFile(
        filename: path,
        size: size,
        lengthSeconds: length,
        bitDepth: bitDepth,
        bitRate: bitRate,
        variableBitRate: vbr);

SoulseekResponse _from(String user, List<SoulseekFile> files,
        {bool free = true, int speed = 1000000, int queue = 0}) =>
    SoulseekResponse(
        username: user,
        files: files,
        hasFreeUploadSlot: free,
        uploadSpeed: speed,
        queueLength: queue);

/// A fake slskd for the upgrade flow: one search answer; an enqueued file
/// is "downloaded" at once into [downloads] with [content].
class FakeUpgradeSlskd {
  FakeUpgradeSlskd(this.downloads);
  final Directory downloads;
  late HttpServer server;
  List<Map<String, Object?>> responses = [];

  /// The answer by search text, instead of [responses].
  List<Map<String, Object?>> Function(String text)? responsesFor;
  List<int> content = List.generate(4000, (i) => i % 251);
  String finalState = 'Completed, Succeeded';
  final enqueued = <String>[];
  final searches = <String>[];
  final transfers = <String, Map<String, Object?>>{};

  SlskdClient client() =>
      SlskdClient(Uri.parse('http://127.0.0.1:${server.port}/'), 'k');

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final path = req.uri.path;
      final body = await utf8.decoder.bind(req).join();
      Object? out;
      if (path == '/api/v0/searches' && req.method == 'POST') {
        searches.add((jsonDecode(body) as Map<String, dynamic>)['searchText']
            as String);
        out = jsonDecode(body);
      } else if (path.endsWith('/responses')) {
        out = responsesFor?.call(searches.last) ?? responses;
      } else if (path.startsWith('/api/v0/searches/') && req.method == 'GET') {
        out = {'isComplete': true};
      } else if (path.startsWith('/api/v0/transfers/downloads/') &&
          req.method == 'POST') {
        final user = Uri.decodeComponent(path.split('/').last);
        for (final f in (jsonDecode(body) as List<dynamic>)
            .cast<Map<String, dynamic>>()) {
          final remote = f['filename'] as String;
          enqueued.add('$user:$remote');
          final parts = remote.split(r'\');
          if (finalState == 'Completed, Succeeded') {
            final dest = File(p.join(downloads.path,
                parts[parts.length - 2], parts.last));
            await dest.create(recursive: true);
            await dest.writeAsBytes(content);
          }
          transfers[user] = {
            'username': user,
            'directories': [
              {
                'directory': parts.sublist(0, parts.length - 1).join(r'\'),
                'files': [
                  {
                    'id': 't-${enqueued.length}',
                    'filename': remote,
                    'state': finalState,
                    'size': f['size'],
                  },
                ],
              },
            ],
          };
        }
        req.response.statusCode = 201;
      } else if (path.startsWith('/api/v0/transfers/downloads/') &&
          req.method == 'GET') {
        final user = Uri.decodeComponent(path.split('/').last);
        out = transfers[user] ?? {'username': user, 'directories': <Object>[]};
      } else if (req.method == 'DELETE') {
        req.response.statusCode = 204;
      } else {
        req.response.statusCode = 404;
      }
      if (out != null) {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(out));
      }
      await req.response.close();
    });
  }
}

Map<String, Object?> _wire(String user, SoulseekFile f,
        {bool free = true, int speed = 1000000}) =>
    {
      'username': user,
      'hasFreeUploadSlot': free,
      'uploadSpeed': speed,
      'queueLength': 0,
      'files': [
        {
          'filename': f.filename,
          'size': f.size,
          'length': f.lengthSeconds,
          'bitDepth': f.bitDepth,
          'bitRate': f.bitRate,
          'isVariableBitRate': f.variableBitRate,
        },
      ],
    };

void main() {
  group('matching', () {
    test('words are normalized', () {
      expect(normalizedWords('Beyoncé – Halo (feat. X) [Live]'),
          ['beyonce', 'halo', 'live']);
    });

    test('formats: FLAC 16/24-bit, MP3 320 CBR or V0', () {
      const flac = UpgradeQuality.flac;
      expect(formatOf(_file('a.flac', bitDepth: 24), flac),
          CandidateFormat.flac24);
      expect(formatOf(_file('a.flac', bitDepth: 16), flac),
          CandidateFormat.flac16);
      expect(formatOf(_file('a.flac', bitDepth: 32), flac), isNull);
      expect(formatOf(_file('a.flac'), UpgradeQuality.mp3), isNull);
      expect(formatOf(_file('a.mp3', bitRate: 320), flac),
          CandidateFormat.mp3Cbr320);
      expect(formatOf(_file('a.mp3', bitRate: 256), flac), isNull);
      expect(formatOf(_file('a.mp3', bitRate: 245, vbr: true), flac),
          CandidateFormat.mp3V0);
      expect(formatOf(_file('a.mp3', bitRate: 190, vbr: true), flac), isNull);
      expect(formatOf(_file('a.m4a', bitRate: 320), flac), isNull);
      expect(formatOf(_file('a.mp3', bitRate: 320), UpgradeQuality.off),
          isNull);
    });

    test('title, artist and length must match', () {
      expect(
          matchesTarget(
              _file(r'Music\Daft Punk\RAM\08 - Get Lucky.flac'), _lucky),
          isTrue);
      expect(
          matchesTarget(
              _file(r'Music\RAM\08 - Daft Punk - Get Lucky.flac'), _lucky),
          isTrue);
      expect(
          matchesTarget(_file(r'Music\Daft Punk\RAM\08 - Get Lucky.flac',
              length: 373), _lucky),
          isFalse); // 4 s off
      expect(matchesTarget(_file(r'Music\Daft Punk\RAM\08 - Get Lucky.flac',
          length: null), _lucky), isFalse);
      expect(matchesTarget(_file(r'Music\RAM\08 - Get Lucky.flac'), _lucky),
          isFalse); // no artist
      expect(matchesTarget(_file(r'Music\Daft Punk\RAM\08 - Lose Yourself.flac'),
          _lucky), isFalse);
    });

    test('other versions are refused unless the title says so', () {
      expect(
          matchesTarget(
              _file(r'Daft Punk\Get Lucky (Live).flac'), _lucky),
          isFalse);
      expect(
          matchesTarget(
              _file(r'Daft Punk\Get Lucky (Radio Edit).flac'), _lucky),
          isFalse);
      const live = UpgradeTarget(
          title: 'Get Lucky (Live)', artist: 'Daft Punk', durationMs: 369000);
      expect(
          matchesTarget(_file(r'Daft Punk\Get Lucky (Live).flac'), live),
          isTrue);
    });

    const mask = UpgradeTarget(
        title: 'Beneath the Mask',
        artist: 'Shoji Meguro',
        album: 'Persona 5 Original Soundtrack',
        durationMs: 369000);

    test('searches: artist and title, then album and title', () {
      expect(searchTexts(mask),
          ['Shoji Meguro Beneath the Mask', 'Persona 5 Beneath the Mask']);
      expect(searchTexts(_lucky), ['Daft Punk Get Lucky']);
      // Albums that name nothing: a single, a compilation, a year.
      for (final album in ['Get Lucky', 'Greatest Hits', '1989', 'OST']) {
        expect(
            searchTexts(UpgradeTarget(
                title: 'Get Lucky',
                artist: 'Daft Punk',
                album: album,
                durationMs: 369000)),
            hasLength(1),
            reason: album);
      }
    });

    test('guests are left out of the search and the match', () {
      expect(withoutGuests('Get Lucky (feat. Pharrell Williams)'), 'Get Lucky');
      expect(withoutGuests('Get Lucky [ft. Pharrell]'), 'Get Lucky');
      expect(withoutGuests('Get Lucky feat. Pharrell'), 'Get Lucky');
      expect(withoutGuests('Left Behind (Soft Mix)'), 'Left Behind (Soft Mix)');
      const guest = UpgradeTarget(
          title: 'Get Lucky ft. Pharrell',
          artist: 'Daft Punk',
          durationMs: 369000);
      expect(searchTexts(guest), ['Daft Punk Get Lucky']);
      expect(matchesTarget(_file(r'Daft Punk\RAM\Get Lucky.flac'), guest),
          isTrue);
    });

    test('a soundtrack without its composer matches by its album', () {
      expect(
          matchesTarget(
              _file(r'Games\Persona 5 OST\1-05 Beneath the Mask.flac'), mask),
          isTrue);
      for (final path in [
        r'Games\Persona 4 OST\1-07 Beneath the Mask.flac',
        r'Games\Beneath the Mask.flac',
        r'Games\Persona 5 Piano Covers\Beneath the Mask.flac',
        r'Games\Persona 5 OST\Beneath the Mask (Instrumental).flac',
      ]) {
        expect(matchesTarget(_file(path), mask), isFalse, reason: path);
      }
      expect(
          matchesTarget(
              _file(r'Persona 5 OST\Beneath the Mask.flac', length: 380),
              mask),
          isFalse);
    });

    test('ranking: format, free slot, speed', () {
      final ranked = rankCandidates([
        _from('mp3', [_file(r'Daft Punk\Get Lucky.mp3', bitRate: 320)]),
        _from('slow', [_file(r'Daft Punk\Get Lucky.flac', bitDepth: 16)],
            speed: 10),
        _from('busy', [_file(r'Daft Punk\Get Lucky.flac', bitDepth: 16)],
            free: false, speed: 99999999),
        _from('fast', [_file(r'Daft Punk\Get Lucky.flac', bitDepth: 16)],
            speed: 5000000),
        _from('hires', [_file(r'Daft Punk\Get Lucky.flac', bitDepth: 24)],
            free: false),
        _from('live', [_file(r'Daft Punk\Get Lucky (Live).flac')]),
      ], _lucky, UpgradeQuality.flac);
      expect(ranked.map((c) => c.response.username),
          ['hires', 'fast', 'slow', 'busy', 'mp3']);
    });

    test('MP3 wanted: FLAC is never picked', () {
      final ranked = rankCandidates([
        _from('flac', [_file(r'Daft Punk\Get Lucky.flac', bitDepth: 16)]),
        _from('mp3', [_file(r'Daft Punk\Get Lucky.mp3', bitRate: 320)]),
      ], _lucky, UpgradeQuality.mp3);
      expect(ranked.map((c) => c.response.username), ['mp3']);
    });

    test('quality preference parsing and defaults', () {
      expect(UpgradeQuality.parse('off', fallback: UpgradeQuality.flac),
          UpgradeQuality.off);
      expect(UpgradeQuality.parse(null, fallback: UpgradeQuality.mp3),
          UpgradeQuality.mp3);
      expect(UpgradeQuality.defaultFor(mobile: false), UpgradeQuality.flac);
      expect(UpgradeQuality.defaultFor(mobile: true), UpgradeQuality.mp3);
    });
  });

  group('service', () {
    late Directory tmp;
    late AppDatabase db;
    late LibraryRepository repo;
    late ContentStore store;
    late Importer importer;
    late FakeUpgradeSlskd slskd;
    late SlskdClient client;
    late UpgradeService service;
    late DateTime now;
    var quality = UpgradeQuality.flac;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('snyby_upgrade_');
      db = AppDatabase.memory();
      now = DateTime.utc(2026, 12, 8, 12);
      repo = LibraryRepository(db, HlcClock('pc'), deviceId: 'pc',
          nowMillis: () => now.millisecondsSinceEpoch);
      store = ContentStore(p.join(tmp.path, 'lib'));
      importer = Importer(
          db: db,
          repo: repo,
          store: store,
          tags: MetadataTagReader(),
          hasher: sha256File);
      slskd = FakeUpgradeSlskd(Directory(p.join(tmp.path, 'slskd', 'dl')));
      await slskd.start();
      client = slskd.client();
      quality = UpgradeQuality.flac;
      service = UpgradeService(
        repo: repo,
        importer: importer,
        client: () async => SlskdSource(client,
            downloadsDir: () => slskd.downloads.path,
            pollEvery: const Duration(milliseconds: 5)),
        jobsRoot: Directory(p.join(tmp.path, 'jobs')),
        quality: () async => quality,
        now: () => now,
        searchTimeout: const Duration(milliseconds: 50),
        transferTimeout: const Duration(seconds: 2),
      );
    });
    tearDown(() async {
      client.close();
      await slskd.server.close(force: true);
      await db.close();
      await tmp.delete(recursive: true);
    });

    /// A song downloaded from YouTube: an Opus file in the store, resolved
    /// from its wanted song and in a playlist.
    Future<(Track, String)> downloaded({String album = ''}) async {
      final src = File(p.join(tmp.path, 'yt.opus'));
      await src.writeAsBytes(List.generate(3000, (i) => (i * 7) % 256));
      final r = await importer.importFile(src.path, moveIntoStore: true);
      final w = await repo.addWanted(NewWanted(
          sourceKey: 'ytm:abcdefghijk',
          title: 'Get Lucky',
          artist: 'Daft Punk',
          album: album,
          durationMs: 369000));
      await repo.resolveWanted(w.id, r.trackId!);
      final pl = await repo.createPlaylist('Mix');
      await repo.addToPlaylist(pl.id, r.trackId!);
      return ((await repo.trackById(r.trackId!))!, pl.id);
    }

    test('a FLAC copy replaces the file and keeps the track', () async {
      final (before, playlist) = await downloaded();
      final oldFile = File(store.objectPath(before.contentHash, 'opus'));
      expect(await oldFile.exists(), isTrue);
      slskd.responses = [
        _wire('alice',
            _file(r'Music\Daft Punk\RAM\08 Get Lucky.flac', bitDepth: 16)),
      ];

      expect(await service.runOnce(), 1);
      expect(slskd.searches.single, 'Daft Punk Get Lucky');
      final after = (await repo.trackById(before.id))!;
      final newHash = sha256.convert(slskd.content).toString();
      expect(after.contentHash, newHash);
      expect(after.originalHash, before.contentHash);
      expect(after.fileExt, 'flac');
      expect(after.title, before.title);
      expect(await File(store.objectPath(newHash, 'flac')).exists(), isTrue);
      expect(await oldFile.exists(), isFalse);
      final files = await db.select(db.localFiles).get();
      expect(files.single.contentHash, newHash);
      final tracks = await repo.watchPlaylistTracks(playlist).first;
      expect(tracks.single.track.id, before.id);
      // slskd's copy is gone; it is never upgraded twice.
      expect(slskd.downloads.listSync(recursive: true).whereType<File>(),
          isEmpty);
      expect(await service.eligible(quality), isEmpty);
    });

    test("slskd: the peer's file name cannot leave the job folder", () async {
      // Names Windows cannot create: the fake slskd writes them on Linux.
      final source = SlskdSource(client,
          downloadsDir: () => slskd.downloads.path,
          pollEvery: const Duration(milliseconds: 5));
      final into = Directory(p.join(tmp.path, 'job'));
      for (final (remote, local) in [
        (r'Music\Album\C:x.flac', 'Cx.flac'),
        (r'Music\Album\x.flac:ads', 'x.flacads'),
        (r'Music\Album\CON.flac', 'CON_.flac'),
        (r'Music\Album\y.flac. ', 'y.flac'),
      ]) {
        final got = await source.download('alice', _file(remote),
            into: into, timeout: const Duration(seconds: 2));
        expect(got, isNotNull, reason: remote);
        expect(p.equals(p.dirname(got!.path), into.path), isTrue,
            reason: remote);
        expect(p.basename(got.path), local, reason: remote);
      }
    }, skip: Platform.isWindows);

    test('nothing by artist: the album is searched too', () async {
      await downloaded(album: 'Random Access Memories');
      slskd.responsesFor = (text) => text.startsWith('Random')
          ? [
              _wire(
                  'alice',
                  _file(r'Music\Random Access Memories\08 Get Lucky.flac',
                      bitDepth: 16)),
            ]
          : [];
      expect(await service.runOnce(), 1);
      expect(slskd.searches,
          ['Daft Punk Get Lucky', 'Random Access Memories Get Lucky']);
    });

    test('found by artist: the album is not searched', () async {
      await downloaded(album: 'Random Access Memories');
      slskd.responses = [
        _wire('alice', _file(r'Daft Punk\RAM\Get Lucky.flac', bitDepth: 16)),
      ];
      expect(await service.runOnce(), 1);
      expect(slskd.searches, ['Daft Punk Get Lucky']);
    });

    test('no match: tried again only the next day', () async {
      await downloaded();
      slskd.responses = [
        _wire('bob', _file(r'Daft Punk\Get Lucky (Live).flac', bitDepth: 16)),
      ];
      expect(await service.runOnce(), 0);
      expect(slskd.enqueued, isEmpty);
      expect(await service.eligible(quality), isEmpty);
      now = now.add(const Duration(hours: 25));
      expect(await service.eligible(quality), hasLength(1));
    });

    test('a failed transfer moves on to the next candidate', () async {
      final (before, _) = await downloaded();
      slskd.finalState = 'Completed, Errored';
      slskd.responses = [
        _wire('a', _file(r'Daft Punk\RAM\Get Lucky.flac', bitDepth: 24)),
        _wire('b', _file(r'Daft Punk\RAM\Get Lucky.flac', bitDepth: 16)),
      ];
      expect(await service.runOnce(), 0);
      expect(slskd.enqueued, [
        r'a:Daft Punk\RAM\Get Lucky.flac',
        r'b:Daft Punk\RAM\Get Lucky.flac',
      ]);
      expect((await repo.trackById(before.id))!.originalHash, isNull);
    });

    test('off, or no Soulseek: nothing happens', () async {
      await downloaded();
      quality = UpgradeQuality.off;
      expect(await service.runOnce(), 0);
      expect(slskd.searches, isEmpty);
      quality = UpgradeQuality.flac;
      final none = UpgradeService(
        repo: repo,
        importer: importer,
        client: () async => null,
        jobsRoot: Directory(p.join(tmp.path, 'jobs')),
        quality: () async => quality,
      );
      expect(await none.runOnce(), 0);
    });

    test('songs not from a search are left alone', () async {
      final src = File(p.join(tmp.path, 'mine.mp3'));
      await src.writeAsBytes(List.generate(3000, (i) => i % 256));
      await importer.importFile(src.path);
      expect(await service.eligible(quality), isEmpty);
    });
  });
}
