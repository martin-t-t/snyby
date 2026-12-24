import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../data/repo/stats_repository.dart';
import '../../providers.dart';
import '../sync/sync_format.dart';
import '../widgets/h_strip.dart';
import '../widgets/uv_widgets.dart';
import '../ink/page_header.dart';

/// "6 h 42 min", "58 min", "less than a minute".
String formatListening(int ms) {
  final d = Duration(milliseconds: ms);
  if (d.inMinutes < 1) return ms == 0 ? '0 min' : 'less than a minute';
  final h = d.inHours;
  final m = d.inMinutes % 60;
  return h > 0 ? '$h h $m min' : '$m min';
}

/// How many recent plays the page shows: the same with or without plays in
/// the period. [StatsRepository.recentCount] loads the most of these.
int _recentShown(bool wide) => wide ? 5 : 10;

const _periodLabels = {
  StatsPeriod.week: ('This week', 'Week'),
  StatsPeriod.month: ('This month', 'Month'),
  StatsPeriod.year: ('This year', 'Year'),
  StatsPeriod.all: ('All time', 'All time'),
};

/// Listening stats (M4, decision D9): in the sidebar on the PC, from the
/// Library tab on the iPhone.
class StatsPage extends ConsumerStatefulWidget {
  const StatsPage({super.key});

  @override
  ConsumerState<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends ConsumerState<StatsPage> {
  StatsPeriod _period = StatsPeriod.week;
  StatsSummary? _last;

  @override
  Widget build(BuildContext context) {
    final wide = isWide(context);
    final pad = pagePadding(context);
    final async = ref.watch(statsProvider(_period));
    // Keep the previous numbers on screen while a new period loads.
    final s = async.value ?? (async.hasError ? null : _last);
    if (async.value != null) _last = async.value;

    final picker = _PeriodPicker(
        value: _period,
        compact: !wide,
        onChanged: (p) => setState(() => _period = p));
    final head = wide
        ? PageHeader(
            title: 'Stats',
            subtitle: 'what you listen to',
            padding: EdgeInsets.zero,
            actions: [SizedBox(width: 440, child: picker)])
        : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            BackLink('Library', onTap: () => goSection(context, '/library')),
            const PageHeader(
                title: 'Stats',
                subtitle: 'what you listen to',
                padding: EdgeInsets.zero),
            const SizedBox(height: 14),
            picker,
          ]);

    final List<Widget> body;
    if (s == null) {
      body = [
        if (async.hasError)
          MutedText('Stats could not be loaded: ${async.error}', size: 14)
        else
          const Padding(
              padding: EdgeInsets.all(40),
              child: Center(child: CircularProgressIndicator())),
      ];
    } else if (s.plays == 0) {
      body = [
        _Empty(period: s.period),
        if (s.recent.isNotEmpty) ...[
          const SizedBox(height: 20),
          _Recent(s.recent.take(_recentShown(wide)).toList()),
        ],
      ];
    } else {
      body = wide ? _wide(s) : _narrow(s);
    }

    return Scaffold(
      body: ListView(padding: pad, children: [
        head,
        const SizedBox(height: 18),
        ...body,
        const SizedBox(height: 16),
        const MutedText(
            'A song counts once you have heard half of it, or 4 minutes; '
            'listening time is the time spent on those songs. '
            'Weeks start on Monday. Periods count plays since SnyBy 0.5.0; '
            'All time also counts the plays from before.',
            size: 11),
      ]),
    );
  }

  List<Widget> _tiles(StatsSummary s, {required bool wide}) => [
        _Tile('Listening time', formatListening(s.listenedMs),
            s.period == StatsPeriod.all ? 'since SnyBy 0.5.0' : null),
        _Tile('Plays', thousands(s.plays), null),
        if (wide) ...[
          _Tile('Songs', thousands(s.songs), null),
          _Tile('Artists', thousands(s.artists), null),
        ],
      ];

  List<Widget> _wide(StatsSummary s) => [
        Row(children: [
          for (final (i, t) in _tiles(s, wide: true).indexed) ...[
            if (i > 0) const SizedBox(width: 16),
            Expanded(child: t),
          ],
        ]),
        const SizedBox(height: 16),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: _TopSongs(s.topSongs.take(5).toList())),
          const SizedBox(width: 16),
          Expanded(child: _TopArtists(s.topArtists.take(5).toList())),
        ]),
        const SizedBox(height: 16),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: _TopAlbums(s.topAlbums.take(6).toList())),
          const SizedBox(width: 16),
          Expanded(child: _Recent(s.recent.take(_recentShown(true)).toList())),
        ]),
      ];

  List<Widget> _narrow(StatsSummary s) => [
        Row(children: [
          for (final (i, t) in _tiles(s, wide: false).indexed) ...[
            if (i > 0) const SizedBox(width: 10),
            Expanded(child: t),
          ],
        ]),
        const SizedBox(height: 16),
        _TopSongs(s.topSongs.take(5).toList()),
        const SizedBox(height: 16),
        _TopArtists(s.topArtists.take(5).toList()),
        const SizedBox(height: 16),
        _TopAlbums(s.topAlbums.take(6).toList()),
        const SizedBox(height: 16),
        _Recent(s.recent.take(_recentShown(false)).toList()),
      ];
}

