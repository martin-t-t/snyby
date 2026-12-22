import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;

import '../app/part.dart';
import '../app/theme.dart';
import '../core/device_kind.dart';
import '../library/cover_cache.dart';
import '../player/media_session/audio_service_bridge.dart';
import '../player/play_queue.dart';
import '../player/player_service.dart';
import '../providers.dart';
import '../second_screen/second_screen.dart';
import '../sync/sync_service.dart';
import 'library/missing_cover_settings.dart' show downloadCoversProvider;
import 'parts/part_picker.dart';
import 'play_history.dart';
import 'sync/sync_format.dart';
import 'sync/sync_page.dart' show syncPathOf;
import 'sync/sync_prompts.dart';
import 'update/update_banner.dart';
import 'widgets/track_list.dart';
import 'widgets/focus_ring.dart';
import 'widgets/uv_widgets.dart';
import 'widgets/volume_control.dart';
import 'window_frame.dart';

/// Adaptive scaffold (Ultraviolet): sidebar + full-width player bar on wide
/// screens; floating mini player + bottom navigation on narrow ones.
/// iPhone: the lock screen and Control Center show the playing song's
/// cover, the same one the app shows (picked, the file's, the Music
/// library's), full size when there is one.
final lockScreenCoversProvider = Provider<void>((ref) {
  if (!DeviceKind.isPhone) return;
  final cache = ref.watch(coverCacheProvider);
  AudioServiceBridge.artwork = (t) async {
    final full = await cache.full(t.contentHash);
    if (full != null) return full;
    final thumb = await cache.thumb(t.contentHash,
        albumKey: CoverCache.albumKey(t.album, t.albumArtist, t.artist));
    return thumb?.readAsBytes();
  };
  ref.onDispose(() => AudioServiceBridge.artwork = null);
});

class Shell extends ConsumerWidget {
  const Shell({super.key, required this.location, required this.child});

  final String location;
  final Widget child;

  /// Sidebar (desktop): Downloads has its own page.
  static const _wideTabs = [
    ('/library', Icons.library_music_outlined, Icons.library_music, 'Library'),
    ('/search', Icons.search_rounded, Icons.search_rounded, 'Search'),
    ('/import', Icons.file_upload_outlined, Icons.file_upload, 'Import'),
    ('/downloads', Icons.download_outlined, Icons.download, 'Downloads'),
    ('/stats', Icons.bar_chart_rounded, Icons.bar_chart_rounded, 'Stats'),
    ('/sync', Icons.sync_outlined, Icons.sync, 'Sync'),
    ('/settings', Icons.settings_outlined, Icons.settings, 'Settings'),
  ];

  /// Bottom bar (phone): Downloads opens from Search, Stats from Library.
  static const _narrowTabs = [
    ('/library', Icons.library_music_outlined, Icons.library_music, 'Library'),
    ('/search', Icons.search_rounded, Icons.search_rounded, 'Search'),
    ('/import', Icons.file_upload_outlined, Icons.file_upload, 'Import'),
    ('/sync', Icons.sync_outlined, Icons.sync, 'Sync'),
    ('/settings', Icons.settings_outlined, Icons.settings, 'Settings'),
  ];

  /// Anime: Watching, Downloads (0.7.1), Downloaded (the files here), its
  /// own Sync (after 0.7.9), then the shared Settings.
  static const _animeTabs = [
    ('/anime', Icons.video_library_outlined, Icons.video_library, 'Watching'),
    ('/anime/downloads', Icons.download_outlined, Icons.download, 'Downloads'),
    ('/anime/files', Icons.folder_outlined, Icons.folder, 'Downloaded'),
    ('/anime/sync', Icons.sync_outlined, Icons.sync, 'Sync'),
    ('/settings', Icons.settings_outlined, Icons.settings, 'Settings'),
  ];

  static List<(String, IconData, IconData, String)> tabsFor(
          AppPart part, bool wide) =>
      part == AppPart.anime
          ? _animeTabs
          : wide
              ? _wideTabs
              : _narrowTabs;

