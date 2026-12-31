import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';

import '../../anime/anime_music.dart';
import '../../anime/anime_providers.dart';
import '../../anime/anime_themes.dart';
import '../../video/player_item.dart';
import '../../app/part.dart';
import '../../app/theme.dart';
import '../../catalog/ytmusic.dart';
import '../../core/device_kind.dart';
import '../../core/ids.dart';
import '../../data/db/database.dart';
import '../../data/repo/anime_repository.dart';
import '../../download/downloads.dart';
import '../../providers.dart';
import '../search/search_widgets.dart';
import '../widgets/uv_widgets.dart';

final _log = Logger('anime.music');

/// Anime › a show › Music: its openings and endings, to add to Music or to
/// watch, and its soundtrack albums.
class AnimeMusicPage extends ConsumerWidget {
  const AnimeMusicPage({super.key, required this.mediaId});

  final int mediaId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final found = ref.watch(animeShowProvider(mediaId));
    final show = found.value;
    if (show == null) {
      void back() => backTo(context, '/anime');
      return Scaffold(
        body: found.hasValue || found.hasError
            ? NotFoundView('This show isn’t in your list any more.',
                back: 'Watching', onBack: back)
            : ListView(padding: pagePadding(context), children: [
                BackLink('Watching', onTap: back),
              ]),
      );
    }
    final downloads = ref.watch(animeMusicProvider) != null;
    return Scaffold(
      body: ListView(padding: pagePadding(context), children: [
        BackLink(show.title,
            onTap: () => backTo(context, '/anime/show/$mediaId')),
        const SizedBox(height: 12),
        const PageTitle('Music'),
        const SizedBox(height: 6),
        MutedText(show.title, size: 14, maxLines: 2),
        const SizedBox(height: 24),
        _Themes(show: show),
        if (downloads) ...[
          const SizedBox(height: 28),
          _Soundtrack(show: show),
          const LegalLine(),
        ],
      ]),
    );
  }
}

/// Opens [route], one of Music's pages, with Music's own tabs and player.
void _openInMusic(CurrentPart part, GoRouter router, String route) {
  part.choose(AppPart.music);
  router.go(route);
}

String _searchRoute(String q) => '/search?q=${Uri.encodeQueryComponent(q)}';

/// Opens the page [find] gives, or the search for [query] when it gives
/// none or fails.
Future<void> _openFound(BuildContext context, WidgetRef ref,
    {required String query,
    required Future<String?> Function(AnimeMusic music) find}) async {
  final music = ref.read(animeMusicProvider);
  if (music == null) return;
  final part = ref.read(partProvider.notifier);
  final router = GoRouter.of(context);
  String? route;
  try {
    route = await find(music);
  } on Object catch (e) {
    _log.info('could not look up "$query": $e');
  }
  // Closed meanwhile: you went elsewhere yourself.
  if (context.mounted) {
    _openInMusic(part, router, route ?? _searchRoute(query));
  }
}

/// Opens an artist's page in Music: [id]'s, or the one called [name].
Future<void> _openArtist(
    BuildContext context, WidgetRef ref, String name, String? id) =>
    _openFound(context, ref, query: name, find: (music) async {
      final page = id ?? await music.artistPage(name);
      return page == null
          ? null
          : '/search/artist/${Uri.encodeComponent(page)}';
    });

/// "Artist, Artist · details": each artist opens its page.
class _Credits extends ConsumerWidget {
  const _Credits(
      {this.before = '', required this.artists, required this.details});
  final String before;
  final List<ArtistRef> artists;
  final String details;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final links = ref.watch(animeMusicProvider) != null;
    Widget sep(String t) => MutedText(t, size: 12, maxLines: 1);
    // Wraps on a narrow screen: nothing is cut short.
    return Wrap(children: [
      if (before.isNotEmpty)
        sep(artists.isEmpty && details.isEmpty ? before : '$before · '),
      for (final (i, a) in artists.indexed) ...[
        if (i > 0) sep(', '),
        if (links)
          CreditLink(
              text: a.name,
              onTap: () =>
                  unawaited(_openArtist(context, ref, a.name, a.browseId)))
        else
          MutedText(a.name, size: 12, maxLines: 1),
      ],
      if (details.isNotEmpty)
        MutedText(artists.isEmpty ? details : ' · $details',
            size: 12, maxLines: 1),
    ]);
  }
}

// ------------------------------------------------------ openings & endings

class _Themes extends ConsumerStatefulWidget {
  const _Themes({required this.show});
  final AnimeShow show;

  @override
  ConsumerState<_Themes> createState() => _ThemesState();
}

