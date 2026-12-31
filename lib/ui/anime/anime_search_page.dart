import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../anime/anilist.dart';
import '../../anime/anime_providers.dart';
import '../../data/db/database.dart';
import '../../data/repo/anime_repository.dart';
import '../widgets/uv_widgets.dart';
import 'watching_page.dart';

/// Whether one of [show]'s titles has [query] in it.
bool titleHas(AnimeShow show, String query) {
  final q = query.trim().toLowerCase();
  return [
    show.titleRomaji,
    ?show.titleEnglish,
    ?show.titleNative,
    ...show.synonymList,
  ].any((t) => t.toLowerCase().contains(q));
}

/// Anime › Search (0.9.13): the shows on your list and every other one
/// AniList knows. One that isn't on your list opens like the others (its
/// episodes, its music); AniList isn't told.
class AnimeSearchPage extends ConsumerStatefulWidget {
  const AnimeSearchPage({super.key});

  @override
  ConsumerState<AnimeSearchPage> createState() => _AnimeSearchPageState();
}

class _AnimeSearchPageState extends ConsumerState<AnimeSearchPage> {
  final _text = TextEditingController();
  Timer? _debounce;

  /// What AniList is asked for, once the typing pauses.
  String _asked = '';

  /// AniList finds nothing useful with one letter.
  static const _shortest = 2;

  /// Shows seen before, at most.
  static const _seen = 30;

  @override
  void dispose() {
    _debounce?.cancel();
    _text.dispose();
    super.dispose();
  }

  void _ask(String text) {
    _debounce?.cancel();
    if (mounted) setState(() => _asked = text.trim());
  }

  void _changed(String text) {
    setState(() {}); // your own list filters at once
    _debounce?.cancel();
    _debounce =
        Timer(const Duration(milliseconds: 500), () => _ask(text));
  }

  void _clear() {
    _text.clear();
    _ask('');
  }

  bool _opening = false;

  Future<void> _open(AnimeShow show, [AniListEntry? found]) async {
    if (_opening) return;
    _opening = true;
    try {
      if (found != null) await ref.read(animeServiceProvider).keep(found);
      if (mounted) {
        unawaited(context.push('/anime/show/${show.mediaId}?from=search'));
      }
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final pad = pagePadding(context);
    final all = ref.watch(allShowsProvider).value ?? const <int, AnimeShow>{};
    final query = _text.text.trim();
    // Watched here, not while the list is laid out.
    final found = query.length < _shortest || _asked.length < _shortest
        ? null
        : ref.watch(animeSearchProvider(_asked));
    return Scaffold(
      body: LayoutBuilder(builder: (context, c) {
        final width = c.maxWidth - pad.horizontal;
        return CustomScrollView(slivers: [
          SliverPadding(
            padding: pad,
            sliver: SliverMainAxisGroup(slivers: [
              SliverToBoxAdapter(child: _field(query)),
              if (query.isEmpty)
                ..._before(all, width)
              else
                ..._results(all, query, found, width),
            ]),
          ),
        ]);
      }),
    );
  }

  Widget _field(String query) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Align(
          alignment: Alignment.centerLeft,
          child: BackLink('Watching', onTap: () => backTo(context, '/anime')),
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: TextField(
              controller: _text,
              autofocus: true,
              autocorrect: false,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded),
                hintText: 'Search any anime',
                suffixIcon: query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear',
                        icon: const Icon(Icons.close_rounded, size: 20),
                        onPressed: _clear),
              ),
              onChanged: _changed,
              onSubmitted: _ask,
            ),
          ),
        ),
        const SizedBox(height: 20),
      ]);

  static Widget _box(Widget child) => SliverToBoxAdapter(child: child);

  static Widget _title(String text) => _box(Padding(
      padding: const EdgeInsets.only(bottom: 12), child: SectionTitle(text)));

  /// Nothing typed: the shows opened from here before, and those that left
  /// your list.
  List<Widget> _before(Map<int, AnimeShow> all, double width) {
    final seen = [
      for (final s in all.values)
        if (!s.onList) s,
    ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    if (seen.isEmpty) {
      return [
        _box(const MutedText('By its title in English, Japanese or romaji. A '
            'show does not have to be on your AniList list.')),
      ];
    }
    return [
      _title('Seen before'),
      AnimeShowGrid(
          shows: seen.take(_seen).toList(), width: width, onOpen: _open),
    ];
  }

  List<Widget> _results(Map<int, AnimeShow> all, String query,
      AsyncValue<List<AniListEntry>>? asked, double width) {
    final mine = [
      for (final s in all.values)
        if (s.onList && titleHas(s, query)) s,
    ];
    return [
      if (mine.isNotEmpty) ...[
        _title('On your list'),
        AnimeShowGrid(shows: mine, width: width, onOpen: _open),
        _box(const SizedBox(height: 24)),
      ],
      if (query.length >= _shortest) ...[
        _title('On AniList'),
        if (asked == null)
          _box(const MutedText('Searching…'))
        else
          asked.when(
                loading: () => _box(const MutedText('Searching…')),
                error: (_, _) => _unreachable(all, query, width),
                data: (found) {
                  final byId = {
                    for (final e in found)
                      if (all[e.mediaId]?.onList != true) e.mediaId: e,
                  };
                  if (byId.isEmpty) {
                    return _box(MutedText(found.isEmpty
                        ? 'No anime found for “$_asked”.'
                        : 'Nothing else: what AniList found is on your '
                            'list.'));
                  }
                  return AnimeShowGrid(
                    shows: [
                      for (final e in byId.values)
                        AnimeRepository.found(e, all[e.mediaId]),
                    ],
                    width: width,
                    onOpen: (s) => _open(s, byId[s.mediaId]),
                  );
                },
              ),
      ],
    ];
  }

  /// AniList does not answer: the shows SnyBy already knows, and Retry.
  Widget _unreachable(
      Map<int, AnimeShow> all, String query, double width) {
    final known = [
      for (final s in all.values)
        if (!s.onList && titleHas(s, query)) s,
    ];
    return SliverMainAxisGroup(slivers: [
      _box(Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const MutedText("AniList can't be reached, or is busy."),
            OutlinedButton(
                onPressed: () => ref.invalidate(animeSearchProvider(_asked)),
                child: const Text('Retry')),
          ])),
      if (known.isNotEmpty) ...[
        _box(const SizedBox(height: 12)),
        AnimeShowGrid(shows: known, width: width, onOpen: _open),
      ],
    ]);
  }
}
