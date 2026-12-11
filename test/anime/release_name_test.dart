import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/anime/release_name.dart';

// Every show and group name here is made up.
void main() {
  group('parse', () {
    test('the usual shape', () {
      final r = ReleaseName.parse(
          '[Lanterns] Tidewater Signal - 06 (1080p) [ABCD1234].mkv');
      expect(r.group, 'Lanterns');
      expect(r.title, 'Tidewater Signal');
      expect(r.episode, 6);
      expect(r.episodeEnd, isNull);
      expect(r.resolution, 1080);
      expect(r.crc, 'ABCD1234');
      expect(r.batch, isFalse);
      expect(r.episodes, [6]);
    });

    test('a version, and resolution in square brackets', () {
      final r = ReleaseName.parse(
          '[Paper-Subs] Kami no Tsuki-bu - 10v2 [720p][HEVC][0F0F0F0F].mkv');
      expect(r.title, 'Kami no Tsuki-bu');
      expect(r.episode, 10);
      expect(r.version, 2);
      expect(r.resolution, 720);
    });

    test('SxxEyy with dots for spaces', () {
      final r = ReleaseName.parse(
          'Orbit.Bakery.S02E05.1080p.WEB-DL.AAC2.0.x264-NoGroup.mkv');
      expect(r.title, 'Orbit Bakery');
      expect(r.season, 2);
      expect(r.episode, 5);
      expect(r.resolution, 1080);
    });

    test('a batch with a range in parentheses', () {
      final r = ReleaseName.parse(
          '[Lanterns] Saltwind Academy (01-12) [1080p] [Batch]');
      expect(r.title, 'Saltwind Academy');
      expect(r.episode, 1);
      expect(r.episodeEnd, 12);
      expect(r.batch, isTrue);
      expect(r.episodes, hasLength(12));
    });

    test('a batch with a dash range', () {
      final r =
          ReleaseName.parse('[Lanterns] A Garden of Glass - 01 ~ 22 [1080p]');
      expect(r.title, 'A Garden of Glass');
      expect(r.episodes.first, 1);
      expect(r.episodes.last, 22);
      expect(r.batch, isTrue);
    });

    test('a complete season with no numbers', () {
      final r = ReleaseName.parse(
          '[Lanterns] The Ninth Lantern [Complete] [BD 1080p FLAC]');
      expect(r.title, 'The Ninth Lantern');
      expect(r.episode, isNull);
      expect(r.batch, isTrue);
      expect(r.resolution, 1080);
    });

    test('a season in the title is read', () {
      final r = ReleaseName.parse(
          '[Lanterns] Tidewater Signal 2nd Season - 03 [1080p].mkv');
      expect(r.title, 'Tidewater Signal 2nd Season');
      expect(r.season, 2);
      expect(r.episode, 3);
    });

    test('a number in the title is not the episode', () {
      final r = ReleaseName.parse('[Lanterns] Route 66 Diner - 04 [1080p].mkv');
      expect(r.title, 'Route 66 Diner');
      expect(r.episode, 4);
    });

    test('a trailing number, underscores, no group', () {
      final r = ReleaseName.parse('Paper_Moon_Club_07_[720p].mp4');
      expect(r.group, isNull);
      expect(r.title, 'Paper Moon Club');
      expect(r.episode, 7);
      expect(r.resolution, 720);
    });

    test('Episode written out', () {
      final r = ReleaseName.parse('Orbit Bakery Episode 11 (1920x1080).mkv');
      expect(r.title, 'Orbit Bakery');
      expect(r.episode, 11);
      expect(r.resolution, 1080);
    });

    test('a year stays in the title', () {
      final r = ReleaseName.parse('[Lanterns] Saltwind Academy 2026');
      expect(r.title, 'Saltwind Academy 2026');
      expect(r.episode, isNull);
    });

    test('only the file name of a path is read', () {
      final r = ReleaseName.parse(
          r'D:\Anime\Tidewater Signal\[Lanterns] Tidewater Signal - 06.mkv');
      expect(r.title, 'Tidewater Signal');
      expect(r.episode, 6);
    });
  });

  group('titleKey', () {
    test('case, punctuation and season words', () {
      expect(titleKey('Kami no Tsuki-bu'), titleKey('kami no tsukibu'));
      expect(titleKey('Show: Second Act!'), titleKey('show second act'));
      expect(titleKey('Show Season 2'), titleKey('Show 2nd Season'));
      expect(titleKey('Show S2'), titleKey('Show 2'));
      expect(titleKey('Show', season: 2), titleKey('Show Season 2'));
      expect(titleKey('Show Season 1'), titleKey('Show'));
      expect(titleKey('Show S2'), isNot(titleKey('Show')));
    });

    test('keeps letters of every script', () {
      expect(titleKey('潮騒のシグナル'), '潮騒のシグナル');
    });
  });

  group('matchShow', () {
    const shows = [
      ShowTitles(1, ['Shiosai no Shingou', 'Tidewater Signal', '潮騒のシグナル']),
      ShowTitles(2, ['Shiosai no Shingou 2nd Season', 'Tidewater Signal 2']),
      ShowTitles(3, ['Kami no Tsuki-bu', 'Paper Moon Club', 'PMC']),
    ];

    int? m(String name) => matchShow(ReleaseName.parse(name), shows);

    test('any title or synonym', () {
      expect(m('[G] Tidewater Signal - 06 [1080p].mkv'), 1);
      expect(m('[G] Shiosai no Shingou - 06 [1080p].mkv'), 1);
      expect(m('[G] Kami no Tsukibu - 10 [1080p].mkv'), 3);
      expect(m('[G] PMC - 10 [1080p].mkv'), 3);
    });

    test('the season picks the sequel', () {
      expect(m('[G] Tidewater Signal S2 - 03 [1080p].mkv'), 2);
      expect(m('Tidewater.Signal.S02E03.1080p.mkv'), 2);
      expect(m('[G] Shiosai no Shingou Season 2 - 03.mkv'), 2);
      expect(m('Tidewater.Signal.S01E03.1080p.mkv'), 1);
    });

    test('no match, or two, gives null', () {
      expect(m('[G] Some Other Show - 01.mkv'), isNull);
      expect(
          matchShow(ReleaseName.parse('[G] Twin - 01.mkv'), const [
            ShowTitles(5, ['Twin']),
            ShowTitles(6, ['twin']),
          ]),
          isNull);
    });
  });
}
