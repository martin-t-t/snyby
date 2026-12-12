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
        if (!sameCert) await _forgetDomains(deviceId);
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

  Future<void> removePeer(String deviceId) => db.transaction(() async {
        await _forgetDomains(deviceId);
        await (db.delete(db.peers)..where((p) => p.deviceId.equals(deviceId)))
            .go();
      });

  // ---------------------------------------------------- per sync (after 0.7.9)

  Future<void> _forgetDomains(String deviceId) =>
      (db.delete(db.peerDomains)..where((d) => d.deviceId.equals(deviceId)))
          .go();

  /// How far the [domain] sync with [deviceId] got, or null before its
  /// first one.
  Future<PeerDomain?> domainState(String deviceId, String domain) =>
      (db.select(db.peerDomains)
            ..where((d) => d.deviceId.equals(deviceId) & d.domain.equals(domain)))
          .getSingleOrNull();

  /// Highest seq of [deviceId]'s change log merged here for [domain].
  Future<int> seqFromThem(String deviceId, String domain) async =>
      (await domainState(deviceId, domain))?.seqFromThem ?? 0;

  Future<void> setSeqFromThem(String deviceId, String domain, int seq) =>
      _upsertDomain(deviceId, domain, PeerDomainsCompanion(seqFromThem: Value(seq)));

  /// [deviceId] was sent this device's [domain] changes up to [seq].
  Future<void> setSeqSent(String deviceId, String domain, int seq) =>
      _upsertDomain(deviceId, domain, PeerDomainsCompanion(seqSent: Value(seq)));

  /// The [domain] sync with [deviceId] just finished.
  Future<void> markSynced(String deviceId, String domain) => _upsertDomain(
      deviceId, domain, PeerDomainsCompanion(syncedAt: Value(_now())));

  Future<void> _upsertDomain(
      String deviceId, String domain, PeerDomainsCompanion c) async {
    await db.into(db.peerDomains).insert(
        PeerDomainsCompanion.insert(deviceId: deviceId, domain: domain),
        mode: InsertMode.insertOrIgnore);
    await (db.update(db.peerDomains)
          ..where((d) => d.deviceId.equals(deviceId) & d.domain.equals(domain)))
        .write(c);
  }

  /// Every paired device's state for [domain], by device id.
  Stream<Map<String, PeerDomain>> watchDomain(String domain) =>
      (db.select(db.peerDomains)..where((d) => d.domain.equals(domain)))
          .watch()
          .map((rows) => {for (final r in rows) r.deviceId: r});

  /// Per paired device: this device's changes of [entities] it was not sent
  /// yet (rows that came from that device itself left out).
  Stream<Map<String, int>> watchPending(String domain, Set<String> entities) {
    final marks = List.filled(entities.length, '?').join(', ');
    return db
        .customSelect(
            'SELECT p.device_id AS id, (SELECT COUNT(*) FROM changes c '
            'WHERE c.seq > COALESCE(d.seq_sent, 0) '
            'AND c.origin_device <> p.device_id '
            'AND c.entity IN ($marks)) AS n '
            'FROM peers p LEFT JOIN peer_domains d '
            'ON d.device_id = p.device_id AND d.domain = ?',
            variables: [
              for (final e in entities) Variable.withString(e),
              Variable.withString(domain),
            ],
            readsFrom: {db.peers, db.peerDomains, db.changes})
        .watch()
        .map((rows) => {
              for (final r in rows) r.read<String>('id'): r.read<int>('n'),
            });
  }

  Future<void> _update(String deviceId, PeersCompanion c) =>
      (db.update(db.peers)..where((p) => p.deviceId.equals(deviceId))).write(c);

  // --------------------------------------------------------------- sync log

  /// Appends to the activity log and drops rows beyond [kSyncLogKeep],
  /// except the guard's count ([SyncLogKind.deleted] rows younger than
  /// [kBulkDeleteWindow]): a peer can make this device log (every pull it
  /// asks for does), and must not flush its own deletions out that way.
  /// [domain]: the sync it is about (`music`, `anime`), null for both.
  Future<void> log(SyncLogKind kind, String summary,
          {String? peerId, int itemCount = 0, String? domain}) =>
      db.transaction(() async {
        await db.into(db.syncLog).insert(SyncLogCompanion.insert(
            at: _now(),
            kind: kind,
            summary: summary,
            peerId: Value(peerId),
            itemCount: Value(itemCount),
            domain: Value(domain)));
        await db.customStatement(
            'DELETE FROM sync_log WHERE id <= '
            '(SELECT MAX(id) FROM sync_log) - ? '
            "AND NOT (kind = 'deleted' AND at > ?)",
            [kSyncLogKeep, _now() - kBulkDeleteWindow.inMilliseconds]);
      });

  /// Tombstones and file replacements from [peerId] counted by the guard
  /// since [sinceMillis].
  Future<int> deletionsSince(String peerId, int sinceMillis) async {
    final r = await db.customSelect(
        'SELECT COALESCE(SUM(item_count), 0) AS n FROM sync_log '
        "WHERE kind = 'deleted' AND peer_id = ? AND at > ?",
        variables: [Variable.withString(peerId), Variable.withInt(sinceMillis)],
        readsFrom: {db.syncLog}).getSingle();
    return r.read<int>('n');
  }

  /// Newest first. With [domain], that sync's entries and those about both.
  Stream<List<SyncLogEntry>> watchLog({int limit = 100, String? domain}) {
    final q = db.select(db.syncLog)
      ..orderBy([(l) => OrderingTerm.desc(l.id)])
      ..limit(limit);
    if (domain != null) {
      q.where((l) => l.domain.isNull() | l.domain.equals(domain));
    }
    return q.watch();
  }
}
