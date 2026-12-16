/// Song tags from YouTube video titles (search › Videos, YouTube
/// playlists): soundtracks uploaded by fans are titled "Game OST: Song" or
/// "Game OST - 12 - Song", with the channel as the only "artist".
///
/// Conservative: a title is only split where the pattern is clear; anything
/// else is kept as it is.
library;

/// A video title split into song tags; null fields are not known.
class CleanTitle {
  const CleanTitle(this.title, {this.artist, this.album});
  final String title;
  final String? artist;
  final String? album;

  @override
  String toString() => 'CleanTitle($title, artist: $artist, album: $album)';
}

/// Separators between a prefix and the song's title.
const _sepChars = ':–—|~-';
final _leadingSeps = RegExp('^[\\s$_sepChars]+');
final _trailingSeps = RegExp('[\\s$_sepChars]+\$');

/// "12 - ", "03. ", "#4 | " before a title (not "1999 -": at most 3 digits).
final _trackNo = RegExp('^#?\\d{1,3}\\s*[.)$_sepChars]\\s+');

/// "[Group] ", "【Group】 " before a name.
final _leadingTag = RegExp(r'^\s*(?:\[[^\]]*\]|【[^】]*】)\s*');

/// The words that say "soundtrack".
final _ostWord = RegExp(
    r'(?:\bOST\b|\bO\.S\.T\b\.?|\bOriginal Sound ?Track\b|\bSound ?Track\b)',
    caseSensitive: false);

/// "Game OST: Song", "[Tag] Game OST - 12 - Song": the album up to the
/// soundtrack word, then a separator.
final _ostTitle = RegExp(
    '^(.*?(?:\\bOST|\\bO\\.S\\.T\\.?|\\bOriginal Sound ?Track|\\bSound ?Track))'
    '(?=[\\s$_sepChars])\\s*[$_sepChars]+\\s*(.+)\$',
    caseSensitive: false);

/// " - " between an artist (or a game) and a title.
final _dash = RegExp(r'\s+[-–—]\s+');

final _hasWord = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// [s] without a track number in front ("12 - Song" → "Song").
String _withoutTrackNo(String s) {
  final t = s.replaceFirst(_trackNo, '').trim();
  return _hasWord.hasMatch(t) ? t : s;
}

/// The album from a title prefix: no separators at the end, no "[Group]"
/// in front, "OST OST" said once.
String albumFromPrefix(String prefix) {
  var a = prefix.replaceFirst(_trailingSeps, '').trim();
  final untagged = a.replaceFirst(_leadingTag, '').trim();
  if (_hasWord.hasMatch(untagged)) a = untagged;
  a = a.replaceAllMapped(
      RegExp(r'\b(OST)(?:\s+OST\b)+', caseSensitive: false), (m) => m[1]!);
  return a.replaceAll(RegExp(r'\s{2,}'), ' ');
}

/// Whether [s] has a name besides the soundtrack word ("OST" alone is no
/// album).
bool _namesSomething(String s) =>
    _hasWord.hasMatch(s.replaceAll(_ostWord, '').replaceAll(_leadingTag, ''));

/// One video's title: "X OST: Title" → album X OST; "X - Title" → artist X
/// (YouTube's usual "Artist - Title"). Kept whole when unclear.
CleanTitle cleanVideoTitle(String title) {
  final t = title.trim();
  final m = _ostTitle.firstMatch(t);
  if (m != null) {
    final album = albumFromPrefix(m[1]!);
    final rest = _withoutTrackNo(m[2]!.trim());
    if (_namesSomething(album) && _hasWord.hasMatch(rest)) {
      return CleanTitle(rest, album: album);
    }
  }
  final parts = t.split(_dash);
  if (parts.length == 2) {
    final left = parts[0].trim();
    final right = parts[1].trim();
    // "Game - Full OST" is not a song called "Full OST".
    if (_hasWord.hasMatch(left) &&
        _hasWord.hasMatch(right) &&
        left.length <= 60 &&
        !_ostWord.hasMatch(right)) {
      final name = left.replaceFirst(_leadingTag, '').trim();
      final who = _hasWord.hasMatch(name) ? name : left;
      if (!_ostWord.hasMatch(who)) return CleanTitle(right, artist: who);
      if (_namesSomething(who)) {
        return CleanTitle(right, album: albumFromPrefix(who));
      }
    }
  }
  return CleanTitle(t);
}

class _Word {
  const _Word(this.key, this.end, {required this.sepAfter});

  /// Lower case, without separators at its end ("ost:" → "ost").
  final String key;

  /// Index just after the word in the title.
  final int end;

  /// Ends with a separator ("OST:").
  final bool sepAfter;
}

List<_Word> _words(String s) {
  final out = <_Word>[];
  for (final m in RegExp(r'\S+').allMatches(s)) {
    final raw = m[0]!;
    final key = raw.toLowerCase().replaceFirst(_trailingSeps, '');
    if (key.isEmpty) {
      // A separator on its own ("-"): marks the word before it.
      if (out.isNotEmpty) {
        final last = out.removeLast();
        out.add(_Word(last.key, last.end, sepAfter: true));
      }
      continue;
    }
    out.add(_Word(key, m.end, sepAfter: key.length < raw.length));
  }
  return out;
}

/// A prefix most of [titles] share.
class TitlePrefix {
  const TitlePrefix(this.name, this.titles);

  /// The prefix without its separators ("SubaHibi OST", "Daft Punk").
  final String name;

  /// A soundtrack's name ("… OST"): the album. Else, as in "Artist - Title",
  /// the artist.
  bool get isAlbum => _ostWord.hasMatch(name);

  /// Each title without the prefix, or null where it does not have it.
  final List<String?> titles;
}

/// The prefix that most of [titles] (at least 2, and 60 %) start with,
/// ending at a separator ("SubaHibi OST: ", "Game OST - 12 - ").
/// Null when there is none.
TitlePrefix? commonTitlePrefix(List<String> titles) {
  if (titles.length < 2) return null;
  final need = (titles.length * 0.6).ceil().clamp(2, titles.length);
  final words = [for (final t in titles) _words(t)];
  final longest = words.fold<int>(0, (a, w) => w.length > a ? w.length : a);
  for (var k = (longest - 1).clamp(0, 12); k >= 1; k--) {
    final groups = <String, List<int>>{};
    for (var i = 0; i < words.length; i++) {
      final w = words[i];
      // Something must be left after the prefix.
      if (w.length <= k) continue;
      groups.putIfAbsent(w.take(k).map((x) => x.key).join(' '), () => []).add(i);
    }
    for (final e in groups.entries) {
      final key = e.key;
      final members = e.value;
      if (members.length < need) continue;
      final last = key.split(' ').last;
      // It ends where the titles say so: "OST:", "Name -", or "OST".
      final marked = members.where((i) => words[i][k - 1].sepAfter).length;
      if (marked * 2 < members.length && !_ostWord.hasMatch(last)) continue;
      final out = List<String?>.filled(titles.length, null);
      for (final i in members) {
        final rest = titles[i].substring(words[i][k - 1].end);
        final t = _withoutTrackNo(rest.replaceFirst(_leadingSeps, '').trim());
        if (_hasWord.hasMatch(t)) out[i] = t;
      }
      if (out.whereType<String>().length < need) continue;
      final first = members.first;
      final album = albumFromPrefix(
          titles[first].substring(0, words[first][k - 1].end));
      if (!_hasWord.hasMatch(album)) continue;
      return TitlePrefix(album, out);
    }
  }
  return null;
}
