import 'package:go_router/go_router.dart';

import '../ui/import_page.dart';
import '../ui/library/albums_page.dart';
import '../ui/library/artists_page.dart';
import '../ui/library/library_page.dart';
import '../ui/library/playlists_page.dart';
import '../ui/now_playing_page.dart';
import '../ui/settings_page.dart';
import '../ui/shell.dart';

GoRouter buildRouter() => GoRouter(
      initialLocation: '/library',
      routes: [
        ShellRoute(
          builder: (context, state, child) =>
              Shell(location: state.uri.path, child: child),
          routes: [
            GoRoute(
              path: '/library',
              builder: (_, _) => const LibraryPage(),
              routes: [
                GoRoute(
                  path: 'album',
                  builder: (_, s) => AlbumDetailPage(
                      album: s.uri.queryParameters['name'] ?? '',
                      albumArtist: s.uri.queryParameters['artist'] ?? ''),
                ),
                GoRoute(
                  path: 'artist',
                  builder: (_, s) =>
                      ArtistDetailPage(artist: s.uri.queryParameters['name'] ?? ''),
                ),
                GoRoute(
                  path: 'playlist/:id',
                  builder: (_, s) =>
                      PlaylistDetailPage(playlistId: s.pathParameters['id']!),
                ),
              ],
            ),
            GoRoute(path: '/import', builder: (_, _) => const ImportPage()),
            GoRoute(path: '/settings', builder: (_, _) => const SettingsPage()),
          ],
        ),
        GoRoute(path: '/now-playing', builder: (_, _) => const NowPlayingPage()),
      ],
    );
