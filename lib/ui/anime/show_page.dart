import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';

import '../../anime/anime_links.dart' show animeNoticeKey;
import '../../anime/anime_providers.dart';
import '../../anime/episode_views.dart';
import '../../anime/feeds.dart';
import '../../anime/release_search.dart';
import '../../app/theme.dart';
import '../../core/device_kind.dart';
import '../../core/format_bytes.dart';
import '../../data/db/database.dart';
import '../../data/repo/anime_repository.dart';
import '../../data/repo/episode_repository.dart';
import '../../providers.dart';
import '../widgets/fold_title.dart';
import '../widgets/track_list.dart' show formatDuration;
import '../widgets/uv_widgets.dart';
import 'add_link.dart';
import 'anime_widgets.dart';
import 'feed_download.dart';

final _log = Logger('anime');

/// An episode's place for the user.
enum EpisodeState { watched, next, aired, notAired }

/// The episodes to list for [show] (1 to the last aired, plus the next to
/// air) and the state of each.
List<(int, EpisodeState)> episodeStates(AnimeShow show) {
  final aired = show.aired ?? show.progress;
  final last = show.nextEpisode ?? aired;
  return [
    for (var ep = 1; ep <= last; ep++)
      (
        ep,
        ep <= show.progress
            ? EpisodeState.watched
            : ep > aired
                ? EpisodeState.notAired
                : ep == show.progress + 1
                    ? EpisodeState.next
                    : EpisodeState.aired,
      ),
  ];
}

/// Opens [url] in the browser (Windows; elsewhere nothing yet, as the
/// release pages).
Future<void> openInBrowser(Uri url) async {
  if (!Platform.isWindows) return;
  try {
    await Process.start('explorer.exe', [url.toString()]);
  } on Object catch (e) {
    _log.warning('could not open $url: $e');
  }
}

/// Anime › a show (spec §7.2): where you are, and its episodes; in 0.7.1
/// where each one is, with Play, Download or its progress.
class AnimeShowPage extends ConsumerWidget {
  const AnimeShowPage(
      {super.key, required this.mediaId, this.fromSearch = false});

  final int mediaId;

  /// Opened from the search: the way back says so.
  final bool fromSearch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final found = ref.watch(animeShowProvider(mediaId));
    final show = found.value;
    void back() => backTo(context, '/anime');
    return Scaffold(
      body: show != null
          ? _Show(show: show, back: fromSearch ? 'Search' : 'Watching')
          // Loaded and not there: an old link, or removed by a sync.
          : found.hasValue || found.hasError
              ? NotFoundView('This show isn’t in your list any more.',
                  back: 'Watching', onBack: back)
              : ListView(padding: pagePadding(context), children: [
                  BackLink('Watching', onTap: back),
                ]),
    );
  }
}

/// The sections of a show's page that fold, the same for every show.
const _batchesSection = 'anime_batches';
const _episodesSection = 'anime_episodes';
const _gettingSection = 'anime_getting';

/// Each show's nyaa.si releases, kept while SnyBy runs (searched again
/// after half an hour).
final _browsers = <int, ReleaseBrowser>{};

class _Show extends ConsumerStatefulWidget {
  const _Show({required this.show, required this.back});

  final AnimeShow show;
  final String back;

  @override
  ConsumerState<_Show> createState() => _ShowState();
}

class _ShowState extends ConsumerState<_Show> {
  late ReleaseBrowser _browser;

  @override
  void initState() {
    super.initState();
    _browser = _browserFor(widget.show);
    unawaited(_autoSearch());
    if (!widget.show.onList) {
      unawaited(ref
          .read(animeServiceProvider)
          .refreshOffList(widget.show.mediaId));
    }
  }

  // An AniList refresh while the page is open (more episodes aired): the
  // releases are looked up again for the new count.
  @override
  void didUpdateWidget(_Show old) {
    super.didUpdateWidget(old);
    final show = widget.show;
    if (show.mediaId == old.show.mediaId && show.aired == old.show.aired) {
      return;
    }
    _browser = _browserFor(show);
    unawaited(_autoSearch());
  }

