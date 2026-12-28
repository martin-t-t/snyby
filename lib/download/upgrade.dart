import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../core/ids.dart';
import '../core/safe_file_name.dart';
import '../data/db/database.dart';
import '../data/repo/library_repository.dart';
import '../library/importer.dart';
import 'soulseek.dart';
import 'tagger.dart';

final _log = Logger('upgrade');

/// What a device upgrades downloaded songs to (plan Task 9, D3). A device
/// setting, not synced: the PC may keep FLAC while the iPhone wants MP3.
enum UpgradeQuality {
  off,
  mp3,
  flac;

  static const prefKey = 'upgrade_quality';

  static UpgradeQuality parse(String? raw, {required UpgradeQuality fallback}) {
    for (final q in values) {
      if (q.name == raw) return q;
    }
    return fallback;
  }

  /// FLAC on a PC, MP3 on a phone (space).
  static UpgradeQuality defaultFor({required bool mobile}) =>
      mobile ? mp3 : flac;
}

/// What a candidate file is, best first.
enum CandidateFormat { flac24, flac16, mp3Cbr320, mp3V0 }

/// The catalog's view of a song, which a Soulseek file must match.
class UpgradeTarget {
  const UpgradeTarget(
      {required this.title,
      required this.artist,
      required this.durationMs,
      this.album = ''});
  final String title;
  final String artist;
  final String album;
  final int durationMs;
}

class UpgradeCandidate {
  const UpgradeCandidate(this.response, this.file, this.format);
  final SoulseekResponse response;
  final SoulseekFile file;
  final CandidateFormat format;
}

// ------------------------------------------------------------- matching

/// Words that mark another version of the song, unless the title has them.
const blockedWords = {
  'live', 'remix', 'mix', 'edit', 'karaoke', 'instrumental', 'cover',
  'acoustic', 'demo', 'nightcore', 'sped', 'slowed', 'reverb', '8d',
  'rehearsal', 'session', 'version', 'radio', 'extended', 'mashup',
};

final _brackets = RegExp(r'[\(\[][^\)\]]*(feat|ft)\.?[^\)\]]*[\)\]]');
final _nonWord = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

const _accents = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ä': 'a', 'ã': 'a', 'å': 'a', 'ç': 'c',
  'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', 'ì': 'i', 'í': 'i', 'î': 'i',
  'ï': 'i', 'ñ': 'n', 'ò': 'o', 'ó': 'o', 'ô': 'o', 'ö': 'o', 'õ': 'o',
  'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u', 'ý': 'y', 'ÿ': 'y',
};

/// Lower case, no accents, no "(feat. …)", punctuation as spaces.
List<String> normalizedWords(String s) {
  final lower = s.toLowerCase().replaceAll(_brackets, ' ');
  final plain = lower.split('').map((c) => _accents[c] ?? c).join();
  return plain.split(_nonWord).where((w) => w.isNotEmpty).toList();
}

final _featInBrackets =
    RegExp(r'\s*[\(\[]\s*(feat|ft|featuring)\b[^\)\]]*[\)\]]',
        caseSensitive: false);
final _featAtEnd =
    RegExp(r'\s+(feat|ft|featuring)\b\.?\s.*$', caseSensitive: false);

/// [title] without its guests: "Get Lucky (feat. …)" is "Get Lucky".
String withoutGuests(String title) {
  final out =
      title.replaceAll(_featInBrackets, '').replaceAll(_featAtEnd, '').trim();
  return out.isEmpty ? title.trim() : out;
}

/// Words that say what kind of album it is, not which one.
const _albumNoise = {
  'ost', 'original', 'soundtrack', 'soundtracks', 'sound', 'track', 'tracks',
  'the', 'a', 'an', 'of', 'and', 'from', 'in', 'to', 'vol', 'volume', 'disc',
  'cd', 'deluxe', 'edition', 'expanded', 'complete', 'ep', 'single', 'album',
  'music', 'score', 'game', 'anime', 'tv', 'movie', 'motion', 'picture',
  'best', 'greatest', 'hits', 'collection', 'remaster', 'remastered',
};

/// The words of [t]'s album that name it, as written: "Persona 5" of
/// "Persona 5 Original Soundtrack". Empty when they would not tell this
/// album from another (no album, "Greatest Hits", a single named like its
/// song, a year).
List<String> albumKey(UpgradeTarget t) {
  final words = [
    for (final w in t.album.split(_nonWord))
      if (w.isNotEmpty && !normalizedWords(w).every(_albumNoise.contains)) w,
  ];
  final title = normalizedWords(t.title).toSet();
  final names = normalizedWords(words.join(' '))
      .any((w) => !title.contains(w) && int.tryParse(w) == null);
  return names ? words : const [];
}

