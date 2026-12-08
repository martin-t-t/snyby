import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/sync/change_codec.dart';
import 'package:snyby/sync/merger.dart';

const _day = 24 * 3600 * 1000;

class Device {
  Device(this.id, this.now) {
    db = AppDatabase.memory();
    clock = HlcClock(id, nowMillis: () => now);
    repo = LibraryRepository(db, clock, deviceId: id, nowMillis: () => now);
    merger = Merger(db, clock, nowMillis: () => now);
  }

  final String id;
  int now;
  late final AppDatabase db;
  late final HlcClock clock;
  late final LibraryRepository repo;
  late final Merger merger;

  /// Everything [from] has, through the wire codec.
  Future<ChangePage> pageFrom(Device from) async {
    final rows = (await from.db.select(from.db.changes).get())
      ..sort((a, b) => a.seq.compareTo(b.seq));
    return ChangeCodec.decodePage(
        ChangeCodec.encodePage([for (final c in rows) ChangeRow.fromChange(c)],
            nextAfter: rows.isEmpty ? 0 : rows.last.seq, more: false),
        nowMillis: now);
  }

  Future<MergeResult> pull(Device from) async =>
      merger.apply((await pageFrom(from)).changes, fromPeer: from.id);
}

final _base = DateTime.utc(2026, 12, 9).millisecondsSinceEpoch;

void main() {
  late Device a, b;
  late String trackId;
  setUp(() async {
    a = Device('dev-a', _base);
    b = Device('dev-b', _base);
    trackId = (await a.repo.createTrack(const NewTrack(
            contentHash:
                'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
            title: 'Song',
            fileExt: 'mp3',
            fileSize: 10)))
        .id;
  });
  tearDown(() async {
    await a.db.close();
    await b.db.close();
  });

  test('a play reaches the other device, once', () async {
    final p = await a.repo
        .recordPlay(trackId, playedAt: _base - 60000, listenedMs: 31000);
    expect((await b.pull(a)).applied, greaterThanOrEqualTo(2));
    final onB = await b.db.select(b.db.plays).get();
    expect(onB, hasLength(1));
    expect(onB.single.id, p.id);
    expect(onB.single.deviceId, 'dev-a');
    expect(onB.single.playedAt, _base - 60000);
    expect(onB.single.listenedMs, 31000);

    // The same rows again change nothing.
    final again = await b.pull(a);
    expect(again.applied, 0);
    expect(await b.db.select(b.db.plays).get(), hasLength(1));
  });

  test('the listened time grows on the device that played, and syncs',
      () async {
    final p = await a.repo.recordPlay(trackId, playedAt: _base, listenedMs: 30000);
    await b.pull(a);
    a.now += 1000;
    await a.repo.updatePlayListened(p.id, 58000);
    await b.pull(a);
    final onB = await b.db.select(b.db.plays).getSingle();
    expect(onB.listenedMs, 58000);
    // One change row per play, however often it is updated.
    final changes = (await a.db.select(a.db.changes).get())
        .where((c) => c.entity == SyncEntity.plays);
    expect(changes, hasLength(1));
  });

  test("another device's play is never edited here", () async {
    final p = await a.repo.recordPlay(trackId, playedAt: _base, listenedMs: 30000);
    await b.pull(a);
    await b.repo.updatePlayListened(p.id, 1);
    expect((await b.db.select(b.db.plays).getSingle()).listenedMs, 30000);
  });

  Map<String, dynamic> wire(Map<String, dynamic> payload) => {
        'seq': 1,
        'entity': SyncEntity.plays,
        'id': payload['id'],
        'hlc': payload['hlc'],
        'origin': 'dev-a',
        'payload': payload,
      };

  test('a play dated in the far future or with negative time is refused',
      () async {
    final p = (await a.repo
            .recordPlay(trackId, playedAt: _base, listenedMs: 30000))
        .toJson();
    final future = Map<String, dynamic>.of(p)..['playedAt'] = _base + 3 * _day;
    final negative = Map<String, dynamic>.of(p)..['listenedMs'] = -5;
    final ok = ChangeCodec.decodeRow(jsonDecode(jsonEncode(wire(p))),
        nowMillis: _base);
    expect(ok, isA<ChangeRow>());
    final r1 = ChangeCodec.decodeRow(jsonDecode(jsonEncode(wire(future))),
        nowMillis: _base);
    expect((r1 as RejectedChange).reason, RejectReason.future);
    final r2 = ChangeCodec.decodeRow(jsonDecode(jsonEncode(wire(negative))),
        nowMillis: _base);
    expect((r2 as RejectedChange).reason, RejectReason.badPayload);
  });
}
