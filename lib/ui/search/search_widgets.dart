import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../catalog/ytmusic.dart';
import '../../core/device_kind.dart';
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
      {super.key,
      required this.song,
      this.number,
      this.showCover = true,
      this.pageId});

  final CatalogSong song;
  final int? number;
  final bool showCover;

  /// The artist or album page this row is on: no link back to it.
  final String? pageId;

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
                SongCredits(song: song, pageId: pageId),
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

/// "m:ss", or "h:mm:ss" from an hour.
String videoClock(int ms) {
  final s = (ms / 1000).round();
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final sec = (s % 60).toString().padLeft(2, '0');
  return h == 0 ? '$m:$sec' : '$h:${m.toString().padLeft(2, '0')}:$sec';
}

/// A video's thumbnail (16:9) with its length in a corner.
class VideoThumbnail extends StatelessWidget {
  const VideoThumbnail({super.key, required this.video, required this.width});

  final CatalogVideo video;
  final double width;

  @override
  Widget build(BuildContext context) {
    final height = width * 9 / 16;
    final radius = BorderRadius.circular(Uv.radiusControl);
    final placeholder = Container(
        width: width,
        height: height,
        decoration: BoxDecoration(color: Uv.tint, borderRadius: radius),
        child: const Icon(Icons.smart_display_outlined, color: Uv.muted));
    final url = video.cover(320);
    return SizedBox(
      width: width,
      height: height,
      child: Stack(children: [
        if (url == null || !url.startsWith('https://'))
          placeholder
        else
          ClipRRect(
            borderRadius: radius,
            child: Image.network(url,
                width: width,
                height: height,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => placeholder),
          ),
        if (video.durationMs > 0)
          Positioned(
            right: 4,
            bottom: 4,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
              decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.75),
                  borderRadius: BorderRadius.circular(4)),
              child: Text(videoClock(video.durationMs),
                  style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Colors.white)),
            ),
          ),
      ]),
    );
  }
}

/// One YouTube video: thumbnail, title, "channel · N views", state, and
/// the download button. A long one is marked: likely a whole album in one
/// file.
class VideoRow extends ConsumerWidget {
  const VideoRow({super.key, required this.video});

  final CatalogVideo video;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final song = video.song;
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
    final details = [
      if (video.channel.isNotEmpty) video.channel,
      if (video.views.isNotEmpty) video.views,
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(children: [
        VideoThumbnail(video: video, width: isWide(context) ? 112 : 96),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(video.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w500)),
                if (details.isNotEmpty)
                  Text(details,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _creditStyle),
                if (video.isLong)
                  const Text('Whole album in one file',
                      style: TextStyle(fontSize: 12, color: Uv.warning)),
              ]),
        ),
        if (label != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(label.$1,
                style: TextStyle(fontSize: 12, color: label.$2)),
          ),
        IconButton(
          tooltip: 'Download',
          color: status == SongStatus.inLibrary ? Uv.muted : Uv.accentText,
          icon: const Icon(Icons.download_rounded),
          onPressed: () => showAddTo(context, ref, [song]),
        ),
      ]),
    );
  }
}

/// "Artist · Album" under a song: each artist and the album open their page
/// in search when YouTube Music gives one.
class SongCredits extends StatelessWidget {
  const SongCredits({super.key, required this.song, this.pageId});

  final CatalogSong song;
  final String? pageId;

  @override
  Widget build(BuildContext context) {
    Widget plain(String t) => Text(t,
        maxLines: 1, overflow: TextOverflow.ellipsis, style: _creditStyle);
    Widget part(String name, String? id, String kind) =>
        id == null || id == pageId
            ? plain(name)
            : CreditLink(
                text: name,
                onTap: () =>
                    context.push('/search/$kind/${Uri.encodeComponent(id)}'));
    final linked = song.artists.any((a) => a.browseId != null);
    final children = <Widget>[];
    void sep(String t) => children.add(Text(t, style: _creditStyle));
    if (!linked) {
      if (song.artist.isNotEmpty) children.add(Flexible(child: plain(song.artist)));
    } else {
      for (final (i, a) in song.artists.indexed) {
        if (i > 0) sep(', ');
        children.add(Flexible(child: part(a.name, a.browseId, 'artist')));
      }
    }
    if (song.album case final al? when al.title.isNotEmpty) {
      if (children.isNotEmpty) sep(' · ');
      children.add(Flexible(child: part(al.title, al.browseId, 'album')));
    }
    return Row(children: children);
  }
}

const _creditStyle = TextStyle(fontSize: 12, color: Uv.muted);

/// A name that opens its page: pointer cursor, underlined on hover.
class CreditLink extends StatefulWidget {
  const CreditLink({super.key, required this.text, required this.onTap});

  final String text;
  final VoidCallback onTap;

  @override
  State<CreditLink> createState() => _CreditLinkState();
}

class _CreditLinkState extends State<CreditLink> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Semantics(
            link: true,
            child: Text(widget.text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _creditStyle.copyWith(
                    color: _hover ? Uv.text : Uv.muted,
                    decoration: _hover ? TextDecoration.underline : null,
                    decorationColor: Uv.text)),
          ),
        ),
      );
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
          ? 'Downloads on ${DeviceKind.here} ${DeviceKind.downloadsWhen}. Songs it cannot '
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
