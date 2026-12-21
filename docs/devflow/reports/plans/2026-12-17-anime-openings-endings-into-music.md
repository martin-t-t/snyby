# Plan — An anime's Music page: openings, endings, soundtrack

*Revised 2026-12-21. This replaces the 2026-12-17 version, which put an "Openings & endings"
section on the show page.*

**Goal.**
1. An anime's page (Anime › a show) gets a **Music** button. It opens the show's own **Music**
   page.
2. That page lists the openings and endings (OP1, OP2, ED1…).
   - Each song can be **added to Music**: it is downloaded into the library, in a playlist named
     after the show. **Add all to Music** does every song at once.
   - When the opening or ending has a **video**, **Watch** plays it in the **same player as
     episodes**.
3. A **Soundtrack** section lists the show's OST albums found on YouTube Music. One click opens
   the album page that already exists, where it can be added.

**Decisions.**
- *From 2026-12-17, with the user:*
  - **Add all.** One click adds every song found, without a review list. Each row also has its
    own add button. Clicking again later adds only the missing songs and never creates a second
    playlist.
  - **No wrong songs.** A theme the strict matcher (`matchScore`) refuses shows **Not found**,
    with **Search**, which opens the music search prefilled.
- *2026-12-21, from the user:*
  - A dedicated button and page.
  - Videos can be watched.
  - Videos play in the episode player.
  - Soundtrack ("maybe OST").
- *Confirmed with the user, 2026-12-21:*
  - **Soundtrack included**, as YouTube Music albums.
  - Videos are **streamed** from AnimeThemes, never downloaded.
  - The button and the page are called **Music** (correct English, rather than "Musics").

**Out of scope.**
- TV & Movies.
- Downloading theme videos.
- Videos for soundtrack tracks.
- A bulk action over every show.
- A version bump or release.

---

## Architecture

```
AnimeShowPage ── "Music" button ──► AnimeMusicPage  /anime/show/:id/music   (new)
                                     ├─ Openings & endings: animeThemesProvider ─► AnimeThemesReader
                                     │     Add / Add all ─► AnimeMusic ─► ImportService.match + Downloads.add
                                     │     Watch ─► /anime/play/:id/theme/:key ─► EpisodePlayerPage (ThemeVideo)
                                     └─ Soundtrack: animeSoundtrackProvider ─► Catalog.search ─► /search/album/:id
```

Reused as is:
- `ImportService.match`, which does a paced YouTube Music search and a strict `bestMatch`.
- `Downloads.add(song, playlistId:)`.
- `LibraryRepository` playlists and prefs.
- `songStatusesProvider`.
- The `/search/album/:id` page.
- `EpisodePlayerPage` and its mpv options, after a small refactor (Task 6).

### Theme sources (changed: both are read, AnimeThemes leads)

1. **AnimeThemes** (public API, no key) is the **only source of videos**, so it is always asked.
   The request is
   `GET https://api.animethemes.moe/anime?filter[has]=resources&filter[site]=AniList&filter[external_id]={mediaId}&include=animethemes.song.artists,animethemes.animethemeentries.videos`.
   It answers
   `{"anime":[{"animethemes":[{"type":"OP"|"ED"|…,"sequence":1|null,"song":{"title":…,"artists":[{"name":…}]}|null,"animethemeentries":[{"version":1|null,"episodes":"1-26"|null,"videos":[{"link":"https://v.animethemes.moe/X-OP1.webm","resolution":1080,"nc":true|false,"source":"BD"|…}]}]}]}]}`.
2. **Jikan** (public MyAnimeList API, no key), when the show has `idMal`. The request is
   `GET https://api.jikan.moe/v4/anime/{idMal}/themes` and it answers
   `{"data":{"openings":[String],"endings":[String]}}`, with lines such as
   `1: "Gurenge (紅蓮華)" by LiSA (eps 1-19)`. It brings the themes AnimeThemes lacks (it covers
   more shows) and the Japanese title, which gives YouTube Music a second chance.

Neither API answered from the planning machine (AnimeThemes 503, Jikan unreachable). The fixtures
are hand-written from these documented shapes, and Task 9 checks them on real answers.

---

## Task 1 — `ImportSite.anime` and a public `sourceKeysIn` (unchanged)

Files: `lib/import/sources.dart`, `lib/import/import_service.dart`.
1. Add `anime('anime themes')` to `enum ImportSite`.
2. In `readLink`'s exhaustive switch, use `case ImportSite.csv || ImportSite.anime:`, still
   throwing `ImportException('Not a link')`.
