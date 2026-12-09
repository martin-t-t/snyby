import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../data/db/database.dart';
import '../../data/repo/library_repository.dart';
import '../../library/file_tag_writer.dart';
import '../../providers.dart';
import '../widgets/uv_widgets.dart';

/// Opens the tag editor for [tracks] (one song, or several at once).
/// Returns true when something was saved.
Future<bool> showTagEditor(BuildContext context, List<Track> tracks) async {
  if (tracks.isEmpty) return false;
  final saved = await Navigator.of(context, rootNavigator: true).push<bool>(
      MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => EditTagsPage(tracks: tracks)));
  return saved ?? false;
}

enum _F { title, artist, albumArtist, album, trackNo, discNo, year, genre }

const _labels = {
  _F.title: 'Title',
  _F.artist: 'Artist',
  _F.albumArtist: 'Album artist',
  _F.album: 'Album',
  _F.trackNo: 'Track',
  _F.discNo: 'Disc',
  _F.year: 'Year',
  _F.genre: 'Genre',
};

String _valueOf(Track t, _F f) => switch (f) {
      _F.title => t.title,
      _F.artist => t.artist,
      _F.albumArtist => t.albumArtist,
      _F.album => t.album,
      _F.trackNo => t.trackNo?.toString() ?? '',
      _F.discNo => t.discNo?.toString() ?? '',
      _F.year => t.year?.toString() ?? '',
      _F.genre => t.genre,
    };

/// The tag editor (M4, decisions A1 and D5). With several songs only the
/// fields they can share are shown; one showing "(several values)" is left
/// alone unless typed in.
class EditTagsPage extends ConsumerStatefulWidget {
  const EditTagsPage({super.key, required this.tracks});

  final List<Track> tracks;

  @override
  ConsumerState<EditTagsPage> createState() => _EditTagsPageState();
}

class _EditTagsPageState extends ConsumerState<EditTagsPage> {
  late final bool _many = widget.tracks.length > 1;
  late final List<_F> _fields = _many
      ? const [_F.album, _F.albumArtist, _F.artist, _F.year, _F.discNo, _F.genre]
      : _F.values;
  final _controllers = <_F, TextEditingController>{};
  final _initial = <_F, String>{};

  /// Fields whose songs differ ("several values").
  final _mixed = <_F>{};
  final _touched = <_F>{};
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    for (final f in _fields) {
      final values = {for (final t in widget.tracks) _valueOf(t, f)};
      final common = values.length == 1 ? values.single : '';
      if (values.length > 1) _mixed.add(f);
      _initial[f] = common;
      final c = TextEditingController(text: common);
      c.addListener(() {
        if (c.text != _initial[f] && _touched.add(f)) setState(() {});
      });
      _controllers[f] = c;
    }
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  TagEdit _edit() {
    bool changed(_F f) =>
        _many ? _touched.contains(f) : _controllers[f]!.text != _initial[f];
    Value<String> s(_F f) => _controllers.containsKey(f) && changed(f)
        ? Value(_controllers[f]!.text)
        : const Value.absent();
    Value<int?> n(_F f) {
      if (!_controllers.containsKey(f) || !changed(f)) {
        return const Value.absent();
      }
      final text = _controllers[f]!.text.trim();
      if (text.isEmpty) return const Value(null);
      final v = int.tryParse(text);
      if (v == null) {
        throw TagEditException('${_labels[f]} must be a number.');
      }
      return Value(v);
    }

    return TagEdit(
      title: s(_F.title),
      artist: s(_F.artist),
      album: s(_F.album),
      albumArtist: s(_F.albumArtist),
      genre: s(_F.genre),
      trackNo: n(_F.trackNo),
      discNo: n(_F.discNo),
      year: n(_F.year),
    );
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final ids = [for (final t in widget.tracks) t.id];
      await ref.read(repoProvider).editTags(ids, _edit());
      // On the PC the files get the new tags too (A1); a failure keeps the
      // library edit.
      final writer = ref.read(servicesProvider).downloads?.fileTags;
      String? failure;
      var failed = 0;
      if (writer != null) {
        for (final id in ids) {
          final r = await writer.writeTrack(id);
          if (r.outcome == FileTagOutcome.failed) {
            failed++;
            failure ??= r.reason;
          }
        }
      }
      if (!mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      Navigator.of(context).pop(true);
      if (failed > 0) {
        messenger?.showSnackBar(SnackBar(
            content: Text(ids.length == 1
                ? 'Saved in the library; the file could not be updated '
                    '($failure).'
                : 'Saved in the library; ${plural(failed, 'file')} could not '
                    'be updated ($failure).')));
      }
    } on TagEditException catch (e) {
      setState(() {
        _saving = false;
        _error = e.message;
      });
    }
  }

