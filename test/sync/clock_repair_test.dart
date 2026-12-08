import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/sync/change_codec.dart';
import 'package:snyby/sync/clock_repair.dart';
import 'package:snyby/sync/merger.dart';

final _base = DateTime.utc(2026, 12, 8).millisecondsSinceEpoch;
const _day = 24 * 3600 * 1000;

class Device {
  Device(this.id, this.now) {
    db = AppDatabase.memory();
    clock = HlcClock(id, nowMillis: () => now);
    repo = LibraryRepository(db, clock, deviceId: id, nowMillis: () => now);
    merger = Merger(db, clock, nowMillis: () => now);
    repair = ClockRepair(db, clock, deviceId: id, nowMillis: () => now);
  }

  final String id;
  int now;
  late final AppDatabase db;
  late final HlcClock clock;
  late final LibraryRepository repo;
  late final Merger merger;
  late final ClockRepair repair;

  /// Everything [from] has, through the wire codec, validated at this
  /// device's time.
  Future<ChangePage> pageFrom(Device from) async {
    final rows = (await from.db.select(from.db.changes).get())
      ..sort((a, b) => a.seq.compareTo(b.seq));
    return ChangeCodec.decodePage(
        ChangeCodec.encodePage([for (final c in rows) ChangeRow.fromChange(c)],
            nextAfter: rows.isEmpty ? 0 : rows.last.seq, more: false),
        nowMillis: now);
  }

  Future<int> trackCount() async =>
      (await db.select(db.tracks).get()).where((t) => !t.deleted).length;
}

NewTrack _track(String c) => NewTrack(
    contentHash: c * 64, title: 'Song $c', fileExt: 'mp3', fileSize: 10);

void main() {
  late Device a, b;
  setUp(() {
    a = Device('dev-a', _base);
    b = Device('dev-b', _base);
  });
  tearDown(() async {
    await a.db.close();
    await b.db.close();
  });

  test('nothing to repair with a correct clock', () async {
    await a.repo.createTrack(_track('a'));
    final s = await a.repair.check();
    expect(s.needsRepair, isFalse);
    expect(s.canRepair, isFalse);
    expect(s.reason, isNull);
    await expectLater(a.repair.repair(), throwsStateError);
  });

  test('rows a few minutes ahead are normal', () async {
    a.now = _base + 60 * 1000;
    await a.repo.createTrack(_track('a'));
    a.now = _base;
    expect((await a.repair.check()).needsRepair, isFalse);
  });

  test('future rows are re-stamped once the clock is fixed, and peers take '
      'them', () async {
    a.now = _base + 3 * _day;
    final t = await a.repo.createTrack(_track('a'));
    final pl = await a.repo.createPlaylist('Mix');
    await a.repo.addToPlaylist(pl.id, t.id);

    // Before the fix, the peer refuses everything.
    var page = await b.pageFrom(a);
    expect(page.changes, isEmpty);
    expect(page.rejected, isNotEmpty);
    expect(page.rejected.map((r) => r.reason).toSet(),
        {RejectReason.future});

    a.now = _base;
    final state = await a.repair.check();
    expect(state.needsRepair, isTrue);
    expect(state.canRepair, isTrue);
    final rowsBefore = (await a.db.select(a.db.changes).get()).length;
    final n = await a.repair.repair();
    expect(n, state.futureRows);
    expect(n, rowsBefore);

    // Same rows, same data, now stamped in the present.
    expect((await a.db.select(a.db.changes).get()).length, rowsBefore);
    expect((await a.repo.trackById(t.id))!.title, 'Song a');
    expect((await a.repair.check()).needsRepair, isFalse);
    final next = a.clock.send();
    expect(next.millis, lessThan(_base + 5 * 60 * 1000));
    expect(next.compareTo(Hlc.parse(t.hlc)), lessThan(0));

    page = await b.pageFrom(a);
    expect(page.rejected, isEmpty);
    final r = await b.merger.apply(page.changes, fromPeer: a.id);
    expect(r.applied, rowsBefore);
    expect(await b.trackCount(), 1);
    expect(await b.db.select(b.db.playlistItems).get(), hasLength(1));
  });

  test('other devices\' rows are left alone', () async {
    b.now = _base + 3600 * 1000;
    await b.repo.createTrack(_track('b'));
    a.now = _base + 3600 * 1000;
    await a.merger.apply((await a.pageFrom(b)).changes, fromPeer: b.id);
    a.now = _base + 3 * _day;
    await a.repo.createTrack(_track('a'));
    final bRow = (await a.db.select(a.db.changes).get())
        .singleWhere((c) => c.originDevice == b.id);

    a.now = _base + 3600 * 1000;
    expect(await a.repair.repair(), 1);
    final after = (await a.db.select(a.db.changes).get())
        .singleWhere((c) => c.originDevice == b.id);
    expect(after.hlc, bRow.hlc);
    expect(after.seq, bRow.seq);
  });

  test('refused while the date is before SnyBy existed', () async {
    await a.repo.createTrack(_track('a'));
    a.now = DateTime.utc(2025, 1, 1).millisecondsSinceEpoch;
    final s = await a.repair.check();
    expect(s.needsRepair, isTrue);
    expect(s.canRepair, isFalse);
    expect(s.reason, isNotNull);
    await expectLater(a.repair.repair(), throwsStateError);
  });

  test('refused while this device is a day behind the others', () async {
    a.now = b.now = _base + 3 * _day;
    await a.repo.createTrack(_track('a'));
    await b.repo.createTrack(_track('b'));
    await a.merger.apply((await a.pageFrom(b)).changes, fromPeer: b.id);

    // Wall clock "fixed" to a date three days behind device B.
    a.now = _base;
    final s = await a.repair.check();
    expect(s.needsRepair, isTrue);
    expect(s.canRepair, isFalse);
    expect(s.reason, contains('other devices'));
    await expectLater(a.repair.repair(), throwsStateError);
  });

  test('rows peers already took stay, and later edits still win over them',
      () async {
    // Two hours ahead: peers accept it.
    a.now = _base + 2 * 3600 * 1000;
    final t = await a.repo.createTrack(_track('a'));
    final page = await b.pageFrom(a);
    expect(page.rejected, isEmpty);
    await b.merger.apply(page.changes, fromPeer: a.id);
    // Three days ahead: peers refuse it.
    a.now = _base + 3 * _day;
    await a.repo.createTrack(_track('c'));

    a.now = _base;
    final state = await a.repair.check();
    expect(state.futureRows, 1);
    expect(await a.repair.repair(), 1);
    expect((await a.repo.trackById(t.id))!.hlc, t.hlc);

    // A rename made after the repair reaches the peer and wins there.
    await a.repo.updateTrackTags(t.id, title: 'Renamed');
    final again = await b.pageFrom(a);
    expect(again.rejected, isEmpty);
    await b.merger.apply(again.changes, fromPeer: a.id);
    expect((await b.repo.trackById(t.id))!.title, 'Renamed');
  });
}
