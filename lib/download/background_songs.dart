import 'dart:async';

import '../app/background_work.dart';
import 'download_queue.dart';

/// Tells [work] what the song [queue] does (Android). Waits between songs,
/// before a retry or after a refusal count as work: Android would not let
/// the downloads start again from the background.
StreamSubscription<QueueState> reportSongs(
    DownloadQueue queue, BackgroundWork work) {
  Object? moved;
  return queue.states.listen((s) {
    for (final a in s.active) {
      final p = a.progress;
      if (p != null) moved = (a.song.id, p.received);
    }
    work.set(
      'songs',
      label: s.active.isNotEmpty
          ? 'Downloading ${s.active.map((a) => a.song.title).join(', ')}'
          : s.waiting
              ? 'Waiting to download songs'
              : null,
      progress: moved,
    );
  });
}
