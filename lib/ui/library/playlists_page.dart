import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../data/db/database.dart';
import '../../data/db/tables.dart';
import '../../data/repo/auto_playlists.dart';
import '../../data/repo/library_repository.dart';
import '../../import/sources.dart';
import '../../providers.dart';
import '../sync/sync_prompts.dart';
import '../widgets/playlist_cover.dart';
import '../widgets/track_list.dart';
import '../widgets/uv_widgets.dart';

Future<void> _createPlaylist(BuildContext context, WidgetRef ref) async {
  final name = await promptText(context, 'New playlist', 'Name');
  if (name != null && name.isNotEmpty) {
    await ref.read(repoProvider).createPlaylist(name);
  }
}

/// The playlists being updated from their site: one update at a time each
/// (a double click starts one).
final _updating = ValueNotifier<Set<String>>(const <String>{});

Future<void> _update(
    BuildContext context, WidgetRef ref, String playlistId, ImportSite site) async {
  if (_updating.value.contains(playlistId)) return;
  _updating.value = {..._updating.value, playlistId};
  try {
    await _updateNow(context, ref, playlistId, site);
  } finally {
    _updating.value = {..._updating.value}..remove(playlistId);
  }
}

Future<void> _updateNow(
    BuildContext context, WidgetRef ref, String playlistId, ImportSite site) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  messenger?.showSnackBar(
      SnackBar(content: Text('Checking ${site.label} for new songs…')));
  try {
    final n = await ref.read(downloadsProvider)!.imports.update(playlistId);
    messenger?.showSnackBar(SnackBar(
        content: Text(n == 0
            ? 'No new songs'
            : 'Added ${plural(n, 'new song')}')));
  } on Object catch (e) {
    messenger?.showSnackBar(SnackBar(content: Text('Update failed: $e')));
  }
}

Future<void> _pickCover(
    BuildContext context, WidgetRef ref, Playlist pl) async {
  final style = await pickPlaylistCoverStyle(
      context, pl.name, playlistCoverStyle(pl.id, pl.coverStyle));
  if (style != null) {
    await ref.read(repoProvider).setPlaylistCover(pl.id, style);
  }
}

Future<void> _rename(BuildContext context, WidgetRef ref, Playlist pl) async {
  final name = await promptText(context, 'Rename', 'Name', initial: pl.name);
  if (name != null && name.isNotEmpty) {
    await ref.read(repoProvider).renamePlaylist(pl.id, name);
  }
}

Future<bool> _confirmDelete(BuildContext context, Playlist pl) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete “${pl.name}”?'),
        content: const Text(
            'The playlist is removed. Its tracks stay in your library.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete')),
        ],
      ),
    ) ??
    false;

/// "Don't keep on this device" (decision D3): [optOut] true stops copying
/// the playlist's music here, when this device does not keep everything.
Future<void> _toggleKept(
    BuildContext context, WidgetRef ref, Playlist pl, bool optOut) async {
  final sync = ref.read(syncProvider)!;
  final messenger = ScaffoldMessenger.of(context);
  await sync.setPlaylistKept(pl.id, !optOut);
  ref.invalidate(optedOutPlaylistsProvider);
  if (!optOut) return;
  if (await sync.optOut.keepFullCopy()) {
    messenger.showSnackBar(SnackBar(
        content: Text('This device keeps a full copy of all music. Turn '
            'that off in Sync to stop keeping "${pl.name}" here.')));
    return;
  }
  if (!context.mounted) return;
  await offerRemoveUnwanted(context, sync);
}

