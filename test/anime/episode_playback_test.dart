import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/anime/episode_playback.dart';

void main() {
  group('subtitles', () {
    test('full English over Signs & Songs', () {
      const subs = [
        TrackInfo('1', language: 'eng', title: 'Signs & Songs'),
        TrackInfo('2', language: 'eng', title: 'Full Subtitles'),
        TrackInfo('3', language: 'fre', title: 'Français'),
      ];
      expect(pickSubtitle(subs)!.id, '2');
    });

    test('any English when no title says full', () {
      const subs = [
        TrackInfo('1', language: 'ger'),
        TrackInfo('2', language: 'en'),
      ];
      expect(pickSubtitle(subs)!.id, '2');
    });

    test('only signs when that is all there is', () {
      const subs = [TrackInfo('1', language: 'eng', title: 'Signs')];
      expect(pickSubtitle(subs)!.id, '1');
    });

    test('none without English', () {
      expect(pickSubtitle(const [TrackInfo('1', language: 'spa')]), isNull);
      expect(pickSubtitle(const []), isNull);
    });

    test('the remembered choice wins, off included', () {
      const subs = [
        TrackInfo('1', language: 'eng', title: 'Full'),
        TrackInfo('2', language: 'spa', title: 'Completo'),
      ];
      expect(
          pickSubtitle(subs,
                  remembered: const TrackChoice(language: 'spa'))!
              .id,
          '2');
      expect(pickSubtitle(subs, remembered: const TrackChoice(off: true)),
          isNull);
      // A choice the file doesn't have falls back to the default.
      expect(
          pickSubtitle(subs,
                  remembered: const TrackChoice(language: 'ita'))!
              .id,
          '1');
    });

    test('a choice is kept as text', () {
      const c = TrackChoice(language: 'eng', title: 'Full');
      final d = TrackChoice.decode(c.encode())!;
      expect(d.language, 'eng');
      expect(d.title, 'Full');
      expect(TrackChoice.decode('off')!.off, isTrue);
      expect(TrackChoice.decode(null), isNull);
      expect(TrackChoice.decode(const TrackChoice(language: 'eng').encode())!
          .title, isNull);
    });
  });

  group('audio', () {
    test('Japanese first', () {
      const audio = [
        TrackInfo('1', language: 'eng'),
        TrackInfo('2', language: 'jpn'),
      ];
      expect(pickAudio(audio)!.id, '2');
    });

    test('by title when the language is missing', () {
      const audio = [
        TrackInfo('1', title: 'English 2.0'),
        TrackInfo('2', title: 'Japanese 2.0'),
      ];
      expect(pickAudio(audio)!.id, '2');
    });

    test('else the first, and the remembered one wins', () {
      const audio = [
        TrackInfo('1', language: 'eng'),
        TrackInfo('2', language: 'ger'),
      ];
      expect(pickAudio(audio)!.id, '1');
      expect(
          pickAudio(audio, remembered: const TrackChoice(language: 'ger'))!
              .id,
          '2');
      expect(pickAudio(const []), isNull);
    });
  });

  group('chapters', () {
    const len = Duration(minutes: 24);
    const chapters = [
      Chapter('Prologue', Duration.zero),
      Chapter('Opening', Duration(minutes: 1)),
      Chapter('Part A', Duration(minutes: 2, seconds: 30)),
      Chapter('ED', Duration(minutes: 22)),
      Chapter('Preview', Duration(minutes: 23, seconds: 30)),
    ];

    test('kinds', () {
      expect(chapterKind('OP'), SkipKind.opening);
      expect(chapterKind('Opening Song'), SkipKind.opening);
      expect(chapterKind('Intro'), SkipKind.opening);
      expect(chapterKind('ED'), SkipKind.ending);
      expect(chapterKind('Ending'), SkipKind.ending);
      expect(chapterKind('Part A'), isNull);
      expect(chapterKind('Episode'), isNull);
    });

    test('skip offered inside the opening and the ending only', () {
      expect(skipAt(chapters, const Duration(seconds: 30), len), isNull);
      final op = skipAt(chapters, const Duration(minutes: 1, seconds: 5), len)!;
      expect(op.kind, SkipKind.opening);
      expect(op.to, const Duration(minutes: 2, seconds: 30));
      expect(skipAt(chapters, const Duration(minutes: 10), len), isNull);
      final ed = skipAt(chapters, const Duration(minutes: 22, seconds: 1), len)!;
      expect(ed.kind, SkipKind.ending);
      expect(ed.to, const Duration(minutes: 23, seconds: 30));
      expect(skipAt(const [], const Duration(minutes: 1), len), isNull);
    });

    test('an ending as the last chapter skips to the end', () {
      final s = skipAt(const [Chapter('A', Duration.zero), Chapter('Ending', Duration(minutes: 22))],
          const Duration(minutes: 23), len)!;
      expect(s.to, len);
    });

    test('ending started', () {
      expect(endingStarted(chapters, const Duration(minutes: 21)), isFalse);
      expect(endingStarted(chapters, const Duration(minutes: 22)), isTrue);
    });
  });

  group('PositionSaver', () {
    test('saves every 10 s and on flush', () async {
      var t = DateTime(2026, 12, 11);
      final saved = <(Duration, Duration, bool)>[];
      final s = PositionSaver(
          now: () => t,
          save: (p, l, e) async => saved.add((p, l, e)));
      const len = Duration(minutes: 24);
      s.onPosition(const Duration(seconds: 1), len);
      t = t.add(const Duration(seconds: 5));
      s.onPosition(const Duration(seconds: 6), len);
      expect(saved, isEmpty);
      t = t.add(const Duration(seconds: 5));
      s.onPosition(const Duration(seconds: 11), len);
      await Future<void>.delayed(Duration.zero);
      expect(saved.single.$1, const Duration(seconds: 11));

      s.chapters = const [Chapter('ED', Duration(minutes: 22))];
      s.onPosition(const Duration(minutes: 22, seconds: 2), len);
      await s.flush();
      expect(saved.last.$3, isTrue);
    });

    test('nothing saved before the length is known', () async {
      var n = 0;
      final s = PositionSaver(save: (_, _, _) async => n++);
      s.onPosition(const Duration(seconds: 3), Duration.zero);
      await s.flush();
      expect(n, 0);
    });
  });

  test('resumeAt', () {
    expect(resumeAt(0, 1000000), Duration.zero);
    expect(resumeAt(4000, 1000000), Duration.zero);
    expect(resumeAt(300000, 1000000), const Duration(milliseconds: 300000));
    expect(resumeAt(960000, 1000000), Duration.zero);
    expect(resumeAt(5000, 0), Duration.zero);
  });
}
