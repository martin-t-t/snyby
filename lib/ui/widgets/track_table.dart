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

/// When a track was added, for the "Date added" filter.
enum AddedWithin {
  day('Last 24 hours', Duration(days: 1)),
  week('Last 7 days', Duration(days: 7)),
  month('Last 30 days', Duration(days: 30)),
  year('Last 12 months', Duration(days: 365));

  const AddedWithin(this.label, this.span);
  final String label;
  final Duration span;
}

/// The column filters of the library table: text that the title, artist or
/// album contains (case aside), and how recently it was added.
@immutable
class TrackFilters {
  const TrackFilters(
      {this.title = '', this.artist = '', this.album = '', this.added});

  final String title;
  final String artist;
  final String album;
  final AddedWithin? added;

  static const none = TrackFilters();

  bool get isEmpty =>
      title.isEmpty && artist.isEmpty && album.isEmpty && added == null;

  String textOf(TrackColumn c) => switch (c) {
        TrackColumn.title => title,
        TrackColumn.artist => artist,
        TrackColumn.album => album,
        TrackColumn.added => '',
      };

  TrackFilters withText(TrackColumn c, String v) => TrackFilters(
        title: c == TrackColumn.title ? v : title,
        artist: c == TrackColumn.artist ? v : artist,
        album: c == TrackColumn.album ? v : album,
        added: added,
      );

  TrackFilters withAdded(AddedWithin? v) =>
      TrackFilters(title: title, artist: artist, album: album, added: v);

  List<Track> apply(List<Track> tracks, {required DateTime now}) {
    if (isEmpty) return tracks;
    final t = title.trim().toLowerCase();
    final ar = artist.trim().toLowerCase();
    final al = album.trim().toLowerCase();
    final since = added == null
        ? null
        : now.subtract(added!.span).millisecondsSinceEpoch;
    return [
      for (final x in tracks)
        if ((t.isEmpty || x.title.toLowerCase().contains(t)) &&
            (ar.isEmpty || x.artist.toLowerCase().contains(ar)) &&
            (al.isEmpty || x.album.toLowerCase().contains(al)) &&
            (since == null || x.addedAt >= since))
          x,
    ];
  }
}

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

/// A header cell: the column's name, and its filter when [filters] is set.
class ColumnHeading extends StatefulWidget {
  const ColumnHeading(
      {super.key,
      required this.column,
      required this.style,
      this.filters,
      this.onFilters});

  final TrackColumn column;
  final TextStyle style;
  final TrackFilters? filters;
  final ValueChanged<TrackFilters>? onFilters;

  @override
  State<ColumnHeading> createState() => _ColumnHeadingState();
}

class _ColumnHeadingState extends State<ColumnHeading> {
  late final _text =
      TextEditingController(text: widget.filters?.textOf(widget.column) ?? '');

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.filters;
    final onFilters = widget.onFilters;
    final c = widget.column;
    final label = Text(c.label,
        maxLines: 1, overflow: TextOverflow.ellipsis, style: widget.style);
    if (f == null || onFilters == null) return label;
    final active = c == TrackColumn.added
        ? f.added != null
        : f.textOf(c).trim().isNotEmpty;
    if (_text.text != f.textOf(c) && c != TrackColumn.added) {
      _text.text = f.textOf(c);
    }
    final List<Widget> menu = c == TrackColumn.added
        ? [
            MenuItemButton(
                leadingIcon: Icon(
                    f.added == null ? Icons.check_rounded : null,
                    size: 18),
                onPressed: () => onFilters(f.withAdded(null)),
                child: const Text('Any time')),
            for (final w in AddedWithin.values)
              MenuItemButton(
                  leadingIcon: Icon(
                      f.added == w ? Icons.check_rounded : null,
                      size: 18),
                  onPressed: () => onFilters(f.withAdded(w)),
                  child: Text(w.label)),
          ]
        : [
            Padding(
              padding: const EdgeInsets.all(10),
              child: SizedBox(
                width: 240,
                child: TextField(
                  controller: _text,
                  autofocus: true,
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: '${c.label} contains…',
                    prefixIcon: const Icon(Icons.filter_list_rounded, size: 18),
                    suffixIcon: IconButton(
                      tooltip: 'Clear',
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: () {
                        _text.clear();
                        onFilters(f.withText(c, ''));
                      },
                    ),
                  ),
                  onChanged: (v) => onFilters(f.withText(c, v)),
                ),
              ),
            ),
          ];
    return Row(children: [
      Flexible(child: label),
      MenuAnchor(
        menuChildren: menu,
        builder: (context, controller, _) => IconButton(
          tooltip: active ? 'Filter ${c.label} (on)' : 'Filter ${c.label}',
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints.tightFor(width: 26, height: 26),
          iconSize: 15,
          color: active ? Uv.accentText : Uv.muted,
          icon: Icon(active
              ? Icons.filter_alt_rounded
              : Icons.filter_alt_outlined),
          onPressed: () =>
              controller.isOpen ? controller.close() : controller.open(),
        ),
      ),
    ]);
  }
}
