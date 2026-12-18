import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/theme.dart';
import 'remote_state.dart';

/// Starts the second screen's own app, in the second Flutter engine that
/// `SecondScreen.kt` shows on the AYN Thor's bottom screen (0.9). It has
/// no plugins, no database and no Riverpod: only the state the main app
/// sends, and the commands it sends back.
void runSecondScreen() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(SecondScreenApp(link: ChannelRemoteLink()));
}

/// How the second screen talks to the main app.
abstract interface class RemoteLink {
  /// Each state the main app sends.
  Stream<RemoteState> get states;

  Future<void> send(RemoteCommand c);

  /// Asks for the current state (at start).
  Future<void> ready();
}

class ChannelRemoteLink implements RemoteLink {
  ChannelRemoteLink() {
    _channel.setMethodCallHandler((call) async {
      final s = call.arguments;
      if (call.method == 'state' && s is String) {
        _states.add(RemoteState.decode(s));
      }
      return null;
    });
  }

  static const _channel = MethodChannel('snyby/second_screen/remote');
  final _states = StreamController<RemoteState>.broadcast();

  @override
  Stream<RemoteState> get states => _states.stream;

  @override
  Future<void> send(RemoteCommand c) async {
    try {
      await _channel.invokeMethod<void>('command', c.encode());
    } on PlatformException {
      // the main app is gone; the screen shows "waiting" again soon
    }
  }

  @override
  Future<void> ready() async {
    try {
      await _channel.invokeMethod<void>('ready');
    } on PlatformException {
      // asked again on the next start
    }
  }
}

class SecondScreenApp extends StatelessWidget {
  const SecondScreenApp({super.key, required this.link});

  final RemoteLink link;

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          brightness: Brightness.dark,
          scaffoldBackgroundColor: Colors.black,
          fontFamily: Uv.bodyFont,
          colorScheme: const ColorScheme.dark(
              primary: Uv.pink, surface: Colors.black, onSurface: Uv.text),
        ),
        home: RemoteScreen(link: link),
      );
}

/// The whole bottom screen. It is laid out 480 wide (the Thor's 3.92″
/// screen in dp is 480 × 416) and as tall as the display's shape asks, so a
/// display that reports itself upright is filled too, then scaled to it.
class RemoteScreen extends StatefulWidget {
  const RemoteScreen({super.key, required this.link});

  final RemoteLink link;

  static const size = Size(480, 416);

  @override
  State<RemoteScreen> createState() => _RemoteScreenState();
}

class _RemoteScreenState extends State<RemoteScreen> {
  RemoteState? _state;
  DateTime _at = DateTime.now();
  late final StreamSubscription<RemoteState> _sub;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _sub = widget.link.states.listen((s) => setState(() {
          _state = s;
          _at = DateTime.now();
        }));
    // The position moves between two states while playing.
    // Nothing while SnyBy is in the background (the screen is hidden).
    _tick = Timer.periodic(const Duration(milliseconds: 500), (_) {
      final shown = WidgetsBinding.instance.lifecycleState !=
          AppLifecycleState.paused;
      if (shown && (_state?.playing ?? false)) setState(() {});
    });
    unawaited(widget.link.ready());
  }

  @override
  void dispose() {
    _tick?.cancel();
    unawaited(_sub.cancel());
    super.dispose();
  }

  Duration get _position {
    final s = _state;
    if (s == null) return Duration.zero;
    if (!s.playing) return s.position;
    final now = s.position + DateTime.now().difference(_at);
    return s.duration > Duration.zero && now > s.duration ? s.duration : now;
  }

  void _send(RemoteCommand c) => unawaited(widget.link.send(c));

  @override
  Widget build(BuildContext context) {
    final s = _state;
    final Widget body = switch (s?.mode) {
      null => const _Message('Waiting for SnyBy…'),
      RemoteMode.idle => const _Message('Nothing playing'),
      RemoteMode.music => MusicPanel(state: s!, position: _position, send: _send),
      RemoteMode.episode =>
        EpisodePanel(state: s!, position: _position, send: _send),
    };
    return Scaffold(
      body: LayoutBuilder(builder: (context, c) {
        final w = RemoteScreen.size.width;
        final h = c.hasBoundedHeight && c.maxWidth > 0
            ? (w * c.maxHeight / c.maxWidth).clamp(360.0, 720.0)
            : RemoteScreen.size.height;
        return Center(
          child: FittedBox(
            child: SizedBox(
              width: w,
              height: h,
              child: Padding(padding: const EdgeInsets.all(16), child: body),
            ),
          ),
        );
      }),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('SnyBy',
              style: TextStyle(
                  fontFamily: Uv.titleFont,
                  fontSize: 34,
                  fontWeight: FontWeight.w700,
                  color: Uv.text)),
          const SizedBox(height: 8),
          Text(text, style: const TextStyle(fontSize: 15, color: Uv.muted)),
        ]),
      );
}

