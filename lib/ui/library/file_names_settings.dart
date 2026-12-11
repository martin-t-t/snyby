import 'package:material_ui/material_ui.dart';

import '../../library/importer.dart';
import '../widgets/uv_widgets.dart';

/// Settings › Library (PC): songs saved before 0.7.8 are named by their
/// content hash (`objects\ab\…`). This row renames them
/// `Artist\Album\01 Title.ext`, after the user confirms. Hidden when there
/// are none.
class HashNamedFilesRow extends StatefulWidget {
  const HashNamedFilesRow({super.key, required this.importer});

  final Importer importer;

  @override
  State<HashNamedFilesRow> createState() => _HashNamedFilesRowState();
}

class _HashNamedFilesRowState extends State<HashNamedFilesRow> {
  int? _count;
  (int, int)? _progress;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    widget.importer.hashNamedFiles().then((f) {
      if (mounted) setState(() => _count = f.length);
    });
  }

  Future<void> _rename() async {
    final n = _count ?? 0;
    final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
              title: const Text('Rename your older songs?'),
              content: Text(
                  '${plural(n, 'song')} saved by an older SnyBy have coded '
                  'file names. SnyBy renames them after their tags, as '
                  'Artist › Album › 01 Title, in your library folder.\n\n'
                  'Nothing is re-encoded. Other apps that point at the old '
                  'names (a playlist file, another player) will lose them.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(c, false),
                    child: const Text('Cancel')),
                FilledButton(
                    onPressed: () => Navigator.pop(c, true),
                    child: const Text('Rename')),
              ],
            ));
    if (ok != true || !mounted) return;
    setState(() => _progress = (0, n));
    try {
      await for (final p in widget.importer.renameHashNamedFiles()) {
        if (mounted) setState(() => _progress = p);
      }
    } finally {
      if (mounted) setState(() => _progress = null);
      _load();
    }
    if (!mounted) return;
    final left = (await widget.importer.hashNamedFiles()).length;
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(left == 0
            ? 'Your songs have readable names now.'
            : '${plural(left, 'song')} could not be renamed (open in another '
                'app, or not on this PC). Try again later.')));
  }

  @override
  Widget build(BuildContext context) {
    final n = _count;
    final p = _progress;
    if ((n == null || n == 0) && p == null) return const SizedBox.shrink();
    return Column(mainAxisSize: MainAxisSize.min, children: [
      CardRow(
        label: 'Readable file names',
        sub: p != null
            ? 'Renaming ${p.$1} of ${p.$2} songs…'
            : '${plural(n ?? 0, 'song')} saved by an older SnyBy still have '
                'coded file names.',
        trailing: OutlinedButton(
          style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: 14)),
          onPressed: p != null ? null : _rename,
          child: Text(p != null ? 'Renaming…' : 'Rename…'),
        ),
      ),
      if (p != null && p.$2 > 0)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: LinearProgressIndicator(
              value: p.$1 / p.$2, borderRadius: BorderRadius.circular(6)),
        ),
    ]);
  }
}
