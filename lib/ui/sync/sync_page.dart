import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/device_kind.dart';
import '../../data/db/database.dart';
import '../../providers.dart';
import '../../sync/merger.dart';
import '../../sync/pairing.dart';
import '../../sync/sync_service.dart';
import '../widgets/uv_widgets.dart';
import 'device_library_card.dart';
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
  final added = await showDialog<bool>(
    context: context,
    builder: (_) => _AddByIpDialog(add: sync.addManualPeer),
  );
  if (added == true && context.mounted) ref.invalidate(_manualPeersProvider);
}

/// Owns its text field, so the controller is disposed with the dialog,
/// after its closing animation.
class _AddByIpDialog extends StatefulWidget {
  const _AddByIpDialog({required this.add});

  final Future<bool> Function(String address) add;

  @override
  State<_AddByIpDialog> createState() => _AddByIpDialogState();
}

class _AddByIpDialogState extends State<_AddByIpDialog> {
  final _text = TextEditingController();
  String? _error;
  var _busy = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    try {
      final ok = await widget.add(_text.text);
      if (!ok) error = 'Type an address like 192.168.1.20:$kSyncPort';
    } on Object catch (e) {
      error = 'Could not add this device: $e';
    }
    if (!mounted) return;
    if (error == null) {
      Navigator.pop(context, true);
      return;
    }
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add device by IP'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        const MutedText("Use this when your devices can't find each "
            'other on their own. The other device must already be '
            'paired: its address is under Sync › This device.'),
        const SizedBox(height: 12),
        TextField(
          controller: _text,
          autofocus: true,
          autocorrect: false,
          keyboardType: TextInputType.url,
          decoration: InputDecoration(
              hintText: '192.168.1.20:$kSyncPort', errorText: _error),
          onSubmitted: (_) => _submit(),
        ),
      ]),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
        FilledButton(
            onPressed: _busy ? null : _submit, child: const Text('Add')),
      ],
    );
  }
}

bool get _isPhone => DeviceKind.isPhone;

/// Where a part's Sync page lives: Music's at /sync, Anime's at /anime/sync.
String syncPathOf(SyncDomain domain) =>
    domain == SyncDomain.anime ? '/anime/sync' : '/sync';

/// What each sync carries, under its switch.
String _carries(SyncDomain domain) => switch (domain) {
      SyncDomain.music => 'Songs and their files, playlists, favourites, '
          'play counts and history, and wanted songs.',
      SyncDomain.anime => 'Your list, which episode files each device has, '
          'where you stopped, feeds, downloads and Anime settings. Episodes '
          'are copied when you play them.',
      SyncDomain.tv => 'Your list, which files each device has, where you '
          'stopped, sources and downloads. Videos are copied when you play '
          'them.',
    };

/// A part's Sync page (mockups UV-D-Sync / UV-M-Sync): that sync's switch
/// and status with each paired device, pairing (shared by both syncs),
/// recent activity and this device's settings. Music and Anime sync apart
/// (after 0.7.9).
class SyncPage extends ConsumerWidget {
  const SyncPage({super.key, this.domain = SyncDomain.music});

  final SyncDomain domain;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(syncProvider);
    if (sync == null) {
      return const Scaffold(
          body: Center(child: MutedText('Sync is not available')));
    }
    final wide = isWide(context);
    final on = ref.watch(syncEnabledProvider(domain)).value ?? true;
    final devices = _DevicesCard(sync: sync, domain: domain);
    final pair = _PairCard(domain: domain);
    final pending = ref.watch(pendingPairingProvider).value;
    final activity = _ActivityCard(domain: domain);
    final thisDevice = _ThisDeviceCard(sync: sync, domain: domain);
    final clock = ref.watch(clockStateProvider).value;
    final progress = overallProgress(
        (ref.watch(peerStatusesProvider(domain)).value ?? const {}).values);
    // iPhone: songs playing from its own Music library, not downloaded.
    final fromMusicApp = domain == SyncDomain.music
        ? ref.watch(deviceLibraryTracksProvider).value?.length ?? 0
        : 0;

    return Scaffold(
      body: ListView(padding: pagePadding(context), children: [
        PageHeader(
          title: '${domain.label} sync',
          subtitle: 'between your devices',
          padding: EdgeInsets.zero,
          actions: [
            FilledButton.icon(
              onPressed:
                  on ? () => unawaited(sync.syncAll(domain: domain)) : null,
              icon: const Icon(Icons.sync_rounded, size: 18),
              label: const Text('Sync now'),
            ),
          ],
        ),
        const SizedBox(height: 18),
        UvCard(gap: 4, children: [
          CardRow(
            label: 'Sync ${domain.label.toLowerCase()} with your devices',
            sub: on
                ? _carries(domain)
                : 'Off: nothing of ${domain.label} is sent or received. '
                    'Turned back on, it picks up where it stopped.',
            trailing: Switch(
              value: on,
              onChanged: (v) async {
                await sync.setEnabled(domain, v);
                ref.invalidate(syncEnabledProvider(domain));
              },
            ),
          ),
        ]),
        const SizedBox(height: 16),
        if (progress != null) ...[
          UvCard(gap: 10, children: [
            const SectionTitle('Receiving music'),
            SyncProgress(done: progress.$1, total: progress.$2),
          ]),
          const SizedBox(height: 16),
        ],
        if (fromMusicApp > 0) ...[
          DeviceLibraryCard(count: fromMusicApp),
          const SizedBox(height: 16),
        ],
        if (pending != null) ...[
          _PendingPairingCard(sync: sync, device: pending),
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
  const _DevicesCard({required this.sync, required this.domain});

  final SyncService sync;
  final SyncDomain domain;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final peers = ref.watch(pairedPeersProvider).value ?? const <Peer>[];
    final statuses = ref.watch(peerStatusesProvider(domain)).value ??
        const <String, PeerStatus>{};
    final states = ref.watch(peerDomainsProvider(domain)).value ??
        const <String, PeerDomain>{};
    final pending =
        ref.watch(pendingChangesProvider(domain)).value ?? const <String, int>{};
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
            domain: domain,
            peer: p,
            status: statuses[p.deviceId],
            syncedAt: states[p.deviceId]?.syncedAt,
            pending: pending[p.deviceId] ?? 0,
            now: now),
    ]);
  }
}

