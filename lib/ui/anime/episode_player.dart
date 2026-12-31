import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart'
    show
        PointerDeviceKind,
        PointerDownEvent,
        PointerEvent,
        kDoubleTapTimeout,
        kPrimaryMouseButton,
        kSecondaryMouseButton;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:go_router/go_router.dart';
import 'package:logging/logging.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as paths;

import '../../anime/anime_providers.dart';
import '../../app/theme.dart';
import '../../core/device_kind.dart';
import '../../data/repo/anime_repository.dart';
import '../../providers.dart';
import '../../second_screen/bridge.dart';
import '../../second_screen/remote_state.dart';
import '../../video/player_item.dart';
import '../../video/start_timing.dart';
import '../../video/video_files.dart';
import '../../video/video_playback.dart';
import '../../video/video_store.dart' show VideoStore;
import '../window_frame.dart';
import 'player_menu.dart';
import 'subtitle_look.dart';

final _log = Logger('anime.player');

/// Plays one episode inside the app, next to the sidebar, or in full
/// screen over everything (0.7.8; plan 0.7.1, Task 4; spec §6): English
/// subtitles and Japanese audio first, where you are saved, and back to
/// the show page at the end.
///
/// The videos of openings and endings play here too ([ThemeVideoItem]):
/// streamed, and nothing about them is saved.
class EpisodePlayerPage extends ConsumerStatefulWidget {
  const EpisodePlayerPage({super.key, required this.item});

  final PlayerItem item;

  @override
  ConsumerState<EpisodePlayerPage> createState() => _EpisodePlayerPageState();
}

/// The episode's player: a drag on the seek bar seeks to keyframes and
/// only the release seeks exactly (see [DragSeeker]).
class _EpisodePlayer extends mk.Player {
  late final seeker = DragSeeker(fast: _toKeyframe, exact: _exact);

  Future<void> _toKeyframe(Duration to) async {
    final n = platform;
    if (n is! mk.NativePlayer) return _exact(to);
    await n.command([
      'seek',
      (to.inMilliseconds / 1000).toStringAsFixed(3),
      'absolute+keyframes',
    ]);
  }

  Future<void> _exact(Duration to) => super.seek(to);

  @override
  Future<void> seek(Duration duration) => seeker.seek(duration);
}

