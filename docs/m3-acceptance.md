# M3a acceptance checklist

Run these checks by hand on real devices: a Windows PC with internet access, and an iPhone paired with it (M2). File every failure as a GitHub issue, and fix it before declaring M3a done.

| # | Devices | Check | Result |
|---|---|---|---|
| 1 | PC | First download on a fresh install: yt-dlp, Deno and FFmpeg are fetched into `%APPDATA%\snyby\tools`, *Settings › Downloads › Tools* shows their versions as verified | |
| 2 | PC | Search "daft punk": the top result is the artist; Songs, Albums and Artists show; only playable songs are listed; the legal line is shown | |
| 3 | PC | **+** on a song › *Library only*: it shows a percentage, then *In library*; the file plays, with the catalog's title, artist, album and cover | |
| 4 | PC | Open an album from search › *Download album*: every song downloads, two at a time, in album order | |
| 5 | PC | **+** › *New playlist…*: the playlist shows the song greyed (*Downloading*) until it is in the library, then playable | |
| 6 | iPhone → PC | On the iPhone, add a song to a playlist from Search: it shows *Waiting for a device*; once the PC is on, it downloads there and arrives on the iPhone through sync, in the right place in the playlist | |
| 7 | PC | *Settings › Downloads › Download songs added on other devices* off: songs added on the iPhone stay waiting; on again: they download | |
| 8 | PC | Cancel a download from the Downloads page: it stops, and the song leaves the playlists it was waiting in | |
| 9 | PC | With *Quality* on **FLAC**: within the hour, a downloaded song is swapped for a FLAC copy from Soulseek (track info shows *Soulseek · FLAC*); its playlists, favorite and play count are unchanged, on the iPhone too | |
| 10 | PC | Soulseek account: *Settings › Downloads* shows `snyby-…` *created automatically*, *Nothing shared*; slskd's own web page is not reachable from another device | |
| 11 | PC | Song info › *Wrong version? Pick another*: picking another result replaces the file and keeps the song in its playlists | |
| 12 | PC | Import a Spotify playlist link (< 100 songs): the review shows found / already in library / not found; *Create playlist* makes "Name (2)" when the name is taken, songs in Spotify's order | |
| 13 | PC | Import a Spotify playlist of more than 100 songs by pasting all its song links (Ctrl+A, Ctrl+C in the Spotify app): every song is read | |
| 14 | PC | Import a Deezer playlist and a YouTube Music playlist link | |
| 15 | PC | Import a Bandcamp album link and a CSV file (e.g. from Exportify) | |
| 16 | PC | *Update from Spotify* on an imported playlist, after adding a song on Spotify: only the new song is added | |
| 17 | PC | Close the window: SnyBy stays in the tray and downloads continue; tray › *Pause downloads* pauses; tray › *Quit* exits | |
| 18 | PC | YouTube's "confirm you're not a bot" (if it happens): downloads pause with the banner, resume by themselves, and ask after the third time | |
| 19 | Both | Exported logs contain no Soulseek password and no slskd API key | |

## Notes

- Record for each check the devices, SnyBy version and the result. Attach exported logs (*Settings › Export logs*) to any failure.
- Spotify playlist links give at most 100 songs: Spotify refuses the web player's anonymous token to other apps since 2025, and SnyBy does not work around it. Check 13 is the way to import longer playlists.

# M3b acceptance checklist (iPhone)

Run on an iPhone with the M3b build, the PC from M3a paired with it.

| # | Devices | Check | Result |
|---|---|---|---|
| 20 | iPhone | With the PC off, **+** a song from Search › *Library only*: it downloads on the iPhone (keep SnyBy open), plays, and shows the catalog's title, artist and album | |
| 21 | iPhone | Close SnyBy halfway through a download, then open it again: the download resumes | |
| 22 | iPhone | *Keep all music offline* off, a playlist marked *Don't keep on this device*: a song added only to that playlist shows *Waiting for a device* and is downloaded by the PC | |
| 23 | iPhone | Import a playlist of more than 25 songs: *Download on this iPhone* is off and the PC downloads them; with it on, the iPhone does | |
| 24 | iPhone → PC | A song the iPhone cannot get (e.g. region-blocked) shows *Waiting for a device*, not *Not found*, and the PC downloads it | |
| 25 | iPhone | *Quality* on FLAC, on Wi-Fi, SnyBy open: within the hour a song is swapped for a FLAC copy from Soulseek; it keeps its playlists and favorite | |
| 26 | iPhone | On mobile data, with *Soulseek on mobile data* off: no Soulseek traffic (Settings › Mobile Data shows none for SnyBy after an hour) | |
| 27 | iPhone | From another Soulseek client, browse the iPhone's `snyby-…` user: 0 files | |
| 28 | iPhone | Exported logs contain no Soulseek password | |

## M3b notes

- The iPhone gets YouTube's stream URLs from YouTube's iOS and Android VR player clients. If YouTube changes them, downloads on the iPhone fail with *Waiting for a device* and the PC takes over: check 24 is the fallback.
- The first iOS build of M3b is made when the user asks for it.
