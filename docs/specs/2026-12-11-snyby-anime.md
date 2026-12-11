# SnyBy — Parts and Anime (design spec)

**Date:** 2026-12-11
**Status:** Draft. The answers below are the user's, from 2026-12-11. The mockups are still to be approved.
**Covers:** SnyBy splits into three parts: Music, Anime and TV & Series. This spec covers the part picker and the whole Anime part. 0.7.0 ships the first slice (see §9).

## 1. Goal

SnyBy becomes three apps in one. Each part has its own pages and its own library, and they share the shell, sync, settings and look.

| Part | State |
|---|---|
| **Music** | What SnyBy is today, unchanged. |
| **Anime** | New. Your AniList "Watching" list, your progress per show, episodes downloaded by the PC, played in SnyBy on the PC and the iPhone. |
| **TV & Series** | Later. In 0.7.0 its circle is shown, dimmed, as "coming later". |

## 2. Decisions (user, 2026-12-11)

| # | Topic | Decision |
|---|---|---|
| A1 | Choosing a part | The three circles of the app icon, one per part. They appear on the first start, then SnyBy remembers the last part. The circles in the sidebar (or a top button on the iPhone) switch at any time. |
| A2 | TV & Series | Its circle is shown, dimmed, with "coming later". |
| A3 | AniList | **Read only, by username.** No login: the list must be public. SnyBy never writes to AniList. You update your progress on AniList yourself. |
| A4 | Platforms | Anime plays on the **PC and the iPhone**. |
| A5 | Episodes on the iPhone | Per show, the **next few unwatched episodes** (3 by default) are copied over the Wi-Fi sync. Episodes you've watched leave the iPhone. |
| A6 | Getting episodes | **Torrents, downloaded in the app** by the PC: magnet or `.torrent` links you paste, and release feeds (RSS) you add. SnyBy offers the items that match a show on your Watching list, and you confirm each download. Folders of episodes you already have are scanned too. |
| A7 | Sources | **SnyBy ships with no source.** It doesn't search, name or recommend any site. You add the feeds and links yourself, and what you download is your responsibility. A one-time notice says so, as for Music's downloads. |
| A8 | Subtitles and audio | English subtitles and Japanese audio first. You can switch tracks in the player. |
| A9 | End of an episode | **Stop at the end** and go back to the show page. No autoplay. |
| A10 | 0.7.0 scope | The part picker, plus the Anime list: AniList username, the Watching list, and the episodes you're on. Downloading, the player and iPhone episodes come in later versions (§9). |

## 3. Part picker

- **The circles:** three overlapping circles in the icon's inks (pink, blue, orange), printed where they overlap as in 0.6.0. Each circle is one part, with its name under it in the serif:
  - Music: pink;
  - Anime: blue;
  - TV & Series: orange, dimmed, with "coming later".
- **First start**, and when no part has been chosen yet: a full-window picker on the warm black, with the tiny-text texture. You click or tap a circle.
  - The chosen circle grows to fill the screen, and the part opens behind it (an ink wipe, still when motion is off).
- **Switching:**
  - PC: the brand mark at the top of the sidebar becomes the three small circles, with the current part's circle full and the others outlined. Clicking another circle switches part. Keyboard: `Ctrl+1`, `Ctrl+2`.
  - iPhone: the circles sit in the top bar of each part's first page. A tap opens the picker as a sheet.
