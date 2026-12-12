; SnyBy installer (M4 Task 9, D10). Built in CI with Inno Setup 6:
;   ISCC /DAppVersion=0.5.0 /DSourceDir=<Release folder> /O<out> snyby.iss
; Per user, no admin rights. Uninstalling keeps the library and settings.

#ifndef AppVersion
  #error Pass /DAppVersion=x.y.z (from pubspec.yaml)
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif

[Setup]
; Never change: Windows knows the installed app by this id.
AppId={{6F2B8E1C-3D4A-4C5B-9E7F-5A1D2C3B4E60}
; One setup at a time, in any session: a second one stops at once.
SetupMutex=SnyBySetup-6F2B8E1C,Global\SnyBySetup-6F2B8E1C
AppName=SnyBy
AppVersion={#AppVersion}
AppVerName=SnyBy {#AppVersion}
AppPublisher=SnyBy
AppPublisherURL=https://github.com/martin-t-t/snyby
AppSupportURL=https://github.com/martin-t-t/snyby/issues
AppUpdatesURL=https://github.com/martin-t-t/snyby/releases
VersionInfoVersion={#AppVersion}
PrivilegesRequired=lowest
DefaultDirName={localappdata}\Programs\SnyBy
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableReadyPage=yes
UsePreviousAppDir=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputBaseFilename=SnyBy-setup-{#AppVersion}
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\snyby.exe
UninstallDisplayName=SnyBy
WizardStyle=modern
Compression=lzma2/max
SolidCompression=yes
; A running SnyBy (the tray keeps it alive) is closed first.
CloseApplications=force
RestartApplications=no

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"

[Messages]
ConfirmUninstall=Remove SnyBy from this PC?%n%nYour music library and settings are kept: reinstall SnyBy to find them again, or delete them yourself.
UninstalledAll=SnyBy was removed.%n%nYour music library and settings were kept.

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Shortcuts:"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\SnyBy"; Filename: "{app}\snyby.exe"
Name: "{autodesktop}\SnyBy"; Filename: "{app}\snyby.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\snyby.exe"; Description: "Launch SnyBy"; Flags: nowait postinstall skipifsilent
; An update from inside SnyBy passes /RESTART=1: start it again afterwards.
Filename: "{app}\snyby.exe"; Flags: nowait; Check: ShouldRestart

; Only the program folder is removed. The library (Music\SnyBy or the folder
; you chose) and %APPDATA% data are never touched.

[Code]
function OpenProcess(Access: Cardinal; Inherit: Integer; Pid: Cardinal): THandle;
  external 'OpenProcess@kernel32.dll stdcall';
function WaitForSingleObject(Handle: THandle; Milliseconds: Cardinal): Cardinal;
  external 'WaitForSingleObject@kernel32.dll stdcall';
function CloseHandle(Handle: THandle): Integer;
  external 'CloseHandle@kernel32.dll stdcall';

// An update from inside SnyBy passes /WAITPID=<its pid>: wait (30 s at most)
// for that SnyBy to have quit, so that none of its files is still in use when
// they are replaced. A silent setup that finds them in use gives up.
function InitializeSetup: Boolean;
var
  Pid: Cardinal;
  Process: THandle;
begin
  Pid := StrToIntDef(ExpandConstant('{param:WAITPID|0}'), 0);
  if Pid <> 0 then
  begin
    Process := OpenProcess($00100000, 0, Pid);
    if Process <> 0 then
    begin
      Log(Format('Waiting for SnyBy (pid %d) to quit.', [Pid]));
      WaitForSingleObject(Process, 30000);
      CloseHandle(Process);
    end;
  end;
  Result := True;
end;

function ShouldRestart: Boolean;
begin
  Result := ExpandConstant('{param:RESTART|0}') = '1';
end;
