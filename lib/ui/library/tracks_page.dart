import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers.dart';
import '../widgets/track_list.dart';

class TracksPage extends ConsumerStatefulWidget {
  const TracksPage({super.key});

  @override
  ConsumerState<TracksPage> createState() => _TracksPageState();
}

class _TracksPageState extends ConsumerState<TracksPage> {
  String _search = '';
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _onChanged(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250),
        () => setState(() => _search = v.trim()));
  }

  @override
  Widget build(BuildContext context) {
    final tracks = ref.watch(tracksProvider(_search));
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        child: TextField(
          decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Search title, artist, album',
              border: OutlineInputBorder(),
              isDense: true),
          onChanged: _onChanged,
        ),
      ),
      Expanded(
        child: tracks.when(
          data: (list) => TrackList(tracks: list),
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text('Error: $e')),
        ),
      ),
    ]);
  }
}
