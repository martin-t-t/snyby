import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;

import '../app/theme.dart';
import '../data/db/database.dart';
import '../player/play_queue.dart';
import '../player/player_service.dart';
import '../providers.dart';
import 'play_history.dart';
import 'sound/equalizer_panel.dart';
import 'widgets/track_list.dart';
import 'widgets/uv_widgets.dart';
import 'widgets/volume_control.dart';
import 'ink/shadow_figures.dart';

const _tabular = [FontFeature.tabularFigures()];

class NowPlayingPage extends ConsumerWidget {
  const NowPlayingPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Not every position tick: only the seek bar follows those, so the
    // page (cover, figures, buttons) is not rebuilt several times a second.
    ref.watch(playerStateProvider.select((s) {
      final v = s.value;
      return v == null ? null : (v.queue, v.nowPlaying, v.playing);
    }));
    final state = ref.read(playerStateProvider).value;
    final t = state?.nowPlaying;
    // The two-pane layout (cover, controls, "Up next") needs about 1200 px;
    // a smaller PC window gets the single-column layout, queue in a sheet.
    final wide = MediaQuery.sizeOf(context).width >= 1200;
    if (state == null || t == null) {
      return Scaffold(
        body: SafeArea(
          child: Padding(
            padding: pagePadding(context),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  BackLink('Library', onTap: () => backTo(context, '/library')),
                  const Expanded(
                      child: Center(
                          child: MutedText('Nothing playing', size: 14))),
                ]),
          ),
        ),
      );
    }
    return Scaffold(
      body: SafeArea(
        child: wide
            ? _DesktopNowPlaying(state: state, track: t)
            : isCompactWide(context)
                ? _LandscapeNowPlaying(state: state, track: t)
                : _PhoneNowPlaying(state: state, track: t),
      ),
    );
  }
}

class _DesktopNowPlaying extends ConsumerWidget {
  const _DesktopNowPlaying({required this.state, required this.track});

  final PlayerState state;
  final Track track;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final device = ref.watch(deviceNameProvider).value ??
        ref.watch(servicesProvider).identity.deviceName;
    final t = track;
    return Column(children: [
      Container(
        padding: const EdgeInsets.fromLTRB(20, 12, 28, 12),
        decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Uv.border))),
        child: Row(children: [
          BackLink('Library', onTap: () => backTo(context, '/library')),
          const Spacer(),
          Container(
            width: 8,
            height: 8,
            decoration:
                const BoxDecoration(color: Uv.success, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          MutedText('Playing on $device'),
        ]),
      ),
      Expanded(
        child: Row(children: [
          Expanded(
            child: LayoutBuilder(builder: (context, c) {
              final coverSize = math.max(
                  160.0,
                  math.min(420.0,
                      math.min(c.maxHeight - 80, (c.maxWidth - 112) * 0.4)));
              return Stack(children: [
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: coverSize + 112,
                  child: ShadowFigures(
                      contentHash: t.contentHash,
                      albumKey: trackAlbumKey(t),
                      seed: t.album),
                ),
                Padding(
                padding: const EdgeInsets.symmetric(horizontal: 56, vertical: 40),
                child: Row(children: [
                  DecoratedBox(
                    decoration: const BoxDecoration(boxShadow: [
                      BoxShadow(
                          color: Color(0x99000000),
                          blurRadius: 60,
                          offset: Offset(0, 24)),
                    ]),
                    child: Artwork(
                        contentHash: t.contentHash,
                        albumKey: trackAlbumKey(t),
                        seed: t.album,
                        size: coverSize,
                        radius: 4),
                  ),
                  const SizedBox(width: 56),
                  Expanded(
                    child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('now playing', style: serifSub(18)),
                          const SizedBox(height: 10),
                          Text(t.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: serifTitle(56, spacing: 0.1)),
                          const SizedBox(height: 10),
                          Text([t.artist, t.album].where((s) => s.isNotEmpty).join(' · ').toLowerCase(),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: serifSub(22)),
                          const SizedBox(height: 24),
                          const _SeekBar(),
                          const SizedBox(height: 16),
                          _Transport(state: state, spread: false),
                          const SizedBox(height: 16),
                          Row(children: [
                            _FavoriteButton(trackId: t.id, outlined: true),
                            const SizedBox(width: 10),
                            IconButton(
                              tooltip: 'Equalizer',
                              style: uvOutlinedIconStyle,
                              icon: const Icon(Icons.equalizer_rounded),
                              onPressed: () => showEqSheet(context),
                            ),
                            const SizedBox(width: 16),
                            const Flexible(child: VolumeControl(width: 160)),
                          ]),
                        ]),
                  ),
                ]),
              ),
              ]);
            }),
          ),
          Container(
            width: 380,
            padding: const EdgeInsets.fromLTRB(24, 24, 16, 16),
            decoration: const BoxDecoration(
              color: Uv.surface,
              border: Border(left: BorderSide(color: Uv.border)),
            ),
            child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Expanded(child: SectionTitle('Up next')),
                    _ShuffleUpNext(),
                    PlayHistoryButton(color: Uv.muted),
                  ]),
                  SizedBox(height: 4),
                  Expanded(child: _QueueList()),
                ]),
          ),
        ]),
      ),
    ]);
  }
}

