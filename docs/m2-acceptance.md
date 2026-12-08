# M2 acceptance checklist

Run these checks by hand on real devices (at least one PC and one iPhone; checks 2 and 8 need a second PC or a third device). File every failure as a GitHub issue, and fix it before declaring M2 done.

All devices must be on the same Wi-Fi network, with the PC's network set to **Private** (see [install-windows.md](install-windows.md)).

| # | Devices | Check | Result |
|---|---|---|---|
| 1 | PC + iPhone | Pair by QR: *Sync › Show pairing code* on the PC, *Sync › Scan QR code* on the iPhone. The 6-digit codes match; after confirming, both list each other as paired within 10 s | |
| 2 | PC + PC | Pair with the typed code (*Sync › Enter a code* on the second PC) | |
| 3 | PC → iPhone | Import 20 tracks on the PC; with SnyBy open on the iPhone they arrive, then play offline in airplane mode | |
| 4 | iPhone → PC | Create a playlist and reorder it on the iPhone; the PC shows the same order | |
| 4b | iPhone → PC | Import 10 tracks on the iPhone (*Import › Import files…*, at least one FLAC); with SnyBy open on the iPhone they arrive on the PC, play, and their files are in `%USERPROFILE%\Music\SnyBy\objects` | |
| 5 | Any | Mark the same track as favorite on one device and remove the favorite on another while it is offline; after reconnecting, the later edit wins everywhere | |
| 6 | Any | Delete a track on one device; it is gone on the others, and its file is removed from their store (never from a referenced PC folder) | |
| 7 | PC → others | Delete 60 tracks at once; the other devices ask before applying the deletions. *Keep them* leaves sync with that device paused; *Delete* applies them | |
| 8 | 3 devices | A change made on device A reaches device C through B, with A and C never online at the same time | |
| 9 | Any | Unpair a device (*device menu › Unpair*); it can no longer sync with any member of the group | |
| 10 | iPhone | Lock the phone during a large sync; it resumes when SnyBy is reopened, and no file is corrupt (the tracks play) | |
| 11 | PC | Reinstall SnyBy on a paired device (new certificate): the others refuse it until it is paired again | |
| 12 | Both | Exported logs contain no pairing tokens or keys | |
| 13 | iPhone | Turn off *Keep all music offline* and mark a playlist *Don't keep on this device*: SnyBy asks before removing copies; the tracks stay in the library | |
| 14 | Any | Set a device's date 3 days ahead, make an edit, set the date back: *Settings › Repair sync clock* sends the edit again and the other devices accept it | |

## Notes

- Record for each check the devices, SnyBy version and the result. Attach exported logs (*Settings › Export logs*) to any failure.
- Check 1 is also the first test of mutual TLS and Bonjour on a real iPhone: the M2 Task 1 spike was skipped (see spec §8).
