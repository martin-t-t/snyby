# M4 acceptance checklist

Run these checks by hand on real devices: a Windows PC and an iPhone paired with it, both on SnyBy 0.5.0. File every failure as a GitHub issue, and fix it before declaring M4 done.

| # | Devices | Check | Result |
|---|---|---|---|
| 1 | Both | Pick "Bass boost" in *Settings › Sound*: the sound changes at once on the PC and the iPhone; "Flat" returns it to normal; a custom curve survives a restart | |
| 2 | Both | Crossfade 6 s: songs overlap for 6 s; two tracks in a row of the same album stay gapless; a skip fades quickly | |
| 3 | iPhone | Crossfade and EQ keep working with the iPhone locked (background) and through the lock-screen controls | |
| 4 | PC → iPhone | Edit a song's title on the PC: it changes on the iPhone after sync; the file shows the new title in another player (e.g. Windows Explorer details); the song stays in its playlists with its favorite and play count | |
| 5 | PC | Edit an album's year for all its tracks at once (album page › *Edit album*) | |
| 6 | iPhone → PC | Edit a song on the iPhone: it changes on the PC; *Settings › Library › Write library tags into files* on the PC updates the file | |
| 7 | PC | *Find on MusicBrainz* proposes the right recording; *Apply* fills the empty fields; change a cover on the PC | |
| 8 | PC | A file in a folder added with *Add a folder* is untouched after an edit (switch off) | |
| 9 | Both | Play songs on both devices: *Stats* shows them this week, with listening time and both device names in *Recently played* | |
| 10 | PC | Install with `SnyBy-setup-0.5.0.exe` (no admin prompt); the library and settings from the zip version are there; uninstall keeps them | |
| 11 | PC | With a newer release out, the banner appears; *Install* updates and restarts SnyBy | |
| 12 | iPhone | SideStore: add the source, SnyBy shows with its version; a new release appears as an update | |

## Notes

- Record for each check the devices, SnyBy version and the result. Attach exported logs (*Settings › Export logs*) to any failure.
- Checks 3 and 12 need the iOS build of 0.5.0, made when the user asks for it.
- Check 11 needs two releases: install 0.5.0, then publish a later one (for example 0.5.1).
- Check 12 needs GitHub Pages turned on once: *Settings › Pages › Source: GitHub Actions*.
- *Stats* periods count plays from 0.5.0 on; *All time* also includes the play counts kept since M1.
