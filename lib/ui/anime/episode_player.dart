import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart'
    show
        PointerDeviceKind,
        PointerDownEvent,
        kDoubleTapTimeout,
        kPrimaryMouseButton,
        kSecondaryMouseButton;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as paths;

import '../../anime/anime_providers.dart';
import '../../anime/episode_playback.dart';
import '../../app/theme.dart';
import '../../data/repo/anime_repository.dart';
import '../../providers.dart';
import '../window_frame.dart';
import '../../anime/episode_copy.dart';
import 'player_menu.dart';
import 'subtitle_look.dart';

/// Device prefs keeping your track choices per show.
String subPrefKey(int mediaId) => 'anime_sub_$mediaId';
String audioPrefKey(int mediaId) => 'anime_audio_$mediaId';

/// Plays one episode inside the app, next to the sidebar, or in full
/// screen over everything (0.7.8; plan 0.7.1, Task 4; spec §6): English
/// subtitles and Japanese audio first, where you are saved, and back to
/// the show page at the end.
class EpisodePlayerPage extends ConsumerStatefulWidget {
  const EpisodePlayerPage(
      {super.key, required this.mediaId, required this.episode});

  final int mediaId;
  final int episode;

  @override
  ConsumerState<EpisodePlayerPage> createState() => _EpisodePlayerPageState();
}

class _EpisodePlayerPageState extends ConsumerState<EpisodePlayerPage> {
  mk.Player? _player;
  VideoController? _video;
  late final PositionSaver _saver;
  final _subs = <StreamSubscription<Object?>>[];
  String? _error;
  bool _tracksPicked = false;
  bool _closing = false;
  bool _keepFullscreen = false;
  GoRouter? _router;

  /// Settings chosen in the menus.
  SubtitleLook _look = const SubtitleLook();
  BoxFit _fit = BoxFit.contain;
  double _subDelay = 0;
  double _audioDelay = 0;
  bool _hasNext = false;
  bool _help = false;
  String? _flash;
  Timer? _osdTimer;

  /// The settings menu: the gear and the right click open the same one.
  final _menu = MenuController();
  final _menuHost = GlobalKey<PlayerMenuHostState>();
  final _firstItemFocus = FocusNode(debugLabel: 'player menu');
  final _pageFocus = FocusNode(debugLabel: 'episode player');

  int get _id => widget.mediaId;

