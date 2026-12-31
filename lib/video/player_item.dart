import 'video_store.dart';

/// What the player plays: a video on this device, or the video of an
/// opening or ending, streamed.
sealed class PlayerItem {
  const PlayerItem();

  /// The page playing it. No address of a video is ever in it.
  String get route;

  /// Where leaving goes when nothing is under the player.
  String get backTo;
}

/// A video of a part, on this device: where you stop is saved, and it
/// counts as watched at its end.
sealed class VideoItem extends PlayerItem {
  const VideoItem();

  VideoRef get video;

  /// "episode", for the messages.
  String get what;

  /// "Episode 3", and "E3" in a screenshot's name.
  String get label;
  String get shortLabel;

  /// The one after it, whether it is here or not.
  VideoItem? get next;

  /// Device prefs keeping your track choices, per show.
  String get subtitlePref;
  String get audioPref;
}

final class EpisodeItem extends VideoItem {
  const EpisodeItem(this.mediaId, this.episode);

  /// The show, by its AniList id.
  final int mediaId;
  final int episode;

  @override
  String get route => '/anime/play/$mediaId/$episode';
  @override
  String get backTo => '/anime/show/$mediaId';
  @override
  VideoRef get video => VideoRef('$mediaId', 0, episode);
  @override
  String get what => 'episode';
  @override
  String get label => 'Episode $episode';
  @override
  String get shortLabel => 'E$episode';
  @override
  VideoItem get next => EpisodeItem(mediaId, episode + 1);
  @override
  String get subtitlePref => 'anime_sub_$mediaId';
  @override
  String get audioPref => 'anime_audio_$mediaId';
}

final class ThemeVideoItem extends PlayerItem {
  const ThemeVideoItem(this.mediaId, this.themeId);

  /// The show, by its AniList id.
  final int mediaId;

  /// AnimeThemes' id.
  final int themeId;

  @override
  String get route => '/anime/play/$mediaId/theme/$themeId';
  @override
  String get backTo => '/anime/show/$mediaId/music';
}
