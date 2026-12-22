import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageFilter;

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

  /// How far the screen is dimmed (an index of [RemoteScreen.veils]), kept
  /// between starts.
  Future<int> dim();
  Future<void> setDim(int level);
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

  @override
  Future<int> dim() async {
    try {
      return await _channel.invokeMethod<int>('dim') ?? 0;
    } on PlatformException {
      return 0;
    }
  }

  @override
  Future<void> setDim(int level) async {
    try {
      await _channel.invokeMethod<void>('setDim', level);
    } on PlatformException {
      // not kept; the screen is dimmed all the same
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

  /// How dark the black veil over the screen is: off, dimmed, nearly out.
  /// The panel is OLED, so a darker picture is a darker screen.
  static const veils = [0.0, 0.6, 0.88];

  @override
  State<RemoteScreen> createState() => _RemoteScreenState();
}

class _RemoteScreenState extends State<RemoteScreen> {
  RemoteState? _state;
  DateTime _at = DateTime.now();
  late final StreamSubscription<RemoteState> _sub;
  Timer? _tick;
  int _dim = 0;

  Future<void> _loadDim() async {
    final d = await widget.link.dim();
    if (mounted && d > 0 && d < RemoteScreen.veils.length) {
      setState(() => _dim = d);
    }
  }

  void _nextDim() {
    setState(() => _dim = (_dim + 1) % RemoteScreen.veils.length);
    unawaited(widget.link.setDim(_dim));
  }

  @override
  void initState() {
    super.initState();
    unawaited(_loadDim());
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
            ? (w * c.maxHeight / c.maxWidth)
                .clamp(RemoteScreen.size.height, 720.0)
            : RemoteScreen.size.height;
        Widget fitted(Widget child) => Center(
              child: FittedBox(
                child: SizedBox(
                  width: w,
                  height: h,
                  child:
                      Padding(padding: const EdgeInsets.all(16), child: child),
                ),
              ),
            );
        return Stack(fit: StackFit.expand, children: [
          _Backdrop(s?.mode == RemoteMode.idle ? null : s?.coverPath),
          fitted(body),
          // Taps go through the veil: the buttons work dimmed too.
          IgnorePointer(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              color: Colors.black.withValues(alpha: RemoteScreen.veils[_dim]),
            ),
          ),
          // Above the veil, so the way back to full light stays visible.
          fitted(Align(
            alignment: Alignment.topRight,
            child: _DimButton(level: _dim, onTap: _nextDim),
          )),
        ]);
      }),
    );
  }
}

/// Full light, dimmed, nearly out, then full light again.
class _DimButton extends StatelessWidget {
  const _DimButton({required this.level, required this.onTap});

  final int level;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'Dim this screen',
        child: Material(
          color: Colors.white.withValues(alpha: level == 0 ? .1 : .04),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox.square(
              dimension: _headerHeight,
              child: Icon(
                  switch (level) {
                    0 => Icons.brightness_7_rounded,
                    1 => Icons.brightness_6_rounded,
                    _ => Icons.dark_mode_rounded,
                  },
                  size: 20,
                  color: Uv.text.withValues(alpha: level == 0 ? .85 : .35)),
            ),
          ),
        ),
      );
}

/// The line at the top, level with the dim button.
const _headerHeight = 38.0;

class _Header extends StatelessWidget {
  const _Header(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: _headerHeight,
        child: Padding(
          // The dim button's place.
          padding: const EdgeInsets.only(right: _headerHeight + 10),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 11,
                    letterSpacing: 1.4,
                    fontWeight: FontWeight.w600,
                    color: Uv.pink)),
          ),
        ),
      );
}

/// A cover: a file (music), or an https picture (a show's).
Widget _coverImage(String? path, Widget fallback, {int? cacheWidth}) {
  if (path == null) return fallback;
  final ImageProvider image = path.startsWith('https://')
      ? NetworkImage(path)
      : FileImage(File(path)) as ImageProvider;
  return Image(
    image: ResizeImage.resizeIfNeeded(cacheWidth, null, image),
    fit: BoxFit.cover,
    gaplessPlayback: true,
    errorBuilder: (_, _, _) => fallback,
  );
}

/// The cover, blurred over the whole screen and darkened, so the screen
/// takes the colours of what plays. Drawn from a tiny copy, and only again
/// when the cover changes.
class _Backdrop extends StatelessWidget {
  const _Backdrop(this.coverPath);

  final String? coverPath;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: Stack(fit: StackFit.expand, children: [
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF2A1F3D), Uv.background]),
            ),
          ),
          if (coverPath != null)
            ClipRect(
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(
                    sigmaX: 36, sigmaY: 36, tileMode: TileMode.clamp),
                child: _coverImage(coverPath, const SizedBox.shrink(),
                    cacheWidth: 64),
              ),
            ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x99000000), Color(0xD9000000)]),
            ),
          ),
        ]),
      );
}

