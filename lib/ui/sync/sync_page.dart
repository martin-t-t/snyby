import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../data/db/database.dart';
import '../../providers.dart';
import '../../sync/merger.dart';
import '../../sync/sync_service.dart';
import '../widgets/uv_widgets.dart';
import 'sync_format.dart';
import 'sync_prompts.dart';
import '../ink/kit.dart';
import '../ink/page_header.dart';

const _deviceNameKey = 'device_name';

final _ownAddressProvider = FutureProvider.autoDispose<String?>(
    (ref) async => ref.watch(syncProvider)?.ownAddress());

final _manualPeersProvider = FutureProvider.autoDispose<List<String>>(
    (ref) async => await ref.watch(syncProvider)?.manual.list() ?? const []);

Future<void> _addByIp(BuildContext context, WidgetRef ref) async {
  final sync = ref.read(syncProvider)!;
  final c = TextEditingController();
  String? error;
  final added = await showDialog<bool>(
    context: context,
    builder: (d) => StatefulBuilder(
      builder: (d, setState) {
        Future<void> submit() async {
          final ok = await sync.addManualPeer(c.text);
          if (!d.mounted) return;
          if (ok) {
            Navigator.pop(d, true);
          } else {
            setState(() => error = 'Type an address like 192.168.1.20:$kSyncPort');
          }
        }

        return AlertDialog(
          title: const Text('Add device by IP'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            const MutedText("Use this when your devices can't find each "
                'other on their own. The other device must already be '
                'paired: its address is under Sync › This device.'),
            const SizedBox(height: 12),
            TextField(
              controller: c,
              autofocus: true,
              autocorrect: false,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                  hintText: '192.168.1.20:$kSyncPort', errorText: error),
              onSubmitted: (_) => submit(),
            ),
          ]),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(d),
                child: const Text('Cancel')),
            FilledButton(onPressed: submit, child: const Text('Add')),
          ],
        );
      },
    ),
  );
  if (added == true) ref.invalidate(_manualPeersProvider);
}

bool get _isPhone => Platform.isIOS || Platform.isAndroid;

/// Sync page (mockups UV-D-Sync / UV-M-Sync): paired devices, pairing,
/// recent activity and this device's settings.
class SyncPage extends ConsumerWidget {
  const SyncPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(syncProvider);
    if (sync == null) {
      return const Scaffold(
          body: Center(child: MutedText('Sync is not available')));
    }
    final wide = isWide(context);
    final devices = _DevicesCard(sync: sync);
    const pair = _PairCard();
    const activity = _ActivityCard();
    final thisDevice = _ThisDeviceCard(sync: sync);
    final clock = ref.watch(clockStateProvider).value;
    final progress = overallProgress(
        (ref.watch(peerStatusesProvider).value ?? const {}).values);

    return Scaffold(
      body: ListView(padding: pagePadding(context), children: [
        PageHeader(
          title: 'Sync',
          subtitle: 'between your devices',
          padding: EdgeInsets.zero,
          actions: [
            FilledButton.icon(
              onPressed: () => unawaited(sync.syncAll()),
              icon: const Icon(Icons.sync_rounded, size: 18),
              label: const Text('Sync now'),
            ),
          ],
        ),
        const SizedBox(height: 18),
        if (progress != null) ...[
          UvCard(gap: 10, children: [
            const SectionTitle('Receiving music'),
            SyncProgress(done: progress.$1, total: progress.$2),
          ]),
          const SizedBox(height: 16),
        ],
        if (clock != null && clock.needsRepair) ...[
          _ClockBanner(canRepair: clock.canRepair, reason: clock.reason),
          const SizedBox(height: 16),
        ],
        if (wide)
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
                flex: 6,
                child: Column(
                    children: [devices, const SizedBox(height: 20), pair])),
            const SizedBox(width: 20),
            Expanded(
                flex: 5,
                child: Column(children: [
                  activity,
                  const SizedBox(height: 20),
                  thisDevice,
                ])),
          ])
        else ...[
          devices,
          const SizedBox(height: 16),
          pair,
          const SizedBox(height: 16),
          thisDevice,
          const SizedBox(height: 16),
          activity,
        ],
      ]),
    );
  }
}