/// The AYN Thor's top screen, and a phone held sideways: the cover fills
/// the height at the left, the song and its controls are at the right. A
/// handheld's buttons work as in the rest of Music (this page is outside
/// the shell, which holds them there). No volume: the device has buttons.
class _LandscapeNowPlaying extends ConsumerWidget {
  const _LandscapeNowPlaying({required this.state, required this.track});

  final PlayerState state;
  final Track track;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = track;
    final player = ref.read(playerProvider);
    void close() => backTo(context, '/library');
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.gameButtonX): () =>
            unawaited(player.togglePlay()),
        const SingleActivator(LogicalKeyboardKey.gameButtonLeft1): () =>
            unawaited(player.previous()),
        const SingleActivator(LogicalKeyboardKey.gameButtonRight1): () =>
            unawaited(player.next()),
        const SingleActivator(LogicalKeyboardKey.gameButtonY): close,
        const SingleActivator(LogicalKeyboardKey.gameButtonStart): close,
      },
      child: LayoutBuilder(builder: (context, c) {
        const pad = EdgeInsets.fromLTRB(24, 16, 20, 16);
        final cover = math
            .min(c.maxHeight - pad.vertical, c.maxWidth * 0.42)
            .clamp(120.0, 480.0);
        return Stack(children: [
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: cover + pad.left * 2,
            child: ShadowFigures(
                contentHash: t.contentHash,
                albumKey: trackAlbumKey(t),
                seed: t.album),
          ),
          Padding(
            padding: pad,
            child: Row(children: [
              DecoratedBox(
                decoration: const BoxDecoration(boxShadow: [
                  BoxShadow(
                      color: Color(0x99000000),
                      blurRadius: 40,
                      offset: Offset(0, 14)),
                ]),
                child: Artwork(
                    contentHash: t.contentHash,
                    albumKey: trackAlbumKey(t),
                    seed: t.album,
                    size: cover,
                    radius: 4),
              ),
              const SizedBox(width: 28),
              Expanded(
                child: Column(children: [
                  Row(children: [
                    IconButton(
                        tooltip: 'Close',
                        icon: const Icon(Icons.keyboard_arrow_down_rounded),
                        onPressed: close),
                    Expanded(
                        child: Text('now playing',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: serifSub(16))),
                    IconButton(
                      tooltip: 'Equalizer',
                      icon: const Icon(Icons.equalizer_rounded),
                      onPressed: () => showEqSheet(context),
                    ),
                    const PlayHistoryButton(),
                    IconButton(
                      tooltip: 'Queue',
                      icon: const Icon(Icons.queue_music_rounded),
                      onPressed: () => _openQueue(context, ref),
                    ),
                  ]),
                  // The song takes what the controls leave.
                  Expanded(
                    child: Row(children: [
                      Expanded(
                        child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Flexible(
                                child: Text(t.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: serifTitle(32, spacing: 0.06)),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                  [t.artist, t.album]
                                      .where((s) => s.isNotEmpty)
                                      .join(' · ')
                                      .toLowerCase(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: serifSub(17)),
                            ]),
                      ),
                      _FavoriteButton(trackId: t.id),
                    ]),
                  ),
                  const _SeekBar(),
                  const SizedBox(height: 8),
                  _Transport(state: state, spread: true, autofocus: true),
                ]),
              ),
            ]),
          ),
        ]);
      }),
    );
  }
}