class _EpisodePlayerPageState extends ConsumerState<EpisodePlayerPage>
    implements EpisodeRemote {
  _EpisodePlayer? _player;
  VideoController? _video;

  /// How long this video takes to start, for the log (0.9.7).
  StartTiming? _timing;
  Duration? _startedAt;
  late final PositionSaver _saver;
  final _subs = <StreamSubscription<Object?>>[];
  String? _error;
  bool _tracksPicked = false;
  bool _closing = false;
  bool _keepFullscreen = false;
  GoRouter? _router;

  /// Settings chosen in the menus.
  SubtitleLook _look = const SubtitleLook();
  SubtitleViewConfiguration _subtitles = const SubtitleLook().configuration();
  BoxFit _fit = BoxFit.contain;
  double _subDelay = 0;
  double _audioDelay = 0;
  bool _hasNext = false;
  bool _help = false;
  Timer? _osdTimer;
  Timer? _seekSave;

  /// What only parts of the page show: changing them never rebuilds the
  /// page, so the video and its controls are left alone.
  final _flash = ValueNotifier<String?>(null);
  final _title = ValueNotifier<String>('');

  /// "Episode 3", or "OP1 · Gurenge".
  late final _label = ValueNotifier<String>(switch (widget.item) {
    VideoItem(:final label) => label,
    ThemeVideoItem() => '',
  });

  /// The show's cover, for the second screen.
  String? _coverUrl;

  /// Ticks when what the menu shows changes (tracks, play, speed…).
  final _menuTick = ValueNotifier<int>(0);
  void _menuChanged() {
    if (mounted) _menuTick.value++;
    _remoteChanged();
  }

  /// Built once: new ones on each build made the video and its controls
  /// rebuild too.
  final _pageTheme = ThemeData(
    brightness: Brightness.dark,
    colorSchemeSeed: Inks.blue,
    fontFamily: Uv.bodyFont,
  );
  MaterialDesktopVideoControlsThemeData? _desktopControls;
  MaterialVideoControlsThemeData? _phoneControls;

  /// The screen's safe area the iPhone controls were built for.
  EdgeInsets? _phoneSafe;
  final _pointers = <int>{};

  /// The settings menu: the gear and the right click open the same one.
  final _menu = MenuController();
  final _menuHost = GlobalKey<PlayerMenuHostState>();
  final _firstItemFocus = FocusNode(debugLabel: 'player menu');
  final _pageFocus = FocusNode(debugLabel: 'episode player');

  /// The video played from this device; null for an opening or ending.
  VideoItem? get _item => switch (widget.item) {
        final VideoItem v => v,
        ThemeVideoItem() => null,
      };

  /// What the item's part keeps of its videos, and its folder here.
  late final VideoStore _store = switch (widget.item) {
    EpisodeItem() || ThemeVideoItem() => ref.read(animeVideoStoreProvider),
  };
  String get _root => switch (widget.item) {
        EpisodeItem() ||
        ThemeVideoItem() =>
          ref.read(servicesProvider).paths.animeRoot,
      };

  /// The show's title and cover.
  ProviderListenable<(String, String?)> get _show => switch (widget.item) {
        EpisodeItem(:final mediaId) ||
        ThemeVideoItem(:final mediaId) =>
          animeShowProvider(mediaId)
              .select((s) => (s.value?.title ?? '', s.value?.coverUrl)),
      };

  @override
  void initState() {
    super.initState();
    final store = _store;
    final item = _item;
    _saver = PositionSaver(
      save: (p, l, ended) async {
        if (item == null) return;
        await store.savePosition(item.video,
            positionMs: p.inMilliseconds,
            durationMs: l.inMilliseconds,
            ended: ended);
      },
    );
    WindowFrame.fullscreen.addListener(_fullscreenChanged);
    ref.listenManual(
        _show,
        (_, s) {
          _title.value = s.$1;
          _coverUrl = s.$2;
          _remoteChanged();
        },
        fireImmediately: true);
    // Whether music was playing: the start pauses it.
    final music = ref.read(playerProvider).state.playing;
    _timing = StartTiming(
        log: (l) => _log.info('${_item?.what ?? 'theme'} '
            'start${music ? ' (music was playing)' : ''}: $l'));
    unawaited(_openSafely());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final r = GoRouter.maybeOf(context);
    if (r != _router) {
      _router?.routerDelegate.removeListener(_routeChanged);
      _router = r?..routerDelegate.addListener(_routeChanged);
    }
  }

  /// Another section or part shows (the page is kept alive behind it):
  /// the episode pauses and the window gets its sidebar back.
  bool _away = false;
  void _routeChanged() {
    final r = _router;
    if (r == null || !mounted || _closing) return;
    // The page on top: the player is pushed, and the configuration's own
    // address is that of the page under it.
    final here = r.state.uri.path == widget.item.route;
    if (here == !_away) return;
    _away = !here;
    if (_away) {
      final p = _player;
      if (p != null && p.state.playing) unawaited(p.pause());
      unawaited(_saver.flush());
      unawaited(WindowFrame.setFullscreen(false));
    }
    _syncImmersive();
  }

  void _fullscreenChanged() {
    _syncImmersive();
    // The menu's Full screen item.
    _menuChanged();
  }

  /// Full screen shows the video alone: no sidebar, bars or players.
  void _syncImmersive() {
    WindowFrame.immersive.value =
        !_away && !_closing && WindowFrame.fullscreen.value;
  }

  /// Opens the episode; any failure shows a message, never an endless
  /// spinner.
  Future<void> _openSafely() async {
    try {
      await _open();
    } on Object catch (e) {
      // Closed meanwhile: dispose() has freed the player and the
      // listeners already, never twice.
      if (!mounted) return;
      for (final s in _subs) {
        unawaited(s.cancel());
      }
      _subs.clear();
      final p = _player;
      _player = null;
      if (p != null) unawaited(p.dispose());
      setState(() {
        _video = null;
        _error = 'This ${_item?.what ?? 'video'} '
            'couldn’t be played.\n$e';
      });
    }
  }

  Future<void> _open() async {
    if (!Platform.isWindows && !DeviceKind.isPhone) {
      setState(() => _error = 'Episodes play on your PC and phone.');
      return;
    }
    switch (widget.item) {
      case final VideoItem item:
        await _openVideo(item);
      case ThemeVideoItem(:final mediaId, :final themeId):
        await _openTheme(mediaId, themeId);
    }
  }

  /// An opening or ending, streamed from AnimeThemes.
  Future<void> _openTheme(int mediaId, int themeId) async {
    final themes = await ref.read(animeThemesProvider(mediaId).future);
    _timing?.mark('list');
    if (!mounted) return;
    final theme = themes.where((t) => t.id == themeId).firstOrNull;
    final link = theme?.video;
    if (theme == null || link == null) {
      setState(() => _error = 'This video isn’t available right now.');
      return;
    }
    _label.value = '${theme.label} · ${theme.title}';
    final music = ref.read(playerProvider);
    if (music.state.playing) unawaited(music.pause());
    _look = SubtitleLook.decode(
        await ref.read(repoProvider).pref(subtitleLookKey));
    _subtitles = _look.configuration();
    if (!mounted) return;
    // Apart from the player's: a busy database shows here.
    _timing?.mark('settings');
    // mpv's own choice of tracks: there is one of each.
    _tracksPicked = true;
    final player = await _startPlayer(themeMpvOptions);
    if (player == null) return;
    _follow(player);
    await openTheme((s) => _openThemeOnce(player, '$link', s),
        closed: () => !mounted);
  }

  /// Done once the video is there; fails when it cannot be opened.
  Future<void> _openThemeOnce(
      _EpisodePlayer player, String link, int stallSeconds) async {
    final native = player.platform;
    if (native is mk.NativePlayer) {
      await native.setProperty('network-timeout', '$stallSeconds');
    }
    if (!mounted) return;
    // No Internet, or AnimeThemes down: a message, not an endless spinner.
    final started = Future.any([
      player.stream.duration.firstWhere((d) => d > Duration.zero),
      // mpv also reports small errors that stop nothing: only one with no
      // video after it counts.
      player.stream.error.first.then<Duration>((e) async {
        await Future<void>.delayed(const Duration(seconds: 1));
        throw StateError(e);
      }),
    ]).timeout(const Duration(seconds: 30),
        onTimeout: () => throw TimeoutException('AnimeThemes didn’t answer'));
    // Awaited below; closing the page first is not an error.
    unawaited(started.then<void>((_) {}, onError: (Object _) {}));
    await player.open(mk.Media(link), play: false);
    if (!mounted) return;
    await player.play();
    await started;
  }

  /// The player and its picture on the page, with mpv's [options]; null
  /// when the page was closed meanwhile.
  Future<_EpisodePlayer?> _startPlayer(Map<String, String> options) async {
    final player = _EpisodePlayer();
    _player = player;
    final video = VideoController(player);
    unawaited(video.waitUntilFirstFrameRendered
        .then((_) => _timing?.mark('picture'), onError: (Object _) {}));
    _desktopControls = _controls();
    _phoneControls = _touchControls();
    setState(() => _video = video);
    final native = player.platform;
    if (native is mk.NativePlayer) {
      for (final o in options.entries) {
        await native.setProperty(o.key, o.value);
      }
    }
    _timing?.mark('player');
    return mounted ? player : null;
  }

  /// Keeps the menu, the second screen and the saved position up to date.
  void _follow(mk.Player player) {
    // The AYN Thor's bottom screen shows this video's controls.
    SecondScreenBridge.current?.episode = this;
    _subs
      // The menu follows the tracks mpv finds and the ones it plays; only
      // the menu is rebuilt, never the page (and the video in it).
      ..add(player.stream.track.listen((_) => _menuChanged()))
      ..add(player.stream.tracks.listen((_) => _menuChanged()))
      ..add(player.stream.position.listen((p) {
        _remoteChanged();
        final len = player.state.duration;
        // Half a second further than its first position: it really plays.
        if (p > Duration.zero && _timing != null) {
          _startedAt ??= p;
          if (p - _startedAt! >= const Duration(milliseconds: 500)) {
            _timing!
              ..mark('playing for 0.5 s')
              ..finish();
            _timing = null;
          }
        }
        _saver.onPosition(p, len);
      }))
      ..add(player.stream.playing.listen((playing) {
        _menuChanged();
        if (!playing) unawaited(_saver.flush());
      }))
      ..add(player.stream.duration.listen((d) {
        if (d > Duration.zero) _timing?.mark('file opened');
        _remoteChanged();
      }))
      ..add(player.stream.completed.listen((done) {
        if (done) unawaited(_finish());
      }));
  }

  /// This device's file of [item], if it is still there.
  Future<String?> _fileOf(VideoItem item) async {
    final f = await _store.fileHere(item.video);
    return f == null || !mounted ? null : fileOnDisk(_root, f);
  }

  Future<void> _openVideo(VideoItem item) async {
    final path = await _fileOf(item);
    if (!mounted) return;
    if (path == null) {
      setState(() =>
          _error = 'This ${item.what} isn’t on ${DeviceKind.here} any more.');
      return;
    }
    // Starting an episode pauses the music (spec §6).
    final music = ref.read(playerProvider);
    if (music.state.playing) unawaited(music.pause());

    final last = await _store.position(item.video);
    final repo = ref.read(repoProvider);
    final subChoice = TrackChoice.decode(await repo.pref(item.subtitlePref));
    final audioChoice = TrackChoice.decode(await repo.pref(item.audioPref));
    _look = SubtitleLook.decode(await repo.pref(subtitleLookKey));
    _subtitles = _look.configuration();
    // Found the same way as this one, after a folder move too.
    final next = item.next;
    _hasNext = next != null && await _fileOf(next) != null;
    if (!mounted) return;
    _timing?.mark('settings');
    final player = await _startPlayer(episodeMpvOptions);
    if (player == null) return;
    final native = player.platform;

    // The tracks come with the file's header, before its first picture:
    // the episode plays once they are chosen.
    final tracksChosen = Completer<void>();
    _follow(player);
    _subs.add(player.stream.tracks.listen((t) {
      if (_tracksPicked) return;
      final subs = _subtitleInfos(t.subtitle);
      final audio = _audioInfos(t.audio);
      if (subs.isEmpty && audio.isEmpty && !t.video.any((v) => _real(v.id))) {
        return;
      }
      _tracksPicked = true;
      final s = pickSubtitle(subs, remembered: subChoice);
      final a = pickAudio(audio, remembered: audioChoice);
      unawaited(player.setSubtitleTrack(s == null
          ? mk.SubtitleTrack.no()
          : t.subtitle.firstWhere((x) => x.id == s.id)));
      if (a != null) {
        unawaited(
            player.setAudioTrack(t.audio.firstWhere((x) => x.id == a.id)));
      }
      if (!tracksChosen.isCompleted) tracksChosen.complete();
    }));

    // Straight where you stopped: mpv starts there (its `start`), rather
    // than showing the beginning and seeking after.
    final at = last == null
        ? Duration.zero
        : resumeAt(last.positionMs, last.durationMs);
    // After each wait: the page may have been closed, and dispose() has
    // freed the player then.
    await player.open(mk.Media(path, start: at > Duration.zero ? at : null),
        play: false);
    if (!mounted) return;
    await tracksChosen.future
        .timeout(const Duration(seconds: 5), onTimeout: () {});
    // A shorter file than the one you watched: from the start.
    final len = player.state.duration;
    if (at > Duration.zero && len > Duration.zero && at >= len) {
      await player.seek(Duration.zero);
    }
    if (!mounted) return;
    // The track choices above go first: the player runs them in order.
    await player.play();
    if (!mounted) return;
    // For the ending's chapter; not needed to start.
    unawaited(_readChapters(player).then((c) => _saver.chapters = c));
    // Which decoder plays it (d3d11va, videotoolbox… or no: the CPU).
    unawaited(Future<void>.delayed(const Duration(seconds: 3), () async {
      if (!mounted || native is! mk.NativePlayer) return;
      _log.info('hwdec-current: ${await native.getProperty('hwdec-current')}');
    }).catchError((Object _) {}));
  }

  static List<TrackInfo> _subtitleInfos(List<mk.SubtitleTrack> l) => [
        for (final t in l)
          if (t.id != 'auto' && t.id != 'no')
            TrackInfo(t.id, language: t.language, title: t.title)
      ];

  static List<TrackInfo> _audioInfos(List<mk.AudioTrack> l) => [
        for (final t in l)
          if (t.id != 'auto' && t.id != 'no')
            TrackInfo(t.id, language: t.language, title: t.title)
      ];

  /// Chapters from libmpv's `chapter-list`.
  static Future<List<Chapter>> _readChapters(mk.Player p) async {
    final native = p.platform;
    if (native is! mk.NativePlayer) return const [];
    try {
      final n = int.tryParse(await native.getProperty('chapter-list/count')) ?? 0;
      return await Future.wait([
        for (var i = 0; i < n; i++)
          (
            native.getProperty('chapter-list/$i/title'),
            native.getProperty('chapter-list/$i/time'),
          ).wait.then((c) => Chapter(
              c.$1,
              Duration(
                  milliseconds:
                      ((double.tryParse(c.$2) ?? 0) * 1000).round()))),
      ]);
    } on Object {
      return const [];
    }
  }

  /// The episode ended: it counts as watched, and the show page shows the
  /// next one (spec §6, A9).
  Future<void> _finish() async {
    if (_closing) return;
    _closing = true;
    final len = _player?.state.duration ?? Duration.zero;
    final item = _item;
    if (item != null && len > Duration.zero) {
      await _store.savePosition(item.video,
          positionMs: len.inMilliseconds,
          durationMs: len.inMilliseconds,
          ended: true);
    }
    if (mounted) _leave();
  }

  void _leave() {
    unawaited(WindowFrame.setFullscreen(false));
    WindowFrame.immersive.value = false;
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(widget.item.backTo);
    }
  }

  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    await _saver.flush();
    if (mounted) _leave();
  }

  Future<void> _seekBy(int seconds) async {
    final p = _player;
    if (p == null) return;
    var to = p.state.position + Duration(seconds: seconds);
    if (to < Duration.zero) to = Duration.zero;
    if (p.state.duration > Duration.zero && to > p.state.duration) {
      to = p.state.duration;
    }
    await p.seek(to);
    // Saved once the keys stop (a held arrow repeats), not on every one.
    _seekSave?.cancel();
    _seekSave = Timer(const Duration(seconds: 1), () {
      if (!_closing) unawaited(_saver.flush());
    });
  }

  Future<void> _chooseSubtitle(mk.SubtitleTrack t) async {
    await _player?.setSubtitleTrack(t);
    _menuChanged();
    // For an opening, this video only: the episodes keep their choice.
    final item = _item;
    if (item == null) return;
    final c = t.id == 'no'
        ? const TrackChoice(off: true)
        : TrackChoice(language: t.language, title: t.title);
    await ref.read(repoProvider).setPref(item.subtitlePref, c.encode());
  }

  Future<void> _chooseAudio(mk.AudioTrack t) async {
    await _player?.setAudioTrack(t);
    _menuChanged();
    final item = _item;
    if (item == null) return;
    await ref.read(repoProvider).setPref(item.audioPref,
        TrackChoice(language: t.language, title: t.title).encode());
  }

  bool get _full => WindowFrame.fullscreen.value;

  Future<void> _toggleFullscreen() => WindowFrame.setFullscreen(!_full);

  /// Esc closes the menu first, then leaves full screen, then the player.
  void _escape() {
    if (_menu.isOpen) {
      _menu.close();
    } else if (_full) {
      unawaited(WindowFrame.setFullscreen(false));
    } else {
      unawaited(_close());
    }
  }

  /// A right click opens the settings menu where you clicked; a
  /// double-click toggles full screen. A [Listener] sees the clicks without
  /// taking them from the controls.
  DateTime? _lastDown;
  void _onPointerDown(PointerDownEvent e) {
    if (e.buttons == kSecondaryMouseButton) {
      _menuHost.currentState?.openAt(e.localPosition);
      return;
    }
    // A mouse only: a finger reports the same button, and on the iPhone a
    // double tap already seeks 10 s.
    if (e.kind != PointerDeviceKind.mouse ||
        e.buttons != kPrimaryMouseButton) {
      return;
    }
    final now = DateTime.now();
    final last = _lastDown;
    if (last != null && now.difference(last) < kDoubleTapTimeout) {
      _lastDown = null;
      unawaited(_toggleFullscreen());
    } else {
      _lastDown = now;
    }
  }

  @override
  void dispose() {
    _timing?.cancel();
    _osdTimer?.cancel();
    _seekSave?.cancel();
    _flash.dispose();
    final bridge = SecondScreenBridge.current;
    if (bridge != null && identical(bridge.episode, this)) bridge.episode = null;
    unawaited(_remoteChanges.close());
    _title.dispose();
    _label.dispose();
    _menuTick.dispose();
    _firstItemFocus.dispose();
    _pageFocus.dispose();
    WindowFrame.fullscreen.removeListener(_fullscreenChanged);
    _router?.routerDelegate.removeListener(_routeChanged);
    if (!_keepFullscreen) {
      unawaited(WindowFrame.setFullscreen(false));
      // Not while the tree is being torn down: the shell rebuilds on it.
      scheduleMicrotask(() => WindowFrame.immersive.value = false);
    }
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    final p = _player;
    // A key or a menu still answering finds no player, not a freed one.
    _player = null;
    if (p != null) {
      unawaited(_saver.flush().whenComplete(p.dispose));
    }
    super.dispose();
  }

  // ---- Settings: what the menus change -------------------------------

  void _osd(String text) {
    // Called after awaits (volume, screenshot): the page may be gone.
    if (!mounted) return;
    _osdTimer?.cancel();
    _flash.value = text;
    _osdTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) _flash.value = null;
    });
  }

  mk.NativePlayer? get _native {
    final n = _player?.platform;
    return n is mk.NativePlayer ? n : null;
  }

  static String _trackLabel(String? title, String? language, String id) {
    final parts = [
      if (title != null && title.isNotEmpty) title,
      if (language != null && language.isNotEmpty) language,
    ];
    return parts.isEmpty ? 'Track $id' : parts.join(' · ');
  }

  static bool _real(String id) => id != 'auto' && id != 'no';

  static String _seconds(double s) =>
      s == 0 ? '0 s' : '${s > 0 ? '+' : '−'}${s.abs().toStringAsFixed(1)} s';

  Future<void> _setLook(SubtitleLook look) async {
    setState(() {
      _look = look;
      _subtitles = look.configuration();
    });
    _menuChanged();
    await ref.read(repoProvider).setPref(subtitleLookKey, look.encode());
  }

  Future<void> _setSubDelay(double s) async {
    final v = (s * 10).round() / 10;
    _subDelay = v;
    _menuChanged();
    _osd('Subtitle delay ${_seconds(v)}');
    await _native?.setProperty('sub-delay', v.toStringAsFixed(2));
  }

  Future<void> _setAudioDelay(double s) async {
    final v = (s * 10).round() / 10;
    _audioDelay = v;
    _menuChanged();
    _osd('Audio delay ${_seconds(v)}');
    await _native?.setProperty('audio-delay', v.toStringAsFixed(2));
  }

  static const _speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

  Future<void> _setSpeed(double r) async {
    _osd('Speed ${_speedLabel(r)}');
    await _player?.setRate(r);
    if (mounted) _menuChanged();
  }

  static String _speedLabel(double r) =>
      r == 1 ? 'normal' : '${r.toString().replaceAll(RegExp(r'\.0$'), '')}×';

  Future<void> _stepSpeed(int by) async {
    final now = _player?.state.rate ?? 1;
    var i = _speeds.indexWhere((s) => s >= now - 0.01);
    if (i < 0) i = _speeds.length - 1;
    await _setSpeed(_speeds[(i + by).clamp(0, _speeds.length - 1)]);
  }

  Future<void> _volumeBy(double by) async {
    final p = _player;
    if (p == null) return;
    final v = (p.state.volume + by).clamp(0.0, 100.0);
    await p.setVolume(v);
    _osd('Volume ${v.round()} %');
  }

  double _unmuted = 100;
  Future<void> _toggleMute() async {
    final p = _player;
    if (p == null) return;
    if (p.state.volume > 0) {
      _unmuted = p.state.volume;
      await p.setVolume(0);
      _osd('Muted');
    } else {
      await p.setVolume(_unmuted);
      _osd('Volume ${_unmuted.round()} %');
    }
  }

  void _cycleSubtitle() {
    final p = _player;
    if (p == null) return;
    final list = [
      mk.SubtitleTrack.no(),
      for (final x in p.state.tracks.subtitle)
        if (_real(x.id)) x,
    ];
    final i = list.indexWhere((x) => x.id == p.state.track.subtitle.id);
    final next = list[(i + 1) % list.length];
    unawaited(_chooseSubtitle(next));
    _osd(next.id == 'no'
        ? 'Subtitles off'
        : 'Subtitles: ${_trackLabel(next.title, next.language, next.id)}');
  }

  void _cycleAudio() {
    final p = _player;
    if (p == null) return;
    final list = [
      for (final x in p.state.tracks.audio)
        if (_real(x.id)) x,
    ];
    if (list.isEmpty) return;
    final i = list.indexWhere((x) => x.id == p.state.track.audio.id);
    final next = list[(i + 1) % list.length];
    unawaited(_chooseAudio(next));
    _osd('Audio: ${_trackLabel(next.title, next.language, next.id)}');
  }

  void _setFit(BoxFit fit, String label) {
    setState(() => _fit = fit);
    _menuChanged();
    _osd('Picture: $label');
  }

  Future<void> _frameStep({bool back = false}) async {
    final p = _player;
    if (p == null) return;
    if (p.state.playing) await p.pause();
    await _native?.command([back ? 'frame-back-step' : 'frame-step']);
  }

  /// Saves the frame to Pictures\SnyBy.
  Future<void> _screenshot(String title) async {
    final p = _player;
    if (p == null) return;
    try {
      final bytes = await p.screenshot(format: 'image/png');
      if (bytes == null) throw StateError('no picture');
      final dir = Directory(DeviceKind.isPhone
          ? paths.join(
              ref.read(servicesProvider).paths.libraryRoot, 'Screenshots')
          : paths.join(
              Platform.environment['USERPROFILE'] ?? '', 'Pictures', 'SnyBy'));
      await dir.create(recursive: true);
      final at = p.state.position;
      final name = '${title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '')} '
              '${_item?.shortLabel ?? _label.value.split(' ').first} '
              '${at.inMinutes}m${(at.inSeconds % 60).toString().padLeft(2, '0')}s'
          .trim();
      var file = File(paths.join(dir.path, '$name.png'));
      for (var n = 2; file.existsSync(); n++) {
        file = File(paths.join(dir.path, '$name ($n).png'));
      }
      await file.writeAsBytes(bytes);
      _osd(DeviceKind.isApple
          ? 'Screenshot saved in Files › SnyBy › Screenshots'
          : DeviceKind.isAndroid
          ? 'Screenshot saved in SnyBy › Screenshots'
          : 'Screenshot saved to Pictures\\SnyBy');
    } on Object {
      _osd('The screenshot couldn’t be saved');
    }
  }

  Future<void> _nextEpisode() async {
    final next = _item?.next;
    if (!_hasNext || _closing || next == null) return;
    _closing = true;
    _keepFullscreen = true;
    await _saver.flush();
    if (mounted) {
      context.pushReplacement(next.route);
    }
  }

  // ---- The second screen (the AYN Thor's bottom screen, 0.9) ----------

  final _remoteChanges = StreamController<void>.broadcast();

  void _remoteChanged() {
    if (!_remoteChanges.isClosed) _remoteChanges.add(null);
  }

  @override
  Stream<void> get remoteChanges => _remoteChanges.stream;

  @override
  RemoteState get remoteState {
    final s = _player?.state;
    return RemoteState(
      mode: RemoteMode.episode,
      title: _label.value,
      subtitle: _title.value,
      coverPath: _coverUrl,
      position: s?.position ?? Duration.zero,
      duration: s?.duration ?? Duration.zero,
      playing: s?.playing ?? false,
      audio: [
        if (s != null)
          for (final t in s.tracks.audio)
            if (_real(t.id))
              RemoteOption(t.id, _trackLabel(t.title, t.language, t.id),
                  selected: s.track.audio.id == t.id),
      ],
      subtitles: [
        RemoteOption('no', 'Off', selected: s?.track.subtitle.id == 'no'),
        if (s != null)
          for (final t in s.tracks.subtitle)
            if (_real(t.id))
              RemoteOption(t.id, _trackLabel(t.title, t.language, t.id),
                  selected: s.track.subtitle.id == t.id),
      ],
      hasNext: _hasNext,
    );
  }

  @override
  Future<void> remoteCommand(RemoteCommand c) async {
    final p = _player;
    if (p == null || _closing) return;
    switch (c.action) {
      case RemoteAction.playPause:
        await p.playOrPause();
      case RemoteAction.seek:
        final ms = c.value;
        if (ms != null) await p.seek(Duration(milliseconds: ms.toInt()));
      case RemoteAction.seekBy:
        await _seekBy(c.value?.toInt() ?? 0);
      case RemoteAction.audio:
        final t =
            p.state.tracks.audio.where((x) => x.id == c.option).firstOrNull;
        if (t != null) await _chooseAudio(t);
      case RemoteAction.subtitle:
        final t = c.option == 'no'
            ? mk.SubtitleTrack.no()
            : p.state.tracks.subtitle
                .where((x) => x.id == c.option)
                .firstOrNull;
        if (t != null) await _chooseSubtitle(t);
      case RemoteAction.nextEpisode:
        await _nextEpisode();
      case RemoteAction.previous:
      case RemoteAction.next:
      case RemoteAction.jump:
      case RemoteAction.volume:
      case RemoteAction.shuffle:
      case RemoteAction.repeat:
        return; // music only
    }
  }

  // ---- The page --------------------------------------------------------

  Map<ShortcutActivator, VoidCallback> _keys() => {
        const SingleActivator(LogicalKeyboardKey.space): () =>
            unawaited(_player?.playOrPause()),
        const SingleActivator(LogicalKeyboardKey.keyK): () =>
            unawaited(_player?.playOrPause()),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            unawaited(_seekBy(-10)),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            unawaited(_seekBy(10)),
        const SingleActivator(LogicalKeyboardKey.arrowLeft, shift: true): () =>
            unawaited(_seekBy(-3)),
        const SingleActivator(LogicalKeyboardKey.arrowRight, shift: true):
            () => unawaited(_seekBy(3)),
        const SingleActivator(LogicalKeyboardKey.arrowLeft, control: true):
            () => unawaited(_seekBy(-60)),
        const SingleActivator(LogicalKeyboardKey.arrowRight, control: true):
            () => unawaited(_seekBy(60)),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
            unawaited(_volumeBy(5)),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
            unawaited(_volumeBy(-5)),
        const SingleActivator(LogicalKeyboardKey.keyM): () =>
            unawaited(_toggleMute()),
        const SingleActivator(LogicalKeyboardKey.keyF): () =>
            unawaited(_toggleFullscreen()),
        const SingleActivator(LogicalKeyboardKey.escape): _escape,
        const SingleActivator(LogicalKeyboardKey.keyV): _cycleSubtitle,
        const SingleActivator(LogicalKeyboardKey.keyB): _cycleAudio,
        const SingleActivator(LogicalKeyboardKey.keyG): () =>
            unawaited(_setSubDelay(_subDelay - 0.1)),
        const SingleActivator(LogicalKeyboardKey.keyH): () =>
            unawaited(_setSubDelay(_subDelay + 0.1)),
        const SingleActivator(LogicalKeyboardKey.keyN): () =>
            unawaited(_nextEpisode()),
        const SingleActivator(LogicalKeyboardKey.keyS): () =>
            unawaited(_screenshot(_title.value)),
        const CharacterActivator('['): () => unawaited(_stepSpeed(-1)),
        const CharacterActivator(']'): () => unawaited(_stepSpeed(1)),
        const CharacterActivator('='): () => unawaited(_setSpeed(1)),
        const CharacterActivator('.'): () => unawaited(_frameStep()),
        const CharacterActivator(','): () => unawaited(_frameStep(back: true)),
        const CharacterActivator('?'): () => setState(() => _help = !_help),
        // A handheld's buttons (the AYN Thor, 0.9) and game controllers.
        const SingleActivator(LogicalKeyboardKey.gameButtonA): () =>
            unawaited(_player?.playOrPause()),
        const SingleActivator(LogicalKeyboardKey.gameButtonX): () =>
            unawaited(_player?.playOrPause()),
        const SingleActivator(LogicalKeyboardKey.gameButtonB): _escape,
        const SingleActivator(LogicalKeyboardKey.gameButtonLeft1): () =>
            unawaited(_seekBy(-10)),
        const SingleActivator(LogicalKeyboardKey.gameButtonRight1): () =>
            unawaited(_seekBy(10)),
        const SingleActivator(LogicalKeyboardKey.gameButtonY): _cycleSubtitle,
        const SingleActivator(LogicalKeyboardKey.gameButtonSelect): _cycleAudio,
        const SingleActivator(LogicalKeyboardKey.gameButtonStart): () =>
            unawaited(_nextEpisode()),
      };

  /// Mouse or finger down over the video: seek bar drags seek fast.
  void _pointerDown(PointerDownEvent e) {
    if (e.buttons != kSecondaryMouseButton && _pointers.add(e.pointer) &&
        _pointers.length == 1) {
      _player?.seeker.pointerDown();
    }
    _onPointerDown(e);
  }

  void _pointerUp(PointerEvent e) {
    if (_pointers.remove(e.pointer) && _pointers.isEmpty) {
      _player?.seeker.pointerUp();
    }
  }

  /// Rebuilt only when the video, the picture fit, the subtitle look or
  /// the help change: tracks, play/pause, speed, delays and full screen
  /// rebuild just the menu ([_menuTick]), the note just itself.
  @override
  Widget build(BuildContext context) {
    final video = _video;
    final desktop = _desktopControls;
    // The iPhone's controls keep clear of the notch, the rounded corners
    // and the home bar: media_kit only does it in its own full screen,
    // which SnyBy doesn't use. Built again only when the safe area changes
    // (a rotation), so the controls aren't rebuilt for nothing.
    final safe = MediaQuery.paddingOf(context);
    if (_phoneControls != null && safe != _phoneSafe) {
      _phoneSafe = safe;
      _phoneControls = _touchControls(safe);
    }
    final phone = _phoneControls;
    return Theme(
      data: _pageTheme,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: _error != null
            ? _Message(_error!, onBack: _leave)
            : video == null || desktop == null || phone == null
                ? const Center(child: CircularProgressIndicator())
                : CallbackShortcuts(
                    bindings: _keys(),
                    child: Focus(
                      focusNode: _pageFocus,
                      autofocus: true,
                      child: Stack(children: [
                        Positioned.fill(
                          child: PlayerMenuHost(
                            key: _menuHost,
                            controller: _menu,
                            style: _menuStyle,
                            firstItemFocus: _firstItemFocus,
                            onClose: () {
                              if (!_closing) _pageFocus.requestFocus();
                            },
                            refresh: _menuTick,
                            menuBuilder: (_) => _menuItems(),
                            child: Listener(
                              onPointerDown: _pointerDown,
                              onPointerUp: _pointerUp,
                              onPointerCancel: _pointerUp,
                              child: MaterialVideoControlsTheme(
                                normal: phone,
                                fullscreen: phone,
                                child: MaterialDesktopVideoControlsTheme(
                                  normal: desktop,
                                  fullscreen: desktop,
                                  child: Video(
                                    controller: video,
                                    fit: _fit,
                                    // The iPhone gets touch controls.
                                    controls: DeviceKind.isPhone
                                        ? MaterialVideoControls
                                        : MaterialDesktopVideoControls,
                                    subtitleViewConfiguration: _subtitles,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          top: 72,
                          left: 0,
                          right: 0,
                          child: IgnorePointer(
                            child: ValueListenableBuilder(
                              valueListenable: _flash,
                              builder: (context, flash, _) => flash == null
                                  ? const SizedBox.shrink()
                                  : Center(child: _Osd(flash)),
                            ),
                          ),
                        ),
                        if (_help)
                          Positioned.fill(
                            child: _KeysHelp(
                                onClose: () => setState(() => _help = false)),
                          ),
                      ]),
                    ),
                  ),
      ),
    );
  }

  static const _menuStyle = MenuStyle(
    backgroundColor: WidgetStatePropertyAll(Color(0xF51C1B22)),
    padding: WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 6)),
    shape: WidgetStatePropertyAll(RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(10)),
        side: BorderSide(color: Color(0x24FFFFFF)))),
  );

  static const _hint = TextStyle(color: Color(0xFFB9B4C6), fontSize: 13);

  /// One menu, for the settings button and the right click (VLC-like); see
  /// [PlayerMenuHost].
  List<Widget> _menuItems() {
    final p = _player;
    if (p == null) return const [];
    final on = p.state.track;
    final tracks = p.state.tracks;

    Widget pick(bool checked, String label, VoidCallback onPressed,
            {TextStyle? style}) =>
        MenuItemButton(
          leadingIcon: Icon(checked ? Icons.check : null, size: 18),
          onPressed: onPressed,
          child: Text(label, style: style),
        );

    Widget keep(String label, VoidCallback onPressed, {String? hint}) =>
        MenuItemButton(
          closeOnActivate: false,
          leadingIcon: const Icon(null, size: 18),
          trailingIcon: hint == null ? null : Text(hint, style: _hint),
          onPressed: onPressed,
          child: Text(label),
        );

    Widget sub(IconData? icon, String label, String? value,
            List<Widget> children) =>
        SubmenuButton(
          style: const ButtonStyle(
              minimumSize: WidgetStatePropertyAll(Size(220, 40))),
          leadingIcon: Icon(icon, size: 18),
          trailingIcon: value == null ? null : Text(value, style: _hint),
          menuChildren: children,
          child: Text(label),
        );

    final audio = [
      for (final x in tracks.audio)
        if (_real(x.id)) x
    ];
    final subs = [
      for (final x in tracks.subtitle)
        if (_real(x.id)) x
    ];
    final audioNow = audio.where((x) => x.id == on.audio.id).firstOrNull;
    final subNow = subs.where((x) => x.id == on.subtitle.id).firstOrNull;
    final rate = p.state.rate;

    return [
      MenuItemButton(
        focusNode: _firstItemFocus,
        leadingIcon:
            Icon(p.state.playing ? Icons.pause : Icons.play_arrow, size: 18),
        shortcut: const SingleActivator(LogicalKeyboardKey.space),
        onPressed: () => unawaited(p.playOrPause()),
        child: Text(p.state.playing ? 'Pause' : 'Play'),
      ),
      const Divider(height: 8),
      sub(
          Icons.audiotrack_outlined,
          'Audio',
          audioNow == null
              ? null
              : _trackLabel(null, audioNow.language, audioNow.id),
          [
            if (audio.isEmpty)
              const MenuItemButton(child: Text('No audio track')),
            for (final x in audio)
              pick(x.id == on.audio.id, _trackLabel(x.title, x.language, x.id),
                  () => unawaited(_chooseAudio(x))),
          ]),
      sub(
          Icons.closed_caption_outlined,
          'Subtitles',
          subNow == null
              ? 'Off'
              : _trackLabel(null, subNow.language, subNow.id),
          [
            pick(subNow == null, 'Off',
                () => unawaited(_chooseSubtitle(mk.SubtitleTrack.no()))),
            if (subs.isNotEmpty) const Divider(height: 8),
            for (final x in subs)
              pick(x.id == on.subtitle.id, _trackLabel(x.title, x.language, x.id),
                  () => unawaited(_chooseSubtitle(x))),
          ]),
      sub(Icons.tune, 'Options', null, [
        sub(Icons.closed_caption_outlined, 'Subtitles', null, [
          sub(Icons.format_paint_outlined, 'Style', _look.style.label, [
            for (final s in SubtitleStyle.values)
              pick(_look.style == s, s.label,
                  () => unawaited(_setLook(_look.copyWith(style: s)))),
          ]),
          sub(Icons.font_download_outlined, 'Font', _look.font, [
            for (final f in SubtitleLook.fonts)
              pick(_look.font == f, f,
                  () => unawaited(_setLook(_look.copyWith(font: f))),
                  style: TextStyle(fontFamily: f)),
          ]),
          sub(Icons.format_size, 'Size',
              SubtitleLook.nameOf(SubtitleLook.sizes, _look.size), [
            for (final (v, name) in SubtitleLook.sizes)
              pick(_look.size == v, name,
                  () => unawaited(_setLook(_look.copyWith(size: v)))),
          ]),
          sub(Icons.vertical_align_bottom, 'Position',
              SubtitleLook.nameOf(SubtitleLook.lifts, _look.lift), [
            for (final (v, name) in SubtitleLook.lifts)
              pick(_look.lift == v, name,
                  () => unawaited(_setLook(_look.copyWith(lift: v)))),
          ]),
          const Divider(height: 8),
          keep('Delay earlier', () => unawaited(_setSubDelay(_subDelay - 0.1)),
              hint: '${_seconds(_subDelay)} · G'),
          keep('Delay later', () => unawaited(_setSubDelay(_subDelay + 0.1)),
              hint: 'H'),
          if (_subDelay != 0)
            keep('Reset delay', () => unawaited(_setSubDelay(0))),
        ]),
        sub(Icons.audiotrack_outlined, 'Audio', null, [
          keep('Delay earlier',
              () => unawaited(_setAudioDelay(_audioDelay - 0.1)),
              hint: _seconds(_audioDelay)),
          keep('Delay later',
              () => unawaited(_setAudioDelay(_audioDelay + 0.1))),
          if (_audioDelay != 0)
            keep('Reset delay', () => unawaited(_setAudioDelay(0))),
        ]),
      ]),
      sub(Icons.speed, 'Speed', _speedLabel(rate), [
        for (final r in _speeds)
          pick((rate - r).abs() < 0.01, _speedLabel(r),
              () => unawaited(_setSpeed(r))),
      ]),
      sub(Icons.aspect_ratio, 'Picture', null, [
        pick(_fit == BoxFit.contain, 'Fit',
            () => _setFit(BoxFit.contain, 'fit')),
        pick(_fit == BoxFit.cover, 'Fill (crop)',
            () => _setFit(BoxFit.cover, 'fill')),
        pick(_fit == BoxFit.fill, 'Stretch',
            () => _setFit(BoxFit.fill, 'stretch')),
      ]),
      const Divider(height: 8),
      MenuItemButton(
        leadingIcon: const Icon(Icons.photo_camera_outlined, size: 18),
        shortcut: const SingleActivator(LogicalKeyboardKey.keyS),
        onPressed: () => unawaited(_screenshot(_title.value)),
        child: const Text('Screenshot'),
      ),
      if (_hasNext)
        MenuItemButton(
          leadingIcon: const Icon(Icons.skip_next_outlined, size: 18),
          shortcut: const SingleActivator(LogicalKeyboardKey.keyN),
          onPressed: () => unawaited(_nextEpisode()),
          child: Text(_item?.next?.label ?? ''),
        ),
      MenuItemButton(
        leadingIcon:
            Icon(_full ? Icons.fullscreen_exit : Icons.fullscreen, size: 18),
        shortcut: const SingleActivator(LogicalKeyboardKey.keyF),
        onPressed: () => unawaited(_toggleFullscreen()),
        child: Text(_full ? 'Leave full screen' : 'Full screen'),
      ),
      MenuItemButton(
        leadingIcon: const Icon(Icons.keyboard_outlined, size: 18),
        shortcut: const CharacterActivator('?'),
        onPressed: () => setState(() => _help = true),
        child: const Text('Keyboard shortcuts'),
      ),
    ];
  }

  /// The iPhone's controls: the same title, settings menu and full
  /// screen, sized for fingers.
  MaterialVideoControlsThemeData _touchControls(
          [EdgeInsets safe = EdgeInsets.zero]) =>
      MaterialVideoControlsThemeData(
        // Above the home bar, with a little room under the buttons even
        // where there is none (an iPhone with a Home button).
        padding: EdgeInsets.fromLTRB(
            safe.left, safe.top, safe.right, safe.bottom + 12),
        seekBarMargin: const EdgeInsets.symmetric(horizontal: 16),
        seekBarHeight: 4,
        seekBarThumbColor: Colors.white,
        seekBarPositionColor: Inks.blue,
        seekBarColor: const Color(0x40FFFFFF),
        seekBarBufferColor: const Color(0x66FFFFFF),
        seekBarThumbSize: 14,
        buttonBarHeight: 56,
        buttonBarButtonSize: 26,
        buttonBarButtonColor: Colors.white,
        seekOnDoubleTap: true,
        shiftSubtitlesOnControlsVisibilityChange: true,
        topButtonBarMargin: const EdgeInsets.symmetric(horizontal: 8),
        bottomButtonBarMargin: const EdgeInsets.symmetric(horizontal: 8),
        topButtonBar: [
          MaterialCustomButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () => unawaited(_close()),
          ),
          const SizedBox(width: 4),
          Flexible(
            child: ListenableBuilder(
              listenable: Listenable.merge([_title, _label]),
              builder: (context, _) => Text(
                '${_title.value} · ${_label.value}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
        bottomButtonBar: [
          const MaterialPositionIndicator(
            style: TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontFeatures: [FontFeature.tabularFigures()]),
          ),
          const Spacer(),
          if (_hasNext)
            MaterialCustomButton(
              icon: const Icon(Icons.skip_next),
              onPressed: () => unawaited(_nextEpisode()),
            ),
          PlayerMenuButton(
            builder: (context, onPressed) => MaterialCustomButton(
              icon: const Icon(Icons.settings_outlined),
              onPressed: onPressed,
            ),
          ),
          ValueListenableBuilder(
            valueListenable: WindowFrame.fullscreen,
            builder: (context, full, child) => MaterialCustomButton(
              icon: Icon(full ? Icons.fullscreen_exit : Icons.fullscreen),
              onPressed: () => unawaited(_toggleFullscreen()),
            ),
          ),
        ],
      );

  MaterialDesktopVideoControlsThemeData _controls() =>
      MaterialDesktopVideoControlsThemeData(
        seekBarThumbColor: Colors.white,
        seekBarPositionColor: Inks.blue,
        seekBarColor: const Color(0x40FFFFFF),
        seekBarBufferColor: const Color(0x66FFFFFF),
        seekBarHeight: 4,
        seekBarHoverHeight: 7,
        seekBarThumbSize: 14,
        buttonBarHeight: 60,
        buttonBarButtonSize: 26,
        buttonBarButtonColor: Colors.white,
        topButtonBarMargin: const EdgeInsets.symmetric(horizontal: 16),
        bottomButtonBarMargin: const EdgeInsets.symmetric(horizontal: 16),
        shiftSubtitlesOnControlsVisibilityChange: true,
        // Full screen is the window's own (see [WindowFrame.setFullscreen]),
        // so this page, its keys and its menu stay on screen.
        toggleFullscreenOnDoublePress: false,
        // Our own keys are above (? lists them).
        keyboardShortcuts: const {},
        topButtonBar: [
          MaterialDesktopCustomButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () => unawaited(_close()),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: ListenableBuilder(
              listenable: Listenable.merge([_title, _label]),
              builder: (context, _) => Text.rich(
                TextSpan(children: [
                  TextSpan(
                      text: _title.value,
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  TextSpan(
                      text: '   ${_label.value}',
                      style: const TextStyle(color: Color(0xFFC9C5D3))),
                ]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 16),
              ),
            ),
          ),
        ],
        bottomButtonBar: [
          const MaterialDesktopPlayOrPauseButton(),
          MaterialDesktopCustomButton(
            icon: const Icon(Icons.replay_10),
            onPressed: () => unawaited(_seekBy(-10)),
          ),
          MaterialDesktopCustomButton(
            icon: const Icon(Icons.forward_10),
            onPressed: () => unawaited(_seekBy(10)),
          ),
          const MaterialDesktopVolumeButton(),
          const SizedBox(width: 4),
          const MaterialDesktopPositionIndicator(
            style: TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontFeatures: [FontFeature.tabularFigures()]),
          ),
          const Spacer(),
          if (_hasNext)
            MaterialDesktopCustomButton(
              icon: const Icon(Icons.skip_next),
              onPressed: () => unawaited(_nextEpisode()),
            ),
          PlayerMenuButton(
            builder: (context, onPressed) => MaterialDesktopCustomButton(
              icon: const Icon(Icons.settings_outlined),
              onPressed: onPressed,
            ),
          ),
          ValueListenableBuilder(
            valueListenable: WindowFrame.fullscreen,
            builder: (context, full, child) => MaterialDesktopCustomButton(
              icon: Icon(full ? Icons.fullscreen_exit : Icons.fullscreen),
              onPressed: () => unawaited(_toggleFullscreen()),
            ),
          ),
        ],
      );
}

