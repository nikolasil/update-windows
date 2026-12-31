# The icon by the clock is "Update Windows.exe" -Tray (launcher\Tray.cs, StatusIcon.cs and Panel.cs): here is what starts
# it, and whether a run is going on.
# Shortcuts (the menu's This tool page): "Update Windows" on the desktop, and the tray icon at sign-in.

$TrayShortcutName = 'Update Windows tray.lnk'
$DesktopShortcutName = 'Update Windows.lnk'

# True while an update run is going on (it holds the lock from Enter-SingleRun in lib\Session.ps1).
function Test-RunInProgress([string]$LockName = 'Global\UpdateWindowsScript') {
    $m = $null
    try {
        if ([Threading.Mutex]::TryOpenExisting($LockName, [ref]$m)) { $m.Dispose(); return $true }
        $false
    } catch [UnauthorizedAccessException] {
        $true   # it exists, made by the run as administrator
    } catch { $false }
}

# ----- Starting the icon (update.ps1 -Tray) -----

# What "Update Windows.exe" is built from in $Root (Stale in launcher\Launcher.cs looks at the same files); nothing in
# an installed copy.
function Get-LauncherSource([string]$Root) {
    if ((Test-Installed $Root) -or -not (Test-Path -LiteralPath (Join-Path $Root 'launcher'))) { return }
    Get-ChildItem -LiteralPath (Join-Path $Root 'launcher') -File
    foreach ($f in 'Colors.csv', 'Styles.xaml', 'app.ico') { Get-Item -LiteralPath (Join-Path $Root "lib\$f") }
}

# Builds the program in a git copy that has none, or an older one than its files. Throws when that doesn't work.
function Update-Launcher([string]$Root) {
    $exe = Join-Path $Root $LauncherName
    $newest = Get-LauncherSource $Root | Sort-Object LastWriteTimeUtc | Select-Object -Last 1
    $now = Get-Item -LiteralPath $exe -ErrorAction SilentlyContinue
    if ($now -and (-not $newest -or $newest.LastWriteTimeUtc -le $now.LastWriteTimeUtc)) { return }
    if (-not $newest) { throw "$LauncherName is missing. Install Update Windows again." }
    $dir = Join-Path ([IO.Path]::GetTempPath()) "update-windows-build-$PID-$(Get-Random)"
    New-Item -ItemType Directory -Path $dir | Out-Null
    try {
        $new = Join-Path $dir $LauncherName
        $said = New-Object 'System.Collections.Generic.List[string]'
        try { & (Join-Path $Root 'installer\Build-Launcher.ps1') -Out $new | ForEach-Object { $said.Add("$_") } } catch { throw "$_`n$($said | Select-Object -First 1)".Trim() }
        # Never older than its files, whatever their dates say: it would be built at each start.
        $built = Get-Item -LiteralPath $new
        if ($built.LastWriteTimeUtc -lt $newest.LastWriteTimeUtc) { $built.LastWriteTimeUtc = $newest.LastWriteTimeUtc }
        # The one there may be running: that can't be overwritten or deleted, but moved.
        Remove-Item -Path (Join-Path ([Management.Automation.WildcardPattern]::Escape($Root)) 'Update Windows.old-*.exe') -Force -ErrorAction SilentlyContinue
        if ($now) { Move-Item -LiteralPath $exe -Destination (Join-Path $Root "Update Windows.old-$(Get-Random).exe") -ErrorAction Stop }
        Move-Item -LiteralPath $new -Destination $exe -ErrorAction Stop
    } finally { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
}

# Starts the icon by the clock: "Update Windows.exe" is it (launcher\Tray.cs). Older versions' icons, and shortcuts from
# before a git copy had that program, come this way.
function Start-TrayIcon([string]$Root) {
    try {
        Update-Launcher $Root
        Start-Process (Join-Path $Root $LauncherName) -ArgumentList '-Tray' -WorkingDirectory $Root -ErrorAction Stop
    } catch { [void](Show-Message @("The icon by the clock can't be started.`n`n$_", 'Update Windows', 'OK', 'Warning')) }
}

# ----- Shortcuts -----

# Shared: on every user's desktop, where the installers before 1.2.0 put it.
function Get-ShortcutPaths {
    @{
        Shared  = Join-Path ([Environment]::GetFolderPath('CommonDesktopDirectory')) $DesktopShortcutName
        Desktop = Join-Path ([Environment]::GetFolderPath('Desktop')) $DesktopShortcutName
        Tray    = Join-Path ([Environment]::GetFolderPath('Startup')) $TrayShortcutName
    }
}

# Whether a shortcut is there: 'Desktop' (the menu, on the desktop) or 'Tray' (the tray icon at sign-in).
function Test-Shortcut([ValidateSet('Desktop', 'Tray')][string]$Which) {
    $paths = Get-ShortcutPaths
    (Test-Path -LiteralPath $paths[$Which]) -or ($Which -eq 'Desktop' -and $paths.Shared -and (Test-Path -LiteralPath $paths.Shared))
}

# Adds (or with -Remove, removes) one shortcut: 'Desktop' opens the menu; 'Tray' starts the tray icon
# when you sign in, and adding it starts the tray icon now too (not with -NoStart).
function Set-Shortcut([ValidateSet('Desktop', 'Tray')][string]$Which, [string]$Root, [switch]$Remove, [switch]$NoStart) {
    $path = (Get-ShortcutPaths)[$Which]
    $what = if ($Which -eq 'Desktop') { "the 'Update Windows' shortcut on the desktop" } else { 'the tray icon at sign-in' }
    if ($Remove) {
        Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
        $shared = (Get-ShortcutPaths).Shared
        if ($Which -eq 'Desktop' -and $shared) { Remove-Item -LiteralPath $shared -Force -ErrorAction SilentlyContinue }
        Write-Host "Removed $what.$(if ($Which -eq 'Tray') { ' To close the one running now, click it > Close the tray icon.' })" -ForegroundColor Green
        return
    }
    $lnk = (New-Object -ComObject WScript.Shell).CreateShortcut($path)
    $lnk.WorkingDirectory = $Root
    $lnk.IconLocation = Join-Path $Root 'lib\app.ico'
    if ($Which -eq 'Desktop') {
        $app = Get-AppCommand $Root '-Window Dashboard'
        $lnk.Description = 'Update Windows: update everything, check, reports, settings'
    } else {
        $app = Get-AppCommand $Root '-Tray'
        $lnk.Description = 'Update Windows tray icon'
    }
    $lnk.TargetPath = $app.File; $lnk.Arguments = $app.Arguments
    $lnk.WindowStyle = if ($app.File -like '*powershell.exe') { 7 } else { 1 }   # minimized: the terminal of a copy without the launcher
    $lnk.Save()
    if ($NoStart) { return }
    if ($Which -eq 'Tray') { Open-AsUser $path }   # only one tray icon runs, so this is safe if it's already there
    Write-Host "Added $what.$(if ($Which -eq 'Tray') { " It's running now." })" -ForegroundColor Green
}
