# Builds SnyBy-setup-<version>.exe from the Flutter Release folder (M4 Task 9).
# Inno Setup comes from a pinned download checked against its SHA-256.
$ErrorActionPreference = 'Stop'

$InnoVersion = '6.7.4'
$InnoSha256 = 'unknown'  # pinned after the first CI run, cross-checked

$root = Resolve-Path "$PSScriptRoot\..\.."
$version = (Select-String -Path "$root\pubspec.yaml" -Pattern '^version:\s*([0-9]+\.[0-9]+\.[0-9]+)').Matches[0].Groups[1].Value
$tmp = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { [IO.Path]::GetTempPath() }

$setup = Join-Path $tmp "innosetup-$InnoVersion.exe"
Invoke-WebRequest "https://files.jrsoftware.org/is/6/innosetup-$InnoVersion.exe" -OutFile $setup
$hash = (Get-FileHash $setup -Algorithm SHA256).Hash.ToLowerInvariant()
if ($hash -ne $InnoSha256) {
  throw "Inno Setup $InnoVersion has SHA-256 $hash, expected $InnoSha256"
}

$inno = Join-Path $tmp 'inno'
Start-Process $setup -Wait -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/SP-', '/CURRENTUSER', "/DIR=$inno"
& "$inno\ISCC.exe" "/DAppVersion=$version" "/DSourceDir=$root\build\windows\x64\runner\Release" "/O$root" "$root\windows\installer\snyby.iss"
if ($LASTEXITCODE -ne 0) { throw "ISCC failed ($LASTEXITCODE)" }
Write-Host "Built SnyBy-setup-$version.exe"