/// A cover with rounded corners and a soft shadow.
class _Cover extends StatelessWidget {
  const _Cover(this.path,
      {required this.width, required this.height, required this.icon});

  final String? path;
  final double width;
  final double height;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
        width: width,
        height: height,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: Uv.tint,
          borderRadius: BorderRadius.circular(Uv.radiusCard),
          boxShadow: const [
            BoxShadow(
                color: Colors.black54, blurRadius: 18, offset: Offset(0, 6)),
          ],
        ),
        child: _coverImage(
            path, Icon(icon, size: 40, color: Uv.muted)),
      );
}

const _titleStyle = TextStyle(
    fontFamily: Uv.titleFont,
    fontSize: 27,
    height: 1.05,
    fontWeight: FontWeight.w600,
    color: Uv.text);
const _soft = Color(0xFFC9C4D2);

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
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const _Header('NOW PLAYING'),
      const SizedBox(height: 6),
      SizedBox(
        height: 150,
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _Cover(state.coverPath,
              width: 150, height: 150, icon: Icons.music_note_rounded),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(state.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _titleStyle),
                  const SizedBox(height: 2),
                  Text(state.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, color: _soft)),
                  const SizedBox(height: 10),
                  Expanded(child: _UpNext(state.upNext, send)),
                ]),
          ),
        ]),
      ),
      const SizedBox(height: 8),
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

class _UpNext extends StatelessWidget {
  const _UpNext(this.titles, this.send);

  final List<String> titles;
  final RemoteSend send;

  @override
  Widget build(BuildContext context) =>
      ListView(padding: EdgeInsets.zero, children: [
        const Padding(
          padding: EdgeInsets.only(bottom: 4),
          child: Text('UP NEXT',
              style: TextStyle(
                  fontSize: 11,
                  letterSpacing: 0.6,
                  fontWeight: FontWeight.w600,
                  color: Uv.muted)),
        ),
        if (titles.isEmpty)
          const Padding(
            padding: EdgeInsets.zero,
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
                padding: const EdgeInsets.only(right: 8),
                child: Row(children: [
                  SizedBox(
                      width: 18,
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
          inactiveTrackColor: Colors.white24,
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
          color: size >= 56
              ? Colors.white.withValues(alpha: .1)
              : Colors.transparent,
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
          elevation: 8,
          shadowColor: Uv.pink,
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
        child: SizedBox(
          height: 36,
          child: SliderTheme(
          data: const SliderThemeData(
            trackHeight: 4,
            activeTrackColor: Uv.muted,
            inactiveTrackColor: Colors.white24,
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
        const _Header('EPISODE'),
        const SizedBox(height: 6),
        SizedBox(
          height: 100,
          child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Cover(state.coverPath,
                    width: 70, height: 100, icon: Icons.movie_rounded),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(state.subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: _titleStyle),
                        const SizedBox(height: 2),
                        Text(state.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style:
                                const TextStyle(fontSize: 14, color: _soft)),
                        const Spacer(),
                        if (state.hasNext) _NextEpisode(send),
                      ]),
                ),
              ]),
        ),
        const SizedBox(height: 8),
        _Seek(state: state, position: position, send: send),
        const SizedBox(height: 4),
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
        const Spacer(),
        _Tracks(Icons.graphic_eq_rounded, 'Audio', state.audio,
            (o) => send(RemoteCommand(RemoteAction.audio, option: o.id))),
        const SizedBox(height: 8),
        _Tracks(Icons.subtitles_rounded, 'Subtitles', state.subtitles,
            (o) => send(RemoteCommand(RemoteAction.subtitle, option: o.id))),
      ]);
}

class _NextEpisode extends StatelessWidget {
  const _NextEpisode(this.send);

  final RemoteSend send;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.white.withValues(alpha: .1),
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: () => send(const RemoteCommand(RemoteAction.nextEpisode)),
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text('Next episode',
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: Uv.text)),
              SizedBox(width: 6),
              Icon(Icons.skip_next_rounded, size: 18, color: Uv.text),
            ]),
          ),
        ),
      );
}

class _Tracks extends StatelessWidget {
  const _Tracks(this.icon, this.label, this.options, this.pick);

  final IconData icon;
  final String label;
  final List<RemoteOption> options;
  final void Function(RemoteOption o) pick;

  @override
  Widget build(BuildContext context) =>
      Row(children: [
        Icon(icon, size: 20, color: _soft, semanticLabel: label),
        const SizedBox(width: 12),
        Expanded(
          child: SizedBox(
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
                        color: o.selected
                            ? Uv.pink
                            : Colors.white.withValues(alpha: .1),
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
        ),
      ]);
}
