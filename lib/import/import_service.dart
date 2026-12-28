import 'dart:async';
import 'dart:convert';

import '../catalog/ytmusic.dart';
import '../data/db/database.dart';
import '../data/db/tables.dart';
import '../data/repo/library_repository.dart';
import '../download/upgrade.dart' show blockedWords, normalizedWords;
import 'sources.dart';

// --------------------------------------------------------------- matching

final _versionNoise = RegExp(
    r'\s*[\(\[][^\)\]]*\b(remaster(ed)?|mono|stereo|deluxe|bonus|single version|album version|explicit)\b[^\)\]]*[\)\]]'
    r'|\s+-\s+.*\b(remaster(ed)?|mono|stereo|single version|album version)\b.*$',
    caseSensitive: false);

/// [title] without "(Remastered 2015)", "- Mono", "[Deluxe]"…
String coreTitle(String title) {
  final t = title.replaceAll(_versionNoise, '').trim();
  return t.isEmpty ? title : t;
}

/// "Daft Punk" from "Daft Punk, Pharrell Williams" or "A & B feat. C".
String firstArtistName(String artist) => artist
    .split(RegExp(r',|&| feat\.? | ft\.? | x ', caseSensitive: false))
    .first
    .trim();

List<String> _firstArtist(String artist) =>
    normalizedWords(firstArtistName(artist));

/// How well [c] fits [t]; null when it is not the same song: title words,
/// first artist, length within 7 s when both are known, and no "live",
/// "remix"… that the source does not have.
double? matchScore(SourceTrack t, CatalogSong c) {
  final want = normalizedWords(coreTitle(t.title));
  final got = normalizedWords(coreTitle(c.title)).toSet();
  if (want.isEmpty || !want.every(got.contains)) return null;
  final artist = _firstArtist(t.artist);
  final cArtists = normalizedWords(c.artist).toSet();
  if (artist.isNotEmpty && !artist.every(cArtists.contains)) return null;
  final source = normalizedWords(t.title).toSet();
  if (got.any((w) => blockedWords.contains(w) && !source.contains(w))) {
    return null;
  }
  var score = 10.0 - (got.length - want.toSet().length).clamp(0, 5);
  if (t.durationMs > 0 && c.durationMs > 0) {
    final diff = (t.durationMs - c.durationMs).abs() / 1000;
    if (diff > 7) return null;
    score -= diff / 2;
  }
  return score;
}

/// The best of [candidates] for [t], or null.
CatalogSong? bestMatch(SourceTrack t, List<CatalogSong> candidates) {
  CatalogSong? best;
  var bestScore = double.negativeInfinity;
  for (final c in candidates) {
    final s = matchScore(t, c);
    if (s != null && s > bestScore) {
      best = c;
      bestScore = s;
    }
  }
  return best;
}

// ----------------------------------------------------------------- review

class ReviewItem {
  ReviewItem({this.source, this.match, this.inLibrary = false});

  /// Null for YouTube Music lists (the song is the source).
  final SourceTrack? source;
  CatalogSong? match;
  bool inLibrary;
  bool skipped = false;

  bool get found => match != null;
  String get title => source?.title ?? match?.title ?? '';
  String get artist => source?.artist ?? match?.artist ?? '';
}

class ImportReview {
  ImportReview(this.list, this.items);
  final SourceList list;
  final List<ReviewItem> items;

  int get found => items.where((i) => i.found && !i.skipped).length;
  int get inLibrary => items.where((i) => i.found && i.inLibrary && !i.skipped).length;
  int get notFound => items.where((i) => !i.found && !i.skipped).length;

  /// Songs the confirmation will download (found, not in the library yet).
  int get toDownload => found - inLibrary;

  /// "198 found · 2 not found".
  String get summary => [
        '$found found',
        if (inLibrary > 0) '$inLibrary already in library',
        if (notFound > 0) '$notFound not found',
      ].join(' · ');
}

// ---------------------------------------------------------------- service

/// From this many songs to download, an import on the iPhone is left to the
/// PC by default (D6).
const kBigImport = 25;

/// Import a playlist, album or songs from a link or a CSV file (Task 11).
class ImportService {
  ImportService({
    required this.repo,
    required this.catalog,
    required this.spotify,
    required this.deezer,
    required this.add,
    this.ytDlp,
    this.pace = const Duration(milliseconds: 150),
  });

  final LibraryRepository repo;
  final Catalog catalog;
  final SpotifyReader spotify;
  final DeezerReader deezer;

  /// Bandcamp and SoundCloud (PC only).
  final YtDlpListReader? ytDlp;

  /// Adds a song to a playlist (`Downloads.add`).
  final Future<void> Function(CatalogSong song, {String? playlistId}) add;

  /// Between two catalog searches.
  final Duration pace;

  static String _sourceKey(String playlistId) => 'import_source:$playlistId';

  /// Reads what [text] links to.
  Future<SourceList> read(String text,
      {void Function(int done, int total)? onProgress}) async {
    final links = parseImportLinks(text);
    if (links.isEmpty) {
      throw ImportException('No Spotify, Deezer, YouTube Music, Bandcamp or '
          'SoundCloud link found');
    }
    final spotifyTracks = [
      for (final l in links)
        if (l.site == ImportSite.spotify && l.kind == LinkKind.track) l,
    ];
    if (spotifyTracks.length > 1) {
      return spotify.readTracks(spotifyTracks, onProgress: onProgress);
    }
    return readLink(links.first);
  }

