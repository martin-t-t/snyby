import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../data/db/database.dart';
import '../../sync/merger.dart';
import '../../sync/sync_service.dart';

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// "just now", "5 min ago", "3 h ago", "yesterday", "Dec 2".
String relativeTime(int epochMillis, DateTime now) {
  final t = DateTime.fromMillisecondsSinceEpoch(epochMillis);
  final d = now.difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(t.year, t.month, t.day);
  if (day == today) return '${d.inHours} h ago';
  if (day == today.subtract(const Duration(days: 1))) return 'yesterday';
  return '${_months[t.month - 1]} ${t.day}';
}

/// "18 GB", "640 MB", "12 KB".
String formatBytes(int bytes) {
  const units = ['bytes', 'KB', 'MB', 'GB', 'TB'];
  var v = bytes.toDouble();
  var u = 0;
  while (v >= 1000 && u < units.length - 1) {
    v /= 1000;
    u++;
  }
  final s = u == 0 || v >= 10 ? v.round().toString() : v.toStringAsFixed(1);
  return '$s ${units[u]}';
}

/// Status dot colour and one-line text for a paired device, in one sync
/// ([domain]). [syncedAt]: when that sync last finished with it.
(Color, String) describePeer(Peer peer, PeerStatus? status, DateTime now,
    {SyncDomain domain = SyncDomain.music, int? syncedAt}) {
  final synced = syncedAt;
  String seen() => synced != null
      ? 'last synced ${relativeTime(synced, now)}'
      : peer.lastSeen == null
          ? 'not seen yet'
          : 'last seen ${relativeTime(peer.lastSeen!, now)}';
  final st = status ?? const PeerStatus(PeerState.idle);
  // The deletion guard pauses the Music sync only.
  final reason = st.reason ??
      (domain == SyncDomain.music || peer.pausedReason == PauseReason.revoked
          ? peer.pausedReason
          : null);
  switch (st.state) {
    case PeerState.off:
      return (Uv.muted, '${domain.label} sync is off on this device');
    case PeerState.syncing:
      return (
        Uv.accentText,
        st.total > 0 ? 'Receiving music' : 'Syncing…'
      );
    case PeerState.upToDate:
      return (
        Uv.success,
        st.at == null
            ? 'Up to date'
            : 'Up to date · synced ${relativeTime(st.at!, now)}'
      );
    case PeerState.offline:
      // Never synced: the likeliest cause is the other side of the pairing
      // left unconfirmed (a device with no confirmed pairing doesn't listen).
      if (synced == null && peer.lastSyncedSeqFromThem == 0) {
        return (
          Uv.muted,
          "Not reached yet · if ${peer.name} doesn't list this device, "
              'confirm the pairing on ${peer.name} (Sync page)'
        );
      }
      return (Uv.muted, 'Offline · ${seen()}');
    case PeerState.error:
      return (
        Uv.error,
        reason == 'clock'
            ? 'Its clock is more than a day off: check the date on both devices'
            : reason == kNotPairedThere
                ? "${peer.name} doesn't know this device: confirm the pairing "
                    'on ${peer.name} (Sync page), or pair again'
                : 'Could not sync · try again later'
      );
    case PeerState.paused:
    case PeerState.idle:
      if (reason == kOffThere) {
        return (Uv.warning, '${domain.label} sync is off on ${peer.name}');
      }
      if (reason == kTooOldThere) {
        return (Uv.muted, 'Update SnyBy on ${peer.name} to sync this part');
      }
      if (reason == PauseReason.bulkDelete) {
        return (
          Uv.warning,
          'Paused · ${peer.pendingDeletes} deletions or replacements '
              'to review'
        );
      }
      if (reason == PauseReason.bulkDeleteRejected) {
        return (Uv.warning, 'Paused · you kept your files');
      }
      if (reason == PauseReason.bulkDeleteApproved) {
        return (Uv.muted, 'Changes approved · waiting to sync');
      }
      final s = seen();
      return (Uv.muted, '${s[0].toUpperCase()}${s.substring(1)}');
  }
}

class StatusDot extends StatelessWidget {
  const StatusDot(this.color, {super.key, this.size = 8});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      );
}

/// "5,000".
String thousands(int n) {
  final s = n.abs().toString();
  final b = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

/// "1,250 of 5,000 files · 25% · 3,750 left".
String progressText(int done, int total) {
  final pct = total == 0 ? 100 : (done * 100 ~/ total);
  return '${thousands(done)} of ${thousands(total)} files · $pct% · '
      '${thousands(total - done)} left';
}

/// File download progress: bar, then [progressText].
class SyncProgress extends StatelessWidget {
  const SyncProgress({super.key, required this.done, required this.total});

  final int done;
  final int total;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          LinearProgressIndicator(
            value: total == 0 ? null : done / total,
            minHeight: 6,
            borderRadius: BorderRadius.circular(3),
          ),
          const SizedBox(height: 6),
          Text(progressText(done, total),
              style: const TextStyle(fontSize: 12, color: Uv.muted)),
        ],
      );
}

/// Files being received from all devices together, or null when idle.
(int, int)? overallProgress(Iterable<PeerStatus> statuses) {
  var done = 0, total = 0;
  for (final s in statuses) {
    if (s.state == PeerState.syncing && s.total > 0) {
      done += s.done;
      total += s.total;
    }
  }
  return total == 0 ? null : (done, total);
}
