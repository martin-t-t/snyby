/// What the episode player decides, without libmpv (plan 0.7.1, Task 4;
/// spec §6): which subtitle and audio tracks, when to offer a skip, and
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

enum SkipKind { opening, ending }

/// A skip the player can offer now: what it skips and where it lands.
class SkipOffer {
  const SkipOffer(this.kind, this.to);
  final SkipKind kind;
  final Duration to;
}

final _op = RegExp(r'^(op|opening|intro)\b|\bopening\b', caseSensitive: false);
final _ed = RegExp(r'^(ed|ending|outro|credits)\b|\bending\b',
    caseSensitive: false);

SkipKind? chapterKind(String title) {
  final t = title.trim();
  if (_op.hasMatch(t)) return SkipKind.opening;
  if (_ed.hasMatch(t)) return SkipKind.ending;
  return null;
}

/// The skip to offer at [position], if it is inside an opening or an
/// ending chapter. An ending skips to the next chapter, or to the end.
SkipOffer? skipAt(List<Chapter> chapters, Duration position, Duration length) {
  final sorted = [...chapters]..sort((a, b) => a.start.compareTo(b.start));
  for (var i = 0; i < sorted.length; i++) {
    final c = sorted[i];
    final end = i + 1 < sorted.length ? sorted[i + 1].start : length;
    if (position < c.start || position >= end) continue;
    final k = chapterKind(c.title);
    if (k == null) return null;
    return SkipOffer(k, end);
  }
  return null;
}

/// Whether the ending chapter has started (the episode counts as watched).
bool endingStarted(List<Chapter> chapters, Duration position) => chapters.any(
    (c) => chapterKind(c.title) == SkipKind.ending && position >= c.start);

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