- **Remembered** per device (device pref `part`), not synced: the PC can stay on Music while the iPhone is on Anime.
- **Shared** between the parts: the player bar (it shows what's playing, music or episode), Sync, Settings, What's new and the update banner.
- **Each part has its own navigation:**
  - Music keeps Library, Search, Import, Downloads, Stats.
  - Anime has Watching, Show, Downloads and Sources.
  - Sync and Settings stay at the foot of the sidebar in both.

## 4. Anime: data

### 4.1 AniList (A3)

- **API:** the public GraphQL endpoint `https://graphql.anilist.co`. With only a username, no key or login is needed.
  - The list query is `MediaListCollection(userName, type: ANIME, status_in: [CURRENT, REPEATING])`.
  - For each entry, SnyBy reads: `progress`, `score`, `updatedAt`, and `media { id, idMal, title { romaji english native }, synonyms, episodes, status, nextAiringEpisode { episode airingAt }, coverImage { extraLarge color }, bannerImage, season, seasonYear, format, duration }`.
- **Refresh:** at start, every 30 minutes while SnyBy is open, and by pull-to-refresh or a "Refresh" button. AniList allows 90 requests a minute (sometimes 30), and one refresh is one request. On a `429` response, SnyBy waits for `Retry-After`.
- **Cache:** the last list is kept in the database, so the list shows offline and at start. Covers are cached like music thumbnails.
- **Errors:**
  - a private or unknown list says "This list is private or doesn't exist. Make it public in AniList › Settings › Lists, or check the username.";
  - when offline, the cached list shows with "offline · updated 2 h ago".
- **Progress** is AniList's, read only. SnyBy marks the episodes you've played locally ("watched here"), but AniList's number stays the reference: the next episode is `progress + 1`.

### 4.2 Database (new tables, synced like the music ones)

| Table | What it holds |
|---|---|
| `anime_shows` | AniList media id, the titles, synonyms, episode count, format, cover, colour, airing info, list status, progress, updated. One row per show on the list. The AniList data is synced; each device can also refresh it. |
| `anime_episodes` | show id, episode number, content hash of the video file, size, duration, subtitle and audio track list, source (feed, link or folder), added at. |
| `anime_watch` | show id, episode number, position (ms), finished flag, played at. Synced, so an episode started on the PC resumes on the iPhone. |
| `anime_sources` | the feeds you added: URL, name, enabled, last checked. Synced, so the iPhone can see and add them. |
| `anime_requests` | a download asked for (an episode or a batch): magnet or torrent link, the show and episodes it matched, its state. The iPhone can add requests and the PC runs them, like Music's wanted songs. |

- **Files:** episode files go into the content-addressed store under `anime/`. The sync sends them only where they're wanted: the PC keeps everything, and the iPhone keeps the next few unwatched (A5).
- **Usernames:** the AniList username is a device pref, shared to the other devices through sync so you type it once.

## 5. Anime: getting episodes (A6, A7)

### 5.1 Torrent engine (PC only)

- **aria2c** is a new tool, `ToolId.aria2`. It's fetched and checked like yt-dlp: a pinned GitHub release (`aria2/aria2`, the Windows 64-bit zip) with its SHA-256 in the code.
- SnyBy drives it over aria2's **JSON-RPC** on localhost, with a random secret per run. It handles magnets, `.torrent` files, DHT and selected files in batches.
- **Limits, in Settings › Anime downloads:**
  - download and upload speed;
  - seeding off by default once a download is done (or seed up to ratio 1.0, at your choice);
  - at most 2 torrents at a time;
  - the download folder sits outside the store, and files move in when they're done.
- **Batch torrents** (a whole season): SnyBy lists the files, matches each one to an episode number, and selects only the episodes you asked for.
- **The iPhone** can't download torrents. It adds requests, and the PC runs them when it's on, the same as Music's "waiting for a device".

### 5.2 Release feeds (RSS) you add

- **Settings › Anime › Sources › Add a feed:** a URL and a name. SnyBy reads standard RSS 2.0. Each item needs a title and a magnet or `.torrent` link (`<link>`, `<enclosure>` or a magnet in the item).
- **Matching:**
  - SnyBy reads each item's title with a release-name parser, an anitomy-style port: `[Group] Show Title - 05 (1080p) [hash].mkv` gives the group, the title, episode 5 and the resolution.
  - The title is compared with every show's romaji, English and native titles and synonyms, normalised (case, punctuation, "Season 2" / "S2" / "2nd Season").
  - The episode must be one you don't have, and above your AniList progress, or at it if not downloaded yet.
- **Preferences, per show, else global:** resolution (1080p by default), release group (the last one you picked for that show is preferred), and batch or single.
- **Offers:** the show page and the Watching list show "Episode 6 available · 1080p · GroupName · 1.4 GB" with **Download**. Nothing downloads without your click.
  - A per-show switch, "Download new episodes automatically", is a possible later addition and is off in this spec.
- **Checks:** every 30 minutes while SnyBy runs on the PC.

### 5.3 Links you paste

- On a show page, or in Anime › Downloads: **Add a link**, for a magnet, a `.torrent` URL or file, or a direct video link.
- SnyBy guesses the show and episode from the name, and you confirm or correct them before it starts.

### 5.4 Folders you have

- **Settings › Anime › Folders:** SnyBy scans video files (`.mkv`, `.mp4`, `.webm`, `.avi`) with the same parser and matches them to your shows.
- Files from a folder are referenced, not copied, like Music's added folders. Unmatched files are listed so you can match them by hand.

### 5.5 Notice

- The first time you add a feed or a link, a notice says: "SnyBy downloads only from sources you add. Downloading copyrighted episodes without permission may be illegal where you live; you are responsible for what you download."
- It's shown again in the footer of Anime › Downloads, like Music's legal line.

## 6. Anime: watching

- **Player:**
  - media_kit's video stack: `media_kit_video` and `media_kit_libs_video` replace `media_kit_libs_audio` on both platforms. The app grows about 20–30 MB.
  - A side effect: the video build of libmpv has a full set of ffmpeg filters (to check when we switch).
- **Screen:**
  - full window, or full screen with `F` or a double-click, and landscape on the iPhone;
  - controls: play/pause, ±10 s (←/→, double-tap the sides on the iPhone), timeline with chapter marks, volume, the subtitle and audio menu, speed, and the episode list;
  - a "Skip opening" / "Skip ending" button shows when the file has chapters named OP/ED/Opening/Ending.
- **Tracks (A8):**
  - SnyBy picks English subtitles (`eng`/`en`, preferring "Full" over "Signs & Songs") and Japanese audio (`jpn`/`ja`);
  - your choice in the menu is remembered per show;
  - ASS subtitles are rendered by libmpv with their styling, using the fonts embedded in the file.
- **Position:** saved every 10 s and on pause or close. An episode counts as **watched here** at 90 % or once the ending chapter starts.
- **End (A9):** SnyBy stops and goes back to the show page, with the next episode highlighted. Nothing is written to AniList (A3).
- **Background:** on the iPhone, video pauses when SnyBy goes to the background. Picture-in-picture is out of scope for now.
- **Music:** starting an episode pauses the music, and the player bar shows the episode while it's open.

## 7. Anime: screens

### 7.1 Watching (the part's first page)

- **Header:** "Anime" in the light serif, with the subtitle "watching · 12 shows" and the three figures in blue.
- **One card per show**, wide cover, sorted by "new episode first", then by last updated on AniList. Each card shows:
  - the cover with the show's AniList colour as its ground;
  - the title;
  - progress, for example "ep 5 / 12" with a thin bar;
  - the next airing, for example "ep 8 airs in 2 days";
  - and a status chip: **Ready** (the next episode is downloaded), **Available** (a feed has it), **Downloading 42 %**, **Not aired yet** or **Nothing found**.
- **Primary action:** "Watch ep 6" when the episode is downloaded, otherwise "Get ep 6".
- **Empty states:**
  - "Add your AniList username" (a text field and Connect);
  - "Nothing in Watching on AniList" (the `Waiting` figure).

### 7.2 Show page

- **Hero:** the banner image dimmed under the texture, with the cover, the title (serif), romaji under it in italic, and format, season and episode count.
- **Episode list**, one row per episode up to the number aired. Each row has the number, a thumbnail if known, and a state:
  - watched on AniList, shown muted with a check;
  - your next episode, highlighted;
  - downloaded, with its size and Play;
  - available from a feed, with Download;
  - downloading, with a percentage;
  - not found.
- **Side panel (PC) / section (iPhone):**
  - the preferred resolution and group;
  - "Keep on iPhone: next 3", and per show you can set 0–10 episodes, or all;
  - "Open on AniList" opens the AniList page in the browser.

### 7.3 Anime › Downloads

- Torrent requests, with speed, peers, % and ETA, then Waiting for a device, then Finished.
- **Add a link** at the top.

### 7.4 Anime › Sources (in Settings › Anime on the iPhone)

- Your feeds, each with its last check and how many items matched, plus Add a feed, Folders and Download preferences.

### 7.5 Player

- Described in §6, and mocked up on PC and iPhone.

## 8. Sync

- **Metadata syncs over the Wi-Fi sync, through the same change log:** shows, episodes, watch positions, sources, requests and the username.
- **Episode files are sent only when the receiving device wants them:**
  - another PC wants all of them;
  - an iPhone wants the next N unwatched episodes per show (A5, default 3);
  - an iPhone also drops an episode's file once it's watched here or AniList's progress passes it, unless the show is set to "all".
- **Big files:** transfers resume, as for music. On the iPhone, sync runs in the foreground, so a few episodes can take a few minutes. The Sync page shows "Anime · 2 episodes · 2.1 GB left".

## 9. Versions

| Version | Ships |
|---|---|
| **0.7.0** | The part picker and part switching. In Anime: the AniList username, the Watching list with progress and next airing (cached, refreshed), the show page with its episode list (states: watched, next, not yet aired), and empty and error states. No downloads and no player: the episode rows show "Getting episodes comes in a later update". Music is unchanged. |
| 0.8.0 | Player (video libs), folders you have, watch positions, "watched here", subtitle and audio choice. |
| 0.9.0 | aria2 torrent engine, pasted links, release feeds with matching, Anime › Downloads, the notice. |
| 0.10.0 | Episodes on the iPhone through sync (next N unwatched), resume across devices. |
| later | TV & Series (likely Trakt or TMDB lists, same player, same sources). |

## 10. Risks

| Risk | Mitigation |
|---|---|
| AniList list is private | Clear message with the setting to change. An optional login (OAuth) is a possible later addition, which would also allow writing progress. |
| AniList rate limits or downtime | One request per refresh, the cached list, backoff on 429. |
| Title matching picks the wrong show | Match against every title and synonym, show what matched, and confirm before each download. You can correct the match, and SnyBy remembers it per show. |
| Torrent legal exposure | No bundled, named or recommended sources, a confirm per download, the notice, and seeding off by default. |
| App size with video libs | Measured in 0.8.0, and noted in the release. |
| iPhone storage | Only the next N unwatched episodes; the Sync page shows the space taken. |
| aria2 on Windows flagged by antivirus | It's pinned and checked by SHA-256 from the official release, and the log explains if it's blocked. |

## 11. Out of scope

- Writing to AniList.
- Streaming without downloading.
- Picture-in-picture.
- Chromecast and AirPlay.
- Built-in sources or site search.
- Automatic downloads without a confirm.
- Torrents on the iPhone.
- MyAnimeList and Kitsu.