/// A short note over the video: volume, speed, delay…
class _Osd extends StatelessWidget {
  const _Osd(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xD9101014),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          child: Text(text,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w500)),
        ),
      );
}

/// The player's keys, shown with ?.
const playerKeys = <(String, String)>[
  ('Space  ·  K', 'Play or pause'),
  ('←  →', 'Back or forward 10 s'),
  ('Shift + ←  →', '3 s'),
  ('Ctrl + ←  →', '1 min'),
  ('↑  ↓', 'Volume'),
  ('M', 'Mute'),
  ('F  ·  Double-click', 'Full screen, or leave it'),
  ('Esc', 'Leave full screen, then the player'),
  ('V', 'Next subtitles'),
  ('B', 'Next audio track'),
  ('G  ·  H', 'Subtitles earlier or later'),
  ('[  ]  ·  =', 'Slower, faster, normal speed'),
  ('N', 'Next episode'),
  ('S', 'Screenshot'),
  (',  .', 'Frame by frame'),
  ('Right click  ·  ⚙', 'All the settings'),
];

class _KeysHelp extends StatelessWidget {
  const _KeysHelp({required this.onClose});
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onClose,
        child: ColoredBox(
          color: const Color(0x99000000),
          child: Center(
            child: Container(
              width: 440,
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
              decoration: BoxDecoration(
                color: const Color(0xF51C1B22),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0x24FFFFFF)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Keyboard shortcuts',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 12),
                  for (final (keys, what) in playerKeys)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(children: [
                        SizedBox(
                          width: 140,
                          child: Text(keys,
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600)),
                        ),
                        Expanded(
                          child: Text(what,
                              style: const TextStyle(
                                  color: Color(0xFFC9C5D3), fontSize: 14)),
                        ),
                      ]),
                    ),
                  const SizedBox(height: 8),
                  const Text('Press ? or click to close',
                      style: TextStyle(color: Color(0xFF9A96A6), fontSize: 12)),
                ],
              ),
            ),
          ),
        ),
      );
}

class _Message extends StatelessWidget {
  const _Message(this.text, {required this.onBack});
  final String text;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(text,
              style: const TextStyle(color: Colors.white, fontSize: 16)),
          const SizedBox(height: 16),
          OutlinedButton(onPressed: onBack, child: const Text('Back')),
        ]),
      );
}
