import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../data/db/database.dart';
import '../../data/db/tables.dart';
import '../../download/download_queue.dart';
import '../../download/youtube_downloader.dart' show DownloadErrorKind;
import '../../providers.dart';
import '../search/search_widgets.dart';
import '../sync/sync_format.dart' show formatBytes;
import '../widgets/uv_widgets.dart';
import '../ink/kit.dart';
import '../ink/page_header.dart';

/// What is downloading, waiting, not found and done (mockup UV-D-Downloads).
class DownloadsPage extends ConsumerWidget {
  const DownloadsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = ref.watch(downloadsProvider);
    final queue = d?.queue;
    final state = ref.watch(queueStateProvider).value ?? const QueueState();
    final wanted = ref.watch(wantedSongsProvider).value ?? const [];
    final activeIds = {for (final a in state.active) a.song.id};
    final waiting = [
      for (final w in wanted)
        if ((w.state == WantedState.wanted ||
                w.state == WantedState.downloading) &&
            !activeIds.contains(w.id))
          w,
    ]..sort((a, b) => a.addedAt.compareTo(b.addedAt));
    final notFound =
        wanted.where((w) => w.state == WantedState.notFound).toList();
    final done = wanted
        .where((w) => w.state == WantedState.resolved)
        .take(30)
        .toList();

    Future<void> cancel(WantedSong w) async {
      if (queue != null) {
        await queue.cancel(w.id);
      } else {
        await ref.read(repoProvider).removeWanted(w.id);
      }
    }

    final until = state.pausedUntil;
    final at = until == null
        ? ''
        : TimeOfDay.fromDateTime(until.toLocal()).format(context);
    final banner = state.needsUser
        ? 'YouTube keeps asking SnyBy to slow down. Resume when you want to '
            'try again.'
        : until == null
            ? null
            : state.pausedFor == DownloadErrorKind.network
                ? 'Could not reach YouTube. Downloads resume by themselves '
                    'at $at.'
                : 'YouTube asked SnyBy to slow down. Downloads resume by '
                    'themselves at $at.';
    // yt-dlp's own words, so a real bot check can be told from the rest.
    final reason = banner == null ? null : state.reason;

    return Scaffold(
      body: ListView(padding: pagePadding(context), children: [
        // On the phone Downloads opens from Search, which has no tab of its own here.
        if (!isWide(context))
          BackLink('Search', onTap: () => goSection(context, '/search')),
        PageHeader(
          title: 'Downloads',
          padding: EdgeInsets.zero,
          actions: [
          if (queue != null)
            OutlinedButton.icon(
              onPressed: state.paused ? queue.resume : queue.pause,
              icon: Icon(
                  state.paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                  size: 18),
              label: Text(state.paused ? 'Resume' : 'Pause all'),
            ),
        ]),
        const SizedBox(height: 14),
        Wrap(spacing: 8, runSpacing: 8, children: [
          _Count('Downloading', state.active.length),
          _Count(queue == null ? 'Waiting for a device' : 'Queued', waiting.length),
          _Count('Not found', notFound.length),
        ]),
        if (banner != null) ...[
          const SizedBox(height: 16),
          UvCard(padding: const EdgeInsets.all(14), children: [
            Row(children: [
              const Icon(Icons.hourglass_top_rounded, color: Uv.accentText, size: 20),
              const SizedBox(width: 10),
              Expanded(child: Text(banner, style: const TextStyle(fontSize: 13))),
            ]),
            if (reason != null)
              SelectableText(
                  reason.length > 400 ? '${reason.substring(0, 400)}…' : reason,
                  style: const TextStyle(
                      fontFamily: 'monospace', fontSize: 12, color: Uv.muted)),
          ]),
        ],
        if (queue == null && waiting.isNotEmpty) ...[
          const SizedBox(height: 16),
          const MutedText(
              'This device does not download yet: your PC downloads these '
              'songs next time it is on, and they arrive through sync.',
              size: 13),
        ],
        if (state.active.isNotEmpty) ...[
          const SizedBox(height: 22),
          const SectionTitle('Now'),
          for (final a in state.active)
            _Row(
              song: a.song,
              detail: _progress(a),
              fraction: a.progress?.fraction,
              trailing: IconButton(
                  tooltip: 'Cancel',
                  color: Uv.muted,
                  icon: const Icon(Icons.close_rounded, size: 20),
                  onPressed: () => cancel(a.song)),
            ),
        ],
        if (waiting.isNotEmpty) ...[
          const SizedBox(height: 22),
          SectionTitle(queue == null ? 'Waiting for a device' : 'Queued'),
          for (final (i, w) in waiting.indexed)
            _Row(
              song: w,
              detail: queue == null
                  ? _origin(ref, w)
                  : 'In queue · position ${i + 1}${_from(ref, w)}',
              trailing: IconButton(
                  tooltip: 'Cancel',
                  color: Uv.muted,
                  icon: const Icon(Icons.close_rounded, size: 20),
                  onPressed: () => cancel(w)),
            ),
        ],
        if (notFound.isNotEmpty) ...[
          const SizedBox(height: 22),
          const SectionTitle('Not found'),
          for (final w in notFound)
            _Row(
              song: w,
              detail: 'No downloadable version found',
              trailing: _NotFoundActions(
                onSearch: () => context.go(Uri(
                  path: '/search',
                  queryParameters: {
                    'q': '${w.artist} ${w.title}'.trim(),
                    // The same song asked again still re-applies its query.
                    'n': '${DateTime.now().microsecondsSinceEpoch}',
                  },
                ).toString()),
                onRetry: queue == null ? null : () => queue.retry(w.id),
                onRemove: () => cancel(w),
              ),
            ),
        ],
        if (done.isNotEmpty) ...[
          const SizedBox(height: 22),
          const SectionTitle('Finished'),
          for (final w in done)
            _Row(song: w, detail: 'In library', muted: true),
        ],
        if (wanted.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 40),
            child: Center(
                child: Waiting('nothing here yet · add songs from search')),
          ),
        const LegalLine(),
      ]),
    );
  }

  static String _progress(ActiveDownload a) {
    final p = a.progress;
    if (p == null) return 'Starting…';
    final parts = <String>[
      if (p.fraction != null) '${(p.fraction! * 100).round()}%',
      if (p.bytesPerSecond != null)
        '${formatBytes(p.bytesPerSecond!.round())}/s',
    ];
    return parts.isEmpty ? 'Downloading…' : parts.join(' · ');
  }

  static String _from(WidgetRef ref, WantedSong w) {
    final me = ref.read(repoProvider).deviceId;
    return w.addedBy == me ? '' : ' · requested from another device';
  }

  static String _origin(WidgetRef ref, WantedSong w) {
    final me = ref.read(repoProvider).deviceId;
    return w.addedBy == me ? 'Added here' : 'Added on another device';
  }
}

