# M1 acceptance checklist

Run these checks by hand on the PC and the iPhone. File every failure as a GitHub issue, and fix it before declaring M1 done.

| # | Platform | Check | Result |
|---|---|---|---|
| 1 | Win | Reference a folder of at least 1,000 tracks. The import finishes and shows progress; a rescan imports 0 new tracks | |
| 1b | Win | Largest available library (target 10k–50k tracks): the first import finishes without a crash and the UI stays responsive during the import. Note how long it took | |
| 2 | Win | Search (case-insensitive) finds tracks by title, artist and album; scrolling the full list of 10k or more is smooth | |
| 2b | Win | Unplug or rename a referenced folder, then rescan: the tracks show as unavailable and nothing is deleted. Restore the folder and rescan: the tracks come back | |
| 3 | Win | An album plays gaplessly (test with a live or continuous album) | |
| 4 | Win | The media keys and the Windows volume flyout show the title and control playback | |
| 5 | Win | Close and reopen the app: the last queue is restored, paused at the saved position | |
| 6 | iOS | Import 20 files from the Files app; they play offline in airplane mode | |
| 6b | iOS | Install a newer IPA over the old one with SideStore: the library and playback still work | |
| 7 | iOS | Lock screen controls work; playback continues in the background for 10 minutes | |
| 8 | iOS | A phone call or Siri interruption pauses playback, which then resumes | |
| 9 | Both | Create a playlist, reorder it, delete a track, mark a favorite | |
| 10 | Both | Exporting the logs works | |
