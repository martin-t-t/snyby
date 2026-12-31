/// What the shared video engine (downloads, copies, folders, feeds and the
/// player) asks of a part: Anime or TV & Movies. Each part keeps its own
/// tables and answers through a [VideoStore]; the engine knows neither.
library;

/// Where a video file came from (plan 0.7.1).
/// `copy`: copied from another device, to play it here (0.7.8).
enum EpisodeSource { folder, link, feed, copy }

/// What a download is (plan 0.7.1, E4).
enum RequestKind { magnet, torrent, direct }

enum RequestState { waiting, downloading, done, failed, stopped }

/// An episode's place in its show. Anime has no seasons (each is a show of
/// its own): its season is 0. A movie is season 0, number 0.
typedef EpisodeNo = ({int season, int number});

/// One video of a part: an episode, or a movie.
class VideoRef {
  const VideoRef(this.showId, this.season, this.number);

  VideoRef.of(this.showId, EpisodeNo no)
      : season = no.season,
        number = no.number;

  /// The show's (or movie's) id in its part; also its folder's name for the
  /// copies from other devices.
  final String showId;
  final int season;
  final int number;

  EpisodeNo get no => (season: season, number: number);

  @override
  bool operator ==(Object other) =>
      other is VideoRef &&
      other.showId == showId &&
      other.season == season &&
      other.number == number;

  @override
  int get hashCode => Object.hash(showId, season, number);

  @override
  String toString() => season == 0
      ? '$showId episode $number'
      : '$showId season $season episode $number';
}

/// A video file on one of your devices.
abstract interface class VideoFile {
  String get deviceId;
  VideoRef get ref;
  String get path;
  int get size;
  int? get durationMs;

  /// Found in a folder of yours, where it stays: SnyBy did not put it there.
  bool get inOwnFolder;
  String? get releaseName;
}

/// Where you stopped in a video.
typedef VideoPosition = ({int positionMs, int durationMs});

/// A download asked for. Its fields are read from the row when used: one
/// odd row fails its own download, never the whole queue.
abstract interface class VideoRequest {
  String get id;
  RequestKind get kind;
  RequestState get state;
  String get link;
  String get title;

  /// Null: not linked to a show.
  String? get showId;

  /// Empty: everything in it.
  List<EpisodeNo> get episodes;
  int? get sizeBytes;

  /// The device that runs it.
  String? get runBy;
}

/// A feed you added.
typedef VideoFeed = ({String id, String name, String url, bool enabled});

/// One part's files, positions, downloads and feeds.
abstract interface class VideoStore {
  String get deviceId;
  Future<String?> pref(String key);
  Future<void> setPref(String key, String value);

  /// A video as kept in a device pref, and read back (null: unreadable).
  String encodeRef(VideoRef ref);
  VideoRef? decodeRef(String text);

  // ---- Names

  /// The episode a file's name says it is.
  EpisodeNo? episodeIn(String fileName);

  /// Where a finished file of [ref] goes in the part's folder, without its
  /// extension: `Show/Show - 06`. [fallback] names a show SnyBy doesn't
  /// know.
  Future<String> placeFor(VideoRef ref, {required String fallback});

  // ---- Files

  /// This device's files; [inOwnFolders]: only those found in your folders.
  Future<List<VideoFile>> filesHere({bool inOwnFolders = false});
  Future<VideoFile?> fileHere(VideoRef ref);

  /// Every video a device of yours has.
  Future<Set<VideoRef>> filesAnywhere();

  /// Records this device's file of [ref]; one already recorded for it is
  /// replaced.
  Future<void> addFile(
    VideoRef ref, {
    required String path,
    required int size,
    required EpisodeSource source,
    int? durationMs,
    String? releaseName,
  });

  /// Forgets this device's file (the file itself is the caller's business).
  Future<void> removeFile(VideoRef ref);

  // ---- Positions

  Future<VideoPosition?> position(VideoRef ref);
  Future<void> savePosition(VideoRef ref,
      {required int positionMs, required int durationMs, bool ended = false});

  // ---- Downloads

  /// The oldest first.
  Future<List<VideoRequest>> requestsIn(Set<RequestState> states);
  Future<VideoRequest?> request(String id);

  /// Moves a download on: only what is given changes. Progress
  /// ([sizeBytes], [doneBytes]) never overrules a stop or a removal made on
  /// another device.
  Future<void> updateRequest(
    String id, {
    RequestState? state,
    int? sizeBytes,
    int? doneBytes,
    String? error,
    bool clearError = false,
    String? runBy,
  });
  Future<void> retryRequest(String id);
  Future<void> removeRequest(String id);

  // ---- Feeds

  Future<List<VideoFeed>> feeds();
  Future<void> feedChecked(String id, {required int matches, String? error});
}
