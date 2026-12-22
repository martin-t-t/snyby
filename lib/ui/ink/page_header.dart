import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../parts/part_picker.dart';
import '../widgets/uv_widgets.dart';
import 'texture.dart';
import 'trio.dart';

/// A section's header (0.6.0): the title in the light serif, a lower-case
/// italic line under it, the three figures on the right and the tiny-text
/// texture behind, over a hairline. [actions] sit at the right, after the
/// figures.
class PageHeader extends StatelessWidget {
  const PageHeader(
      {super.key,
      required this.title,
      this.subtitle,
      this.actions = const [],
      this.padding});

  final String title;
  final String? subtitle;
  final List<Widget> actions;

  /// Defaults to the page's padding (with the top), no bottom.
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) {
    final wide = isWide(context);
    final pad = padding ?? pagePadding(context).copyWith(bottom: 0);
    // Kept low (0.7.10) so the page itself gets the room, lower still on a
    // small screen held sideways (the AYN Thor).
    final roomy = wide && !isCompactWide(context);
    final trioH = roomy ? 56.0 : 40.0;
    final maxTop = roomy ? 16.0 : 10.0;
    final top = pad.top < maxTop ? pad.top : maxTop;
    return InkTexture(
      child: DecoratedBox(
        decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Uv.border))),
        child: Padding(
          padding: EdgeInsets.fromLTRB(pad.left, top, pad.right, 0),
          child: LayoutBuilder(builder: (context, c) {
            // With buttons, the figures need room: a phone with two or
            // more buttons, or a narrow window, leaves them out.
            final figures = actions.isEmpty ||
                (wide ? c.maxWidth >= 720 : actions.isEmpty);
            return Row(
                crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(bottom: roomy ? 12 : 8),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      PageTitle(title, size: roomy ? 34 : 28),
                      if (subtitle != null) ...[
                        const SizedBox(height: 2),
                        Text(subtitle!.toLowerCase(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textScaler: MediaQuery.textScalerOf(context)
                                .clamp(maxScaleFactor: 1.6),
                            style: serifSub(roomy ? 15 : 14)),
                      ],
                    ]),
              ),
            ),
            if (figures)
              ExcludeSemantics(
                  child: FigureTrio(width: trioH * 1.6, height: trioH)),
            if (actions.isNotEmpty) ...[
              SizedBox(width: wide ? 24 : 12),
              Padding(
                padding: EdgeInsets.only(bottom: roomy ? 12 : 8),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  for (final (i, a) in actions.indexed) ...[
                    if (i > 0) const SizedBox(width: 8),
                    a,
                  ],
                ]),
              ),
            ],
            // The phone has no sidebar: the part switcher stays at the
            // screen's top right on every page (the shell draws it); the
            // header leaves its room free.
            if (!wide) const SizedBox(width: PartSwitcher.phoneSlot),
          ]);
          }),
        ),
      ),
    );
  }
}
