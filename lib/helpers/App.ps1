# The tool itself: its version, where its data is, and getting a newer release (steps\005-self-update.ps1).
#
# There are two kinds of copies. One made by the installer (installer\) has a file named installed.txt:
# its program is in Program Files, where only administrators can change it, and its data (settings.local.psd1
# and update-logs) in the user's %LOCALAPPDATA%\Update Windows. Any other copy, such as one made with git,
# keeps its data in its own folder.

$AppRoot = Split-Path (Split-Path $PSScriptRoot)
$ReleasesUrl = 'https://api.github.com/repos/nikolasil/update-windows/releases/latest'
$ReleasePage = 'https://github.com/nikolasil/update-windows/releases'

function Get-AppVersion([string]$Root = $AppRoot) {
    $file = Join-Path $Root 'VERSION'
    if (Test-Path -LiteralPath $file) { "$(Get-Content -LiteralPath $file -TotalCount 1)".Trim() } else { '' }
}

function Test-Installed([string]$Root = $AppRoot) { Test-Path -LiteralPath (Join-Path $Root 'installed.txt') }

function Get-DataFolder([string]$Root = $AppRoot) {
    if (Test-Installed $Root) { Join-Path $env:LOCALAPPDATA 'Update Windows' } else { $Root }
}
function Get-LocalSettingsPath([string]$Root = $AppRoot) { Join-Path (Get-DataFolder $Root) 'settings.local.psd1' }

# ----- Newer releases, for a copy made by the installer -----

# Whether version $New ('1.2.0', also 'v1.2.0') is newer than $Now. False when either isn't a version.
function Test-NewerVersion([string]$New, [string]$Now) {
    $a = $null; $b = $null
    if (-not [version]::TryParse($New.TrimStart('v'), [ref]$a) -or -not [version]::TryParse($Now.TrimStart('v'), [ref]$b)) { return $false }
    $a -gt $b
}

# The newest release on GitHub: @{ Version; Url (of the installer); Sha256; Name; News }. The checksum is the one
# GitHub worked out when the file was uploaded. Url is $null when the release has no usable installer.
function Get-LatestRelease {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $r = Invoke-RestMethod $ReleasesUrl -Headers @{ 'User-Agent' = 'update-windows'; Accept = 'application/vnd.github+json' } -TimeoutSec 30
    $version = "$($r.tag_name)".TrimStart('v')
    $asset = @($r.assets | Where-Object { $_.name -eq "UpdateWindows-Setup-$version.exe" })[0]
    $ok = $asset -and "$($asset.browser_download_url)" -like 'https://github.com/nikolasil/update-windows/releases/download/*' -and "$($asset.digest)" -match '^sha256:([0-9a-f]{64})$'
    @{ Version = $version; Name = "$($asset.name)"; Url = $(if ($ok) { "$($asset.browser_download_url)" }); Sha256 = $(if ($ok) { $Matches[1] }); News = @(Get-ReleaseNews "$($r.body)") }
}

# The points of a release's text, in short: what is bold at the start of each ("- **No more terminals.** A run...").
function Get-ReleaseNews([string]$Text) {
    @([regex]::Matches($Text, '(?m)^- \*\*(.+?)\*\*') | Select-Object -First 6 | ForEach-Object { $_.Groups[1].Value.TrimEnd('.', ':') })
}

# Downloads $Release's installer to the program's own folder (only administrators can change files there, so
# nothing can swap it between the check and the installation) and returns its path. Throws, and leaves nothing,
# when it isn't the file GitHub says it is.
function Save-Release([hashtable]$Release, [string]$Root = $AppRoot) {
    $dir = Join-Path $Root 'updates'
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $file = Join-Path $dir $Release.Name
    $progress = $ProgressPreference; $ProgressPreference = 'SilentlyContinue'   # the progress bar makes it many times slower
    try {
        # It gets its real name only once it's checked: a download cut off (the run was stopped) isn't taken for one.
        Invoke-WebRequest $Release.Url -OutFile "$file.part" -UseBasicParsing -TimeoutSec 240
        if ((Get-FileHash -LiteralPath "$file.part" -Algorithm SHA256).Hash -ne $Release.Sha256) { throw 'the download is not the file GitHub lists (its checksum differs)' }
        Move-Item -LiteralPath "$file.part" -Destination $file
        $file
    } catch {
        Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
        throw
    } finally { $ProgressPreference = $progress }
}

# The installer a run downloaded, when it's newer than this copy; $null otherwise.
function Get-WaitingUpdate([string]$Root = $AppRoot) {
    if (-not (Test-Installed $Root)) { return $null }
    $file = Get-ChildItem -LiteralPath (Join-Path $Root 'updates') -Filter 'UpdateWindows-Setup-*.exe' -File -ErrorAction SilentlyContinue | Select-Object -Last 1
    if ($file -and $file.BaseName -match '-(\d+\.\d+\.\d+)$' -and (Test-NewerVersion $Matches[1] (Get-AppVersion $Root))) { $file.FullName }
}

