import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';

import '../../catalog/ytmusic.dart';
import '../../data/db/database.dart';
import '../../providers.dart';
import '../library/missing_cover_settings.dart'
    show coverMissingProvider, missingCoversProvider, pickedCoverProvider;
import '../search/search_widgets.dart';
import '../widgets/uv_widgets.dart';
import 'cover_picker.dart';

final _log = Logger('track_info');

/// Where [t]'s file came from: "YouTube Music · Opus", "Soulseek · FLAC",
/// or a file the user imported (D7).
String sourceText(Track t, WantedSong? from) {
  final format = t.fileExt.toUpperCase();
  if (from == null) return 'Imported file · $format';
  if (t.originalHash != null) {
    return t.fileExt == 'flac' || t.fileExt == 'mp3'
        ? 'Soulseek · $format'
        : 'Replaced · $format';
  }
  return 'YouTube Music · ${format == 'OPUS' ? 'Opus about 160 kbps' : format}';
}

final _infoProvider = FutureProvider.autoDispose
    .family<(WantedSong?, List<String>, int, bool), String>((ref, id) async {
  final repo = ref.watch(repoProvider);
  final stats = await repo.statsFor(id);
  return (
    await repo.wantedForTrack(id),
    await repo.playlistNamesFor(id),
    await repo.playCount(id),
    stats?.favorite ?? false,
  );
});

/// Song info, its cover ("Find cover" for a song without one, else "Find
/// another cover") and "Wrong version? Pick another" (mockup
/// UV-D-TrackInfo).
class TrackInfoPage extends ConsumerStatefulWidget {
  const TrackInfoPage({super.key, required this.track});
  final Track track;

  @override
  ConsumerState<TrackInfoPage> createState() => _TrackInfoPageState();
}

class _TrackInfoPageState extends ConsumerState<TrackInfoPage> {
  bool _picking = false;
  String? _busy; // videoId being fetched
  bool _findingCover = false;

  Track get t => widget.track;

  /// "Find cover": the lookup of "Find missing covers", for this song's
  /// album only.
  Future<void> _findCover() async {
    setState(() => _findingCover = true);
    var found = false;
    try {
      found = await ref.read(missingCoversProvider).findFor(t);
    } on Object catch (e, st) {
      _log.warning('cover lookup for ${t.id} failed', e, st);
    }
    if (!mounted) return;
    if (found) refreshCovers(ref);
    setState(() => _findingCover = false);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(found ? 'Cover found' : 'No cover found')));
  }

  Future<void> _use(CatalogSong song) async {
    setState(() => _busy = song.videoId);
    try {
      await ref.read(downloadsProvider)!.replace(t, song);
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(const SnackBar(content: Text('File replaced')));
      Navigator.of(context).pop();
    } on Object catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('Could not replace the file: $e')));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = ref.watch(_infoProvider(t.id)).value;
    final d = ref.watch(downloadsProvider);
    // Null while it is read.
    final noCover = ref.watch(coverMissingProvider(t.contentHash)).value;
    final picked =
        ref.watch(pickedCoverProvider(t.contentHash)).value?.$1 ?? false;
    final query = '${t.artist} ${t.title}'.trim();
    return Scaffold(
      appBar: AppBar(title: const Text('Song info')),
      body: ListView(padding: pagePadding(context), children: [
        PageTitle(t.title, maxLines: 2),
        const SizedBox(height: 6),
        MutedText(
            [t.artist, t.album, if (t.year != null) '${t.year}']
                .where((s) => s.isNotEmpty)
                .join(' · '),
            size: 14),
        const SizedBox(height: 18),
        UvCard(gap: 4, children: [
          CardRow(label: 'Source', sub: sourceText(t, info?.$1)),
          CardRow(
            label: 'Cover',
            sub: _findingCover
                ? 'Looking for a cover…'
                : noCover == true
                    ? 'No cover'
                    : picked
                        ? 'Picked by you, on this device'
                        : null,
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              CoverThumb(
                  contentHash: t.contentHash,
                  seed: t.album,
                  size: 44,
                  radius: 6),
              const SizedBox(width: 12),
              if (_findingCover)
                const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2))
              else if (noCover == true)
                OutlinedButton(
                    onPressed: () => unawaited(_findCover()),
                    child: const Text('Find cover'))
              else
                OutlinedButton(
                    onPressed: noCover == null
                        ? null
                        : () => unawaited(showCoverPicker(context, t)),
                    child: const Text('Find another cover')),
            ]),
          ),
          if (info != null && info.$2.isNotEmpty)
            CardRow(label: 'In playlists', sub: info.$2.join(', ')),
          if (info != null)
            CardRow(
                label: 'Played',
                sub: [
                  info.$3 == 1 ? 'once' : '${info.$3} times',
                  if (info.$4) 'favorite',
                ].join(' · ')),
        ]),
        if (d != null) ...[
          const SizedBox(height: 22),
          Row(children: [
            const Expanded(child: SectionTitle('Wrong version?')),
            // Without a replacer (iPhone) the button would do nothing.
            if (!_picking && d.replacer != null)
              OutlinedButton(
                  onPressed: () => setState(() => _picking = true),
                  child: const Text('Pick another')),
          ]),
          const SizedBox(height: 6),
          MutedText(
              d.replacer == null
                  ? 'Picking another version needs the PC app for now.'
                  : 'The new file replaces this one. Playlists, favorite and '
                      'play count stay.',
              size: 12),
          if (_picking && d.replacer != null)
            ref.watch(songSearchProvider(query)).when(
                  data: (songs) => Column(children: [
                    for (final s in songs.take(10))
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(children: [
                          CatalogCover(url: s.cover(120), seed: s.title, size: 42),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(s.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis),
                                  MutedText(
                                      [s.artist, if (s.album != null) s.album!.title]
                                          .join(' · '),
                                      size: 12,
                                      maxLines: 1),
                                ]),
                          ),
                          if (s.durationMs > 0)
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                              child: MutedText(clock(s.durationMs)),
                            ),
                          if (_busy == s.videoId)
                            const SizedBox.square(
                                dimension: 20,
                                child: CircularProgressIndicator(strokeWidth: 2))
                          else
                            TextButton(
                                onPressed: _busy == null ? () => _use(s) : null,
                                child: const Text('Use this')),
                        ]),
                      ),
                  ]),
                  loading: () => const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: CircularProgressIndicator())),
                  error: (_, _) => const Padding(
                      padding: EdgeInsets.all(24),
                      child: MutedText('Search failed. Try again later.')),
                ),
          const LegalLine(),
        ],
      ]),
    );
  }
}

/// Opens [TrackInfoPage] for [t].
Future<void> showTrackInfo(BuildContext context, Track t) =>
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => TrackInfoPage(track: t)));