/// Sends a command to the main app.
typedef RemoteSend = void Function(RemoteCommand c);

/// Music: the cover and what comes next, the song, the seek bar, the
/// buttons and the volume.
class MusicPanel extends StatelessWidget {
  const MusicPanel(
      {super.key,
      required this.state,
      required this.position,
      required this.send});

  final RemoteState state;
  final Duration position;
  final RemoteSend send;

  @override
  Widget build(BuildContext context) {
    final cover = state.coverPath;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        height: 140,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox.square(
              dimension: 140,
              child: cover == null
                  ? const _NoCover()
                  : Image.file(File(cover),
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      errorBuilder: (_, _, _) => const _NoCover()),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(child: _UpNext(state.upNext, send)),
        ]),
      ),
      const SizedBox(height: 12),
      Text(state.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
              fontSize: 19, fontWeight: FontWeight.w600, color: Uv.text)),
      Text(state.subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13, color: Uv.muted)),
      _Seek(state: state, position: position, send: send),
      Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
        _Round(
            icon: Icons.shuffle_rounded,
            label: 'Shuffle',
            size: 44,
            color: state.shuffle ? Uv.pink : Uv.muted,
            onTap: () => send(const RemoteCommand(RemoteAction.shuffle))),
        _Round(
            icon: Icons.skip_previous_rounded,
            label: 'Previous',
            onTap: () => send(const RemoteCommand(RemoteAction.previous))),
        _PlayButton(playing: state.playing, send: send),
        _Round(
            icon: Icons.skip_next_rounded,
            label: 'Next',
            onTap: () => send(const RemoteCommand(RemoteAction.next))),
        _Round(
            icon: state.repeat == 'one'
                ? Icons.repeat_one_rounded
                : Icons.repeat_rounded,
            label: 'Repeat',
            size: 44,
            color: state.repeat == 'off' ? Uv.muted : Uv.pink,
            onTap: () => send(const RemoteCommand(RemoteAction.repeat))),
      ]),
      const Spacer(),
      _Volume(state.volume, send),
    ]);
  }
}

class _NoCover extends StatelessWidget {
  const _NoCover();

  @override
  Widget build(BuildContext context) => const ColoredBox(
        color: Uv.tint,
        child: Icon(Icons.music_note_rounded, size: 48, color: Uv.muted),
      );
}

class _UpNext extends StatelessWidget {
  const _UpNext(this.titles, this.send);

  final List<String> titles;
  final RemoteSend send;

  @override
  Widget build(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Padding(
          padding: EdgeInsets.only(left: 8, bottom: 4),
          child: Text('UP NEXT',
              style: TextStyle(
                  fontSize: 11,
                  letterSpacing: 0.6,
                  fontWeight: FontWeight.w600,
                  color: Uv.muted)),
        ),
        if (titles.isEmpty)
          const Padding(
            padding: EdgeInsets.only(left: 8),
            child: Text('The end of the queue',
                style: TextStyle(fontSize: 13, color: Uv.muted)),
          ),
        for (final (i, t) in titles.indexed)
          SizedBox(
            height: 23,
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () =>
                  send(RemoteCommand(RemoteAction.jump, value: i)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(children: [
                  SizedBox(
                      width: 16,
                      child: Text('${i + 1}',
                          style:
                              const TextStyle(fontSize: 12, color: Uv.muted))),
                  Expanded(
                    child: Text(t,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, color: Uv.text)),
                  ),
                ]),
              ),
            ),
          ),
      ]);
}

