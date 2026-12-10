import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../data/db/database.dart';
import '../../providers.dart';
import '../downloads/track_info_page.dart';
import '../library/edit_tags_page.dart';
import 'track_table.dart';
import 'uv_widgets.dart';

String formatDuration(Duration d) {
  final m = d.inMinutes;
  final s = (d.inSeconds % 60).toString().padLeft(2, '0');
  return d.inHours > 0
      ? '${d.inHours}:${(m % 60).toString().padLeft(2, '0')}:$s'
      : '$m:$s';
}

enum TrackNumbering { position, trackNo }

/// Virtualized track list (smooth with 50k rows), with an optional [header]
/// scrolling above it. Desktop: table with columns; phone: cover rows.
/// Tapping a row plays the whole list from that track.
class TrackList extends ConsumerWidget {
  const TrackList(
      {super.key,
      required this.tracks,
      this.showAlbum = true,
      this.showCovers = true,
      this.numbering = TrackNumbering.position,
      this.showAdded = false,
      this.sort,
      this.onSort,
      this.header,
      this.padding});

  final List<Track> tracks;
  final bool showAlbum;
  final bool showCovers;
  final TrackNumbering numbering;
  final Widget? header;

  /// Desktop: a "Date added" column between Album and Time.
  final bool showAdded;

  /// Desktop: a click on a column header sorts by it, when both are set.
  /// [tracks] are already in that order.
  final TrackSort? sort;
  final ValueChanged<TrackSort>? onSort;

  /// Defaults to the page padding.
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nowId = ref.watch(
        playerStateProvider.select((s) => s.value?.nowPlaying?.id));
    final wide = isWide(context);
    final pad = padding ?? pagePadding(context);
    final weights = ref.watch(trackColumnWeightsProvider);
    final columns = [
      TrackColumn.title,
      TrackColumn.artist,
      if (showAlbum) TrackColumn.album,
      if (showAdded) TrackColumn.added,
    ];
    final flex = {for (final c in columns) c: (weights[c]! * 100).round()};
    void play(int i) => ref
        .read(playerProvider)
        .playTracks([for (final x in tracks) x.id], start: i);
    String number(int i) {
      final n = numbering == TrackNumbering.trackNo ? tracks[i].trackNo : null;
      return '${n ?? i + 1}';
    }

    // Wide enough for the longest number, so 4500 doesn't wrap.
    var digits = '${tracks.length}'.length;
    if (numbering == TrackNumbering.trackNo) {
      for (final t in tracks) {
        final d = '${t.trackNo ?? 0}'.length;
        if (d > digits) digits = d;
      }
    }
    final numW = numberColumnWidth(digits);

    return CustomScrollView(slivers: [
      if (header != null)
        SliverPadding(
          padding: EdgeInsets.fromLTRB(pad.left, pad.top, pad.right, 20),
          sliver: SliverToBoxAdapter(child: header),
        ),
      if (tracks.isEmpty)
        const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(child: MutedText('No tracks', size: 14)))
      else ...[
        if (wide)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
                pad.left, header == null ? pad.top : 0, pad.right, 4),
            sliver: SliverToBoxAdapter(
                child: _TableHeader(
                    columns: columns,
                    weights: weights,
                    numW: numW,
                    sort: sort,
                    onSort: onSort)),
          ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(pad.left,
              wide || header != null ? 0 : pad.top, pad.right, pad.bottom),
          sliver: SliverFixedExtentList(
            itemExtent: wide ? 54 : 62,
            delegate: SliverChildBuilderDelegate(
              childCount: tracks.length,
              (context, i) {
                final t = tracks[i];
                final Widget row = wide
                    ? _TableRow(
                        track: t,
                        number: number(i),
                        numW: numW,
                        playing: t.id == nowId,
                        flex: flex,
                        showCover: showCovers,
                        onTap: () => play(i),
                        onMore: () => showTrackActions(context, ref, t))
                    : _PhoneRow(
                        track: t,
                        number: number(i),
                        numW: numW,
                        playing: t.id == nowId,
                        showAlbum: showAlbum,
                        showCover: showCovers,
                        onTap: () => play(i),
                        onMore: () => showTrackActions(context, ref, t));
                return Padding(
                    key: ValueKey(t.id),
                    padding: const EdgeInsets.only(bottom: 2),
                    child: row);
              },
            ),
          ),
        ),
      ],
    ]);
  }
}

/// The `#` column: 28 px holds 3 digits; each extra digit needs about 8 px
/// (13 px tabular figures).
double numberColumnWidth(int digits) =>
    digits <= 3 ? 28.0 : 28.0 + (digits - 3) * 8.5;
const _timeW = 52.0;
const _moreW = 36.0;
const _gap = 14.0;
const _tabular = [FontFeature.tabularFigures()];

class _TableHeader extends StatelessWidget {
  const _TableHeader(
      {required this.columns,
      required this.weights,
      required this.numW,
      this.sort,
      this.onSort});

