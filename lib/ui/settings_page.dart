import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../app/theme.dart';
import '../providers.dart';
import '../spike/sync_lab.dart';
import 'widgets/uv_widgets.dart';

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(servicesProvider);
    final trackCount = ref.watch(tracksProvider('')).value?.length;
    final wide = isWide(context);
    final smallPill = OutlinedButton.styleFrom(
        minimumSize: const Size(0, 36),
        padding: const EdgeInsets.symmetric(horizontal: 14));

    final library = UvCard(gap: 4, children: [
      const SectionTitle('Library'),
      CardRow(label: 'Device name', sub: s.identity.deviceName),
      CardRow(label: 'Library folder', sub: s.paths.libraryRoot),
      CardRow(
          label: 'Tracks',
          trailing: MutedText(trackCount?.toString() ?? '…', size: 14)),
      CardRow(
        label: 'Sync lab (test build)',
        sub: 'Pair and ping devices on this Wi-Fi',
        trailing: const Icon(Icons.chevron_right_rounded, color: Uv.muted),
        onTap: () => openSyncLab(context,
            appSupport: s.paths.appSupport,
            deviceId: s.identity.deviceId,
            deviceName: s.identity.deviceName),
      ),
    ]);
    final logs = UvCard(gap: 4, children: [
      const SectionTitle('Logs'),
      CardRow(
        label: 'View logs',
        trailing: const Icon(Icons.chevron_right_rounded, color: Uv.muted),
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => _LogsPage(lines: s.log.recent))),
      ),
      CardRow(
        label: 'Export logs',
        sub: 'Passwords and keys are removed',
        trailing: OutlinedButton.icon(
          style: smallPill,
          onPressed: () async {
            final path = await s.log.export();
            if (Platform.isWindows) {
              await Process.run('explorer.exe', ['/select,', path]);
            } else {
              await SharePlus.instance.share(ShareParams(files: [XFile(path)]));
            }
          },
          icon: const Icon(Icons.ios_share_rounded, size: 16),
          label: const Text('Export'),
        ),
      ),
    ]);
    const about = UvCard(gap: 8, children: [
      SectionTitle('About'),
      MutedText('SnyBy · free and open source · no account, no server'),
      MutedText(
          'The upcoming Downloads feature uses third-party tools. Downloading '
          'from YouTube breaks YouTube\'s Terms of Service, and you are '
          'responsible for respecting copyright on anything you download.',
          size: 12),
    ]);

    return Scaffold(
      body: ListView(padding: pagePadding(context), children: [
        const PageTitle('Settings'),
        const SizedBox(height: 18),
        if (wide)
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(flex: 6, child: library),
            const SizedBox(width: 20),
            Expanded(
              flex: 5,
              child: Column(children: [logs, const SizedBox(height: 20), about]),
            ),
          ])
        else ...[
          library,
          const SizedBox(height: 16),
          logs,
          const SizedBox(height: 16),
          about,
        ],
      ]),
    );
  }
}

class _LogsPage extends StatelessWidget {
  const _LogsPage({required this.lines});
  final List<String> lines;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Logs')),
        body: ListView.builder(
          reverse: true,
          itemCount: lines.length,
          itemBuilder: (_, i) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
            child: SelectableText(lines[lines.length - 1 - i],
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
          ),
        ),
      );
}