class _PeriodPicker extends StatelessWidget {
  const _PeriodPicker(
      {required this.value, required this.onChanged, required this.compact});

  final StatsPeriod value;
  final ValueChanged<StatsPeriod> onChanged;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        border: Border.all(color: Uv.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(children: [
        for (final p in StatsPeriod.values)
          Expanded(
            child: Semantics(
              selected: p == value,
              button: true,
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => onChanged(p),
                child: Container(
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: p == value ? Uv.tint : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    compact ? _periodLabels[p]!.$2 : _periodLabels[p]!.$1,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight:
                          p == value ? FontWeight.w600 : FontWeight.w500,
                      color: p == value ? Uv.accentText : Uv.muted,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile(this.label, this.value, this.sub);

  final String label;
  final String value;
  final String? sub;

  @override
  Widget build(BuildContext context) => UvCard(
        padding: const EdgeInsets.all(16),
        gap: 4,
        children: [
          MutedText(label, size: 12),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value,
                style: const TextStyle(
                    fontFamily: Uv.titleFont,
                    fontSize: 28,
                    fontWeight: FontWeight.w500,
                    color: Uv.text)),
          ),
          if (sub != null) MutedText(sub!, size: 12),
        ],
      );
}

class _Empty extends StatelessWidget {
  const _Empty({required this.period});

  final StatsPeriod period;

  @override
  Widget build(BuildContext context) => UvCard(children: [
        const SectionTitle('Nothing played yet'),
        MutedText(
            period == StatsPeriod.all
                ? 'Songs you listen to on any of your devices show up here.'
                : 'Nothing played ${_periodLabels[period]!.$1.toLowerCase()}. '
                    'A song counts once you have heard half of it, or 4 minutes.',
            size: 14),
      ]);
}

/// One ranked row: number, cover or avatar, title, subtitle, figure.
class _RankRow extends StatelessWidget {
  const _RankRow({
    required this.rank,
    required this.leading,
    required this.title,
    required this.sub,
    required this.trailing,
    required this.onTap,
    this.top = true,
  });

  final int? rank;
  final Widget leading;
  final String title;
  final String sub;
  final String trailing;

  /// Null: not a link.
  final VoidCallback? onTap;
  final bool top;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 7),
        decoration: BoxDecoration(
            border: top
                ? const Border(top: BorderSide(color: Uv.border))
                : null),
        child: Row(children: [
          if (rank != null)
            SizedBox(
              width: 22,
              child: Text('$rank',
                  textAlign: TextAlign.right,
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: rank == 1 ? Uv.accentText : Uv.muted)),
            ),
          if (rank != null) const SizedBox(width: 12),
          leading,
          const SizedBox(width: 12),
          Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w600)),
                  if (sub.isNotEmpty)
                    Text(sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:
                            const TextStyle(fontSize: 12, color: Uv.muted)),
                ]),
          ),
          if (trailing.isNotEmpty) ...[
            const SizedBox(width: 12),
            MutedText(trailing, size: 12),
          ],
        ]),
      ),
    );
  }
}

String _artistOrUnknown(String a) => a.isEmpty ? 'Unknown artist' : a;

class _TopSongs extends ConsumerWidget {
  const _TopSongs(this.songs);

  final List<SongStat> songs;

