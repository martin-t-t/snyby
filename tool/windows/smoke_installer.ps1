# Installs SnyBy silently, checks the exe and the Start menu entry, then
# uninstalls silently (M4 Task 9). Runs on the CI runner only.
$ErrorActionPreference = 'Stop'
$setup = Get-ChildItem "$PSScriptRoot\..\..\SnyBy-setup-*.exe" | Select-Object -First 1
$quiet = '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART'
$app = "$env:LOCALAPPDATA\Programs\SnyBy"
$link = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\SnyBy.lnk"

Start-Process $setup.FullName -Wait -ArgumentList $quiet
if (-not (Test-Path "$app\snyby.exe")) { throw "snyby.exe not installed in $app" }
if (-not (Test-Path $link)) { throw 'no Start menu entry' }
Write-Host 'Installed: exe and Start menu entry found'

Start-Process "$app\unins000.exe" -Wait -ArgumentList $quiet
# The uninstaller runs a copy of itself: wait for it to finish.
for ($i = 0; $i -lt 60 -and (Test-Path "$app\snyby.exe"); $i++) { Start-Sleep -Seconds 1 }
if (Test-Path "$app\snyby.exe") { throw 'snyby.exe still there after uninstall' }
if (Test-Path $link) { throw 'Start menu entry still there after uninstall' }
Write-Host 'Uninstalled'
