import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/device_kind.dart';
import '../../data/db/database.dart';
import '../../library/missing_covers.dart';
import '../library/missing_cover_settings.dart'
    show missingCoversProvider, pickedCoverProvider;
import '../widgets/uv_widgets.dart';

final _log = Logger('cover_picker');

/// "Find another cover" for [t]: a sheet of the covers found for it.
Future<void> showCoverPicker(BuildContext context, Track t) =>
    showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => CoverPickerSheet(track: t));

/// The covers [MissingCoverService.candidatesFor] finds for [track], as
/// they come. Tapping one makes it the cover of the song and its album
/// ([MissingCoverService.choose]); "Use the file's cover" undoes it.
class CoverPickerSheet extends ConsumerStatefulWidget {
  const CoverPickerSheet({super.key, required this.track});
  final Track track;

  @override
  ConsumerState<CoverPickerSheet> createState() => _CoverPickerSheetState();
}

class _CoverPickerSheetState extends ConsumerState<CoverPickerSheet> {
  final _found = <CoverCandidate>[];
  StreamSubscription<CoverCandidate>? _sub;
  bool _done = false;
  bool _applying = false;

  @override
  void initState() {
    super.initState();
    _sub = ref
        .read(missingCoversProvider)
        .candidatesFor(widget.track)
        .listen((c) {
      if (mounted) setState(() => _found.add(c));
    }, onError: (Object e, StackTrace st) {
      _log.warning('cover candidates for ${widget.track.id} failed', e, st);
      if (mounted) setState(() => _done = true);
    }, onDone: () {
      if (mounted) setState(() => _done = true);
    });
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }

  /// Runs [change], then shows covers again everywhere and closes.
  Future<void> _apply(Future<bool> Function() change, String done) async {
    setState(() => _applying = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    var ok = false;
    try {
      ok = await change();
    } on Object catch (e, st) {
      _log.warning('cover change for ${widget.track.id} failed', e, st);
    }
    if (!mounted) return;
    refreshCovers(ref);
    Navigator.of(context).pop();
    messenger
      ?..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(
          content: Text(ok ? done : 'Could not change the cover')));
  }

  Future<void> _choose(CoverCandidate c) => _apply(
      () => ref.read(missingCoversProvider).choose(widget.track, c.bytes),
      'Cover changed');

  Future<void> _useFileCover() => _apply(() async {
        await ref.read(missingCoversProvider).useFileCover(widget.track);
        return true;
      }, "The file's cover is back");

  @override
  Widget build(BuildContext context) {
    final picked =
        ref.watch(pickedCoverProvider(widget.track.contentHash)).value;
    final library =
        ref.watch(missingCoversProvider).cache.fallback != null;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.8),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Find another cover',
                    style:
                        TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                MutedText(
                    library
                        ? 'From ${DeviceKind.ownMusic}, YouTube Music and '
                            'MusicBrainz. For the whole album, on this '
                            'device only; files are not changed.'
                        : 'From YouTube Music and MusicBrainz. For the '
                            'whole album, on this device only; files are '
                            'not changed.',
                    size: 12),
                if (picked != null && picked.$1) ...[
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton(
                        onPressed: _applying
                            ? null
                            : () => unawaited(_useFileCover()),
                        child: Text(picked.$2
                            ? "Use the file's cover"
                            : 'Remove the picked cover')),
                  ),
                ],
                const SizedBox(height: 14),
                if (_found.isNotEmpty)
                  Flexible(
                    child: GridView.extent(
                        maxCrossAxisExtent: 150,
                        shrinkWrap: true,
                        mainAxisSpacing: 12,
                        crossAxisSpacing: 12,
                        childAspectRatio: 0.82,
                        children: [
                          for (final c in _found)
                            _Tile(
                                candidate: c,
                                onTap: _applying
                                    ? null
                                    : () => unawaited(_choose(c))),
                        ]),
                  ),
                if (!_done || _applying)
                  const Padding(
                      padding: EdgeInsets.all(18),
                      child: Center(child: CircularProgressIndicator())),
                if (_done && _found.isEmpty)
                  const Padding(
                      padding: EdgeInsets.symmetric(vertical: 18),
                      child: MutedText('No other cover found.')),
              ]),
        ),
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.candidate, required this.onTap});
  final CoverCandidate candidate;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final px = (150 * MediaQuery.devicePixelRatioOf(context)).round();
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        AspectRatio(
          aspectRatio: 1,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.memory(candidate.bytes,
                fit: BoxFit.cover,
                cacheWidth: px,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) =>
                    const CoverPlaceholder(size: 150, radius: 8)),
          ),
        ),
        const SizedBox(height: 4),
        MutedText(candidate.source, size: 11, maxLines: 1),
      ]),
    );
  }
}