  Future<SourceList> readLink(ImportLink l) async {
    switch (l.site) {
      case ImportSite.spotify:
        return spotify.read(l);
      case ImportSite.deezer:
        return deezer.read(l);
      case ImportSite.youtubeMusic:
        try {
          if (l.kind == LinkKind.album) {
            final a = await catalog.album(l.id);
            return SourceList(
                site: l.site,
                kind: l.kind,
                name: a.album.title,
                url: l.url,
                tracks: const [],
                catalogSongs: a.tracks);
          }
          final p = await catalog.playlist(l.id);
          return SourceList(
              site: l.site,
              name: p.title.isEmpty ? 'YouTube Music playlist' : p.title,
              url: l.url,
              tracks: const [],
              catalogSongs: p.tracks);
        } on CatalogException catch (e) {
          throw ImportException('Could not read YouTube Music (${e.message})');
        }
      case ImportSite.bandcamp || ImportSite.soundcloud:
        final y = ytDlp;
        if (y == null) {
          throw ImportException(
              '${l.site.label} links can be imported from the PC app');
        }
        return y.read(l);
      case ImportSite.csv:
        throw ImportException('Not a link');
    }
  }

  /// Finds every song on YouTube Music.
  Future<ImportReview> match(SourceList list,
      {void Function(int done, int total)? onProgress}) async {
    final library = {
      for (final w in await repo.watchWanted().first)
        if (w.state == WantedState.resolved) w.sourceKey,
    };
    final songs = list.catalogSongs;
    if (songs != null) {
      return ImportReview(list, [
        for (final s in songs)
          ReviewItem(match: s, inLibrary: library.contains(s.sourceKey)),
      ]);
    }
    final items = <ReviewItem>[];
    for (final (i, t) in list.tracks.indexed) {
      if (i > 0) await Future<void>.delayed(pace);
      CatalogSong? m;
      try {
        final q = [firstArtistName(t.artist), coreTitle(t.title)]
            .where((s) => s.isNotEmpty)
            .join(' ');
        m = bestMatch(t, await catalog.searchSongs(q));
      } on CatalogException {
        m = null; // shown as not found; the user can search again
      }
      items.add(ReviewItem(
          source: t,
          match: m,
          inLibrary: m != null && library.contains(m.sourceKey)));
      onProgress?.call(i + 1, list.tracks.length);
    }
    return ImportReview(list, items);
  }

  /// [name], or "[name] (2)", "(3)"… when a playlist already has it.
  Future<String> uniqueName(String name) async {
    final taken = {
      for (final p in await repo.watchPlaylists().first) p.name.toLowerCase(),
    };
    final base = name.trim().isEmpty ? 'Imported playlist' : name.trim();
    if (!taken.contains(base.toLowerCase())) return base;
    for (var n = 2;; n++) {
      final candidate = '$base ($n)';
      if (!taken.contains(candidate.toLowerCase())) return candidate;
    }
  }

  /// Creates the playlist with every found song, in the source's order.
  Future<Playlist> confirm(ImportReview review, {String? name}) async {
    final pl = await repo.createPlaylist(await uniqueName(name ?? review.list.name));
    for (final i in review.items) {
      final m = i.match;
      if (m == null || i.skipped) continue;
      await add(m, playlistId: pl.id);
    }
    final url = review.list.url;
    if (url != null) {
      await repo.setPref(_sourceKey(pl.id),
          jsonEncode({'url': url, 'site': review.list.site.name}));
    }
    return pl;
  }

  /// The site a playlist was imported from, for "Update from …".
  Future<ImportSite?> sourceOf(String playlistId) async {
    final raw = await repo.pref(_sourceKey(playlistId));
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      return ImportSite.values.byName(j['site'] as String);
    } on Object {
      return null;
    }
  }

  /// "Update from Spotify": adds the songs the source has gained since.
  /// Returns how many were added; songs removed at the source stay.
  Future<int> update(String playlistId,
      {void Function(int done, int total)? onProgress}) async {
    final raw = await repo.pref(_sourceKey(playlistId));
    if (raw == null) throw ImportException('This playlist was not imported');
    final url = (jsonDecode(raw) as Map<String, dynamic>)['url'] as String;
    final review = await match(await read(url), onProgress: onProgress);
    final have = await sourceKeysIn(playlistId);
    var added = 0;
    for (final i in review.items) {
      final m = i.match;
      if (m == null || have.contains(m.sourceKey)) continue;
      await add(m, playlistId: playlistId);
      have.add(m.sourceKey);
      added++;
    }
    return added;
  }

  /// The source keys of every song in [playlistId], downloaded or not yet.
  Future<Set<String>> sourceKeysIn(String playlistId) async {
    final keys = <String>{};
    for (final r in await repo.watchPlaylistRows(playlistId).first) {
      final w = r.wanted ??
          (r.track == null ? null : await repo.wantedForTrack(r.track!.id));
      if (w != null) keys.add(w.sourceKey);
    }
    return keys;
  }
}
