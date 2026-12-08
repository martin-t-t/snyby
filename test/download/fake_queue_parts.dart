import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/download/download_queue.dart';
import 'package:snyby/download/youtube_downloader.dart';

/// Scripted downloads: each song waits for its gate, then succeeds or
/// throws what [outcomes] says.
class FakeDownloader implements SongDownloader {
  final gates = <String, Completer<void>>{};
  final outcomes = <String, List<DownloadException?>>{};
  final started = <String>[];
  bool autoOpen = true;

  @override
  Future<File> fetch(WantedSong song, Directory jobDir,
      {void Function(DownloadProgress progress)? onProgress,
      Future<void>? cancel}) async {
    started.add(song.title);
    await jobDir.create(recursive: true);
    onProgress?.call(const DownloadProgress(50, 100));
    final gate = gates.putIfAbsent(song.title, Completer<void>.new);
    if (autoOpen && !gate.isCompleted) gate.complete();
    final stop = Completer<void>();
    unawaited(cancel?.then((_) {
      if (!stop.isCompleted) stop.complete();
    }));
    await Future.any([gate.future, stop.future]);
    if (stop.isCompleted) {
      throw DownloadException(DownloadErrorKind.cancelled, 'cancelled');
    }
    final list = outcomes[song.title];
    final e = list == null || list.isEmpty ? null : list.removeAt(0);
    if (e != null) throw e;
    final f = File(p.join(jobDir.path, '${song.title}.opus'));
    await f.writeAsString('audio of ${song.title}');
    return f;
  }

  void open(String title) =>
      gates.putIfAbsent(title, Completer<void>.new).complete();
}

class FakeImporter implements SongImporter {
  FakeImporter(this.repo);
  final LibraryRepository repo;
  final imported = <String>[];

  @override
  Future<String> importDownloaded(File file, {WantedSong? song}) async {
    final text = await file.readAsString();
    imported.add(text);
    final t = await repo.createTrack(NewTrack(
        contentHash: sha256.convert(utf8.encode(text)).toString(),
        title: p.basenameWithoutExtension(file.path),
        fileExt: 'opus',
        fileSize: text.length));
    return t.id;
  }
}

