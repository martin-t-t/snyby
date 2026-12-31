import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/device_kind.dart';
import '../../download/fetcher.dart';
import '../../library/missing_covers.dart';
import '../../providers.dart';
import '../widgets/uv_widgets.dart';

/// "Find missing covers" (every device). Kept for the app's life, so a run
/// outlives the page.
final missingCoversProvider = Provider<MissingCoverService>((ref) {
  final s = ref.watch(servicesProvider);
  return MissingCoverService(
    db: s.db,
    cache: ref.watch(coverCacheProvider),
    fetcher: s.downloads?.fetcher ?? IoFetcher(),
    musicBrainz: ref.watch(musicBrainzProvider),
    catalog: s.downloads?.catalog,
    jobsRoot: Directory(p.join(s.paths.appSupport, 'cover_jobs')),
  );
});

/// Covers for the songs this device downloads ([DownloadCovers]), listening
/// to the download queue as long as the shell shows.
final downloadCoversProvider = Provider<DownloadCovers?>((ref) {
  final queue = ref.watch(downloadsProvider)?.queue;
  if (queue == null) return null;
  final covers = DownloadCovers(
      repo: ref.watch(repoProvider), covers: ref.watch(missingCoversProvider));
  queue.onDownloaded = (song, trackId) =>
      unawaited(covers.add(song, trackId).then((found) {
        if (found && ref.mounted) {
          ref.read(coverEpochProvider.notifier).bump();
        }
      }));
  ref.onDispose(() => queue.onDownloaded = null);
  return covers;
});

/// Whether the song of [contentHash] has no cover on this device: "Find
/// cover" is offered then.
final coverMissingProvider =
    FutureProvider.autoDispose.family<bool, String>((ref, contentHash) async {
  ref.watch(coverEpochProvider);
  return !await ref.watch(coverCacheProvider).hasCover(contentHash);
});

/// For the song of [contentHash]: whether its cover is one the user picked
/// ("Find another cover"), and whether its file has a cover of its own
/// (read only when picked).
final pickedCoverProvider = FutureProvider.autoDispose
    .family<(bool, bool), String>((ref, contentHash) async {
  ref.watch(coverEpochProvider);
  final cache = ref.watch(coverCacheProvider);
  if (!await cache.chosen(contentHash)) return (false, false);
  return (true, await cache.fileCover(contentHash) != null);
});

/// Settings › Library row for [MissingCoverService].
class MissingCoverSettings extends ConsumerStatefulWidget {
  const MissingCoverSettings(
      {super.key, required this.service, this.musicLibrary = false});

  final MissingCoverService service;

  /// The iPhone's Music library is looked in first.
  final bool musicLibrary;

  @override
  ConsumerState<MissingCoverSettings> createState() =>
      _MissingCoverSettingsState();
}

class _MissingCoverSettingsState extends ConsumerState<MissingCoverSettings> {
  @override
  void initState() {
    super.initState();
    final running = widget.service.running;
    if (running != null) unawaited(_reportWhenDone(running));
  }

  Future<void> _start() => _reportWhenDone(widget.service.start());

  Future<void> _reportWhenDone(Future<MissingCoverProgress> run) async {
    final r = await run;
    if (!mounted) return;
    if (r.found > 0) refreshCovers(ref);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(r.found == 0
            ? 'No new cover found.'
            : '${plural(r.found, 'cover')} found.')));
  }

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<MissingCoverProgress?>(
          valueListenable: widget.service.progress,
          builder: (context, prog, _) {
            final running = prog != null && !prog.finished;
            return CardRow(
              label: 'Find missing covers',
              sub: running
                  ? 'Checking ${prog.done} of ${prog.total} songs · '
                      '${prog.found} found'
                  : widget.musicLibrary
                      ? 'For songs without a cover: ${DeviceKind.ownMusic} '
                          'first, then YouTube Music and MusicBrainz. '
                          'Files are not changed.'
                      : 'For songs without a cover: YouTube Music and '
                          'MusicBrainz. Files are not changed.',
              trailing: OutlinedButton(
                style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 14)),
                onPressed: running
                    ? widget.service.cancel
                    : () => unawaited(_start()),
                child: Text(running ? 'Stop' : 'Find'),
              ),
            );
          });
}