String _time(Duration d) {
  final s = d.inSeconds;
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, r = s % 60;
  final mm = h > 0 ? m.toString().padLeft(2, '0') : '$m';
  return '${h > 0 ? '$h:' : ''}$mm:${r.toString().padLeft(2, '0')}';
}

/// The seek bar: a drag moves the thumb, the release seeks.
class _Seek extends StatefulWidget {
  const _Seek({required this.state, required this.position, required this.send});

  final RemoteState state;
  final Duration position;
  final RemoteSend send;

  @override
  State<_Seek> createState() => _SeekState();
}

class _SeekState extends State<_Seek> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final total = widget.state.duration.inMilliseconds;
    final at = widget.position.inMilliseconds;
    final value = _drag ??
        (total <= 0 ? 0.0 : (at / total).clamp(0.0, 1.0).toDouble());
    return Column(children: [
      SliderTheme(
        data: const SliderThemeData(
          trackHeight: 5,
          activeTrackColor: Uv.pink,
          inactiveTrackColor: Uv.border,
          thumbColor: Uv.text,
          overlayShape: RoundSliderOverlayShape(overlayRadius: 14),
          thumbShape: RoundSliderThumbShape(enabledThumbRadius: 8),
        ),
        child: SizedBox(
          height: 28,
          child: Slider(
            value: value,
            onChanged: total <= 0 ? null : (v) => setState(() => _drag = v),
            onChangeEnd: (v) {
              setState(() => _drag = null);
              widget.send(RemoteCommand(RemoteAction.seek,
                  value: (v * total).round()));
            },
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
                _time(_drag == null
                    ? widget.position
                    : Duration(milliseconds: (value * total).round())),
                style: const TextStyle(fontSize: 12, color: Uv.muted)),
            Text(_time(widget.state.duration),
                style: const TextStyle(fontSize: 12, color: Uv.muted)),
          ],
        ),
      ),
    ]);
  }
}

class _Round extends StatelessWidget {
  const _Round(
      {required this.icon,
      required this.label,
      required this.onTap,
      this.size = 56,
      this.color = Uv.text});

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        child: Material(
          color: size >= 56 ? Uv.tint : Colors.transparent,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox.square(
                dimension: size,
                child: Icon(icon, color: color, size: size * 0.5)),
          ),
        ),
      );
}

class _PlayButton extends StatelessWidget {
  const _PlayButton({required this.playing, required this.send});

  final bool playing;
  final RemoteSend send;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: playing ? 'Pause' : 'Play',
        child: Material(
          color: Uv.pink,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () => send(const RemoteCommand(RemoteAction.playPause)),
            child: SizedBox.square(
              dimension: 68,
              child: Icon(
                  playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  size: 38,
                  color: const Color(0xFF1A1838)),
            ),
          ),
        ),
      );
}

class _Volume extends StatefulWidget {
  const _Volume(this.volume, this.send);

  final double volume;
  final RemoteSend send;

  @override
  State<_Volume> createState() => _VolumeState();
}

class _VolumeState extends State<_Volume> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final v = _drag ?? widget.volume;
    return Row(children: [
      Icon(v == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
          size: 20, color: Uv.muted),
      Expanded(
        child: SliderTheme(
          data: const SliderThemeData(
            trackHeight: 4,
            activeTrackColor: Uv.muted,
            inactiveTrackColor: Uv.border,
            thumbColor: Uv.text,
            overlayShape: RoundSliderOverlayShape(overlayRadius: 14),
            thumbShape: RoundSliderThumbShape(enabledThumbRadius: 7),
          ),
          child: Slider(
            value: v,
            onChanged: (x) {
              setState(() => _drag = x);
              widget.send(RemoteCommand(RemoteAction.volume, value: x));
            },
            onChangeEnd: (_) => setState(() => _drag = null),
          ),
        ),
      ),
      SizedBox(
        width: 28,
        child: Text('${(v * 100).round()}',
            textAlign: TextAlign.right,
            style: const TextStyle(fontSize: 12, color: Uv.muted)),
      ),
    ]);
  }
}

