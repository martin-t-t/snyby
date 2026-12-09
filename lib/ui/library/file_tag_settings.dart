import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../library/file_tag_writer.dart';
import '../widgets/uv_widgets.dart';

/// Settings › Library rows for writing tags into files (PC, D4 and D6).
class FileTagSettings extends ConsumerStatefulWidget {
  const FileTagSettings({super.key, required this.writer});

  final FileTagWriter writer;

  @override
  ConsumerState<FileTagSettings> createState() => _FileTagSettingsState();
}

class _FileTagSettingsState extends ConsumerState<FileTagSettings> {
  bool? _folders;

  @override
  void initState() {
    super.initState();
    widget.writer.writeFolderFiles().then((v) {
      if (mounted) setState(() => _folders = v);
    });
    // Reopened while a batch runs: say when it is done.
    final running = widget.writer.batchRunning;
    if (running != null) unawaited(_reportWhenDone(running));
  }

  /// The batch belongs to the writer, not to this page: leaving Settings
  /// does not stop it, and its progress shows again on return.
  Future<void> _writeAll() =>
      _reportWhenDone(widget.writer.startWriteAll());

  Future<void> _reportWhenDone(Future<FileTagProgress> batch) async {
    final p = await batch;
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(p.failed == 0
            ? '${plural(p.written, 'file')} updated.'
            : '${plural(p.written, 'file')} updated. '
                '${plural(p.failed, 'file')} could not be updated; see the logs.')));
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<FileTagProgress?>(
      valueListenable: widget.writer.batchProgress,
      builder: (context, p, _) => _rows(p));

  Widget _rows(FileTagProgress? p) {
    final running = p != null && !p.finished;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      CardRow(
        label: 'Also write tags into files in my folders',
        sub: 'Off: songs from folders you added keep their files as they are, '
            'and edits stay in the library.',
        trailing: Switch(
          value: _folders ?? false,
          onChanged: _folders == null
              ? null
              : (v) async {
                  setState(() => _folders = v);
                  await widget.writer.setWriteFolderFiles(v);
                },
        ),
      ),
      CardRow(
        label: 'Write library tags into files',
        sub: p != null && !p.finished
            ? 'Checking ${p.done} of ${p.total} songs · ${p.written} updated'
            : 'Updates the files whose tags differ from the library, such as '
                'songs edited on the iPhone.',
        trailing: OutlinedButton(
          style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: 14)),
          onPressed: running ? null : _writeAll,
          child: Text(running ? 'Writing…' : 'Write'),
        ),
      ),
    ]);
  }
}
