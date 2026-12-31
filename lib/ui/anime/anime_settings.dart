import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../anime/anime_downloads.dart';
import '../../anime/anime_providers.dart';
import '../../video/aria2.dart';
import '../../anime/anime_service.dart';
import '../../app/theme.dart';
import '../../core/device_kind.dart';
import '../../data/db/database.dart';
import '../../data/repo/anime_repository.dart';
import '../../providers.dart';
import '../widgets/uv_widgets.dart';
import 'add_link.dart';
import 'show_page.dart';
import 'watching_page.dart';

/// Settings › Anime (0.7.0): the AniList username, Refresh, Disconnect and
/// "Open my AniList". The username is shared with the other devices.
class AnimeSettingsCard extends ConsumerWidget {
  const AnimeSettingsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(aniListUserProvider).value;
    final service = ref.watch(animeServiceProvider);
    final status = ref.watch(animeStatusProvider).value ?? service.status;
    return UvCard(gap: 4, children: [
      const SectionTitle('Anime'),
      if (user == null) ...[
        const MutedText(
            'Add your AniList username to see your Watching list. Read '
            'only: SnyBy never signs in, and your list must be public.'),
        const SizedBox(height: 8),
        const AniListConnectCard(embedded: true),
      ] else ...[
        CardRow(
          label: 'AniList · $user',
          sub: '${animeStatusLine(status, DateTime.now())} · '
              'shared with your devices',
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            TextButton(
                onPressed: status.refreshing
                    ? null
                    : () => unawaited(service.refresh()),
                child: const Text('Refresh')),
            TextButton(
                onPressed: () => unawaited(
                    ref.read(animeRepoProvider).setUserName(null)),
                child: const Text('Disconnect')),
          ]),
        ),
        if (Platform.isWindows)
          CardRow(
            label: 'Open my AniList',
            trailing: const Icon(Icons.open_in_new_rounded,
                size: 18, color: Uv.muted),
            onTap: () => unawaited(openInBrowser(Uri.https(
                'anilist.co', '/user/${Uri.encodeComponent(user)}/animelist'))),
          ),
      ],
      if (DeviceKind.isPhone && ref.watch(animeTorrentsProvider) != null)
        CardRow(
          label: 'Download on ${DeviceKind.here}',
          sub: 'On: the episodes you ask for here download on the '
              '${DeviceKind.noun}, '
              '${DeviceKind.downloadsWhen}, and it shares parts of them with '
              'other people as it downloads. '
              '${DeviceKind.isAndroid ? 'In the background it needs Wi-Fi. ' : ''}'
              'Off: your PC downloads them.',
          trailing: Switch(
            value: ref.watch(onPhoneProvider).value ?? true,
            onChanged: (v) async {
              await ref
                  .read(repoProvider)
                  .setPref(PhoneDownloadPrefs.key, v ? '1' : '0');
              ref.invalidate(onPhoneProvider);
            },
          ),
        ),
    ]);
  }
}

/// Runs [action] for a folder button: a failure (a folder that cannot be
/// read, gone) is said, not dropped with the progress stopped.
Future<void> _folderAction(
    BuildContext context, Future<void> Function() action) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    await action();
  } on Object catch (e) {
    final why = e is FileSystemException
        ? [e.message, if (e.path != null) e.path].join(': ')
        : '$e';
    messenger?.showSnackBar(
        SnackBar(content: Text('Could not read the folders: $why')));
  }
}

/// Settings › Anime › Folders (0.7.1, PC): folders you already have. Their
/// video files are matched to your shows and play where they are.
class AnimeFoldersCard extends ConsumerWidget {
  const AnimeFoldersCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(folderScanProvider);
    final scanner = ref.read(folderScanProvider.notifier);
    final scan = st.scan;
    return UvCard(gap: 4, children: [
      const SectionTitle('Anime folders'),
      const MutedText('Episodes you already have. SnyBy reads the file '
          'names, matches them to your shows and plays them where they are; '
          'nothing is copied.'),
      for (final f in st.folders)
        CardRow(
          label: f,
          trailing: IconButton(
            tooltip: 'Remove this folder',
            icon: const Icon(Icons.close_rounded, size: 18),
            onPressed: () =>
                unawaited(_folderAction(context, () => scanner.remove(f))),
          ),
        ),
      if (scan != null)
        CardRow(
          label: '${scan.matched.length} episodes matched'
              '${scan.unmatched.isEmpty ? '' : ' · ${scan.unmatched.length} not matched'}',
          sub: st.scanning ? 'reading the folders…' : null,
          trailing: scan.unmatched.isEmpty
              ? null
              : TextButton(
                  onPressed: () => unawaited(showDialog<void>(
                      context: context,
                      builder: (_) => const _UnmatchedDialog())),
                  child: const Text('Match by hand')),
        ),
      const SizedBox(height: 8),
      Wrap(spacing: 8, children: [
        OutlinedButton.icon(
          icon: const Icon(Icons.create_new_folder_outlined, size: 18),
          label: const Text('Add a folder'),
          onPressed: () => _folderAction(context, () async {
            final dir = await FilePicker.pickDirectory(
                dialogTitle: 'Choose a folder of episodes');
            if (dir != null) await scanner.add(dir.toFilePath());
          }),
        ),
        if (st.folders.isNotEmpty)
          TextButton(
            onPressed: st.scanning
                ? null
                : () => unawaited(_folderAction(context, scanner.rescan)),
            child: const Text('Read again'),
          ),
      ]),
    ]);
  }
}

