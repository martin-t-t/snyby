import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../anime/anime_providers.dart';
import '../../app/theme.dart';
import '../../core/kept_pictures.dart';
import '../../data/db/database.dart';
import '../../data/repo/anime_repository.dart';
import '../ink/figures.dart';
import '../widgets/fill_image.dart';

/// A show's cover: AniList's picture when there is one (D11), else ink
/// figures seeded by the title. A picture that fails to load falls back
/// to the figures.
class AnimeCover extends ConsumerWidget {
  const AnimeCover(
      {super.key,
      required this.show,
      required this.width,
      required this.height,
      this.radius = 10});

  final AnimeShow show;
  final double width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ground = _ground(show.color);
    Widget figures() => RepaintBoundary(
          child: CustomPaint(
              size: Size(width, height),
              painter: FigureCoverPainter(show.title)),
        );
    final url = show.coverUrl;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: width,
        height: height,
        child: url == null
            ? figures()
            : Image(
                image: FillImage(
                    KeptImage(url, ref.watch(animeCoversProvider)),
                    width: (width * dpr).round(),
                    height: (height * dpr).round()),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => figures(),
                frameBuilder: (_, child, frame, sync) =>
                    frame == null && !sync ? ColoredBox(color: ground) : child),
      ),
    );
  }

  /// AniList's cover colour, darkened like the shadow figures (D11).
  static Color _ground(String? hex) {
    final v = int.tryParse((hex ?? '').replaceFirst('#', ''), radix: 16);
    return v == null ? Uv.tint : Inks.dim(Color(0xFF000000 | v), .35);
  }
}

/// "2 to watch", "caught up", "finished" or "not on your list", with its
/// dot.
class AnimeStateChip extends StatelessWidget {
  const AnimeStateChip(this.show, {super.key});

  final AnimeShow show;

  /// The words and colour for [show].
  static (String, Color) of(AnimeShow show) {
    final eps = show.episodes;
    if (eps != null && show.progress >= eps) return ('finished', Uv.muted);
    if (!show.onList) return ('not on your list', Uv.muted);
    final n = show.toWatch;
    if (n > 0) return ('$n to watch', Inks.blue);
    return ('caught up', Uv.success);
  }

  @override
  Widget build(BuildContext context) {
    final (text, color) = of(show);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
      const SizedBox(width: 6),
      Flexible(
        child: Text(text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 12, fontWeight: FontWeight.w600, color: color)),
      ),
    ]);
  }
}

/// "ep 8 airs in 2 days", "finished airing", "airing".
String airingLine(AnimeShow show, DateTime now) {
  final at = show.nextAiring;
  if (show.nextEpisode != null && at != null) {
    final d = at.difference(now);
    final when = d.isNegative
        ? 'soon'
        : d.inHours < 1
            ? 'within the hour'
            : d.inHours < 24
                ? 'in ${d.inHours} h'
                : d.inDays == 1
                    ? 'tomorrow'
                    : 'in ${d.inDays} days';
    return 'ep ${show.nextEpisode} airs $when';
  }
  return switch (show.mediaStatus) {
    'FINISHED' => 'finished airing',
    'NOT_YET_RELEASED' => 'not aired yet',
    'HIATUS' => 'on hiatus',
    'CANCELLED' => 'cancelled',
    _ => 'airing',
  };
}

/// "ep 5 / 12 · 7 aired".
String progressLine(AnimeShow show) {
  final total = show.episodes == null ? '?' : '${show.episodes}';
  final aired = show.aired;
  return 'ep ${show.progress} / $total'
      '${aired == null || aired == show.episodes ? '' : ' · $aired aired'}';
}

/// Watched share of the show's episodes (or of those aired, when the count
/// isn't known yet).
double progressShare(AnimeShow show) {
  final total = show.episodes ?? show.aired;
  if (total == null || total <= 0) return 0;
  return (show.progress / total).clamp(0.0, 1.0);
}

/// Shows with episodes to watch first, then as AniList ordered them (most
/// recently updated first).
List<AnimeShow> watchOrder(List<AnimeShow> shows) {
  final indexed = shows.indexed.toList()
    ..sort((a, b) {
      final ta = a.$2.toWatch > 0 ? 0 : 1, tb = b.$2.toWatch > 0 ? 0 : 1;
      return ta != tb ? ta - tb : a.$1 - b.$1;
    });
  return [for (final (_, s) in indexed) s];
}

/// The AniList page of a show.
Uri aniListPage(int mediaId) => Uri.https('anilist.co', '/anime/$mediaId');
