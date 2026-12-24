import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/player/stats_recorder.dart';

void main() {
  late AppDatabase db;
  late LibraryRepository repo;
  late StatsRecorder rec;
  late String id;

  setUp(() async {
    db = AppDatabase.memory();
    repo = LibraryRepository(db, HlcClock('d'), deviceId: 'd');
    rec = StatsRecorder(repo, nowMillis: () => 777);
    id = (await repo.createTrack(const NewTrack(
            contentHash: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
            title: 't',
            fileExt: 'mp3',
            fileSize: 1)))
        .id;
  });
  tearDown(() => db.close());

  Future<void> playSeconds(int from, int to) async {
    for (var s = from; s <= to; s++) {
      await rec.onPosition(Duration(seconds: s));
    }
  }

  test('counts once at 50 % of duration', () async {
    rec.startTrack(id, const Duration(seconds: 60));
    await rec.onPlaying(true);
    await playSeconds(0, 29);
    expect(await repo.playCount(id), 0);
    await playSeconds(30, 59);
    expect(await repo.playCount(id), 1);
    expect((await repo.statsFor(id))!.lastPlayedAt, 777);
  });

  test('counts at 4 minutes for long tracks', () async {
    rec.startTrack(id, const Duration(minutes: 20));
    await rec.onPlaying(true);
    await playSeconds(0, 239);
    expect(await repo.playCount(id), 0);
    await playSeconds(240, 241);
    expect(await repo.playCount(id), 1);
  });

  test('seeking forward does not count as listening', () async {
    rec.startTrack(id, const Duration(seconds: 60));
    await rec.onPlaying(true);
    await rec.onPosition(Duration.zero);
    await rec.onPosition(const Duration(seconds: 55));
    expect(await repo.playCount(id), 0);
  });

  test('position saved every 10 s and on pause', () async {
    rec.startTrack(id, const Duration(minutes: 10));
    await rec.onPlaying(true);
    await playSeconds(0, 10);
    expect((await repo.statsFor(id))!.positionMs, 10000);
    await playSeconds(11, 13);
    await rec.onPlaying(false);
    expect((await repo.statsFor(id))!.positionMs, 13000);
  });

  test('completed resets position to 0', () async {
    rec.startTrack(id, const Duration(seconds: 30));
    await rec.onPlaying(true);
    await playSeconds(0, 20);
    await rec.onCompleted();
    expect((await repo.statsFor(id))!.positionMs, 0);
  });

  test('a counted play goes into the history with the time listened',
      () async {
    rec.startTrack(id, const Duration(seconds: 60));
    await rec.onPlaying(true);
    await playSeconds(0, 29);
    expect(await db.select(db.plays).get(), isEmpty);
    await playSeconds(30, 31);
    var play = await db.select(db.plays).getSingle();
    expect(play.trackId, id);
    expect(play.deviceId, 'd');
    expect(play.listenedMs, 30000);

    // Listening on, then a pause: the time is brought up to date.
    await playSeconds(32, 45);
    await rec.onPlaying(false);
    play = await db.select(db.plays).getSingle();
    expect(play.listenedMs, 45000);

    // A seek forward adds nothing; the end of the song updates it.
    await rec.onPlaying(true);
    await rec.onPosition(const Duration(seconds: 58));
    await playSeconds(59, 60);
    await rec.onCompleted();
    play = await db.select(db.plays).getSingle();
    expect(play.listenedMs, 47000);
  });

  test('the time listened is brought up to date while the song plays',
      () async {
    rec.startTrack(id, const Duration(seconds: 120));
    await rec.onPlaying(true);
    await playSeconds(0, 89);
    expect((await db.select(db.plays).getSingle()).listenedMs, 60000);
    await playSeconds(90, 95);
    expect((await db.select(db.plays).getSingle()).listenedMs, 90000);
  });

  test('a song change during the count write leaves the new song alone',
      () async {
    rec.startTrack(id, const Duration(seconds: 60));
    await rec.onPlaying(true);
    await playSeconds(0, 29);
    // The count is written (not awaited, like the player does)...
    final writing = rec.onPosition(const Duration(seconds: 30));
    // ... while the next song starts.
    rec.startTrack(id, const Duration(seconds: 600));
    await writing;
    expect(rec.counted, isFalse);
    await playSeconds(0, 10);
    await rec.stop();
    // The first play keeps its own listened time.
    final play = await db.select(db.plays).getSingle();
    expect(play.listenedMs, 30000);
  });

  test('changing song updates the previous play; an uncounted song adds none',
      () async {
    rec.startTrack(id, const Duration(seconds: 60));
    await rec.onPlaying(true);
    await playSeconds(0, 40);
    rec.startTrack(id, const Duration(seconds: 60));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect((await db.select(db.plays).getSingle()).listenedMs, 40000);
    await playSeconds(0, 10);
    await rec.stop();
    expect(await db.select(db.plays).get(), hasLength(1));
  });

  test('a counted play is one transaction: count, last played, history',
      () async {
    rec.startTrack(id, const Duration(seconds: 60));
    await rec.onPlaying(true);
    await playSeconds(0, 30);
    expect(await repo.playCount(id), 1);
    final stats = (await repo.statsFor(id))!;
    expect(stats.lastPlayedAt, 777);
    expect(stats.positionMs, 0);
    expect(await db.select(db.plays).get(), hasLength(1));
  });

  test('a counted play that fails half way leaves nothing behind', () async {
    final failing = _FailingHistoryRepo(db);
    await expectLater(
        failing.countPlay(id, atMillis: 5, playedAt: 1, listenedMs: 2),
        throwsStateError);
    // Neither the count nor the last played date: all or nothing.
    expect(await failing.playCount(id), 0);
    expect((await failing.statsFor(id))?.lastPlayedAt, isNull);
    expect(await db.select(db.plays).get(), isEmpty);
    expect(await db.select(db.trackPlayCounts).get(), isEmpty);
  });
}

/// The play history write fails (a full disk, a locked database).
class _FailingHistoryRepo extends LibraryRepository {
  _FailingHistoryRepo(AppDatabase db) : super(db, HlcClock('d'), deviceId: 'd');

  @override
  Future<Play> recordPlay(String trackId,
          {required int playedAt, int listenedMs = 0}) =>
      throw StateError('history write failed');
}
