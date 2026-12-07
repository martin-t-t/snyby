# Installing SnyBy on iPhone (free, no Mac)

SnyBy is not on the App Store. It is installed by **sideloading** an unsigned `.ipa` built by GitHub Actions, signed on your phone by **SideStore** with your **free Apple ID**.

## Limits of a free Apple ID
- The app must be **re-signed every 7 days**. SideStore does this on the phone in the background (keep SideStore installed; open it occasionally).
- At most **3 sideloaded apps** at the same time (SideStore itself counts as one).
- At most 10 new App IDs per week (only matters if you install/uninstall many apps).

## One-time: install SideStore
Follow the official guide at **https://sidestore.io** (section *Installation*). The current procedure, done once from your Windows PC:
1. Install iTunes (Microsoft Store version is fine) so Windows can talk to the iPhone, plug the phone in by USB and trust the computer.
2. Use the SideStore installer / iloader described in the guide to generate the **pairing file** and install SideStore with your Apple ID.
3. On the iPhone: *Settings › General › VPN & Device Management* → trust your Apple ID's developer profile; enable **Developer Mode** (*Settings › Privacy & Security*) when asked.
4. Set up the LocalDevVPN/StosVPN app the guide asks for (it lets SideStore refresh without the PC).

Always use the procedure from sidestore.io; it changes with iOS versions.

## Install / update SnyBy
1. On the iPhone, open the latest GitHub **Release** of the SnyBy repo in Safari (the repo is private, so log in to GitHub first) and download `SnyBy.ipa` (or a CI artifact `SnyBy-ios`, which is a zip containing the ipa).
2. Share the file to SideStore (or SideStore › *My Apps* › **+** › pick the ipa).
3. Installing a newer ipa over the old one keeps your library.

## Your music on iPhone
- Import from the app: *Import › Import files…*.
- Or drop files into *Files › On My iPhone › SnyBy › Inbox* and tap *Scan inbox*.