  static int _indexIn(
      List<(String, IconData, IconData, String)> tabs, String location) {
    // On the phone /downloads belongs to Search, /stats to Library.
    final inTabs = tabs.any((t) => location.startsWith(t.$1));
    final loc = inTabs
        ? location
        : location.startsWith('/downloads')
            ? '/search'
            : location.startsWith('/stats')
                ? '/library'
                : location;
    // The longest match: /anime/downloads isn't Watching.
    var i = -1;
    for (var j = 0; j < tabs.length; j++) {
      if (loc.startsWith(tabs[j].$1) &&
          (i < 0 || tabs[j].$1.length > tabs[i].$1.length)) {
        i = j;
      }
    }
    return i < 0 ? 0 : i;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final part = ref.watch(partProvider);
    // Songs downloaded without a cover get one.
    ref.watch(downloadCoversProvider);
    ref.watch(lockScreenCoversProvider);
    // Android with a second display (the AYN Thor): the player controls.
    ref.watch(secondScreenProvider);
    // First start: choose a part before anything else.
    if (part == null) return const PartPickerPage();
    final wide = isWide(context);
    final rail = isCompactWide(context);
    final tabs = tabsFor(part, wide);
    final shell = child is StatefulNavigationShell
        ? child as StatefulNavigationShell
        : null;
    void go(int i) => goSection(context, tabs[i].$1, shell: shell);
    // Music's player shows in Music only: each part is apart (0.7.8).
    final music = part == AppPart.music;
    void to(AppPart p) => choosePart(context, ref, p);
    final player = ref.read(playerProvider);
    // The same keys in both layouts: the AYN Thor's screen can be either,
    // depending on its display density (review, 0.9).
    Widget keys(Widget body) => CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.digit1, control: true):
              () => to(AppPart.music),
          const SingleActivator(LogicalKeyboardKey.digit2, control: true):
              () => to(AppPart.anime),
          // A handheld's buttons (the AYN Thor, 0.9) and any game
          // controller: the D-pad moves the focus and A activates, as
          // Flutter does by itself; these drive the music.
          if (music) ...{
            const SingleActivator(LogicalKeyboardKey.gameButtonX): () =>
                unawaited(player.togglePlay()),
            const SingleActivator(LogicalKeyboardKey.gameButtonLeft1): () =>
                unawaited(player.previous()),
            const SingleActivator(LogicalKeyboardKey.gameButtonRight1): () =>
                unawaited(player.next()),
            const SingleActivator(LogicalKeyboardKey.gameButtonY): () =>
                context.push('/now-playing'),
            const SingleActivator(LogicalKeyboardKey.gameButtonStart): () =>
                context.push('/now-playing'),
          },
        },
        child: Focus(
          focusNode: shellFocusNode,
          onKeyEvent: shellIntoThePage,
          autofocus: true,
          child: body,
        ),
      );
    if (wide) {
      // A video can fill the window: the sidebar and bars hide, but
      // stay in the tree so the page (and the video) keep their state.
      return keys(ValueListenableBuilder(
            valueListenable: WindowFrame.immersive,
            builder: (context, immersive, _) => Scaffold(
              backgroundColor: immersive ? Colors.black : null,
              body: SafeArea(
                left: rail && !immersive,
                top: rail && !immersive,
                right: rail && !immersive,
                bottom: rail && !immersive,
                child: Column(children: [
                Expanded(
                  child: Row(children: [
                    Visibility(
                      visible: !immersive,
                      child: _Sidebar(
                          rail: rail,
                          tabs: tabs,
                          index: _indexIn(tabs, location),
                          onSelect: go,
                          shell: shell),
                    ),
                    Expanded(
                      child: Column(children: [
                        Visibility(
                            visible: !immersive, child: const UpdateBanner()),
                        Expanded(child: SyncPrompts(child: child)),
                      ]),
                    ),
                  ]),
                ),
                Visibility(
                    visible: music && !immersive, child: const PlayerBar()),
              ]),
              ),
            ),
          ));
    }
    return keys(ValueListenableBuilder(
      valueListenable: WindowFrame.immersive,
      builder: (context, immersive, _) => Scaffold(
        backgroundColor: immersive ? Colors.black : null,
        body: SafeArea(
          bottom: false,
          top: !immersive,
          child: Column(children: [
            Expanded(
              child: Stack(children: [
                Positioned.fill(child: SyncPrompts(child: child)),
                // One place for the part switcher on every page (0.8.14):
                // the top right, over the page, whatever its header holds.
                // Not over an episode, which has its own top bar.
                if (!immersive && !location.startsWith('/anime/play/'))
                  Positioned(
                      top: PartSwitcher.phoneTop,
                      right: PartSwitcher.phoneRight,
                      // A dark disc keeps it readable over a scrolled page.
                      child: DecoratedBox(
                          decoration: BoxDecoration(
                              color: Uv.background.withValues(alpha: .85),
                              shape: BoxShape.circle),
                          child: const PartSwitcher(compact: true))),
              ]),
            ),
            Visibility(visible: music && !immersive, child: const MiniPlayer()),
          ]),
        ),
        bottomNavigationBar: immersive
            ? null
            : DecoratedBox(
                decoration: const BoxDecoration(
                    border: Border(top: BorderSide(color: Uv.border))),
                child: NavigationBar(
                  selectedIndex: _indexIn(tabs, location),
                  onDestinationSelected: go,
                  destinations: [
                    for (final d in tabs)
                      NavigationDestination(
                          icon: Icon(d.$2),
                          selectedIcon: Icon(d.$3),
                          label: d.$4),
                  ],
                ),
              ),
      ),
    ));
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar(
      {required this.tabs,
      required this.index,
      required this.onSelect,
      this.rail = false,
      this.shell});

  /// Icons only, for a small screen held sideways (the AYN Thor).
  final bool rail;
  final List<(String, IconData, IconData, String)> tabs;
  final int index;
  final ValueChanged<int> onSelect;
  final StatefulNavigationShell? shell;

  @override
  Widget build(BuildContext context) {
    if (rail) {
      return Container(
        width: kRailWidth,
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: const BoxDecoration(
          color: Uv.surface,
          border: Border(right: BorderSide(color: Uv.border)),
        ),
        child: Column(children: [
          const PartSwitcher(compact: true),
          const SizedBox(height: 6),
          // Low screens: the icons scroll rather than overflow.
          Expanded(
            child: SingleChildScrollView(
              child: Column(children: [
                for (final (i, d) in tabs.indexed)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: _RailItem(
                      icon: i == index ? d.$3 : d.$2,
                      label: d.$4,
                      selected: i == index,
                      onTap: () => onSelect(i),
                    ),
                  ),
              ]),
            ),
          ),
          _SyncFooter(shell: shell, dotOnly: true),
        ]),
      );
    }
    return Container(
      width: 220,
      padding: const EdgeInsets.fromLTRB(12, 20, 12, 20),
      decoration: const BoxDecoration(
        color: Uv.surface,
        border: Border(right: BorderSide(color: Uv.border)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(8, 0, 8, 14),
          child: Align(
              alignment: Alignment.centerLeft, child: PartSwitcher()),
        ),
        for (final (i, d) in tabs.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: _NavItem(
              icon: i == index ? d.$3 : d.$2,
              label: d.$4,
              selected: i == index,
              onTap: () => onSelect(i),
            ),
          ),
        const Spacer(),
        _SyncFooter(shell: shell),
      ]),
    );
  }
}

