import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart'
    show PointerDownEvent, kDoubleTapTimeout, kPrimaryMouseButton;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart';

import '../../anime/anime_providers.dart';
import '../../anime/episode_playback.dart';
import '../../app/theme.dart';
import '../../data/repo/anime_repository.dart';
import '../../providers.dart';
import '../window_frame.dart';

/// Device prefs keeping your track choices per show.
String subPrefKey(int mediaId) => 'anime_sub_$mediaId';
String audioPrefKey(int mediaId) => 'anime_audio_$mediaId';

/// Plays one episode full window (plan 0.7.1, Task 4; spec §6): English
/// subtitles and Japanese audio first, skip the opening and ending, where
/// you are saved, and back to the show page at the end.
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
  List<Chapter> _chapters = const [];
  SkipOffer? _skip;
  String? _error;
  bool _tracksPicked = false;
  bool _closing = false;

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
    unawaited(_openSafely());
  }

  /// Opens the episode; any failure shows a message, never an endless
  /// spinner.
  Future<void> _openSafely() async {
    try {
      await _open();
    } on Object catch (e) {
      final p = _player;
      _player = null;
      if (p != null) unawaited(p.dispose());
      if (mounted) {
        setState(() {
          _video = null;
          _error = 'This episode couldn’t be played.\n$e';
        });
      }
    }
  }

  Future<void> _open() async {
    if (!Platform.isWindows) {
      setState(() => _error = 'Episodes play on your PC for now.');
      return;
    }
    final eps = ref.read(episodeRepoProvider);
    final file = await eps.fileHere(_id, widget.episode);
    if (!mounted) return;
    if (file == null || !File(file.path).existsSync()) {
      setState(() => _error = 'This episode isn’t on this PC any more.');
      return;
    }
    // Starting an episode pauses the music (spec §6).
    final music = ref.read(playerProvider);
    if (music.state.playing) unawaited(music.pause());

    final last = await eps.position(_id, widget.episode);
    final repo = ref.read(repoProvider);
    final subChoice = TrackChoice.decode(await repo.pref(subPrefKey(_id)));
    final audioChoice = TrackChoice.decode(await repo.pref(audioPrefKey(_id)));
    if (!mounted) return;
    final player = mk.Player();
    _player = player;
    final video = VideoController(player);
    setState(() => _video = video);

    _subs
      ..add(player.stream.tracks.listen((t) {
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
        final s = skipAt(_chapters, p, len);
        if (s?.kind != _skip?.kind || s?.to != _skip?.to) {
          setState(() => _skip = s);
        }
      }))
      ..add(player.stream.playing.listen((playing) {
        if (!playing) unawaited(_saver.flush());
      }))
      ..add(player.stream.completed.listen((done) {
        if (done) unawaited(_finish());
      }));

    await player.open(mk.Media(file.path), play: false);
    // Wait for the length, then go back to where you stopped.
    final len = player.state.duration > Duration.zero
        ? player.state.duration
        : await player.stream.duration
            .firstWhere((d) => d > Duration.zero)
            .timeout(const Duration(seconds: 15), onTimeout: () => Duration.zero);
    _chapters = await _readChapters(player);
    _saver.chapters = _chapters;
    if (last != null) {
      final at = resumeAt(last.positionMs, last.durationMs);
      if (at > Duration.zero && at < len) await player.seek(at);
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
    final c = t.id == 'no'
        ? const TrackChoice(off: true)
        : TrackChoice(language: t.language, title: t.title);
    await ref.read(repoProvider).setPref(subPrefKey(_id), c.encode());
  }

  Future<void> _chooseAudio(mk.AudioTrack t) async {
    await _player?.setAudioTrack(t);
    await ref.read(repoProvider).setPref(audioPrefKey(_id),
        TrackChoice(language: t.language, title: t.title).encode());
  }

  bool get _full => WindowFrame.fullscreen.value;

  Future<void> _toggleFullscreen() => WindowFrame.setFullscreen(!_full);

  /// Esc leaves full screen first, then the player.
  void _escape() {
    if (_full) {
      unawaited(WindowFrame.setFullscreen(false));
    } else {
      unawaited(_close());
    }
  }

  /// Double-click toggles full screen. A [Listener] sees the clicks without
  /// taking them from the controls.
  DateTime? _lastDown;
  void _onPointerDown(PointerDownEvent e) {
    if (e.buttons != kPrimaryMouseButton) return;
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
    unawaited(WindowFrame.setFullscreen(false));
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    final p = _player;
    if (p != null) {
      unawaited(_saver.flush().whenComplete(p.dispose));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final show = ref.watch(animeShowProvider(_id)).value;
    final title = show?.title ?? '';
    final video = _video;
    return Scaffold(
      backgroundColor: Colors.black,
      body: _error != null
          ? _Message(_error!, onBack: _leave)
          : video == null
              ? const Center(child: CircularProgressIndicator())
              : CallbackShortcuts(
                  bindings: {
                    const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                        unawaited(_seekBy(-10)),
                    const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                        unawaited(_seekBy(10)),
                    const SingleActivator(LogicalKeyboardKey.space): () =>
                        unawaited(_player?.playOrPause()),
                    const SingleActivator(LogicalKeyboardKey.keyF): () =>
                        unawaited(_toggleFullscreen()),
                    const SingleActivator(LogicalKeyboardKey.escape): _escape,
                  },
                  child: Focus(
                    autofocus: true,
                    child: Stack(children: [
                      Positioned.fill(
                        child: Listener(
                          onPointerDown: _onPointerDown,
                          child: MaterialDesktopVideoControlsTheme(
                            normal: _controls(title),
                            fullscreen: _controls(title),
                            child: Video(controller: video),
                          ),
                        ),
                      ),
                      if (_skip != null)
                        Positioned(
                          right: 36,
                          bottom: 110,
                          child: FilledButton.tonal(
                            onPressed: () async {
                              final s = _skip;
                              if (s != null) await _player?.seek(s.to);
                            },
                            child: Text(_skip!.kind == SkipKind.opening
                                ? 'Skip opening ›'
                                : 'Skip ending ›'),
                          ),
                        ),
                    ]),
                  ),
                ),
    );
  }

  MaterialDesktopVideoControlsThemeData _controls(String title) =>
      MaterialDesktopVideoControlsThemeData(
        seekBarThumbColor: Inks.blue,
        seekBarPositionColor: Inks.blue,
        // Full screen is the window's own (see [WindowFrame.setFullscreen]),
        // so this page, its keys and the Skip button stay on screen.
        toggleFullscreenOnDoublePress: false,
        // Our own keys (←/→ 10 s, space, F, Esc) are above.
        keyboardShortcuts: const {},
        topButtonBar: [
          MaterialDesktopCustomButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () => unawaited(_close()),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              '$title · episode ${widget.episode}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 15),
            ),
          ),
        ],
        bottomButtonBar: [
          MaterialDesktopCustomButton(
            icon: const Icon(Icons.replay_10),
            onPressed: () => unawaited(_seekBy(-10)),
          ),
          const MaterialDesktopPlayOrPauseButton(),
          MaterialDesktopCustomButton(
            icon: const Icon(Icons.forward_10),
            onPressed: () => unawaited(_seekBy(10)),
          ),
          const MaterialDesktopVolumeButton(),
          const MaterialDesktopPositionIndicator(),
          const Spacer(),
          _TracksButton(
            player: _player!,
            onSubtitle: (t) => unawaited(_chooseSubtitle(t)),
            onAudio: (t) => unawaited(_chooseAudio(t)),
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

/// The subtitle and audio menu.
class _TracksButton extends StatelessWidget {
  const _TracksButton(
      {required this.player, required this.onSubtitle, required this.onAudio});

  final mk.Player player;
  final void Function(mk.SubtitleTrack) onSubtitle;
  final void Function(mk.AudioTrack) onAudio;

  static String _label(String? title, String? language, String id) {
    final parts = [
      if (title != null && title.isNotEmpty) title,
      if (language != null && language.isNotEmpty) language,
    ];
    return parts.isEmpty ? 'Track $id' : parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) => PopupMenuButton<Object>(
        tooltip: 'Subtitles and audio',
        icon: const Icon(Icons.closed_caption_outlined, color: Colors.white),
        onSelected: (v) {
          if (v is mk.SubtitleTrack) onSubtitle(v);
          if (v is mk.AudioTrack) onAudio(v);
        },
        itemBuilder: (_) {
          final s = player.state.track;
          final t = player.state.tracks;
          return [
            const PopupMenuItem<Object>(enabled: false, child: Text('Subtitles')),
            CheckedPopupMenuItem<Object>(
                value: mk.SubtitleTrack.no(),
                checked: s.subtitle.id == 'no',
                child: const Text('Off')),
            for (final x in t.subtitle)
              if (x.id != 'auto' && x.id != 'no')
                CheckedPopupMenuItem<Object>(
                    value: x,
                    checked: x.id == s.subtitle.id,
                    child: Text(_label(x.title, x.language, x.id))),
            const PopupMenuDivider(),
            const PopupMenuItem<Object>(enabled: false, child: Text('Audio')),
            for (final x in t.audio)
              if (x.id != 'auto' && x.id != 'no')
                CheckedPopupMenuItem<Object>(
                    value: x,
                    checked: x.id == s.audio.id,
                    child: Text(_label(x.title, x.language, x.id))),
          ];
        },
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
