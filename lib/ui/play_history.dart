import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/theme.dart';
import '../data/repo/stats_repository.dart';
import '../providers.dart';
import 'sync/sync_format.dart';
import 'widgets/uv_widgets.dart';

/// The history button, next to the queue button: opens [showPlayHistory].
class PlayHistoryButton extends StatelessWidget {
  const PlayHistoryButton({super.key, this.color});

  final Color? color;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: 'History',
        color: color,
        icon: const Icon(Icons.history_rounded),
        onPressed: () => showPlayHistory(context),
      );
}

/// The songs played lately, here and on your other devices, newest first.
/// A tap plays the song again.
Future<void> showPlayHistory(BuildContext context) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.75,
        child: const Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 12, 16),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                PageTitle('History', size: 26),
                SizedBox(height: 8),
                Expanded(child: PlayHistoryList()),
              ]),
        ),
      ),
    );

class PlayHistoryList extends ConsumerWidget {
  const PlayHistoryList({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final plays = ref.watch(playHistoryProvider);
    final list = plays.value;
    if (list == null) {
      return plays.hasError
          ? Center(child: MutedText('Error: ${plays.error}'))
          : const Center(child: CircularProgressIndicator());
    }
    if (list.isEmpty) {
      return const Center(
          child: MutedText('Songs you play show here.', size: 14));
    }
    final me = ref.watch(servicesProvider).identity.deviceId;
    final nowId = ref.watch(
        playerStateProvider.select((s) => s.value?.nowPlaying?.id));
    final now = DateTime.now();
    return ListView.builder(
      itemCount: list.length,
      itemBuilder: (context, i) =>
          _HistoryRow(play: list[i], me: me, now: now, nowId: nowId),
    );
  }
}

class _HistoryRow extends ConsumerWidget {
  const _HistoryRow(
      {required this.play, required this.me, required this.now, this.nowId});

  final RecentPlay play;
  final String me;
  final DateTime now;
  final String? nowId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = play;
    final t = p.track;
    final playing = t.id == nowId;
    final sub = [
      if (t.artist.isNotEmpty) t.artist,
      if (p.deviceId != me) p.deviceName ?? 'another device',
      relativeTime(p.playedAt, now),
    ].join(' · ');
    return InkWell(
      borderRadius: BorderRadius.circular(Uv.radiusRow),
      // Into the playing queue, right after the current song: the queue
      // isn't replaced.
      onTap: () => ref.read(playerProvider).playNow(t.id),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        child: Row(children: [
          TrackCover(track: t, size: 40, radius: 6),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 14,
                          fontWeight:
                              playing ? FontWeight.w600 : FontWeight.w500,
                          color: playing ? Uv.accentText : Uv.text)),
                  Text(sub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: Uv.muted)),
                ]),
          ),
        ]),
      ),
    );
  }
}
