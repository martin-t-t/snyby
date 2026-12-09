import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/download/fetcher.dart';
import 'package:snyby/library/musicbrainz.dart';

void main() {
  late HttpServer server;
  final requests = <HttpRequest>[];
  final body = File('test/fixtures/musicbrainz/recording_search.json')
      .readAsStringSync();

  setUp(() async {
    requests.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) {
      requests.add(r);
      r.response
        ..headers.contentType = ContentType.json
        ..write(body);
      r.response.close();
    });
  });
  tearDown(() => server.close(force: true));

  MusicBrainz client({List<Duration>? slept, DateTime Function()? now}) =>
      MusicBrainz(IoFetcher(userAgent: musicBrainzUserAgent),
          base: Uri.parse('http://127.0.0.1:${server.port}'),
          now: now,
          sleep: (d) async => slept?.add(d));

  test('searches by title and artist with the SnyBy User-Agent', () async {
    await client().search(title: 'Midnight "City"', artist: 'M83');
    final r = requests.single;
    expect(r.uri.path, '/ws/2/recording');
    expect(r.uri.queryParameters['query'],
        r'recording:"Midnight \"City\"" AND artist:"M83"');
    expect(r.uri.queryParameters['fmt'], 'json');
    expect(r.headers.value(HttpHeaders.userAgentHeader),
        matches(RegExp(r'^SnyBy/\d+\.\d+\.\d+ \( https://github\.com/martin-t-t/snyby \)$')));
  });

  test('the length within 3 s weighs most; the album release is preferred',
      () async {
    final m = await client()
        .search(title: 'Midnight City', artist: 'M83', durationMs: 244000);
    expect(m.map((x) => x.recordingId), ['rec-album', 'rec-live', 'rec-remix']);
    final best = m.first;
    expect(best.score, 98); // 0.4 × 96 + 60
    expect(best.album, "Hurry Up, We're Dreaming");
    expect(best.albumArtist, 'M83');
    expect(best.trackNo, 2);
    expect(best.discNo, 1);
    expect(best.year, 2011);
    expect(best.coverUrl.toString(),
        'https://coverartarchive.org/release/rel-album/front-500');
    expect(m.last.artist, 'M83 & Eric Prydz');
    expect(m.last.coverUrl, isNull);
  });

  test('scores', () {
    expect(MusicBrainz.score(100, 200000, 201000), 100);
    expect(MusicBrainz.score(100, 200000, 240000), 40);
    expect(MusicBrainz.score(50, null, 200000), 50);
    expect(MusicBrainz.score(100, 200000, 216500), 70); // halfway
  });

  test('at most one request per second', () async {
    final slept = <Duration>[];
    var t = DateTime(2026, 12, 9, 10);
    final mb = client(slept: slept, now: () => t);
    await mb.search(title: 'a');
    t = t.add(const Duration(milliseconds: 300));
    await mb.search(title: 'b');
    t = t.add(const Duration(seconds: 2));
    await mb.search(title: 'c');
    expect(slept, [const Duration(milliseconds: 700)]);
    expect(requests, hasLength(3));
  });

  test('offline: "MusicBrainz is not reachable"', () async {
    final port = server.port;
    await server.close(force: true);
    final mb = MusicBrainz(IoFetcher(timeout: const Duration(seconds: 2)),
        base: Uri.parse('http://127.0.0.1:$port'));
    await expectLater(
        mb.search(title: 'x'),
        throwsA(isA<MusicBrainzException>().having(
            (e) => e.message, 'message', 'MusicBrainz is not reachable')));
  });

  test('a broken answer is an error, not a crash', () async {
    final mb = MusicBrainz(_Text('<html>busy</html>'));
    await expectLater(mb.search(title: 'x'), throwsA(isA<MusicBrainzException>()));
  });

  test('a malformed answer is a MusicBrainzException, never a TypeError',
      () async {
    for (final text in ['[1, 2]', '{"recordings": "none"}', '"text"']) {
      await expectLater(MusicBrainz(_Text(text)).search(title: 'x'),
          throwsA(isA<MusicBrainzException>()), reason: text);
    }
  });

  test('malformed recordings are skipped, the good ones kept', () async {
    const text = '{"recordings": ['
        '7, {"title": "no id"}, {"id": 5},'
        '{"id": "ok", "title": 3, "length": "long", "score": "high",'
        ' "artist-credit": [1, {"name": 2, "joinphrase": null}],'
        ' "releases": [{"id": 9, "media": "x", "release-group": []},'
        '  {"title": "Album", "date": 2011, "media": [{"position": "1",'
        '   "track": [{"number": "4"}]}]}]}]}';
    final m = await MusicBrainz(_Text(text)).search(title: 'x');
    expect(m.single.recordingId, 'ok');
    expect(m.single.title, '');
    expect(m.single.lengthMs, isNull);
    expect(m.single.year, isNull);
  });
}

class _Text implements Fetcher {
  _Text(this.text);
  final String text;
  @override
  Future<String> getText(Uri uri, {int? maxBytes}) async => text;
  @override
  Future<String> download(Uri uri, File into,
          {void Function(int received, int? total)? onProgress, int? maxBytes}) =>
      throw UnimplementedError();
}