/// "Synced · 2 devices" with a status dot, under the sidebar: the sync of
/// the part shown (after 0.7.9).
class _SyncFooter extends ConsumerWidget {
  const _SyncFooter({this.shell, this.dotOnly = false});

  /// The status dot without its words (they are its tooltip).
  final bool dotOnly;

  final StatefulNavigationShell? shell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(syncProvider) == null) return const SizedBox.shrink();
    final domain = ref.watch(partProvider) == AppPart.anime
        ? SyncDomain.anime
        : SyncDomain.music;
    final peers = ref.watch(pairedPeersProvider).value ?? const [];
    final statuses = ref.watch(peerStatusesProvider(domain)).value ?? const {};
    final states = [
      for (final p in peers)
        statuses[p.deviceId]?.state ??
            (domain == SyncDomain.music && p.pausedReason != null
                ? PeerState.paused
                : PeerState.idle),
    ];
    final n = peers.length;
    final (color, text) = n == 0
        ? (Uv.muted, 'Not paired yet')
        : states.isNotEmpty && states.every((s) => s == PeerState.off)
            ? (Uv.muted, '${domain.label} sync is off')
        : states.contains(PeerState.syncing)
            ? (
                Uv.accentText,
                switch (overallProgress(statuses.values)) {
                  (final done, final total) =>
                    'Syncing · ${done * 100 ~/ total}% · '
                        '${thousands(total - done)} left',
                  null => 'Syncing…',
                }
              )
            : states.any((s) => s == PeerState.paused || s == PeerState.error)
                ? (Uv.warning, 'Sync needs attention')
                : (
                    states.contains(PeerState.upToDate) ? Uv.success : Uv.muted,
                    'Synced · $n ${n == 1 ? 'device' : 'devices'}'
                  );
    void open() => goSection(context, syncPathOf(domain), shell: shell);
    if (dotOnly) {
      return Tooltip(
        message: text,
        child: InkWell(
          borderRadius: BorderRadius.circular(Uv.radiusRow),
          onTap: open,
          child: SizedBox(
              width: 44, height: 32, child: Center(child: StatusDot(color))),
        ),
      );
    }
    return InkWell(
      borderRadius: BorderRadius.circular(Uv.radiusRow),
      // The Sync section as it was left: a pairing under way stays.
      onTap: open,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(children: [
          StatusDot(color),
          const SizedBox(width: 10),
          Expanded(child: MutedText(text, size: 12, maxLines: 1)),
        ]),
      ),
    );
  }
}

