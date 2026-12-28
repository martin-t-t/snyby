import 'dart:async';

import '../catalog/ytmusic.dart';
import '../data/db/database.dart';
import '../data/repo/anime_repository.dart';
import '../data/repo/library_repository.dart';
import '../download/upgrade.dart' show normalizedWords;
import '../import/import_service.dart' show bestMatch, coreTitle, firstArtistName;
import '../import/sources.dart' show SourceTrack;
import 'anime_themes.dart';

const _smallWords = {
  'the', 'no', 'and', 'of', 'season', 'part', 'movie', 'wa', 'wo', 'ga', 'ni',
};

/// The words of [title] that tell a show from another.
Set<String> significantWords(String title) => {
      for (final w in normalizedWords(title))
        if (!_smallWords.contains(w) && (w.length >= 3 || _cjk.hasMatch(w))) w,
    };

final _cjk = RegExp(
    r'[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}]',
    unicode: true);

/// The show's names, in every language AniList has.
List<String> showTitles(AnimeShow show) => [
      show.titleRomaji,
      if (show.titleEnglish case final t? when t.isNotEmpty) t,
      if (show.titleNative case final t? when t.isNotEmpty) t,
    ];

final _season = RegExp(
    r'\s+(season \d+|\d+(st|nd|rd|th) season|final season|part \d+|cour \d+|[ivx]+|\d)$',
    caseSensitive: false);

/// [title] without its season or arc: "Kimetsu no Yaiba: Yuukaku-hen" and
/// "Overlord IV" are "Kimetsu no Yaiba" and "Overlord".
String _series(String title) {
  var t = title.split(RegExp(r':\s| [-–] ')).first.trim();
  for (var next = t.replaceFirst(_season, '');
      next != t && next.isNotEmpty;
      next = t.replaceFirst(_season, '')) {
    t = next;
  }
  return t;
}

/// What may follow a one-word title in the name of its soundtrack.
const _afterTitle = {
  'original', 'official', 'soundtrack', 'ost', 'score', 'bgm', 'music',
  'tv', 'anime', 'animation', 'the', 'movie', 'season', 'vol', 'volume',
};
final _number = RegExp(r'^([ivx]+|\d+)$');

/// Whether an [album] is named after the show called one of [titles]: all
/// the words of its name are there, never just one of several ("Night" for
/// "Fool Night"). A one-word name must start the album's, and end there.
bool namesShow(String album, List<String> titles) {
  final words = normalizedWords(album);
  final all = words.toSet();
  return {...titles, ...titles.map(_series)}.any((t) {
    final want = significantWords(t);
    if (want.length > 1) return want.every(all.contains);
    if (want.any((w) => _cjk.hasMatch(w) && all.contains(w))) return true;
    final title = normalizedWords(t);
    if (title.isEmpty || words.length < title.length) return false;
    for (final (i, w) in title.indexed) {
      if (words[i] != w) return false;
    }
    if (words.length == title.length) return true;
    final next = words[title.length];
    return _afterTitle.contains(next) ||
        _number.hasMatch(next) ||
        _cjk.hasMatch(next);
  });
}

class AnimeAddResult {
  const AnimeAddResult(
      {this.playlist, this.added = 0, this.already = 0, this.notFound = 0});

  /// Null: nothing was found, and no playlist was made.
  final Playlist? playlist;
  final int added;
  final int already;
  final int notFound;
}

/// Puts a show's openings and endings in Music, in a playlist named after
/// the show.
class AnimeMusic {
  AnimeMusic({
    required this.repo,
    required this.catalog,
    required this.add,
    required this.sourceKeysIn,
    this.pace = const Duration(milliseconds: 150),
  });

  final LibraryRepository repo;
  final Catalog catalog;

  /// `Downloads.add`.
  final Future<void> Function(CatalogSong song, {String? playlistId}) add;

  /// `ImportService.sourceKeysIn`: the songs a playlist has already.
  final Future<Set<String>> Function(String playlistId) sourceKeysIn;

  /// Between two catalog searches.
  final Duration pace;

  static String playlistKey(int mediaId) => 'anime_themes_playlist:$mediaId';
  static String songKey(int themeId) => 'anime_theme_song:$themeId';

  /// The song on YouTube Music, or null. Never a guess: the title and the
  /// first artist must match. A theme listed without its artist is taken
  /// only from an album named after the show.
  Future<CatalogSong?> find(AnimeShow show, AnimeTheme theme) async {
    for (final (i, title) in [theme.title, ?theme.altTitle].indexed) {
      if (i > 0) await Future<void>.delayed(pace);
      final about = theme.artist.isEmpty
          ? show.title
          : firstArtistName(theme.artist);
      final songs = await catalog.searchSongs('$about ${coreTitle(title)}');
      final song = bestMatch(
          SourceTrack(title: title, artist: theme.artist),
          theme.artist.isNotEmpty
              ? songs
              : [
                  for (final s in songs)
                    if (namesShow(s.album?.title ?? '', showTitles(show))) s,
                ]);
      if (song != null) return song;
    }
    return null;
  }