  /// The show's kept browser, or a new one when the show changed on
  /// AniList (more episodes).
  static ReleaseBrowser _browserFor(AnimeShow show) {
    final old = _browsers[show.mediaId];
    if (old != null && old.show.aired == show.aired) return old;
    final b = ReleaseBrowser(show: show, fetch: fetchFeedOverHttp);
    _browsers[show.mediaId] = b;
    // After this frame: the page listens to the old one until rebuilt.
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
    return b;
  }

  /// Searches by itself once you've accepted the notice and the show has
  /// aired.
  Future<void> _autoSearch() async {
    final b = _browser;
    final fresh = b.startedAt != null &&
        DateTime.now().difference(b.startedAt!) < const Duration(minutes: 30);
    if (b.searching || fresh || (widget.show.aired ?? 0) < 1) return;
    final repo = ref.read(repoProvider);
    if (await repo.pref(animeNoticeKey) != '1' || !mounted) return;
    await _search();
  }

  Future<void> _search() async {
    final repo = ref.read(repoProvider);
    final res = int.tryParse(await repo.pref(FeedService.resolutionKey) ?? '');
    final group = await repo.pref(FeedService.groupKey(widget.show.mediaId));
    await _browser.start(group: group, resolution: res ?? 1080);
  }

  Future<void> _searchAsked() async {
    if (!await confirmAnimeNotice(context, ref)) return;
    await _search();
  }

  Future<void> _pick(String key) async {
    final g = [
      for (final x in _browser.groups)
        if (x.key == key) x
    ].firstOrNull;
    if (g != null && g.name != noGroup) {
      await ref
          .read(repoProvider)
          .setPref(FeedService.groupKey(widget.show.mediaId), g.name);
    }
    await _browser.select(key);
  }

  @override
  Widget build(BuildContext context) {
    final show = widget.show;
    final meta = [
      if (show.titleNative != null) show.titleNative!,
      if (show.title != show.titleRomaji) show.titleRomaji,
      if (show.format != null) show.format!.replaceAll('_', ' '),
      if (show.season != null && show.seasonYear != null)
        '${show.season!.toLowerCase()} ${show.seasonYear}',
      progressLine(show),
      airingLine(show, DateTime.now()),
    ].join(' · ');
    final id = show.mediaId;
    final eps = episodeViews(
      show: show,
      deviceId: ref.watch(repoProvider).deviceId,
      files: ref.watch(showEpisodesProvider(id)).value ?? const [],
      positions: ref.watch(showPositionsProvider(id)).value ?? const [],
      requests: ref.watch(animeRequestsProvider).value ?? const [],
      offers: ref.watch(feedOffersProvider).value?[id] ?? const [],
    );
    final windows = Platform.isWindows;
    final episodesOpen = FoldTitle.isOpen(ref, _episodesSection);
    final gettingOpen = FoldTitle.isOpen(ref, _gettingSection);
    // Slivers: only the episodes in view are built, whatever the show's
    // length.
    final top = <Widget>[
      Align(
          alignment: Alignment.centerLeft,
          child: BackLink(widget.back,
              onTap: () => backTo(context, '/anime'))),
      const SizedBox(height: 12),
      DetailHero(
        cover: (size) =>
            AnimeCover(show: show, width: size * 2 / 3, height: size),
        kind: 'anime',
        title: show.title,
        meta: meta,
        actions: [
          AnimeStateChip(show),
          OutlinedButton.icon(
              onPressed: () => context.push('/anime/show/$id/music'),
              icon: const Icon(Icons.music_note_rounded, size: 18),
              label: const Text('Music')),
          if (windows)
            OutlinedButton.icon(
                onPressed: () =>
                    unawaited(openInBrowser(aniListPage(show.mediaId))),
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
                label: const Text('Open on AniList')),
        ],
      ),
      const SizedBox(height: 28),
    ];
    final list = ListenableBuilder(
      listenable: _browser,
      builder: (context, _) {
        final group = _browser.current;
        return SliverMainAxisGroup(slivers: [
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_browser.batches.isNotEmpty) ...[
                  _Batches(show: show, batches: _browser.batches),
                  const SizedBox(height: 20),
                ],
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 16,
                  runSpacing: 4,
                  children: [
                    FoldTitle(
                        section: _episodesSection,
                        title: const SectionTitle('Episodes'),
                        count: eps.length),
                    if ((show.aired ?? 0) > 0)
                      _ReleasePicker(
                        browser: _browser,
                        onSearch: () => unawaited(_searchAsked()),
                        onPick: (k) => unawaited(_pick(k)),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                if (episodesOpen && eps.isEmpty)
                  const MutedText('No episode has aired yet.'),
              ],
            ),
          ),
          if (episodesOpen)
            SliverList.builder(
              itemCount: eps.length,
              itemBuilder: (_, i) => EpisodeRow(
                show: show,
                view: eps[i],
                group: group,
                release: group?.episodes[eps[i].episode],
                onlyIn: _browser.onlyIn(eps[i].episode),
              ),
            ),
        ]);
      },
    );
    final bottom = <Widget>[
      const SizedBox(height: 20),
      UvCard(gap: 6, children: [
        const FoldTitle(
            section: _gettingSection,
            title: SectionTitle('Getting episodes')),
        if (gettingOpen) ...[
          MutedText(windows
              ? 'From nyaa.si (pick a group above the episodes), your feeds, '
                  'your folders and links you add. Nothing downloads until you '
                  'click.'
              : 'Episodes play on your PC for now. A link you add here is '
                  'downloaded by your PC.'),
          const SizedBox(height: 6),
          Wrap(spacing: 10, runSpacing: 8, children: [
            OutlinedButton.icon(
              icon: const Icon(Icons.add_link_rounded, size: 18),
              label: const Text('Add a link'),
              onPressed: () =>
                  unawaited(showAddLinkDialog(context, ref, mediaId: id)),
            ),
          ]),
        ],
      ]),
      const SizedBox(height: 16),
      const MutedText('Progress comes from AniList: change it there. Click '
          "an episode's circle to mark it watched in SnyBy only: AniList "
          "isn't told."),
    ];
    Widget column(List<Widget> children) => SliverToBoxAdapter(
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children));
    return CustomScrollView(slivers: [
      SliverPadding(
        padding: pagePadding(context),
        sliver: SliverMainAxisGroup(
            slivers: [column(top), list, column(bottom)]),
      ),
    ]);
  }
}