  @override
  void initState() {
    super.initState();
    final eps = ref.read(episodeRepoProvider);
    _saver = PositionSaver(
      save: (p, l, ended) async {
        await eps.savePosition(_id, widget.episode,
            positionMs: p.inMilliseconds,
            durationMs: l.inMilliseconds,
            ended: ended);
      },
    );
    WindowFrame.fullscreen.addListener(_fullscreenChanged);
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
    final here = r.routerDelegate.currentConfiguration.uri.path ==
        '/anime/play/$_id/${widget.episode}';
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
    if (mounted) setState(() {});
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
        _error = 'This episode couldn’t be played.\n$e';
      });
    }
  }

  Future<void> _open() async {
    if (!Platform.isWindows && !Platform.isIOS) {
      setState(() => _error = 'Episodes play on your PC and iPhone.');
      return;
    }
    final eps = ref.read(episodeRepoProvider);
    final row = await eps.fileHere(_id, widget.episode);
    final path = row == null
        ? null
        : episodeFileHere(ref.read(servicesProvider).paths.animeRoot, row);
    if (!mounted) return;
    if (path == null) {
      setState(() => _error = Platform.isIOS
          ? 'This episode isn’t on this iPhone any more.'
          : 'This episode isn’t on this PC any more.');
      return;
    }
    // Starting an episode pauses the music (spec §6).
    final music = ref.read(playerProvider);
    if (music.state.playing) unawaited(music.pause());

    final last = await eps.position(_id, widget.episode);
    final repo = ref.read(repoProvider);
    final subChoice = TrackChoice.decode(await repo.pref(subPrefKey(_id)));
    final audioChoice = TrackChoice.decode(await repo.pref(audioPrefKey(_id)));
    _look = SubtitleLook.decode(await repo.pref(subtitleLookKey));
    final next = await eps.fileHere(_id, widget.episode + 1);
    // Found the same way as this one, after a folder move too.
    _hasNext = next != null &&
        episodeFileHere(ref.read(servicesProvider).paths.animeRoot, next) !=
            null;
    if (!mounted) return;
    final player = mk.Player();
    _player = player;
    final video = VideoController(player);
    setState(() => _video = video);

    _subs
      // The menu is built in build(): it must follow the tracks mpv finds
      // and the ones it plays, or it keeps the empty lists it had at first.
      ..add(player.stream.track.listen((_) {
        if (mounted) setState(() {});
      }))
      ..add(player.stream.tracks.listen((t) {
        if (mounted) setState(() {});
        if (_tracksPicked) return;
        final subs = _subtitleInfos(t.subtitle);
        final audio = _audioInfos(t.audio);
        if (subs.isEmpty && audio.isEmpty) return;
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
      }))
      ..add(player.stream.position.listen((p) {
        final len = player.state.duration;
        _saver.onPosition(p, len);
      }))
      ..add(player.stream.playing.listen((playing) {
        if (mounted) setState(() {});
        if (!playing) unawaited(_saver.flush());
      }))
      ..add(player.stream.completed.listen((done) {
        if (done) unawaited(_finish());
      }));

    // After each wait: the page may have been closed, and dispose() has
    // freed the player then.
    await player.open(mk.Media(path), play: false);
    if (!mounted) return;
    // Wait for the length, then go back to where you stopped.
    final len = player.state.duration > Duration.zero
        ? player.state.duration
        : await player.stream.duration
            .firstWhere((d) => d > Duration.zero)
            .timeout(const Duration(seconds: 15), onTimeout: () => Duration.zero);
    if (!mounted) return;
    _saver.chapters = await _readChapters(player);
    if (!mounted) return;
    if (last != null) {
      final at = resumeAt(last.positionMs, last.durationMs);
      if (at > Duration.zero && at < len) await player.seek(at);
      if (!mounted) return;
    }
    await player.play();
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
      return [
        for (var i = 0; i < n; i++)
          Chapter(
            await native.getProperty('chapter-list/$i/title'),
            Duration(
                milliseconds: ((double.tryParse(await native
                                .getProperty('chapter-list/$i/time')) ??
                            0) *
                        1000)
                    .round()),
          )
      ];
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
    if (len > Duration.zero) {
      await ref.read(episodeRepoProvider).savePosition(_id, widget.episode,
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
      context.go('/anime/show/$_id');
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
    await _saver.flush();
  }

  Future<void> _chooseSubtitle(mk.SubtitleTrack t) async {
    await _player?.setSubtitleTrack(t);
    if (mounted) setState(() {});
    final c = t.id == 'no'
        ? const TrackChoice(off: true)
        : TrackChoice(language: t.language, title: t.title);
    await ref.read(repoProvider).setPref(subPrefKey(_id), c.encode());
  }

  Future<void> _chooseAudio(mk.AudioTrack t) async {
    await _player?.setAudioTrack(t);
    if (mounted) setState(() {});
    await ref.read(repoProvider).setPref(audioPrefKey(_id),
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
    _osdTimer?.cancel();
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
    setState(() => _flash = text);
    _osdTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _flash = null);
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
    setState(() => _look = look);
    await ref.read(repoProvider).setPref(subtitleLookKey, look.encode());
  }

  Future<void> _setSubDelay(double s) async {
    final v = (s * 10).round() / 10;
    setState(() => _subDelay = v);
    _osd('Subtitle delay ${_seconds(v)}');
    await _native?.setProperty('sub-delay', v.toStringAsFixed(2));
  }

  Future<void> _setAudioDelay(double s) async {
    final v = (s * 10).round() / 10;
    setState(() => _audioDelay = v);
    _osd('Audio delay ${_seconds(v)}');
    await _native?.setProperty('audio-delay', v.toStringAsFixed(2));
  }

  static const _speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

  Future<void> _setSpeed(double r) async {
    _osd('Speed ${_speedLabel(r)}');
    await _player?.setRate(r);
    if (mounted) setState(() {});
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
      final dir = Directory(Platform.isIOS
          ? paths.join(
              ref.read(servicesProvider).paths.libraryRoot, 'Screenshots')
          : paths.join(
              Platform.environment['USERPROFILE'] ?? '', 'Pictures', 'SnyBy'));
      await dir.create(recursive: true);
      final at = p.state.position;
      final name = '${title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '')} '
              'E${widget.episode} '
              '${at.inMinutes}m${(at.inSeconds % 60).toString().padLeft(2, '0')}s'
          .trim();
      var file = File(paths.join(dir.path, '$name.png'));
      for (var n = 2; file.existsSync(); n++) {
        file = File(paths.join(dir.path, '$name ($n).png'));
      }
      await file.writeAsBytes(bytes);
      _osd(Platform.isIOS
          ? 'Screenshot saved in Files › SnyBy › Screenshots'
          : 'Screenshot saved to Pictures\\SnyBy');
    } on Object {
      _osd('The screenshot couldn’t be saved');
    }
  }

  Future<void> _nextEpisode() async {
    if (!_hasNext || _closing) return;
    _closing = true;
    _keepFullscreen = true;
    await _saver.flush();
    if (mounted) {
      context.pushReplacement('/anime/play/$_id/${widget.episode + 1}');
    }
  }

  // ---- The page --------------------------------------------------------

  Map<ShortcutActivator, VoidCallback> _keys(String title) => {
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
            unawaited(_screenshot(title)),
        const CharacterActivator('['): () => unawaited(_stepSpeed(-1)),
        const CharacterActivator(']'): () => unawaited(_stepSpeed(1)),
        const CharacterActivator('='): () => unawaited(_setSpeed(1)),
        const CharacterActivator('.'): () => unawaited(_frameStep()),
        const CharacterActivator(','): () => unawaited(_frameStep(back: true)),
        const CharacterActivator('?'): () => setState(() => _help = !_help),
      };

  @override
  Widget build(BuildContext context) {
    final show = ref.watch(animeShowProvider(_id)).value;
    final title = show?.title ?? '';
    final video = _video;
    final theme = ThemeData(
      brightness: Brightness.dark,
      colorSchemeSeed: Inks.blue,
      fontFamily: Uv.bodyFont,
    );
    return Theme(
      data: theme,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: _error != null
            ? _Message(_error!, onBack: _leave)
            : video == null
                ? const Center(child: CircularProgressIndicator())
                : CallbackShortcuts(
                    bindings: _keys(title),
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
                            menuChildren: _menuItems(title),
                            child: Listener(
                              onPointerDown: _onPointerDown,
                              child: MaterialVideoControlsTheme(
                                normal: _touchControls(title),
                                fullscreen: _touchControls(title),
                                child: MaterialDesktopVideoControlsTheme(
                                  normal: _controls(title),
                                  fullscreen: _controls(title),
                                  child: Video(
                                    controller: video,
                                    fit: _fit,
                                    // The iPhone gets touch controls.
                                    controls: Platform.isIOS
                                        ? MaterialVideoControls
                                        : MaterialDesktopVideoControls,
                                    subtitleViewConfiguration:
                                        _look.configuration(),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (_flash != null)
                          Positioned(
                            top: 72,
                            left: 0,
                            right: 0,
                            child: IgnorePointer(
                              child: Center(child: _Osd(_flash!)),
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
  List<Widget> _menuItems(String title) {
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
        onPressed: () => unawaited(_screenshot(title)),
        child: const Text('Screenshot'),
      ),
      if (_hasNext)
        MenuItemButton(
          leadingIcon: const Icon(Icons.skip_next_outlined, size: 18),
          shortcut: const SingleActivator(LogicalKeyboardKey.keyN),
          onPressed: () => unawaited(_nextEpisode()),
          child: Text('Episode ${widget.episode + 1}'),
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
  MaterialVideoControlsThemeData _touchControls(String title) =>
      MaterialVideoControlsThemeData(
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
            child: Text(
              '$title · Episode ${widget.episode}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w600),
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

  MaterialDesktopVideoControlsThemeData _controls(String title) =>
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
            child: Text.rich(
              TextSpan(children: [
                TextSpan(
                    text: title,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                TextSpan(
                    text: '   Episode ${widget.episode}',
                    style: const TextStyle(color: Color(0xFFC9C5D3))),
              ]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 16),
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
