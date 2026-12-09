import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import 'importer.dart';

final _log = Logger('music_folder');

/// Where a scan of the music folder is.
class MusicScanState {
  const MusicScanState({this.running = false, this.progress, this.error});

  final bool running;

  /// Null before the first file is counted (the folder is being listed).
  final ImportProgress? progress;

  /// Why the last scan stopped early.
  final String? error;
}

/// Scans the Windows music folder ([root]) in place, as an added folder:
/// every subfolder, new and changed files indexed, removed ones marked
/// missing. SnyBy's own files in it are skipped ([Importer.importFolder]).
/// One scan at a time; [state] tells the UI how far it is.
class MusicFolderScan {
  MusicFolderScan(this.importer, this.root);

  final Importer importer;
  final String root;

  final state = ValueNotifier<MusicScanState>(const MusicScanState());

  Future<void>? _current;

  /// Starts a scan, or returns the one running.
  Future<void> run() => _current ??= _run().whenComplete(() => _current = null);

  Future<void> _run() async {
    state.value = const MusicScanState(running: true);
    ImportProgress? last;
    try {
      await for (final p in importer.importFolder(root)) {
        last = p;
        state.value = MusicScanState(running: true, progress: p);
      }
      state.value = MusicScanState(progress: last);
      _log.info('music folder scanned: ${last?.total ?? 0} new or changed');
    } on Object catch (e, st) {
      _log.warning('music folder scan failed', e, st);
      state.value = MusicScanState(progress: last, error: '$e');
    }
  }
}