/// With only the album to go by, these also mark another recording.
const _otherRecording = {
  ...blockedWords,
  'covers', 'remixes', 'piano', 'arrange', 'arranged', 'arrangement',
  'tribute', 'orchestra', 'orchestral', 'lofi', '8bit',
};

/// The format of [f] if it is good enough for [quality], else null.
CandidateFormat? formatOf(SoulseekFile f, UpgradeQuality quality) {
  switch (f.extension) {
    case 'flac':
      if (quality != UpgradeQuality.flac) return null;
      return switch (f.bitDepth) {
        24 => CandidateFormat.flac24,
        16 || null => CandidateFormat.flac16,
        _ => null,
      };
    case 'mp3':
      if (quality == UpgradeQuality.off) return null;
      final rate = f.bitRate;
      if (rate == null) return null;
      if (f.variableBitRate == true) {
        return rate >= 220 ? CandidateFormat.mp3V0 : null;
      }
      return rate == 320 ? CandidateFormat.mp3Cbr320 : null;
  }
  return null;
}

/// Whether [f] is [t]: same length (±3 s), its title, the first artist in
/// its path, and no word marking another version that the title does not
/// have. Soundtracks are often filed under the game or show, without the
/// composer: the album's name in the path then does for the artist.
bool matchesTarget(SoulseekFile f, UpgradeTarget t) {
  final len = f.lengthSeconds;
  if (len == null || t.durationMs <= 0) return false;
  if ((len * 1000 - t.durationMs).abs() > 3000) return false;
  final pathWords = normalizedWords(f.filename).toSet();
  final ext = f.extension;
  final stem =
      ext.isEmpty ? f.name : f.name.substring(0, f.name.length - ext.length - 1);
  final nameWords = normalizedWords(stem).toSet();
  final title = normalizedWords(withoutGuests(t.title));
  if (title.isEmpty || !title.every(nameWords.contains)) return false;
  final artist = normalizedWords(t.artist.split(RegExp(r',|&| feat')).first);
  final titleSet = title.toSet();
  if (!artist.every(pathWords.contains)) {
    final album = normalizedWords(albumKey(t).join(' '));
    if (album.isEmpty || !album.every(pathWords.contains)) return false;
    if (pathWords.any((w) =>
        _otherRecording.contains(w) &&
        !titleSet.contains(w) &&
        !album.contains(w))) {
      return false;
    }
  }
  return !nameWords.any((w) => blockedWords.contains(w) && !titleSet.contains(w));
}

/// Candidates for [t], best first: format, then a free slot, speed and a
/// short queue. With FLAC wanted and none found, MP3 320 is the fallback.
List<UpgradeCandidate> rankCandidates(List<SoulseekResponse> responses,
    UpgradeTarget t, UpgradeQuality quality) {
  final all = [
    for (final r in responses)
      for (final f in r.files)
        if (matchesTarget(f, t))
          if (formatOf(f, quality) case final fmt?) UpgradeCandidate(r, f, fmt),
  ];
  all.sort((a, b) {
    final byFormat = a.format.index.compareTo(b.format.index);
    if (byFormat != 0) return byFormat;
    if (a.response.hasFreeUploadSlot != b.response.hasFreeUploadSlot) {
      return a.response.hasFreeUploadSlot ? -1 : 1;
    }
    final bySpeed = b.response.uploadSpeed.compareTo(a.response.uploadSpeed);
    if (bySpeed != 0) return bySpeed;
    return a.response.queueLength.compareTo(b.response.queueLength);
  });
  return all;
}

/// What to search for [t], in order: artist and title, then the album and
/// title when nothing fits (soundtracks are filed under the game or show).
List<String> searchTexts(UpgradeTarget t) {
  final artist = t.artist.split(RegExp(r',|&| feat')).first.trim();
  final title = withoutGuests(t.title);
  final album = albumKey(t).join(' ');
  return [
    '$artist $title'.trim(),
    if (album.isNotEmpty) '$album $title',
  ];
}

// -------------------------------------------------------------- service

enum UpgradeResult { upgraded, notFound, failed, skipped }

/// Search and download on Soulseek, whatever runs it.
abstract interface class SoulseekSource {
  Future<List<SoulseekResponse>> search(String text,
      {required Duration timeout});

  /// Downloads [file] from [username] into [into]; null when the transfer
  /// failed or took longer than [timeout].
  Future<File?> download(String username, SoulseekFile file,
      {required Directory into, required Duration timeout});
}

/// [SoulseekSource] through slskd's REST API (PC).
class SlskdSource implements SoulseekSource {
  SlskdSource(this.client,
      {required this.downloadsDir,
      this.pollEvery = const Duration(seconds: 2)});
  final SlskdClient client;