/// The width of an episode's "Ep 12" label (up to "Ep 1100").
const episodeLabelWidth = 56.0;

/// What clicking an episode's status icon does: mark it watched or not
/// in SnyBy (never on AniList), or nothing (already watched on AniList,
/// or not aired yet).
enum WatchedToggle { mark, unmark, none }

WatchedToggle watchedToggle(EpisodeView v) => v.watchedOnAniList || !v.aired
    ? WatchedToggle.none
    : v.watchedHere
        ? WatchedToggle.unmark
        : WatchedToggle.mark;

/// An episode's status icon; a click marks it watched or not, in SnyBy
/// only: AniList isn't told, your other devices are (by sync).
class _WatchedMark extends ConsumerWidget {
  const _WatchedMark(
      {required this.mediaId, required this.view, required this.icon});
  final int mediaId;
  final EpisodeView view;
  final Widget icon;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = view;
    final toggle = watchedToggle(v);
    const box = BoxConstraints.tightFor(width: 32, height: 32);
    if (toggle == WatchedToggle.none) {
      return Tooltip(
        message: v.watchedOnAniList ? 'Watched on AniList' : 'Not aired yet',
        child: ConstrainedBox(constraints: box, child: Center(child: icon)),
      );
    }
    final mark = toggle == WatchedToggle.mark;
    return IconButton(
      tooltip: mark
          ? 'Mark as watched (in SnyBy only)'
          : 'Mark as not watched',
      constraints: box,
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      icon: icon,
      onPressed: () => unawaited(ref
          .read(episodeRepoProvider)
          .setWatched(mediaId, v.episode, mark)),
    );
  }
}

/// One episode: its state, and Play, Download or its progress.
class EpisodeRow extends ConsumerWidget {
  const EpisodeRow(
      {super.key,
      required this.show,
      required this.view,
      this.group,
      this.release,
      this.onlyIn});

