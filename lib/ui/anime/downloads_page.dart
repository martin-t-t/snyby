import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../anime/anime_downloads.dart';
import '../../anime/anime_links.dart';
import '../../anime/anime_providers.dart';
import '../../app/theme.dart';
import '../../core/device_kind.dart';
import '../../core/format_bytes.dart';
import '../../data/db/database.dart';
import '../../data/repo/anime_repository.dart';
import '../../data/repo/episode_repository.dart';
import '../ink/page_header.dart';
import '../widgets/uv_widgets.dart';
import 'add_link.dart';

/// Anime › Downloads (plan 0.7.1, Task 9): what you asked for, running,
/// waiting, done and failed. The PC runs them, and since 0.7.10 the
/// iPhone runs the ones meant for it.
class AnimeDownloadsPage extends ConsumerWidget {
  const AnimeDownloadsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final requests = ref.watch(animeRequestsProvider).value ?? const [];
    final live = ref.watch(liveDownloadsProvider).value ?? const {};
    // Shows off your list too: found by a search, or finished since.
    final shows = ref.watch(allShowsProvider).value ?? const {};
    final torrents = ref.watch(animeTorrentsProvider);
    final running = [
      for (final r in requests)
        if (r.requestState == RequestState.downloading) r
    ];
    final waiting = [
      for (final r in requests)
        if (r.requestState == RequestState.waiting) r
    ];
    final rest = [
      for (final r in requests)
        if (r.requestState != RequestState.downloading &&
            r.requestState != RequestState.waiting)
          r
    ];
    final down = live.values.fold<int>(0, (a, l) => a + l.status.downloadSpeed);
    final up = live.values.fold<int>(0, (a, l) => a + l.status.uploadSpeed);
    final sub = [
      if (running.isNotEmpty) '${running.length} running',
      if (waiting.isNotEmpty) '${waiting.length} waiting',
      if (live.isNotEmpty) '↓ ${speed(down)} · ↑ ${speed(up)}',
      if (requests.isEmpty) 'nothing yet',
    ].join(' · ');
    void add() => unawaited(showAddLinkDialog(context, ref));
    return Scaffold(
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        PageHeader(title: 'Downloads', subtitle: 'anime · $sub', actions: [
          FilledButton.icon(
              onPressed: add,
              icon: const Icon(Icons.add_link_rounded, size: 18),
              label: const Text('Add a link')),
        ]),
        Expanded(
          child: ListView(padding: pagePadding(context), children: [
            if (!Platform.isWindows)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: MutedText(torrents == null
                    ? 'Your PC downloads these when SnyBy runs there; '
                        'episodes stay on the PC.'
                    : 'Episodes you ask for here download on '
                        '${DeviceKind.here} ${DeviceKind.downloadsWhen} (Settings › '
                        'Anime). The phone and computer buttons move one '
                        'between the ${DeviceKind.noun} and your PC.'),
              ),
            if (requests.isEmpty)
              const MutedText('Add a link, or click Download on an episode '
                  'your feeds found. Feeds are in Settings.'),
            if (running.isNotEmpty) ...[
              const SectionTitle('Running'),
              const SizedBox(height: 8),
              for (final r in running)
                _RequestRow(
                    request: r,
                    show: shows[r.mediaId],
                    live: live[r.id],
                    torrents: torrents),
              const SizedBox(height: 20),
            ],
            if (waiting.isNotEmpty) ...[
              const SectionTitle('Waiting'),
              const SizedBox(height: 8),
              for (final r in waiting)
                _RequestRow(
                    request: r, show: shows[r.mediaId], torrents: torrents),
              const SizedBox(height: 20),
            ],
            if (rest.isNotEmpty) ...[
              const SectionTitle('Done and stopped'),
              const SizedBox(height: 8),
              for (final r in rest)
                _RequestRow(
                    request: r, show: shows[r.mediaId], torrents: torrents),
              const SizedBox(height: 20),
            ],
            const MutedText(animeDownloadNotice),
          ]),
        ),
      ]),
    );
  }
}

/// "1.2 MB/s".
String speed(int bytesPerSecond) => '${formatBytes(bytesPerSecond)}/s';

class _RequestRow extends ConsumerWidget {
  const _RequestRow(
      {required this.request, this.show, this.live, this.torrents});