/// A section of the icons-only sidebar; its name is a tooltip.
class _RailItem extends StatelessWidget {
  const _RailItem(
      {required this.icon,
      required this.label,
      required this.selected,
      required this.onTap});

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        selected: selected,
        button: true,
        child: Tooltip(
          message: label,
          child: Material(
            color: selected ? Uv.tint : Colors.transparent,
            borderRadius: BorderRadius.circular(Uv.radiusRow),
            child: InkWell(
              borderRadius: BorderRadius.circular(Uv.radiusRow),
              onTap: onTap,
              child: SizedBox(
                width: 48,
                height: 44,
                child: Icon(icon,
                    size: 22, color: selected ? Uv.accentText : Uv.muted),
              ),
            ),
          ),
        ),
      );
}

class _NavItem extends StatelessWidget {
  const _NavItem(
      {required this.icon,
      required this.label,
      required this.selected,
      required this.onTap});

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? Uv.accentText : Uv.muted;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? Uv.tint : Colors.transparent,
        borderRadius: BorderRadius.circular(Uv.radiusRow),
        child: InkWell(
          borderRadius: BorderRadius.circular(Uv.radiusRow),
          onTap: onTap,
          child: SizedBox(
            height: 40,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(children: [
                Icon(icon, size: 18, color: color),
                const SizedBox(width: 12),
                Flexible(
                  child: Text(label,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 14,
                          color: color,
                          fontWeight:
                              selected ? FontWeight.w600 : FontWeight.w500)),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Desktop player bar: track | transport + progress | queue.
class PlayerBar extends ConsumerWidget {
  const PlayerBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playerStateProvider).value;
    final t = state?.nowPlaying;
    if (state == null || t == null) return const SizedBox.shrink();
    final player = ref.read(playerProvider);
    const muted = TextStyle(fontSize: 12, color: Uv.muted);
    return Container(
      height: 84,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: const BoxDecoration(
        color: Uv.surface,
        border: Border(top: BorderSide(color: Uv.border)),
      ),
      child: Row(children: [
        Expanded(
          flex: 10,
          child: InkWell(
            borderRadius: BorderRadius.circular(Uv.radiusRow),
            onTap: () => context.push('/now-playing'),
            child: Row(children: [
              TrackCover(track: t, size: 52, radius: 10),
              const SizedBox(width: 12),
              Expanded(child: _TitleArtist(title: t.title, artist: t.artist)),
            ]),
          ),
        ),
        const SizedBox(width: 24),
        Expanded(
          flex: 14,
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            // Five buttons need 216 px: in a narrow window they shrink a
            // little rather than overflow.
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
              _ShuffleButton(state: state, player: player),
              IconButton(
                  tooltip: 'Previous',
                  icon: const Icon(Icons.skip_previous_rounded),
                  onPressed: player.previous),
              PlayPauseButton(
                  playing: state.playing, onPressed: player.togglePlay),
              IconButton(
                  tooltip: 'Next',
                  icon: const Icon(Icons.skip_next_rounded),
                  onPressed: player.next),
              _RepeatButton(state: state, player: player),
            ]),
            ),
            Row(children: [
              Text(formatDuration(state.position), style: muted),
              const SizedBox(width: 10),
              Expanded(
                  child: SeekBar(
                      state: state,
                      onSeek: (d) => unawaited(player.seek(d)))),
              const SizedBox(width: 10),
              Text(formatDuration(state.duration), style: muted),
            ]),
          ]),
        ),
        const SizedBox(width: 24),
        Expanded(
          flex: 10,
          child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            // A handheld has volume buttons, and no room here.
            if (!isCompactWide(context))
              const Flexible(child: VolumeControl()),
            const SizedBox(width: 4),
            const PlayHistoryButton(color: Uv.muted),
            IconButton(
              tooltip: 'Now playing',
              color: Uv.muted,
              icon: const Icon(Icons.queue_music_rounded),
              onPressed: () => context.push('/now-playing'),
            ),
          ]),
        ),
      ]),
    );
  }
}

