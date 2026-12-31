import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/tv/catalog.dart';
import 'package:snyby/tv/cinemeta.dart';

/// Answers by a part of the address; everything asked is in [asked].
class _Fake implements CinemetaTransport {
  _Fake(this.answers);
  final Map<String, Object> answers;
  final asked = <String>[];

  @override
  Future<CinemetaResponse> get(Uri url) async {
    asked.add('$url');
    for (final MapEntry(:key, :value) in answers.entries) {
      if (!'$url'.contains(key)) continue;
      if (value is String) return (status: 200, body: value);
      if (value is int) return (status: value, body: 'nope');
      throw value;
    }
    return (status: 200, body: '{"metas":[]}');
  }
}

String fixture(String name) =>
    File('test/fixtures/tv/$name').readAsStringSync();

/// A series the way Cinemeta writes one.
Map<String, Object?> _series({Object? videos, Map<String, Object?>? with_}) => {
      'meta': {
        'id': 'tt11111111',
        'imdb_id': 'tt11111111',
        'type': 'series',
        'name': 'Harbor Lights',
        'releaseInfo': '2024–',
        'status': 'Continuing',
        'runtime': '49 min',
        'country': 'Ireland',
        'genres': ['Drama', 'Mystery'],
        'description': 'The keeper&apos;s ships\n are &quot;late&quot;.',
        'poster': 'https://images.metahub.space/poster/small/tt11111111/img',
        'background': 'https://elsewhere.example/b.jpg',
        'videos': videos,
        ...?with_,
      },
    };

Map<String, Object?> _ep(Object? season, Object? number, [String name = '']) =>
    {
      'season': season,
      'number': number,
      'name': name,
      'firstAired': '2024-0${number is int && number < 10 ? number : 1}'
          '-05T05:00:00.000Z',
      'thumbnail': 'https://episodes.metahub.space/tt11111111/1/1/w780.jpg',
    };

/// What a search for "sintel" gives, with the film added where a wider
/// catalog would have it: Cinemeta's own answer leaves it out.
final _sintelResults = jsonEncode({
  'metas': [
    for (final (id, name, year) in [
      ('tt30094508', 'SinÉl', '2024'),
      ('tt9638668', 'Single Street', '2019'),
      ('tt1985949', 'The Angry Birds Movie', '2016'),
      ('tt1727587', 'Sintel', '2010'),
    ])
      {
        'id': id,
        'imdb_id': id,
        'type': 'movie',
        'name': name,
        'releaseInfo': year,
        'poster': 'https://images.metahub.space/poster/small/$id/img',
        'links': <Object>[],
      },
  ],
});

