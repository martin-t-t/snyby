import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../data/db/database.dart';
import '../../data/repo/library_repository.dart';
import '../../download/fetcher.dart';
import '../../library/file_tag_writer.dart';
import '../../library/musicbrainz.dart';
import '../../providers.dart';
import '../widgets/uv_widgets.dart';

final _log = Logger('edit_tags');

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

  // MusicBrainz (D8) and the cover (D7), one song only.
  List<MbMatch>? _matches;
  bool _searching = false;
  String? _mbError;
  String? _mbid;
  String? _pickedCover;
  Uri? _mbCover;

  /// Why the song's file cannot take a cover on this device; null when it
  /// can. Unknown (and the button off) until checked.
  String? _coverBlocked = 'Checking the file…';

  bool get _coverWritable => _coverBlocked == null;

  FileTagWriter? get _writer =>
      ref.read(servicesProvider).downloads?.fileTags;

  Future<void> _findOnMusicBrainz() async {
    final t = widget.tracks.single;
    setState(() {
      _searching = true;
      _mbError = null;
    });
    try {
      final m = await ref.read(musicBrainzProvider).search(
          title: _controllers[_F.title]!.text,
          artist: _controllers[_F.artist]!.text,
          durationMs: t.durationMs);
      if (!mounted) return;
      setState(() {
        _matches = m;
        _searching = false;
      });
    } on Object catch (e, st) {
      if (e is! MusicBrainzException) {
        _log.warning('MusicBrainz search failed', e, st);
      }
      if (!mounted) return;
      setState(() {
        _mbError = e is MusicBrainzException
            ? e.message
            : 'MusicBrainz search failed. Try again later.';
        _searching = false;
      });
    }
  }

  /// Fills the empty fields from [m]; asks before replacing filled ones.
  Future<void> _apply(MbMatch m) async {
    final values = {
      _F.title: m.title,
      _F.artist: m.artist,
      _F.album: m.album,
      _F.albumArtist: m.albumArtist,
      _F.trackNo: m.trackNo?.toString() ?? '',
      _F.discNo: m.discNo?.toString() ?? '',
      _F.year: m.year?.toString() ?? '',
    }..removeWhere((_, v) => v.isEmpty);
    final conflicts = [
      for (final MapEntry(:key, :value) in values.entries)
        if (_controllers[key]!.text.trim().isNotEmpty &&
            _controllers[key]!.text.trim() != value)
          key,
    ];
    var replace = false;
    if (conflicts.isNotEmpty) {
      final answer = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Replace filled fields?'),
          content: Text('MusicBrainz has other values for '
              '${conflicts.map((f) => _labels[f]!.toLowerCase()).join(', ')}.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Only empty fields')),
            FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('Replace')),
          ],
        ),
      );
      if (answer == null || !mounted) return;
      replace = answer;
    }
    setState(() {
      for (final MapEntry(:key, :value) in values.entries) {
        final c = _controllers[key]!;
        if (c.text.trim().isEmpty || replace) c.text = value;
      }
      _mbid = m.recordingId;
      // Only a cover that can be saved here is offered.
      if (_pickedCover == null && _coverWritable) _mbCover = m.coverUrl;
    });
  }

  Future<void> _pickCover() async {
    final r = await FilePicker.pickFiles(
        type: FileType.custom, allowedExtensions: const ['jpg', 'jpeg', 'png']);
    final path = r.isEmpty ? null : r.single.path;
    if (path == null || !mounted) return;
    setState(() {
      _pickedCover = path;
      _mbCover = null;
    });
  }

  /// The chosen cover as a file, or null. A MusicBrainz cover that cannot be
  /// fetched is skipped (the release may have none).
  Future<File?> _coverFile(Directory tmp) async {
    if (_pickedCover != null) return File(_pickedCover!);
    final url = _mbCover;
    if (url == null) return null;
    final f = File('${tmp.path}${Platform.pathSeparator}cover.jpg');
    try {
      await ref.read(musicBrainzProvider).fetcher.download(url, f);
      return f;
    } on FetchException catch (_) {
      return null;
    } on FileSystemException catch (e) {
      _log.warning('MusicBrainz cover not saved: $e');
      return null;
    }
  }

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
    final writer = _writer;
    if (writer == null) {
      _coverBlocked = 'Change the cover on the PC.';
    } else if (!_many) {
      unawaited(_checkCover(writer));
    }
  }

  Future<void> _checkCover(FileTagWriter writer) async {
    String? why;
    try {
      final reason = await writer.whyNotWritable(widget.tracks.single.id);
      if (reason != null) why = 'Cannot change it on this PC: $reason.';
    } on Object catch (e, st) {
      _log.warning('could not check the file', e, st);
      why = 'Cannot change it on this PC.';
    }
    if (mounted) setState(() => _coverBlocked = why);
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  TagEdit _edit() {
    // A "several values" field left empty stays as it is on every song,
    // even after typing in it and clearing it again.
    bool changed(_F f) => _many
        ? _touched.contains(f) &&
            !(_mixed.contains(f) && _controllers[f]!.text.trim().isEmpty)
        : _controllers[f]!.text != _initial[f];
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
      final repo = ref.read(repoProvider);
      await repo.editTags(ids, _edit());
      if (_mbid != null) await repo.setMbRecordingId(ids.single, _mbid);
      // On the PC the files get the new tags too (A1); a failure keeps the
      // library edit.
      final writer = _writer;
      String? failure;
      var failed = 0;
      // Why a chosen cover did not go into the file, if it did not.
      String? coverLost;
      if (writer != null) {
        // The library edit is saved: from here a failure is the file's.
        Directory? tmp;
        try {
          tmp = await Directory.systemTemp.createTemp('snyby_cover');
          final cover = _many ? null : await _coverFile(tmp);
          if (!_many && cover == null && _pickedCover == null && _mbCover != null) {
            coverLost = 'MusicBrainz has no cover for this release';
          }
          for (final id in ids) {
            final r = await writer.writeTrack(id, cover: cover);
            if (r.outcome == FileTagOutcome.failed) {
              failed++;
              failure ??= r.reason;
            } else if (cover != null &&
                r.outcome != FileTagOutcome.written &&
                r.outcome != FileTagOutcome.same) {
              coverLost = r.reason ?? 'the file cannot be written on this PC';
            }
          }
          // Lists and the player show the new cover.
          if (cover != null && mounted) refreshCovers(ref);
        } on Object catch (e, st) {
          _log.warning('writing tags into files failed', e, st);
          failed = ids.length;
          failure ??= '$e';
        } finally {
          try {
            await tmp?.delete(recursive: true);
          } on FileSystemException catch (_) {}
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
      } else if (coverLost != null) {
        messenger?.showSnackBar(SnackBar(
            content: Text('Tags saved. The cover was not saved: $coverLost.')));
      }
    } on TagEditException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.message;
      });
    } on Object catch (e, st) {
      _log.warning('saving tags failed', e, st);
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Could not save: $e';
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
            // Shown while empty: left empty, the field stays as it is.
            hintText: _mixed.contains(f) ? '(several values)' : null,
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

  Widget _coverRow() {
    final t = widget.tracks.single;
    final canWrite = _writer != null;
    final Widget preview = _pickedCover != null
        ? ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.file(File(_pickedCover!),
                width: 64, height: 64, fit: BoxFit.cover))
        : _mbCover != null
            ? ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.network(_mbCover.toString(),
                    width: 64,
                    height: 64,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Artwork(
                        contentHash: t.contentHash, seed: t.album, size: 64)))
            : Artwork(contentHash: t.contentHash, seed: t.album, size: 64);
    return Row(children: [
      preview,
      const SizedBox(width: 14),
      Expanded(
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Cover',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              MutedText(
                  _coverBlocked != null
                      ? _coverBlocked!
                      : _pickedCover != null
                          ? 'New cover, written into the file on save.'
                          : _mbCover != null
                              ? 'Cover from MusicBrainz, written into the file on save.'
                              : 'Written into the music file.',
                  size: 12),
            ]),
      ),
      if (canWrite) ...[
        if (_pickedCover != null || _mbCover != null)
          TextButton(
              onPressed: () => setState(() {
                    _pickedCover = null;
                    _mbCover = null;
                  }),
              child: const Text('Keep current')),
        // Off when the file cannot take a cover here (the reason is shown).
        OutlinedButton(
            onPressed: _coverWritable ? _pickCover : null,
            child: const Text('Change…')),
      ],
    ]);
  }

  Widget _musicBrainz() {
    final matches = _matches;
    return UvCard(gap: 6, children: [
      Row(children: [
        const Expanded(
          child: Text('MusicBrainz',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
        ),
        OutlinedButton.icon(
          onPressed: _searching ? null : _findOnMusicBrainz,
          icon: _searching
              ? const SizedBox.square(
                  dimension: 14,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.search_rounded, size: 18),
          label: Text(matches == null ? 'Find on MusicBrainz' : 'Search again'),
        ),
      ]),
      if (_mbError != null)
        MutedText(_mbError!, size: 13)
      else if (matches == null)
        const MutedText(
            'Looks the song up by title, artist and length, and fills the '
            'missing tags.',
            size: 12)
      else if (matches.isEmpty)
        const MutedText('No match found.', size: 13)
      else
        for (final m in matches)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(children: [
              SizedBox(
                width: 44,
                child: Text('${m.score}%',
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: m.score >= 80 ? Uv.accentText : Uv.muted)),
              ),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(m.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 14, fontWeight: FontWeight.w500)),
                      MutedText(
                          [m.artist, m.album, if (m.year != null) '${m.year}']
                              .where((s) => s.isNotEmpty)
                              .join(' · '),
                          size: 12,
                          maxLines: 1),
                    ]),
              ),
              const SizedBox(width: 8),
              m.recordingId == _mbid
                  ? const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 12),
                      child: Icon(Icons.check_rounded,
                          size: 18, color: Uv.accentText))
                  : TextButton(
                      onPressed: () => _apply(m), child: const Text('Apply')),
            ]),
          ),
    ]);
  }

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
              // Next to Save, where it is seen.
              if (_error != null) ...[
                Text(_error!,
                    style: const TextStyle(
                        fontSize: 13, color: Colors.redAccent)),
                const SizedBox(height: 12),
              ],
              if (sub != null && !_many) ...[sub, const SizedBox(height: 14)],
              ...form,
              if (!_many) ...[
                _coverRow(),
                const SizedBox(height: 14),
                _musicBrainz(),
                const SizedBox(height: 14),
              ],
              note,
            ]),
          ),
        ),
      ),
    );
  }
}
