# Plan — Anime openings & endings into Music

**Goal.** On an anime's page (Anime › a show), an **Openings & endings** section lists the
show's theme songs (OP1, OP2, ED1…). One click, **Add all to Music**, finds them on YouTube
Music and adds them to the music library, in a playlist named after the show. Each row also has
its own **+**.

**Decisions taken with the user (2026-12-17).**
- One click adds every song found, straight away, with no review list. Each row also has its own
  add button. Clicking again later (a new season, new themes) adds only the songs missing from
  that playlist and never creates a second playlist.
- No wrong songs: a theme that the existing strict matcher (`matchScore`) does not accept is
  shown as **Not found**. Its **Search** button opens the music search prefilled with
  "artist title". The app never takes a best guess.

**Out of scope.** TV & Movies; downloading the OP/ED video clips; a "TV size" version; bulk
action over all shows; a version bump or release (done separately when the user asks).

---

## Architecture

```
AnimeShowPage ─ _ThemesSection (new, lib/ui/anime/anime_themes_section.dart)
    │ watches animeThemesProvider(mediaId)       → AnimeThemesReader.themes(...)
    │ on Add                                     → AnimeMusic.addAll / addOne
    │ statuses                                   → Downloads.statuses() (by sourceKey)
    ▼
AnimeThemesReader (lib/anime/anime_themes.dart)   Jikan first, AnimeThemes as the fallback
AnimeMusic        (lib/anime/anime_music.dart)    match via ImportService.match, add via Downloads.add
```

Reused as is:
- `ImportService.match`, which does a YouTube Music search per song, paced, and checks each
  result with `bestMatch`/`matchScore`.
- `Downloads.add(song, playlistId:)`. A song already downloaded goes straight in; any other is
  a "wanted" item that the PC or iPhone downloads and that then resolves in the playlist.
- `LibraryRepository.createPlaylist`, `watchPlaylists`, `watchPlaylistRows`, `pref`/`setPref`.

### Theme sources

1. **Jikan** (public MyAnimeList API, no key), used when the show has `idMal`. The request is
   `GET https://api.jikan.moe/v4/anime/{idMal}/themes`. It answers
   `{"data":{"openings":[String],"endings":[String]}}`, and each string looks like one of:
   - `1: "Gurenge (紅蓮華)" by LiSA (eps 1-19)`
   - `"Homura (炎)" by LiSA`
   - `#2: "Akeboshi (明け星)" by LiSA (eps 20-26)`
   - `3: "Shirogane" by LiSA (eps 1, 3-8)`
   - `1: "Kimi no Na wa" by Character (CV: Someone) (eps 1-12)`

   It is chosen first because MyAnimeList covers far more shows than AnimeThemes. Its Japanese
   title in brackets also gives the matcher a second chance on YouTube Music, which often lists
   Japanese songs under their Japanese title.
2. **AnimeThemes** (public API, no key). It is the fallback when there is no `idMal`, or when
   Jikan fails or lists nothing. The request is
   `GET https://api.animethemes.moe/anime?filter[has]=resources&filter[site]=AniList&filter[external_id]={mediaId}&include=animethemes.song.artists,animethemes.animethemeentries`.
   It answers `{"anime":[{"animethemes":[{"type":"OP"|"ED"|…,"sequence":1|null,"song":{"title":…,"artists":[{"name":…}]}|null,"animethemeentries":[{"episodes":"1-26"|null}]}]}]}`.

Neither API could be reached from the planning machine: AnimeThemes answered 503 and Jikan did
not connect. **Fixtures are therefore hand-written from the documented shapes above.** Task 7
includes a live check in the real app.

---

## Task 1 — `ImportSite.anime` and a public `sourceKeysIn`

Files: `lib/import/sources.dart`, `lib/import/import_service.dart`.

1. Add `anime('anime themes')` to `enum ImportSite`, after `csv`.
2. In `ImportService.readLink`'s exhaustive switch, change `case ImportSite.csv:` to
   `case ImportSite.csv || ImportSite.anime:`, still throwing `ImportException('Not a link')`.