/// An episode: the show, the seek bar, ±10 s, the audio and subtitle
/// tracks, and the next episode.
class EpisodePanel extends StatelessWidget {
  const EpisodePanel(
      {super.key,
      required this.state,
      required this.position,
      required this.send});

  final RemoteState state;
  final Duration position;
  final RemoteSend send;

  @override
  Widget build(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(state.subtitle.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 11,
                letterSpacing: 0.6,
                fontWeight: FontWeight.w600,
                color: Uv.muted)),
        Text(state.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 19, fontWeight: FontWeight.w600, color: Uv.text)),
        const SizedBox(height: 4),
        _Seek(state: state, position: position, send: send),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          _Round(
              icon: Icons.replay_10_rounded,
              label: 'Back 10 seconds',
              onTap: () =>
                  send(const RemoteCommand(RemoteAction.seekBy, value: -10))),
          const SizedBox(width: 28),
          _PlayButton(playing: state.playing, send: send),
          const SizedBox(width: 28),
          _Round(
              icon: Icons.forward_10_rounded,
              label: 'Forward 10 seconds',
              onTap: () =>
                  send(const RemoteCommand(RemoteAction.seekBy, value: 10))),
        ]),
        const SizedBox(height: 10),
        _Tracks('Audio', state.audio,
            (o) => send(RemoteCommand(RemoteAction.audio, option: o.id))),
        const SizedBox(height: 8),
        _Tracks('Subtitles', state.subtitles,
            (o) => send(RemoteCommand(RemoteAction.subtitle, option: o.id))),
        const Spacer(),
        if (state.hasNext)
          Material(
            color: Uv.tint,
            borderRadius: BorderRadius.circular(Uv.radiusRow),
            child: InkWell(
              borderRadius: BorderRadius.circular(Uv.radiusRow),
              onTap: () => send(const RemoteCommand(RemoteAction.nextEpisode)),
              child: const SizedBox(
                height: 44,
                child: Row(children: [
                  SizedBox(width: 14),
                  Expanded(
                    child: Text('Next episode',
                        style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: Uv.text)),
                  ),
                  Icon(Icons.skip_next_rounded, color: Uv.text),
                  SizedBox(width: 14),
                ]),
              ),
            ),
          ),
      ]);
}

class _Tracks extends StatelessWidget {
  const _Tracks(this.label, this.options, this.pick);

  final String label;
  final List<RemoteOption> options;
  final void Function(RemoteOption o) pick;

  @override
  Widget build(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label,
            style: const TextStyle(
                fontSize: 12, fontWeight: FontWeight.w600, color: Uv.muted)),
        const SizedBox(height: 4),
        SizedBox(
          height: 36,
          child: options.isEmpty
              ? const Align(
                  alignment: Alignment.centerLeft,
                  child: Text('None',
                      style: TextStyle(fontSize: 13, color: Uv.muted)))
              : ListView(scrollDirection: Axis.horizontal, children: [
                  for (final o in options)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Material(
                        color: o.selected ? Uv.pink : Uv.tint,
                        shape: const StadiumBorder(),
                        child: InkWell(
                          customBorder: const StadiumBorder(),
                          onTap: () => pick(o),
                          child: Padding(
                            padding:
                                const EdgeInsets.symmetric(horizontal: 14),
                            child: Center(
                              child: Text(o.label,
                                  style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: o.selected
                                          ? FontWeight.w600
                                          : FontWeight.w500,
                                      color: o.selected
                                          ? const Color(0xFF1A1838)
                                          : Uv.text)),
                            ),
                          ),
                        ),
                      ),
                    ),
                ]),
        ),
      ]);
}
