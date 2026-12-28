import 'dart:async';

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
    const chapters = [
      Chapter('Prologue', Duration.zero),
      Chapter('Opening', Duration(minutes: 1)),
      Chapter('Part A', Duration(minutes: 2, seconds: 30)),
      Chapter('ED', Duration(minutes: 22)),
      Chapter('Preview', Duration(minutes: 23, seconds: 30)),
    ];

    test('ending chapters', () {
      expect(isEndingChapter('ED'), isTrue);
      expect(isEndingChapter('Ending'), isTrue);
      expect(isEndingChapter(' Credits '), isTrue);
      expect(isEndingChapter('OP'), isFalse);
      expect(isEndingChapter('Opening'), isFalse);
      expect(isEndingChapter('Part A'), isFalse);
      expect(isEndingChapter('Episode'), isFalse);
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

  group('DragSeeker', () {
    late List<String> seeks;
    late DragSeeker d;
    setUp(() {
      seeks = [];
      d = DragSeeker(
        fast: (t) async => seeks.add('fast ${t.inSeconds}'),
        exact: (t) async => seeks.add('exact ${t.inSeconds}'),
      );
    });
    Future<void> settle() => Future<void>.delayed(Duration.zero);

    test('keys and buttons seek exactly, at once', () async {
      await d.seek(const Duration(seconds: 10));
      expect(seeks, ['exact 10']);
    });

    test('a drag seeks to keyframes, the release exactly', () async {
      d.pointerDown();
      unawaited(d.seek(const Duration(seconds: 10)));
      await settle();
      unawaited(d.seek(const Duration(seconds: 20)));
      await settle();
      // The seek bar seeks on release before the page hears the pointer up.
      unawaited(d.seek(const Duration(seconds: 30)));
      d.pointerUp();
      await settle();
      expect(seeks, ['fast 10', 'fast 20', 'exact 30']);
    });

    test('a click on the seek bar is one exact seek', () async {
      d.pointerDown();
      unawaited(d.seek(const Duration(seconds: 42)));
      d.pointerUp();
      await settle();
      expect(seeks, ['exact 42']);
    });

    test('moves while a seek runs keep only the latest target', () async {
      final gate = Completer<void>();
      final log = <String>[];
      final slow = DragSeeker(
        fast: (t) async {
          log.add('fast ${t.inSeconds}');
          if (log.length == 1) await gate.future;
        },
        exact: (t) async => log.add('exact ${t.inSeconds}'),
      );
      slow.pointerDown();
      unawaited(slow.seek(const Duration(seconds: 1)));
      await settle();
      for (var i = 2; i <= 5; i++) {
        unawaited(slow.seek(Duration(seconds: i)));
        await settle();
      }
      gate.complete();
      await settle();
      await settle();
      expect(log, ['fast 1', 'fast 5']);
      slow.pointerUp();
      await settle();
      await settle();
      // No seek on release: the last fast one is made exact.
      expect(log, ['fast 1', 'fast 5', 'exact 5']);
    });
  });

  group('an opening that does not open', () {
    Future<List<int>> tries(List<Object?> results,
        {bool closed = false, Matcher? fails}) async {
      final waits = <int>[];
      final done = openTheme((s) async {
        waits.add(s);
        if (results[waits.length - 1] case final e?) throw e;
      }, closed: () => closed);
      fails == null ? await done : await expectLater(done, fails);
      return waits;
    }

    test('once more, more patiently', () async {
      expect(await tries([null]), [themeStallSeconds]);
      expect(await tries([StateError('silent'), null]),
          [themeStallSeconds, themeSlowSeconds]);
      expect(
          await tries([StateError('silent'), StateError('gone')],
              fails: throwsStateError),
          hasLength(2));
    });

    test('not after a long wait, nor once closed', () async {
      expect(
          await tries([TimeoutException('30 s')],
              fails: throwsA(isA<TimeoutException>())),
          hasLength(1));
      expect(await tries([StateError('closed')], closed: true), hasLength(1));
    });
  });
}
