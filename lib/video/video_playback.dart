/// What the episode player decides, without libmpv (plan 0.7.1, Task 4;
/// spec §6): which subtitle and audio tracks, when the ending starts, and
/// when to save where you are.
library;

import 'dart:async';

/// A subtitle or audio track as the player lists it.
class TrackInfo {
  const TrackInfo(this.id, {this.language, this.title});
  final String id;
  final String? language;
  final String? title;

  String get _lang => (language ?? '').toLowerCase();
  String get _title => (title ?? '').toLowerCase();

  @override
  String toString() => 'TrackInfo($id, $language, $title)';
}

const _english = {'en', 'eng', 'en-us', 'en-gb', 'english'};
const _japanese = {'ja', 'jp', 'jpn', 'japanese'};

bool _isEnglish(TrackInfo t) =>
    _english.contains(t._lang) || t._title.contains('english');

bool _isJapanese(TrackInfo t) =>
    _japanese.contains(t._lang) ||
    t._title.contains('japanese') ||
    t._title.contains('日本語');

/// "Signs & Songs" tracks carry only the on-screen text and lyrics.
bool _signsOnly(TrackInfo t) =>
    t._title.contains('sign') ||
    t._title.contains('song') ||
    t._title.contains('forced');

/// A choice remembered per show: the language, and the title when there
/// was one (a release may have two English tracks).
class TrackChoice {
  const TrackChoice({this.language, this.title, this.off = false});
  final String? language;
  final String? title;

  /// Subtitles turned off.
  final bool off;

  static TrackChoice of(TrackInfo t) =>
      TrackChoice(language: t.language, title: t.title);

  String encode() => off ? 'off' : '${language ?? ''}\u001f${title ?? ''}';

  static TrackChoice? decode(String? s) {
    if (s == null || s.isEmpty) return null;
    if (s == 'off') return const TrackChoice(off: true);
    final i = s.indexOf('\u001f');
    if (i < 0) return TrackChoice(language: s);
    String? n(String v) => v.isEmpty ? null : v;
    return TrackChoice(
        language: n(s.substring(0, i)), title: n(s.substring(i + 1)));
  }

  TrackInfo? find(List<TrackInfo> tracks) {
    for (final t in tracks) {
      if (t.language == language && t.title == title) return t;
    }
    for (final t in tracks) {
      if (language != null && t.language == language) return t;
    }
    return null;
  }
}

/// The subtitle track to show: your remembered choice, else full English,
/// else any English, else none. Null means no subtitles.
TrackInfo? pickSubtitle(List<TrackInfo> subs, {TrackChoice? remembered}) {
  if (remembered != null) {
    if (remembered.off) return null;
    final r = remembered.find(subs);
    if (r != null) return r;
  }
  final en = subs.where(_isEnglish).toList();
  if (en.isEmpty) return null;
  final full = en.where((t) => !_signsOnly(t)).toList();
  // "Full" or "Dialogue" named tracks first.
  for (final t in full) {
    if (t._title.contains('full') || t._title.contains('dialog')) return t;
  }
  return full.isNotEmpty ? full.first : en.first;
}

/// The audio track: your remembered choice, else Japanese, else the first.
TrackInfo? pickAudio(List<TrackInfo> audio, {TrackChoice? remembered}) {
  if (audio.isEmpty) return null;
  if (remembered != null && !remembered.off) {
    final r = remembered.find(audio);
    if (r != null) return r;
  }
  for (final t in audio) {
    if (_isJapanese(t)) return t;
  }
  return audio.first;
}

// ---------------------------------------------------------------- chapters

class Chapter {
  const Chapter(this.title, this.start);
  final String title;
  final Duration start;
}

final _ending = RegExp(r'^(ed|ending|outro|credits)\b|\bending\b',
    caseSensitive: false);

/// Whether a chapter is the ending (ED, Ending, Outro, Credits).
bool isEndingChapter(String title) => _ending.hasMatch(title.trim());

/// Whether the ending chapter has started (the episode counts as watched).
bool endingStarted(List<Chapter> chapters, Duration position) =>
    chapters.any((c) => isEndingChapter(c.title) && position >= c.start);

// ---------------------------------------------------------------- positions

