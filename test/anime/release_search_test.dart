import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/anime/feeds.dart';
import 'package:snyby/anime/release_name.dart';
import 'package:snyby/anime/release_search.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/episode_repository.dart' show RequestKind;

AnimeShow _show({
  String title = 'Tidewater Signal: Harbor Lights - 2nd STAGE',
  String? english,
  int episodes = 4,
}) =>
    AnimeShow(
      id: '1',
      hlc: '',
      deleted: false,
      mediaId: 1,
      titleRomaji: title,
      titleEnglish: english,
      synonyms: '[]',
      episodes: episodes,
      mediaStatus: 'FINISHED',
      progress: 0,
      listStatus: 'CURRENT',
      updatedAt: 0,
      onList: true,
    );

const _empty = '<rss><channel></channel></rss>';

void main() {
  final xml = File('test/fixtures/feeds/nyaa_groups.xml').readAsStringSync();

  test('releases that are only subtitles are not offered', () async {
    String item(String title, String size) => '<item><title>$title</title>'
        '<link>https://nyaa.si/download/${title.hashCode}.torrent</link>'
        '<nyaa:size>$size</nyaa:size></item>';
    final b = ReleaseBrowser(
      show: _show(title: 'Tidewater Signal'),
      pause: Duration.zero,
      fetch: (_) async => '<rss xmlns:nyaa="https://nyaa.si/xmlns/nyaa">'
          '<channel>'
          '${item('[Kelp] Tidewater Signal - 01 [BDRip 1080p].ass', '435 KiB')}'
          '${item('[Kelp] Tidewater Signal - 02 [1080p]', '817 KiB')}'
          '${item('[Kelp] Tidewater Signal 01-04 (Subs).srt', '2.0 GiB')}'
          '${item('[Reef] Tidewater Signal - 03 (1080p).mkv', '1.4 GiB')}'
          '</channel></rss>',
    );
    addTearDown(b.dispose);
    await b.start();
    expect([for (final g in b.groups) g.name], ['Reef']);
    expect(b.current!.episodes.keys, [3]);
    expect(b.batches, isEmpty);
    // A size the site doesn't give says nothing.
    expect(isSubtitlesOnly('[Reef] Tidewater Signal - 03.mkv', null), isFalse);
    expect(isSubtitlesOnly('[Reef] Tidewater Signal - 03', 20 << 20), isFalse);
  });

  test('search words leave out season words and punctuation', () {
    expect(searchWords('Tidewater Signal: Harbor Lights - 2nd & 3rd STAGE'),
        'Tidewater Signal Harbor Lights');
    expect(searchWords('Tidewater Signal Season 2'), 'Tidewater Signal');
    expect(searchWords('Tidewater Signal Part 2'), 'Tidewater Signal');
    expect(searchWords("Kelp's Day Out"), 'Kelps Day Out');
    expect(searchWords('Mob 100'), 'Mob 100');
  });

  test('the search address', () {
    expect(nyaaSearchUrl('x', bySeeders: true).queryParameters,
        containsPair('s', 'seeders'));
    final u = nyaaSearchUrl('Tidewater Signal Lanterns 1080p');
    expect(u.host, 'nyaa.si');
    expect(u.queryParameters, {
      'page': 'rss',
      'q': 'Tidewater Signal Lanterns 1080p',
      'c': '1_2',
      'f': '0',
    });
  });

  test('nyaa seeders are read', () {
    final old = File('test/fixtures/feeds/nyaa_search.xml').readAsStringSync();
    expect(parseFeed(old).first.seeders, 120);
  });

  test('a release group: in front, at the end, or scene style', () {
    String? g(String t) => releaseGroup(ReleaseName.parse(t));
    expect(g('[Lanterns] Tidewater Signal - 05 (1080p)'), 'Lanterns');
    expect(
        g('Tidewater Signal - 02 [1080p][Weekly] [Driftwood]'), 'Driftwood');
    expect(
        g('Tidewater Signal S02E03 1080p WEB-DL H.264-KELP (Other, Multi-Subs)'),
        'KELP');
    expect(g('Tidewater Signal - 02 [1080p][Multi-Subs]'), isNull);
    expect(g('Tidewater Signal - 02 (1080p)'), isNull);
  });

  test('releases by group: renumbered as on AniList, best of each, no batch',
      () {
    final groups = groupReleases(
        show: _show(), items: parseFeed(xml), resolution: 1080);
    expect([for (final g in groups) g.label], [
      'Lanterns · 1080p · 4 episodes',
      'KELP · 1080p · 1 episode',
      'Driftwood · 1080p · 1 episode',
      'Lanterns · 720p · 1 episode',
    ]);
    final l = groups.first;
    // Lanterns counts from the first part: its 02 is episode 1 here, and
    // its 01 is not of this part.
    expect(l.offset, 1);
    expect({for (final e in l.episodes.entries) e.key: e.value.item.link}, {
      1: 'https://example.org/download/L2v2.torrent',
      2: 'https://example.org/download/L3.torrent',
      3: 'https://example.org/download/L4.torrent',
      4: 'https://example.org/download/L5.torrent',
    });
    expect(groups[1].episodes.keys, [3]);
    expect(groups[2].episodes.keys, [2]);
    expect(groups[3].episodes.keys, [4]);
    expect(groups.any((g) => g.name == 'Tidal'), isFalse);
  });

  test('batches: ranges, season packs and complete series, most seeders first',
      () {
    FeedItem item(String title, int seeders) => FeedItem(
        title: title,
        link: title,
        kind: RequestKind.torrent,
        seeders: seeders);
    final batches = batchReleases(show: _show(), items: [
      item('[Lanterns] Tidewater Signal Harbor Lights - 03 (1080p)', 900),
      item('[Tidal] Tidewater Signal Harbor Lights (01-04) [1080p]', 50),
      item('[Kelp] Tidewater Signal Harbor Lights S01 (BD 1080p)', 300),
      item('Tidewater Signal Harbor Lights Complete 720p-REEF', 10),
      item('[Tidal] Tidewater Signal Harbor Lights (01-04) [1080p]', 50),
    ]);
    expect([for (final b in batches) b.group], ['Kelp', 'Tidal', 'REEF']);
    expect(batches[0].episodes, isEmpty);
    expect(batches[0].range, 'all episodes');
    expect(batches[1].episodes, [1, 2, 3, 4]);
  });

  test("a show's Season 2 leaves out the other seasons", () {
    final show = _show(title: 'Tidewater Signal Season 2', episodes: 12);
    final groups = groupReleases(show: show, items: const [
      FeedItem(
          title: '[A] Tidewater Signal - 03 (1080p)',
          link: 'a3',
          kind: RequestKind.torrent),
      FeedItem(
          title: '[A] Tidewater Signal S2 - 03 (1080p)',
          link: 'a3s2',
          kind: RequestKind.torrent),
    ]);
    expect(groups.single.episodes[3]!.item.link, 'a3s2');
  });

  test('the browser finds the groups, then searches the one you used last',
      () async {
    final asked = <String>[];
    final b = ReleaseBrowser(
      show: _show(),
      fetch: (u) async {
        asked.add([
          u.queryParameters['q']!,
          if (u.queryParameters['s'] != null) '(${u.queryParameters['s']})',
        ].join(' '));
        return xml;
      },
      pause: Duration.zero,
    );
    await b.start(group: 'driftwood', resolution: 1080);
    expect(b.current!.name, 'Driftwood');
    // Its own search, then each episode it lacks, by its own numbers.
    expect(asked, [
      'Tidewater Signal Harbor Lights',
      // The most shared too: batches come up there.
      'Tidewater Signal Harbor Lights (seeders)',
      'Tidewater Signal Harbor Lights Driftwood 1080p',
      'Tidewater Signal Harbor Lights Driftwood 1080p 01',
      'Tidewater Signal Harbor Lights Driftwood 1080p 03',
      'Tidewater Signal Harbor Lights Driftwood 1080p 04',
    ]);
    expect(b.searching, isFalse);
    expect([for (final x in b.batches) x.group], ['Tidal']);
    expect(b.batches.single.range, 'episodes 1–4');

    asked.clear();
    await b.select(b.groups.firstWhere((g) => g.name == 'Lanterns').key);
    expect(b.current!.episodes.length, 4);
    expect(asked, ['Tidewater Signal Harbor Lights Lanterns 1080p']);
    // Picked again: no new search.
    await b.select(b.current!.key);
    expect(asked.length, 1);
  });

  test('an episode nobody released alone: only in a batch', () async {
    String feed(List<String> titles) => '<rss version="2.0"><channel>'
        '${[
          for (final (i, t) in titles.indexed)
            '<item><title>$t</title><link>https://nyaa.si/download/$i.torrent'
                '</link></item>',
        ].join()}</channel></rss>';
    Future<ReleaseBrowser> browse(List<String> titles) async {
      final b = ReleaseBrowser(
          show: _show(),
          fetch: (_) async => feed(titles),
          pause: Duration.zero);
      expect(b.onlyIn(1), isNull, reason: 'not searched yet');
      await b.start();
      return b;
    }

    const name = 'Tidewater Signal Harbor Lights';
    final pack = await browse(['[Kelp] $name S01 (BD 1080p)', '[A] $name - 03']);
    expect(pack.onlyIn(1), 'only in a full season');
    expect(pack.onlyIn(3), isNull, reason: 'released alone');
    final whole = await browse(['[Tidal] $name (01-04) [1080p]']);
    expect(whole.onlyIn(2), 'only in a full season');
    final part = await browse(['[Tidal] $name (01-02) [1080p]']);
    expect(part.onlyIn(2), 'only in a batch');
    expect(part.onlyIn(3), isNull);
    expect((await browse([])).onlyIn(1), isNull);
  });

  test('nothing under the romaji title: the English one is tried', () async {
    final asked = <String>[];
    final b = ReleaseBrowser(
      show: _show(title: 'Shiokaze no Shingou', english: 'Tidewater Signal'),
      fetch: (u) async {
        asked.add(u.queryParameters['q']!);
        return asked.length == 1 ? _empty : xml;
      },
      pause: Duration.zero,
    );
    await b.start(resolution: 1080);
    expect(asked.take(2), ['Shiokaze no Shingou', 'Tidewater Signal']);
    expect(b.current!.name, 'Lanterns');
  });

  test('nyaa.si not answering says so', () async {
    final b = ReleaseBrowser(
      show: _show(),
      fetch: (_) async => throw const FeedProblem('HTTP 503'),
      pause: Duration.zero,
    );
    await b.start();
    expect(b.problem, contains('HTTP 503'));
    expect(b.groups, isEmpty);
    expect(b.searching, isFalse);
  });
}