# Starts the downloaded installer, without questions. At the very end of a run: it replaces the program's files.
# -Open: the installer opens the main window when it's done (the menu's Check for a new version).
# What the installer did is in update-logs\installer.log.
function Install-WaitingUpdate([string]$Root = $AppRoot, [switch]$Open) {
    $file = Get-WaitingUpdate $Root
    if (-not $file) { return }
    $logs = Join-Path (Get-DataFolder $Root) 'update-logs'
    New-Item -ItemType Directory -Force -Path $logs | Out-Null
    Write-Host "Installing the new version of Update Windows ($(Split-Path $file -Leaf))..."
    $options = @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/LOG=`"$(Join-Path $logs 'installer.log')`"") + $(if ($Open) { '/OPENAFTER=1' })
    Start-Process $file -ArgumentList $options
}

# Whether the downloaded installer is at work, or about to be: a restart then could leave half a program.
# $Worker: the run that starts it at its end.
function Test-AppInstalling([string]$Root = $AppRoot, $Worker) {
    [bool]((Get-WaitingUpdate $Root) -and (($Worker -and -not $Worker.HasExited) -or (Get-Process -Name 'UpdateWindows-Setup-*' -ErrorAction SilentlyContinue)))
}
# Waits for it, 3 minutes at most.
function Wait-AppInstaller {
    $p = @(Get-Process -Name 'UpdateWindows-Setup-*' -ErrorAction SilentlyContinue)
    if ($p.Count) { Write-Host 'Waiting for the new version of Update Windows to be installed...'; $p | Wait-Process -Timeout 180 -ErrorAction SilentlyContinue }
}

# ----- What Home says about the version -----

function Get-SeenVersionPath([string]$Root) { Join-Path (Get-DataFolder $Root) 'update-logs\state\seen-version.txt' }

# This version's news was seen, or isn't wanted.
function Set-VersionSeen([string]$Root) {
    $file = Get-SeenVersionPath $Root
    New-Item -ItemType Directory -Force -Path (Split-Path $file) | Out-Null
    Set-Content -LiteralPath $file -Value (Get-AppVersion $Root) -Encoding UTF8
}

# Something about the version to say on Home, or $null: @{ Kind; Title; Help }. 'waiting': a downloaded version
# that didn't get installed. 'updated': this version is new since the last time.
function Get-VersionNotice([string]$Root) {
    $now = Get-AppVersion $Root
    if (-not $now -or (Test-FirstStart $Root)) { return $null }
    $file = Get-WaitingUpdate $Root
    # Not while it's being installed, or a run that installs it at its end is going on.
    if ($file -and -not (Get-Process -Name "$([IO.Path]::GetFileNameWithoutExtension($file))*" -ErrorAction SilentlyContinue) -and -not (Test-RunInProgress)) {
        $new = [IO.Path]::GetFileNameWithoutExtension($file) -replace '^UpdateWindows-Setup-'
        return @{ Kind = 'waiting'; Title = "Version $new of Update Windows was not installed"; Help = "You still have version $now, and it works. Try again now, or the next full run does." }
    }
    # Written by the first page, which a PC used before 1.2.0 may only have.
    $seen = ''
    foreach ($f in (Get-SeenVersionPath $Root), (Get-FirstStartMark $Root)) { if (Test-Path -LiteralPath $f) { $seen = "$(Get-Content -LiteralPath $f -TotalCount 1)".Trim(); break } }
    if ($seen -ne $now) { @{ Kind = 'updated'; Title = "This is version $now of Update Windows"; Help = 'It changed since you last looked.' } }
}

# Whether a command starts this copy of the app and nothing else: its schedule or its tray icon. By the full path, as
# another program could use the same names.
function Test-OwnCommand([string]$Command) {
    if ($Command -match '; ') { return $false }
    $exe = Join-Path $AppRoot 'Update Windows.exe'
    # (A shortcut's or task's program has no quotes, also with spaces in its path.)
    if ($Command.Trim('"') -eq $exe -or $Command.StartsWith("$exe ", [StringComparison]::OrdinalIgnoreCase) -or $Command.StartsWith("`"$exe`"", [StringComparison]::OrdinalIgnoreCase)) { return $true }
    $file = Get-CommandFile $Command
    if ($file -ne (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe')) { return $false }
    $Command -match ' -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "([^"]+)"( -(Unattended|Tray))?$' -and $Matches[1] -eq (Join-Path $AppRoot 'update.ps1')
}
