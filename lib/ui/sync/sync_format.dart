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

/// Status dot colour and one-line text for a paired device.
(Color, String) describePeer(Peer peer, PeerStatus? status, DateTime now) {
  String seen() => peer.lastSeen == null
      ? 'not seen yet'
      : 'last seen ${relativeTime(peer.lastSeen!, now)}';
  final st = status ?? const PeerStatus(PeerState.idle);
  final reason = st.reason ?? peer.pausedReason;
  switch (st.state) {
    case PeerState.syncing:
      return (
        Uv.accentText,
        st.total > 0
            ? 'Syncing · ${st.done} of ${st.total} files'
            : 'Syncing…'
      );
    case PeerState.upToDate:
      return (
        Uv.success,
        st.at == null
            ? 'Up to date'
            : 'Up to date · synced ${relativeTime(st.at!, now)}'
      );
    case PeerState.offline:
      return (Uv.muted, 'Offline · ${seen()}');
    case PeerState.error:
      return (
        Uv.error,
        reason == 'clock'
            ? 'Its clock is more than a day off: check the date on both devices'
            : 'Could not sync · try again later'
      );
    case PeerState.paused:
    case PeerState.idle:
      if (reason == PauseReason.bulkDelete) {
        return (
          Uv.warning,
          'Paused · ${peer.pendingDeletes} deletions to review'
        );
      }
      if (reason == PauseReason.bulkDeleteRejected) {
        return (Uv.warning, 'Paused · you kept its deletions');
      }
      if (reason == PauseReason.bulkDeleteApproved) {
        return (Uv.muted, 'Deletions approved · waiting to sync');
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
