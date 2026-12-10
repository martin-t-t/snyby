import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../data/db/database.dart';
import '../../providers.dart';
import '../widgets/track_list.dart';
import '../widgets/track_table.dart';
import '../widgets/uv_widgets.dart';

class TracksPage extends ConsumerStatefulWidget {
  const TracksPage({super.key});

  @override
  ConsumerState<TracksPage> createState() => _TracksPageState();
}

class _TracksPageState extends ConsumerState<TracksPage> {
  String _search = '';
  TrackFilters _filters = TrackFilters.none;
  Timer? _debounce;

  /// The last list shown: a new search keeps it on screen until its results
  /// arrive, instead of a spinner.
  List<Track>? _last;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _onChanged(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250),
        () {
      if (mounted) setState(() => _search = v.trim());
    });
  }

  @override
  Widget build(BuildContext context) {
    final tracks = ref.watch(tracksProvider(_search));
    final wide = isWide(context);
    final pad = pagePadding(context);
    if (tracks.hasValue) _last = tracks.value;
    final list = _filters.apply(_last ?? const <Track>[], now: DateTime.now());
    final player = ref.read(playerProvider);
    final search = TextField(
      decoration: InputDecoration(
          prefixIcon: const Icon(Icons.search_rounded, size: 20),
          hintText: 'Search title, artist, album',
          border: _pill(Uv.border),
          enabledBorder: _pill(Uv.border),
          focusedBorder: _pill(Uv.accent)),
      onChanged: _onChanged,
    );
    return Column(children: [
      Padding(
        padding: EdgeInsets.fromLTRB(pad.left, 16, pad.right, 0),
        child: Row(children: [
          // The search box shrinks below 320 px so narrow windows don't overflow.
          Expanded(
            child: wide
                ? Row(children: [
                    Flexible(
                      flex: 3,
                      child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 320),
                          child: search),
                    ),
                    const SizedBox(width: 16),
                    Flexible(
                        child: MutedText(
                            _last != null ? plural(list.length, 'track') : '',
                            maxLines: 1)),
                  ])
                : search,
          ),
          if (wide) ...[
            ...playShuffleActions(
              onPlay: list.isEmpty
                  ? null
                  : () => player.playTracks([for (final t in list) t.id],
                      shuffle: false),
              onShuffle: list.isEmpty
                  ? null
                  : () => player.playTracks([for (final t in list) t.id],
                      shuffle: true),
            ).expand((w) => [const SizedBox(width: 10), w]),
          ],
        ]),
      ),
      Expanded(
        child: tracks.hasError && !tracks.isLoading
            ? Center(child: Text('Error: ${tracks.error}'))
            : _last == null
                ? const Center(child: CircularProgressIndicator())
                : TrackList(
                    tracks: list,
                    showAdded: true,
                    filters: _filters,
                    onFilters: (f) => setState(() => _filters = f),
                    padding: EdgeInsets.fromLTRB(
                        pad.left, 12, pad.right, pad.bottom)),
      ),
    ]);
  }
}

OutlineInputBorder _pill(Color c) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(999), borderSide: BorderSide(color: c));
