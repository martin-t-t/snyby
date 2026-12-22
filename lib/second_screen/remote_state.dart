import 'dart:convert';

/// What the second screen (the AYN Thor's bottom screen, 0.9) shows.
enum RemoteMode { idle, music, episode }

/// An audio or subtitle track the second screen can pick.
class RemoteOption {
  const RemoteOption(this.id, this.label, {this.selected = false});

  final String id;
  final String label;
  final bool selected;

  Map<String, Object?> toJson() =>
      {'id': id, 'label': label, if (selected) 'selected': true};

  static RemoteOption? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'], label = j['label'];
    if (id is! String || label is! String) return null;
    return RemoteOption(id, label, selected: j['selected'] == true);
  }

  @override
  bool operator ==(Object other) =>
      other is RemoteOption &&
      other.id == id &&
      other.label == label &&
      other.selected == selected;

  @override
  int get hashCode => Object.hash(id, label, selected);
}

/// The state the app sends to the second screen: one small JSON message,
/// sent on each change. Both Flutter engines use this class, and an old or
/// partial message still decodes (missing fields take their defaults).
class RemoteState {
  const RemoteState({
    this.mode = RemoteMode.idle,
    this.title = '',
    this.subtitle = '',
    this.coverPath,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.playing = false,
    this.volume = 1,
    this.upNext = const [],
    this.shuffle = false,
    this.repeat = 'off',
    this.audio = const [],
    this.subtitles = const [],
    this.hasNext = false,
  });

  final RemoteMode mode;

  /// Music: the song. Episode: "Episode 7".
  final String title;

  /// Music: "artist · album". Episode: the show.
  final String subtitle;

  /// Music: a cover image file. Episode: the show's cover (an https URL).
  /// The second engine reads it.
  final String? coverPath;
  final Duration position;
  final Duration duration;
  final bool playing;

  /// 0 to 1.
  final double volume;

  /// The next songs of the queue (titles), first first.
  final List<String> upNext;
  final bool shuffle;

  /// `off`, `all` or `one`.
  final String repeat;
  final List<RemoteOption> audio;
  final List<RemoteOption> subtitles;

  /// Episode: there is a next episode to play.
  final bool hasNext;

  Map<String, Object?> toJson() => {
        'mode': mode.name,
        'title': title,
        'subtitle': subtitle,
        'cover': ?coverPath,
        'position': position.inMilliseconds,
        'duration': duration.inMilliseconds,
        'playing': playing,
        'volume': volume,
        'upNext': upNext,
        'shuffle': shuffle,
        'repeat': repeat,
        'audio': [for (final o in audio) o.toJson()],
        'subtitles': [for (final o in subtitles) o.toJson()],
        'hasNext': hasNext,
      };

  String encode() => jsonEncode(toJson());

  static RemoteState decode(String s) {
    final Object? decoded;
    try {
      decoded = jsonDecode(s);
    } on FormatException {
      return const RemoteState();
    }
    if (decoded is! Map) return const RemoteState();
    final Map<Object?, Object?> j = decoded;
    String str(String k) => j[k] is String ? j[k] as String : '';
    int ms(String k) => j[k] is num ? (j[k] as num).toInt() : 0;
    List<RemoteOption> options(String k) => [
          if (j[k] is List)
            for (final o in j[k] as List) ?RemoteOption.fromJson(o),
        ];
    final mode = RemoteMode.values
            .where((m) => m.name == j['mode'])
            .firstOrNull ??
        RemoteMode.idle;
    return RemoteState(
      mode: mode,
      title: str('title'),
      subtitle: str('subtitle'),
      coverPath: j['cover'] is String ? j['cover'] as String : null,
      position: Duration(milliseconds: ms('position')),
      duration: Duration(milliseconds: ms('duration')),
      playing: j['playing'] == true,
      volume: j['volume'] is num
          ? (j['volume'] as num).toDouble().clamp(0, 1).toDouble()
          : 1,
      upNext: [
        if (j['upNext'] is List)
          for (final t in j['upNext'] as List)
            if (t is String) t,
      ],
      shuffle: j['shuffle'] == true,
      repeat: switch (j['repeat']) {
        'all' => 'all',
        'one' => 'one',
        _ => 'off',
      },
      audio: options('audio'),
      subtitles: options('subtitles'),
      hasNext: j['hasNext'] == true,
    );
  }
}

/// What a tap on the second screen asks the app to do.
enum RemoteAction {
  playPause,
  previous,
  next,

  /// [RemoteCommand.value]: the position, in ms.
  seek,

  /// [RemoteCommand.value]: seconds, negative to go back (episodes).
  seekBy,

  /// [RemoteCommand.value]: 0 for the first song of "up next".
  jump,

  /// [RemoteCommand.value]: 0 to 1.
  volume,
  shuffle,
  repeat,

  /// [RemoteCommand.option]: the track's id.
  audio,
  subtitle,
  nextEpisode,
}

class RemoteCommand {
  const RemoteCommand(this.action, {this.value, this.option});

  final RemoteAction action;
  final num? value;
  final String? option;

  String encode() => jsonEncode({
        'action': action.name,
        'value': ?value,
        'option': ?option,
      });

  /// Null for a message this version doesn't know.
  static RemoteCommand? decode(String s) {
    try {
      final j = jsonDecode(s);
      if (j is! Map) return null;
      final action =
          RemoteAction.values.where((a) => a.name == j['action']).firstOrNull;
      if (action == null) return null;
      return RemoteCommand(action,
          value: j['value'] is num ? j['value'] as num : null,
          option: j['option'] is String ? j['option'] as String : null);
    } on FormatException {
      return null;
    }
  }
}