  /// The page of the artist called [name] on YouTube Music, or null.
  Future<String?> artistPage(String name) async {
    final want = normalizedWords(name).join(' ');
    for (final a in (await catalog.search(name)).artists) {
      if (normalizedWords(a.name).join(' ') == want) return a.browseId;
    }
    return null;
  }

  /// The songs found for [themes] before, by theme id: their source keys.
  Future<Map<int, String>> known(List<AnimeTheme> themes) async {
    final out = <int, String>{};
    for (final t in themes) {
      final key = await repo.pref(songKey(t.id));
      if (key != null) out[t.id] = key;
    }
    return out;
  }

  /// Finds [themes] and adds those the playlist does not have. A failed
  /// search counts as an error, not as "not found": it throws.
  Future<AnimeAddResult> addThemes(AnimeShow show, List<AnimeTheme> themes,
      {void Function(int done)? onProgress,
      void Function(AnimeTheme)? onMissing}) =>
      _serial(show.mediaId, () async {
        final found = <(AnimeTheme, CatalogSong)>[];
        var missing = 0;
        for (final (i, t) in themes.indexed) {
          if (i > 0) await Future<void>.delayed(pace);
          final song = await find(show, t);
          if (song == null) {
            missing++;
            onMissing?.call(t);
          } else {
            found.add((t, song));
          }
          onProgress?.call(i + 1);
        }
        if (found.isEmpty) return AnimeAddResult(notFound: missing);
        final playlist = await _playlistFor(show);
        final have = await sourceKeysIn(playlist.id);
        var added = 0;
        for (final (t, song) in found) {
          if (have.add(song.sourceKey)) {
            await add(song, playlistId: playlist.id);
            added++;
          }
          await repo.setPref(songKey(t.id), song.sourceKey);
        }
        return AnimeAddResult(
            playlist: playlist,
            added: added,
            already: found.length - added,
            notFound: missing);
      });

  /// The show's playlist: the one used before, else one with its name,
  /// else a new one.
  Future<Playlist> _playlistFor(AnimeShow show) async {
    final all = await repo.watchPlaylists().first;
    final id = await repo.pref(playlistKey(show.mediaId));
    final name = show.title.toLowerCase();
    final named = [
      for (final p in all)
        if (p.name.toLowerCase() == name) p,
    ]..sort((a, b) {
        final byAge = a.createdAt.compareTo(b.createdAt);
        return byAge != 0 ? byAge : a.id.compareTo(b.id);
      });
    final playlist = all.where((p) => p.id == id).firstOrNull ??
        named.firstOrNull ??
        await repo.createPlaylist(show.title);
    await repo.setPref(playlistKey(show.mediaId), playlist.id);
    return playlist;
  }

  /// One run at a time per show, so two clicks never make two playlists.
  final _runs = <int, Future<void>>{};
  Future<T> _serial<T>(int id, Future<T> Function() body) {
    final next = (_runs[id] ?? Future<void>.value()).then((_) => body());
    _runs[id] = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }
}

// ------------------------------------------------------------- soundtrack

const _soundtrackWords = {'soundtrack', 'ost', 'score', 'bgm'};

/// The [albums] that are a soundtrack of the show called [titles], in
/// order, at most 6.
List<CatalogAlbum> soundtrackAlbums(
    List<CatalogAlbum> albums, List<String> titles) {
  final seen = <String>{};
  final out = <CatalogAlbum>[];
  for (final a in albums) {
    final words = normalizedWords(a.title);
    final soundtrack = words.any(_soundtrackWords.contains) ||
        a.title.contains('サウンドトラック');
    if (!soundtrack) continue;
    if (namesShow(a.title, titles) && seen.add(a.browseId)) out.add(a);
    if (out.length == 6) break;
  }
  return out;
}

/// The show's soundtrack albums on YouTube Music.
Future<List<CatalogAlbum>> findSoundtracks(
    Catalog catalog, AnimeShow show) async {
  final english = show.titleEnglish;
  final queries = [
    '${show.titleRomaji} original soundtrack',
    if (english != null && english.isNotEmpty && english != show.titleRomaji)
      '$english soundtrack',
  ];
  final albums = <CatalogAlbum>[];
  CatalogException? failed;
  var answered = false;
  for (final q in queries) {
    try {
      albums.addAll((await catalog.search(q)).albums);
      answered = true;
    } on CatalogException catch (e) {
      failed = e;
    }
  }
  if (!answered && failed != null) throw failed;
  return soundtrackAlbums(albums, showTitles(show));
}
