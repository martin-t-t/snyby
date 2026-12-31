import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../app/part.dart';
import '../app/services.dart';
import '../app/theme.dart';
import '../core/device_kind.dart';
import '../core/format_bytes.dart';
import '../core/library_location.dart';
import '../providers.dart';
import '../second_screen/second_screen.dart';
import 'anime/anime_settings.dart';
import 'anime/episodes_folder_card.dart';
import 'downloads/download_settings.dart';
import 'library/device_library_settings.dart';
import 'library/file_names_settings.dart';
import 'library/file_tag_settings.dart';
import 'library/hd_cover_settings.dart';
import 'library/missing_cover_settings.dart';
import 'library/unreadable_songs_row.dart';
import 'sound/crossfade_rows.dart';
import 'update/update_banner.dart';
import 'sound/equalizer_panel.dart';
import 'sound/even_volume_row.dart';
import 'sync/sync_prompts.dart';
import 'widgets/uv_widgets.dart';
import 'ink/motion.dart';
import 'ink/page_header.dart';

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(servicesProvider);
    final trackCount = ref.watch(tracksProvider('')).value?.length;
    final size = ref.watch(libraryBytesProvider).value;
    final wide = isWide(context);
    final smallPill = OutlinedButton.styleFrom(
        minimumSize: const Size(0, 36),
        padding: const EdgeInsets.symmetric(horizontal: 14));

    final library = UvCard(gap: 4, children: [
      const SectionTitle('Library'),
      CardRow(
          label: 'Device name',
          sub: ref.watch(deviceNameProvider).value ?? s.identity.deviceName),
      CardRow(
        label: 'Library folder',
        sub: Platform.isWindows
            ? '${s.paths.libraryRoot}\nYour music folder: what is in it is in '
                'the library, and downloads and imports are saved in it as '
                'Artist › Album › 01 Title.'
            : s.paths.libraryRoot,
        trailing: Platform.isWindows
            ? OutlinedButton(
                style: smallPill,
                onPressed: () => changeLibraryFolder(context, s),
                child: const Text('Change…'))
            : null,
      ),
      CardRow(
          label: 'Tracks',
          trailing: MutedText(trackCount?.toString() ?? '…', size: 14)),
      CardRow(
          label: 'Size',
          sub: switch (size) {
            final z? when z.onDevice != z.library =>
              '${formatBytes(z.onDevice)} on ${DeviceKind.here}',
            _ => null,
          },
          trailing: MutedText(
              size == null ? '…' : formatBytes(size.library),
              size: 14)),
      if (Platform.isWindows) HashNamedFilesRow(importer: s.importer),
      if (Platform.isWindows) UnreadableSongsRow(importer: s.importer),
      if (s.deviceLibrary case final d?) DeviceLibrarySettings(library: d),
      if (s.downloads?.fileTags case final w?) FileTagSettings(writer: w),
      if (ref.watch(hdCoversProvider) case final hd?)
        HdCoverSettings(service: hd),
      // Every device: covers are kept by SnyBy, files are not written.
      MissingCoverSettings(
          service: ref.watch(missingCoversProvider),
          musicLibrary: s.deviceLibrary != null),
    ]);
    final clock = ref.watch(clockStateProvider).value;
    final syncCard = s.sync == null
        ? null
        : UvCard(gap: 4, children: [
            const SectionTitle('Sync'),
            CardRow(
              label: 'Repair sync clock',
              sub: clock == null || !clock.needsRepair
                  ? 'Nothing to repair'
                  : clock.reason ??
                      '${clock.futureRows} changes made here are dated in the '
                          "future. Send them again with today's date.",
              trailing: OutlinedButton(
                style: smallPill,
                onPressed: clock != null && clock.canRepair
                    ? () => repairSyncClock(context, ref)
                    : null,
                child: const Text('Repair'),
              ),
            ),
          ]);
    final appearance = UvCard(gap: 4, children: [
      const SectionTitle('Appearance'),
      CardRow(
        label: 'Animations',
        sub: 'Slow ink shapes in headers, Now playing and empty pages. '
            'Also off when ${DeviceKind.system} asks for '
            'less motion.',
        trailing: Switch(
          value: ref.watch(animationsSettingProvider),
          onChanged: (on) => unawaited(
              ref.read(animationsSettingProvider.notifier).set(on)),
        ),
      ),
      // Android with a second display, such as the AYN Thor (0.9).
      if (ref.watch(secondScreenAvailableProvider).value ?? false)
        CardRow(
          label: 'Player on the second screen',
          sub: 'The bottom screen shows what is playing, with its buttons: '
              'songs, and episodes while one plays.',
          trailing: Switch(
            value: ref.watch(secondScreenSettingProvider),
            onChanged: (on) => unawaited(
                ref.read(secondScreenSettingProvider.notifier).set(on)),
          ),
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
      UpdateSettingsRows(),
      MutedText('SnyBy · free and open source · no account, no server'),
      MutedText(
          'Downloads use third-party tools (yt-dlp, FFmpeg, Deno, slskd). '
          'Downloading from YouTube breaks YouTube\'s Terms of Service, and '
          'you are responsible for respecting copyright on anything you '
          'download.',
          size: 12),
    ]);
    final sound = s.eq == null && s.crossfade == null
        ? null
        : const UvCard(gap: 10, children: [
            SectionTitle('Sound'),
            EqualizerPanel(),
            EvenVolumeRow(),
            CrossfadeRows(),
          ]);
    final d = s.downloads;
    final downloadsCard = d == null ? null : DownloadSettingsCard(downloads: d);

    // Each part shows its own settings (0.7.8); Sync, Appearance, Logs
    // and About are the whole app's.
    final anime = ref.watch(partProvider) == AppPart.anime;
    final gap = SizedBox(height: wide ? 20 : 16);
    final own = <Widget>[
      if (anime) ...[
        const AnimeSettingsCard(),
        gap,
        const AnimeFeedsCard(),
        if (Platform.isWindows) ...[
          gap,
          const EpisodesFolderCard(),
          gap,
          const AnimeFoldersCard(),
          gap,
          const AnimeTorrentsCard(),
        ],
      ] else ...[
        library,
        if (sound != null) ...[gap, sound],
        if (downloadsCard != null) ...[gap, downloadsCard],
      ],
    ];
    final shared = <Widget>[
      if (syncCard != null) ...[syncCard, gap],
      appearance,
      gap,
      logs,
      gap,
      about,
    ];

    return Scaffold(
      body: ListView(padding: pagePadding(context), children: [
        PageHeader(
            title: anime ? 'Anime settings' : 'Music settings',
            subtitle: ref.watch(deviceNameProvider).value,
            padding: EdgeInsets.zero),
        const SizedBox(height: 22),
        if (wide)
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(flex: 6, child: Column(children: own)),
            const SizedBox(width: 20),
            Expanded(flex: 5, child: Column(children: shared)),
          ])
        else ...[
          ...own,
          gap,
          ...shared,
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

/// Settings › Library folder › Change… (Windows): the files move when SnyBy
/// starts again, before the library opens.
Future<void> changeLibraryFolder(BuildContext context, AppServices s) async {
  final picked = (await FilePicker.pickDirectory(
          dialogTitle: 'Choose your music folder'))
      ?.toFilePath();
  if (picked == null || !context.mounted) return;
  final from = s.paths.libraryRoot;
  final to = libraryFolderIn(picked);
  final error = await checkLibraryFolder(to, from: from);
  if (!context.mounted) return;
  if (error != null) {
    await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
              title: const Text('Choose another folder'),
              content: Text(error),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(c),
                    child: const Text('OK')),
              ],
            ));
    return;
  }
  final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
            title: const Text('Use this music folder?'),
            content: Text('SnyBy restarts, moves the songs it saved to\n'
                '$to\nand adds the music already in that folder.\n\n'
                'Your own files in the old folder, and folders you added '
                'with "Add a folder", stay where they are.'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(c, false),
                  child: const Text('Cancel')),
              FilledButton(
                  onPressed: () => Navigator.pop(c, true),
                  child: const Text('Restart and move')),
            ],
          ));
  if (ok != true) return;
  // The user's own music in the old folder stays in the library, as a
  // referenced folder.
  if (await s.hasOwnMusicIn(from)) await s.addImportRoot(from);
  await LibraryLocation(s.paths.appSupport)
      .write(LibrarySetting(root: to, moveFrom: from));
  await restartSnyBy(s);
}

/// Starts a new SnyBy and quits this one, after the same cleanup as any
/// quit (the queue saved, downloads and sync stopped). The new SnyBy waits
/// for this one to be gone (`--wait-for-pid`, see windows/runner/main.cpp)
/// before it takes the one-SnyBy lock: else it could find this one still
/// closing, show it and quit, leaving no SnyBy running.
Future<void> restartSnyBy(AppServices s) async {
  await s.stopForQuit();
  await Process.start(Platform.resolvedExecutable, restartArguments(pid),
      mode: ProcessStartMode.detached);
  exit(0);
}

/// What a restarted SnyBy is started with: wait for [parentPid] to quit.
List<String> restartArguments(int parentPid) => ['--wait-for-pid=$parentPid'];
