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
    final sort = ref.watch(tracksSortProvider);
    void onSort(TrackSort s) =>
        unawaited(ref.read(tracksSortProvider.notifier).set(s));
    final list = sort.apply(_last ?? const <Track>[]);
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
                : Row(children: [
                    Expanded(child: search),
                    const SizedBox(width: 8),
                    SortMenuButton(
                        sort: sort, onSort: onSort),
                  ]),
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
                    sort: sort,
                    onSort: onSort,
                    padding: EdgeInsets.fromLTRB(
                        pad.left, 12, pad.right, pad.bottom)),
      ),
    ]);
  }
}

OutlineInputBorder _pill(Color c) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(999), borderSide: BorderSide(color: c));

/// The phone's way to sort the Tracks tab (no column headers there): the
/// same orders as the PC's headers, each way.
class SortMenuButton extends StatelessWidget {
  const SortMenuButton({super.key, required this.sort, required this.onSort});

  final TrackSort sort;
  final ValueChanged<TrackSort> onSort;

  static const labels = {
    SortKey.added: 'Date added',
    SortKey.title: 'Title',
    SortKey.artist: 'Artist',
    SortKey.album: 'Album',
    SortKey.time: 'Duration',
  };

  /// What each order is called, both ways.
  static String direction(SortKey k, {required bool descending}) =>
      switch (k) {
        SortKey.added => descending ? 'Newest first' : 'Oldest first',
        SortKey.time => descending ? 'Longest first' : 'Shortest first',
        _ => descending ? 'Z to A' : 'A to Z',
      };

  @override
  Widget build(BuildContext context) {
    final key = sort.key;
    return PopupMenuButton<TrackSort>(
      tooltip: 'Sort',
      icon: Icon(Icons.sort_rounded,
          color: key == null ? null : Theme.of(context).colorScheme.primary),
      onSelected: onSort,
      itemBuilder: (_) => [
        CheckedPopupMenuItem(
            value: TrackSort.none,
            checked: key == null,
            child: const Text('Library order')),
        const PopupMenuDivider(),
        for (final k in labels.keys) ...[
          for (final d in [k == SortKey.added, k != SortKey.added])
            CheckedPopupMenuItem(
                value: TrackSort(k, descending: d),
                checked: key == k && sort.descending == d,
                child: Text(
                    '${labels[k]} · ${direction(k, descending: d)}')),
        ],
      ],
    );
  }
}
