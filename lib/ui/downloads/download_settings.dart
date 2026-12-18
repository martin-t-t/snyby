import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../app/tray.dart';
import '../../core/device_kind.dart';
import '../../download/downloads.dart';
import '../../download/soulseek.dart';
import '../../download/tool_manager.dart';
import '../../download/upgrade.dart';
import '../../providers.dart';
import '../search/search_widgets.dart';
import '../widgets/uv_widgets.dart';

/// Settings › Downloads (mockup UV-D-SettingsDownloads).
class DownloadSettingsCard extends ConsumerWidget {
  const DownloadSettingsCard({super.key, required this.downloads});
  final Downloads downloads;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final quality = ref.watch(upgradeQualityProvider).value;
    final forOthers =
        ref.watch(downloadForOthersProvider).value ?? !downloads.mobile;
    final device = downloads.mobile ? DeviceKind.here : 'this PC';
    final soulseek = downloads.soulseek;
    final smallPill = OutlinedButton.styleFrom(
        minimumSize: const Size(0, 36),
        padding: const EdgeInsets.symmetric(horizontal: 14));

    return UvCard(gap: 4, children: [
      const SectionTitle('Downloads'),
      CardRow(
        label: 'Quality on $device',
        sub: 'Songs download from YouTube Music first (Opus, about 160 kbps), '
            'then SnyBy looks for a better copy on Soulseek and swaps it in '
            'when it is the same song. "Off" keeps YouTube quality. Each '
            'device has its own setting.',
      ),
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: SegmentedButton<UpgradeQuality>(
          segments: const [
            ButtonSegment(value: UpgradeQuality.flac, label: Text('FLAC')),
            ButtonSegment(value: UpgradeQuality.mp3, label: Text('MP3 320')),
            ButtonSegment(value: UpgradeQuality.off, label: Text('Off')),
          ],
          selected: {?quality},
          emptySelectionAllowed: true,
          onSelectionChanged: (s) async {
            if (s.isEmpty) return;
            await downloads.setQuality(s.first);
            ref.invalidate(upgradeQualityProvider);
          },
        ),
      ),
      if (soulseek != null) _SoulseekRows(soulseek: soulseek, pill: smallPill),
      if (downloads.dartSoulseek != null)
        CardRow(
          label: 'Soulseek on mobile data',
          sub: 'Better copies are looked for on Wi-Fi only, while SnyBy is '
              'open. SnyBy shares nothing on Soulseek.',
          trailing: Switch(
            value: ref.watch(soulseekCellularProvider).value ?? false,
            onChanged: (v) async {
              await downloads.setSoulseekOnCellular(v);
              ref.invalidate(soulseekCellularProvider);
            },
          ),
        ),
      if (Platform.isWindows)
        CardRow(
          label: 'Keep running in the system tray',
          sub: 'On: closing the window keeps downloads and sync going. '
              'Off: the close button quits SnyBy.',
          trailing: Switch(
            value: ref.watch(keepInTrayProvider).value ?? false,
            onChanged: (v) async {
              await DesktopTray.setKeepRunning(ref.read(repoProvider), v);
              ref.invalidate(keepInTrayProvider);
            },
          ),
        ),
      if (downloads.canDownload)
        CardRow(
          label: 'Download songs added on other devices',
          sub: downloads.mobile
              ? 'Off: ${DeviceKind.here} downloads only the songs added on it, '
                  'and only those it keeps. Your PC does the rest.'
              : "When your phone can't download a song, this PC does.",
          trailing: Switch(
            value: forOthers,
            onChanged: (v) async {
              await downloads.setDownloadForOthers(v);
              ref.invalidate(downloadForOthersProvider);
            },
          ),
        )
      else
        const CardRow(
          label: 'Downloads',
          sub: 'Songs you add here are downloaded by your PC next time it '
              'is on, then arrive through sync.',
        ),
      if (downloads.tools != null) _ToolRows(tools: downloads.tools!, pill: smallPill),
      const MutedText(kLegalLine, size: 12),
    ]);
  }
}

class _SoulseekRows extends ConsumerWidget {
  const _SoulseekRows({required this.soulseek, required this.pill});
  final SoulseekService soulseek;
  final ButtonStyle pill;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (server, creds) =
        ref.watch(soulseekStatusProvider).value ?? (null, null);
    final status = server == null
        ? 'Not running (starts when a song can be upgraded)'
        : server.loggedIn
            ? 'Connected'
            : 'Connecting…';
    return Column(children: [
      CardRow(label: 'Soulseek', sub: status),
      CardRow(
        label: 'Account',
        sub: creds == null
            ? 'Created automatically on first use'
            : '${creds.username} · ${creds.own ? 'your own account' : 'created automatically'}',
        trailing: OutlinedButton(
          style: pill,
          onPressed: () => _useOwn(context, ref),
          child: const Text('Use my own'),
        ),
      ),
      const CardRow(label: 'Sharing', sub: 'Nothing shared'),
      CardRow(
        label: 'Port',
        sub: '${soulseek.listenPort} (TCP). If upgrades stay slow, open this '
            'port on your router and allow SnyBy in the Windows firewall.',
      ),
    ]);
  }

  Future<void> _useOwn(BuildContext context, WidgetRef ref) async {
    final user = TextEditingController();
    final pass = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Use my own Soulseek account'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
              controller: user,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'User name')),
          TextField(
              controller: pass,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Password')),
          const SizedBox(height: 10),
          const MutedText(
              'Stored in Windows Credential Manager. SnyBy still shares '
              'nothing with this account.',
              size: 12),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Save')),
        ],
      ),
    );
    final u = user.text.trim();
    final pw = pass.text;
    user.dispose();
    pass.dispose();
    if (ok != true || u.isEmpty || pw.isEmpty) return;
    try {
      await soulseek.useOwnAccount(u, pw);
    } on Object catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
            content: Text(e is SoulseekException
                ? e.message
                : 'Could not log in to Soulseek')));
      }
    }
    ref.invalidate(soulseekStatusProvider);
  }
}

class _ToolRows extends ConsumerWidget {
  const _ToolRows({required this.tools, required this.pill});
  final ToolManager tools;
  final ButtonStyle pill;

  static const _names = {
    ToolId.ytDlp: 'yt-dlp',
    ToolId.deno: 'Deno',
    ToolId.ffmpeg: 'FFmpeg',
    ToolId.slskd: 'slskd',
    ToolId.aria2: 'aria2 (anime torrents)',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(toolStatusesProvider).value ?? const [];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Padding(
        padding: EdgeInsets.only(top: 12, bottom: 4),
        child: Text('Tools', style: TextStyle(fontSize: 14, color: Uv.muted)),
      ),
      for (final t in list)
        CardRow(
          label: _names[t.id] ?? t.id.name,
          sub: t.installed
              ? '${t.version ?? ''} · verified'
              : 'Downloaded when first needed',
          trailing: t.id == ToolId.ytDlp || !t.installed
              ? OutlinedButton(
                  style: pill,
                  onPressed: () async {
                    try {
                      await tools.update(t.id);
                    } on ToolException catch (e) {
                      if (context.mounted) {
                        ScaffoldMessenger.maybeOf(context)
                            ?.showSnackBar(SnackBar(content: Text(e.message)));
                      }
                    }
                    ref.invalidate(toolStatusesProvider);
                  },
                  child: Text(t.installed ? 'Update' : 'Install'))
              : null,
        ),
    ]);
  }
}
