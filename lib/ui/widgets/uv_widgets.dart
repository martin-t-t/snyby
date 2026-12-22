import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/device_kind.dart';
import '../ink/figures.dart';
import 'app_logo.dart';
import 'cover_art.dart';

export 'cover_art.dart';

/// Breakpoint between the phone and desktop layouts.
const double kWideLayout = 720;

/// A phone or handheld held sideways is wide from here: its sidebar is only
/// [kRailWidth], so its pages keep as much room as a small PC window's.
const double kWideHandheld = 600;

/// The sidebar with icons only, on phones and handhelds held sideways.
const double kRailWidth = 64;

bool isWide(BuildContext context) {
  final s = MediaQuery.sizeOf(context);
  return s.width >= kWideLayout ||
      (DeviceKind.isPhone && s.width >= kWideHandheld && s.width > s.height);
}

/// The wide layout on a small screen (the AYN Thor, a phone held sideways):
/// icons only in the sidebar, lower headers, denser lists.
bool isCompactWide(BuildContext context) =>
    DeviceKind.isPhone && isWide(context);

/// Page padding: 24/28 on desktop, 16/20 on phone.
EdgeInsets pagePadding(BuildContext context) => isCompactWide(context)
    ? const EdgeInsets.fromLTRB(20, 14, 20, 16)
    : isWide(context)
        ? const EdgeInsets.fromLTRB(28, 24, 28, 24)
        : const EdgeInsets.fromLTRB(20, 16, 20, 16);

/// Icon toggle style: muted when off, accent text colour when selected.
final ButtonStyle uvToggleStyle = ButtonStyle(
  foregroundColor: WidgetStateProperty.resolveWith(
      (s) => s.contains(WidgetState.selected) ? Uv.accentText : Uv.muted),
);

/// Round icon button with a 1 px border (Ultraviolet `ib(..., border=True)`).
final ButtonStyle uvOutlinedIconStyle = IconButton.styleFrom(
  foregroundColor: Uv.muted,
  side: const BorderSide(color: Uv.border),
  minimumSize: const Size.square(40),
);

/// Large page title: light, widely spaced serif.
class PageTitle extends StatelessWidget {
  const PageTitle(this.text, {super.key, this.size = 34, this.maxLines = 1});

  final String text;
  final double size;
  final int maxLines;

  @override
  Widget build(BuildContext context) => Text(text,
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      // Already large: it grows with the text size, but less (at most
      // 1.4x), so it doesn't push the page's content off the screen.
      textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.4),
      style: serifTitle(size));
}

/// Section title: serif, never below 20 px.
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.size = 22});

  final String text;
  final double size;

  @override
  Widget build(BuildContext context) => Text(text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: serifTitle(size < 20 ? 20 : size,
          weight: FontWeight.w400, spacing: 0.06));
}

/// Small upper-case label above a title ("ALBUM", "NOW PLAYING").
class Eyebrow extends StatelessWidget {
  const Eyebrow(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Text(text.toUpperCase(),
      style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          letterSpacing: 1.2,
          color: Uv.muted));
}

/// Muted secondary text.
class MutedText extends StatelessWidget {
  const MutedText(this.text, {super.key, this.size = 13, this.maxLines});

  final String text;
  final double size;
  final int? maxLines;

  @override
  Widget build(BuildContext context) => Text(text,
      maxLines: maxLines,
      overflow: maxLines == null ? null : TextOverflow.ellipsis,
      style: TextStyle(fontSize: size, color: Uv.muted));
}

/// Surface card with a 1 px border and 14 px corners.
class UvCard extends StatelessWidget {
  const UvCard(
      {super.key,
      required this.children,
      this.padding = const EdgeInsets.all(20),
      this.gap = 14});

  final List<Widget> children;
  final EdgeInsets padding;
  final double gap;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: Uv.surface,
        border: Border.all(color: Uv.border),
        borderRadius: BorderRadius.circular(Uv.radiusCard),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (i, c) in children.indexed) ...[
            if (i > 0) SizedBox(height: gap),
            c,
          ],
        ],
      ),
    );
  }
}

