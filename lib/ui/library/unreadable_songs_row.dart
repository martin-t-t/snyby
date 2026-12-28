import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../library/importer.dart';
import '../../library/unreadable_songs.dart';
import '../widgets/uv_widgets.dart';

/// Settings › Library (PC): the music files SnyBy cannot read, and a way to
/// try them again. Hidden when there are none.
class UnreadableSongsRow extends StatefulWidget {
  const UnreadableSongsRow({super.key, required this.importer});

  final Importer importer;

  @override
  State<UnreadableSongsRow> createState() => _UnreadableSongsRowState();
}

class _UnreadableSongsRowState extends State<UnreadableSongsRow> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    widget.importer.unreadable.load();
  }

  Future<void> _retry() async {
    setState(() => _busy = true);
    try {
      await widget.importer.retryUnreadable();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static const _shown = 5;

  static String _names(List<UnreadableSong> songs) => [
        for (final s in songs.take(_shown)) p.basename(s.path),
        if (songs.length > _shown) 'and ${songs.length - _shown} more',
      ].join('\n');

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<List<UnreadableSong>>(
        valueListenable: widget.importer.unreadable.songs,
        builder: (context, songs, _) => songs.isEmpty
            ? const SizedBox.shrink()
            : CardRow(
                label: 'Songs that can’t be read',
                sub: '${plural(songs.length, 'file')} in your music folders '
                    'can’t be read: empty, damaged, or on a disk with '
                    'errors.\n${_names(songs)}',
                trailing: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 14)),
                  onPressed: _busy ? null : _retry,
                  child: Text(_busy ? 'Trying…' : 'Try again'),
                ),
              ),
      );
}