class _UnmatchedDialog extends ConsumerStatefulWidget {
  const _UnmatchedDialog();

  @override
  ConsumerState<_UnmatchedDialog> createState() => _UnmatchedDialogState();
}

class _UnmatchedDialogState extends ConsumerState<_UnmatchedDialog> {
  String? _path;
  int? _show;
  final _episode = TextEditingController();

  @override
  void dispose() {
    _episode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final files = ref.watch(folderScanProvider).scan?.unmatched ?? const [];
    final shows = ref.watch(watchingProvider).value ?? const [];
    final ep = int.tryParse(_episode.text.trim());
    return AlertDialog(
      title: const Text('Match a file'),
      content: SizedBox(
        width: 520,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<String>(
            key: ValueKey('${files.length}|$_path'),
            isExpanded: true,
            initialValue: _path,
            decoration: const InputDecoration(labelText: 'File'),
            items: [
              for (final f in files)
                DropdownMenuItem(
                    value: f.path,
                    child: Text(p.basename(f.path),
                        overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (v) => setState(() => _path = v),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            isExpanded: true,
            initialValue: _show,
            decoration: const InputDecoration(labelText: 'Show'),
            items: [
              for (final s in shows)
                DropdownMenuItem(value: s.mediaId, child: Text(s.title)),
            ],
            onChanged: (v) => setState(() => _show = v),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _episode,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Episode'),
            onChanged: (_) => setState(() {}),
          ),
        ]),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close')),
        FilledButton(
          onPressed: _path == null || _show == null || ep == null || ep < 1
              ? null
              : () async {
                  final notifier = ref.read(folderScanProvider.notifier);
                  var ok = true;
                  await _folderAction(context, () async {
                    try {
                      await notifier.matchByHand(_path!, _show!, ep);
                    } on Object {
                      ok = false;
                      rethrow;
                    }
                  });
                  if (ok && mounted) setState(() => _path = null);
                },
          child: const Text('Match'),
        ),
      ],
    );
  }
}

/// "checked 12 min ago · 3 matches", or the error.
String feedLine(AnimeSource f, DateTime now) {
  if (!f.enabled) return 'off';
  final at = f.checkedAt;
  if (at == null) return 'not checked yet';
  final d = now.difference(DateTime.fromMillisecondsSinceEpoch(at));
  final when = d.inMinutes < 1
      ? 'just now'
      : d.inHours < 1
          ? '${d.inMinutes} min ago'
          : d.inDays < 1
              ? '${d.inHours} h ago'
              : '${d.inDays} d ago';
  final err = f.error;
  if (err != null) return 'checked $when · failed: $err';
  return 'checked $when · ${f.matches} '
      '${f.matches == 1 ? 'match' : 'matches'}';
}

/// Settings › Anime › Release feeds (0.7.1, E5): RSS feeds you add. Shared
/// with your devices; the PC reads them every 30 min. Nothing downloads
/// until you click.
class AnimeFeedsCard extends ConsumerWidget {
  const AnimeFeedsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final feeds = ref.watch(animeFeedsProvider).value ?? const [];
    final repo = ref.read(episodeRepoProvider);
    final service = ref.watch(feedServiceProvider);
    final now = DateTime.now();
    return UvCard(gap: 4, children: [
      const SectionTitle('Release feeds'),
      MutedText(Platform.isWindows
          ? 'RSS feeds of releases you add. Every 30 minutes SnyBy looks '
              'for the episodes you need; nothing downloads until you click.'
          : 'RSS feeds of releases you add. Your PC reads them; nothing '
              'downloads until you click.'),
      for (final f in feeds)
        CardRow(
          label: f.name,
          sub: '${f.url}\n${feedLine(f, now)}',
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            Switch(
                value: f.enabled,
                onChanged: (v) => unawaited(repo.setFeedEnabled(f.id, v))),
            IconButton(
                tooltip: 'Remove',
                onPressed: () => unawaited(repo.removeFeed(f.id)),
                icon: const Icon(Icons.close_rounded, size: 18)),
          ]),
        ),
      const SizedBox(height: 8),
      Row(children: [
        OutlinedButton.icon(
            onPressed: () => unawaited(_add(context, ref)),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('Add a feed')),
        if (service != null && feeds.isNotEmpty) ...[
          const SizedBox(width: 8),
          TextButton(
              onPressed: () => unawaited(service.check()),
              child: const Text('Check now')),
        ],
      ]),
    ]);
  }

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    if (!await confirmAnimeNotice(context, ref)) return;
    if (!context.mounted) return;
    final feed = await showDialog<(String, Uri)>(
        context: context, builder: (_) => const _AddFeedDialog());
    if (feed == null || !context.mounted) return;
    final (n, u) = feed;
    await ref
        .read(episodeRepoProvider)
        .addFeed(n.isEmpty ? u.host : n, u.toString());
    unawaited(ref.read(feedServiceProvider)?.check());
  }
}

