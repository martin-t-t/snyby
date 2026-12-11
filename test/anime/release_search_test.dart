import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/anime/feeds.dart';
import 'package:snyby/anime/release_search.dart';
import 'package:snyby/data/db/database.dart';

AnimeShow _show() => const AnimeShow(
      id: '1',
      hlc: '',
      deleted: false,
      mediaId: 1,
      titleRomaji: 'Tidewater Signal',
      synonyms: '[]',
      episodes: 12,
      mediaStatus: 'RELEASING',
      nextEpisode: 9,
      progress: 4,
      listStatus: 'CURRENT',
      updatedAt: 0,
      onList: true,
    );

void main() {
  final xml = File('test/fixtures/feeds/nyaa_search.xml').readAsStringSync();

  test('the search address', () {
    const q = ReleaseQuery(
        text: 'Tidewater Signal', from: 5, to: 8, group: 'Lanterns', resolution: 1080);
    expect(q.words, 'Tidewater Signal Lanterns 1080p');
    final u = nyaaSearchUrl(q.words);
    expect(u.host, 'nyaa.si');
    expect(u.queryParameters,
        {'page': 'rss', 'q': 'Tidewater Signal Lanterns 1080p', 'c': '1_2', 'f': '0'});
  });

  test('nyaa seeders are read', () {
    expect(parseFeed(xml).first.seeders, 120);
  });

  test('one group, one resolution: the best single episode of each',
      () async {
    final asked = <String>[];
    final found = await findReleases(
      show: _show(),
      q: const ReleaseQuery(
          text: 'Tidewater Signal', from: 5, to: 8, group: 'lanterns', resolution: 1080),
      fetch: (u) async {
        asked.add(u.queryParameters['q']!);
        return asked.length == 1 ? xml : '<rss><channel></channel></rss>';
      },
      pause: Duration.zero,
    );
    expect([for (final f in found) f.episode], [5, 6, 7, 8]);
    // 05: the group asked for, at 1080p (not the mirror, not 720p).
    expect(found[0].item!.link, 'https://example.org/download/5.torrent');
    // 06: v2 replaces the first release, even with fewer seeders.
    expect(found[1].item!.link, 'https://example.org/download/6v2.torrent');
    // 07 is a recap of another title; 08 isn't out: not found, each
    // searched once more on its own.
    expect(found[2].found, isFalse);
    expect(found[3].found, isFalse);
    expect(asked.skip(1), [
      'Tidewater Signal lanterns 1080p 07',
      'Tidewater Signal lanterns 1080p 08',
    ]);
  });

  test('any group: most seeders; episodes you have are left out; no batch',
      () async {
    final found = await findReleases(
      show: _show(),
      q: const ReleaseQuery(text: 'Tidewater Signal', from: 1, to: 6),
      fetch: (_) async => xml,
      have: {6},
      maxSingle: 0,
      pause: Duration.zero,
    );
    expect([for (final f in found) f.episode], [1, 2, 3, 4, 5]);
    expect(found.where((f) => f.found).map((f) => f.episode), [5]);
    expect(found.last.item!.link, 'https://example.org/download/5m.torrent');
  });
}