class _PhoneNowPlaying extends ConsumerWidget {
  const _PhoneNowPlaying({required this.state, required this.track});

  final PlayerState state;
  final Track track;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = track;
    return Stack(children: [
      Positioned(
        left: 0,
        right: 0,
        top: 64,
        bottom: 120,
        child: ShadowFigures(
            contentHash: t.contentHash,
            albumKey: trackAlbumKey(t),
            seed: t.album),
      ),
      Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      child: Column(children: [
        Row(children: [
          IconButton(
              tooltip: 'Close',
              icon: const Icon(Icons.keyboard_arrow_down_rounded),
              onPressed: () => backTo(context, '/library')),
          Expanded(
              child: Center(child: Text('now playing', style: serifSub(16)))),
          IconButton(
            tooltip: 'Equalizer',
            icon: const Icon(Icons.equalizer_rounded),
            onPressed: () => showEqSheet(context),
          ),
          const PlayHistoryButton(),
          IconButton(
            tooltip: 'Queue',
            icon: const Icon(Icons.queue_music_rounded),
            onPressed: () => _openQueue(context, ref),
          ),
        ]),
        const SizedBox(height: 12),
        Expanded(
          child: LayoutBuilder(
            builder: (context, c) => Center(
              child: Artwork(
                  contentHash: t.contentHash,
                  albumKey: trackAlbumKey(t),
                  seed: t.album,
                  size: math.min(c.maxWidth, c.maxHeight),
                  radius: 4),
            ),
          ),
        ),
        const SizedBox(height: 24),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: serifTitle(34, spacing: 0.08)),
                  const SizedBox(height: 4),
                  Text([t.artist, t.album].where((s) => s.isNotEmpty).join(' · ').toLowerCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: serifSub(17)),
                ]),
          ),
          _FavoriteButton(trackId: t.id),
        ]),
        const SizedBox(height: 16),
        const _SeekBar(),
        const SizedBox(height: 12),
        _Transport(state: state, spread: true),
        const SizedBox(height: 4),
        const VolumeControl(width: null),
      ]),
    ),
    ]);
  }
}

/// The queue in a sheet. The figures behind it rest while it is open: they
/// would be repainted every frame under it, sheet animation included.
Future<void> _openQueue(BuildContext context, WidgetRef ref) async {
  final paused = ref.read(figuresPausedProvider.notifier)..set(true);
  try {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.75,
        child: const Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 12, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: PageTitle('Queue', size: 26)),
              _ShuffleUpNext(),
            ]),
            SizedBox(height: 8),
            Expanded(child: _QueueList()),
          ]),
        ),
      ),
    );
  } finally {
    paused.set(false);
  }
}

class _SeekBar extends ConsumerStatefulWidget {
  const _SeekBar();

  @override
  ConsumerState<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends ConsumerState<_SeekBar> {
  /// Where the thumb is while dragging: it follows the finger, and the song
  /// seeks once, on release.
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final (position, duration) = ref.watch(playerStateProvider.select((s) =>
        (s.value?.position ?? Duration.zero, s.value?.duration ?? Duration.zero)));
    final player = ref.read(playerProvider);
    const st = TextStyle(fontSize: 13, color: Uv.muted, fontFeatures: _tabular);
    final total = duration.inMilliseconds;
    final shown = _drag == null
        ? position
        : Duration(milliseconds: _drag!.round());
    return Column(children: [
      SliderTheme(
        data: SliderTheme.of(context).copyWith(
          trackHeight: 6,
          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
          overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
        ),
        // The slider would keep every arrow, and a D-pad could not leave it:
        // left and right seek 5 s here, up and down move on.
        child: Focus(
          canRequestFocus: total > 0,
          onKeyEvent: (_, e) {
            final step = switch (e.logicalKey) {
              LogicalKeyboardKey.arrowLeft => -5000,
              LogicalKeyboardKey.arrowRight => 5000,
              _ => 0,
            };
            if (step == 0 || e is KeyUpEvent) return KeyEventResult.ignored;
            final to = (position.inMilliseconds + step).clamp(0, total);
            unawaited(player.seek(Duration(milliseconds: to)));
            return KeyEventResult.handled;
          },
          child: ExcludeFocus(
        child: Slider(
          value: (_drag ?? position.inMilliseconds.toDouble())
              .clamp(0, total.toDouble()),
          max: total.toDouble().clamp(1, double.infinity),
          onChanged: total <= 0 ? null : (v) => setState(() => _drag = v),
          onChangeEnd: (v) {
            setState(() => _drag = null);
            unawaited(player.seek(Duration(milliseconds: v.round())));
          },
        ),
          ),
        ),
      ),
      const SizedBox(height: 8),
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Text(formatDuration(shown), style: st),
        Text(formatDuration(duration), style: st),
      ]),
    ]);
  }
}