/// Saves where you are: every [every] while playing, and on pause and
/// close (spec §6). [save] gets the position, the length and whether the
/// ending started.
class PositionSaver {
  PositionSaver({
    required this.save,
    this.every = const Duration(seconds: 10),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final Future<void> Function(Duration position, Duration length, bool ended)
      save;
  final Duration every;
  final DateTime Function() _now;

  DateTime? _lastSave;
  Duration _position = Duration.zero;
  Duration _length = Duration.zero;
  List<Chapter> chapters = const [];

  Duration get position => _position;

  /// Called on each position report while playing.
  void onPosition(Duration position, Duration length) {
    _position = position;
    if (length > Duration.zero) _length = length;
    final now = _now();
    final last = _lastSave;
    if (last == null) {
      _lastSave = now;
      return;
    }
    if (now.difference(last) >= every) {
      _lastSave = now;
      unawaited(flush());
    }
  }

  /// Saves now (pause, close, seek).
  Future<void> flush() {
    _lastSave = _now();
    if (_length <= Duration.zero) return Future.value();
    return save(_position, _length, endingStarted(chapters, _position));
  }
}

/// Where to start an episode: where you stopped, unless that was near the
/// end (then from the start).
Duration resumeAt(int positionMs, int durationMs) {
  if (durationMs <= 0 || positionMs <= 5000) return Duration.zero;
  if (positionMs >= durationMs * 0.95) return Duration.zero;
  return Duration(milliseconds: positionMs);
}

// ---------------------------------------------------------------- seeking

/// Seeks fast while the seek bar is dragged, exactly when it is let go.
///
/// The seek bar seeks on every pointer move. An exact seek decodes from the
/// keyframe before the target, so a drag queued dozens of them and the
/// picture only caught up long after. While a pointer is down, seeks go to
/// the nearest keyframe ([fast]), one at a time with only the latest target
/// kept; the seek made when it is let go (and any seek without a pointer
/// down: keys, buttons) is exact ([exact]).
class DragSeeker {
  DragSeeker({required this.fast, required this.exact});

  final Future<void> Function(Duration to) fast;
  final Future<void> Function(Duration to) exact;

  bool _down = false;
  bool _scheduled = false;
  bool _busy = false;
  Duration? _pending;

  /// The last fast seek, until an exact one follows it.
  Duration? _lastFast;

  /// A pointer went down over the video or its controls.
  void pointerDown() => _down = true;

  /// The pointer is up: a drag that ended on a fast seek gets its exact one.
  void pointerUp() {
    _down = false;
    final last = _lastFast;
    if (last != null && _pending == null) _queue(last);
  }

  /// Seeks to [to]: exact at once without a pointer down; else after the
  /// pointer events being handled now (a release makes it exact).
  Future<void> seek(Duration to) {
    if (!_down && !_scheduled && !_busy) {
      _lastFast = null;
      return exact(to);
    }
    _queue(to);
    return Future.value();
  }

  void _queue(Duration to) {
    _pending = to;
    if (_scheduled) return;
    _scheduled = true;
    // The seek bar seeks on pointer up before the page's listener hears
    // the release: wait for it.
    scheduleMicrotask(() {
      _scheduled = false;
      if (!_busy) unawaited(_drain());
    });
  }

  Future<void> _drain() async {
    _busy = true;
    try {
      while (_pending != null) {
        final to = _pending!;
        _pending = null;
        try {
          if (_down) {
            _lastFast = to;
            await fast(to);
          } else {
            _lastFast = null;
            await exact(to);
          }
        } on Object {
          // The player closed meanwhile: nothing left to seek.
        }
      }
    } finally {
      _busy = false;
    }
  }
}

/// libmpv options for episodes, over media_kit's own. media_kit turns off
/// `hr-seek-framedrop` (mpv's default is on): an exact seek then passes
/// every frame from the keyframe to the target through the whole video
/// chain; with it on, the decoder skips them (exact seeks ~20 % faster on
/// a 1080p H.264 file).
const episodeMpvOptions = <String, String>{
  'hr-seek-framedrop': 'yes',
};

/// For an opening or ending streamed from AnimeThemes: nothing else is
/// opened from it (no yt-dlp, no playlist, no other protocol).
const themeMpvOptions = <String, String>{
  ...episodeMpvOptions,
  'ytdl': 'no',
  'load-unsafe-playlists': 'no',
  'demuxer-lavf-o': 'protocol_whitelist=[tcp,tls,https]',
};

/// How long mpv waits for a silent connection before it connects again
/// (its `network-timeout`). media_kit's 5 s froze an opening's start each
/// time AnimeThemes went quiet, though connecting again works at once.
const themeStallSeconds = 2;

/// The second try's: a slow connection, given its time.
const themeSlowSeconds = 10;

/// Opens an opening or ending with [open] (given the `network-timeout`),
/// and once more, more patiently, when that fails. Not after a
/// [TimeoutException] (long enough already) nor once [closed].
Future<void> openTheme(Future<void> Function(int seconds) open,
    {required bool Function() closed}) async {
  try {
    await open(themeStallSeconds);
  } on TimeoutException {
    rethrow;
  } on Object {
    if (closed()) return;
    await open(themeSlowSeconds);
  }
}