class _ClockBanner extends ConsumerWidget {
  const _ClockBanner({required this.canRepair, this.reason});

  final bool canRepair;
  final String? reason;

  @override
  Widget build(BuildContext context, WidgetRef ref) => UvCard(gap: 8, children: [
        const Row(children: [
          Icon(Icons.schedule_rounded, color: Uv.warning, size: 18),
          SizedBox(width: 8),
          Expanded(child: SectionTitle('This device\'s clock was ahead')),
        ]),
        MutedText(reason ??
            'Some changes made here are dated in the future, so your other '
            'devices refuse them. Repair the sync clock to send them again.'),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton(
            onPressed: canRepair ? () => repairSyncClock(context, ref) : null,
            child: const Text('Repair sync clock'),
          ),
        ),
      ]);
}

class _DevicesCard extends ConsumerWidget {
  const _DevicesCard({required this.sync});

  final SyncService sync;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final peers = ref.watch(pairedPeersProvider).value ?? const <Peer>[];
    final statuses =
        ref.watch(peerStatusesProvider).value ?? const <String, PeerStatus>{};
    final now = DateTime.now();
    return UvCard(gap: 4, children: [
      const SectionTitle('Paired devices'),
      const MutedText('Same Wi-Fi network, no server', size: 12),
      const SizedBox(height: 6),
      if (peers.isEmpty)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Row(children: [
            Meet(width: 72),
            SizedBox(width: 16),
            Expanded(child: MutedText('No device yet. Pair one below.')),
          ]),
        ),
      for (final p in peers)
        _DeviceRow(
            sync: sync,
            peer: p,
            status: statuses[p.deviceId],
            now: now),
    ]);
  }
}

class _DeviceRow extends StatelessWidget {
  const _DeviceRow(
      {required this.sync,
      required this.peer,
      required this.status,
      required this.now});

  final SyncService sync;
  final Peer peer;
  final PeerStatus? status;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final (color, text) = describePeer(peer, status, now);
    final review = peer.pausedReason == PauseReason.bulkDelete ||
        peer.pausedReason == PauseReason.bulkDeleteRejected;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: Uv.border))),
      child: Row(children: [
        const Icon(Icons.devices_rounded, color: Uv.muted, size: 22),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(peer.name,
                style:
                    const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
            const SizedBox(height: 2),
            Row(children: [
              StatusDot(color),
              const SizedBox(width: 6),
              Expanded(child: MutedText(text, size: 12, maxLines: 2)),
            ]),
            if (status case PeerStatus(
                  state: PeerState.syncing,
                  :final done,
                  :final total
                ) when total > 0) ...[
              const SizedBox(height: 8),
              SyncProgress(done: done, total: total),
            ],
          ]),
        ),
        PopupMenuButton<String>(
          tooltip: 'Device options',
          icon: const Icon(Icons.more_horiz_rounded, color: Uv.muted, size: 20),
          onSelected: (v) async {
            switch (v) {
              case 'sync':
                unawaited(sync.syncPeer(peer.deviceId));
              case 'review':
                await reviewDeletions(context, sync, peer);
              case 'unpair':
                if (await confirmUnpair(context, peer.name)) {
                  await sync.unpair(peer.deviceId);
                }
            }
          },
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'sync', child: Text('Sync now')),
            if (review)
              const PopupMenuItem(
                  value: 'review', child: Text('Review deletions')),
            const PopupMenuItem(value: 'unpair', child: Text('Unpair')),
          ],
        ),
      ]),
    );
  }
}

