import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/anime/anime_links.dart';
import 'package:snyby/anime/release_name.dart';
import 'package:snyby/data/repo/episode_repository.dart';

void main() {
  const shows = [
    ShowTitles(1, ['Shiosai no Shingou', 'Tidewater Signal']),
    ShowTitles(3, ['Kami no Tsuki-bu', 'Paper Moon Club']),
  ];
  final hash = 'c' * 40;

  test('a magnet: its name, the show and the episode', () {
    final g = readLink(
        'magnet:?xt=urn:btih:$hash&dn=%5BG%5D+Tidewater+Signal+-+06+%281080p%29.mkv&tr=udp%3A%2F%2Ftracker.example%3A1337',
        shows);
    expect(g.kind, RequestKind.magnet);
    expect(g.name, '[G] Tidewater Signal - 06 (1080p).mkv');
    expect(g.mediaId, 1);
    expect(g.episodes, [6]);
    expect(g.release.resolution, 1080);
  });

  test('a magnet without a name still works, without a guess', () {
    final g = readLink('magnet:?xt=urn:btih:$hash', shows);
    expect(g.name, '');
    expect(g.mediaId, isNull);
    expect(g.episodes, isEmpty);
  });

  test('a magnet without a hash is refused', () {
    expect(() => readLink('magnet:?dn=x', shows), throwsA(isA<LinkProblem>()));
  });

  test('a .torrent link and a batch', () {
    final g = readLink(
        'https://example.org/files/%5BG%5D%20Paper%20Moon%20Club%20(01-12)%20%5BBatch%5D.torrent',
        shows);
    expect(g.kind, RequestKind.torrent);
    expect(g.mediaId, 3);
    expect(g.episodes, hasLength(12));
    expect(g.release.batch, isTrue);
  });

  test('a link without an extension is taken as a torrent', () {
    expect(readLink('https://example.org/download/123', shows).kind,
        RequestKind.torrent);
  });

  test('a video link is direct', () {
    final g = readLink('https://example.org/v/Tidewater%20Signal%20-%2007.mp4', shows);
    expect(g.kind, RequestKind.direct);
    expect(g.episodes, [7]);
    expect(g.mediaId, 1);
  });

  test('a stray % in a pasted link is no crash', () {
    // Decoded once: `%25` is a percent sign in the name.
    final g = readLink(
        'https://example.org/v/Tidewater%20Signal%20-%2009%20100%25.mp4',
        shows);
    expect(g.name, 'Tidewater Signal - 09 100%.mp4');
    expect(g.kind, RequestKind.direct);
    // A malformed escape: read, or refused with a message, never thrown.
    for (final link in [
      'https://example.org/v/Tidewater%zzSignal%2-%2010.mp4',
      'https://example.org/v/100%.torrent',
    ]) {
      try {
        readLink(link, shows);
      } on LinkProblem {
        // Fine: shown to the user.
      }
    }
  });

  test('a .torrent file on disk', () {
    final g = readLink(r'D:\dl\[G] Kami no Tsuki-bu - 03.torrent', shows,
        fileExists: (_) => true);
    expect(g.kind, RequestKind.torrent);
    expect(g.mediaId, 3);
    expect(g.episodes, [3]);
    expect(
        () => readLink(r'D:\dl\gone.torrent', shows, fileExists: (_) => false),
        throwsA(isA<LinkProblem>()));
  });

  test('anything else is refused', () {
    expect(() => readLink('', shows), throwsA(isA<LinkProblem>()));
    expect(() => readLink('hello', shows), throwsA(isA<LinkProblem>()));
    expect(() => readLink('ftp://x/y.mkv', shows), throwsA(isA<LinkProblem>()));
  });

  test('episode lists', () {
    expect(parseEpisodes('6'), [6]);
    expect(parseEpisodes('1-3'), [1, 2, 3]);
    expect(parseEpisodes('6, 8 10'), [6, 8, 10]);
    expect(parseEpisodes('3,1-2'), [1, 2, 3]);
    expect(parseEpisodes(''), isNull);
    expect(parseEpisodes('a'), isNull);
    expect(parseEpisodes('0'), isNull);
    expect(parseEpisodes('5-2'), isNull);
  });
}