class PlaylistsPage extends ConsumerWidget {
  const PlaylistsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pad = pagePadding(context);
    final sync = ref.watch(syncProvider);
    final optedOut =
        ref.watch(optedOutPlaylistsProvider).value ?? const <String>{};
    return ref.watch(playlistsProvider).when(
          data: (pls) => CoverGrid(
            padding: EdgeInsets.fromLTRB(pad.left, 20, pad.right, pad.bottom),
            itemCount: AutoPlaylist.values.length + pls.length + 1,
            itemBuilder: (context, index, size) {
              // The ones SnyBy fills by itself come first.
              if (index < AutoPlaylist.values.length) {
                final auto = AutoPlaylist.values[index];
                return CoverTile(
                  cover: PlaylistCover(
                      name: auto.title, style: auto.coverStyle, size: size),
                  title: auto.title,
                  subtitle: 'Automatic',
                  onTap: () => context.push('/library/auto/${auto.name}'),
                );
              }
              final i = index - AutoPlaylist.values.length;
              if (i == pls.length) {
                return _NewPlaylistTile(
                    size: size, onTap: () => _createPlaylist(context, ref));
              }
              final pl = pls[i];
              return CoverTile(
                cover: PlaylistCover(
                    name: pl.name,
                    style: playlistCoverStyle(pl.id, pl.coverStyle),
                    size: size),
                title: pl.name,
                subtitle: 'Playlist',
                onTap: () => context.push('/library/playlist/${pl.id}'),
                trailing: PopupMenuButton<String>(
                  tooltip: 'Playlist options',
                  icon: const Icon(Icons.more_horiz_rounded,
                      color: Uv.muted, size: 20),
                  onSelected: (v) async {
                    if (v == 'rename') {
                      await _rename(context, ref, pl);
                    } else if (v == 'cover') {
                      await _pickCover(context, ref, pl);
                    } else if (v == 'keep' && sync != null) {
                      await _toggleKept(
                          context, ref, pl, !optedOut.contains(pl.id));
                    } else if (v == 'delete' &&
                        await _confirmDelete(context, pl)) {
                      await ref.read(repoProvider).deletePlaylist(pl.id);
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'rename', child: Text('Rename')),
                    const PopupMenuItem(
                        value: 'cover', child: Text('Cover colours…')),
                    if (sync != null)
                      PopupMenuItem(
                          value: 'keep',
                          child: Text(optedOut.contains(pl.id)
                              ? 'Keep on this device'
                              : "Don't keep on this device")),
                    const PopupMenuItem(value: 'delete', child: Text('Delete')),
                  ],
                ),
              );
            },
          ),
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text('Error: $e')),
        );
  }
}

class _NewPlaylistTile extends StatelessWidget {
  const _NewPlaylistTile({required this.size, required this.onTap});

  final double size;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topLeft,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: CustomPaint(
          painter: _DashedBorder(),
          child: SizedBox.square(
            dimension: size,
            child: const Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.add_rounded, color: Uv.muted, size: 24),
                  SizedBox(height: 8),
                  MutedText('New playlist', size: 14),
                ]),
          ),
        ),
      ),
    );
  }
}

class _DashedBorder extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Uv.border
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius(
          Offset.zero & size, const Radius.circular(12)));
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 10) {
        canvas.drawPath(m.extractPath(d, d + 5), paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class PlaylistDetailPage extends ConsumerWidget {
  const PlaylistDetailPage({super.key, required this.playlistId});

  final String playlistId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.read(repoProvider);
    final player = ref.read(playerProvider);
    final entries = ref.watch(playlistRowsProvider(playlistId));
    final all = ref.watch(playlistsProvider);
    final pl = all.value?.where((p) => p.id == playlistId).firstOrNull;
    // Loaded and not there: an old link, or deleted on another device.
    if (pl == null && all.hasValue) {
      return Scaffold(
        body: NotFoundView('This playlist isn’t here any more.',
            back: 'Playlists', onBack: () => backTo(context, '/library')),
      );
    }
    final name = pl?.name ?? 'Playlist';
    final list = entries.value ?? const [];
    final playable = [for (final e in list) ?e.track];
    final ids = [for (final t in playable) t.id];
    final pending = list.length - playable.length;
    final nowId = ref.watch(
        playerStateProvider.select((s) => s.value?.nowPlaying?.id));
    final pad = pagePadding(context);
    final wide = isWide(context);
    final header = Padding(
      padding: EdgeInsets.fromLTRB(0, 0, 0, wide ? 16 : 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        BackLink('Playlists', onTap: () => backTo(context, '/library')),
        const SizedBox(height: 12),
        DetailHero(
          cover: (size) => PlaylistCover(
              name: name,
              style: playlistCoverStyle(playlistId, pl?.coverStyle),
              size: size,
              radius: 16),
          kind: 'Playlist',
          title: name,
          meta: [
            plural(list.length, 'track'),
            if (playable.isNotEmpty)
              formatTotal(playable.map((t) => t.durationMs)),
            if (pending > 0) '$pending not downloaded yet',
          ].join(' · '),
          actions: [
            ...playShuffleActions(
              onPlay: ids.isEmpty ? null : () => player.playTracks(ids, shuffle: false),
              onShuffle: ids.isEmpty
                  ? null
                  : () => player.playTracks(ids, shuffle: true),
            ),
            if (ref.watch(importSourceProvider(playlistId)).value
                case final site?)
              ValueListenableBuilder(
                valueListenable: _updating,
                builder: (context, busy, _) => OutlinedButton.icon(
                  onPressed: busy.contains(playlistId)
                      ? null
                      : () => _update(context, ref, playlistId, site),
                  icon: const Icon(Icons.sync_rounded, size: 18),
                  label: Text('Update from ${site.label}'),
                ),
              ),
            if (pl != null)
              OutlinedButton.icon(
                onPressed: () => _rename(context, ref, pl),
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: const Text('Rename'),
              ),
            if (pl != null)
              IconButton(
                tooltip: 'Delete playlist',
                style: uvOutlinedIconStyle,
                icon: const Icon(Icons.delete_outline_rounded),
                onPressed: () async {
                  if (!await _confirmDelete(context, pl)) return;
                  await repo.deletePlaylist(pl.id);
                  if (context.mounted) backTo(context, '/library');
                },
              ),
          ],
        ),
      ]),
    );
    return Scaffold(
      body: entries.when(
        data: (list) => ReorderableListView.builder(
          padding: pad,
          header: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                header,
                if (list.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 32),
                    child: Center(
                        child: MutedText(
                            'Add songs with "⋯" › Add to playlist, or "+" in Search',
                            size: 14)),
                  ),
              ]),
          buildDefaultDragHandles: false,
          itemCount: list.length,
          onReorderItem: (from, to) =>
              repo.movePlaylistItem(playlistId, list[from].item.id, to),
          itemBuilder: (context, i) {
            final e = list[i];
            final t = e.track;
            if (t == null) {
              return _PendingRow(
                key: ValueKey(e.item.id),
                index: i,
                row: e,
                onRemove: () => repo.removePlaylistItem(e.item.id),
              );
            }
            final start = ids.indexOf(t.id);
            return _PlaylistRow(
              key: ValueKey(e.item.id),
              index: i,
              track: t,
              playing: nowId == t.id,
              onTap: () => player.playTracks(ids, start: start < 0 ? 0 : start),
              onRemove: () => repo.removePlaylistItem(e.item.id),
              onMore: () => showTrackActions(context, ref, t),
            );
          },
        ),
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
      ),
    );
  }
}

