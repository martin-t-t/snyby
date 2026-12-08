import 'package:drift/drift.dart';

import '../db/database.dart';
import '../db/tables.dart';

/// Local (never synced) state about paired devices, and the sync activity
/// log. Writes here create no `changes` rows.
class PeerRepository {
  PeerRepository(this.db, {int Function()? nowMillis})
      : _now = nowMillis ?? (() => DateTime.now().millisecondsSinceEpoch);

  final AppDatabase db;
  final int Function() _now;

  // ------------------------------------------------------------------ peers

  /// Adds the peer, or replaces its name and certificate after a re-pair.
  /// Sync progress is reset when the certificate changes.
  Future<void> savePeer({
    required String deviceId,
    required String name,
    required Uint8List certDer,
    required String certFingerprint,
  }) =>
      db.transaction(() async {
        final old = await peer(deviceId);
        if (old == null) {
          await db.into(db.peers).insert(PeersCompanion.insert(
              deviceId: deviceId,
              name: name,
              certDer: certDer,
              certFingerprint: certFingerprint));
          return;
        }
        final sameCert = old.certFingerprint == certFingerprint;
        await (db.update(db.peers)..where((p) => p.deviceId.equals(deviceId)))
            .write(PeersCompanion(
          name: Value(name),
          certDer: Value(certDer),
          certFingerprint: Value(certFingerprint),
          lastSyncedSeqFromThem:
              sameCert ? const Value.absent() : const Value(0),
        ));
      });

  Future<Peer?> peer(String deviceId) =>
      (db.select(db.peers)..where((p) => p.deviceId.equals(deviceId)))
          .getSingleOrNull();

  Future<Peer?> peerByFingerprint(String fingerprint) =>
      (db.select(db.peers)..where((p) => p.certFingerprint.equals(fingerprint)))
          .getSingleOrNull();

  Stream<List<Peer>> watchPeers() =>
      (db.select(db.peers)..orderBy([(p) => OrderingTerm(expression: p.name)]))
          .watch();

  Future<void> markSeen(String deviceId, String host) =>
      _update(deviceId, PeersCompanion(
          lastSeen: Value(_now()), lastHost: Value(host)));

  Future<void> setLastSyncedSeq(String deviceId, int seq) =>
      _update(deviceId, PeersCompanion(lastSyncedSeqFromThem: Value(seq)));

  /// Pauses pulling from [deviceId] (e.g. the bulk-deletion guard).
  Future<void> pause(String deviceId, String reason, {int pendingDeletes = 0}) =>
      _update(deviceId, PeersCompanion(
          pausedReason: Value(reason), pendingDeletes: Value(pendingDeletes)));

  Future<void> resume(String deviceId) => _update(deviceId,
      const PeersCompanion(pausedReason: Value(null), pendingDeletes: Value(0)));

  Future<void> removePeer(String deviceId) =>
      (db.delete(db.peers)..where((p) => p.deviceId.equals(deviceId))).go();

  Future<void> _update(String deviceId, PeersCompanion c) =>
      (db.update(db.peers)..where((p) => p.deviceId.equals(deviceId))).write(c);

  // --------------------------------------------------------------- sync log

  /// Appends to the activity log and drops rows beyond [kSyncLogKeep].
  Future<void> log(SyncLogKind kind, String summary,
          {String? peerId, int itemCount = 0}) =>
      db.transaction(() async {
        await db.into(db.syncLog).insert(SyncLogCompanion.insert(
            at: _now(),
            kind: kind,
            summary: summary,
            peerId: Value(peerId),
            itemCount: Value(itemCount)));
        await db.customStatement(
            'DELETE FROM sync_log WHERE id <= '
            '(SELECT MAX(id) FROM sync_log) - ?',
            [kSyncLogKeep]);
      });

  /// Tombstones from [peerId] counted by the guard since [sinceMillis].
  Future<int> deletionsSince(String peerId, int sinceMillis) async {
    final r = await db.customSelect(
        'SELECT COALESCE(SUM(item_count), 0) AS n FROM sync_log '
        "WHERE kind = 'deleted' AND peer_id = ? AND at > ?",
        variables: [Variable.withString(peerId), Variable.withInt(sinceMillis)],
        readsFrom: {db.syncLog}).getSingle();
    return r.read<int>('n');
  }

  /// Newest first.
  Stream<List<SyncLogEntry>> watchLog({int limit = 100}) =>
      (db.select(db.syncLog)
            ..orderBy([(l) => OrderingTerm.desc(l.id)])
            ..limit(limit))
          .watch();
}
