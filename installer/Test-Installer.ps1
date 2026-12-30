# Installs the built installer for real, checks it, installs it again over itself, and uninstalls it.
# For GitHub's throwaway machines only (checks.yml): it changes the PC, and needs admin rights.
param([Parameter(Mandatory)][string]$Setup)
$ErrorActionPreference = 'Stop'
if (-not $env:GITHUB_ACTIONS) { throw 'Only for GitHub Actions: this installs and uninstalls Update Windows on this PC.' }
$app = Join-Path $env:ProgramFiles 'Update Windows'
$data = Join-Path $env:LOCALAPPDATA 'Update Windows'
$version = "$(Get-Content (Join-Path (Split-Path $PSScriptRoot) 'VERSION') -TotalCount 1)".Trim()
$failed = 0
function Assert-That([string]$What, [bool]$Ok) { Write-Host "$(if ($Ok) { 'OK    ' } else { 'FAILED' }) $What"; if (-not $Ok) { $script:failed++ } }
function Invoke-Setup([string]$File, [string]$Log, [string[]]$More) {
    $p = Start-Process $File -ArgumentList (@('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/LOG=$Log") + $More | Where-Object { $_ }) -PassThru
    if (-not $p.WaitForExit(180000)) { $p.Kill(); throw "$File did not finish in 3 minutes" }
    $p.ExitCode
}
function Get-Entry { Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue | Where-Object { "$($_.DisplayName)" -eq 'Update Windows' } }
function Invoke-App([string[]]$Options) { (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$app\update.ps1" @Options *>&1 | Out-String) }

Assert-That 'installs' ((Invoke-Setup $Setup "$env:RUNNER_TEMP\install.log") -eq 0)
Assert-That "is version $version" ((Get-Content "$app\VERSION" -TotalCount 1).Trim() -eq $version)
Assert-That 'is listed in Windows'' apps with its version' ((Get-Entry).DisplayVersion -eq $version)
Assert-That 'is in the Start menu' (Test-Path "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\Update Windows.lnk")
Assert-That 'leaves out what is only for development' (-not (Test-Path "$app\tests") -and -not (Test-Path "$app\installer") -and -not (Test-Path "$app\settings.local.psd1"))
# Who may change the program: only the system and administrators.
$others = @((Get-Acl "$app\update.ps1").Access | Where-Object {
    $_.AccessControlType -eq 'Allow' -and ($_.FileSystemRights -band ([Security.AccessControl.FileSystemRights]'WriteData, AppendData, Delete, ChangePermissions, TakeOwnership')) -and
    "$($_.IdentityReference)" -notmatch 'SYSTEM$|Administrators$|TrustedInstaller$|CREATOR OWNER$' })
Assert-That 'only administrators can change the program' ($others.Count -eq 0)
Assert-That 'sets up no scheduled run by itself' (-not (Get-ScheduledTask -TaskName 'Update Windows*' -ErrorAction SilentlyContinue))

# The program itself: a window at once, and no terminal.
Add-Type -Namespace Test -Name Windows -MemberDefinition @'
[DllImport("user32.dll")] static extern bool EnumWindows(EnumProc callback, IntPtr value);
[DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr window);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr window, System.Text.StringBuilder text, int size);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr window, System.Text.StringBuilder text, int size);
delegate bool EnumProc(IntPtr window, IntPtr value);
public static string[] Visible() {
    var found = new System.Collections.Generic.List<string>();
    EnumWindows(delegate(IntPtr w, IntPtr v) {
        if (IsWindowVisible(w)) { var c = new System.Text.StringBuilder(200); var t = new System.Text.StringBuilder(200); GetClassName(w, c, 200); GetWindowText(w, t, 200); found.Add(c + "|" + t); }
        return true; }, IntPtr.Zero);
    return found.ToArray();
}
[DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr parent, EnumProc callback, IntPtr value);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SendMessage(IntPtr window, uint message, IntPtr size, System.Text.StringBuilder text);
// What a window of this class shows: the texts of the visible controls in it.
public static string[] Texts(string windowClass) {
    var found = new System.Collections.Generic.List<string>();
    EnumWindows(delegate(IntPtr w, IntPtr v) {
        var c = new System.Text.StringBuilder(200); GetClassName(w, c, 200);
        if (IsWindowVisible(w) && c.ToString() == windowClass) EnumChildWindows(w, delegate(IntPtr child, IntPtr x) {
            if (IsWindowVisible(child)) { var t = new System.Text.StringBuilder(2000); SendMessage(child, 13, (IntPtr)2000, t); if (t.Length > 0) found.Add(t.ToString()); }
            return true; }, IntPtr.Zero);
        return true; }, IntPtr.Zero);
    return found.ToArray();
}
'@
function Get-Terminals { @([Test.Windows]::Visible() | Where-Object { $_ -match '^(ConsoleWindowClass|CASCADIA)' }) }
# The first page of the installer, opened as a person would: its texts. It is closed again without installing.
function Get-FirstPage {
    $old = @(Get-Process | ForEach-Object Id)
    [void](Start-Process $Setup)
    $text = ''
    foreach ($i in 1..60) {
        $text = [Test.Windows]::Texts('TWizardForm') -join "`n"
        if ($text -match 'Next') { break }
        Start-Sleep -Milliseconds 500
    }
    Get-Process 'UpdateWindows-Setup*' -ErrorAction SilentlyContinue | Where-Object { $_.Id -notin $old } | Stop-Process -Force
    Start-Sleep -Seconds 1
    $text
}
$page = Get-FirstPage
Assert-That 'the installer says when this version is there already' ($page -like "*Version $version is already installed*" -and $page -like '*nothing to update*')
Set-Content "$app\VERSION" '99.0.0'
$page = Get-FirstPage
Assert-That 'and when a newer one is' ($page -like '*You have a newer version*' -and $page -like '*You have version 99.0.0*')
Set-Content "$app\VERSION" '0.0.1'
$page = Get-FirstPage
Assert-That 'and what it updates' ($page -like "*Update to version $version*" -and $page -like "*You have version 0.0.1. This replaces it with version $version*")
Set-Content "$app\VERSION" $version

$before = @(Get-Terminals).Count
$clock = [Diagnostics.Stopwatch]::StartNew()
$exe = Start-Process "$app\Update Windows.exe" -PassThru
$splashAt = 0; $windowAt = 0; $terminals = 0
while ($clock.Elapsed.TotalSeconds -lt 60 -and -not $windowAt) {
    $seen = [Test.Windows]::Visible()
    if (-not $splashAt -and @($seen | Where-Object { $_ -match '^WindowsForms.*\|Update Windows$' }).Count) { $splashAt = $clock.ElapsedMilliseconds }
    if (@($seen | Where-Object { $_ -match '^HwndWrapper.*\|Update Windows$' }).Count) { $windowAt = $clock.ElapsedMilliseconds }
    $terminals = [math]::Max($terminals, @(Get-Terminals).Count - $before)
    Start-Sleep -Milliseconds 20
}
Write-Host "       (spinner after $splashAt ms, window after $windowAt ms)"
Assert-That 'opening it shows a spinner first, then the window' ($splashAt -and $windowAt -gt $splashAt)
Assert-That 'and no terminal' ($terminals -eq 0)
Assert-That 'the spinner goes away' ($exe.WaitForExit(15000))
Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" | Where-Object { "$($_.CommandLine)" -like '*-Window*Dashboard*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }

$list = Invoke-App '-List'
Assert-That 'the installed copy lists its steps' ($list -like '*Self-update*' -and $list -like '*Disk cleanup*' -and $list -notlike '*Exception*')
$doctor = Invoke-App '-Doctor'
Assert-That 'its data is in the user''s folder' ($doctor -like "*$data*" -and $doctor -like "*$version, installed*" -and (Test-Path "$data\update-logs") -and -not (Test-Path "$app\update-logs"))

# The same in a window, as the menu starts it.
$clock = [Diagnostics.Stopwatch]::StartNew(); $terminals = 0; $view = $null; $seenWindow = $false
[void](Start-Process "$app\Update Windows.exe" -ArgumentList '-Window Run -Only "Hosts file"' -PassThru)
while ($clock.Elapsed.TotalSeconds -lt 300 -and -not ($view -and $view.Done -and $seenWindow)) {
    $terminals = [math]::Max($terminals, @(Get-Terminals).Count - $before)
    if (@([Test.Windows]::Visible() | Where-Object { $_ -match '^HwndWrapper.*\|Update Windows - run$' }).Count) { $seenWindow = $true }
    try { $view = Get-Content "$data\update-logs\state\run-view.json" -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json } catch { }
    Start-Sleep -Milliseconds 100
}
Assert-That 'a run in a window goes well' ($seenWindow -and $view.Done -and -not $view.Outcome -and @($view.Steps).Count -eq 1)
Assert-That 'and shows no terminal' ($terminals -eq 0)
Start-Sleep -Seconds 3
Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" | Where-Object { "$($_.CommandLine)" -like '*-Window*Run*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }

# A real run, of one step that changes nothing, the way the schedule starts it.
$p = Start-Process "$app\Update Windows.exe" -ArgumentList '-Only "Hosts file" -Unattended' -PassThru
if (-not $p.WaitForExit(600000)) { $p.Kill() }
Assert-That 'the program waits for a scheduled run and gives its result' ($p.ExitCode -eq 0)
$view = Get-Content "$data\update-logs\state\run-view.json" -Raw -Encoding UTF8 | ConvertFrom-Json
Assert-That 'the run said how it went, for its window' ($view.Done -and -not $view.Outcome -and @($view.Steps).Count -eq 1 -and $view.Steps[0].State -like 'OK*')
Assert-That 'both runs wrote their reports there' (@(Get-ChildItem "$data\update-logs\Report" -Recurse -Filter *.html -ErrorAction SilentlyContinue).Count -eq 2)

# Again over itself, as an update does.
Set-Content "$data\settings.local.psd1" "@{ TempFileAgeDays = 9 }"
Set-Content "$app\lib\Gone.ps1" '# from an older version'
Set-Content "$app\VERSION" '0.0.1'
# A schedule the way 1.0.0 made it, and the program running meanwhile.
[void](Invoke-App '-Schedule', '-Unattended')
$task = Get-ScheduledTask -TaskName 'Update Windows*'
$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$app\update.ps1`" -Unattended"
[void](Set-ScheduledTask -TaskName $task.TaskName -Action $action)
$running = Start-Process "$app\Update Windows.exe" -PassThru
Assert-That 'installs over an older version' ((Invoke-Setup $Setup "$env:RUNNER_TEMP\again.log" '/OPENAFTER=1') -eq 0)   # as Check for a new version does
foreach ($i in 1..60) { $open = @([Test.Windows]::Visible() | Where-Object { $_ -match '^HwndWrapper.*\|Update Windows$' }).Count; if ($open -ge 2) { break }; Start-Sleep 1 }
Assert-That 'and opens again when asked to' ($open -ge 2)   # the one from before, and the new one
Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" | Where-Object { "$($_.CommandLine)" -like '*-Window*Dashboard*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
[void]$running.WaitForExit(15000)
Assert-That 'the version is the new one' ((Get-Content "$app\VERSION" -TotalCount 1).Trim() -eq $version)
Assert-That 'files the new version lacks are gone' (-not (Test-Path "$app\lib\Gone.ps1"))
Assert-That 'settings and reports stay' ((Get-Content "$data\settings.local.psd1" -Raw) -like '*TempFileAgeDays = 9*' -and (Test-Path "$data\update-logs\history.csv"))

Assert-That 'the schedule from before starts the program without a terminal now' ((Get-ScheduledTask -TaskName 'Update Windows*').Actions.Execute -eq "$app\Update Windows.exe")

$code = Invoke-Setup "$app\unins000.exe" "$env:RUNNER_TEMP\uninstall.log"
foreach ($i in 1..60) { if (-not (Test-Path "$app\unins000.exe")) { break }; Start-Sleep 1 }   # it finishes in a copy of itself
Assert-That 'uninstalls' ($code -eq 0)
Assert-That 'the program is gone' (-not (Test-Path $app))
Assert-That 'and so are the schedule and the Start menu entry' (-not (Get-ScheduledTask -TaskName 'Update Windows*' -ErrorAction SilentlyContinue) -and -not (Test-Path "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\Update Windows.lnk") -and -not (Get-Entry))
Assert-That 'settings and reports are kept' (Test-Path "$data\update-logs\history.csv")
if ($failed) {
    Write-Host $list; Write-Host $doctor
    Get-ChildItem "$env:RUNNER_TEMP\*.log" | ForEach-Object { Write-Host "--- $($_.Name)"; Get-Content $_ -Tail 60 }
    throw "$failed check(s) failed"
}
