import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:logging/logging.dart';

import '../core/hlc.dart';
import '../data/db/database.dart';
import 'change_codec.dart';
import 'merger.dart';

final _log = Logger('sync.clock');

/// No real clock reads earlier than this: SnyBy did not exist yet.
final kClockFloor = DateTime.utc(2026, 12, 1);

class ClockState {
  const ClockState({
    required this.futureRows,
    required this.canRepair,
    this.reason,
  });

  /// This device's rows stamped more than [kMaxFutureMillis] after the
  /// current wall clock: the rows other devices refuse. Rows less far ahead
  /// were accepted, and are left as they are.
  final int futureRows;

  /// Whether [ClockRepair.repair] is allowed now.
  final bool canRepair;

  /// Why not, when [canRepair] is false and there is something to repair.
  final String? reason;

  /// Peers refuse rows more than 24 h ahead of them: that is when the user
  /// is told to repair.
  bool get needsRepair => futureRows > 0;
}

/// Recovery from a wall clock that was once set in the future (decision D2).
///
/// Rows this device stamped while its clock was ahead carry future HLCs:
/// peers refuse them and every new edit inherits the inflated clock. Once
/// the user has fixed the date, [repair] moves the clock back and re-stamps
/// those rows with fresh HLCs through the change log, so peers accept them.
/// Such rows may lose to edits other devices made in the meantime.
///
/// The clock never goes back below a row other devices may already hold (any
/// row that is not re-stamped): an edit made after the repair must still win
/// over them.
///
/// Refused while the wall clock still looks wrong: before [kClockFloor], or
/// more than 24 h behind changes received from other devices.
class ClockRepair {
  ClockRepair(this.db, this.clock, {required this.deviceId, int Function()? nowMillis})
      : _now = nowMillis ?? (() => DateTime.now().millisecondsSinceEpoch);

  final AppDatabase db;
  final HlcClock clock;
  final String deviceId;
  final int Function() _now;

  Future<ClockState> check() async {
    final wall = _now();
    var future = 0, maxOthers = 0;
    for (final c in await db.select(db.changes).get()) {
      final p = jsonDecode(c.payload) as Map<String, dynamic>;
      var mine = false;
      for (final f in hlcFieldsOf(c.entity)) {
        final raw = p[f] as String?;
        if (raw == null) continue;
        final h = Hlc.parse(raw);
        if (h.deviceId == deviceId) {
          if (_isMineInFuture(h, wall)) mine = true;
        } else if (h.millis > maxOthers) {
          maxOthers = h.millis;
        }
      }
      if (mine) future++;
    }
    String? reason;
    if (wall < kClockFloor.millisecondsSinceEpoch) {
      reason = 'The date on this device is wrong. Set it, then try again.';
    } else if (wall < maxOthers - kMaxFutureMillis) {
      reason = 'Your other devices are more than a day ahead of this one. '
          'Check the date on this device.';
    }
    return ClockState(
        futureRows: future, canRepair: future > 0 && reason == null, reason: reason);
  }

  /// Re-stamps this device's future rows. Returns how many rows changed.
  Future<int> repair() async {
    final state = await check();
    if (!state.canRepair) {
      throw StateError(state.reason ?? 'nothing to repair');
    }
    final wall = _now();
    var count = 0;
    await db.transaction(() async {
      final rows = await (db.select(db.changes)
            ..orderBy([(c) => OrderingTerm(expression: c.seq)]))
          .get();
      // The newest stamp that stays: other devices may already have it.
      Hlc? floor;
      for (final c in rows) {
        final p = jsonDecode(c.payload) as Map<String, dynamic>;
        for (final f in hlcFieldsOf(c.entity)) {
          final raw = p[f] as String?;
          if (raw == null) continue;
          final h = Hlc.parse(raw);
          if (_isMineInFuture(h, wall)) continue;
          if (floor == null || h.compareTo(floor) > 0) floor = h;
        }
      }
      if (floor != null && floor.millis >= wall) {
        clock.resetTo(floor.millis, counter: floor.counter);
      } else {
        clock.resetTo(wall);
      }
      for (final c in rows) {
        final p = jsonDecode(c.payload) as Map<String, dynamic>;
        final fields = hlcFieldsOf(c.entity);
        final stale = [
          for (final f in fields)
            if (p[f] case final String raw
                when _isMineInFuture(Hlc.parse(raw), wall))
              f,
        ];
        if (stale.isEmpty) continue;
        final h = clock.send().toString();
        for (final f in stale) {
          p[f] = h;
        }
        await writeSyncedRow(db, c.entity, p);
        final maxHlc = fields
            .map((f) => p[f] as String?)
            .whereType<String>()
            .reduce((a, b) => a.compareTo(b) >= 0 ? a : b);
        await (db.delete(db.changes)..where((x) => x.seq.equals(c.seq))).go();
        await db.into(db.changes).insert(ChangesCompanion.insert(
              entity: c.entity,
              entityId: c.entityId,
              hlc: maxHlc,
              payload: jsonEncode(p),
              originDevice: Hlc.parse(maxHlc).deviceId,
            ));
        count++;
      }
    });
    _log.warning('clock repaired: $count row(s) re-stamped');
    return count;
  }

  bool _isMineInFuture(Hlc h, int wall) =>
      h.deviceId == deviceId &&
      h.millis > wall + kMaxFutureMillis;
}