  final AnimeShow show;
  final EpisodeView view;

  /// "only in a full season": nobody released this episode alone.
  final String? onlyIn;

  /// The nyaa.si group picked above the episodes, and its release of this
  /// episode.
  final ReleaseGroup? group;
  final GroupRelease? release;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = view;
    final windows = Platform.isWindows;
    // The iPhone plays the episodes it has, copied from the PC (0.7.8).
    final plays = windows || DeviceKind.isPhone;
    final watched = v.watchedOnAniList || v.watchedHere;
    final (IconData icon, Color color) = watched
        ? (Icons.check_circle_rounded, Uv.muted)
        : v.next
            ? (Icons.play_circle_outline_rounded, Inks.blue)
            : v.aired
                ? (Icons.circle_outlined, Uv.text)
                : (Icons.schedule_rounded, Uv.muted);
    final Widget trailing = switch (v.where) {
      EpisodeWhere.here when plays => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                  [
                    if (v.resumeAt != null)
                      'stopped at ${formatDuration(v.resumeAt!)}',
                    if (v.watchedHere) 'watched here',
                    formatBytes(v.fileHere!.size),
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: Uv.muted)),
            ),
            const SizedBox(width: 10),
            FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact),
              icon: const Icon(Icons.play_arrow_rounded, size: 18),
              label: const Text('Play'),
              onPressed: () =>
                  context.push('/anime/play/${show.mediaId}/${v.episode}'),
            ),
            if (DeviceKind.isPhone)
              IconButton(
                tooltip: 'Remove from ${DeviceKind.here}',
                icon: const Icon(Icons.delete_outline_rounded, size: 20),
                onPressed: () => unawaited(_removeCopy(context, ref, v)),
              ),
          ],
        ),
      EpisodeWhere.elsewhere when Platform.isIOS => _CopyHere(v.fileElsewhere!),
      EpisodeWhere.here || EpisodeWhere.elsewhere => _label(
          windows ? 'on another device' : 'on your PC', Inks.blue),
      EpisodeWhere.downloading => _Progress(v.request!),
      EpisodeWhere.none || EpisodeWhere.offered
          when release != null && group != null =>
        _Release(mediaId: show.mediaId, group: group!, release: release!),
      EpisodeWhere.offered when windows => _Offer(v.offer!),
      EpisodeWhere.offered => _label('available · get it on your PC', Uv.muted),
      EpisodeWhere.none => _label(
          watched
              ? (v.watchedOnAniList ? 'watched' : 'watched here')
              : !v.aired
                  ? (v.next ? 'up next' : 'not aired yet')
                  : [
                      if (v.next) 'up next',
                      onlyIn ?? (v.next ? null : 'aired'),
                    ].nonNulls.join(' · '),
          v.next ? Inks.blue : Uv.muted),
    };
    return Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      decoration: BoxDecoration(
        color: v.next ? Uv.surface : null,
        border: Border(
          top: const BorderSide(color: Uv.border),
          left: BorderSide(
              color: v.next ? Inks.blue : Colors.transparent, width: 2),
        ),
      ),
      child: Row(children: [
        _WatchedMark(
            mediaId: show.mediaId, view: v, icon: Icon(icon, size: 18, color: color)),
        const SizedBox(width: 6),
        // Narrow: the release's name gets the room.
        Tooltip(
          message: 'Episode ${v.episode}',
          child: SizedBox(
            width: episodeLabelWidth,
            child: Text('Ep ${v.episode}',
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.fade,
                style: TextStyle(
                    fontSize: 14,
                    fontWeight: v.next ? FontWeight.w600 : FontWeight.w400,
                    color: watched || !v.aired ? Uv.muted : Uv.text)),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(child: Align(alignment: Alignment.centerRight, child: trailing)),
      ]),
    );
  }

  /// Deletes the iPhone's copy of an episode, after asking.
  static Future<void> _removeCopy(
      BuildContext context, WidgetRef ref, EpisodeView v) async {
    final here = v.fileHere;
    final copier = ref.read(episodeCopierProvider);
    if (here == null || copier == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Remove episode ${v.episode} from ${DeviceKind.here}?'),
        content: Text('This frees ${formatBytes(here.size)}. It stays on '
            'your PC, and you can copy it again.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Remove')),
        ],
      ),
    );
    if (ok == true) await copier.remove(here);
  }

  static Widget _label(String text, Color color) => Text(text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 12, color: color));
}