/// A row inside a card, with a top divider: label (+ optional sub) | trailing.
class CardRow extends StatelessWidget {
  const CardRow(
      {super.key, required this.label, this.sub, this.trailing, this.onTap});

  final String label;
  final String? sub;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final row = Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: Uv.border))),
      child: Row(children: [
        Expanded(
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(fontSize: 14)),
                if (sub != null) MutedText(sub!, size: 12),
              ]),
        ),
        if (trailing != null) ...[const SizedBox(width: 16), trailing!],
      ]),
    );
    return onTap == null ? row : InkWell(onTap: onTap, child: row);
  }
}

/// "‹ Albums" link back to the parent page.
class BackLink extends StatelessWidget {
  const BackLink(this.label, {super.key, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        style: TextButton.styleFrom(
          foregroundColor: Uv.muted,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          textStyle: const TextStyle(
              fontFamily: Uv.bodyFont, fontSize: 14, fontWeight: FontWeight.w500),
        ),
        onPressed: onTap,
        icon: const Icon(Icons.chevron_left_rounded, size: 20),
        label: Text(label),
      ),
    );
  }
}

/// A page whose item isn't here (an old link, or deleted on another
/// device): says so, with the way back.
class NotFoundView extends StatelessWidget {
  const NotFoundView(this.message,
      {super.key, required this.back, required this.onBack});

  final String message;

  /// The back link's label, e.g. "Watching".
  final String back;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return ListView(padding: pagePadding(context), children: [
      BackLink(back, onTap: onBack),
      const SizedBox(height: 32),
      Center(child: MutedText(message, size: 14)),
    ]);
  }
}

/// The shell's sections, in the router's branch order (lib/app/router.dart).
const sectionPaths = [
  '/library',
  '/search',
  '/import',
  '/downloads',
  '/stats',
  '/sync',
  '/settings',
  '/anime',
  '/anime/downloads',
  '/anime/files',
  '/anime/sync',
];

/// Shows the section at [path] as it was left (its page, scroll and state),
/// or its first page when it is already showing. Outside the shell (tests),
/// a plain `go`.
void goSection(BuildContext context, String path,
    {StatefulNavigationShell? shell}) {
  final i = sectionPaths.indexOf(path);
  if (i >= 0 && shell != null) {
    shell.goBranch(i, initialLocation: i == shell.currentIndex);
    return;
  }
  final state = i < 0 ? null : StatefulNavigationShell.maybeOf(context);
  if (state == null) {
    context.go(path);
    return;
  }
  state.goBranch(i, initialLocation: i == state.widget.currentIndex);
}

/// Back to the page below, or to [fallback] when there is none.
void backTo(BuildContext context, String fallback) {
  if (context.canPop()) {
    context.pop();
  } else {
    context.go(fallback);
  }
}

/// Generated cover for music without artwork (0.6.0): two ink figures
/// whose overlap prints a third colour, on an ink ground with shadow
/// figures ([FigureCoverPainter]). The inks and layout come from [seed].
class CoverPlaceholder extends StatelessWidget {
  const CoverPlaceholder(
      {super.key, required this.size, this.radius = 10, this.seed = ''});

  final double size;
  final double radius;
  final String seed;

  @override
  Widget build(BuildContext context) {
    final r = radius.clamp(0, size / 4).toDouble();
    return ClipRRect(
      borderRadius: BorderRadius.circular(r),
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size.square(size),
          painter: FigureCoverPainter(seed, shadows: size >= 48),
        ),
      ),
    );
  }
}

/// Full-resolution cover art for [contentHash] (decoded at display size)
/// when the file has one, else its thumbnail (its album's, by [albumKey]),
/// else a placeholder seeded with [seed]. Reads the file: use for single
/// covers (player, album header), not for every row of a long list.
class Artwork extends ConsumerWidget {
  const Artwork(
      {super.key,
      required this.contentHash,
      required this.seed,
      required this.size,
      this.albumKey,
      this.radius = 10});

