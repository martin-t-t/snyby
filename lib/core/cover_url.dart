// Cover art links SnyBy fetches. A wanted song's cover URL comes from the
// catalog (YouTube Music thumbnails) but travels through sync, so other
// devices only fetch it from the image hosts the catalog actually uses.

/// Largest cover image fetched.
const kMaxCoverBytes = 5 * 1024 * 1024;

/// Hosts (and their subdomains) a cover may come from: YouTube Music
/// thumbnails (lh3.googleusercontent.com, yt3.ggpht.com, i.ytimg.com) and
/// the Cover Art Archive, which redirects to archive.org.
const kCoverHosts = {
  'googleusercontent.com',
  'ggpht.com',
  'ytimg.com',
  'coverartarchive.org',
  'archive.org',
};

/// Whether [url] is an https link to one of [kCoverHosts], with no user
/// info and the default port.
bool isAllowedCoverUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.userInfo.isNotEmpty ||
      (uri.hasPort && uri.port != 443)) {
    return false;
  }
  final host = uri.host.toLowerCase();
  return kCoverHosts.any((h) => host == h || host.endsWith('.$h'));
}

/// Size asked of Google's image servers for an HD cover.
const kHdCoverSuffix = '=w1200-h1200-l90-rj';

/// The URLs to try for an HD version of the catalog cover [url], best
/// first, ending with [url] itself.
///
/// - lh3.googleusercontent.com / yt3.ggpht.com: the size suffix
///   (`=w120-h120-l90-rj`, `=s120`…) asks for 1200 px instead (the server
///   never upscales past the original).
/// - i.ytimg.com video thumbnails: `maxresdefault.jpg` (1280×720), then
///   `hqdefault.jpg` (480×360), which every video has.
List<String> hdCoverCandidates(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || uri.host.isEmpty) return [url];
  final host = uri.host.toLowerCase();
  final out = <String>[];
  if (host.endsWith('googleusercontent.com') || host.endsWith('ggpht.com')) {
    final path = uri.path;
    final eq = path.lastIndexOf('=');
    final slash = path.lastIndexOf('/');
    final base = eq > slash ? path.substring(0, eq) : path;
    if (base.length > 1) {
      out.add(uri.replace(path: '$base$kHdCoverSuffix').toString());
    }
  } else if (videoThumbnailId(url) case final id?) {
    out.add('https://${uri.host}/vi/$id/maxresdefault.jpg');
    out.add('https://${uri.host}/vi/$id/hqdefault.jpg');
  }
  out.add(url);
  return [...{...out}];
}

/// The video id of an i.ytimg.com video thumbnail (`/vi/<id>/…`,
/// `/vi_webp/<id>/…`), or null for other links. Those are 16:9 frames,
/// letterboxed to 4:3 in `hqdefault` and `sddefault`.
String? videoThumbnailId(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return null;
  final host = uri.host.toLowerCase();
  if (host != 'ytimg.com' && !host.endsWith('.ytimg.com')) return null;
  final s = uri.pathSegments;
  if (s.length < 3 || (s[0] != 'vi' && s[0] != 'vi_webp')) return null;
  return RegExp(r'^[\w-]{6,20}$').hasMatch(s[1]) ? s[1] : null;
}