  /// Where slskd saves finished downloads.
  final String Function() downloadsDir;
  final Duration pollEvery;

  /// Real time, for waits.
  DateTime _clock() => DateTime.now();

  @override
  Future<List<SoulseekResponse>> search(String text,
      {required Duration timeout}) async {
    final c = client;
    final id = await c.startSearch(newId(), text, searchTimeout: timeout);
    try {
      final until = _clock().add(timeout + const Duration(seconds: 5));
      while (!await c.searchComplete(id) && _clock().isBefore(until)) {
        await Future<void>.delayed(pollEvery);
      }
      return await c.searchResponses(id);
    } finally {
      try {
        await c.deleteSearch(id);
      } on SoulseekException {
        // Left for slskd to expire.
      }
    }
  }

  @override
  Future<File?> download(String user, SoulseekFile file,
      {required Directory into, required Duration timeout}) async {
    final c = client;
    await c.enqueue(user, file);
    final until = _clock().add(timeout);
    while (_clock().isBefore(until)) {
      await Future<void>.delayed(pollEvery);
      final t = (await c.transfers(user))
          .where((t) => t.filename == file.filename)
          .firstOrNull;
      if (t == null) continue;
      if (t.failed) {
        await _cancel(user, t.id);
        return null;
      }
      if (t.succeeded) {
        await _cancel(user, t.id); // removes it from slskd's list
        final found = await _find(file);
        if (found == null) return null;
        // Into the caller's folder, so it owns the copy. The name comes
        // from the peer: cleaned, so it cannot leave the folder.
        await into.create(recursive: true);
        final dest = File(p.join(into.path, safeLocalName(file.name)));
        try {
          return await found.rename(dest.path);
        } on FileSystemException {
          final copy = await found.copy(dest.path);
          await found.delete();
          return copy;
        }
      }
    }
    final t = (await c.transfers(user))
        .where((t) => t.filename == file.filename)
        .firstOrNull;
    if (t != null) await _cancel(user, t.id);
    return null;
  }

  Future<void> _cancel(String user, String id) async {
    try {
      await client.cancel(user, id);
    } on SoulseekException {
      // Already gone.
    }
  }

  /// slskd saves into `<downloads>/<remote folder>/<name>`; look for the
  /// name with the right size anywhere under the downloads folder.
  Future<File?> _find(SoulseekFile f) async {
    final root = Directory(downloadsDir());
    if (!await root.exists()) return null;
    await for (final e in root.list(recursive: true, followLinks: false)) {
      if (e is File &&
          p.basename(e.path) == f.name &&
          await e.length() == f.size) {
        return e;
      }
    }
    return null;
  }
}

/// Looks for a better copy of downloaded songs on Soulseek and swaps the
/// file in place: same track id, so playlists, favorites and counts stay.
///
/// Only songs that came from a search (resolved wanted songs) and were
/// never upgraded are tried, each at most once a day.
class UpgradeService {
  UpgradeService({
    required this.repo,
    required this.importer,
    required this.client,
    required this.jobsRoot,
    required this.quality,
    this.tagger,
    DateTime Function()? now,
    this.searchTimeout = const Duration(seconds: 20),
    this.transferTimeout = const Duration(minutes: 10),
    this.maxTries = 3,
  }) : _now = now ?? DateTime.now;

  final LibraryRepository repo;
  final Importer importer;

  /// Soulseek (slskd on the PC, the Dart client on the iPhone), or null
  /// when it is not available now.
  final Future<SoulseekSource?> Function() client;
  final Directory jobsRoot;
  final Future<UpgradeQuality> Function() quality;
  final CatalogTagger? tagger;
  final DateTime Function() _now;
  final Duration searchTimeout;
  final Duration transferTimeout;

  /// Candidates tried per song before giving up for the day.
  final int maxTries;

  static const _triedKey = 'upgrade_tried';
  bool _running = false;

  /// Tries every eligible song once; returns how many were upgraded.
  Future<int> runOnce() async {
    if (_running) return 0;
    _running = true;
    try {
      final q = await quality();
      if (q == UpgradeQuality.off) return 0;
      final c = await client();
      if (c == null) return 0;
      var done = 0;
      for (final (track, song) in await eligible(q)) {
        if (await upgrade(track, song, c, q) == UpgradeResult.upgraded) done++;
      }
      return done;
    } finally {
      _running = false;
    }
  }