/// The group's release of an episode, and Download.
class _Release extends ConsumerWidget {
  const _Release(
      {required this.mediaId, required this.group, required this.release});
  final int mediaId;
  final ReleaseGroup group;
  final GroupRelease release;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final it = release.item;
    final info = [
      if (it.size != null) formatBytes(it.size!),
      if (it.seeders != null) '${it.seeders} seeders',
    ].join(' · ');
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Flexible(
        child: Tooltip(
          message: info.isEmpty ? it.title : '${it.title}\n$info',
          child: Text(it.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: Uv.muted)),
        ),
      ),
      if (it.size != null) ...[
        const SizedBox(width: 10),
        Text(formatBytes(it.size!),
            style: const TextStyle(fontSize: 12, color: Uv.muted)),
      ],
      const SizedBox(width: 10),
      OutlinedButton.icon(
        style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
        icon: const Icon(Icons.download_rounded, size: 16),
        label: const Text('Download'),
        onPressed: () => unawaited(confirmReleaseDownload(context, ref,
            mediaId: mediaId, group: group, r: release)),
      ),
    ]);
  }
}

/// Batches of the show on nyaa.si (every group), each with Download.
class _Batches extends ConsumerWidget {
  const _Batches({required this.show, required this.batches});
  final AnimeShow show;
  final List<BatchRelease> batches;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const small = TextStyle(fontSize: 12, color: Uv.muted);
    final open = FoldTitle.isOpen(ref, _batchesSection);
    return UvCard(gap: 2, children: [
      FoldTitle(
        section: _batchesSection,
        title: const Text('Batches on nyaa.si',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        count: batches.length,
      ),
      for (final b in open ? batches : const <BatchRelease>[])
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            const Icon(Icons.inventory_2_outlined, size: 18, color: Uv.muted),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Tooltip(
                      message: b.item.title,
                      child: Text(b.item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13)),
                    ),
                    Text(
                        [
                          b.range,
                          b.group,
                          if (b.release.resolution != null)
                            '${b.release.resolution}p',
                          if (b.item.size != null) formatBytes(b.item.size!),
                          if (b.item.seeders != null)
                            '${b.item.seeders} seeders',
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: small),
                  ]),
            ),
            const SizedBox(width: 10),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact),
              icon: const Icon(Icons.download_rounded, size: 16),
              label: const Text('Download'),
              onPressed: () =>
                  unawaited(confirmBatchDownload(context, ref, show, b)),
            ),
          ]),
        ),
    ]);
  }
}