3. Rename the private `_sourceKeysIn(String playlistId)` to the public
   `sourceKeysIn(String playlistId)`, add the doc comment "The source keys of every live item in
   [playlistId], resolved or pending.", and update its one caller in `update`.
4. `grep -rn "ImportSite\." lib test` and check that no other exhaustive `switch` over
   `ImportSite` breaks (the UI shows `site.label` only). Run `flutter analyze --no-pub`.

## Task 2 — `AnimeThemesReader` (`lib/anime/anime_themes.dart`)

```dart
enum ThemeKind { opening, ending }

/// One theme song of a show, as Jikan or AnimeThemes lists it.
class AnimeTheme {
  const AnimeTheme({required this.kind, required this.sequence,
      required this.title, required this.artist, this.altTitle, this.episodes});
  final ThemeKind kind;
  final int sequence;          // 1-based; the list position when the source has none
  final String title;          // romaji / Latin title
  final String? altTitle;      // the Japanese title Jikan gives in brackets, if any
  final String artist;         // names joined with ", "
  final String? episodes;      // "1-19", "1, 3-8"
  String get label => '${kind == ThemeKind.opening ? 'OP' : 'ED'}$sequence';
  SourceTrack get source => SourceTrack(title: title, artist: artist);
  SourceTrack? get altSource =>
      altTitle == null ? null : SourceTrack(title: altTitle!, artist: artist);
}

/// Neither source answered (offline, down, changed). Shown with Retry.
class ThemesUnavailable implements Exception { … reason … }

class AnimeThemesReader {
  AnimeThemesReader(this.fetcher, {Uri? jikan, Uri? animeThemes});
  Future<List<AnimeTheme>> themes({required int mediaId, int? idMal});
}
```

Rules:
- **Order of sources.** Use Jikan when `idMal != null`. If Jikan throws (`FetchException`, a
  JSON error or an unexpected shape) or returns no themes, try AnimeThemes. Throw
  `ThemesUnavailable` when **every** source tried threw, **and also when one source threw and
  the others answered empty** (QA-6). An empty list is cached for the run, so it must mean
  "really nothing listed". Return `[]` only when every source tried answered and none listed a
  theme.
- **Reading a source.** Read the JSON with `is` checks, never bare `as` casts. Treat any
  `FetchException`, `FormatException` or `TypeError` from one source as "that source failed"
  (SEC-4).
- Call `fetcher.getText(uri, maxBytes: 2 << 20)`. Build each `Uri` with `queryParameters`; the
  brackets in the keys are encoded by `Uri`.
- **Jikan line parser**, a pure top-level function `AnimeTheme? parseJikanTheme(String line,
  ThemeKind kind, int index)`:
  - A line longer than 512 characters returns `null` before any regex runs (SEC-1). Dart's
    regexes backtrack.
  - Use the regex `^\s*#?(\d+)?:?\s*"(.+?)"\s+by\s+(.+?)(?:\s+\((eps?\.?\s*[^)]*)\))?\s*$`,
    case-insensitive.
  - The sequence is `int.tryParse(group 1) ?? index + 1`. A number too big for an int never
    throws (SEC-3).
  - The title is group 2. If it ends with a bracketed part that contains a character outside
    Latin script (`\p{Script=Han}|\p{Script=Hiragana}|\p{Script=Katakana}|\p{Script=Hangul}`),
    that part becomes `altTitle` and the rest, trimmed, becomes `title`.
  - The artist is group 3, with every `(CV: …)` / `(cv. …)` part removed and trimmed.
  - The episodes come from group 4, without its `eps`/`ep` prefix.
  - A line that does not match returns `null` and is skipped.
- **AnimeThemes parser.**
  - Read `anime[0].animethemes`. Keep only `type` `OP` or `ED`, and skip a theme whose `song`
    is null or whose title is empty.
  - The sequence is `sequence ?? (count of that kind so far + 1)`.
  - The artist is every `artists[].name`, joined with ", ".
  - The episodes are those of the first entry that has a non-null `episodes`.
  - An empty `anime` list returns `[]`.
- **Dedup and order**, for both sources. Drop a theme whose
  `normalizedWords(title)+normalizedWords(artist)` was already seen. An AnimeThemes song can be
  both OP and ED, and a dub group repeats a song. Return openings by sequence, then endings by
  sequence.