  /// Songs from a search, not upgraded yet, not tried today, and not
  /// already in the wanted format.
  Future<List<(Track, WantedSong)>> eligible(UpgradeQuality q) async {
    final tried = await _tried();
    final day = const Duration(days: 1).inMilliseconds;
    final now = _now().millisecondsSinceEpoch;
    final wanted = await (repo.db.select(repo.db.wantedSongs)
          ..where((w) => w.resolvedTrackId.isNotNull() & w.deleted.equals(false)))
        .get();
    final out = <(Track, WantedSong)>[];
    for (final w in wanted) {
      final t = await repo.trackById(w.resolvedTrackId!);
      if (t == null || t.deleted || t.originalHash != null) continue;
      if (t.fileExt == 'flac' || (q == UpgradeQuality.mp3 && t.fileExt == 'mp3')) {
        continue;
      }
      final last = tried[t.id];
      if (last != null && now - last < day) continue;
      out.add((t, w));
    }
    return out;
  }

  /// One song: search, pick, download, tag, swap.
  Future<UpgradeResult> upgrade(Track track, WantedSong song, SoulseekSource c,
      UpgradeQuality q) async {
    await _markTried(track.id);
    final target = UpgradeTarget(
        title: song.title,
        artist: song.artist,
        album: song.album.isNotEmpty ? song.album : track.album,
        durationMs: song.durationMs > 0 ? song.durationMs : track.durationMs);
    var ranked = const <UpgradeCandidate>[];
    try {
      for (final text in searchTexts(target)) {
        ranked = rankCandidates(
            await c.search(text, timeout: searchTimeout), target, q);
        if (ranked.isNotEmpty) break;
      }
    } on SoulseekException catch (e) {
      _log.info('${track.id}: search failed (${e.message})');
      return UpgradeResult.failed;
    }
    if (ranked.isEmpty) return UpgradeResult.notFound;
    for (final cand in ranked.take(maxTries)) {
      final File? got;
      try {
        got = await _download(c, cand);
      } on SoulseekException catch (e) {
        _log.info('${track.id}: ${cand.response.username} failed (${e.message})');
        continue;
      }
      if (got == null) continue;
      try {
        await _swap(track, song, got);
        _log.info('${track.id}: upgraded to ${cand.format.name}');
        return UpgradeResult.upgraded;
      } on Object catch (e) {
        _log.warning('${track.id}: could not use the download', e);
        if (await got.exists()) await got.delete();
        await _deleteSlskJob(got);
        return UpgradeResult.failed;
      }
    }
    return UpgradeResult.notFound;
  }

  /// The finished file, or null when the transfer failed or took too long.
  Future<File?> _download(SoulseekSource c, UpgradeCandidate cand) async {
    final job = Directory(p.join(jobsRoot.path, 'slsk-${newId()}'));
    await job.create(recursive: true);
    File? got;
    try {
      got = await c.download(cand.response.username, cand.file,
          into: job, timeout: transferTimeout);
    } finally {
      // A failed try leaves nothing behind (its partial file included).
      if (got == null && await job.exists()) {
        await job.delete(recursive: true);
      }
    }
    return got;
  }

  Future<void> _swap(Track track, WantedSong song, File got) async {
    final job = Directory(p.join(jobsRoot.path, 'upgrade-${track.id}'));
    await job.create(recursive: true);
    try {
      var file = got;
      final t = tagger;
      if (t != null) {
        try {
          file = await t.tag(
              got,
              SongTags(
                title: track.title,
                artist: track.artist,
                album: track.album,
                albumArtist: track.albumArtist,
                trackNo: track.trackNo,
                year: track.year,
                coverUrl: song.coverUrl,
              ),
              job);
        } on TagException catch (e) {
          _log.info('${track.id}: keeping the file as is (${e.message})');
        }
      }
      await importer.replaceFile(track.id, file.path);
    } finally {
      if (await got.exists()) await got.delete();
      if (await job.exists()) await job.delete(recursive: true);
      await _deleteSlskJob(got);
    }
  }

  Future<void> _deleteSlskJob(File got) async {
    final dir = got.parent;
    if (p.isWithin(jobsRoot.path, dir.path) &&
        p.basename(dir.path).startsWith('slsk-') &&
        await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  Future<Map<String, int>> _tried() async {
    final raw = await repo.pref(_triedKey);
    if (raw == null) return {};
    try {
      return (jsonDecode(raw) as Map<String, dynamic>)
          .map((k, v) => MapEntry(k, v as int));
    } on Object {
      return {};
    }
  }

  Future<void> _markTried(String id) async {
    final t = await _tried();
    final now = _now().millisecondsSinceEpoch;
    t[id] = now;
    // Forget entries older than a week so the map stays small.
    t.removeWhere(
        (_, v) => now - v > const Duration(days: 7).inMilliseconds);
    await repo.setPref(_triedKey, jsonEncode(t));
  }
}