class _Transport extends ConsumerWidget {
  const _Transport(
      {required this.state, required this.spread, this.autofocus = false});

  final PlayerState state;

  /// Spread across the width (phone) or packed to the left (desktop).
  final bool spread;

  /// Play has the focus when the page opens (a handheld's buttons).
  final bool autofocus;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.read(playerProvider);
    final gap = spread ? const Spacer() : const SizedBox(width: 18);
    return Row(children: [
      IconButton(
        tooltip: 'Shuffle',
        isSelected: state.shuffle,
        style: uvToggleStyle,
        icon: const Icon(Icons.shuffle_rounded),
        onPressed: () => player.setShuffle(!state.shuffle),
      ),
      gap,
      IconButton(
          tooltip: 'Previous',
          iconSize: 32,
          icon: const Icon(Icons.skip_previous_rounded),
          onPressed: player.previous),
      gap,
      PlayPauseButton(
          size: 72,
          autofocus: autofocus,
          playing: state.playing,
          onPressed: player.togglePlay),
      gap,
      IconButton(
          tooltip: 'Next',
          iconSize: 32,
          icon: const Icon(Icons.skip_next_rounded),
          onPressed: player.next),
      gap,
      IconButton(
        tooltip: 'Repeat: ${state.repeat.name}',
        isSelected: state.repeat != RepeatMode.off,
        style: uvToggleStyle,
        icon: Icon(state.repeat == RepeatMode.one
            ? Icons.repeat_one_rounded
            : Icons.repeat_rounded),
        onPressed: () => player.setRepeat(RepeatMode
            .values[(state.repeat.index + 1) % RepeatMode.values.length]),
      ),
    ]);
  }
}

/// The heart: follows the favorite wherever it changes (the "⋯" menu,
/// another device).
class _FavoriteButton extends ConsumerWidget {
  const _FavoriteButton({required this.trackId, this.outlined = false});

  final String trackId;
  final bool outlined;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fav = ref.watch(favoriteProvider(trackId)).value;
    final on = fav ?? false;
    return IconButton(
      tooltip: on ? 'Remove from favorites' : 'Add to favorites',
      isSelected: on,
      style: outlined ? uvToggleStyle.merge(uvOutlinedIconStyle) : uvToggleStyle,
      icon: Icon(on ? Icons.favorite_rounded : Icons.favorite_border_rounded),
      onPressed: fav == null
          ? null
          : () => ref.read(repoProvider).setFavorite(trackId, !on),
    );
  }
}

/// The play queue: tap to jump, drag to reorder, × to remove.
/// Mixes the songs after the current one, once.
class _ShuffleUpNext extends ConsumerWidget {
  const _ShuffleUpNext();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final q = ref.watch(playerStateProvider.select((s) => s.value?.queue));
    final upcoming = q == null || q.index < 0 ? 0 : q.order.length - q.index - 1;
    return IconButton(
      tooltip: 'Shuffle up next',
      color: Uv.muted,
      icon: const Icon(Icons.shuffle_rounded, size: 20),
      onPressed: upcoming < 2
          ? null
          : () => ref.read(playerProvider).shuffleUpcoming(),
    );
  }
}

/// Opens with the playing song at the top (like Spotify or Apple Music),
/// and follows it there when the next song starts, unless you are
/// touching the list.
class _QueueList extends ConsumerStatefulWidget {
  const _QueueList();

