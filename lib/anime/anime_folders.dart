import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../data/db/database.dart';
import '../data/repo/anime_repository.dart';
import '../data/repo/episode_repository.dart';
import '../data/repo/library_repository.dart';
import 'release_name.dart';

/// A video file found in a folder.
class FoundFile {
  const FoundFile(this.path, this.size);
  final String path;
  final int size;
}

/// A file matched to a show's episode.
class FolderMatch {
  const FolderMatch(this.file, this.mediaId, this.episode, {this.byHand = false});
  final FoundFile file;
  final int mediaId;
  final int episode;

  /// You matched it yourself.
  final bool byHand;
}

class FolderScan {
  const FolderScan({required this.matched, required this.unmatched});
  final List<FolderMatch> matched;
  final List<FoundFile> unmatched;
}

/// Lists the video files under a folder; tests give their own.
typedef ListVideos = Future<List<FoundFile>> Function(String folder);

Future<List<FoundFile>> listVideosOnDisk(String folder) async {
  final dir = Directory(folder);
  if (!await dir.exists()) return const [];
  final out = <FoundFile>[];
  await for (final e in dir.list(recursive: true, followLinks: false)
      .handleError((Object _) {})) {
    if (e is! File) continue;
    final ext = p.extension(e.path).replaceFirst('.', '').toLowerCase();
    if (!ReleaseName.videoExtensions.contains(ext)) continue;
    try {
      out.add(FoundFile(e.path, await e.length()));
    } on FileSystemException {
      // Gone or locked: left out of this scan.
    }
  }
  return out;
}

/// Episodes from folders you already have (plan 0.7.1, Task 5; spec §5.4).
/// The folders are this device's own (a device pref); files are referenced
/// where they are, never copied.
class AnimeFolders {
  AnimeFolders(this.repo, this.episodes, {ListVideos? list})
      : _list = list ?? listVideosOnDisk;

  final LibraryRepository repo;
  final EpisodeRepository episodes;
  final ListVideos _list;

  static const foldersKey = 'anime_folders';

  /// Files you matched by hand: path → "mediaId|episode".
  static const matchesKey = 'anime_folder_matches';

  Future<List<String>> folders() async => _decodeList(await repo.pref(foldersKey));

  Future<void> addFolder(String folder) async {
    final l = await folders();
    if (l.any((f) => p.equals(f, folder))) return;
    await repo.setPref(foldersKey, jsonEncode([...l, folder]));
  }

  Future<void> removeFolder(String folder) async {
    final l = [for (final f in await folders()) if (!p.equals(f, folder)) f];
    await repo.setPref(foldersKey, jsonEncode(l));
  }

  Future<Map<String, String>> _byHand() async {
    final s = await repo.pref(matchesKey);
    if (s == null || s.isEmpty) return {};
    try {
      return {
        for (final e in (jsonDecode(s) as Map<String, dynamic>).entries)
          e.key: e.value as String
      };
    } on Object {
      return {};
    }
  }

  /// Matches a file yourself; it is kept for the next scans.
  Future<void> matchByHand(String path, int mediaId, int episode) async {
    final m = await _byHand()..[path] = '$mediaId|$episode';
    await repo.setPref(matchesKey, jsonEncode(m));
  }

  static List<String> _decodeList(String? s) {
    if (s == null || s.isEmpty) return const [];
    try {
      return [for (final x in jsonDecode(s) as List<dynamic>) x as String];
    } on Object {
      return const [];
    }
  }

  /// Reads the folders and matches each video file to a show on your list.
  /// A file whose name has no show in it is tried with its folder's name.
  Future<FolderScan> scan(List<AnimeShow> shows) async {
    final titles = [
      for (final s in shows)
        ShowTitles(s.mediaId, [
          s.titleRomaji,
          if (s.titleEnglish != null) s.titleEnglish!,
          if (s.titleNative != null) s.titleNative!,
          ...s.synonymList,
        ])
    ];
    final byHand = await _byHand();
    final matched = <FolderMatch>[];
    final unmatched = <FoundFile>[];
    final seen = <String>{};
    for (final folder in await folders()) {
      for (final f in await _list(folder)) {
        if (!seen.add(p.normalize(f.path))) continue;
        final hand = byHand[f.path];
        if (hand != null) {
          final parts = hand.split('|');
          final id = int.tryParse(parts.first);
          final ep = parts.length > 1 ? int.tryParse(parts[1]) : null;
          if (id != null && ep != null) {
            matched.add(FolderMatch(f, id, ep, byHand: true));
            continue;
          }
        }
        final m = _match(f.path, titles);
        if (m == null) {
          unmatched.add(f);
        } else {
          matched.add(FolderMatch(f, m.$1, m.$2));
        }
      }
    }
    return FolderScan(matched: matched, unmatched: unmatched);
  }

  /// A folder named for a season: "Season 2", "S02".
  static final _seasonDir =
      RegExp(r'^(?:season\s*(\d{1,2})|s(\d{1,2}))$', caseSensitive: false);

  static (int, int)? _match(String path, List<ShowTitles> titles) {
    final r = ReleaseName.parse(p.basename(path));
    final ep = r.episode;
    if (ep == null || r.batch) return null;
    var id = matchShow(r, titles);
    if (id == null) {
      // "Show Title/05.mkv" or "Show Title/Season 2/05.mkv".
      final names = [
        for (final d in [p.dirname(path), p.dirname(p.dirname(path))])
          p.basename(d)
      ];
      final dirs = [for (final n in names) ReleaseName.parse(n)];
      int? seasonOf(String n) {
        final m = _seasonDir.firstMatch(n.trim());
        return m == null ? null : int.parse(m.group(1) ?? m.group(2)!);
      }

      final season = r.season ??
          names.map(seasonOf).whereType<int>().firstOrNull ??
          dirs.map((d) => d.season).whereType<int>().firstOrNull;
      for (final d in dirs) {
        id = matchShow(
            ReleaseName(raw: d.raw, title: d.title, season: season), titles);
        if (id != null) break;
      }
    }
    return id == null ? null : (id, ep);
  }

  /// Scans, records what matched, and forgets folder files that are gone
  /// or no longer in a folder. Returns the scan.
  Future<FolderScan> rescan(List<AnimeShow> shows) async {
    final scan = await this.scan(shows);
    final keep = <String>{};
    for (final m in scan.matched) {
      keep.add(EpisodeRepository.episodeId(
          episodes.deviceId, m.mediaId, m.episode));
      final old = await episodes.fileHere(m.mediaId, m.episode);
      // A download already there stays while its file does; a folder file
      // is updated.
      if (old != null &&
          ((old.source != EpisodeSource.folder.name &&
                  await File(old.path).exists()) ||
              (old.path == m.file.path && old.size == m.file.size))) {
        continue;
      }
      await episodes.addEpisodeFile(
        mediaId: m.mediaId,
        episode: m.episode,
        path: m.file.path,
        size: m.file.size,
        source: EpisodeSource.folder,
        releaseName: p.basename(m.file.path),
      );
    }
    for (final f in await episodes.filesHere()) {
      // A folder file no longer found, or a download whose file was
      // deleted: the episode is no longer here (and feeds offer it again).
      final gone = f.source == EpisodeSource.folder.name
          ? !keep.contains(f.id)
          : !await File(f.path).exists();
      if (gone) await episodes.removeEpisodeFile(f.mediaId, f.episode);
    }
    return scan;
  }
}
