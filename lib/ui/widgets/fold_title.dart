import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../providers.dart';

/// The sections of a page you folded, on this device. Null until read.
final foldedSectionsProvider =
    NotifierProvider<FoldedSections, Set<String>?>(FoldedSections.new);

class FoldedSections extends Notifier<Set<String>?> {
  static const prefKey = 'folded_sections';

  @override
  Set<String>? build() {
    unawaited(_load());
    return null;
  }

  Future<void> _load() async {
    var saved = '';
    try {
      saved = await ref.read(repoProvider).pref(prefKey) ?? '';
    } on Object {
      // Unreadable: everything is open.
    }
    if (!ref.mounted || state != null) return;
    state = {
      for (final s in saved.split(','))
        if (s.isNotEmpty) s
    };
  }

  /// Folds [section], or opens it again.
  Future<void> toggle(String section) async {
    final next = {...?state};
    if (!next.remove(section)) next.add(section);
    state = next;
    await ref.read(repoProvider).setPref(prefKey, next.join(','));
  }
}

/// A section's title that folds it: a click, or the D-pad's button. What it
/// holds is the page's to leave out while it is folded.
class FoldTitle extends ConsumerWidget {
  const FoldTitle(
      {super.key,
      required this.section,
      required this.title,
      this.count});

  final String section;
  final Widget title;

  /// How many things it hides, shown while folded.
  final int? count;

  /// Whether [section] is open. While that is still being read it isn't,
  /// so a folded section never flashes open.
  static bool isOpen(WidgetRef ref, String section) => ref.watch(
      foldedSectionsProvider.select((s) => s != null && !s.contains(section)));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = isOpen(ref, section);
    final n = count;
    return Semantics(
      expanded: open,
      child: Tooltip(
        message: open ? 'Minimize' : 'Show',
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => unawaited(
              ref.read(foldedSectionsProvider.notifier).toggle(section)),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(
                  open
                      ? Icons.expand_more_rounded
                      : Icons.chevron_right_rounded,
                  size: 20,
                  color: Uv.muted),
              const SizedBox(width: 6),
              Flexible(child: title),
              if (!open && n != null) ...[
                const SizedBox(width: 10),
                Text('$n',
                    style: const TextStyle(fontSize: 13, color: Uv.muted)),
              ],
              const SizedBox(width: 6),
            ]),
          ),
        ),
      ),
    );
  }
}