class _ThemesState extends ConsumerState<_Themes> {
  /// What is being looked for: one theme, or all of them.
  final _busy = <int>{};
  int? _done; // of "Add all"
  final _missing = <int>{};

  int get _id => widget.show.mediaId;

  Future<void> _add(List<AnimeTheme> themes, {required bool all}) async {
    final music = ref.read(animeMusicProvider);
    if (music == null || _done != null) return;
    // Read before waiting: the page may be closed by then.
    final messenger = ScaffoldMessenger.of(context);
    final router = GoRouter.maybeOf(context);
    final part = ref.read(partProvider.notifier);
    final container = ProviderScope.containerOf(context, listen: false);
    setState(() {
      if (all) _done = 0;
      _busy.addAll([for (final t in themes) t.id]);
      _missing.removeAll([for (final t in themes) t.id]);
    });
    String message;
    String? playlist;
    try {
      final r = await music.addThemes(widget.show, themes,
          onProgress: (n) {
            if (mounted && all) setState(() => _done = n);
          },
          onMissing: (t) {
            if (mounted) setState(() => _missing.add(t.id));
          });
      playlist = r.playlist?.id;
      message = _summary(r, themes);
    } on CatalogException catch (e) {
      _log.info('themes of $_id: ${e.message}');
      message = 'YouTube Music couldn’t be read. Try again later.';
    } on Object catch (e, st) {
      _log.warning('themes of $_id', e, st);
      message = 'The songs couldn’t be added.';
    }
    container.invalidate(themeSongsProvider(_id));
    if (mounted) {
      setState(() {
        if (all) _done = null;
        _busy.removeAll([for (final t in themes) t.id]);
      });
    }
    final open = playlist;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(message),
        action: open == null || router == null
            ? null
            : SnackBarAction(
                label: 'Open',
                onPressed: () =>
                    _openInMusic(part, router, '/library/playlist/$open')),
      ));
  }

  String _summary(AnimeAddResult r, List<AnimeTheme> themes) {
    final p = r.playlist;
    if (p == null) {
      return themes.length == 1
          ? '“${themes.single.title}” wasn’t found on YouTube Music.'
          : 'None of these songs were found on YouTube Music.';
    }
    return [
      if (r.added > 0)
        'Added ${plural(r.added, 'song')} to “${p.name}”.'
      else
        'Already in “${p.name}”.',
      if (r.notFound > 0) '${r.notFound} not found.',
    ].join(' ');
  }

  void _search(AnimeTheme t) {
    final about = t.artist.isEmpty ? widget.show.title : t.artist;
    _openInMusic(ref.read(partProvider.notifier), GoRouter.of(context),
        _searchRoute('$about ${t.title}'));
  }

  /// The song's album on YouTube Music, or a search for it.
  Future<void> _open(AnimeTheme t) async {
    if (_busy.contains(t.id)) return;
    setState(() => _busy.add(t.id));
    final about = t.artist.isEmpty ? widget.show.title : t.artist;
    await _openFound(context, ref, query: '$about ${t.title}',
        find: (music) async {
      final album = (await music.find(widget.show, t))?.album?.browseId;
      return album == null
          ? null
          : '/search/album/${Uri.encodeComponent(album)}';
    });
    if (mounted) setState(() => _busy.remove(t.id));
  }

  @override
  Widget build(BuildContext context) {
    final themes = ref.watch(animeThemesProvider(_id));
    final canAdd = ref.watch(animeMusicProvider) != null;
    final list = themes.value ?? const <AnimeTheme>[];
    final songs =
        ref.watch(themeSongsProvider(_id)).value ?? const <int, String>{};
    final done = _done;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 16,
        runSpacing: 8,
        children: [
          const SectionTitle('Openings & endings'),
          if (canAdd && list.isNotEmpty)
            FilledButton.icon(
              onPressed: _busy.isNotEmpty
                  ? null
                  : () => unawaited(_add(list, all: true)),
              icon: const Icon(Icons.library_add_rounded, size: 18),
              label: Text(done == null
                  ? 'Add all to Music'
                  : 'Finding songs… $done of ${list.length}'),
            ),
        ],
      ),
      const SizedBox(height: 8),
      if (themes.isLoading)
        const MutedText('Looking for the openings and endings…')
      else if (themes.hasError)
        _Retry('AnimeThemes couldn’t be read.',
            onRetry: () => ref.invalidate(animeThemesProvider(_id)))
      else if (list.isEmpty)
        const MutedText('AnimeThemes lists no opening or ending for this show.')
      else
        for (final t in list)
          _ThemeRow(
            theme: t,
            sourceKey: songs[t.id],
            busy: _busy.contains(t.id),
            missing: _missing.contains(t.id),
            onWatch: t.video != null &&
                    (Platform.isWindows || DeviceKind.isPhone)
                ? () => context.push(ThemeVideoItem(_id, t.id).route)
                : null,
            onAdd: canAdd ? () => unawaited(_add([t], all: false)) : null,
            onSearch: () => _search(t),
            onOpen: canAdd ? () => unawaited(_open(t)) : null,
          ),
    ]);
  }
}

