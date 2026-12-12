import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../library/hd_covers.dart';
import '../../providers.dart';
import '../widgets/uv_widgets.dart';

/// "Get HD covers for downloaded songs" (PC): null where files cannot be
/// written. Kept for the app's life, so a batch outlives the page.
final hdCoversProvider = Provider<HdCoverService?>((ref) {
  final d = ref.watch(servicesProvider).downloads;
  final w = d?.fileTags;
  if (d == null || w == null) return null;
  final cache = ref.watch(coverCacheProvider);
  return HdCoverService(
    db: w.db,
    fetcher: d.fetcher,
    writer: w,
    runner: w.runner,
    ffmpeg: w.ffmpeg,
    jobsRoot: w.jobsRoot,
    currentCover: cache.fileCover,
  );
});

/// Settings › Library row for [HdCoverService].
class HdCoverSettings extends ConsumerStatefulWidget {
  const HdCoverSettings({super.key, required this.service});

  final HdCoverService service;

  @override
  ConsumerState<HdCoverSettings> createState() => _HdCoverSettingsState();
}

class _HdCoverSettingsState extends ConsumerState<HdCoverSettings> {
  @override
  void initState() {
    super.initState();
    final running = widget.service.running;
    if (running != null) unawaited(_reportWhenDone(running));
  }

  Future<void> _start() => _reportWhenDone(widget.service.start());

  Future<void> _reportWhenDone(Future<HdCoverProgress> batch) async {
    final p = await batch;
    if (!mounted) return;
    if (p.updated > 0) refreshCovers(ref);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text([
      '${plural(p.updated, 'cover')} updated.',
      if (p.failed > 0)
        '${plural(p.failed, 'file')} could not be updated; see the logs.',
    ].join(' '))));
  }

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<HdCoverProgress?>(
          valueListenable: widget.service.progress,
          builder: (context, p, _) {
            final running = p != null && !p.finished;
            return CardRow(
              label: 'Get HD covers for downloaded songs',
              sub: running
                  ? 'Checking ${p.done} of ${p.total} songs · '
                      '${p.updated} updated'
                  : 'Fetches the large version of the cover of songs '
                      'downloaded from YouTube Music, and writes it into '
                      'their files.',
              trailing: OutlinedButton(
                style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 14)),
                onPressed: running
                    ? widget.service.cancel
                    : () => unawaited(_start()),
                child: Text(running ? 'Stop' : 'Get'),
              ),
            );
          });
}