class _DeviceRow extends StatelessWidget {
  const _DeviceRow(
      {required this.sync,
      required this.domain,
      required this.peer,
      required this.status,
      required this.syncedAt,
      required this.pending,
      required this.now});

  final SyncService sync;
  final SyncDomain domain;
  final Peer peer;
  final PeerStatus? status;
  final int? syncedAt;

  /// This device's changes of this sync [peer] was not sent yet.
  final int pending;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final (color, text) = describePeer(peer, status, now,
        domain: domain, syncedAt: syncedAt);
    final off = status?.state == PeerState.off;
    // The deletion guard pauses the Music sync only.
    final review = domain == SyncDomain.music &&
        (peer.pausedReason == PauseReason.bulkDelete ||
            peer.pausedReason == PauseReason.bulkDeleteRejected);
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
            if (!off && pending > 0) ...[
              const SizedBox(height: 2),
              MutedText(
                  '${thousands(pending)} '
                  '${pending == 1 ? 'change' : 'changes'} not sent yet',
                  size: 12),
            ],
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
                unawaited(sync.syncPeer(peer.deviceId, domain: domain));
              case 'review':
                await reviewDeletions(context, sync, peer);
              case 'unpair':
                if (await confirmUnpair(context, peer.name)) {
                  await sync.unpair(peer.deviceId);
                }
            }
          },
          itemBuilder: (_) => [
            if (!off)
              const PopupMenuItem(value: 'sync', child: Text('Sync now')),
            if (review)
              const PopupMenuItem(
                  value: 'review', child: Text('Review changes')),
            const PopupMenuItem(value: 'unpair', child: Text('Unpair')),
          ],
        ),
      ]),
    );
  }
}

/// A device that joined this one's code while the codes were not compared
/// here: until confirmed, this device refuses its syncs.
class _PendingPairingCard extends StatefulWidget {
  const _PendingPairingCard({required this.sync, required this.device});

  final SyncService sync;
  final PairedDevice device;

  @override
  State<_PendingPairingCard> createState() => _PendingPairingCardState();
}

class _PendingPairingCardState extends State<_PendingPairingCard> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final d = widget.device;
    final code = widget.sync.confirmationCodeWith(d);
    final shown = code.length == 6
        ? '${code.substring(0, 3)} ${code.substring(3)}'
        : code;
    return UvCard(gap: 10, children: [
      SectionTitle('${d.name} wants to pair'),
      MutedText('${d.name} is paired with this device, but this device '
          "doesn't know it yet: their syncs wait for you. Check that "
          '${d.name} shows the same code, then confirm.'),
      Text(shown,
          style: const TextStyle(
              fontFamily: Uv.bodyFont,
              fontSize: 32,
              letterSpacing: 4,
              fontWeight: FontWeight.w600)),
      Wrap(spacing: 10, runSpacing: 10, children: [
        FilledButton(
          onPressed: _busy
              ? null
              : () async {
                  setState(() => _busy = true);
                  await widget.sync.confirmPendingPairing();
                  if (mounted) setState(() => _busy = false);
                },
          child: const Text('The codes match'),
        ),
        OutlinedButton(
          onPressed: _busy ? null : () => widget.sync.offerPairing(null),
          child: const Text("They don't match"),
        ),
      ]),
    ]);
  }
}

class _PairCard extends ConsumerWidget {
  const _PairCard({required this.domain});

  final SyncDomain domain;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void open(String mode) =>
        context.go('${syncPathOf(domain)}/pair?mode=$mode');
    return UvCard(gap: 10, children: [
      const SectionTitle('Pair a new device'),
      const MutedText('One pairing serves both Music and Anime sync.',
          size: 12),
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
  const _ActivityCard({required this.domain});

  final SyncDomain domain;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final log =
        ref.watch(syncLogProvider(domain)).value ?? const <SyncLogEntry>[];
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
  const _ThisDeviceCard({required this.sync, required this.domain});

  final SyncService sync;
  final SyncDomain domain;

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
    final music = domain == SyncDomain.music;
    final keep = ref.watch(keepFullCopyProvider).value ?? true;
    final size = ref.watch(librarySizeProvider).value;
    final manual = ref.watch(_manualPeersProvider).value ?? const <String>[];
    return UvCard(gap: 4, children: [
      SectionTitle(_isPhone ? 'On ${DeviceKind.here}' : 'This device'),
      const SizedBox(height: 6),
      CardRow(
        label: 'Device name',
        sub: name,
        trailing: TextButton(
            onPressed: () => _rename(context, ref, name),
            child: const Text('Rename')),
      ),
      if (music)
        CardRow(
          label: _isPhone
              ? 'Keep all music offline'
              : 'Keep a full copy of all music',
          sub: keep
              ? null
              : 'Playlists marked "Don\'t keep on this device" are not '
                  'copied here',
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
      if (music)
        CardRow(
          label: 'Storage',
          sub: size == null ? '…' : 'Library ${formatBytes(size)}',
        ),
    ]);
  }
}
