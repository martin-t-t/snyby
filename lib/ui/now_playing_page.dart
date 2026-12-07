import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;

import '../app/theme.dart';
import '../player/play_queue.dart';
import '../providers.dart';
import 'widgets/track_list.dart';
import 'widgets/uv_widgets.dart';

final _coverProvider =
    FutureProvider.autoDispose.family<Uint8List?, String>((ref, contentHash) async {
  final s = ref.watch(servicesProvider);
  final path = await s.library.resolvePath(contentHash);
  return path == null ? null : s.tags.readCover(path);
});

class NowPlayingPage extends ConsumerWidget {
  const NowPlayingPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playerStateProvider).value;
    final player = ref.read(playerProvider);
    final repo = ref.read(repoProvider);
    final t = state?.nowPlaying;
    final cover = t == null ? null : ref.watch(_coverProvider(t.contentHash)).value;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Now playing'),
        actions: [
          IconButton(
            tooltip: 'Queue',
            icon: const Icon(Icons.queue_music),
            onPressed: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (_) => const _QueueSheet()),
          ),
        ],
      ),
      body: state == null || t == null
          ? const Center(child: Text('Nothing playing'))
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(children: [
                  Expanded(
                    child: Center(
                      child: AspectRatio(
                        aspectRatio: 1,
                        child: cover != null
                            ? ClipRRect(
                                borderRadius:
                                    BorderRadius.circular(Uv.radiusCard),
                                child: Image.memory(cover, fit: BoxFit.cover))
                            : LayoutBuilder(
                                builder: (context, c) => CoverPlaceholder(
                                    size: c.maxWidth, radius: Uv.radiusCard)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text(t.title,
                      style: Theme.of(context)
                          .textTheme
                          .headlineSmall
                          ?.copyWith(fontSize: 22),
                      textAlign: TextAlign.center,
                      maxLines: 2),
                  Text([t.artist, t.album].where((s) => s.isNotEmpty).join(' · '),
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      style: const TextStyle(fontSize: 14, color: Uv.muted)),
                  Slider(
                    value: state.position.inMilliseconds
                        .clamp(0, state.duration.inMilliseconds)
                        .toDouble(),
                    max: state.duration.inMilliseconds.toDouble().clamp(1, double.infinity),
                    onChanged: (v) => player.seek(Duration(milliseconds: v.round())),
                  ),
                  Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    Text(formatDuration(state.position),
                        style: const TextStyle(fontSize: 12, color: Uv.muted)),
                    Text(formatDuration(state.duration),
                        style: const TextStyle(fontSize: 12, color: Uv.muted)),
                  ]),
                  const SizedBox(height: 8),
                  Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                    IconButton(
                      tooltip: 'Shuffle',
                      isSelected: state.shuffle,
                      style: IconButton.styleFrom(
                          foregroundColor: Uv.muted,
                          selectedForegroundColor: Uv.accentText),
                      icon: const Icon(Icons.shuffle),
                      onPressed: () => player.setShuffle(!state.shuffle),
                    ),
                    IconButton(
                        tooltip: 'Previous',
                        iconSize: 36,
                        icon: const Icon(Icons.skip_previous),
                        onPressed: player.previous),
                    PlayPauseButton(
                        size: 64,
                        playing: state.playing,
                        onPressed: player.togglePlay),
                    IconButton(
                        tooltip: 'Next',
                        iconSize: 36,
                        icon: const Icon(Icons.skip_next),
                        onPressed: player.next),
                    IconButton(
                      tooltip: 'Repeat: ${state.repeat.name}',
                      isSelected: state.repeat != RepeatMode.off,
                      style: IconButton.styleFrom(
                          foregroundColor: Uv.muted,
                          selectedForegroundColor: Uv.accentText),
                      icon: Icon(state.repeat == RepeatMode.one
                          ? Icons.repeat_one
                          : Icons.repeat),
                      onPressed: () => player.setRepeat(RepeatMode.values[
                          (state.repeat.index + 1) % RepeatMode.values.length]),
                    ),
                  ]),
                  FutureBuilder(
                    future: repo.statsFor(t.id),
                    builder: (context, snap) {
                      final fav = snap.data?.favorite ?? false;
                      return IconButton(
                        tooltip: fav ? 'Unfavorite' : 'Favorite',
                        color: fav ? Uv.accentText : Uv.muted,
                        icon: Icon(fav ? Icons.favorite : Icons.favorite_border),
                        onPressed: () async {
                          await repo.setFavorite(t.id, !fav);
                          (context as Element).markNeedsBuild();
                        },
                      );
                    },
                  ),
                ]),
              ),
            ),
    );
  }
}

class _QueueSheet extends ConsumerWidget {
  const _QueueSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playerStateProvider).value;
    final player = ref.read(playerProvider);
    final q = state?.queue;
    if (q == null || q.isEmpty) {
      return const SizedBox(height: 200, child: Center(child: Text('Queue is empty')));
    }
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.7,
      child: FutureBuilder(
        future: Future.wait(q.order.map(ref.read(repoProvider).trackById)),
        builder: (context, snap) {
          final tracks = snap.data;
          if (tracks == null) return const Center(child: CircularProgressIndicator());
          return ReorderableListView.builder(
            itemCount: tracks.length,
            onReorderItem: (from, to) => player.move(from, to),
            itemBuilder: (context, i) => ListTile(
              key: ValueKey('$i-${q.order[i]}'),
              selected: i == q.index,
              title: Text(tracks[i]?.title ?? '?', maxLines: 1),
              subtitle: Text(tracks[i]?.artist ?? '', maxLines: 1),
              onTap: () => player.jumpTo(i),
              trailing: IconButton(
                tooltip: 'Remove from queue',
                icon: const Icon(Icons.close),
                onPressed: () => player.removeAt(i),
              ),
            ),
          );
        },
      ),
    );
  }
}
