import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/anime/anilist.dart';

/// Answers each POST with the next recorded response; keeps the bodies.
class FakeTransport implements AniListTransport {
  FakeTransport(this.responses);

  final List<Object> responses;
  final sent = <Map<String, dynamic>>[];

  @override
  Future<AniListResponse> post(String jsonBody) async {
    sent.add(jsonDecode(jsonBody) as Map<String, dynamic>);
    final r = responses.removeAt(0);
    if (r is Exception) throw r;
    return r as AniListResponse;
  }
}

AniListResponse ok(String body) =>
    (status: 200, body: body, retryAfter: null);

void main() {
  final watching =
      File('test/fixtures/anilist/watching.json').readAsStringSync();

  test('parses the Watching list, newest first, one row per show', () async {
    final t = FakeTransport([ok(watching)]);
    final list = await AniListClient(transport: t).watching(' kaito ');

    expect(t.sent.single['variables'], {'userName': 'kaito'});
    expect(t.sent.single['query'], contains('status_in: [CURRENT, REPEATING]'));
    expect(list.map((e) => e.mediaId), [900002, 900001]);

    final tide = list[1];
    expect(tide.title, 'Tidewater Signal');
    expect(tide.titleRomaji, 'Shiosai no Shingou');
    expect(tide.titleNative, '潮騒の信号');
    expect(tide.synonyms, ['Tidewater']);
    expect(tide.idMal, 700001);
    expect(tide.progress, 5);
    expect(tide.episodes, 12);
    expect(tide.nextEpisode, 8);
    expect(tide.nextAiringAt,
        DateTime.fromMillisecondsSinceEpoch(1765600000000, isUtc: true));
    expect(tide.aired, 7);
    expect(tide.toWatch, 2);
    expect(tide.coverUrl, 'https://example.invalid/cover/900001.jpg');
    expect(tide.color, '#2b3a6e');
    expect(tide.format, 'TV');
    expect(tide.duration, 24);

    final glass = list[0];
    expect(glass.title, 'Garasu no Niwa', reason: 'no English title');
    expect(glass.listStatus, 'REPEATING');
    expect(glass.score, 8.5);
    expect(glass.aired, 22, reason: 'finished: every episode is out');
    expect(glass.toWatch, 2);
  });

  const found = '{"data":{"Page":{"media":[{"id":5,"title":'
      '{"romaji":"Kaze no Oto"},"episodes":12,"status":"FINISHED"}]}}}';

  test('a search finds shows nobody has progress in', () async {
    final t = FakeTransport([ok(found), ok(found)]);
    final client = AniListClient(transport: t);
    final e = (await client.search(' kaze ')).single;
    expect(t.sent.single['variables'], {'search': 'kaze'});
    expect(t.sent.single['query'], contains('isAdult: false'));
    expect((e.mediaId, e.title, e.progress, e.aired), (5, 'Kaze no Oto', 0, 12));
    expect((await client.show(5))!.mediaId, 5);
    expect(t.sent.last['variables'], {'id': 5});
  });

  test('a search AniList refuses or answers oddly is unavailable, at once',
      () async {
    for (final r in <Object>[
      (status: 429, body: '', retryAfter: const Duration(seconds: 60)),
      ok('{"data":null}'),
      ok('<html>'),
      const SocketException('no network'),
    ]) {
      await expectLater(
          AniListClient(
              transport: FakeTransport([r]),
              wait: (_) async => fail('waited')).search('kaze'),
          throwsA(isA<AniListUnavailable>()));
    }
  });

  test('an unknown user or a private list says so', () async {
    for (final body in [
      '{"errors":[{"message":"User not found","status":404}],"data":{"MediaListCollection":null}}',
      '{"errors":[{"message":"Private User","status":404}],"data":null}',
    ]) {
      final t = FakeTransport([(status: 404, body: body, retryAfter: null)]);
      await expectLater(AniListClient(transport: t).watching('nobody'),
          throwsA(isA<AniListPrivateOrUnknown>()));
    }
    await expectLater(AniListClient(transport: FakeTransport([])).watching('  '),
        throwsA(isA<AniListPrivateOrUnknown>()));
  });

  test('a 429 waits for Retry-After, then tries again', () async {
    final waits = <Duration>[];
    final t = FakeTransport([
      (status: 429, body: '{}', retryAfter: const Duration(seconds: 7)),
      ok(watching),
    ]);
    final list = await AniListClient(
        transport: t, wait: (d) async => waits.add(d)).watching('kaito');
    expect(waits, [const Duration(seconds: 7)]);
    expect(list, hasLength(2));
    expect(t.sent, hasLength(2));
  });

  test('keeps answering 429: gives up after a few tries', () async {
    const busy = (status: 429, body: '{}', retryAfter: null);
    final waits = <Duration>[];
    final t = FakeTransport([busy, busy, busy]);
    await expectLater(
        AniListClient(transport: t, wait: (d) async => waits.add(d))
            .watching('kaito'),
        throwsA(isA<AniListUnavailable>()));
    expect(waits, [const Duration(seconds: 60), const Duration(seconds: 60)]);
  });

  test('offline or a server error is "unavailable", not "private"',
      () async {
    await expectLater(
        AniListClient(
                transport: FakeTransport([const SocketException('no route')]))
            .watching('kaito'),
        throwsA(isA<AniListUnavailable>()));
    await expectLater(
        AniListClient(
                transport: FakeTransport(
                    [(status: 500, body: 'oops', retryAfter: null)]))
            .watching('kaito'),
        throwsA(isA<AniListUnavailable>()));
  });
}