/// Above the episodes: the nyaa.si group whose releases they show.
class _ReleasePicker extends StatelessWidget {
  const _ReleasePicker(
      {required this.browser, required this.onSearch, required this.onPick});
  final ReleaseBrowser browser;
  final VoidCallback onSearch;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final b = browser;
    const small = TextStyle(fontSize: 12, color: Uv.muted);
    final again = IconButton(
      tooltip: 'Search nyaa.si again',
      visualDensity: VisualDensity.compact,
      icon: const Icon(Icons.refresh_rounded, size: 18),
      onPressed: b.searching ? null : onSearch,
    );
    const spinner = SizedBox(
        width: 14,
        height: 14,
        child: CircularProgressIndicator(strokeWidth: 2));
    if (b.startedAt == null) {
      return TextButton.icon(
        icon: const Icon(Icons.search_rounded, size: 18),
        label: const Text('Releases on nyaa.si'),
        onPressed: onSearch,
      );
    }
    if (b.groups.isEmpty) {
      return Row(mainAxisSize: MainAxisSize.min, children: [
        if (b.searching) ...[
          spinner,
          const SizedBox(width: 10),
          const Text('Searching nyaa.si…', style: small),
        ] else ...[
          Flexible(
            child: Text(
                b.problem ??
                    (b.batches.isEmpty
                        ? 'No release on nyaa.si'
                        : 'No single-episode release · batches above'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: b.problem != null
                    ? TextStyle(
                        fontSize: 12,
                        color: Theme.of(context).colorScheme.error)
                    : small),
          ),
          again,
        ],
      ]);
    }
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (b.searching) ...[spinner, const SizedBox(width: 10)],
      const Text('Releases from', style: small),
      const SizedBox(width: 10),
      Flexible(
        child: DropdownButton<String>(
          value: b.current?.key,
          isDense: true,
          underline: const SizedBox.shrink(),
          style: const TextStyle(fontSize: 13, color: Uv.text),
          items: [
            for (final g in b.groups)
              DropdownMenuItem(
                  value: g.key,
                  child: Text(g.label,
                      maxLines: 1, overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (k) {
            if (k != null) onPick(k);
          },
        ),
      ),
      again,
    ]);
  }
}

class _Progress extends ConsumerWidget {
  const _Progress(this.request);
  final AnimeRequest request;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final share = request.share;
    final waiting = request.requestState == RequestState.waiting;
    final text = waiting
        ? (Platform.isWindows ||
                request.runBy == ref.read(episodeRepoProvider).deviceId
            ? 'waiting'
            : 'waiting for your PC')
        : share == null
            ? 'starting'
            : 'downloading · ${(share * 100).floor()} %';
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Text(text, style: const TextStyle(fontSize: 12, color: Inks.orange)),
      if (share != null && !waiting) ...[
        const SizedBox(width: 10),
        SizedBox(
          width: 80,
          child: LinearProgressIndicator(
              value: share,
              minHeight: 3,
              color: Inks.orange,
              borderRadius: BorderRadius.circular(3)),
        ),
      ],
    ]);
  }
}

class _Offer extends ConsumerWidget {
  const _Offer(this.offer);
  final FeedOffer offer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final o = offer;
    final info = [
      o.feedName,
      if (o.release.resolution != null) '${o.release.resolution}p',
      if (o.release.group != null) o.release.group!,
      if (o.item.size != null) formatBytes(o.item.size!),
      if (o.release.batch) 'batch',
    ].join(' · ');
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Flexible(
        child: Text(info,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, color: Uv.muted)),
      ),
      const SizedBox(width: 10),
      OutlinedButton(
        style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
        onPressed: () => unawaited(confirmFeedDownload(context, ref, o)),
        child: const Text('Download'),
      ),
    ]);
  }
}

/// An episode on the PC, seen on the iPhone: copy it here to watch it
/// (0.7.8), with its progress while it copies.
class _CopyHere extends ConsumerWidget {
  const _CopyHere(this.from);
  final AnimeEpisode from;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final copier = ref.watch(episodeCopierProvider);
    if (copier == null) {
      return const Text('on your PC',
          style: TextStyle(fontSize: 12, color: Inks.blue));
    }
    return ListenableBuilder(
      listenable: copier,
      builder: (context, _) {
        final c = copier.copyOf(from.mediaId, from.episode);
        if (c == null) {
          return OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact),
            icon: const Icon(Icons.download_rounded, size: 18),
            label: Text('Copy to ${DeviceKind.noun} · ${formatBytes(from.size)}'),
            onPressed: () => unawaited(copier.copy(from)),
          );
        }
        if (c.error != null) {
          return Row(mainAxisSize: MainAxisSize.min, children: [
            Flexible(
              child: Text(c.error!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: Uv.muted)),
            ),
            TextButton(
                onPressed: () => unawaited(copier.copy(from)),
                child: const Text('Retry')),
          ]);
        }
        final share = c.share;
        return SizedBox(
          width: 170,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                  c.received == 0
                      ? 'waiting to copy'
                      : 'copying · ${formatBytes(c.received)}'
                          '${c.total == null ? '' : ' of ${formatBytes(c.total!)}'}',
                  style: const TextStyle(fontSize: 12, color: Uv.muted)),
              const SizedBox(height: 4),
              LinearProgressIndicator(value: share),
            ],
          ),
        );
      },
    );
  }
}
