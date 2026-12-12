import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../data/db/database.dart';
import '../../providers.dart';

/// The table's resizable columns, in order. The others (#, time, "⋯") keep
/// their width.
enum TrackColumn {
  title('Title', 20),
  artist('Artist', 13),
  album('Album', 14),
  added('Date added', 8);

  const TrackColumn(this.label, this.defaultWeight);
  final String label;
  final double defaultWeight;
}

/// How the resizable columns share the room: a weight each (the room is
/// split in proportion). Kept on this device, the same for every table.
class TrackColumnWeights extends Notifier<Map<TrackColumn, double>> {
  static const prefKey = 'track_table_columns';

  static Map<TrackColumn, double> get defaults =>
      {for (final c in TrackColumn.values) c: c.defaultWeight};

  @override
  Map<TrackColumn, double> build() {
    unawaited(_load());
    return defaults;
  }

  Future<void> _load() async {
    final raw = await ref.read(repoProvider).pref(prefKey);
    if (raw == null) return;
    try {
      final saved = (jsonDecode(raw) as Map<String, dynamic>);
      state = {
        for (final c in TrackColumn.values)
          c: switch (saved[c.name]) {
            final num w when w > 0 => w.toDouble(),
            _ => c.defaultWeight,
          },
      };
    } on Object {
      // A broken value: the defaults stay.
    }
  }

  /// Moves the border between [left] and [right] by [delta] weight, each
  /// keeping at least [min].
  void resize(TrackColumn left, TrackColumn right, double delta, double min) {
    final l = state[left]!, r = state[right]!;
    final d = delta.clamp(min - l, r - min);
    if (d == 0) return;
    state = {...state, left: l + d, right: r - d};
  }

  Future<void> save() => ref.read(repoProvider).setPref(
      prefKey, jsonEncode({for (final e in state.entries) e.key.name: e.value}));

  Future<void> reset() async {
    state = defaults;
    await save();
  }
}

final trackColumnWeightsProvider =
    NotifierProvider<TrackColumnWeights, Map<TrackColumn, double>>(
        TrackColumnWeights.new);

/// What the library table can be sorted by: a click on a column header.
enum SortKey { title, artist, album, added, time }

/// The table's order: by [key], A→Z / oldest first / shortest first, or the
/// other way round when [descending]. [none] keeps the library's own order.
@immutable
class TrackSort {
  const TrackSort(this.key, {this.descending = false});

  final SortKey? key;
  final bool descending;

  static const none = TrackSort(null);

  /// A click on [k]'s header: sorts by it (newest first for the date), then
  /// flips the direction on each further click.
  TrackSort clicked(SortKey k) => key == k
      ? TrackSort(k, descending: !descending)
      : TrackSort(k, descending: k == SortKey.added);

  List<Track> apply(List<Track> tracks) {
    final k = key;
    if (k == null) return tracks;
    int byText(String a, String b) => a.toLowerCase().compareTo(b.toLowerCase());
    int compare(Track a, Track b) => switch (k) {
          SortKey.title => byText(a.title, b.title),
          SortKey.artist => byText(a.artist, b.artist),
          SortKey.album => byText(a.album, b.album),
          SortKey.added => a.addedAt.compareTo(b.addedAt),
          SortKey.time => a.durationMs.compareTo(b.durationMs),
        };
    final sorted = [...tracks]..sort((a, b) {
        final c = descending ? compare(b, a) : compare(a, b);
        // Ties: by title, then album order, always A→Z.
        if (c != 0) return c;
        final t = byText(a.title, b.title);
        return t != 0 ? t : a.id.compareTo(b.id);
      });
    return sorted;
  }
}

/// The Tracks tab's order, kept on this device (PC and phone alike): it is
/// the same the next time the tab opens, and after a restart.
class TracksSortPref extends Notifier<TrackSort> {
  static const prefKey = 'tracks_sort';

  /// Set once the user picked an order: a slow load never overrides it.
  bool _picked = false;

  @override
  TrackSort build() {
    unawaited(_load());
    return TrackSort.none;
  }

  Future<void> _load() async {
    final raw = await ref.read(repoProvider).pref(prefKey);
    final saved = decode(raw);
    if (saved != null && !_picked) state = saved;
  }