  final List<TrackColumn> columns;
  final Map<TrackColumn, double> weights;
  final double numW;
  final TrackSort? sort;
  final ValueChanged<TrackSort>? onSort;

  @override
  Widget build(BuildContext context) {
    const st =
        TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Uv.muted);
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: Uv.border))),
      child: LayoutBuilder(builder: (context, box) {
        // The room the resizable columns share, and what one weight is worth.
        final fixed = numW + _gap * (columns.length + 2) + _timeW + _moreW;
        final total = columns.fold<double>(0, (s, c) => s + weights[c]!);
        final pxPerWeight =
            ((box.maxWidth - fixed) / total).clamp(0.5, double.infinity);
        return Row(children: [
          SizedBox(width: numW, child: const Text('#', style: st)),
          const SizedBox(width: _gap),
          for (var i = 0; i < columns.length; i++) ...[
            if (i > 0)
              ColumnResizer(
                  left: columns[i - 1],
                  right: columns[i],
                  width: _gap,
                  pxPerWeight: pxPerWeight),
            Expanded(
                flex: (weights[columns[i]]! * 100).round(),
                child: ColumnHeading(
                    label: columns[i].label,
                    sortKey: sortKeyOf(columns[i]),
                    style: st,
                    sort: sort,
                    onSort: onSort)),
          ],
          const SizedBox(width: _gap),
          SizedBox(
              width: _timeW,
              child: ColumnHeading(
                  label: 'Time',
                  sortKey: SortKey.time,
                  style: st,
                  sort: sort,
                  onSort: onSort,
                  alignEnd: true)),
          const SizedBox(width: _gap + _moreW),
        ]);
      }),
    );
  }
}

class _TableRow extends StatelessWidget {
  const _TableRow(
      {required this.track,
      required this.number,
      required this.numW,
      required this.playing,
      required this.flex,
      required this.showCover,
      required this.onTap,
      required this.onMore});

  final Track track;
  final String number;
  final double numW;
  final bool playing;

  /// The shown resizable columns and their flex.
  final Map<TrackColumn, int> flex;
  final bool showCover;
  final VoidCallback onTap;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    const muted = TextStyle(fontSize: 14, color: Uv.muted);
    final t = track;
    return Material(
      color: playing ? Uv.tint : Colors.transparent,
      borderRadius: BorderRadius.circular(Uv.radiusRow),
      child: InkWell(
        borderRadius: BorderRadius.circular(Uv.radiusRow),
        onTap: onTap,
        onLongPress: onMore,
        onSecondaryTap: onMore,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(children: [
            SizedBox(
                width: numW,
                child: playing
                    ? const Align(
                        alignment: Alignment.centerLeft,
                        child: Icon(Icons.graphic_eq_rounded,
                            size: 16, color: Uv.accentText))
                    : Text(number,
                        maxLines: 1,
                        softWrap: false,
                        style: const TextStyle(
                            fontSize: 13,
                            color: Uv.muted,
                            fontFeatures: _tabular))),
            const SizedBox(width: _gap),
            Expanded(
              flex: flex[TrackColumn.title]!,
              child: Row(children: [
                if (showCover) ...[
                  TrackCover(track: t, size: 36, radius: 8),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Text(t.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 14,
                          fontWeight:
                              playing ? FontWeight.w600 : FontWeight.w500,
                          color: playing ? Uv.accentText : Uv.text)),
                ),
              ]),
            ),
            const SizedBox(width: _gap),
            Expanded(
                flex: flex[TrackColumn.artist]!,
                child: Text(t.artist,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: muted)),
            if (flex[TrackColumn.album] case final f?) ...[
              const SizedBox(width: _gap),
              Expanded(
                  flex: f,
                  child: Text(t.album,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: muted)),
            ],
            if (flex[TrackColumn.added] case final f?) ...[
              const SizedBox(width: _gap),
              Expanded(
                  flex: f,
                  child: Text(formatAddedDate(t.addedAt),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 13,
                          color: Uv.muted,
                          fontFeatures: _tabular))),
            ],
            const SizedBox(width: _gap),
            SizedBox(
                width: _timeW,
                child: Text(formatDuration(Duration(milliseconds: t.durationMs)),
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                        fontSize: 13, color: Uv.muted, fontFeatures: _tabular))),
            const SizedBox(width: _gap),
            SizedBox(
              width: _moreW,
              child: IconButton(
                  tooltip: 'More actions',
                  padding: EdgeInsets.zero,
                  iconSize: 20,
                  color: Uv.muted,
                  style:
                      IconButton.styleFrom(minimumSize: const Size.square(32)),
                  icon: const Icon(Icons.more_horiz_rounded),
                  onPressed: onMore),
            ),
          ]),
        ),
      ),
    );
  }
}

class _PhoneRow extends StatelessWidget {
  const _PhoneRow(
      {required this.track,
      required this.number,
      required this.numW,
      required this.playing,
      required this.showAlbum,
      required this.showCover,
      required this.onTap,
      required this.onMore});

