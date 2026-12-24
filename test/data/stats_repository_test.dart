import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/data/repo/stats_repository.dart';

const _min = 60 * 1000;

void main() {
  // Wednesday 9 December 2026, 15:00 local time.
  final now = DateTime(2026, 12, 9, 15);
  late AppDatabase db;
  late LibraryRepository repo;
  late StatsRepository stats;
  var n = 0;

  setUp(() {
    db = AppDatabase.memory();
    repo = LibraryRepository(db, HlcClock('me'), deviceId: 'me');
    stats = StatsRepository(db, now: () => now);
  });
  tearDown(() => db.close());

  Future<Track> track(String title,
          {String artist = '', String album = '', String albumArtist = ''}) =>
      repo.createTrack(NewTrack(
          contentHash: (++n).toRadixString(16).padLeft(64, '0'),
          title: title,
          artist: artist,
          album: album,
          albumArtist: albumArtist,
          fileExt: 'mp3',
          fileSize: 1));

  /// A counted play, as the recorder makes it.
  Future<void> play(Track t, DateTime at, {int minutes = 3}) async {
    await repo.incrementPlayCount(t.id);
    await repo.recordPlay(t.id,
        playedAt: at.millisecondsSinceEpoch, listenedMs: minutes * _min);
  }

  test('periods start on local Monday, the 1st, and January 1st', () {
    expect(StatsRepository.periodStart(StatsPeriod.week, now),
        DateTime(2026, 12, 7));
    expect(StatsRepository.periodStart(StatsPeriod.month, now),
        DateTime(2026, 12));
    expect(StatsRepository.periodStart(StatsPeriod.year, now), DateTime(2026));
    expect(StatsRepository.periodStart(StatsPeriod.all, now), isNull);
    // A Monday is the start of its own week.
    expect(StatsRepository.periodStart(StatsPeriod.week, DateTime(2026, 12, 7, 1)),
        DateTime(2026, 12, 7));
  });

  test('the artist is the album artist, else the first artist', () {
    Track t(String artist, [String albumArtist = '']) => Track(
        id: 'x', hlc: 'h', deleted: false, contentHash: 'c', mediaKind: 'audio',
        fileExt: 'mp3', fileSize: 1, addedAt: 0, durationMs: 0, tagsHlc: 'h',
        title: 't', artist: artist, album: '', albumArtist: albumArtist,
        genre: '');
    String of(String artist, [Set<String> known = const {}]) =>
        StatsRepository.artistOf(t(artist), known: known);
    // A comma or "&" separates artists only after one the library has.
    expect(of('Daft Punk, Pharrell Williams', {'daft punk'}), 'Daft Punk');
    expect(of('Daft Punk, Pharrell Williams'), 'Daft Punk, Pharrell Williams');
    expect(of('Tyler, The Creator'), 'Tyler, The Creator');
    expect(of('Tyler, The Creator, Frank Ocean', {'tyler, the creator'}),
        'Tyler, The Creator');
    expect(of('Earth, Wind & Fire feat. X'), 'Earth, Wind & Fire');
    expect(of('A; B'), 'A');
    expect(StatsRepository.artistOf(t('M83 feat. Zola Jesus')), 'M83');
    expect(StatsRepository.artistOf(t('Simon & Garfunkel')), 'Simon & Garfunkel');
    expect(StatsRepository.artistOf(t('Various', 'Daft Punk')), 'Daft Punk');
    expect(StatsRepository.artistOf(t('')), '');
  });

  test('top songs, artists and albums for the week, ties by listening time',
      () async {
    final lucky = await track('Get Lucky',
        artist: 'Daft Punk, Pharrell Williams',
        album: 'Random Access Memories',
        albumArtist: 'Daft Punk');
    final love = await track('Digital Love', artist: 'Daft Punk', album: 'Discovery');
    final city = await track('Midnight City', artist: 'M83', album: 'Hurry Up');
    final old = await track('Teardrop', artist: 'Massive Attack');

    await play(lucky, DateTime(2026, 12, 8, 20), minutes: 6);
    await play(lucky, DateTime(2026, 12, 9, 9), minutes: 6);
    await play(city, DateTime(2026, 12, 8, 21), minutes: 4);
    await play(love, DateTime(2026, 12, 8, 22), minutes: 5);
    // Last week and last month: not in this week.
    await play(old, DateTime(2026, 12, 6, 23));
    await play(old, DateTime(2026, 11, 20));

    final s = await stats.summary(StatsPeriod.week);
    expect(s.plays, 4);
    expect(s.listenedMs, 21 * _min);
    expect(s.songs, 3);
    expect(s.artists, 2);
    expect(s.topSongs.map((x) => x.track.title),
        ['Get Lucky', 'Digital Love', 'Midnight City']);
    expect(s.topSongs.first.plays, 2);
    expect(s.topArtists.map((a) => (a.name, a.plays)),
        [('Daft Punk', 3), ('M83', 1)]);
    expect(s.topAlbums.map((a) => a.album),
        ['Random Access Memories', 'Discovery', 'Hurry Up']);
    expect(s.topAlbums.first.artist, 'Daft Punk');

    final month = await stats.summary(StatsPeriod.month);
    expect(month.plays, 5);
    final year = await stats.summary(StatsPeriod.year);
    expect(year.plays, 6);
  });

  test('all time adds the play counts from before the history', () async {
    final t = await track('Clair de Lune', artist: 'Claude Debussy');
    // Played 3 times with SnyBy 0.4 (counts only), then once with history.
    for (var i = 0; i < 3; i++) {
      await repo.incrementPlayCount(t.id);
    }
    await play(t, DateTime(2026, 12, 8), minutes: 5);

    final all = await stats.summary(StatsPeriod.all);
    expect(all.plays, 4);
    expect(all.topSongs.single.plays, 4);
    expect(all.listenedMs, 5 * _min);
    final week = await stats.summary(StatsPeriod.week);
    expect(week.plays, 1);
  });

  test('deleted songs still count, but are not in the recent plays', () async {
    final keep = await track('Keep', artist: 'A', album: 'Kept');
    final gone = await track('Gone', artist: 'B', album: 'Lost');
    await play(keep, DateTime(2026, 12, 8));
    await play(gone, DateTime(2026, 12, 8, 1));
    await repo.deleteTrack(gone.id);

    for (final p in StatsPeriod.values) {
      final s = await stats.summary(p);
      expect(s.plays, 2, reason: '$p');
      expect({for (final x in s.topSongs) x.track.title: x.track.deleted},
          {'Gone': true, 'Keep': false}, reason: '$p');
      expect({for (final a in s.topArtists) a.name: a.page},
          {'A': 'A', 'B': null}, reason: '$p');
      expect({for (final a in s.topAlbums) a.album: a.inLibrary},
          {'Kept': true, 'Lost': false}, reason: '$p');
    }
    expect((await stats.summary(StatsPeriod.week)).recent.map((r) => r.track.title),
        ['Keep']);
  });

  test('a song deleted and added again is one song', () async {
    final old = await track('Same', artist: 'A');
    await play(old, DateTime(2026, 12, 8), minutes: 2);
    await repo.deleteTrack(old.id);
    final again = await track('Same', artist: 'A');
    await play(again, DateTime(2026, 12, 9), minutes: 3);

    final s = await stats.summary(StatsPeriod.week);
    expect(s.songs, 1);
    expect(s.topSongs.single.track.id, again.id);
    expect(s.topSongs.single.plays, 2);
    expect(s.topSongs.single.listenedMs, 5 * _min);
  });

  test('recently played: newest first, with the device names', () async {
    final a = await track('First');
    final b = await track('Second');
    await play(a, DateTime(2026, 12, 9, 8));
    await play(b, DateTime(2026, 12, 9, 9));
    await repo.trustDevice(deviceId: 'phone', certFingerprint: 'f' * 64, name: 'iPhone');
    await db.into(db.plays).insert(PlaysCompanion.insert(
        id: 'p-phone',
        hlc: HlcClock('phone').send().toString(),
        trackId: a.id,
        deviceId: 'phone',
        playedAt: DateTime(2026, 12, 9, 10).millisecondsSinceEpoch));

    final r = (await stats.summary(StatsPeriod.week)).recent;
    expect(r.map((x) => x.track.title), ['First', 'Second', 'First']);
    expect(r.first.deviceId, 'phone');
    expect(r.first.deviceName, 'iPhone');
    expect(r[1].deviceId, 'me');
  });

  test('top artists link to the library page only when it has their songs',
      () async {
    final a = await track('Solo', artist: 'Daft Punk', album: 'Discovery');
    final b = await track('Duet',
        artist: 'Daft Punk, Pharrell Williams', album: 'RAM');
    final c = await track('Comp',
        artist: 'Someone', album: 'Hits', albumArtist: 'Various Artists');
    final d = await track('Band', artist: 'Singer', album: 'X',
        albumArtist: 'The Band');
    for (final t in [a, b, b, c, c, c, d]) {
      await play(t, DateTime(2026, 12, 8));
    }
    final s = await stats.summary(StatsPeriod.week);
    final pages = {for (final x in s.topArtists) x.name: x.page};
    expect(pages, {
      'Daft Punk': 'Daft Punk',
      'Various Artists': null,
      'The Band': null,
    });
  });

  test('recently played: as many as the page shows', () async {
    final t = await track('Loop');
    for (var i = 0; i < 15; i++) {
      await play(t, DateTime(2026, 12, 9, 1, i));
    }
    expect((await stats.summary(StatsPeriod.week)).recent,
        hasLength(StatsRepository.recentCount));
  });

  test('a burst of writes gives one new summary', () async {
    final t = await track('Burst', artist: 'A');
    final got = <StatsSummary>[];
    final sub = stats
        .watch(StatsPeriod.week, debounce: const Duration(milliseconds: 250))
        .listen(got.add);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(got, hasLength(1));
    for (var i = 0; i < 10; i++) {
      await play(t, DateTime(2026, 12, 9, 2, i));
    }
    await Future<void>.delayed(const Duration(milliseconds: 800));
    expect(got, hasLength(2));
    expect(got.last.plays, 10);
    await sub.cancel();
  });

  test('nothing is computed while paused; one catch-up on resume', () async {
    final t = await track('Hidden', artist: 'A');
    final got = <StatsSummary>[];
    final sub = stats
        .watch(StatsPeriod.week, debounce: const Duration(milliseconds: 20))
        .listen(got.add);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(got, hasLength(1));
    sub.pause();
    for (var i = 0; i < 3; i++) {
      await play(t, DateTime(2026, 12, 9, 2, i));
      await Future<void>.delayed(const Duration(milliseconds: 60));
    }
    sub.resume();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(got, hasLength(2));
    expect(got.last.plays, 3);
    await sub.cancel();
  });

  test('50,000 plays are summed quickly', () async {
    final tracks = [
      for (var i = 0; i < 500; i++)
        await track('Song $i', artist: 'Artist ${i % 60}', album: 'Album ${i % 90}'),
    ];
    final start = DateTime(2026, 1, 1).millisecondsSinceEpoch;
    await db.batch((b) {
      for (var i = 0; i < 50000; i++) {
        b.insert(
            db.plays,
            PlaysCompanion.insert(
                id: 'p$i',
                hlc: '0000000000001-00000-me',
                trackId: tracks[i % tracks.length].id,
                deviceId: 'me',
                playedAt: start + i * 9 * _min,
                listenedMs: const Value(180000)));
      }
    });
    // Warm up (statement preparation), then time each period.
    await stats.summary(StatsPeriod.year);
    for (final p in StatsPeriod.values) {
      final sw = Stopwatch()..start();
      final s = await stats.summary(p);
      sw.stop();
      expect(sw.elapsedMilliseconds, lessThan(400), reason: '$p');
      if (p == StatsPeriod.year) expect(s.plays, greaterThan(40000));
    }
  });

  test('the history keeps every play, newest first, past the page\'s ten',
      () async {
    final a = await track('A'), b = await track('B');
    for (var i = 0; i < 15; i++) {
      await play(i.isEven ? a : b, now.subtract(Duration(minutes: i)));
    }
    final h = await stats.history();
    expect(h, hasLength(15));
    expect(h.first.track.title, 'A');
    expect(h[1].track.title, 'B');
    for (var i = 1; i < h.length; i++) {
      expect(h[i - 1].playedAt, greaterThanOrEqualTo(h[i].playedAt));
    }
    expect(await stats.history(limit: 4), hasLength(4));
  });

  test('the history leaves out deleted songs and follows new plays',
      () async {
    final a = await track('A'), gone = await track('Gone');
    await play(a, now.subtract(const Duration(hours: 1)));
    await play(gone, now.subtract(const Duration(hours: 2)));
    await repo.deleteTrack(gone.id);
    expect((await stats.watchHistory().first).map((p) => p.track.title),
        ['A']);
    // A new play shows without asking again.
    final later = expectLater(
        stats.watchHistory().map((h) => h.length), emitsThrough(2));
    await play(a, now);
    await later;
  });
}