class _PairCard extends ConsumerWidget {
  const _PairCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void open(String mode) => context.go('/sync/pair?mode=$mode');
    return UvCard(gap: 10, children: [
      const SectionTitle('Pair a new device'),
      MutedText(_isPhone
          ? 'Scan the code shown on your computer in SnyBy › Sync › Pair a '
              'new device.'
          : 'Show a code here, then scan it with the other device in '
              'SnyBy › Sync › Scan QR code. The code is valid for 2 minutes.'),
      Wrap(spacing: 10, runSpacing: 10, children: [
        if (_isPhone)
          FilledButton.icon(
            onPressed: () => open('scan'),
            icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
            label: const Text('Scan QR code'),
          )
        else
          FilledButton.icon(
            onPressed: () => open('show'),
            icon: const Icon(Icons.qr_code_2_rounded, size: 18),
            label: const Text('Show pairing code'),
          ),
        OutlinedButton(
            onPressed: () => open('enter'), child: const Text('Enter a code')),
        TextButton(
            onPressed: () => _addByIp(context, ref),
            child: const Text('Add device by IP')),
      ]),
    ]);
  }
}

class _ActivityCard extends ConsumerWidget {
  const _ActivityCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final log = ref.watch(syncLogProvider).value ?? const <SyncLogEntry>[];
    final now = DateTime.now();
    return UvCard(gap: 4, children: [
      const SectionTitle('Recent activity'),
      const SizedBox(height: 6),
      if (log.isEmpty)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: MutedText('Nothing yet'),
        ),
      for (final e in log.take(8))
        CardRow(
          label: e.summary,
          trailing: MutedText(relativeTime(e.at, now), size: 12),
        ),
    ]);
  }
}

class _ThisDeviceCard extends ConsumerWidget {
  const _ThisDeviceCard({required this.sync});

  final SyncService sync;

  Future<void> _rename(BuildContext context, WidgetRef ref, String name) async {
    final c = TextEditingController(text: name);
    final next = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Device name'),
        content: TextField(
          controller: c,
          autofocus: true,
          maxLength: 40,
          onSubmitted: (v) => Navigator.pop(d, v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(d, c.text),
              child: const Text('Save')),
        ],
      ),
    );
    final v = next?.trim() ?? '';
    if (v.isEmpty || v == name) return;
    await ref.read(servicesProvider).repo.setPref(_deviceNameKey, v);
    ref.invalidate(deviceNameProvider);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Your other devices see the new name after SnyBy '
            'restarts.')));
  }

  Future<void> _setKeep(BuildContext context, WidgetRef ref, bool keep) async {
    await sync.setKeepFullCopy(keep);
    ref.invalidate(keepFullCopyProvider);
    if (keep) return;
    if (!context.mounted) return;
    await offerRemoveUnwanted(context, sync);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = ref.watch(deviceNameProvider).value ?? '';
    final keep = ref.watch(keepFullCopyProvider).value ?? true;
    final size = ref.watch(librarySizeProvider).value;
    final manual = ref.watch(_manualPeersProvider).value ?? const <String>[];
    return UvCard(gap: 4, children: [
      SectionTitle(_isPhone ? 'On this iPhone' : 'This device'),
      const SizedBox(height: 6),
      CardRow(
        label: 'Device name',
        sub: name,
        trailing: TextButton(
            onPressed: () => _rename(context, ref, name),
            child: const Text('Rename')),
      ),
      CardRow(
        label: _isPhone ? 'Keep all music offline' : 'Keep a full copy of all music',
        sub: keep
            ? null
            : 'Playlists marked "Don\'t keep on this device" are not copied here',
        trailing: Switch(
            value: keep, onChanged: (v) => _setKeep(context, ref, v)),
      ),
      CardRow(
        label: 'Address for other devices',
        sub: ref.watch(_ownAddressProvider).value ??
            'Shown once a device is paired',
      ),
      for (final a in manual)
        CardRow(
          label: 'Added by IP',
          sub: a,
          trailing: IconButton(
            tooltip: 'Remove address',
            icon: const Icon(Icons.close_rounded, size: 18, color: Uv.muted),
            onPressed: () async {
              await sync.manual.remove(a);
              ref.invalidate(_manualPeersProvider);
            },
          ),
        ),
      CardRow(
        label: 'Storage',
        sub: size == null ? '…' : 'Library ${formatBytes(size)}',
      ),
    ]);
  }
}
