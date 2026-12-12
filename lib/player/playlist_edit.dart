/// How `MediaKitEngine.updatePlaylist` can turn one playlist into another
/// without loading it all again.
sealed class PlaylistEdit {
  const PlaylistEdit();
}

/// Nothing to change.
class PlaylistSame extends PlaylistEdit {
  const PlaylistSame();
}

/// The songs from [from] on are new, at the end.
class PlaylistAppend extends PlaylistEdit {
  const PlaylistAppend(this.from);
  final int from;
}

/// The song at [at] (not the one playing) goes.
class PlaylistRemove extends PlaylistEdit {
  const PlaylistRemove(this.at);
  final int at;
}

/// The edit that turns [old] (playing entry [oldIndex]) into [next]
/// (playing entry [nextIndex], the same song), or null when the playlist
/// must be built again.
PlaylistEdit? playlistEdit(
    List<String> old, int oldIndex, List<String> next, int nextIndex) {
  if (oldIndex < 0 || oldIndex >= old.length) return null;
  if (nextIndex < 0 || nextIndex >= next.length) return null;
  bool samePrefix(int n) {
    for (var i = 0; i < n; i++) {
      if (old[i] != next[i]) return false;
    }
    return true;
  }

  if (next.length >= old.length) {
    if (nextIndex != oldIndex || !samePrefix(old.length)) return null;
    return next.length == old.length
        ? const PlaylistSame()
        : PlaylistAppend(old.length);
  }
  if (next.length != old.length - 1) return null;
  // Exactly one entry gone: the first place where they differ.
  var at = 0;
  while (at < next.length && old[at] == next[at]) {
    at++;
  }
  for (var i = at; i < next.length; i++) {
    if (old[i + 1] != next[i]) return null;
  }
  if (at == oldIndex) return null; // the song playing: reload
  final expected = at < oldIndex ? oldIndex - 1 : oldIndex;
  return nextIndex == expected ? PlaylistRemove(at) : null;
}