class _Count extends StatelessWidget {
  const _Count(this.label, this.n);
  final String label;
  final int n;

  @override
  Widget build(BuildContext context) => Chip(label: Text('$label · $n'));
}

/// Search / Try again / Remove for a song nobody could download: buttons on
/// the PC, a "⋯" menu on a phone (the buttons leave the title no room there).
class _NotFoundActions extends StatelessWidget {
  const _NotFoundActions(
      {required this.onSearch, required this.onRetry, required this.onRemove});

  final VoidCallback onSearch;
  final VoidCallback? onRetry;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    if (!isWide(context)) {
      return PopupMenuButton<VoidCallback>(
        tooltip: 'More actions',
        icon: const Icon(Icons.more_horiz_rounded, color: Uv.muted),
        onSelected: (f) => f(),
        itemBuilder: (_) => [
          PopupMenuItem(value: onSearch, child: const Text('Search')),
          if (onRetry != null)
            PopupMenuItem(value: onRetry, child: const Text('Try again')),
          PopupMenuItem(value: onRemove, child: const Text('Remove')),
        ],
      );
    }
    return Row(mainAxisSize: MainAxisSize.min, children: [
      TextButton(onPressed: onSearch, child: const Text('Search')),
      if (onRetry != null)
        TextButton(onPressed: onRetry, child: const Text('Try again')),
      IconButton(
          tooltip: 'Remove',
          color: Uv.muted,
          icon: const Icon(Icons.close_rounded, size: 20),
          onPressed: onRemove),
    ]);
  }
}

class _Row extends StatelessWidget {
  const _Row(
      {required this.song,
      required this.detail,
      this.fraction,
      this.trailing,
      this.muted = false});

  final WantedSong song;
  final String detail;
  final double? fraction;
  final Widget? trailing;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(children: [
        CatalogCover(url: song.coverUrl, seed: song.album.isEmpty ? song.title : song.album, size: 42),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(song.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: muted ? Uv.muted : Uv.text)),
            MutedText(
                [song.artist, detail].where((s) => s.isNotEmpty).join(' · '),
                size: 12,
                maxLines: 1),
            if (fraction != null) ...[
              const SizedBox(height: 6),
              LinearProgressIndicator(value: fraction, minHeight: 3),
            ],
          ]),
        ),
        ?trailing,
      ]),
    );
  }
}
