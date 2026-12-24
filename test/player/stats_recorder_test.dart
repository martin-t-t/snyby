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

  test('every song listened to counts once, after 5 seconds', () async {
    rec.startTrack(id, const Duration(minutes: 20));
    await rec.onPlaying(true);
    await playSeconds(0, 4);
    expect(await repo.playCount(id), 0);
    await playSeconds(5, 300);
    expect(await repo.playCount(id), 1);
    expect((await repo.statsFor(id))!.lastPlayedAt, 777);
  });

  test('20 seconds of a song are kept, with their time', () async {
    rec.startTrack(id, const Duration(minutes: 4));
    await rec.onPlaying(true);
    await playSeconds(0, 20);
    await rec.stop();
    expect(await repo.playCount(id), 1);
    expect((await db.select(db.plays).getSingle()).listenedMs, 20000);
  });

  test('a very short song counts at half of it', () async {
    rec.startTrack(id, const Duration(seconds: 6));
    await rec.onPlaying(true);
    await playSeconds(0, 2);
    expect(await repo.playCount(id), 0);
    await playSeconds(3, 3);
    expect(await repo.playCount(id), 1);
  });

  test('a playing song writes once every 30 s, no more', () async {
    rec.startTrack(id, const Duration(minutes: 4));
    await rec.onPlaying(true);
    await playSeconds(0, 5);
    Future<int> seq() async => (await db
            .customSelect('SELECT MAX(seq) AS n FROM changes')
            .getSingle())
        .read<int>('n');
    final before = await seq();
    await playSeconds(6, 34);
    expect(await seq(), before);
    await playSeconds(35, 64);
    expect(await seq(), before + 1);
  });

  test('seeking forward does not count as listening', () async {
    rec.startTrack(id, const Duration(seconds: 60));
    await rec.onPlaying(true);
    await rec.onPosition(Duration.zero);
    await rec.onPosition(const Duration(seconds: 55));
    expect(await repo.playCount(id), 0);
  });

  test('a counted play goes into the history with the time listened',
      () async {
    rec.startTrack(id, const Duration(seconds: 60));
    await rec.onPlaying(true);
    await playSeconds(0, 4);
    expect(await db.select(db.plays).get(), isEmpty);
    await playSeconds(5, 31);
    var play = await db.select(db.plays).getSingle();
    expect(play.trackId, id);
    expect(play.deviceId, 'd');
    expect(play.listenedMs, 5000);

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
    await playSeconds(0, 34);
    expect((await db.select(db.plays).getSingle()).listenedMs, 5000);
    await playSeconds(35, 40);
    expect((await db.select(db.plays).getSingle()).listenedMs, 35000);
  });

  test('a song change during the count write leaves the new song alone',
      () async {
    rec.startTrack(id, const Duration(seconds: 60));
    await rec.onPlaying(true);
    await playSeconds(0, 4);
    // The count is written (not awaited, like the player does)...
    final writing = rec.onPosition(const Duration(seconds: 5));
    // ... while the next song starts.
    rec.startTrack(id, const Duration(seconds: 600));
    await writing;
    expect(rec.counted, isFalse);
    await playSeconds(0, 4);
    await rec.stop();
    // The first play keeps its own listened time.
    final play = await db.select(db.plays).getSingle();
    expect(play.listenedMs, 5000);
  });

  test('changing song updates the previous play; an uncounted song adds none',
      () async {
    rec.startTrack(id, const Duration(seconds: 60));
    await rec.onPlaying(true);
    await playSeconds(0, 40);
    rec.startTrack(id, const Duration(seconds: 60));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect((await db.select(db.plays).getSingle()).listenedMs, 40000);
    await playSeconds(0, 4);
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