  @override
  Widget build(BuildContext context, WidgetRef ref) => UvCard(
        padding: const EdgeInsets.all(16),
        gap: 6,
        children: [
          const SectionTitle('Top songs'),
          for (final (i, s) in songs.indexed)
            _RankRow(
              rank: i + 1,
              top: i > 0,
              leading: TrackCover(track: s.track, size: 40, radius: 8),
              title: s.track.title,
              sub: [
                _artistOrUnknown(s.track.artist),
                if (s.track.deleted) 'deleted',
              ].join(' · '),
              trailing: plural(s.plays, 'play'),
              onTap: s.track.deleted ? null : () => _play(ref, s.track.id),
            ),
        ],
      );

  /// Inside the playing queue, like the play history; with nothing queued,
  /// the top songs become the queue.
  Future<void> _play(WidgetRef ref, String id) {
    final player = ref.read(playerProvider);
    if (!player.state.queue.isEmpty) return player.playNow(id);
    final ids = [
      for (final x in songs)
        if (!x.track.deleted) x.track.id,
    ];
    return player.playTracks(ids, start: ids.indexOf(id), shuffle: false);
  }
}

class _TopArtists extends StatelessWidget {
  const _TopArtists(this.artists);

  final List<ArtistStat> artists;

  @override
  Widget build(BuildContext context) => UvCard(
        padding: const EdgeInsets.all(16),
        gap: 6,
        children: [
          const SectionTitle('Top artists'),
          for (final (i, a) in artists.indexed)
            _RankRow(
              rank: i + 1,
              top: i > 0,
              leading: ArtistAvatar(name: a.name, size: 40),
              title: a.name,
              sub: plural(a.plays, 'play'),
              trailing: formatListening(a.listenedMs),
              // The artist page lists the songs whose artist is exactly
              // this name; without one, no link to an empty page.
              onTap: a.page == null
                  ? null
                  // Pushed in Stats: back returns here, Library is
                  // left as it was.
                  : () => context.push(Uri(
                      path: '/stats/artist',
                      queryParameters: {'name': a.page!}).toString()),
            ),
        ],
      );
}

class _TopAlbums extends StatelessWidget {
  const _TopAlbums(this.albums);

  final List<AlbumStat> albums;

  @override
  Widget build(BuildContext context) {
    // Cover, gap and two lines of text, as large as the text is set.
    final scale = MediaQuery.textScalerOf(context);
    final height =
        104 + 6 + (scale.scale(13) + scale.scale(12)) * 1.6 + 8;
    return UvCard(
        padding: const EdgeInsets.all(16),
        gap: 12,
        children: [
          const SectionTitle('Top albums'),
          HStrip(
              height: height,
              arrowCenter: 52,
              gap: 14,
              itemCount: albums.length,
              itemBuilder: (context, i) {
                final a = albums[i];
                return InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: !a.inLibrary
                      ? null
                      : () => context.push(Uri(
                          path: '/stats/album',
                          queryParameters: {
                            'name': a.album,
                            'artist': a.albumArtist,
                          }).toString()),
                  child: SizedBox(
                    width: 104,
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          AlbumCover(
                              album: a.album,
                              albumArtist: a.albumArtist,
                              size: 104,
                              radius: 12),
                          const SizedBox(height: 6),
                          Text(a.album,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w600)),
                          Text('${_artistOrUnknown(a.artist)} · '
                              '${plural(a.plays, 'play')}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 12, color: Uv.muted)),
                        ]),
                  ),
                );
              },
          ),
        ],
      );
  }
}

class _Recent extends ConsumerWidget {
  const _Recent(this.plays);

  final List<RecentPlay> plays;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(servicesProvider).identity.deviceId;
    final myName = ref.watch(deviceNameProvider).value ?? 'This device';
    final now = DateTime.now();
    return UvCard(
      padding: const EdgeInsets.all(16),
      gap: 4,
      children: [
        const SectionTitle('Recently played'),
        for (final (i, p) in plays.indexed)
          _RankRow(
            rank: null,
            top: i > 0,
            leading: TrackCover(track: p.track, size: 36, radius: 8),
            title: p.track.title,
            sub: [
              _artistOrUnknown(p.track.artist),
              if (p.deviceId == me) myName else p.deviceName ?? 'Another device',
              relativeTime(p.playedAt, now),
            ].join(' · '),
            trailing: '',
            // Like the play history: the queue isn't replaced.
            onTap: () => ref.read(playerProvider).playNow(p.track.id),
          ),
      ],
    );
  }
}
