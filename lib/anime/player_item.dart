/// What the anime player plays: an episode on this device, or the video of
/// an opening or ending, streamed.
sealed class PlayerItem {
  const PlayerItem(this.mediaId);

  /// The show, by its AniList id.
  final int mediaId;

  /// The page playing it. No address of a video is ever in it.
  String get route;

  /// Where leaving goes when nothing is under the player.
  String get backTo;
}

final class EpisodeItem extends PlayerItem {
  const EpisodeItem(super.mediaId, this.episode);
  final int episode;

  @override
  String get route => '/anime/play/$mediaId/$episode';
  @override
  String get backTo => '/anime/show/$mediaId';
}

final class ThemeVideoItem extends PlayerItem {
  const ThemeVideoItem(super.mediaId, this.themeId);

  /// AnimeThemes' id.
  final int themeId;

  @override
  String get route => '/anime/play/$mediaId/theme/$themeId';
  @override
  String get backTo => '/anime/show/$mediaId/music';
}
