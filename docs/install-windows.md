# Installing SnyBy on Windows

1. Open the repository's **Releases** page and download `SnyBy-windows.zip` from the latest release.
2. Extract the zip anywhere you like, for example `C:\Apps\SnyBy`. Keep all files together; `snyby.exe` needs the DLLs next to it.
3. Run `snyby.exe`.
4. The build is not code-signed, so Windows SmartScreen may show *"Windows protected your PC"*. Click **More info → Run anyway**. You only need to do this once per version.

## Where your data lives

| What | Location |
|---|---|
| Music copied into the library | `%USERPROFILE%\Music\SnyBy\objects\…` |
| Database, logs, settings | `%APPDATA%\snyby` (Flutter application support folder) |

Folders you add with **Add folder (keep files in place)** are only referenced: SnyBy never moves or deletes those files. If you delete a track that lives in a referenced folder, SnyBy only hides it. Use **Rescan** after adding files to the folder.

## Updating

Download the new zip and extract it over the old folder (or into a new folder). Your library and settings are kept, because they live outside the app folder.

## Building from source

You need Flutter 3.50+, Visual Studio 2022 with **Desktop development with C++** (including the C++ CMake tools and a Windows 10/11 SDK), and Windows **Developer Mode** turned on (Flutter plugins need symlinks).

```powershell
flutter pub get
flutter build windows --release
```

The build output is in `build\windows\x64\runner\Release\`.