  @override
  ConsumerState<_QueueList> createState() => _QueueListState();
}

class _QueueListState extends ConsumerState<_QueueList> {
  static const _rowHeight = 56.0;

  ScrollController? _scroll;

  /// The song the list last showed at the top, or null before the first
  /// build.
  String? _shown;
  bool _built = false;

  /// A finger or the mouse is on the list: it is not moved under it.
  bool _touching = false;

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  /// Brings row [index] to the top (or as near as the list's end allows).
  void _showCurrent(int index, {required bool animate}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = _scroll;
      if (!mounted || c == null || !c.hasClients || _touching) return;
      final to = (index * _rowHeight)
          .clamp(c.position.minScrollExtent, c.position.maxScrollExtent);
      if ((c.offset - to).abs() < 1) return;
      if (animate) {
        unawaited(c.animateTo(to,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOutCubic));
      } else {
        c.jumpTo(to);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    // Only the queue, not every position tick: the tracks are looked up
    // again only when the queue changes.
    final q = ref.watch(playerStateProvider.select((s) => s.value?.queue));
    final player = ref.read(playerProvider);
    if (q == null || q.isEmpty) {
      return const Center(child: MutedText('Queue is empty', size: 14));
    }
    final index = q.index < 0 ? 0 : q.index;
    final scroll =
        _scroll ??= ScrollController(initialScrollOffset: index * _rowHeight);
    if (!_built) {
      // The offset above may overshoot a short list.
      _built = true;
      _showCurrent(index, animate: false);
    } else if (_shown != q.current) {
      // Another song plays (not just the list reordered around it).
      _showCurrent(index, animate: true);
    }
    _shown = q.current;
    // A stable key per entry (an id can be queued twice), so a moved row
    // keeps its widget instead of flickering.
    final seen = <String, int>{};
    final keys = [
      for (final id in q.order) '$id#${seen[id] = (seen[id] ?? -1) + 1}',
    ];
    // Every queued track was loaded when it was queued: no database lookups.
    final tracks = [for (final id in q.order) player.queuedTrack(id)];
    return Listener(
        onPointerDown: (_) => _touching = true,
        onPointerUp: (_) => _touching = false,
        onPointerCancel: (_) => _touching = false,
        child: ReorderableListView.builder(
          scrollController: scroll,
          buildDefaultDragHandles: false,
          itemCount: tracks.length,
          // Every row is [_rowHeight] high: the list opens straight on the
          // playing song instead of building every row above it (and asking
          // each one's cover) to find where it is.
          itemExtent: _rowHeight,
          onReorderItem: (from, to) => player.move(from, to),
          itemBuilder: (context, i) {
            final t = tracks[i];
            final current = i == q.index;
            return Material(
              key: ValueKey(keys[i]),
              color: current ? Uv.tint : Colors.transparent,
              borderRadius: BorderRadius.circular(Uv.radiusRow),
              child: InkWell(
                borderRadius: BorderRadius.circular(Uv.radiusRow),
                onTap: () => player.jumpTo(i),
                child: SizedBox(
                  height: _rowHeight,
                  child: Row(children: [
                    ReorderableDragStartListener(
                      index: i,
                      child: const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 6),
                        child: Icon(Icons.drag_indicator_rounded,
                            color: Uv.muted, size: 18),
                      ),
                    ),
                    TrackCover(track: t, size: 40, radius: 10),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(t?.title ?? '?',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: current
                                        ? FontWeight.w600
                                        : FontWeight.w500,
                                    color: current ? Uv.accentText : Uv.text)),
                            MutedText(t?.artist ?? '', size: 12, maxLines: 1),
                          ]),
                    ),
                    if (t != null)
                      Text(formatDuration(Duration(milliseconds: t.durationMs)),
                          style: const TextStyle(
                              fontSize: 13,
                              color: Uv.muted,
                              fontFeatures: _tabular)),
                    IconButton(
                      tooltip: 'Remove from queue',
                      color: Uv.muted,
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: () => player.removeAt(i),
                    ),
                  ]),
                ),
              ),
            );
          },
        ));
  }
}
