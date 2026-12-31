import '../data/db/database.dart';
import '../data/repo/anime_repository.dart';
import '../data/repo/episode_repository.dart';
import 'feeds.dart';

/// Where an episode is for you (plan 0.7.1, Task 9; spec §7.2).
enum EpisodeWhere {
  /// On this device: Play.
  here,

  /// On another device (the iPhone sees "on your PC").
  elsewhere,

  /// Asked for, not done yet.
  downloading,

  /// A feed has it: Download.
  offered,

  /// Nowhere yet.
  none,
}

/// One row of the show page.
class EpisodeView {
  const EpisodeView({
    required this.episode,
    required this.watchedOnAniList,
    required this.aired,
    required this.next,
    this.fileHere,
    this.fileElsewhere,
    this.request,
    this.offer,
    this.watch,
  });

  final int episode;
  final bool watchedOnAniList;
  final bool aired;

  /// Your next episode (progress + 1, aired).
  final bool next;
  final AnimeEpisode? fileHere;
  final AnimeEpisode? fileElsewhere;
  final AnimeRequest? request;
  final FeedOffer? offer;
  final AnimeWatchData? watch;

  bool get watchedHere => watch?.watchedHere ?? false;

  EpisodeWhere get where => fileHere != null
      ? EpisodeWhere.here
      : request != null
          ? EpisodeWhere.downloading
          : fileElsewhere != null
              ? EpisodeWhere.elsewhere
              : offer != null
                  ? EpisodeWhere.offered
                  : EpisodeWhere.none;

  /// Where you stopped, when it's worth resuming.
  Duration? get resumeAt {
    final w = watch;
    if (w == null || w.watchedHere || w.positionMs < 5000) return null;
    return Duration(milliseconds: w.positionMs);
  }
}

/// Your progress in [show], counting the episodes that follow it and that
/// you finished in SnyBy, before AniList hears of them (offline, signed
/// out, or not saved there yet).
int progressWithWatched(AnimeShow show, Iterable<AnimeWatchData> positions) {
  final done = {
    for (final w in positions)
      if (w.mediaId == show.mediaId && w.watchedHere) w.episode
  };
  var p = show.progress;
  while (done.contains(p + 1)) {
    p++;
  }
  return p;
}

/// The rows for [show]: 1 to the last aired, plus the next to air.
List<EpisodeView> episodeViews({
  required AnimeShow show,
  required String deviceId,
  List<AnimeEpisode> files = const [],
  List<AnimeWatchData> positions = const [],
  List<AnimeRequest> requests = const [],
  List<FeedOffer> offers = const [],
}) {
  final aired = show.aired ?? show.progress;
  final last = show.nextEpisode ?? aired;
  final progress = progressWithWatched(show, positions);
  // By episode, the first of each: a long show has a thousand of them.
  final here = <int, AnimeEpisode>{};
  final elsewhere = <int, AnimeEpisode>{};
  for (final f in files) {
    (f.deviceId == deviceId ? here : elsewhere)
        .putIfAbsent(f.episode, () => f);
  }
  final asked = <int, AnimeRequest>{};
  for (final r in requests) {
    if (r.mediaId != show.mediaId) continue;
    final s = r.requestState;
    if (s != RequestState.waiting && s != RequestState.downloading) continue;
    for (final e in r.episodeList) {
      asked.putIfAbsent(e, () => r);
    }
  }
  final offered = <int, FeedOffer>{};
  for (final o in offers) {
    for (final e in o.episodes) {
      offered.putIfAbsent(e, () => o);
    }
  }
  final stopped = <int, AnimeWatchData>{};
  for (final w in positions) {
    stopped.putIfAbsent(w.episode, () => w);
  }

  return [
    for (var e = 1; e <= last; e++)
      EpisodeView(
        episode: e,
        watchedOnAniList: e <= show.progress,
        aired: e <= aired,
        next: e == progress + 1 && e <= aired,
        fileHere: here[e],
        fileElsewhere: elsewhere[e],
        request: asked[e],
        offer: offered[e],
        watch: stopped[e],
      ),
  ];
}

/// What a Watching card says about your next episode (spec §7.1): ready,
/// available, downloading, or nothing (the 0.7.0 chip then).
sealed class NextEpisode {
  const NextEpisode(this.episode);
  final int episode;
}

class NextReady extends NextEpisode {
  const NextReady(super.episode, {required this.here});

  /// On this device (else on another one).
  final bool here;

  @override
  bool operator ==(Object other) =>
      other is NextReady && other.episode == episode && other.here == here;

  @override
  int get hashCode => Object.hash(episode, here);
}

class NextDownloading extends NextEpisode {
  const NextDownloading(super.episode, this.share);

  /// 0..1, or null while the size is unknown.
  final double? share;

  @override
  bool operator ==(Object other) =>
      other is NextDownloading &&
      other.episode == episode &&
      other.share == share;

  @override
  int get hashCode => Object.hash(episode, share);
}

class NextAvailable extends NextEpisode {
  const NextAvailable(super.episode, this.offer);
  final FeedOffer offer;

  @override
  bool operator ==(Object other) =>
      other is NextAvailable &&
      other.episode == episode &&
      other.offer == offer;

  @override
  int get hashCode => Object.hash(episode, offer);
}

/// The state of [show]'s next episode, or null when there is none to
/// watch, or SnyBy knows nothing of it.
NextEpisode? nextEpisode({
  required AnimeShow show,
  required String deviceId,
  List<AnimeEpisode> files = const [],
  List<AnimeWatchData> positions = const [],
  List<AnimeRequest> requests = const [],
  List<FeedOffer> offers = const [],
}) {
  final e = progressWithWatched(show, positions) + 1;
  final aired = show.aired;
  if (aired == null || e > aired) return null;
  final mine = [for (final f in files) if (f.mediaId == show.mediaId && f.episode == e) f];
  if (mine.any((f) => f.deviceId == deviceId)) return NextReady(e, here: true);
  for (final r in requests) {
    if (r.mediaId == show.mediaId &&
        r.episodeList.contains(e) &&
        (r.requestState == RequestState.waiting ||
            r.requestState == RequestState.downloading)) {
      return NextDownloading(e, r.share);
    }
  }
  if (mine.isNotEmpty) return NextReady(e, here: false);
  for (final o in offers) {
    if (o.mediaId == show.mediaId && o.episodes.contains(e)) {
      return NextAvailable(e, o);
    }
  }
  return null;
}