- **Limits** (SEC-2): keep at most 100 themes after dedup, and cut the title, alt title and
  artist to 200 characters each.

## Task 3 — `AnimeMusic` (`lib/anime/anime_music.dart`)

```dart
/// A theme and what YouTube Music has for it (null: not found).
class ThemeMatch { const ThemeMatch(this.theme, this.song); final AnimeTheme theme; final CatalogSong? song; }

class AnimeMusic {
  AnimeMusic({required this.imports, required this.repo, required this.add});
  final ImportService imports;
  final LibraryRepository repo;
  final Future<void> Function(CatalogSong song, {String? playlistId}) add; // Downloads.add

  static String playlistKey(int mediaId) => 'anime_themes_playlist:$mediaId';

  Future<List<ThemeMatch>> match(String showTitle, List<AnimeTheme> themes);
  Future<AnimeAddResult> addAll(AnimeShow show, List<ThemeMatch> matches);
  Future<AnimeAddResult> addOne(AnimeShow show, ThemeMatch m);
}

class AnimeAddResult { final Playlist playlist; final int added; final int already; final int notFound; }
```

- **`match`.**
  1. Call `imports.match(SourceList(site: ImportSite.anime, name: showTitle,
     tracks: [for (t in themes) t.source]))`.
  2. For each item without a match whose theme has an `altSource`, run a second
     `imports.match` over those alt sources only, and fill in what it finds. Map the results back
     by index into that filtered list of themes, not by the themes' positions (R2-5).
  3. Return the matches in theme order.
  4. A `CatalogException` is already caught per song inside `ImportService.match`, so a failure
     shows as not found.
- **The playlist, `_playlistFor(AnimeShow show)`.**
  1. Use the playlist whose id is in `pref(playlistKey(mediaId))`, if it is still live (in
     `watchPlaylists().first`).
  2. Otherwise use a live playlist whose name equals `show.title`, ignoring case. Prefs are local
     to each device (`devicePrefs`), so this is how the iPhone finds the playlist the PC made.
  3. Otherwise call `repo.createPlaylist(show.title)`.
  4. Store the id with `setPref` in every case.

  The name fallback (step 2) is intended: the user's own playlist named after the show is
  adopted. When several qualify, sort them by `createdAt` and take the oldest (`watchPlaylists` orders by name) so that every device picks the
  same one (QA-7).
- **One run at a time per show (QA-2).** `AnimeMusic` keeps a
  `final _runs = <int, Future<void>>{}` keyed by `mediaId`. `addAll` and `addOne` chain onto
  the previous future of that show (`_serial(mediaId, () async {...})`), so two callers never
  both miss the pref and both create a playlist. A failed run never carries over to the next
  one: `final next = (_runs[id] ?? Future<void>.value()).catchError((_) {}).then((_) => body());
  _runs[id] = next.then((_) {}, onError: (_) {}); return next;` (R2-3). The widget's busy flag is only for display.
  The service lives in a provider for the app's life, so the lock outlives the page.
- **`addAll`** (inside `_serial`).
  - **First**, if no match has a song, throw `StateError('nothing found')` before touching any
    playlist (QA-1/ARCH-7).
  - Then take the playlist, then `have = imports.sourceKeysIn(playlist.id)`.
  - For each match with a song: if `have` already contains its `sourceKey`, count it as
    `already`. Otherwise `await add(song, playlistId: playlist.id)`, add the key to `have` and
    count `added`. Matches without a song count as `notFound`.
  - The UI never calls `addAll` when nothing was found: the button then shows the "none found"
    message instead.
- **`addOne`** (inside `_serial`). The same, for a single match. It asserts `m.song != null`
  and throws `ArgumentError` otherwise, before any playlist is taken.

## Task 4 — Providers (`lib/anime/anime_providers.dart`)

