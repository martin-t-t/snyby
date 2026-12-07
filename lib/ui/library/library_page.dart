import 'package:material_ui/material_ui.dart';

import 'albums_page.dart';
import 'artists_page.dart';
import 'playlists_page.dart';
import 'tracks_page.dart';

class LibraryPage extends StatelessWidget {
  const LibraryPage({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Library'),
          bottom: const TabBar(isScrollable: true, tabs: [
            Tab(text: 'Tracks'),
            Tab(text: 'Albums'),
            Tab(text: 'Artists'),
            Tab(text: 'Playlists'),
          ]),
        ),
        body: const TabBarView(children: [
          TracksPage(),
          AlbumsPage(),
          ArtistsPage(),
          PlaylistsPage(),
        ]),
      ),
    );
  }
}