  final String? contentHash;
  final String seed;
  final double size;
  final double radius;

  /// Songs sharing a cover (`CoverCache.albumKey`).
  final String? albumKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hash = contentHash;
    final bytes =
        hash == null ? null : ref.watch(coverFullProvider(hash)).value;
    if (bytes == null) {
      return hash == null
          ? CoverPlaceholder(size: size, radius: radius, seed: seed)
          : CoverThumb(
              contentHash: hash,
              albumKey: albumKey,
              seed: seed,
              size: size,
              radius: radius);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Image.memory(bytes,
          width: size,
          height: size,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
          errorBuilder: (_, _, _) =>
              CoverPlaceholder(size: size, radius: radius, seed: seed)),
    );
  }
}

/// Round artist avatar with the artist's initial.
class ArtistAvatar extends StatelessWidget {
  const ArtistAvatar({super.key, required this.name, required this.size});

  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    // Light inks only: the initial must stand out on night navy.
    const inks = [Uv.pink, Uv.orange, Color(0xFFF2C14E), Color(0xFF4FB3A9),
        Color(0xFF9B7BE8), Uv.link];
    const bg = Uv.tint;
    final fg = inks[seedHash(name) % inks.length];
    final initial = name.trim().isEmpty ? '?' : name.trim()[0].toUpperCase();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
      child: Text(initial,
          style: TextStyle(
              fontFamily: Uv.titleFont,
              fontSize: size * 0.4,
              fontWeight: FontWeight.w500,
              color: fg)),
    );
  }
}

/// Grid/row tile: square cover, title, muted subtitle.
///
/// The hover and press feedback is drawn on the cover itself (it darkens,
/// following its rounded or round shape, and sinks when pressed): an ink
/// highlight would be painted under the opaque cover and show only as a
/// grey box around the text.
class CoverTile extends StatefulWidget {
  const CoverTile(
      {super.key,
      required this.cover,
      required this.title,
      required this.subtitle,
      required this.onTap,
      this.trailing});

  final Widget cover;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  State<CoverTile> createState() => _CoverTileState();
}

class _CoverTileState extends State<CoverTile> {
  var _hover = false;
  var _focus = false;
  var _pressed = false;

  @override
  Widget build(BuildContext context) {
    final lit = _hover || _focus;
    final shade = _pressed ? 0x59 : (lit ? 0x33 : 0);
    // Pressed, the cover sinks a little (never grows: a strip clips it).
    final scale = _pressed ? 0.97 : 1.0;
    return InkWell(
      onTap: widget.onTap,
      onHover: (v) => setState(() => _hover = v),
      onFocusChange: (v) => setState(() => _focus = v),
      onHighlightChanged: (v) => setState(() => _pressed = v),
      mouseCursor: SystemMouseCursors.click,
      // No ink: the feedback is on the cover (see above).
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      splashFactory: NoSplash.splashFactory,
      child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AnimatedScale(
              scale: scale,
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOut,
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: shade / 255),
                duration: const Duration(milliseconds: 140),
                builder: (context, a, child) => a == 0
                    ? child!
                    : ColorFiltered(
                        // Only where the cover is opaque: keeps its corners.
                        colorFilter: ColorFilter.mode(
                            Colors.black.withValues(alpha: a),
                            BlendMode.srcATop),
                        child: child),
                child: widget.cover,
              ),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 14, fontWeight: FontWeight.w600)),
                      if (widget.subtitle.isNotEmpty)
                        MutedText(widget.subtitle, size: 12, maxLines: 1),
                    ]),
              ),
              ?widget.trailing,
            ]),
          ]),
    );
  }
}

/// Grid of [CoverTile]s whose covers fill the column width.
class CoverGrid extends StatelessWidget {
  const CoverGrid(
      {super.key,
      required this.itemCount,
      required this.itemBuilder,
      this.padding = EdgeInsets.zero});

  final int itemCount;

