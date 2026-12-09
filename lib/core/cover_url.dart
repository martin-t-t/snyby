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
