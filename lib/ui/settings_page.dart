import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../providers.dart';

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(servicesProvider);
    final trackCount = ref.watch(tracksProvider('')).value?.length;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(children: [
        ListTile(
            leading: const Icon(Icons.devices),
            title: const Text('Device name'),
            subtitle: Text(s.identity.deviceName)),
        ListTile(
            leading: const Icon(Icons.folder_open),
            title: const Text('Library folder'),
            subtitle: Text(s.paths.libraryRoot)),
        ListTile(
            leading: const Icon(Icons.library_music),
            title: const Text('Tracks'),
            subtitle: Text(trackCount?.toString() ?? '…')),
        const Divider(),
        ListTile(
          leading: const Icon(Icons.article_outlined),
          title: const Text('View logs'),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => _LogsPage(lines: s.log.recent))),
        ),
        ListTile(
          leading: const Icon(Icons.ios_share),
          title: const Text('Export logs'),
          subtitle: const Text('Secrets are redacted'),
          onTap: () async {
            final path = await s.log.export();
            if (Platform.isWindows) {
              await Process.run('explorer.exe', ['/select,', path]);
            } else {
              await SharePlus.instance.share(ShareParams(files: [XFile(path)]));
            }
          },
        ),
        const Divider(),
        const ListTile(
          leading: Icon(Icons.info_outline),
          title: Text('About downloads'),
          subtitle: Text(
              'The upcoming Downloads feature uses third-party tools. Downloading '
              'from YouTube breaks YouTube\'s Terms of Service, and you are '
              'responsible for respecting copyright on anything you download.'),
        ),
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