/// Phone mini player: floating tinted card above the navigation bar.
class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playerStateProvider).value;
    final t = state?.nowPlaying;
    if (state == null || t == null) return const SizedBox.shrink();
    final player = ref.read(playerProvider);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Material(
        color: Uv.tint,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => context.push('/now-playing'),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.all(8),
              child: Row(children: [
                TrackCover(track: t, size: 44, radius: 10),
                const SizedBox(width: 10),
                Expanded(child: _TitleArtist(title: t.title, artist: t.artist)),
                IconButton(
                    tooltip: 'Next',
                    icon: const Icon(Icons.skip_next_rounded),
                    onPressed: player.next),
                PlayPauseButton(
                    size: 44,
                    playing: state.playing,
                    onPressed: player.togglePlay),
              ]),
            ),
            _Progress(state: state, height: 2, rounded: false),
          ]),
        ),
      ),
    );
  }
}

class _TitleArtist extends StatelessWidget {
  const _TitleArtist({required this.title, required this.artist});

  final String title;
  final String artist;

  @override
  Widget build(BuildContext context) {
    return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 14, fontWeight: FontWeight.w600, color: Uv.text)),
          Text(artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, color: Uv.muted)),
        ]);
  }
}

class _Progress extends StatelessWidget {
  const _Progress({required this.state, this.height = 4, this.rounded = true});

  final PlayerState state;
  final double height;
  final bool rounded;

  @override
  Widget build(BuildContext context) {
    final total = state.duration.inMilliseconds;
    return LinearProgressIndicator(
      value: total > 0
          ? (state.position.inMilliseconds / total).clamp(0.0, 1.0)
          : 0,
      minHeight: height,
      borderRadius: rounded ? BorderRadius.circular(height) : BorderRadius.zero,
    );
  }
}

/// The desktop progress bar: click anywhere to jump there, or drag.
class SeekBar extends StatefulWidget {
  const SeekBar({super.key, required this.state, required this.onSeek});

  final PlayerState state;
  final void Function(Duration position) onSeek;

  @override
  State<SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<SeekBar> {
  /// Where the pointer is while dragging (0..1), shown instead of the
  /// player's position until released.
  double? _drag;
  bool _hover = false;

  int get _total => widget.state.duration.inMilliseconds;

  double _fraction(Offset local, double width) =>
      width <= 0 ? 0 : (local.dx / width).clamp(0.0, 1.0);

  void _seekTo(double f) {
    if (_total <= 0) return;
    widget.onSeek(Duration(milliseconds: (f * _total).round()));
  }

  @override
  Widget build(BuildContext context) {
    final playing = _total > 0
        ? (widget.state.position.inMilliseconds / _total).clamp(0.0, 1.0)
        : 0.0;
    final shown = _drag ?? playing;
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth;
      return MouseRegion(
        cursor: _total > 0 ? SystemMouseCursors.click : MouseCursor.defer,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) => _seekTo(_fraction(d.localPosition, w)),
          onHorizontalDragStart: (d) =>
              setState(() => _drag = _fraction(d.localPosition, w)),
          onHorizontalDragUpdate: (d) =>
              setState(() => _drag = _fraction(d.localPosition, w)),
          onHorizontalDragEnd: (_) {
            final f = _drag;
            setState(() => _drag = null);
            if (f != null) _seekTo(f);
          },
          onHorizontalDragCancel: () => setState(() => _drag = null),
          // A taller target than the 4 px line.
          child: SizedBox(
            height: 16,
            child: Stack(alignment: Alignment.centerLeft, children: [
              LinearProgressIndicator(
                value: shown,
                minHeight: 4,
                borderRadius: BorderRadius.circular(4),
              ),
              if ((_hover || _drag != null) && _total > 0)
                Positioned(
                  left: (shown * w - 6).clamp(0.0, w - 12),
                  child: Container(
                    width: 12,
                    height: 12,
                    decoration: const BoxDecoration(
                        color: Uv.text, shape: BoxShape.circle),
                  ),
                ),
            ]),
          ),
        ),
      );
    });
  }
}

class _ShuffleButton extends StatelessWidget {
  const _ShuffleButton({required this.state, required this.player});

  final PlayerState state;
  final PlayerService player;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: 'Shuffle',
        isSelected: state.shuffle,
        style: uvToggleStyle,
        icon: const Icon(Icons.shuffle_rounded, size: 20),
        onPressed: () => player.setShuffle(!state.shuffle),
      );
}

class _RepeatButton extends StatelessWidget {
  const _RepeatButton({required this.state, required this.player});

  final PlayerState state;
  final PlayerService player;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: 'Repeat: ${state.repeat.name}',
        isSelected: state.repeat != RepeatMode.off,
        style: uvToggleStyle,
        icon: Icon(
            state.repeat == RepeatMode.one
                ? Icons.repeat_one_rounded
                : Icons.repeat_rounded,
            size: 20),
        onPressed: () => player.setRepeat(RepeatMode
            .values[(state.repeat.index + 1) % RepeatMode.values.length]),
      );
}
