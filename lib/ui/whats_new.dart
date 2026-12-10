import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/changelog.dart';
import '../app/theme.dart';
import '../app/updates.dart';
import '../core/version.dart';
import 'ink/texture.dart';
import 'ink/trio.dart';
import 'update/update_banner.dart';
import 'widgets/uv_widgets.dart';

/// The bundled `CHANGELOG.md`, newest version first.
final changelogProvider = FutureProvider<List<ChangelogEntry>>((ref) async =>
    parseChangelog(await rootBundle.loadString('CHANGELOG.md')));

/// "What's new": a dialog on the PC, a sheet on the phone.
Future<void> showWhatsNew(BuildContext context) {
  if (isWide(context)) {
    return showDialog<void>(
        context: context,
        builder: (context) => Dialog(
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6),
                  side: const BorderSide(color: Uv.border)),
              child: ConstrainedBox(
                  constraints:
                      const BoxConstraints(maxWidth: 640, maxHeight: 720),
                  child: const WhatsNew()),
            ));
  }
  return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.88,
          child: const WhatsNew()));
}

class WhatsNew extends ConsumerWidget {
  const WhatsNew({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final wide = isWide(context);
    final entries = ref.watch(changelogProvider).value ?? const [];
    final pad = wide ? 32.0 : 20.0;
    return ColoredBox(
      color: Uv.surface,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkTexture(
          child: Container(
            height: wide ? 170 : 140,
            padding: EdgeInsets.fromLTRB(pad, 0, pad - 8, 0),
            decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: Uv.border))),
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 22),
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        PageTitle('What’s new', size: wide ? 46 : 34),
                        const SizedBox(height: 4),
                        Text('snyby · version $appVersion',
                            style: serifSub(wide ? 18 : 16)),
                      ]),
                ),
              ),
              ExcludeSemantics(
                  child: FigureTrio(
                      width: wide ? 190 : 110, height: wide ? 130 : 80)),
            ]),
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: EdgeInsets.fromLTRB(pad, 4, pad, 12),
            itemCount: entries.length,
            separatorBuilder: (_, _) => const Divider(),
            itemBuilder: (context, i) =>
                _Entry(entries[i], current: entries[i].version == appVersion),
          ),
        ),
        Container(
          padding: EdgeInsets.fromLTRB(pad - 8, 10, pad, wide ? 14 : 28),
          decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: Uv.border))),
          child: Row(children: [
            // The release pages open in the browser on Windows only.
            if (Platform.isWindows)
              TextButton(
                  onPressed: () =>
                      unawaited(openReleasePage(UpdateService.releasesPage)),
                  child: Text('all releases on github',
                      style: serifSub(16, color: Uv.link))),
            const Spacer(),
            FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Got it')),
          ]),
        ),
      ]),
    );
  }
}

class _Entry extends StatelessWidget {
  const _Entry(this.e, {required this.current});

  final ChangelogEntry e;
  final bool current;

  @override
  Widget build(BuildContext context) {
    final wide = isWide(context);
    final head = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(e.version, style: serifTitle(26, weight: FontWeight.w400, spacing: 0.08)),
      if (e.date.isNotEmpty) Text(e.date.toLowerCase(), style: serifSub(15)),
    ]);
    final body = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (current)
        Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
              color: Uv.accent, borderRadius: BorderRadius.circular(10)),
          child: const Text('YOU HAVE THIS',
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.8,
                  color: Uv.onAccent)),
        ),
      for (final item in e.items)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Padding(
                padding: EdgeInsets.only(top: 8, right: 10),
                child: SizedBox.square(
                    dimension: 5,
                    child: DecoratedBox(
                        decoration: BoxDecoration(
                            color: Uv.muted, shape: BoxShape.circle)))),
            Expanded(
                child: Text(item,
                    style: const TextStyle(fontSize: 14, height: 1.45))),
          ]),
        ),
    ]);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: wide
          ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 130, child: head),
              Expanded(child: body),
            ])
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              head,
              const SizedBox(height: 8),
              body,
            ]),
    );
  }
}