class _PlaylistRow extends StatelessWidget {
  const _PlaylistRow(
      {super.key,
      required this.index,
      required this.track,
      required this.playing,
      required this.onTap,
      required this.onRemove,
      required this.onMore});

  final int index;
  final Track track;
  final bool playing;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  /// The song menu, as in every other track list ("⋯" or right-click).
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final t = track;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: playing ? Uv.tint : Colors.transparent,
        borderRadius: BorderRadius.circular(Uv.radiusRow),
        child: InkWell(
          borderRadius: BorderRadius.circular(Uv.radiusRow),
          onTap: onTap,
          onLongPress: onMore,
          onSecondaryTap: onMore,
          child: SizedBox(
            height: 56,
            child: Row(children: [
              ReorderableDragStartListener(
                index: index,
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8),
                  child: Icon(Icons.drag_indicator_rounded,
                      color: Uv.muted, size: 20),
                ),
              ),
              TrackCover(track: t, size: 40, radius: 8),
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
                              fontSize: 14,
                              fontWeight:
                                  playing ? FontWeight.w600 : FontWeight.w500,
                              color: playing ? Uv.accentText : Uv.text)),
                      MutedText(t.artist, size: 12, maxLines: 1),
                    ]),
              ),
              MutedText(formatDuration(Duration(milliseconds: t.durationMs))),
              IconButton(
                  tooltip: 'More actions',
                  color: Uv.muted,
                  icon: const Icon(Icons.more_horiz_rounded),
                  onPressed: onMore),
              IconButton(
                tooltip: 'Remove from playlist',
                color: Uv.muted,
                icon: const Icon(Icons.close_rounded, size: 20),
                onPressed: onRemove,
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// An item whose song no device has downloaded yet: greyed, with its state.
class _PendingRow extends StatelessWidget {
  const _PendingRow(
      {super.key, required this.index, required this.row, required this.onRemove});

  final int index;
  final PlaylistRow row;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final w = row.wanted;
    final state = switch (w?.state) {
      WantedState.downloading => 'Downloading',
      WantedState.notFound => 'Not found',
      _ => 'Waiting for a device',
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Opacity(
        opacity: 0.55,
        child: SizedBox(
          height: 56,
          child: Row(children: [
            ReorderableDragStartListener(
              index: index,
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8),
                child: Icon(Icons.drag_indicator_rounded,
                    color: Uv.muted, size: 20),
              ),
            ),
            CoverPlaceholder(size: 40, radius: 8, seed: w?.album ?? ''),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(w?.title ?? 'Unknown song',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14)),
                    MutedText(
                        [if (w != null && w.artist.isNotEmpty) w.artist, state]
                            .join(' · '),
                        size: 12,
                        maxLines: 1),
                  ]),
            ),
            if (w != null && w.durationMs > 0)
              MutedText(formatDuration(Duration(milliseconds: w.durationMs))),
            IconButton(
              tooltip: 'Remove from playlist',
              color: Uv.muted,
              icon: const Icon(Icons.close_rounded, size: 20),
              onPressed: onRemove,
            ),
          ]),
        ),
      ),
    );
  }
}
