import 'package:path/path.dart' as p;

import '../../anime/release_name.dart';
import '../../video/video_files.dart';
import '../../video/video_store.dart';
import '../db/database.dart';
import 'episode_repository.dart';

/// An episode of Anime for the shared video engine: each season is a show
/// of its own there, by its AniList id.
VideoRef animeRef(int mediaId, int episode) => VideoRef('$mediaId', 0, episode);

/// An episode's file. [row] is what Anime keeps of it.
class AnimeFile implements VideoFile {
  const AnimeFile(this.row);
  final AnimeEpisode row;

  @override
  String get deviceId => row.deviceId;
  @override
  VideoRef get ref => animeRef(row.mediaId, row.episode);
  @override
  String get path => row.path;
  @override
  int get size => row.size;
  @override
  int? get durationMs => row.durationMs;
  @override
  bool get inOwnFolder => row.source == EpisodeSource.folder.name;
  @override
  String? get releaseName => row.releaseName;
}

class _AnimeDownload implements VideoRequest {
  const _AnimeDownload(this.row);
  final AnimeRequest row;

  @override
  String get id => row.id;
  @override
  RequestKind get kind => row.requestKind;
  @override
  RequestState get state => row.requestState;
  @override
  String get link => row.link;
  @override
  String get title => row.title;
  @override
  String? get showId => row.mediaId?.toString();
  @override
  List<EpisodeNo> get episodes =>
      [for (final e in row.episodeList) (season: 0, number: e)];
  @override
  int? get sizeBytes => row.sizeBytes;
  @override
  String? get runBy => row.runBy;
}

/// Anime's tables, as the shared video engine asks for them.
class AnimeVideoStore implements VideoStore {
  AnimeVideoStore(this.episodes, {this.showTitle});

  final EpisodeRepository episodes;

  /// The show's title, for its folder and file names.
  final Future<String?> Function(int mediaId)? showTitle;

  static int _show(VideoRef r) => int.parse(r.showId);

  @override
  String get deviceId => episodes.deviceId;
  @override
  Future<String?> pref(String key) => episodes.repo.pref(key);
  @override
  Future<void> setPref(String key, String value) =>
      episodes.repo.setPref(key, value);

  @override
  String encodeRef(VideoRef ref) => '${ref.showId}|${ref.number}';

  @override
  VideoRef? decodeRef(String text) {
    final parts = text.split('|');
    final id = int.tryParse(parts.first);
    final ep = parts.length > 1 ? int.tryParse(parts[1]) : null;
    return id == null || ep == null ? null : animeRef(id, ep);
  }

  @override
  EpisodeNo? episodeIn(String fileName) => episodeNo(fileName);

  static EpisodeNo? episodeNo(String fileName) {
    final e = ReleaseName.parse(fileName).episode;
    return e == null ? null : (season: 0, number: e);
  }

  @override
  Future<String> placeFor(VideoRef ref, {required String fallback}) async {
    final title = safeName(await showTitle?.call(_show(ref)) ?? fallback);
    return p.join(title, '$title - ${ref.number.toString().padLeft(2, '0')}');
  }

  @override
  Future<List<VideoFile>> filesHere({bool inOwnFolders = false}) async => [
        for (final f in await episodes.filesHere(
            source: inOwnFolders ? EpisodeSource.folder : null))
          AnimeFile(f)
      ];

  @override
  Future<VideoFile?> fileHere(VideoRef ref) async {
    final f = await episodes.fileHere(_show(ref), ref.number);
    return f == null ? null : AnimeFile(f);
  }

  @override
  Future<Set<VideoRef>> filesAnywhere() async => {
        for (final f in await episodes.watchAllEpisodes().first)
          animeRef(f.mediaId, f.episode)
      };

  @override
  Future<void> addFile(
    VideoRef ref, {
    required String path,
    required int size,
    required EpisodeSource source,
    int? durationMs,
    String? releaseName,
  }) =>
      episodes.addEpisodeFile(
          mediaId: _show(ref),
          episode: ref.number,
          path: path,
          size: size,
          source: source,
          durationMs: durationMs,
          releaseName: releaseName);

  @override
  Future<void> removeFile(VideoRef ref) =>
      episodes.removeEpisodeFile(_show(ref), ref.number);

  @override
  Future<VideoPosition?> position(VideoRef ref) async {
    final w = await episodes.position(_show(ref), ref.number);
    return w == null
        ? null
        : (positionMs: w.positionMs, durationMs: w.durationMs);
  }

  @override
  Future<void> savePosition(VideoRef ref,
          {required int positionMs,
          required int durationMs,
          bool ended = false}) =>
      episodes.savePosition(_show(ref), ref.number,
          positionMs: positionMs, durationMs: durationMs, ended: ended);

  @override
  Future<List<VideoRequest>> requestsIn(Set<RequestState> states) async =>
      [for (final r in await episodes.requestsIn(states)) _AnimeDownload(r)];

  @override
  Future<VideoRequest?> request(String id) async {
    final r = await episodes.request(id);
    return r == null ? null : _AnimeDownload(r);
  }

  @override
  Future<void> updateRequest(
    String id, {
    RequestState? state,
    int? sizeBytes,
    int? doneBytes,
    String? error,
    bool clearError = false,
    String? runBy,
  }) =>
      episodes.updateRequest(id,
          state: state,
          sizeBytes: sizeBytes,
          doneBytes: doneBytes,
          error: error,
          clearError: clearError,
          runBy: runBy);

  @override
  Future<void> retryRequest(String id) => episodes.retryRequest(id);
  @override
  Future<void> removeRequest(String id) => episodes.removeRequest(id);

  @override
  Future<List<VideoFeed>> feeds() async => [
        for (final f in await episodes.feeds())
          (id: f.id, name: f.name, url: f.url, enabled: f.enabled)
      ];

  @override
  Future<void> feedChecked(String id, {required int matches, String? error}) =>
      episodes.feedChecked(id, matches: matches, error: error);
}