```dart
final animeThemesReaderProvider = Provider<AnimeThemesReader?>((ref) {
  final d = ref.watch(downloadsProvider);
  return d == null ? null : AnimeThemesReader(d.fetcher);
});

/// A show's theme songs, read once per run (kept while SnyBy runs).
final animeThemesProvider = FutureProvider.family<List<AnimeTheme>, (int, int?)>(
    retry: (_, _) => null, // Riverpod 3 retries by itself: one request per show per run (ARCH-3)
    (ref, k) async {
  final r = ref.watch(animeThemesReaderProvider);
  if (r == null) return const [];
  return r.themes(mediaId: k.$1, idMal: k.$2);
});

final animeMusicProvider = Provider<AnimeMusic?>((ref) {
  final d = ref.watch(downloadsProvider);
  return d == null ? null : AnimeMusic(imports: d.imports, repo: d.repo, add: d.add);
});
```

The family is not autoDispose, so the list is kept for the run: one request per show per run.
An error is not cached forever: Retry calls `ref.invalidate(animeThemesProvider(key))`. `Downloads.repo`
is public (`downloads.dart:74`).

## Task 5 — The section (`lib/ui/anime/anime_themes_section.dart`), on the show page

`class AnimeThemesSection extends ConsumerStatefulWidget { const AnimeThemesSection({required this.show}); }`

- **Hidden** (`SizedBox.shrink()`) when `animeMusicProvider` is null, because nothing could be
  added without downloads.
- **Header.** A `Wrap` with `SectionTitle('Openings & endings')` and a
  `FilledButton.tonalIcon(icon: Icons.library_add_rounded, label: 'Add all to Music')`. While
  it works, the label reads "Finding songs…" and then "Adding…", and the button is disabled.
- **Body**, from `animeThemesProvider((show.mediaId, show.idMal))`:
  - Loading: `MutedText('Looking for the openings and endings…')`.
  - Error: `MutedText("Couldn't reach MyAnimeList or AnimeThemes.")` and a `TextButton('Retry')`
    that invalidates the provider.
  - Empty: `MutedText('No openings or endings are listed for this show.')`, with the button
    hidden.
- **One row per theme.**
  - A fixed-width label (`OP1`) in `Uv.muted`, the title (one line, ellipsis) and, below, the
    artist · `eps 1–19`.
  - On the right, by state:
    - Not matched yet: an `IconButton` **+** (tooltip "Add to Music") that matches this theme
      alone. If that finds a song, it calls `addOne`. If not, it adds the key to `_missing` and
      never calls `addOne` (R2-2).
    - Matched with no song: "Not found" and a `TextButton('Search')` that calls `context.go`
      with `Uri(path: '/search', queryParameters: {'q': '$artist $title', 'n': now})`, the same
      pattern as `downloads_page.dart:152`.
    - Matched with a song: the status from the existing `songStatusesProvider`
      (`lib/providers.dart`), keyed by `song.sourceKey`. In your
      music shows a check and "In your music". Downloading and waiting show "Downloading" or
      "Waiting for your PC", as the search page writes them; reuse its status widget if one is
      exported. For a download that failed, `SongStatus.notFound`, show the downloads page's wording
      "No downloadable version found" with Search (ARCH-6).
- **Matches stay for the run.** They live in a top-level
  `final _matches = <int, Map<String, ThemeMatch>>{}`, keyed by `mediaId` and then by
  `'${label}|${title}|${artist}'`, never by position (QA-4/ARCH-5). Rows look themselves up by
  that key. This works like `_browsers` in `show_page.dart`: reopening the page shows the
  statuses again without new searches.
  - **Only matches with a song are cached** (QA-3). `ImportService.match` turns a failed search
    into null, so a theme not found is searched again on the next Add all or row **+**.
  - **Themes searched and not found** go in the widget state's own `Set<String> _missing`, with
    the same keys (R2-1). It is empty again on a new page. A row whose key is in `_missing` shows
    the Not found + Search state. A row in neither shows **+**.
  - **Add all** always matches every theme that has no cached song, including those in
    `_missing`, then refreshes `_missing` from the result.
  - The cache is written whether or not the page is still mounted. Only `setState` and the
    SnackBar check `mounted` (QA-5).
  - Read `animeMusicProvider`, and the `ScaffoldMessenger`/router, before the first `await`:
    `ref` can't be used after unmount (ARCH-8).