class _ThemeRow extends ConsumerWidget {
  const _ThemeRow({
    required this.theme,
    required this.sourceKey,
    required this.busy,
    required this.missing,
    required this.onWatch,
    required this.onAdd,
    required this.onSearch,
    required this.onOpen,
  });

  final AnimeTheme theme;

  /// The song it is on YouTube Music, once found.
  final String? sourceKey;
  final bool busy;
  final bool missing;
  final VoidCallback? onWatch;
  final VoidCallback? onAdd;
  final VoidCallback onSearch;

  /// A tap on the title.
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = theme;
    final key = sourceKey;
    final status = key == null
        ? SongStatus.none
        : ref.watch(songStatusesProvider).value?[key] ?? SongStatus.none;
    final active = key == null
        ? null
        : ref
            .watch(queueStateProvider)
            .value
            ?.active
            .where((a) => a.song.id == wantedIdForSource(key))
            .firstOrNull;
    final label = missing
        ? ('Not found', Uv.muted)
        : statusLabel(status, progress: active?.progress?.fraction);
    final details = [
      if (t.episodes != null) 'ep ${t.episodes}',
      if (t.spoiler) 'spoilers in the video',
    ].join(' · ');
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 58),
      child: Row(children: [
        SizedBox(
            width: 44,
            child: Text(t.label,
                maxLines: 1,
                style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Uv.accentText))),
        Expanded(
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                InkWell(
                  onTap: onOpen,
                  borderRadius: BorderRadius.circular(4),
                  child: Text(t.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w500)),
                ),
                _Credits(
                    artists: [for (final a in t.artists) ArtistRef(a)],
                    details: details),
              ]),
        ),
        if (onWatch != null)
          IconButton(
            tooltip: 'Watch',
            color: Uv.accentText,
            icon: const Icon(Icons.play_circle_outline_rounded),
            onPressed: onWatch,
          ),
        if (label != null && !busy)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(label.$1,
                style: TextStyle(fontSize: 12, color: label.$2)),
          ),
        if (busy)
          const SizedBox.square(
              dimension: 48,
              child: Center(
                  child: SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2))))
        else if (missing)
          TextButton(onPressed: onSearch, child: const Text('Search'))
        else if (onAdd != null &&
            (status == SongStatus.none || status == SongStatus.notFound))
          IconButton(
            tooltip: 'Add to Music',
            color: Uv.accentText,
            icon: const Icon(Icons.add_circle_outline_rounded),
            onPressed: onAdd,
          ),
      ]),
    );
  }
}

// ------------------------------------------------------------- soundtrack

class _Soundtrack extends ConsumerWidget {
  const _Soundtrack({required this.show});
  final AnimeShow show;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final albums = ref.watch(animeSoundtrackProvider(show.mediaId));
    final list = albums.value ?? const <CatalogAlbum>[];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionTitle('Soundtrack'),
      const SizedBox(height: 8),
      if (albums.isLoading)
        const MutedText('Looking for the soundtrack…')
      else if (albums.hasError)
        _Retry('YouTube Music couldn’t be read.',
            onRetry: () =>
                ref.invalidate(animeSoundtrackProvider(show.mediaId)))
      else if (list.isEmpty)
        const MutedText('No soundtrack album found on YouTube Music.')
      else
        for (final a in list)
          InkWell(
            borderRadius: BorderRadius.circular(Uv.radiusControl),
            onTap: () => _openInMusic(
                ref.read(partProvider.notifier),
                GoRouter.of(context),
                '/search/album/${Uri.encodeComponent(a.browseId)}'),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(children: [
                CatalogCover(url: a.cover(120), seed: a.title, size: 48),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(a.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 14, fontWeight: FontWeight.w500)),
                        _Credits(
                            before: a.kind,
                            artists: a.artists.isNotEmpty || a.artist.isEmpty
                                ? a.artists
                                : [ArtistRef(a.artist)],
                            details: a.year == null ? '' : '${a.year}'),
                      ]),
                ),
                const Icon(Icons.chevron_right_rounded, color: Uv.muted),
              ]),
            ),
          ),
    ]);
  }
}

class _Retry extends StatelessWidget {
  const _Retry(this.message, {required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        children: [
          MutedText(message),
          OutlinedButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      );
}