  /// Builds tile [i] given the cover size.
  final Widget Function(BuildContext context, int i, double coverSize)
      itemBuilder;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final wide = isWide(context);
    final gap = wide ? 20.0 : 16.0;
    return LayoutBuilder(builder: (context, c) {
      final inner = c.maxWidth - padding.horizontal;
      final cols = wide ? (inner / 196).floor().clamp(2, 8) : 2;
      final coverSize = (inner - gap * (cols - 1)) / cols;
      return GridView.builder(
        padding: padding,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: cols,
          crossAxisSpacing: gap,
          mainAxisSpacing: gap,
          // Cover + 8 + the taller of two text lines and a trailing menu
          // button (44 px, 48 on touch screens).
          mainAxisExtent: coverSize + 60,
        ),
        itemCount: itemCount,
        itemBuilder: (context, i) => itemBuilder(context, i, coverSize),
      );
    });
  }
}

/// Header of a detail page (album, artist, playlist): cover beside the
/// title on desktop, stacked on phone, then the action buttons.
class DetailHero extends StatelessWidget {
  const DetailHero(
      {super.key,
      required this.cover,
      required this.kind,
      required this.title,
      required this.meta,
      required this.actions});

  /// Builds the cover at the given size.
  final Widget Function(double size) cover;
  final String kind;
  final String title;
  final String meta;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final wide = isWide(context);
    final text = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Eyebrow(kind),
          const SizedBox(height: 10),
          PageTitle(title, size: wide ? 44 : 28, maxLines: 2),
          const SizedBox(height: 10),
          MutedText(meta, size: 14, maxLines: 2),
          const SizedBox(height: 16),
          Wrap(
              spacing: 10,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: actions),
        ]);
    if (!wide) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Center(child: cover(180)),
        const SizedBox(height: 20),
        text,
      ]);
    }
    return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
      cover(220),
      const SizedBox(width: 28),
      Expanded(child: text),
    ]);
  }
}

/// Play + Shuffle pills used in detail headers.
List<Widget> playShuffleActions(
    {required VoidCallback? onPlay, required VoidCallback? onShuffle}) => [
      FilledButton.icon(
          onPressed: onPlay,
          icon: const Icon(Icons.play_arrow_rounded),
          label: const Text('Play')),
      OutlinedButton.icon(
          onPressed: onShuffle,
          icon: const Icon(Icons.shuffle_rounded, size: 18),
          label: const Text('Shuffle')),
    ];

/// "3 h 12 min" / "18 min" total for a list of durations in ms.
String formatTotal(Iterable<int> durationsMs) {
  final total = Duration(
      milliseconds: durationsMs.fold<int>(0, (a, b) => a + b));
  final h = total.inHours;
  final m = total.inMinutes % 60;
  return h > 0 ? '$h h $m min' : '${total.inMinutes} min';
}

String plural(int n, String word) => '$n $word${n == 1 ? '' : 's'}';

/// Round accent play/pause button (flat ink, Black paper).
class PlayPauseButton extends StatelessWidget {
  const PlayPauseButton(
      {super.key,
      required this.playing,
      required this.onPressed,
      this.size = 40,
      this.autofocus = false});

  final bool playing;
  final VoidCallback onPressed;
  final double size;

  /// The page's first focus, for a handheld's buttons.
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
        dimension: size,
        child: IconButton(
          autofocus: autofocus,
          tooltip: playing ? 'Pause' : 'Play',
          padding: EdgeInsets.zero,
          style: IconButton.styleFrom(
            backgroundColor: Uv.accent,
            foregroundColor: Uv.onAccent,
            minimumSize: Size.square(size),
          ),
          iconSize: size * 0.5,
          icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
          onPressed: onPressed,
        ),
    );
  }
}

/// Brand mark: the app logo + "SnyBy" in the title font.
class SnyByBrand extends StatelessWidget {
  const SnyByBrand({super.key});

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      const AppLogo(size: 26),
      const SizedBox(width: 10),
      Text('SnyBy',
          style: serifTitle(22, weight: FontWeight.w500, spacing: 0.2)),
    ]);
  }
}
