import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/db/database.dart';
import '../../providers.dart';

String formatDuration(Duration d) {
  final m = d.inMinutes;
  final s = (d.inSeconds % 60).toString().padLeft(2, '0');
  return d.inHours > 0
      ? '${d.inHours}:${(m % 60).toString().padLeft(2, '0')}:$s'
      : '$m:$s';
}

/// Fixed-height virtualized track list (smooth with 50k rows). Tapping plays
/// the whole list from that track.
class TrackList extends ConsumerWidget {
  const TrackList({super.key, required this.tracks, this.showAlbum = true});

  final List<Track> tracks;
  final bool showAlbum;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (tracks.isEmpty) {
      return const Center(child: Text('No tracks'));
    }
    final nowId = ref.watch(playerStateProvider).value?.nowPlaying?.id;
    return ListView.builder(
      itemCount: tracks.length,
      itemExtent: 60,
      itemBuilder: (context, i) {
        final t = tracks[i];
        final sub = [t.artist, if (showAlbum) t.album]
            .where((s) => s.isNotEmpty)
            .join(' · ');
        return ListTile(
          key: ValueKey(t.id),
          selected: t.id == nowId,
          title: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: Text(formatDuration(Duration(milliseconds: t.durationMs))),
          onTap: () => ref
              .read(playerProvider)
              .playTracks([for (final x in tracks) x.id], start: i),
          onLongPress: () => showTrackActions(context, ref, t),
        );
      },
    );
  }
}

Future<void> showTrackActions(BuildContext context, WidgetRef ref, Track t) async {
  final player = ref.read(playerProvider);
  final repo = ref.read(repoProvider);
  final action = await showModalBottomSheet<String>(
    context: context,
    builder: (context) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(title: Text(t.title), subtitle: Text(t.artist)),
        const Divider(height: 1),
        for (final (key, icon, label) in const [
          ('next', Icons.playlist_play, 'Play next'),
          ('queue', Icons.queue_music, 'Add to queue'),
          ('playlist', Icons.playlist_add, 'Add to playlist…'),
          ('fav', Icons.favorite_border, 'Toggle favorite'),
          ('delete', Icons.delete_outline, 'Delete'),
        ])
          ListTile(
              leading: Icon(icon),
              title: Text(label),
              onTap: () => Navigator.pop(context, key)),
      ]),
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
    case 'fav':
      final s = await repo.statsFor(t.id);
      await repo.setFavorite(t.id, !(s?.favorite ?? false));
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