  final Track track;
  final String number;
  final double numW;
  final bool playing;
  final bool showAlbum;
  final bool showCover;
  final VoidCallback onTap;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final t = track;
    final sub = [t.artist, if (showAlbum) t.album]
        .where((s) => s.isNotEmpty)
        .join(' · ');
    return Material(
      color: playing ? Uv.tint : Colors.transparent,
      borderRadius: BorderRadius.circular(Uv.radiusRow),
      child: InkWell(
        borderRadius: BorderRadius.circular(Uv.radiusRow),
        onTap: onTap,
        onLongPress: onMore,
        child: Padding(
          padding: const EdgeInsets.only(left: 6),
          child: Row(children: [
            if (showCover)
              TrackCover(track: t, size: 44, radius: 10)
            else
              SizedBox(
                  width: numW,
                  child: MutedText(number, maxLines: 1)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(t.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 15,
                            fontWeight:
                                playing ? FontWeight.w600 : FontWeight.w500,
                            color: playing ? Uv.accentText : Uv.text)),
                    if (sub.isNotEmpty) MutedText(sub, size: 12, maxLines: 1),
                  ]),
            ),
            const SizedBox(width: 8),
            if (playing)
              const Icon(Icons.graphic_eq_rounded,
                  size: 16, color: Uv.accentText)
            else
              MutedText(formatDuration(Duration(milliseconds: t.durationMs))),
            IconButton(
                tooltip: 'More actions',
                color: Uv.muted,
                icon: const Icon(Icons.more_horiz_rounded),
                onPressed: onMore),
          ]),
        ),
      ),
    );
  }
}

Future<void> showTrackActions(BuildContext context, WidgetRef ref, Track t) async {
  final player = ref.read(playerProvider);
  final repo = ref.read(repoProvider);
  final favorite = (await repo.statsFor(t.id))?.favorite ?? false;
  if (!context.mounted) return;
  final action = await showModalBottomSheet<String>(
    context: context,
    // Taller than 9/16 of a phone screen: let it grow, and scroll if needed.
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
              title: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: t.artist.isEmpty
                  ? null
                  : Text(t.artist, maxLines: 1, overflow: TextOverflow.ellipsis)),
          const Divider(height: 1),
          for (final (key, icon, label) in [
            ('next', Icons.playlist_play, 'Play next'),
            ('queue', Icons.queue_music, 'Add to queue'),
            ('playlist', Icons.playlist_add, 'Add to playlist…'),
            favorite
                ? ('fav', Icons.favorite, 'Remove from favorites')
                : ('fav', Icons.favorite_border, 'Add to favorites'),
            ('edit', Icons.edit_outlined, 'Edit tags'),
            ('info', Icons.info_outline, 'Song info'),
            ('delete', Icons.delete_outline, 'Delete'),
          ])
            ListTile(
                leading: Icon(icon),
                title: Text(label),
                onTap: () => Navigator.pop(context, key)),
        ]),
      ),
    ),
  );
  if (!context.mounted) return;
  switch (action) {
    case 'next':
      await player.playNext([t.id]);
    case 'queue':
      await player.append([t.id]);
    case 'playlist':
      await _addToPlaylist(context, ref, t);
    case 'edit':
      await showTagEditor(context, [t]);
    case 'info':
      await showTrackInfo(context, t);
    case 'fav':
      await repo.setFavorite(t.id, !favorite);
    case 'delete':
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Delete track?'),
          content: Text('"${t.title}" will be removed from your library. '
              'Once sync is set up, it is removed from all your devices. '
              'Files in folders you referenced are never deleted from disk.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete')),
          ],
        ),
      );
      if (ok ?? false) await ref.read(servicesProvider).library.deleteTrack(t.id);
  }
}

Future<void> _addToPlaylist(BuildContext context, WidgetRef ref, Track t) async {
  final repo = ref.read(repoProvider);
  final playlists = await repo.watchPlaylists().first;
  if (!context.mounted) return;
  final chosen = await showDialog<String>(
    context: context,
    builder: (c) => SimpleDialog(
      title: const Text('Add to playlist'),
      children: [
        for (final p in playlists)
          SimpleDialogOption(onPressed: () => Navigator.pop(c, p.id), child: Text(p.name)),
        SimpleDialogOption(
            onPressed: () => Navigator.pop(c, '__new__'),
            child: const Text('+ New playlist')),
      ],
    ),
  );
  if (chosen == null || !context.mounted) return;
  var id = chosen;
  if (chosen == '__new__') {
    final name = await promptText(context, 'New playlist', 'Name');
    if (name == null || name.isEmpty) return;
    id = (await repo.createPlaylist(name)).id;
  }
  await repo.addToPlaylist(id, t.id);
}

Future<String?> promptText(BuildContext context, String title, String label,
    {String initial = ''}) {
  final c = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
          controller: c,
          autofocus: true,
          decoration: InputDecoration(labelText: label),
          onSubmitted: (v) => Navigator.pop(ctx, v.trim())),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('OK')),
      ],
    ),
  );
}