- **"Add all".**
  1. `match` every theme without a cached song (see above).
  2. Then `addAll`.
  3. Show a `SnackBar`, for example: "12 songs added to the “Demon Slayer” playlist · 2 not
     found". When `added == 0 && already > 0` it says "Already in the “…” playlist". Its
     `SnackBarAction('Open')` calls `context.go('/library/playlist/${pl.id}')`.
  4. When nothing was found: "None of these songs were found on YouTube Music." and no playlist
     is created.
  5. Errors (`ImportException`, `StateError`) become a SnackBar with the message, and the
     button is enabled again.
- **Concurrency.** A busy flag in the state ignores a second click while a run is going. Run
  `match`/`add` with the page's `mounted` checks before each `setState`.
- **On the show page** (`lib/ui/anime/show_page.dart`), insert
  `AnimeThemesSection(show: show)` between the Episodes `ListenableBuilder` and the "Getting
  episodes" card, wrapped as `const SizedBox(height: 20), AnimeThemesSection(show: show),`. The
  section adds no space of its own when hidden.

## Task 6 — Tests (CI runs them; do not run locally)

**Fixtures** go in `test/fixtures/anime_themes/`:
- `jikan_kny.json`: openings
  `["1: \"Gurenge (紅蓮華)\" by LiSA (eps 1-19)", "2: \"Akeboshi\" by LiSA (eps 20-26)", "garbage"]`
  and endings `["1: \"from the edge\" by FictionJunction feat. LiSA (eps 1-26)"]`.
- `animethemes_kny.json`: anime with OP1 "Gurenge" by LiSA (entry episodes "1-19"), ED1
  "from the edge" by FictionJunction + LiSA, one `IN` theme, one theme with `song: null`, and a
  duplicate OP of "Gurenge" with `sequence: null`.
- `animethemes_empty.json`: `{"anime":[]}`.

**`test/anime/anime_themes_test.dart`** uses `FakeFetcher` from `test/import/sources_test.dart`
and checks:
1. `parseJikanTheme`:
   - Sequence, title "Gurenge", altTitle "紅蓮華", artist "LiSA" and episodes "1-19".
   - `#2:` and a line without a number, which takes `index + 1`.
   - `(CV: …)` is removed from the artist.
   - A garbage line gives `null`.
2. `themes(idMal: 38000)` asks Jikan only, and returns OP1, OP2 and then ED1.
3. Jikan 404 (FakeFetcher has no page), then AnimeThemes: the result comes from AnimeThemes, the
   `IN` theme and the song-null theme are skipped, and the duplicate is dropped.
4. With no `idMal`, only AnimeThemes is asked (check `asked`).
5. When both fail, `ThemesUnavailable` is thrown. With no `idMal`, an `{"anime":[]}` answer
   gives `[]`. Jikan failing and then AnimeThemes `{"anime":[]}` throws `ThemesUnavailable`
   (QA-6).
6. A wrong-shape answer (`{"data":{"openings":5}}`) counts as a failure and falls back
   (SEC-4). A 600-character line gives `null` (SEC-1).

**`test/anime/anime_music_test.dart`** uses an in-memory `AppDatabase`, a real
`LibraryRepository`, `TableCatalog` from `import_service_test.dart`, `ImportService` with
`pace: Duration.zero`, and an `add` that calls a real `Downloads(repo:, catalog:, mobile: true)`.
If that is too heavy, use a fake `add` that calls `repo.addWanted` + `addWantedToPlaylist`, as
`Downloads.add` does. It checks:
1. "Gurenge" by LiSA has no Latin match but its alt title "紅蓮華" does, so the second pass finds
   it. A theme with no candidate at all stays not found, and the catalog was asked
   `'LiSA Gurenge'` then `'LiSA 紅蓮華'`.
2. The first `addAll` creates the playlist "Demon Slayer" and stores the pref; added = 2,
   notFound = 1.
3. A second `addAll` with one more theme adds only that one (added = 1, already = 2) and creates
   no second playlist (`watchPlaylists` length 1).
4. With no pref but a playlist already named "demon slayer", that playlist is reused.
5. After that playlist is deleted, a new one is created.
6. When nothing is found, `StateError` is thrown and no playlist exists.
7. Two `addAll` calls started together (no `await` between them) end with exactly one playlist
   (QA-2).

