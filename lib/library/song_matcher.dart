/// What two copies of a song must share to be the same song: the tags and
/// the length. Pure Dart (see [SongIndex]).
class SongFacts {
  const SongFacts({
    required this.title,
    this.artist = '',
    this.album = '',
    this.albumArtist = '',
    this.trackNo,
    this.durationMs = 0,
  });

  final String title;
  final String artist;
  final String album;
  final String albumArtist;

  /// Null or 0: unknown.
  final int? trackNo;

  /// 0: unknown (never matches).
  final int durationMs;
}

/// A song of the iPhone's own Music library (`persistentId`: its
/// `MPMediaItem.persistentID`, as a decimal string).
class DeviceSong extends SongFacts {
  const DeviceSong({
    required this.persistentId,
    required super.title,
    super.artist,
    super.album,
    super.albumArtist,
    super.trackNo,
    super.durationMs,
  });

  final String persistentId;

  /// A song as `snyby/media_library` `songs` gives it; null when it is not
  /// one (no id, no title).
  static DeviceSong? fromMap(Object? raw) {
    if (raw is! Map<Object?, Object?>) return null;
    final id = raw['persistentID'];
    final title = raw['title'];
    if (id is! String || id.isEmpty || title is! String) return null;
    String text(String key) => switch (raw[key]) {
          final String s => s,
          _ => '',
        };
    int? number(String key) => switch (raw[key]) {
          final int n => n,
          final double d when d.isFinite => d.round(),
          _ => null,
        };
    return DeviceSong(
      persistentId: id,
      title: title,
      artist: text('artist'),
      album: text('albumTitle'),
      albumArtist: text('albumArtist'),
      trackNo: number('trackNumber'),
      durationMs: number('playbackDuration') ?? 0,
    );
  }
}

/// Two lengths this close (ms) are the same song's.
const kMatchDurationSlackMs = 1000;

/// [s] reduced to what tells songs apart: lower case, no accents, no
/// punctuation, one space between words, and without what only says which
/// release it is: "(Remastered 2011)", "- 2009 Remaster", "[Explicit]",
/// "feat. X". "(Live)", "(Acoustic)", "(Remix)" stay: those are other
/// recordings.
String normalizeSongText(String s) {
  var t = _foldAccents(s.toLowerCase());
  t = t.replaceAll(_apostrophes, '');
  // Bracketed qualifiers anywhere, then a trailing "- qualifier", then an
  // unbracketed "feat. X" to the end.
  t = t.replaceAllMapped(_bracketed,
      (m) => _qualifier.hasMatch(m[1]!.trim()) ? ' ' : m[0]!);
  t = t.replaceAllMapped(_dashed,
      (m) => _qualifier.hasMatch(m[1]!.trim()) ? '' : m[0]!);
  t = t.replaceFirst(_featuring, '');
  t = t.replaceAll('&', ' and ');
  t = t.replaceAll(_punctuation, ' ');
  return t.replaceAll(_spaces, ' ').trim();
}

final _apostrophes = RegExp('[\'’‘`´]');
final _bracketed = RegExp(r'[\(\[\{]([^\(\)\[\]\{\}]*)[\)\]\}]');
final _dashed = RegExp(r'\s+[-–—]\s+([^-–—]+)$');
final _featuring = RegExp(r'\s+(feat\.?|ft\.?|featuring)\s.*$');
final _qualifier = RegExp(
    r'^(((\d{4}\s+)?(digital(ly)?\s+)?remaster(ed)?\b.*)'
    r'|explicit|clean|(feat\.?|ft\.?|featuring)\s.*)$');
final _punctuation = RegExp(r'[^\p{L}\p{N}]+', unicode: true);
final _spaces = RegExp(r'\s+');

const _accents = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', 'ā': 'a',
  'ă': 'a', 'ą': 'a', 'æ': 'ae', 'ç': 'c', 'ć': 'c', 'č': 'c', 'ď': 'd',
  'đ': 'd', 'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', 'ē': 'e', 'ė': 'e',
  'ę': 'e', 'ě': 'e', 'ğ': 'g', 'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i',
  'ī': 'i', 'į': 'i', 'ı': 'i', 'ł': 'l', 'ñ': 'n', 'ń': 'n', 'ň': 'n',
  'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', 'ø': 'o', 'ō': 'o',
  'ő': 'o', 'œ': 'oe', 'ř': 'r', 'ś': 's', 'š': 's', 'ş': 's', 'ß': 'ss',
  'ť': 't', 'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u', 'ū': 'u', 'ů': 'u',
  'ű': 'u', 'ý': 'y', 'ÿ': 'y', 'ź': 'z', 'ż': 'z', 'ž': 'z',
};

String _foldAccents(String s) {
  final out = StringBuffer();
  for (final r in s.runes) {
    final c = String.fromCharCode(r);
    out.write(_accents[c] ?? c);
  }
  return out.toString();
}

/// The artists a song is credited to, normalised ("" left out).
Set<String> _artists(SongFacts s) => {
      for (final a in [s.artist, s.albumArtist])
        if (normalizeSongText(a) case final n when n.isNotEmpty) n,
    };

/// Whether [a] and [b] are the same song: the same title and album, an
/// artist in common (artist or album artist), lengths within
/// [kMatchDurationSlackMs], and the same track number when both have one.
bool sameSong(SongFacts a, SongFacts b) {
  final title = normalizeSongText(a.title);
  if (title.isEmpty || title != normalizeSongText(b.title)) return false;
  if (normalizeSongText(a.album) != normalizeSongText(b.album)) return false;
  if (!_artists(a).any(_artists(b).contains)) return false;
  return _sameDetails(a, b);
}

bool _sameDetails(SongFacts a, SongFacts b) {
  if (a.durationMs <= 0 || b.durationMs <= 0) return false;
  if ((a.durationMs - b.durationMs).abs() > kMatchDurationSlackMs) {
    return false;
  }
  final na = a.trackNo ?? 0, nb = b.trackNo ?? 0;
  return na <= 0 || nb <= 0 || na == nb;
}

/// The songs of the iPhone's Music library, indexed once (per sync) by
/// title and album, so finding thousands of tracks stays fast.
class SongIndex {
  SongIndex(Iterable<DeviceSong> songs) {
    for (final s in songs) {
      _byId[s.persistentId] = s;
      final key = _key(s);
      if (key != null) (_byKey[key] ??= []).add(s);
    }
  }

  final _byId = <String, DeviceSong>{};
  final _byKey = <String, List<DeviceSong>>{};

  static String? _key(SongFacts s) {
    final title = normalizeSongText(s.title);
    if (title.isEmpty) return null;
    return '$title\u0000${normalizeSongText(s.album)}';
  }

  int get length => _byId.length;

  /// The song with this persistent id, if it is still there.
  DeviceSong? byId(String persistentId) => _byId[persistentId];

  /// The one song that is [track] ([sameSong]); null when there is none or
  /// more than one (ambiguous: nothing is guessed).
  DeviceSong? find(SongFacts track) {
    final key = _key(track);
    if (key == null) return null;
    final artists = _artists(track);
    if (artists.isEmpty) return null;
    DeviceSong? found;
    for (final s in _byKey[key] ?? const <DeviceSong>[]) {
      if (!_artists(s).any(artists.contains) || !_sameDetails(track, s)) {
        continue;
      }
      if (found != null) return null;
      found = s;
    }
    return found;
  }
}