  final AnimeRequest request;
  final AnimeShow? show;
  final LiveDownload? live;
  final AnimeTorrents? torrents;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final r = request;
    final state = r.requestState;
    final eps = r.episodeList;
    final what = [
      show?.title ?? r.title,
      if (eps.length == 1)
        'episode ${eps.single}'
      else if (eps.isNotEmpty)
        'episodes ${eps.first}–${eps.last}',
    ].join(' · ');
    final l = live;
    final share = r.share;
    final eRepo = ref.read(episodeRepoProvider);
    final me = eRepo.deviceId;
    final mine = r.runBy == me;
    // The iPhone with its own engine (0.7.10).
    final phone = !Platform.isWindows && torrents != null;
    final line = switch (state) {
      RequestState.waiting => Platform.isWindows
          ? 'waiting for a free slot'
          : mine
              ? 'waiting to start on ${DeviceKind.here}'
              : 'waiting for your PC',
      RequestState.downloading => [
          if (l?.seeding ?? false)
            'sharing back'
          else if (share != null)
            '${(share * 100).floor()} % of ${formatBytes(r.sizeBytes ?? 0)}'
          else
            'starting',
          if (l?.status.note case final note?)
            note
          else if (l != null) ...[
            '↓ ${speed(l.status.downloadSpeed)}',
            '↑ ${speed(l.status.uploadSpeed)}',
            '${l.status.connections} peers',
          ],
          if (!Platform.isWindows && r.runBy != null && !mine) 'on your PC',
          if (phone && mine) 'on ${DeviceKind.here}',
        ].join(' · '),
      RequestState.done => 'done',
      RequestState.failed => 'failed · ${r.error ?? 'unknown error'}',
      RequestState.stopped => 'stopped',
    };
    final color = switch (state) {
      RequestState.failed => Uv.warning,
      RequestState.done => Uv.success,
      RequestState.downloading => Inks.orange,
      _ => Uv.muted,
    };
    final d = torrents?.downloads;
    // On the PC the queue stops aria2's part; elsewhere the row changes and
    // the PC follows.
    Future<void> stop() async => d != null
        ? d.stop(r.id)
        : eRepo.updateRequest(r.id, state: RequestState.stopped);
    // One the iPhone ran stays on it.
    Future<void> retry() async => phone && mine
        ? eRepo.updateRequest(r.id,
            state: RequestState.waiting, clearError: true, runBy: me)
        : d != null
            ? d.retry(r.id)
            : eRepo.retryRequest(r.id);
    // Moves it between this iPhone and the PC: the other side lets go.
    Future<void> takeHere() => eRepo.updateRequest(r.id, runBy: me);
    Future<void> giveToPc() => eRepo.updateRequest(r.id,
        state: RequestState.waiting, clearRunBy: true);
    final active =
        state == RequestState.waiting || state == RequestState.downloading;
    Future<void> remove() async =>
        d != null ? d.remove(r.id) : eRepo.removeRequest(r.id);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
      decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: Uv.border))),
      child: Row(children: [
        Expanded(
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(what,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: Uv.text)),
                const SizedBox(height: 2),
                Text(r.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: Uv.muted)),
                const SizedBox(height: 6),
                if (state == RequestState.downloading) ...[
                  LinearProgressIndicator(
                    value: share,
                    minHeight: 3,
                    color: Inks.orange,
                    borderRadius: BorderRadius.circular(3),
                  ),
                  const SizedBox(height: 6),
                ],
                Text(line, style: TextStyle(fontSize: 12, color: color)),
              ]),
        ),
        const SizedBox(width: 12),
        if (phone && active && !mine)
          IconButton(
              tooltip: 'Download on ${DeviceKind.here}',
              onPressed: () => unawaited(takeHere()),
              icon: const Icon(Icons.phone_iphone_rounded)),
        if (phone && active && mine)
          IconButton(
              tooltip: 'Let your PC download it',
              onPressed: () => unawaited(giveToPc()),
              icon: const Icon(Icons.computer_rounded)),
        if (active)
          IconButton(
              tooltip: 'Stop',
              onPressed: () => unawaited(stop()),
              icon: const Icon(Icons.stop_rounded)),
        if (state == RequestState.failed || state == RequestState.stopped)
          IconButton(
              tooltip: 'Try again',
              onPressed: () => unawaited(retry()),
              icon: const Icon(Icons.refresh_rounded)),
        if (state != RequestState.downloading)
          IconButton(
              tooltip: state == RequestState.done
                  ? 'Remove from the list (the file stays)'
                  : 'Remove',
              onPressed: () => unawaited(remove()),
              icon: const Icon(Icons.close_rounded)),
      ]),
    );
  }
}
