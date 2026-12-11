import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/anime/anilist.dart';
import 'package:snyby/anime/anime_service.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/anime_repository.dart';
import 'package:snyby/data/repo/library_repository.dart';

import 'anilist_test.dart' show FakeTransport, ok;

/// A periodic timer the test fires by hand.
class FakeTimer implements Timer {
  FakeTimer(this.every, this.fire);
  final Duration every;
  final void Function() fire;
  bool cancelled = false;

  @override
  void cancel() => cancelled = true;
  @override
  bool get isActive => !cancelled;
  @override
  int get tick => 0;
}

void main() {
  final watching =
      File('test/fixtures/anilist/watching.json').readAsStringSync();
  late AppDatabase db;
  late AnimeRepository anime;
  late DateTime now;
  late List<FakeTimer> timers;

  setUp(() {
    db = AppDatabase.memory();
    anime = AnimeRepository(
        LibraryRepository(db, HlcClock('dev-a'), deviceId: 'dev-a'));
    now = DateTime(2026, 12, 11, 10);
    timers = [];
  });
  tearDown(() => db.close());

  AnimeService service(FakeTransport t) => AnimeService(
        anime: anime,
        client: AniListClient(transport: t, wait: (_) async {}),
        now: () => now,
        periodic: (d, f) {
          final timer = FakeTimer(d, f);
          timers.add(timer);
          return timer;
        },
      );

  test('without a username nothing is sent', () async {
    final t = FakeTransport([]);
    final s = service(t);
    await s.refresh();
    expect(t.sent, isEmpty);
    expect(s.status.lastUpdated, isNull);
    s.dispose();
  });

  test('a refresh saves the list and when it happened', () async {
    await anime.setUserName('kaito');
    final s = service(FakeTransport([ok(watching)]));
    await s.refresh();
    expect(await anime.watchWatching().first, hasLength(2));
    expect(s.status.lastUpdated, now);
    expect(s.status.offline, isFalse);
    expect(await anime.repo.pref(AnimeService.updatedKey),
        '${now.millisecondsSinceEpoch}');
    s.dispose();
  });

  test('offline keeps the saved list and says so', () async {
    await anime.setUserName('kaito');
    final s = service(FakeTransport(
        [ok(watching), const SocketException('no route')]));
    await s.refresh();
    now = now.add(const Duration(hours: 2));
    await s.refresh();
    expect(await anime.watchWatching().first, hasLength(2));
    expect(s.status.offline, isTrue);
    expect(animeStatusLine(s.status, now), 'offline · updated 2 h ago');
    s.dispose();
  });

  test('a private list is flagged, not offline', () async {
    await anime.setUserName('hidden');
    final s = service(FakeTransport([
      (status: 404, body: '{"errors":[{"message":"Private User"}]}',
          retryAfter: null)
    ]));
    await s.refresh();
    expect(s.status.privateOrUnknown, isTrue);
    expect(s.status.offline, isFalse);
    s.dispose();
  });

  test('the timer runs only while visible; showing again refreshes when '
      'stale', () async {
    await anime.setUserName('kaito');
    final t = FakeTransport([ok(watching), ok(watching), ok(watching)]);
    final s = service(t);

    s.setVisible(true);
    await pumpEventQueue();
    expect(t.sent, hasLength(1), reason: 'never updated: refresh at once');
    expect(timers.single.every, const Duration(minutes: 30));

    timers.single.fire();
    await pumpEventQueue();
    expect(t.sent, hasLength(2));

    s.setVisible(false);
    expect(timers.single.cancelled, isTrue);

    // Back within 30 min: no request; after: one.
    now = now.add(const Duration(minutes: 10));
    s.setVisible(true);
    await pumpEventQueue();
    expect(t.sent, hasLength(2));
    s.setVisible(false);
    now = now.add(const Duration(minutes: 30));
    s.setVisible(true);
    await pumpEventQueue();
    expect(t.sent, hasLength(3));
    s.dispose();
  });

  test('status lines', () {
    final at = DateTime(2026, 12, 11, 10);
    expect(animeStatusLine(const AnimeStatus(), at), 'not updated yet');
    expect(
        animeStatusLine(
            AnimeStatus(lastUpdated: at.subtract(const Duration(minutes: 3))),
            at),
        'updated 3 min ago');
    expect(animeStatusLine(const AnimeStatus(refreshing: true), at),
        'updating…');
  });
}