  Future<void> set(TrackSort s) async {
    _picked = true;
    state = s;
    await ref.read(repoProvider).setPref(prefKey, encode(s));
  }

  /// `title:asc`, `added:desc`… or '' for the library's own order.
  static String encode(TrackSort s) {
    final k = s.key;
    return k == null ? '' : '${k.name}:${s.descending ? 'desc' : 'asc'}';
  }

  /// [encode]'s value back, or null when there is none or it is broken.
  static TrackSort? decode(String? raw) {
    if (raw == null) return null;
    if (raw.isEmpty) return TrackSort.none;
    final parts = raw.split(':');
    if (parts.length != 2) return null;
    final key = SortKey.values.where((k) => k.name == parts[0]).firstOrNull;
    if (key == null) return null;
    return TrackSort(key, descending: parts[1] == 'desc');
  }
}

final tracksSortProvider =
    NotifierProvider<TracksSortPref, TrackSort>(TracksSortPref.new);

SortKey sortKeyOf(TrackColumn c) => switch (c) {
      TrackColumn.title => SortKey.title,
      TrackColumn.artist => SortKey.artist,
      TrackColumn.album => SortKey.album,
      TrackColumn.added => SortKey.added,
    };

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// "10 Dec 2026".
String formatAddedDate(int epochMs) {
  final d = DateTime.fromMillisecondsSinceEpoch(epochMs);
  return '${d.day} ${_months[d.month - 1]} ${d.year}';
}

/// The draggable border between two resizable columns, in the gap between
/// them. Double-click puts every column back to its default width.
class ColumnResizer extends ConsumerStatefulWidget {
  const ColumnResizer(
      {super.key,
      required this.left,
      required this.right,
      required this.width,
      required this.pxPerWeight});

  final TrackColumn left;
  final TrackColumn right;
  final double width;

  /// How many pixels one unit of weight takes in this table now.
  final double pxPerWeight;

  @override
  ConsumerState<ColumnResizer> createState() => _ColumnResizerState();
}

class _ColumnResizerState extends ConsumerState<ColumnResizer> {
  bool _active = false;

  @override
  Widget build(BuildContext context) {
    final weights = ref.read(trackColumnWeightsProvider.notifier);
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      onEnter: (_) => setState(() => _active = true),
      onExit: (_) => setState(() => _active = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (d) => weights.resize(widget.left,
            widget.right, d.delta.dx / widget.pxPerWeight, 64 / widget.pxPerWeight),
        onHorizontalDragEnd: (_) => unawaited(weights.save()),
        onDoubleTap: () => unawaited(weights.reset()),
        child: Semantics(
          label: 'Resize ${widget.left.label} and ${widget.right.label}',
          child: SizedBox(
            width: widget.width,
            height: double.infinity,
            child: Center(
              child: Container(
                  width: 2,
                  height: 16,
                  color: _active ? Uv.accent : Uv.border),
            ),
          ),
        ),
      ),
    );
  }
}

/// A header cell: the column's name; when [onSort] is set, a click sorts
/// the table by it, and an arrow shows the current order.
class ColumnHeading extends StatelessWidget {
  const ColumnHeading(
      {super.key,
      required this.label,
      required this.sortKey,
      required this.style,
      this.sort,
      this.onSort,
      this.alignEnd = false});

  final String label;
  final SortKey sortKey;
  final TextStyle style;
  final TrackSort? sort;
  final ValueChanged<TrackSort>? onSort;
  final bool alignEnd;

  @override
  Widget build(BuildContext context) {
    final s = sort, onSort = this.onSort;
    final active = s != null && s.key == sortKey;
    final text = Text(label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: alignEnd ? TextAlign.right : TextAlign.left,
        style: active ? style.copyWith(color: Uv.text) : style);
    if (s == null || onSort == null) return text;
    final arrow = Icon(
        s.descending ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded,
        size: 13,
        color: Uv.accentText);
    return Semantics(
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(4),
        onTap: () => onSort(s.clicked(sortKey)),
        child: Row(
            mainAxisAlignment:
                alignEnd ? MainAxisAlignment.end : MainAxisAlignment.start,
            children: [
              if (active && alignEnd) ...[arrow, const SizedBox(width: 3)],
              Flexible(child: text),
              if (active && !alignEnd) ...[const SizedBox(width: 3), arrow],
            ]),
      ),
    );
  }
}
