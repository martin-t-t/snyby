import 'dart:async';

import 'package:xml/xml.dart';

import '../download/fetcher.dart';
import 'video_store.dart';

/// One item of a release feed.
class FeedItem {
  const FeedItem(
      {required this.title,
      required this.link,
      required this.kind,
      this.size,
      this.seeders});
  final String title;

  /// A magnet or a `.torrent` link.
  final String link;
  final RequestKind kind;
  final int? size;

  /// Peers sharing it whole, when the feed says (nyaa.si's `nyaa:seeders`).
  final int? seeders;
}

class FeedProblem implements Exception {
  const FeedProblem(this.message);
  final String message;
  @override
  String toString() => message;
}

final _magnet = RegExp(r'magnet:\?xt=urn:btih:[^\s"<>]+', caseSensitive: false);

/// Whether a feed may offer [link]: a web link or a magnet, nothing else
/// (never a path on this device or a network share).
bool isFeedLink(String link) {
  final l = link.trimLeft().toLowerCase();
  return l.startsWith('https://') ||
      l.startsWith('http://') ||
      l.startsWith('magnet:');
}

bool _isMagnet(String link) => link.toLowerCase().startsWith('magnet:');

/// Reads an RSS 2.0 feed (plan 0.7.1, E5): items with a title and a
/// `.torrent` link (`<enclosure>`, `<link>`) or a magnet anywhere in them.
/// Items without either are left out, and so is any link that isn't
/// `https://`, `http://` or `magnet:` (see [isFeedLink]).
List<FeedItem> parseFeed(String xml) {
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(xml);
  } on XmlException catch (e) {
    throw FeedProblem('Not an RSS feed (${e.message}).');
  }
  final items = doc.findAllElements('item').toList();
  if (items.isEmpty && doc.findAllElements('rss').isEmpty &&
      doc.findAllElements('channel').isEmpty) {
    throw const FeedProblem('Not an RSS feed.');
  }
  final out = <FeedItem>[];
  for (final it in items) {
    final title = it.getElement('title')?.innerText.trim() ?? '';
    if (title.isEmpty) continue;
    String? torrent;
    String? magnet;
    int? size;
    int? seeders;
    final enc = it.getElement('enclosure');
    final encUrl = enc?.getAttribute('url')?.trim();
    if (encUrl != null && isFeedLink(encUrl)) {
      if (_isMagnet(encUrl)) {
        magnet = encUrl;
      } else {
        torrent = encUrl;
      }
      size = int.tryParse(enc?.getAttribute('length') ?? '');
      if (size == 0) size = null;
    }
    final link = it.getElement('link')?.innerText.trim();
    if (link != null && isFeedLink(link)) {
      if (_isMagnet(link)) {
        magnet ??= link;
      } else if (torrent == null &&
          (link.toLowerCase().contains('.torrent') ||
              link.toLowerCase().contains('/download'))) {
        torrent = link;
      }
    }
    for (final e in it.descendantElements) {
      final name = e.name.local.toLowerCase();
      final text = e.innerText.trim();
      if (magnet == null) {
        final m = _magnet.firstMatch(text);
        if (m != null) magnet = m.group(0);
      }
      if (size == null && name.contains('size')) size = parseSize(text);
      if (size == null && name == 'contentlength') size = int.tryParse(text);
      if (name == 'seeders') seeders = int.tryParse(text);
    }
    final pick = torrent ?? magnet;
    if (pick == null) continue;
    out.add(FeedItem(
      title: title,
      link: pick,
      kind: torrent != null ? RequestKind.torrent : RequestKind.magnet,
      size: size,
      seeders: seeders,
    ));
  }
  return out;
}

/// "1.4 GiB", "700 MiB", "1.2 GB" or a number of bytes.
int? parseSize(String s) {
  final m = RegExp(r'^([\d.,]+)\s*([KMGT]?i?B)?$', caseSensitive: false)
      .firstMatch(s.trim());
  if (m == null) return null;
  final n = double.tryParse(m.group(1)!.replaceAll(',', '.'));
  if (n == null) return null;
  final u = (m.group(2) ?? 'B').toUpperCase();
  const k = 1024;
  final mul = switch (u[0]) {
    'K' => k,
    'M' => k * k,
    'G' => k * k * k,
    'T' => k * k * k * k,
    _ => 1,
  };
  return (n * mul).round();
}

typedef FetchText = Future<String> Function(Uri url);

/// The largest feed read (nyaa.si's 75 items are about 100 KB).
const maxFeedBytes = 5 << 20;

/// The longest a whole feed may take to arrive.
const feedDeadline = Duration(seconds: 60);

/// Reads a feed over HTTP(S): at most [maxBytes], no more than [stall]
/// without data, and all of it within [deadline]; past any of them it
/// fails with a [FeedProblem].
Future<String> fetchFeedOverHttp(Uri url,
    {int maxBytes = maxFeedBytes,
    Duration stall = const Duration(seconds: 30),
    Duration deadline = feedDeadline}) async {
  final fetcher = IoFetcher(timeout: stall);
  try {
    return await fetcher.getText(url, maxBytes: maxBytes).timeout(deadline);
  } on TimeoutException {
    throw const FeedProblem('It took too long to answer.');
  } on FetchException catch (e) {
    final m = e.message;
    if (m.startsWith('network error')) {
      throw const FeedProblem('Couldn’t reach it.');
    }
    if (m.endsWith('sent too much')) {
      throw const FeedProblem('It sent too much: not a feed.');
    }
    if (m.endsWith('in time') || m.endsWith('stopped sending')) {
      throw const FeedProblem('It took too long to answer.');
    }
    final code = RegExp(r'answered (\d+)$').firstMatch(m)?.group(1);
    throw FeedProblem(code != null ? 'HTTP $code' : m);
  } on FormatException {
    throw const FeedProblem('Not an RSS feed (not text).');
  } finally {
    // Also stops a read the deadline cut short.
    fetcher.close();
  }
}