/// [text] as a feed address (http or https, with a host), or null.
Uri? feedAddress(String text) {
  final u = Uri.tryParse(text.trim());
  if (u == null || u.host.isEmpty) return null;
  final scheme = u.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return null;
  return u;
}

/// The RSS address and a name; a wrong address is said in the dialog,
/// which stays open.
class _AddFeedDialog extends StatefulWidget {
  const _AddFeedDialog();

  @override
  State<_AddFeedDialog> createState() => _AddFeedDialogState();
}

class _AddFeedDialogState extends State<_AddFeedDialog> {
  final _name = TextEditingController();
  final _url = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    super.dispose();
  }

  void _submit() {
    final u = feedAddress(_url.text);
    if (u == null) {
      setState(() => _error = 'Type an address like https://example.com/rss');
      return;
    }
    Navigator.pop(context, (_name.text.trim(), u));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add a feed'),
      content: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
              controller: _url,
              autofocus: true,
              autocorrect: false,
              keyboardType: TextInputType.url,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                  labelText: 'RSS address (https://…)', errorText: _error)),
          const SizedBox(height: 12),
          TextField(
              controller: _name,
              onSubmitted: (_) => _submit(),
              decoration: const InputDecoration(labelText: 'Name')),
        ]),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
        FilledButton(onPressed: _submit, child: const Text('Add')),
      ],
    );
  }
}

/// Settings › Anime › Torrents (0.7.1, PC, E4): speed limits and sharing
/// back once done. This PC's own.
class AnimeTorrentsCard extends ConsumerStatefulWidget {
  const AnimeTorrentsCard({super.key});

  @override
  ConsumerState<AnimeTorrentsCard> createState() => _TorrentsState();
}

class _TorrentsState extends ConsumerState<AnimeTorrentsCard> {
  TorrentSettings? _s;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final s = await TorrentPrefs.load(ref.read(repoProvider).pref);
    if (mounted) setState(() => _s = s);
  }

  Future<void> _save(TorrentSettings s) async {
    setState(() => _s = s);
    await TorrentPrefs.save(ref.read(repoProvider).setPref, s);
    await ref.read(animeTorrentsProvider)?.daemon?.apply(s);
  }

  static const _limits = [0, 512, 1024, 2048, 5120, 10240];
  static String _limit(int k) => k == 0
      ? 'no limit'
      : k < 1024
          ? '$k KB/s'
          : '${k ~/ 1024} MB/s';

  Widget _pick(int value, ValueChanged<int> on) => DropdownButton<int>(
        value: _limits.contains(value) ? value : null,
        hint: Text(_limit(value)),
        underline: const SizedBox.shrink(),
        items: [
          for (final k in _limits)
            DropdownMenuItem(value: k, child: Text(_limit(k))),
        ],
        onChanged: (v) {
          if (v != null) on(v);
        },
      );

  @override
  Widget build(BuildContext context) {
    final s = _s;
    return UvCard(gap: 4, children: [
      const SectionTitle('Torrents'),
      const MutedText('At most two download at a time. Finished episodes '
          'go to your episodes folder.'),
      if (s != null) ...[
        CardRow(
            label: 'Download speed',
            trailing: _pick(
                s.downloadKiBs,
                (v) => unawaited(_save(TorrentSettings(
                    downloadKiBs: v,
                    uploadKiBs: s.uploadKiBs,
                    seedRatio: s.seedRatio))))),
        CardRow(
            label: 'Upload speed',
            trailing: _pick(
                s.uploadKiBs,
                (v) => unawaited(_save(TorrentSettings(
                    downloadKiBs: s.downloadKiBs,
                    uploadKiBs: v,
                    seedRatio: s.seedRatio))))),
        CardRow(
          label: 'Share back once done',
          sub: s.seedRatio > 0
              ? 'until as much is uploaded as was downloaded'
              : 'off: stops as soon as the episode is here',
          trailing: Switch(
              value: s.seedRatio > 0,
              onChanged: (v) => unawaited(_save(TorrentSettings(
                  downloadKiBs: s.downloadKiBs,
                  uploadKiBs: s.uploadKiBs,
                  seedRatio: v ? 1.0 : 0)))),
        ),
      ],
    ]);
  }
}
