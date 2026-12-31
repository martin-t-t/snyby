import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../anime/player_item.dart';
import '../data/repo/auto_playlists.dart';
import '../ui/anime/anime_music_page.dart';
import '../ui/anime/anime_search_page.dart';
import '../ui/anime/episode_player.dart';
import '../ui/anime/downloads_page.dart';
import '../ui/anime/files_page.dart';
import '../ui/anime/show_page.dart';
import '../ui/anime/watching_page.dart';
import '../ui/downloads/downloads_page.dart';
import '../ui/import/import_link_page.dart';
import '../ui/import_page.dart';
import '../ui/library/albums_page.dart';
import '../ui/library/artists_page.dart';
import '../ui/library/auto_playlist_page.dart';
import '../ui/library/library_page.dart';
import '../ui/library/playlists_page.dart';
import '../ui/now_playing_page.dart';
import '../ui/search/search_page.dart';
import '../ui/settings_page.dart';
import '../ui/shell.dart';
import '../sync/sync_domain.dart';
import '../ui/stats/stats_page.dart';
import '../ui/sync/pair_page.dart';
import '../ui/sync/sync_page.dart';
import 'part.dart';

GoRouter buildRouter() => GoRouter(
      initialLocation: '/library',
      // Anime opens on its own first page (0.7.0): the start, and any link
      // to Music's while Anime shows.
      redirect: (context, state) {
        final part = ProviderScope.containerOf(context, listen: false)
            .read(partProvider);
        return part == AppPart.anime && state.uri.path == '/library'
            ? AppPart.anime.home
            : null;
      },
      routes: [
        // One branch per section, each with its own navigator, kept alive
        // while another section is shown: the library tab, the search, an
        // import in progress and scroll positions survive switching.
        StatefulShellRoute.indexedStack(
          builder: (context, state, shell) =>
              Shell(location: state.uri.path, child: shell),
          branches: [
            StatefulShellBranch(routes: [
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
                GoRoute(
                  path: 'auto/:name',
                  builder: (_, s) => AutoPlaylistPage(
                      list: AutoPlaylist.byName(s.pathParameters['name'])),
                ),
              ],
            ),
            ]),
            StatefulShellBranch(routes: [
            GoRoute(
              path: '/search',
              builder: (_, s) => SearchPage(
                  initialQuery: s.uri.queryParameters['q'] ?? '',
                  nonce: s.uri.queryParameters['n'] ?? ''),
              routes: [
                GoRoute(
                  path: 'album/:id',
                  builder: (_, s) =>
                      SearchAlbumPage(browseId: s.pathParameters['id']!),
                ),
                GoRoute(
                  path: 'artist/:id',
                  builder: (_, s) =>
                      SearchArtistPage(browseId: s.pathParameters['id']!),
                ),
                GoRoute(
                  path: 'playlist/:id',
                  builder: (_, s) =>
                      SearchPlaylistPage(browseId: s.pathParameters['id']!),
                ),
              ],
            ),
            ]),
            StatefulShellBranch(routes: [
            GoRoute(
              path: '/import',
              builder: (_, _) => const ImportPage(),
              routes: [
                GoRoute(
                  path: 'link',
                  builder: (_, s) => ImportLinkPage(
                      initialText: s.uri.queryParameters['link'] ?? ''),
                ),
              ],
            ),
            ]),
            StatefulShellBranch(routes: [
            GoRoute(
                path: '/downloads', builder: (_, _) => const DownloadsPage()),
            ]),
            StatefulShellBranch(routes: [
            GoRoute(
              path: '/stats',
              builder: (_, _) => const StatsPage(),
              // Stats' links open here, so back returns to Stats.
              routes: [
                GoRoute(
                  path: 'album',
                  builder: (_, s) => AlbumDetailPage(
                      album: s.uri.queryParameters['name'] ?? '',
                      albumArtist: s.uri.queryParameters['artist'] ?? '',
                      base: '/stats'),
                ),
                GoRoute(
                  path: 'artist',
                  builder: (_, s) => ArtistDetailPage(
                      artist: s.uri.queryParameters['name'] ?? '',
                      base: '/stats'),
                ),
              ],
            ),
            ]),
            StatefulShellBranch(routes: [
            GoRoute(
              path: '/sync',
              builder: (_, _) => const SyncPage(),
              routes: [
                GoRoute(
                  path: 'pair',
                  builder: (_, s) => PairPage(
                      mode: PairMode.values
                          .asNameMap()[s.uri.queryParameters['mode']]),
                ),
              ],
            ),
            ]),
            StatefulShellBranch(routes: [
            GoRoute(path: '/settings', builder: (_, _) => const SettingsPage()),
            ]),
            // Anime (0.7.0): its own sections after the shared ones.
            StatefulShellBranch(routes: [
            GoRoute(
              path: '/anime',
              builder: (_, _) => const WatchingPage(),
              routes: [
                GoRoute(
                    path: 'search',
                    builder: (_, _) => const AnimeSearchPage()),
                GoRoute(
                  path: 'show/:id',
                  builder: (_, s) => AnimeShowPage(
                      mediaId: int.tryParse(s.pathParameters['id']!) ?? 0,
                      fromSearch: s.uri.queryParameters['from'] == 'search'),
                  routes: [
                    GoRoute(
                      path: 'music',
                      builder: (_, s) => AnimeMusicPage(
                          mediaId: int.tryParse(s.pathParameters['id']!) ?? 0),
                    ),
                  ],
                ),
                // An episode plays inside the app, next to the sidebar;
                // full screen shows it alone, over the whole screen.
                GoRoute(
                  path: 'play/:id/:ep',
                  builder: (_, s) => EpisodePlayerPage(
                      item: EpisodeItem(
                          int.tryParse(s.pathParameters['id']!) ?? 0,
                          int.tryParse(s.pathParameters['ep']!) ?? 0)),
                ),
                // An opening or ending, in the same player.
                GoRoute(
                  path: 'play/:id/theme/:theme',
                  builder: (_, s) => EpisodePlayerPage(
                      item: ThemeVideoItem(
                          int.tryParse(s.pathParameters['id']!) ?? 0,
                          int.tryParse(s.pathParameters['theme']!) ?? 0)),
                ),
              ],
            ),
            ]),
            StatefulShellBranch(routes: [
            GoRoute(
                path: '/anime/downloads',
                builder: (_, _) => const AnimeDownloadsPage()),
            ]),
            StatefulShellBranch(routes: [
            GoRoute(
                path: '/anime/files',
                builder: (_, _) => const AnimeFilesPage()),
            ]),
            // Anime's own sync (after 0.7.9); pairing is shared with Music's.
            StatefulShellBranch(routes: [
            GoRoute(
              path: '/anime/sync',
              builder: (_, _) => const SyncPage(domain: SyncDomain.anime),
              routes: [
                GoRoute(
                  path: 'pair',
                  builder: (_, s) => PairPage(
                      back: '/anime/sync',
                      mode: PairMode.values
                          .asNameMap()[s.uri.queryParameters['mode']]),
                ),
              ],
            ),
            ]),
          ],
        ),
        GoRoute(path: '/now-playing', builder: (_, _) => const NowPlayingPage()),
      ],
    );