void main() {
  group('search', () {
    test('the title with exactly that name comes first', () async {
      final fake = _Fake({'/movie/': _sintelResults});
      final r = await CinemetaCatalog(transport: fake).search(' Sintel ');
      expect(r.first.id, 'tt1727587');
      expect(r.first.name, 'Sintel');
      expect(r.first.year, 2010);
      expect(r.first.kind, TvKind.movie);
      expect(isTvPictureUrl(r.first.posterUrl!), isTrue);
      expect(r, hasLength(4));
      expect(fake.asked, [
        'https://v3-cinemeta.strem.io/catalog/series/top/search=Sintel.json',
        'https://v3-cinemeta.strem.io/catalog/movie/top/search=Sintel.json',
      ]);
    });

    test('words stay words in the address', () async {
      final fake = _Fake({});
      await CinemetaCatalog(transport: fake).search('a/b?c&d é..');
      expect(fake.asked.first, endsWith('/search=a%2Fb%3Fc%26d%20%C3%A9...json'));
    });

    test('no words: nothing is asked', () async {
      final fake = _Fake({});
      expect(await CinemetaCatalog(transport: fake).search('  '), isEmpty);
      expect(fake.asked, isEmpty);
    });

    test('an IMDb link or number finds a title the search misses', () async {
      for (final words in [
        'tt1727587',
        'https://www.imdb.com/title/tt1727587/?ref_=nv_sr_srsg_0',
      ]) {
        final fake = _Fake(
            {'/meta/series/': '{"meta":{}}', '/meta/movie/': fixture('sintel.json')});
        final r = await CinemetaCatalog(transport: fake).search(words);
        expect((r.single.id, r.single.kind, r.single.name),
            ('tt1727587', TvKind.movie, 'Sintel'));
        expect(fake.asked.where((u) => u.contains('/catalog/')), isEmpty);
      }
      // The film's page answered to a question about a series.
      final both = _Fake({'/meta/': fixture('sintel.json')});
      expect((await CinemetaCatalog(transport: both).search('tt1727587'))
          .single.kind, TvKind.movie);
      final none = _Fake({'/meta/': 404});
      expect(await CinemetaCatalog(transport: none).search('tt1727587'),
          isEmpty);
    });

    test('nothing found', () async {
      expect(await CinemetaCatalog(transport: _Fake({})).search('zzq'), isEmpty);
    });

    test('series and movies in turn when no name is closer', () {
      TvFound f(String id, TvKind k, String n, [int? y]) =>
          TvFound(id: id, kind: k, name: n, year: y);
      final series = [
        f('tt00001', TvKind.series, 'Night Moths'),
        f('tt00002', TvKind.series, 'The Night Ferry'),
        f('tt00003', TvKind.series, 'Knightly'),
      ];
      final movies = [
        f('tt00004', TvKind.movie, 'Nightfall'),
        f('tt00005', TvKind.movie, 'Night', 1995),
        f('tt00006', TvKind.movie, 'Night Fever'),
        f('tt00001', TvKind.movie, 'Night Moths'), // the same title twice
      ];
      expect([
        for (final r in CinemetaCatalog.rank('night', [series, movies])) r.id
      ], [
        'tt00005', 'tt00001', 'tt00006', 'tt00002', 'tt00004', 'tt00003' //
      ]);
      expect(CinemetaCatalog.rank('Night 1995', [series, movies]).first.id,
          'tt00005');
    });

    test('one half failing leaves the other; both failing says so', () async {
      final half = _Fake({
        '/series/': const SocketException('no route'),
        '/movie/': _sintelResults,
      });
      expect(await CinemetaCatalog(transport: half).search('sintel'),
          isNotEmpty);
      final none = _Fake({'/': TimeoutException('slow')});
      await expectLater(CinemetaCatalog(transport: none).search('sintel'),
          throwsA(isA<TvCatalogUnavailable>()));
    });

    test('results without a usable id or name are left out', () async {
      final fake = _Fake({
        '/movie/': jsonEncode({
          'metas': [
            {'id': '../../etc', 'name': 'A'},
            {'id': 'my-1', 'name': 'B'},
            {'id': 'tt1234567', 'name': ''},
            {'id': 12, 'name': 'C'},
            'junk',
            {'id': 'tt7654321', 'name': 'D', 'poster': 'http://x.example/p'},
          ]
        })
      });
      final r = await CinemetaCatalog(transport: fake).search('x');
      expect(r.single.id, 'tt7654321');
      expect(r.single.posterUrl, isNull);
      expect(r.single.year, isNull);
    });
  });

  group('title', () {
    Future<TvTitleInfo?> read(Object answer,
            {TvKind kind = TvKind.series, String id = 'tt11111111'}) =>
        CinemetaCatalog(transport: _Fake({'/meta/': answer})).title(kind, id);

    test('a movie, as recorded', () async {
      final m = (await read(fixture('sintel.json'),
          kind: TvKind.movie, id: 'tt1727587'))!;
      expect(m.name, 'Sintel');
      expect(m.year, 2010);
      expect(m.runtime, 14);
      expect(m.country, 'Netherlands');
      expect(m.genres, ['Animation', 'Short', 'Fantasy']);
      expect(m.releasedAt, DateTime.utc(2010, 9, 26, 21));
      expect(m.summary, startsWith('The film follows a girl named Sintel'));
      expect(m.episodes, isEmpty);
    });

    test('a series: seasons in order, specials last, doubles once', () async {
      final s = (await read(jsonEncode(_series(videos: [
        _ep(0, 1, 'Recap'),
        _ep(2, 1, 'Back'),
        _ep(1, 2, 'Fog'),
        _ep(1, 1, 'Pilot'),
        _ep(1, 1, 'Pilot again'),
        _ep(1, 0),
        _ep(-1, 1),
        _ep('1', 3),
        _ep(1, null),
        'junk',
      ]))))!;
      expect([for (final e in s.episodes) '${e.season}x${e.number} ${e.name}'],
          ['1x1 Pilot', '1x2 Fog', '2x1 Back', '0x1 Recap']);
      expect(s.episodes[1].airsAt, DateTime.utc(2024, 2, 5, 5));
      expect(s.episodes.first.pictureUrl, isNotNull);
      expect(s.year, 2024);
      expect(s.airing, 'Continuing');
      // Entities read, spaces and lines joined.
      expect(s.summary, 'The keeper\'s ships are "late".');
      // A picture from somewhere else is not kept.
      expect(s.backgroundUrl, isNull);
      expect(s.posterUrl, isNotNull);
    });

    test('missing and strange fields leave the title readable', () async {
      final s = (await read(jsonEncode(_series(videos: null, with_: {
        'runtime': null,
        'genres': 'Drama',
        'description': 42,
        'status': '',
        'country': null,
        'releaseInfo': 'soon',
        'released': 'soon',
      }))))!;
      expect(s.name, 'Harbor Lights');
      expect(s.episodes, isEmpty);
      expect(s.genres, isEmpty);
      expect(s.summary, '');
      expect((s.runtime, s.airing, s.country, s.year, s.releasedAt),
          (null, null, null, null, null));
    });

    test('a very long summary is cut, never in half a character', () async {
      final s = (await read(jsonEncode(
          _series(with_: {'description': '😀' * 3000}))))!;
      expect(s.summary.length, lessThanOrEqualTo(CinemetaCatalog.maxSummary));
      expect(s.summary, endsWith('😀…'));
    });

    test('no such title: null', () async {
      expect(await read(404), isNull);
      expect(await read('{}'), isNull);
      expect(await read('{"meta":null}'), isNull);
      expect(await read('{"meta":{}}'), isNull);
      final fake = _Fake({});
      final c = CinemetaCatalog(transport: fake);
      expect(await c.title(TvKind.movie, 'my-123'), isNull);
      expect(await c.title(TvKind.movie, 'tt1/../../x'), isNull);
      expect(fake.asked, isEmpty);
    });

    test('anything else is "unavailable", never a crash', () async {
      for (final Object a in [
        500,
        429,
        '<html>',
        '[]',
        '{"meta":"x"}',
        jsonEncode(_series(with_: {'id': 'tt99999999'})),
        jsonEncode(_series(with_: {'name': null})),
        const HandshakeException('bad'),
        const HttpException('answer too large'),
        TimeoutException('slow'),
      ]) {
        await expectLater(read(a), throwsA(isA<TvCatalogUnavailable>()),
            reason: '$a');
      }
    });

    test('runtimes', () {
      expect(CinemetaCatalog.minutes('1h 36min'), 96);
      expect(CinemetaCatalog.minutes('2 h'), 120);
      expect(CinemetaCatalog.minutes('96 min'), 96);
      expect(CinemetaCatalog.minutes('N/A'), isNull);
    });
  });

  group('over the network', () {
    late HttpServer server;
    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        switch (req.uri.path) {
          case '/moved':
            req.response
              ..statusCode = HttpStatus.temporaryRedirect
              ..headers.set('location', '/there');
          case '/loop':
            req.response
              ..statusCode = HttpStatus.found
              ..headers.set('location', '/loop');
          case '/away':
            req.response
              ..statusCode = HttpStatus.found
              ..headers.set('location', 'http://elsewhere.example/x');
          case '/large':
            req.response.write('x' * 5000);
          default:
            req.response.write('é');
        }
        await req.response.close();
      });
    });
    tearDown(() => server.close(force: true));

    test('follows a redirect on its own domain only, and stops at the size',
        () async {
      final t = IoCinemetaTransport(
          maxBytes: 1000, allows: (u) => u.host == '127.0.0.1');
      addTearDown(t.close);
      Uri at(String p) => Uri.parse('http://127.0.0.1:${server.port}$p');
      expect((await t.get(at('/moved'))).body, 'é');
      for (final p in ['/loop', '/away', '/large']) {
        await expectLater(t.get(at(p)), throwsA(isA<HttpException>()),
            reason: p);
      }
    });

    test('only Cinemeta, over https', () {
      bool ok(String u) => IoCinemetaTransport.isCinemetaUrl(Uri.parse(u));
      expect(ok('https://v3-cinemeta.strem.io/x'), isTrue);
      expect(ok('https://cinemeta-live.strem.io/x'), isTrue);
      expect(ok('http://v3-cinemeta.strem.io/x'), isFalse);
      expect(ok('https://strem.io.example/x'), isFalse);
      expect(ok('https://evilstrem.io/x'), isFalse);
      expect(ok('https://v3-cinemeta.strem.io:8443/x'), isFalse);
    });
  });
}
