import 'dart:async';

import 'package:logging/logging.dart';

import 'feed_reader.dart';
import 'video_store.dart';

final _log = Logger('video.feeds');

/// An item of a feed that brings something you don't have of a show, by
/// its id [K] in its part.
abstract interface class VideoOffer<K extends Object> {
  K get show;
  FeedItem get item;
}

/// Checks one part's feeds every 30 min while SnyBy runs on the PC
/// (spec §5.2) and keeps what they offer, per show. Nothing downloads
/// without your click.
abstract class VideoFeeds<K extends Object, O extends VideoOffer<K>> {
  VideoFeeds({
    required this.store,
    FetchText? fetch,
    this.every = const Duration(minutes: 30),
    this.deadline = feedDeadline,
  }) : _fetch = fetch ?? fetchFeedOverHttp;

  final VideoStore store;
  final FetchText _fetch;
  final Duration every;

  /// The longest one feed may take: a feed that never ends fails, and the
  /// next check still runs.
  final Duration deadline;

  Timer? _timer;
  bool _checking = false;
  var _offers = <K, List<O>>{};
  final _hidden = <String>{};
  final _c = StreamController<Map<K, List<O>>>.broadcast();

  Stream<Map<K, List<O>>> get offers => _c.stream;
  Map<K, List<O>> get offersNow => Map.unmodifiable(_offers);

  /// Which items are offers, for one check of all the feeds. [have]: the
  /// videos already on a device of yours or on their way.
  Future<List<O> Function(VideoFeed feed, List<FeedItem> items)> matcher(
      Set<VideoRef> have);

  /// A show's offers, the best first.
  Future<List<O>> rank(K show, List<O> offers);

  void start() {
    _timer ??= Timer.periodic(every, (_) => unawaited(check()));
    unawaited(Future<void>.delayed(const Duration(seconds: 10), check));
  }

  void dispose() {
    _timer?.cancel();
    unawaited(_c.close());
  }

  /// Reads every feed that is on; a feed that fails keeps its error.
  Future<void> check() async {
    if (_checking) return;
    _checking = true;
    try {
      final match = await matcher(await _have());
      final all = <O>[];
      for (final f in await store.feeds()) {
        if (!f.enabled) continue;
        try {
          final text = await _fetch(Uri.parse(f.url)).timeout(deadline,
              onTimeout: () =>
                  throw const FeedProblem('It took too long to answer.'));
          final m = match(f, parseFeed(text));
          all.addAll(m);
          await store.feedChecked(f.id, matches: m.length);
        } on Object catch (e) {
          _log.info('feed ${f.name}: $e');
          await store.feedChecked(f.id,
              matches: 0, error: e is FeedProblem ? e.message : '$e');
        }
      }
      final by = <K, List<O>>{};
      for (final o in all) {
        if (_hidden.contains(o.item.link)) continue;
        (by[o.show] ??= []).add(o);
      }
      for (final id in by.keys.toList()) {
        by[id] = await rank(id, by[id]!);
      }
      _offers = by;
      if (!_c.isClosed) _c.add(offersNow);
    } finally {
      _checking = false;
    }
  }

  /// The videos already here or on their way.
  Future<Set<VideoRef>> _have() async {
    final out = {...await store.filesAnywhere()};
    for (final r in await store
        .requestsIn({RequestState.waiting, RequestState.downloading})) {
      final id = r.showId;
      if (id == null) continue;
      for (final e in r.episodes) {
        out.add(VideoRef.of(id, e));
      }
    }
    return out;
  }

  /// "Not this one": hidden until SnyBy restarts.
  void dismiss(O o) {
    _hidden.add(o.item.link);
    drop((x) => x.item.link == o.item.link);
  }

  /// Takes offers off the list (one was just downloaded, say).
  void drop(bool Function(O) gone) {
    _offers = {
      for (final e in _offers.entries)
        if (e.value.where((x) => !gone(x)).toList() case final l
            when l.isNotEmpty)
          e.key: l
    };
    if (!_c.isClosed) _c.add(offersNow);
  }
}