**`test/ui/anime_pages_test.dart`**, a new `testWidgets`: "a show page lists its openings and
adds them". It sets up services with `Downloads` (as in `import_link_page_test.dart`, with the
`TableCatalog` and `FakeFetcher` serving `jikan_kny.json` at the Jikan URL) and a show with
`idMal`, then checks that:
- "Openings & endings", "OP1", "Gurenge" and "LiSA" show.
- Tapping "Add all to Music" and pumping and settling shows the SnackBar, and a playlist named
  after the show exists.
- The not-found row shows "Search".

How the widget test is set up (QA-8, ARCH-4, ARCH-8, R2-4):
- Insert the show into the database with
  `db.into(db.animeShows).insertOnConflictUpdate(show(id: 1, idMal: 38000).toCompanion(false))`,
  as `anime_repository.dart:100` does, because the page loads it by `mediaId`.
- The section is below the episodes, so use `scrollUntilVisible` before tapping "Add all", as
  the existing test does.
- Build `Downloads(repo:, catalog: TableCatalog, fetcher: FakeFetcher, mobile: true)` through
  `withDownloads`, as `import_link_page_test.dart:28-38` does.
- Drive it like that test: a `tester.runAsync` setup, then a bounded loop of
  `pump`/`runAsync` until the SnackBar shows, because of the 150 ms `pace` timers. Never a bare
  `pumpAndSettle`.
- With `mobile: true`, the added song reads "Waiting for your PC".
- The playlist is named after `show.title`, which is "Show 1" with the helper's romaji-only show.
- `fixture()` only reads `test/fixtures/import/`, so read the new fixtures with
  `File('test/fixtures/anime_themes/…').readAsStringSync()`.
- `FakeFetcher` keys pages by `'$uri'`, so the AnimeThemes key must be the encoded URL
  (`%5B…%5D`) that `Uri(queryParameters:)` produces. Build it in the test with the same
  `Uri(...)` call, not by hand.

The test show helper `show(...)` has no `idMal`. Add an optional `int? idMal` parameter there.

## Task 7 — Check, PR and live check

1. In a worktree, run `flutter pub get`, then `dart run build_runner build
   --delete-conflicting-outputs`, then `flutter analyze --no-pub` (no issues), then
   `git checkout -- pubspec.lock windows/flutter`.
2. Open a PR titled "feat(anime): openings & endings into Music" and wait for CI (tests +
   Windows).
3. **Live check in the app** on the PC, on the user's own list (for example a show with OP and
   ED):
   - The list loads from Jikan.
   - Most songs are found.
   - Add all creates the playlist and the songs download.
   - Reopening the page shows "In your music".
   - Clicking again adds nothing new.
   - On the iPhone, the section shows, and Add all leaves the songs "waiting" until they
     download (QA-9).

   If the real Jikan or AnimeThemes answers differ from the fixtures, fix the parsers and the
   fixtures from real answers saved during the check (no personal data in them).
4. A release only if the user asks: changelog entry "Anime: a show's openings and endings go to
   your music in one click, in a playlist named after the show."

## Risks

- **A user playlist already named exactly like the show is adopted** (intended). Two devices
  that are offline at the same time can each create one; the user can merge or delete one.
- **Privacy.** The theme list is requested when the show page opens. Jikan and AnimeThemes
  learn the MAL/AniList id and the IP, like the AniList traffic the app already makes (SEC-5).

- **YouTube Music may list a song under a title neither source gives**, such as an English
  translation. That song shows as Not found with Search. This is the user's choice: never the
  wrong song.
- **Rate limits.** Jikan allows about 3 requests a second; this makes one request per show per
  run. YouTube searches go through `ImportService`'s pacing, at 150 ms each.
- **Jikan's string format is informal.** The parser skips lines it doesn't understand, and the
  live check (Task 7) confirms the format on real data.
- **`ImportSite.anime` must never reach `readLink`.** It throws `ImportException('Not a
  link')`, the same as CSV. No URL is stored, so "Update from …" never appears on that playlist.