  Widget _field(_F f, {double? width}) {
    final numeric = f == _F.trackNo || f == _F.discNo || f == _F.year;
    final field = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        MutedText(_labels[f]!, size: 12),
        const SizedBox(height: 6),
        TextField(
          controller: _controllers[f],
          keyboardType: numeric ? TextInputType.number : TextInputType.text,
          textInputAction: TextInputAction.next,
          style: const TextStyle(fontSize: 14),
          decoration: InputDecoration(
            isDense: true,
            hintText: _mixed.contains(f) && !_touched.contains(f)
                ? '(several values)'
                : null,
            hintStyle: const TextStyle(
                fontFamily: Uv.bodyFont,
                fontSize: 14,
                fontStyle: FontStyle.italic,
                color: Uv.muted),
          ),
        ),
      ],
    );
    return width == null ? Expanded(child: field) : SizedBox(width: width, child: field);
  }

  Widget _row(List<Widget> children) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final (i, c) in children.indexed) ...[
            if (i > 0) const SizedBox(width: 12),
            c,
          ],
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final wide = isWide(context);
    final title = _many ? 'Edit ${widget.tracks.length} songs' : 'Edit tags';
    final List<Widget> form;
    if (_many) {
      form = wide
          ? [
              _row([_field(_F.album), _field(_F.albumArtist)]),
              _row([_field(_F.artist)]),
              _row([_field(_F.year, width: 150), _field(_F.discNo, width: 90), _field(_F.genre)]),
            ]
          : [
              _row([_field(_F.album)]),
              _row([_field(_F.albumArtist)]),
              _row([_field(_F.artist)]),
              _row([_field(_F.year), _field(_F.discNo, width: 80)]),
              _row([_field(_F.genre)]),
            ];
    } else {
      form = wide
          ? [
              _row([_field(_F.title)]),
              _row([_field(_F.artist), _field(_F.albumArtist)]),
              _row([_field(_F.album)]),
              _row([
                _field(_F.trackNo, width: 90),
                _field(_F.discNo, width: 90),
                _field(_F.year, width: 110),
                _field(_F.genre),
              ]),
            ]
          : [
              _row([_field(_F.title)]),
              _row([_field(_F.artist)]),
              _row([_field(_F.albumArtist)]),
              _row([_field(_F.album)]),
              _row([_field(_F.trackNo), _field(_F.discNo), _field(_F.year)]),
              _row([_field(_F.genre)]),
            ];
    }
    final note = MutedText(
        _many
            ? 'Fields showing “several values” stay as they are unless you '
                'type in them. Titles and track numbers are edited one song '
                'at a time. Changes sync to your other devices.'
            : 'Saved in your library and synced to your other devices.'
                ' On the PC the music file gets the new tags too.',
        size: 12);
    final cancel = TextButton(
        onPressed: _saving ? null : () => Navigator.of(context).pop(false),
        child: const Text('Cancel'));
    final save = FilledButton(
        onPressed: _saving ? null : _save,
        child: Text(_saving
            ? 'Saving…'
            : _many
                ? 'Save ${widget.tracks.length} songs'
                : 'Save'));

    final head = wide
        ? Row(children: [
            Expanded(child: PageTitle(title)),
            cancel,
            const SizedBox(width: 10),
            save,
          ])
        : Row(children: [
            cancel,
            Expanded(
              child: Text(title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w600)),
            ),
            save,
          ]);
    final sub = _many
        ? null
        : MutedText(
            [widget.tracks.single.artist, widget.tracks.single.album]
                .where((x) => x.isNotEmpty)
                .join(' · '),
            size: 13);

    return Scaffold(
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(padding: pagePadding(context), children: [
              head,
              const SizedBox(height: 20),
              if (sub != null && !_many) ...[sub, const SizedBox(height: 14)],
              ...form,
              if (_error != null) ...[
                Text(_error!,
                    style: const TextStyle(
                        fontSize: 13, color: Colors.redAccent)),
                const SizedBox(height: 10),
              ],
              note,
            ]),
          ),
        ),
      ),
    );
  }
}
