import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../data/db/database.dart';
import '../../providers.dart';
import '../../sync/merger.dart';
import '../../sync/sync_service.dart';
import 'sync_format.dart';

/// Bulk-deletion prompt (spec §4.4): another device deleted many tracks or
/// playlists, or replaced the files of many tracks, and sync with it is
/// paused until the user decides.
Future<void> reviewDeletions(
    BuildContext context, SyncService sync, Peer peer) async {
  final n = peer.pendingDeletes;
  final approve = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (c) => AlertDialog(
      title: Text('${peer.name} deleted or replaced $n items'),
      content: Text(
          '${peer.name} deleted $n tracks and playlists, or replaced their '
          'files with other ones. Sync with it is paused until you '
          'decide.\n\n'
          'Do the same on this device? If you keep yours, sync with '
          '${peer.name} stays paused.'),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(c), child: const Text('Later')),
        TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Keep them')),
        FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Uv.error),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Apply')),
      ],
    ),
  );
  if (approve == true) {
    unawaited(sync.approveDeletes(peer.deviceId));
  } else if (approve == false) {
    await sync.rejectDeletes(peer.deviceId);
  }
}

/// Asks before unpairing: the device has to pair in person to come back.
Future<bool> confirmUnpair(BuildContext context, String name) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Unpair $name?'),
        content: Text('$name stops syncing with all your devices. To sync '
            'it again, you will have to pair it in person.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel')),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Uv.error),
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Unpair')),
        ],
      ),
    ) ??
    false;

/// Offers to delete the copies of music this device no longer keeps
/// (decision D3). Nothing is deleted without this confirmation.
Future<void> offerRemoveUnwanted(BuildContext context, SyncService sync) async {
  final removable = await sync.optOut.removableTracks();
  if (removable.isEmpty) return;
  if (!context.mounted) return;
  final size = removable.fold<int>(0, (n, t) => n + t.fileSize);
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      title: const Text('Remove music from this device?'),
      content: Text('${removable.length} tracks are only in playlists you '
          "don't keep here (${formatBytes(size)}). Remove their copies "
          'from this device? They stay in your library. Only songs another '
          'device already has are removed.'),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: const Text('Keep them')),
        FilledButton(
            onPressed: () => Navigator.pop(d, true),
            child: const Text('Remove')),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final r = await sync.removeUnwantedFiles();
  if (r.kept > 0) {
    messenger?.showSnackBar(SnackBar(
        content: Text('${r.removed} removed. ${r.kept} kept: no other device '
            'that is online has them yet.')));
  }
}

/// "Repair sync clock" (decision D2).
Future<void> repairSyncClock(BuildContext context, WidgetRef ref) async {
  final sync = ref.read(syncProvider);
  if (sync == null) return;
  final messenger = ScaffoldMessenger.of(context);
  try {
    final n = await sync.repairClock();
    messenger.showSnackBar(
        SnackBar(content: Text('Sync clock repaired: $n changes sent again')));
  } on StateError catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message)));
  }
  ref.invalidate(clockStateProvider);
}

/// Shows the bulk-deletion prompt on any page as soon as a device needs it.
class SyncPrompts extends ConsumerStatefulWidget {
  const SyncPrompts({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<SyncPrompts> createState() => _SyncPromptsState();
}

class _SyncPromptsState extends ConsumerState<SyncPrompts> {
  /// Devices already asked about for their current pause.
  final _asked = <String>{};

  Future<void> _check(Map<String, PeerStatus> statuses) async {
    final sync = ref.read(syncProvider);
    if (sync == null) return;
    for (final MapEntry(key: id, value: s) in statuses.entries) {
      final waiting =
          s.state == PeerState.paused && s.reason == PauseReason.bulkDelete;
      if (!waiting) {
        _asked.remove(id);
        continue;
      }
      if (!_asked.add(id)) continue;
      final peer = await sync.peers.peer(id);
      if (!mounted) return;
      if (peer == null) continue;
      await reviewDeletions(context, sync, peer);
    }
  }

  @override
  Widget build(BuildContext context) {
    // The deletion guard pauses the Music sync only.
    ref.listen(peerStatusesProvider(SyncDomain.music), (_, next) {
      final v = next.value;
      if (v != null) unawaited(_check(v));
    });
    return widget.child;
  }
}
