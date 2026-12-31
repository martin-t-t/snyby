import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/anime/anime_themes.dart';

/// Answers of the real AnimeThemes API, saved in December 2026.
String themesFixture(String name) =>
    File('test/fixtures/anime_themes/$name.json').readAsStringSync();

Map<String, Object?> _theme(int id, String type, String title,
        {int? sequence, String? artist, String? link, String? native}) =>
    {
      'id': id,
      'type': type,
      'sequence': sequence,
      'song': {
        'title': {'romaji': title, 'native': native},
        'staff': [
          if (artist != null)
            {
              'role': 'Performance',
              'relevance': 1,
              'artist': {
                'name': {'main': artist}
              }
            },
        ],
      },
      'entries': [
        if (link != null)
          {
            'version': 1,
            'videos': {
              'nodes': [
                {'link': link, 'nc': true, 'resolution': 1080}
              ]
            }
          },
      ],
    };

String _answer(List<Object?> themes) => jsonEncode({
      'data': {
        'filterAnimeByExternalSite': [
          {'themes': themes}
        ]
      }
    });

void main() {
  test('a real answer: openings, then endings, with their videos', () async {
    final sent = <String>[];
    final themes = await AnimeThemesReader(post: (b) async {
      sent.add(b);
      return themesFixture('demon_slayer');
    }).themes(101922);
    expect((jsonDecode(sent.single) as Map)['variables'], {
      'id': [101922]
    });
    expect(themes.map((t) => '${t.label} ${t.title} – ${t.artist}'), [
      'OP1 Gurenge – LiSA',
      'ED1 from the edge – FictionJunction, LiSA',
      'ED2 Kamado Tanjiro no Uta – Nami Nakagawa',
    ]);
    expect(themes.first.episodes, '1-15, 16-21, 22, 23-26');
    expect('${themes.first.video}',
        'https://v.animethemes.moe/KimetsuNoYaiba-OP1-NCBD1080.webm');
    // The one without the lyrics over it.
    expect('${themes.last.video}',
        'https://v.animethemes.moe/KimetsuNoYaiba-ED2.webm');
    expect(themes.last.spoiler, isTrue);
  });

  test('a new show, not linked to AniList yet: by its title and year',
      () async {
    final sent = <Map<String, Object?>>[];
    Future<List<AnimeTheme>> read(List<String> titles, int? year) =>
        AnimeThemesReader(post: (b) async {
          sent.add(jsonDecode(b) as Map<String, Object?>);
          return themesFixture(
              b.contains('filterAnimeByExternalSite') ? 'unknown' : 'fool_night');
        }).themes(213457, titles: titles, year: year);

    final themes = await read(['Fool Night', 'フールナイト'], 2026);
    expect(sent.last['variables'], {'title': '%Fool Night%'});
    expect(themes.map((t) => '${t.label} ${t.title} – ${t.artist}'),
        ['OP1 Shake! spit out – Tempalay', 'ED1 Iki – Nowlu']);
    expect(themes.last.altTitle, '息');
    expect(themes.first.video, isNotNull);
    expect(await read(['フールナイト'], null), hasLength(2));
    // Another year, or only part of the name: another show.
    expect(await read(['Fool Night'], 2019), isEmpty);
    expect(await read(['Fool'], 2026), isEmpty);
  });

  test('the performers only, in their order', () {
    final fate = parseThemes(themesFixture('fate_strange_fake'));
    expect(fate.map((t) => '${t.label} ${t.title} – ${t.artist}'), [
      'OP1 PROVANT – SawanoHiroyuki[nZk], Jean-Ken Johnny, TAKUMA',
      'ED1 FAKEit – SawanoHiroyuki[nZk], Laco',
      'ED2 Senzaiteki na Ai – 13.3g',
    ]);
    expect(fate.every((t) => t.video != null), isTrue);
  });

  test('a question AnimeThemes refuses: its reason is kept for the log', () {
    expect(
        () => parseThemes('{"data":null,"errors":[{"message":"Unknown field '
            'themes"}]}'),
        throwsA(isA<ThemesUnavailable>().having((e) => e.message, 'message',
            contains('Unknown field themes'))));
  });

  test('no artist listed, and a show AnimeThemes lacks', () {
    final bebop = parseThemes(themesFixture('cowboy_bebop'));
    expect(bebop.map((t) => t.label), ['OP1', 'ED1', 'ED2', 'ED3']);
    expect(bebop.first.artist, isEmpty);
    expect(parseThemes(themesFixture('unknown')), isEmpty);
  });

  test('doubles, other types and missing numbers', () {
    const link = 'https://v.animethemes.moe/A-OP1.webm';
    final themes = parseThemes(_answer([
      _theme(1, 'OP', 'First', artist: 'A'),
      _theme(2, 'OP', 'First', artist: 'A', link: link),
      _theme(3, 'OP', 'Second', artist: 'A', sequence: 1),
      _theme(4, 'ED', 'First', artist: 'A'),
      _theme(5, 'IN', 'Insert', artist: 'A'),
      {'id': 6, 'type': 'OP', 'song': null},
      'nonsense',
      _theme(7, 'ED', 'Ending', native: 'エンディング'),
    ]));
    expect(themes.map((t) => '${t.label} ${t.id}'),
        ['OP1 3', 'OP2 2', 'ED1 4', 'ED2 7']);
    expect('${themes[1].video}', link);
    expect(themes.last.altTitle, 'エンディング');
  });

  test('an unreadable answer is an error, not "no themes"', () {
    for (final body in ['<html>', '[]', '{"errors":[]}', '{"data":null}']) {
      expect(() => parseThemes(body), throwsA(isA<ThemesUnavailable>()),
          reason: body);
    }
  });

  test('only videos of AnimeThemes own server are opened', () {
    expect(themeVideoLink('https://v.animethemes.moe/X-OP1.webm'), isNotNull);
    for (final bad in [
      'http://v.animethemes.moe/x.webm',
      'https://evil.example/x.webm',
      'https://v.animethemes.moe.evil.example/x.webm',
      'https://v.animethemes.moe/x.m3u8',
      'https://v.animethemes.moe/x.webm?a=1',
      'https://v.animethemes.moe:8443/x.webm',
      'https://u@v.animethemes.moe/x.webm',
      'file:///C:/x.webm',
      42,
      null,
    ]) {
      expect(themeVideoLink(bad), isNull, reason: '$bad');
    }
  });
}
