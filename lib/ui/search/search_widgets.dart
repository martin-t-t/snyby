import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../catalog/ytmusic.dart';
import '../../core/format_bytes.dart';
import '../../core/ids.dart';
import '../../download/downloads.dart';
import '../../download/size_estimate.dart';
import '../../download/upgrade.dart';
import '../../providers.dart';
import '../widgets/track_list.dart' show promptText;
import '../widgets/uv_widgets.dart';

/// The legal line (D8), on the search pages, Downloads and Settings.
const kLegalLine = 'Downloads use YouTube Music and Soulseek. Downloading '
    'copyrighted music without permission may be illegal where you live; '
    'you are responsible for what you download.';

class LegalLine extends StatelessWidget {
  const LegalLine({super.key});

  @override
  Widget build(BuildContext context) => const Padding(
        padding: EdgeInsets.symmetric(vertical: 20),
        child: MutedText(kLegalLine, size: 12),
      );
}

/// "m:ss".
String clock(int ms) {
  final s = (ms / 1000).round();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// A cover from the catalog, or the placeholder.
class CatalogCover extends StatelessWidget {
  const CatalogCover(
      {super.key,
      required this.url,
      required this.seed,
      required this.size,
      this.round = false});

  final String? url;
  final String seed;
  final double size;
  final bool round;

  @override
  Widget build(BuildContext context) {
    final radius = round ? size / 2 : size * 0.14;
    final placeholder = round
        ? ArtistAvatar(name: seed, size: size)
        : CoverPlaceholder(size: size, radius: radius, seed: seed);
    final u = url;
    if (u == null || !u.startsWith('https://')) return placeholder;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Image.network(u,
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => placeholder),
    );
  }
}

/// Text and colour for a song's state in search and playlists.
(String, Color)? statusLabel(SongStatus s, {double? progress}) =>
    switch (s) {
      SongStatus.none => null,
      SongStatus.inLibrary => ('In library', Uv.muted),
      SongStatus.downloading => (
          progress == null ? 'Queued' : '${(progress * 100).round()}%',
          Uv.accentText
        ),
      SongStatus.waiting => ('Waiting for a device', Uv.muted),
      SongStatus.notFound => ('Not found', Uv.muted),
    };

/// One catalog song: cover, title, artist · album, time, state, "+".
class CatalogSongRow extends ConsumerWidget {
  const CatalogSongRow(
      {super.key, required this.song, this.number, this.showCover = true});

  final CatalogSong song;
  final int? number;
  final bool showCover;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status =
        ref.watch(songStatusesProvider).value?[song.sourceKey] ?? SongStatus.none;
    final id = wantedIdForSource(song.sourceKey);
    final active = ref
        .watch(queueStateProvider)
        .value
        ?.active
        .where((a) => a.song.id == id)
        .firstOrNull;
    final label = statusLabel(status, progress: active?.progress?.fraction);
    final sub = [
      song.artist,
      if (song.album != null) song.album!.title,
    ].where((s) => s.isNotEmpty).join(' · ');
    return SizedBox(
      height: 58,
      child: Row(children: [
        if (number != null)
          SizedBox(
              width: 28,
              child: MutedText('$number', size: 13)),
        if (showCover) ...[
          CatalogCover(url: song.cover(120), seed: song.album?.title ?? song.title, size: 42),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(song.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
                MutedText(sub, size: 12, maxLines: 1),
              ]),
        ),
        if (label != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(label.$1,
                style: TextStyle(fontSize: 12, color: label.$2)),
          ),
        if (song.durationMs > 0 && isWide(context))
          SizedBox(
              width: 48,
              child: MutedText(clock(song.durationMs), size: 13)),
        IconButton(
          tooltip: 'Add',
          color: status == SongStatus.inLibrary ? Uv.muted : Uv.accentText,
          icon: const Icon(Icons.add_circle_outline_rounded),
          onPressed: () => showAddTo(context, ref, [song]),
        ),
      ]),
    );
  }
}

/// "Add to": library only, a playlist or a new one (mockup UV-M-AddTo),
/// with about how much room the download takes. [title] names an album.
Future<void> showAddTo(
    BuildContext context, WidgetRef ref, List<CatalogSong> songs,
    {String? title}) async {
  final d = ref.read(downloadsProvider);
  if (d == null || songs.isEmpty) return;
  final repo = ref.read(repoProvider);
  final playlists = await repo.watchPlaylists().first;
  final quality = await d.quality();
  final statuses = await d.statuses().first;
  final have = songs
      .where((s) => statuses[s.sourceKey] == SongStatus.inLibrary)
      .length;
  final toGet = [
    for (final s in songs)
      if (statuses[s.sourceKey] != SongStatus.inLibrary) s.durationMs
  ];
  if (!context.mounted) return;
  final q = switch (quality) {
    UpgradeQuality.flac => 'FLAC',
    UpgradeQuality.mp3 => 'MP3 320',
    UpgradeQuality.off => 'YouTube quality',
  };
  final where = !d.canDownload
      ? 'Your PC downloads it next time it is on, in its own quality.'
      : d.mobile
          ? 'Downloads on this iPhone while SnyBy is open. Songs it cannot '
              'get, or does not keep, are left to your PC.'
          : 'Downloads on this PC in $q.';
  final heading = title ??
      (songs.length == 1 ? songs.single.title : '${songs.length} songs');
  // Only this device's own downloads have a known quality.
  final size = d.canDownload && toGet.isNotEmpty
      ? 'about ${formatBytes(estimateDownloadBytes(toGet, quality))}'
      : null;
  final details = [
    if (songs.length == 1) songs.single.artist else plural(songs.length, 'song'),
    if (have > 0) '$have already in your library',
    ?size,
  ].join(' · ');
  final choice = await showModalBottomSheet<String>(
    context: context,
    builder: (c) => SafeArea(
      // Scrolls when there are many playlists.
      child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(title: Text(heading), subtitle: Text(details)),
        const Divider(height: 1),
        ListTile(
            leading: const Icon(Icons.library_music_outlined),
            title: const Text('Library only'),
            onTap: () => Navigator.pop(c, '')),
        for (final p in playlists)
          ListTile(
              leading: const Icon(Icons.queue_music_rounded),
              title: Text(p.name),
              onTap: () => Navigator.pop(c, p.id)),
        ListTile(
            leading: const Icon(Icons.add_rounded),
            title: const Text('New playlist…'),
            onTap: () => Navigator.pop(c, '__new__')),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: MutedText(where, size: 12),
        ),
      ])),
    ),
  );
  if (choice == null || !context.mounted) return;
  String? playlistId = choice.isEmpty ? null : choice;
  if (choice == '__new__') {
    final name = await promptText(context, 'New playlist', 'Name');
    if (name == null || name.isEmpty) return;
    playlistId = (await repo.createPlaylist(name)).id;
  }
  await d.addAll(songs, playlistId: playlistId);
  if (context.mounted) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(songs.length == 1
            ? 'Added "${songs.single.title}"'
            : 'Added ${songs.length} songs')));
  }
}