3. Rename `_sourceKeysIn` to a public `sourceKeysIn` (doc: "The source keys of every live item in
   [playlistId], resolved or pending.") and update its one caller in `update`.
4. `readLink` is the only exhaustive switch over `ImportSite` (checked).

## Task 2 — `AnimeThemesReader` (`lib/anime/anime_themes.dart`)

```dart
enum ThemeKind { opening, ending }

class AnimeTheme {
  const AnimeTheme({required this.kind, required this.sequence, required this.title,
      required this.artist, this.altTitle, this.episodes, this.video});
  final ThemeKind kind;
  final int sequence;
  final String title;        // romaji / Latin
  final String? altTitle;    // Japanese title from Jikan, if any
  final String artist;       // names joined with ", "
  final String? episodes;    // "1-19"
  final Uri? video;          // AnimeThemes .webm, validated (see below); null: no Watch
  String get label => '${kind == ThemeKind.opening ? 'OP' : 'ED'}$sequence';
  /// Stable id of a theme within a show: routes and caches use it, never a list position.
  String get key => '$label|${title.toLowerCase()}|${artist.toLowerCase()}';
  SourceTrack get source => SourceTrack(title: title, artist: artist);
  SourceTrack? get altSource => altTitle == null ? null : SourceTrack(title: altTitle!, artist: artist);
}

class ThemesUnavailable implements Exception { … reason … }

class AnimeThemesReader {
  AnimeThemesReader(this.fetcher, {Uri? jikan, Uri? animeThemes});
  Future<List<AnimeTheme>> themes({required int mediaId, int? idMal});
}
```

**Reading.**
- Ask AnimeThemes, and Jikan when `idMal != null`, **in parallel** (`Future.wait`, each wrapped so
  that one failure doesn't cancel the other).
- Call `fetcher.getText(uri, maxBytes: 2 << 20)` and build each `Uri` with `queryParameters`.
- Read the JSON with `is` checks, never bare `as`. A `FetchException`, `FormatException` or
  `TypeError` from a source means that source failed (SEC-4).

**Failure rules (QA-6).**
- Throw `ThemesUnavailable` when every source asked failed, or when one failed and the others
  answered empty.
- Return `[]` only when every source asked answered and none listed a theme.

**Dedupe within AnimeThemes first (QA-2a/b).** The key is
`kind + normalizedWords(title) + normalizedWords(artist)`. The same song as an OP **and** an ED
stays twice, because the kinds differ.
- When two themes share a key, keep the one that has a video.
- If both have one, or neither does, keep the one with the lower sequence, a null sequence counting as larger than any explicit one (QA-16).
- The copy that is dropped gives up its sequence number: the numbering for `sequence: null` is
  counted after dedupe, over the themes kept.

**Merge.** AnimeThemes leads. For each Jikan theme, in Jikan order, find **one** AnimeThemes
theme of the same `kind` that is not taken yet (QA-2c):
1. First, by title: the normalized words of the Jikan `title`, or of its `altTitle`, are equal
   to those of the AnimeThemes title, **and are not empty** (QA-11). A title made only of
   symbols never matches by title.
2. Else, by sequence: the same `sequence` **and** at least one normalized title word in common.
   A sequence alone never matches, because a different song at the same number is a different
   theme.

What happens next:
- If a theme matches, it is marked taken. It keeps its own title, artist, sequence and video,
  and takes Jikan's `altTitle` when it has none.
- If none matches, the Jikan theme is added as it is (without a video). If its `sequence`
  collides with a kept theme of the same kind, it keeps the number anyway: the label shows it
  twice, and the `key` still differs by title.

Then run the same `kind+title+artist` dedupe once more over the **final** list (QA-12): two
identical Jikan lines would otherwise give two rows with the same `key`. Then sort: openings
by sequence, then endings by sequence. When two have the same sequence, AnimeThemes comes
first.

**Limits.** Keep at most 100 themes, and cut the title, alt title and artist to 200 characters
each (SEC-2). The `key` is built from the cut values.

**Jikan line parser**, `AnimeTheme? parseJikanTheme(String line, ThemeKind kind, int index)`.
These rules are unchanged:
- A line over 512 characters gives `null` (SEC-1).
- The regex is `^\s*#?(\d+)?:?\s*"(.+?)"\s+by\s+(.+?)(?:\s+\((eps?\.?\s*[^)]*)\))?\s*$`,
  case-insensitive.
- The sequence is `int.tryParse(g1) ?? index + 1` (SEC-3).
- A bracketed CJK tail of the title becomes `altTitle`. It is CJK when it contains
  `\p{Script=Han}`, `\p{Script=Hiragana}`, `\p{Script=Katakana}` or `\p{Script=Hangul}`.
- `(CV: …)` is removed from the artist.
- The episodes come without their `eps` prefix.
- A line that doesn't match gives `null`.

**AnimeThemes parser.**
- Read `anime[0].animethemes` and keep `OP`/`ED` only. Skip a theme whose `song` is null or whose
  title is empty.
- A null `sequence` takes the smallest number, from 1 up, that no theme of that kind kept so far
  uses and that no explicit `sequence` of that kind in the answer uses (QA-13). It is computed
  after the dedupe above.
- The artist is every `artists[].name`, joined with ", ".
- The episodes are those of the first entry with `episodes`.
- `{"anime":[]}` gives `[]`.

**Video**, a pure `Uri? pickThemeVideo(List<Object?> entries)`.
- Take the first entry whose `version` is null or 1 and that has videos, else any entry with
  videos.
- Among its videos, pick:
  1. `nc == true` (no credits) first,
  2. then the largest `resolution` up to 1080,
  3. else the smallest above 1080.
- Accept the `link` **only** if it parses as a `Uri` with:
  - the scheme `https`;
  - the host exactly `v.animethemes.moe` (an exact string compare, not a suffix);
  - no userinfo, no port other than 443, no query and no fragment;
  - a path ending in `.webm`.

  Otherwise return `null`, so no Watch button (SEC-7).
- **The theme player's mpv options** (Task 6) add `ytdl=no` and
  `load-unsafe-playlists=no` to `episodeMpvOptions`.
  - Also add `demuxer-lavf-o=protocol_whitelist=[tcp,tls,https]`.
    - The page already sets each option with `native.setProperty` before `open`
      (episode_player.dart ≈258).
    - Set after create, this replaces media_kit's own list, which also allows `file`, `data`,
      `http`, `udp` and `crypto`.
    - A new player is made per page, so episodes are not affected.
  - The trust root is animethemes.moe in every case (SEC-7).

## Task 3 — `AnimeMusic` (`lib/anime/anime_music.dart`) (unchanged)

`ThemeMatch(theme, song)`, `AnimeAddResult(playlist, added, already, notFound)`.

```dart
class AnimeMusic {
  AnimeMusic({required this.imports, required this.repo, required this.add});
  static String playlistKey(int mediaId) => 'anime_themes_playlist:$mediaId';
  Future<List<ThemeMatch>> match(String showTitle, List<AnimeTheme> themes);
  Future<AnimeAddResult> addAll(AnimeShow show, List<ThemeMatch> matches);
  Future<AnimeAddResult> addOne(AnimeShow show, ThemeMatch m);
}
```

**`match`.**
1. Call `imports.match(SourceList(site: ImportSite.anime, name: showTitle, tracks: [for t in
   themes: t.source]))`.
2. Run a second pass over the alt sources of the themes still unmatched. Map its results back by
   index into that filtered list (R2-5).

**The playlist, `_playlistFor`.**
1. The pref's playlist, if it is still live.
2. Else a live playlist named `show.title` (case ignored). If several, the oldest by
   `createdAt`, then by `id` (QA-7, N3).
3. Else `createPlaylist(show.title)`.
4. Always store the id in the pref.

**`_serial(mediaId, body)`** chains the runs per show, and an error never carries over to the
next run (QA-2, R2-3):

```dart
final next = (_runs[id] ?? Future<void>.value()).catchError((_) {}).then((_) => body());
_runs[id] = next.then((_) {}, onError: (_) {});
return next;
```

**`addAll`** (inside `_serial`).
1. If no match has a song, throw `StateError('nothing found')` before taking any playlist (QA-1).
2. Take the playlist, and `have = imports.sourceKeysIn(id)`.
3. Count each match: `already` when its key is in `have`, `added` after `add(...)`, `notFound`
   when it has no song.

**`addOne`** (inside `_serial`) throws `ArgumentError` when `m.song == null`, before taking any
playlist.

## Task 4 — Soundtrack lookup (`lib/anime/anime_soundtrack.dart`)

```dart
/// The show's soundtrack albums on YouTube Music, best first, at most 6.
Future<List<CatalogAlbum>> findSoundtracks(Catalog catalog, AnimeShow show);
/// Pure, tested: keeps the albums that are a soundtrack of this show.
List<CatalogAlbum> soundtrackAlbums(List<CatalogAlbum> albums, List<String> showTitles);
```

- **Search.** Query `"${show.titleRomaji} original soundtrack"`. When `titleEnglish` differs, a
  second query is `"${show.titleEnglish} soundtrack"`. Both go through `catalog.search(q)`, and
  only `.albums` is used. A `CatalogException` on one query is ignored; when both fail, throw
  `CatalogException`.
- **Show titles** passed to the filter: `titleRomaji`, `titleEnglish` and `titleNative`, when
  each is set (QA-7).
- **`soundtrackAlbums`.** Keep an album when both are true:
  - **It is a soundtrack.** Its normalized words contain the whole word `soundtrack`, `ost`,
    `score` or `bgm`, or its raw title contains `サウンドトラック` or `オリジナル`. These are
    whole words, so "Ghost" doesn't count.
  - **It is this show's.** One of these holds:
    - It shares a significant word with a show title. A significant word is normalized, at least
      3 characters, and not `the`, `no`, `and`, `season` or `part`. A CJK run counts as one word,
      so `鬼滅の刃` matches through `titleNative`.
    - Or, for short titles ("K", "86"), the album's normalized title starts with the whole
      normalized show title, followed by a word break.
  - A loose word match ("Re:Zero" → "zero") can let in another show's OST. That is accepted: it
    is only a link, and nothing is added without a click.

  Then dedupe by `browseId`, keep the order (YouTube's ranking), and take 6.
- **Provider** (Task 5): `animeSoundtrackProvider`, a `FutureProvider.family<List<CatalogAlbum>,
  int>` keyed by `mediaId`, with `retry: (_, _) => null` and not autoDispose. It gets the show
  with `await ref.watch(animeShowProvider(id).future)` (ARCH-7). That provider is autoDispose, so
  `watch` keeps it alive while waiting. This costs one search pair per show per run.

## Task 5 — Providers (`lib/anime/anime_providers.dart`)

- `animeThemesReaderProvider`, `animeThemesProvider` (family `(mediaId, idMal)`,
  `retry: (_, _) => null`, kept for the run; Retry calls `ref.invalidate`) and
  `animeMusicProvider`, as in the previous plan (ARCH-3 of 2026-12-17).
- `animeSoundtrackProvider` (Task 4). When `downloadsProvider` is null it returns `[]`.
- **`themeVideoProvider`**, a `FutureProvider.autoDispose.family<AnimeTheme?, (int, String)>`
  for `(mediaId, key)` (ARCH-7, QA-5). The player keeps it alive while it waits: it holds a
  `ref.listenManual(themeVideoProvider(k), (_, _) {})` subscription from `initState` until
  `dispose`, then awaits `.future` (QA-10).
  1. `final show = await ref.watch(animeShowProvider(id).future);`. The show is awaited, so
     `idMal` is never read before the show is known, and no second themes key is created.
  2. A null show gives `null`.
  3. Then `await ref.watch(animeThemesProvider((id, show.idMal)).future)`, and the theme whose
     `key` is equal, else `null`.
  4. Errors propagate, and the player shows them.

  The Music page reads the **same** `animeThemesProvider` key, so a route opened from the page
  resolves from the cached list without a new request.
- **Keys across runs (QA-4).** A Watch route only lives while the app runs, and it is never
  saved. A cold start or Retry that refetches can change the list, for example when AnimeThemes
  is down and the list comes from Jikan alone. The player then shows "This video isn't available
  right now." with a Back button, never a wrong video.

## Task 6 — The same player for theme videos (`lib/ui/anime/episode_player.dart`)

**What plays.** It is a sealed type, in a new file `lib/anime/player_item.dart`:

```dart
sealed class PlayerItem {
  const PlayerItem(this.mediaId);
  final int mediaId;
  String get route;   // the encoded location, as context.push takes it
  String get backTo;  // where leaving goes when nothing can be popped
}
final class EpisodeItem extends PlayerItem {
  const EpisodeItem(super.mediaId, this.episode);
  final int episode;
  @override String get route => '/anime/play/$mediaId/$episode';
  @override String get backTo => '/anime/show/$mediaId';
}
final class ThemeVideoItem extends PlayerItem {
  const ThemeVideoItem(super.mediaId, this.key);
  final String key;   // AnimeTheme.key, raw (never decoded by us)
  @override String get route => '/anime/play/$mediaId/theme/${Uri.encodeComponent(key)}';
  @override String get backTo => '/anime/show/$mediaId/music';
}
```

**The router** (`lib/app/router.dart`). Under `/anime`, add `play/:id/theme/:key`. The builder
is `EpisodePlayerPage(item: ThemeVideoItem(id, s.pathParameters['key']!))`.
- go_router **already decodes** path parameters (go_router 18.1.5 `match.dart:207`), so the key
  is used as it comes. It is **never** decoded a second time. A second decode would throw on a
  title with "100%" or change the key (SEC-6, QA-1, ARCH-2).
- The existing `play/:id/:ep` builder becomes `EpisodePlayerPage(item: EpisodeItem(id, ep))`.
- The order is harmless, because `:ep` matches exactly three segments (ARCH-8). The router test
  still checks it.
- **No URL ever goes into a route or into `extra`.** The player looks the video up again from
  the key (SEC-8).

**The page.** `EpisodePlayerPage({required PlayerItem item})` replaces `mediaId`/`episode`.
- The two router builders are the only call sites. Every `widget.episode` and `widget.mediaId`
  becomes `item`/`item.mediaId`, so the compiler lists every place to decide on.
- **The label** is page state, because `PlayerItem` is const (ARCH-10). Add
  `final _label = ValueNotifier<String>(…)`:
  - `Episode $episode` for an episode;
  - for a theme, the label from the key (`OP1`) at first, then `OP1 · Gurenge` once the theme
    has loaded.

  The title line (≈1142, 1217) and the remote state title (≈703) use it (ARCH-3, QA-6). The
  screenshot name (≈659) keeps `E$episode` for episodes, unchanged, and uses `OP1` for a theme.
  The next labels are hidden for a theme (`_hasNext` is false). `_title` stays the show title,
  set by the existing `listenManual`. The title line reads `_label` through a
  `ValueListenableBuilder`, a `_label` listener re-sends the remote and second-screen state, and
  `dispose` disposes it (QA-14).
- **`_saver`** is built in `initState` (≈137-144) per item type: the existing closure for an
  episode, and a no-op save for a theme (ARCH-12, ARCH-5).
- **`_routeChanged`** compares `Uri.parse(item.route).path` with
  `GoRouter.of(context).state.uri.path` (ARCH-9).
  - Pages are opened with `push`, and for a pushed page `routerDelegate.currentConfiguration.uri`
    and `routeInformationProvider.value.uri` both give the page **underneath**
    (`optionURLReflectsImperativeAPIs` is false). `GoRouter.state` gives the pushed match's own
    `uri` (go_router `match.dart:513-520`).
  - Both paths are encoded, so neither side is decoded and nothing can throw (SEC-6).
  - This applies to both item types. It also fixes today's episode player, which reads
    `currentConfiguration`, so after leaving the Anime part and coming back, `_away` is never
    cleared. That is a real but minor fix to existing episode behaviour, called out in the PR.
  - A router test covers it (Task 8).
- **`_leave`** (≈388) still pops when it can. Otherwise it goes to `item.backTo`, instead of the
  hard-coded show path. `_close`, Esc and `_finish` all go through it (ARCH-1, QA-3).
- **`_open`** branches on `item`.
  - **EpisodeItem**: unchanged, line for line.
  - **ThemeVideoItem**: the same platform guard (with the message "Videos play on your PC and
    phone."), the same "pause the music", `_EpisodePlayer` and the same controls and full
    screen. The mpv options are `episodeMpvOptions` plus the theme-only options of Task 2
    (SEC-7). In detail:
    - It awaits `ref.read(themeVideoProvider((id, key)).future)`. When it gives null or no
      `video`, the error is "This video isn't available right now."
    - `player.open(mk.Media(video.toString()), play: false)`, then `play()`, with no start
      position.
    - **`PositionSaver`** for a theme is created with a no-op save. `_saver` stays `late final`,
      and its flush calls are left as they are (ARCH-5).
    - **Tracks.** `_tracksPicked = true` from the start, so mpv's default is kept and no pref is
      read. **`_chooseSubtitle` and `_chooseAudio` write their `setPref` only when
      `item is EpisodeItem`** (ARCH-4). On a theme, the choice applies to this video only. That
      covers the menu and the second screen, since both call these two.
    - There are no chapters, and `_hasNext = false`, which hides next on the page and on the
      remote.
  - **`_finish`**: `savePosition` and every watched or progress write run only for
    `EpisodeItem`. Then it calls `_leave`.
  - **Errors.** `_openSafely`'s catch-all reads "This video couldn't be played." for a theme
    (with the message), and keeps "This episode couldn't be played." for an episode.
- **The AYN Thor bridge** stays. `lib/second_screen/bridge.dart` writes nothing about watched
  episodes (checked). Its title comes from `_label`.
- **The part switcher over the player (ARCH-11).** The shell gets `state.uri.path` of the
  branch, which for a pushed player is the page underneath. So
  `location.startsWith('/anime/play/')` (shell.dart ≈213) does not hide the switcher over a
  pushed player, for episodes today as for themes.
  - This change does not alter that.
  - Task 9 checks whether the switcher shows over the player. If it does, that is a separate
    fix: pass `GoRouter.of(context).state.uri.path` to `Shell`.

## Task 7 — The Music page (`lib/ui/anime/anime_music_page.dart`) and its button

**Button.** On the show page, `DetailHero.actions` gains, after `AnimeStateChip`:

```dart
OutlinedButton.icon(onPressed: () => context.push('/anime/show/$id/music'),
    icon: const Icon(Icons.music_note_rounded, size: 18), label: const Text('Music')),
```

It is always shown; the page says what it can't do. `push` keeps the show page underneath, as
the show page's other links do (`show_page.dart:392`).

**Route.** `music` is a child of `show/:id`: `GoRoute(path: 'music', builder: (_, s) =>
AnimeMusicPage(mediaId: …))`.

**The page** is `AnimeMusicPage(mediaId)`, a `ConsumerStatefulWidget`, `ListView(padding:
pagePadding(context))`:
- **The top.**
  - `BackLink(show.title)` goes to `/anime/show/$id`.
  - The title is `PageTitle('Music')`, with the meta line `show.title`.
  - A missing show gets the same `NotFoundView` as the show page.
- **"Openings & endings"**: everything the previous plan's section did (Task 5 of 2026-12-17).
  - The states: loading, error + Retry, and empty.
  - **Add all to Music**, with the busy label, the SnackBar + Open, and "none found".
  - The row states: **+** / In your music / Downloading / Waiting for your PC / Not found +
    Search / "No downloadable version found".
  - `_matches` holds only matches with a song, keyed by `theme.key`. `_missing` is in the state.
    The cache is written even after unmount. `ref`, the messenger and the router are read before
    the first `await`.
  - **New:** a row whose `theme.video != null` has a **Watch** `IconButton`.
    - It uses `Icons.play_circle_outline_rounded`, in the accent colour, with the tooltip
      "Watch".
    - It sits before the add or status control.
    - It calls `context.push(ThemeVideoItem(id, theme.key).route)` (ARCH-1). Closing the player
      pops back to this page.
    - It is shown on Windows and phones, the same guard as episodes
      (`Platform.isWindows || DeviceKind.isPhone`).
  - Without downloads (`animeMusicProvider` null), the add controls and Add all are hidden, and
    Watch still works.
- **"Soundtrack"**, from `animeSoundtrackProvider(id)`.
  - Loading: `MutedText('Looking for the soundtrack…')`.
  - Error: a muted line and Retry (invalidate).
  - Empty: `MutedText('No soundtrack album found on YouTube Music.')`.
  - Each album is a row with its cover (`album.cover(120)`, 48 px, radius 6), its title, and
    `kind · artist · year`.
  - A tap opens `/search/album/${Uri.encodeComponent(a.browseId)}`. Check that this route uses
    its `pathParameters` without a second decode, like the fix in Task 6.
  - Hidden when there are no downloads, because the album page needs the catalog.
- **Links into Music** (an album, Search, the SnackBar's Open) switch the app to its Music part
  first, with `ref.read(partProvider.notifier).choose(AppPart.music)`, then call `context.go`.
  That way the Music tabs, the player bar and the mini player show (ARCH-6).
- **The show page** loses nothing else. The 2026-12-17 section is **not** added there.

## Task 8 — Tests (CI runs them; do not run locally)

**Fixtures** go in `test/fixtures/anime_themes/`:
- `animethemes_kny.json`:
  - OP1 "Gurenge" by LiSA. Its entry has episodes "1-19" and three videos: 1080 credited, 1080
    `nc`, and 720 `nc`.
  - ED1 "from the edge" by FictionJunction + LiSA, whose video link is `http://evil.example/x.webm`
    (rejected).
  - An `IN` theme, a theme with `song: null`, and a duplicate "Gurenge" with `sequence: null`
    and **no** video, listed **before** the copy that has one (the copy with the video must
    win).
  - OP3 "Shared Song" by X, and ED3 "Shared Song" by X: the same song as an OP and an ED. Both
    stay.
  - ED2 "Tobira" by Y, whose link is `https://v.animethemes.moe.evil.example/x.webm`. The host
    is not exact, so there is no video.
- `jikan_kny.json`:
  - Openings: `1: "Gurenge (紅蓮華)" by LiSA (eps 1-19)`, `2: "Akeboshi" by LiSA (eps 20-26)`
    (Jikan-only) and a garbage line.
  - Endings: `1: "from the edge" by FictionJunction feat. LiSA (eps 1-26)`, and
    `2: "Kamado Tanjirou no Uta" by Go Shiina (ep 19)`. Its sequence collides with AnimeThemes'
    ED2 "Tobira" and shares no title word with it.
- `animethemes_empty.json`: `{"anime":[]}`.

Read them with `File('test/fixtures/anime_themes/…').readAsStringSync()`. `FakeFetcher` keys
pages by `'$uri'`, so build each URL with the same `Uri(...)` call. `FakeFetcher` is defined
inside `test/import/sources_test.dart`, so copy it into the new test (as for `withDownloads`).

**`test/anime/anime_themes_test.dart`** checks:
1. `parseJikanTheme`:
   - The sequence, title, altTitle "紅蓮華", artist and episodes.
   - `#2:` and a line without a number.
   - `(CV: …)` removed.
   - Garbage gives null.
   - A 600-character line gives null.
2. **Merge** (QA-2).
   - Openings: OP1 Gurenge (altTitle 紅蓮華 from Jikan, **with** the 1080 `nc` video), OP2
     Akeboshi (Jikan only, no video), OP3 Shared Song.
   - Endings: ED1, ED2 Tobira, ED2 Kamado Tanjirou no Uta (Jikan's, added because the sequence
     alone doesn't match), ED3 Shared Song.
   - `IN`, song-null and the duplicate are dropped. Every `key` is distinct.
   - Both URLs were asked.
3. **`pickThemeVideo`.**
   - The 1080 `nc` video is picked.
   - These give `null`: `http://evil.example/x.webm`, `https://v.animethemes.moe.evil.example/x.webm`,
     `https://v.animethemes.moe/x.m3u8`, `https://v.animethemes.moe/x.webm?a=1` and
     `https://u@v.animethemes.moe/x.webm`.
   - An entry list with no videos gives `null`.
4. **Failures.**
   - With no `idMal`, only AnimeThemes is asked.
   - Both failing throws `ThemesUnavailable`.
   - AnimeThemes failing while Jikan is empty throws `ThemesUnavailable`.
   - Both answering empty gives `[]`.
   - A wrong-shape answer counts as a failure (SEC-4).

**`test/anime/anime_music_test.dart`** keeps the seven tests of the previous plan:
- the alt-title second pass;
- create and pref;
- a second Add all adding only the new song;
- reuse by name, the oldest;
- a new playlist after a delete;
- nothing found gives `StateError` and no playlist;
- two concurrent `addAll` calls give one playlist.

**`test/anime/anime_soundtrack_test.dart`** checks `soundtrackAlbums`, with the titles
`['Kimetsu no Yaiba', 'Demon Slayer', '鬼滅の刃']`:
- It keeps "Demon Slayer: Kimetsu no Yaiba Original Soundtrack" and "鬼滅の刃 オリジナル・サウンドトラック".
- It drops "Gurenge" (a single), "Attack on Titan OST" (another show) and "Ghost Stories" (no
  whole-word `ost`).
- For the show "K", it keeps "K Original Soundtrack" and drops "Kiss OST".
- It dedupes and caps at 6.
- `findSoundtracks` uses a new small fake that `implements Catalog`. Its `search` returns albums
  per query, and the other members throw `UnimplementedError`. `TableCatalog.search` always
  returns empty (QA-8). One query throwing still gives the other's albums.

**`test/anime/player_item_test.dart`** checks:
- `EpisodeItem(1, 3).route == '/anime/play/1/3'`, and the `backTo` of both item types.
- **Through a real `GoRouter`** (SEC-6, QA-1, ARCH-2), with both routes registered in the
  router's order, and keys `'OP1|100% pure|lisa'`, `'ED1|a/b|x'` and `'OP2|%41|y'`:
  - `router.go(ThemeVideoItem(1, key).route)`;
  - the page built gets an item whose `key` equals the original key, exactly;
  - `/anime/play/1/3` still builds an `EpisodeItem`.

  Use a stub builder that records the item, not the real player.
- **Pushed location (ARCH-9).** On a router with a `StatefulShellRoute` of two branches (a stub
  `/anime/show/1/music` and a stub `/other`). The theme route is registered inside the anime
  branch, as in the real router (QA-15):
  1. `push(ThemeVideoItem(1, 'OP2|%41|y').route)`, pump, and check that
     `router.state.uri.path == Uri.parse(item.route).path`. That key is percent-encoded, so the
     encoded comparison is covered too (ARCH-13).
  2. `go('/other')`, then go back to the anime branch with `goBranch(0)` on the
     `StatefulNavigationShell` captured from the `StatefulShellRoute.indexedStack` builder, and
     check it again. go_router restores the saved match list, pushed match included
     (route.dart:1599-1603, parser.dart:299-305).

  This is the comparison `_routeChanged` makes.

**`test/ui/anime_pages_test.dart`**:
- **"the show page opens its Music page".** Insert the show (`show(id: 1, idMal: 38000)`, with
  the helper gaining `idMal`) via `s.repo.db` in `runAsync`, pump `SnyByApp`, open the show and
  tap **Music**. Use `scrollUntilVisible` if needed. "Openings & endings" and "Soundtrack" show.
- **"the Music page adds the openings".** Pump `AnimeMusicPage(mediaId: 1)` directly (N2) with
  `Downloads(repo:, catalog: TableCatalog, fetcher: FakeFetcher, mobile: true)`, built the way
  `import_link_page_test.dart` builds it. Its `withDownloads` is local to that file, so copy
  the few lines (QA-8).
  - "OP1", "Gurenge" and "LiSA" show, and OP1 has a "Watch" button that ED1 lacks.
  - Tapping "Add all to Music" and driving a bounded `runAsync`/`pump` loop shows the SnackBar.
  - A playlist "Show 1" exists, and the not-found row shows "Search".
  - Don't tap Open, Search or Watch: they need the router. The route is covered by
    `player_item_test`.
- **The player.** It needs mpv, so no widget test plays a video. The theme branch of `_open` is
  checked in Task 9.

## Task 9 — Check, PR and live check

1. In a worktree, run `flutter pub get`, then `dart run build_runner build
   --delete-conflicting-outputs`, then `flutter analyze --no-pub` (no issues). Then run
   `git checkout -- pubspec.lock windows/flutter`.
2. Open the PR "feat(anime): a show's Music page: openings, endings, soundtrack" and wait for CI.
3. **Live check on the PC** with a show from the user's list:
   - The Music button opens the page, and themes load from AnimeThemes + Jikan.
   - **Watch plays the OP in the episode player**: full screen, the controls and seek all work.
     The end, Esc and the close button all go back to the Music page. The episode's saved
     position and the AniList progress don't change. A subtitle or audio track picked during
     the OP doesn't change the episodes' default.
   - An episode still plays as before: it resumes, its position is saved, and next works.
   - Leave the Anime part during a video, come back: the video is still "here" (it can go full
     screen), for an episode and for a theme (ARCH-9). Note whether the part switcher shows
     over the player (ARCH-11).
   - Add all creates the playlist and the songs download. A second click adds nothing.
   - The soundtrack albums are the show's own, and one opens its album page.
   - **On the iPhone/Android**, Watch plays (webm via mpv) and Add all leaves the songs waiting.
   - If the real answers differ from the fixtures, fix the parsers and fixtures from saved real
     answers (no personal data).
4. A release only if the user asks. The changelog entry would be: "Anime: a Music page for each
   show, with its openings and endings (add them to your music, or watch them) and its
   soundtrack."

## Risks

- **The player refactor can break episodes.** That would be the worst regression.
  - The episode branch stays line for line, and every theme difference sits behind
    `item is ThemeVideoItem`.
  - Task 9 rechecks an episode end to end.
- **Streaming needs Internet.** AnimeThemes can be slow or down (it answered 503 while planning).
  A failure shows the player's error, and the list still works from Jikan.
- **Video URLs come from a third party.** Only `https://v.animethemes.moe/….webm` links
  reach mpv: the host is an exact match, never a suffix (Task 2, SEC-9). The theme player also
  limits mpv's protocols to tcp, tls and https.
- **The soundtrack match is heuristic.** A wrong album is only a link the user can ignore;
  nothing is added without a click. A show without an OST on YouTube Music shows "No soundtrack
  album found".
- **A user playlist named exactly like the show is adopted** (intended). Two offline devices can
  each create one.
- **Privacy.** Opening the Music page sends the MAL/AniList ids to Jikan and AnimeThemes, and the
  show titles to YouTube Music, as the app's other searches do (SEC-5). The show page itself no
  longer asks anything (it did in the previous plan).
- **YouTube Music may list a song under a title neither source gives.** That song shows Not found
  + Search, never a wrong song.
- **Jikan's format is informal.** Lines it can't parse are skipped.
