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
function Get-Icons { @(Get-CimInstance Win32_Process -Filter "Name = 'Update Windows.exe' OR Name = 'powershell.exe'" | Where-Object { "$($_.CommandLine)" -like "*$app\*" -and "$($_.CommandLine)" -match ' -Tray\b' }) }
# The program's windows: its processes but the icon.
function Get-AppWindows { @(Get-CimInstance Win32_Process -Filter "Name = 'Update Windows.exe'" | Where-Object { "$($_.CommandLine)" -notmatch ' -Tray\b' }) }
function Stop-AppWindows { Get-AppWindows | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }; Start-Sleep -Seconds 1 }
function Invoke-App([string[]]$Options) { (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$app\update.ps1" @Options *>&1 | Out-String) }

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
[DllImport("user32.dll")] static extern bool PostMessage(IntPtr window, uint message, IntPtr what, IntPtr from);
[DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr window);
[DllImport("user32.dll")] static extern IntPtr GetParent(IntPtr window);
// Clicks the button with this text in a window of this class.
public static bool Click(string windowClass, string button) {
    bool done = false;
    EnumWindows(delegate(IntPtr w, IntPtr v) {
        var c = new System.Text.StringBuilder(200); GetClassName(w, c, 200);
        if (!done && IsWindowVisible(w) && c.ToString() == windowClass) { SetForegroundWindow(w); EnumChildWindows(w, delegate(IntPtr child, IntPtr x) {
            var t = new System.Text.StringBuilder(2000); SendMessage(child, 13, (IntPtr)2000, t);
            if (!done && IsWindowVisible(child) && t.ToString().Replace("&", "") == button) done = PostMessage(GetParent(child), 0x111, IntPtr.Zero, child);
            return true; }, IntPtr.Zero); }
        return true; }, IntPtr.Zero);
    return done;
}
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

# The installer opened as a person would: what its window shows, once $Until is there. Pictures of its pages are
# kept for a look (checks.yml uploads them).
$pictures = Join-Path $env:RUNNER_TEMP 'installer-pages'
New-Item -ItemType Directory -Force $pictures | Out-Null
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
function Save-Picture([string]$Name) {
    try {
        $b = [Windows.Forms.Screen]::PrimaryScreen.Bounds
        $bmp = New-Object Drawing.Bitmap $b.Width, $b.Height
        $g = [Drawing.Graphics]::FromImage($bmp); $g.CopyFromScreen($b.Location, [Drawing.Point]::Empty, $b.Size); $g.Dispose()
        $bmp.Save((Join-Path $pictures "$Name.png")); $bmp.Dispose()
    } catch { Write-Host "       (no picture of ${Name}: $_)" }
}
function Wait-Page([string]$Until, [string]$Name, [string]$Class = 'TWizardForm', [int]$Seconds = 60) {
    $text = ''
    foreach ($i in 1..($Seconds * 4)) {
        $text = [Test.Windows]::Texts($Class) -join "`n"
        if ($text -like "*$Until*") { break }
        Start-Sleep -Milliseconds 250
    }
    if ($Name) { Start-Sleep -Milliseconds 500; Save-Picture $Name }
    $text -replace '&'
}
function Close-Setup { Get-Process 'UpdateWindows-Setup*' -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep -Seconds 1 }
function Set-Theme([int]$Light) {
    $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
    if (-not (Test-Path $key)) { New-Item $key -Force | Out-Null }
    Set-ItemProperty $key AppsUseLightTheme $Light -Type DWord
}

[void](Start-Process $Setup)
$page = Wait-Page 'Cancel' '1-first-install'
Assert-That 'the first page says what it is, and installs with one click' ($page -like '*Install Update Windows*' -and $page -like '*Nothing runs by itself*' -and [Test.Windows]::Click('TWizardForm', 'Install'))
$page = Wait-Page 'Click Finish' '2-first-install-done' -Seconds 180
Assert-That 'the last page says what comes next' ($page -like '*Update Windows is installed*' -and $page -like '*asks a few questions*')
Close-Setup
Assert-That 'is there after it' ((Get-Content "$app\VERSION" -TotalCount 1).Trim() -eq $version)
[void](Start-Process $Setup)
$page = Wait-Page 'Cancel' '3-same-version'
Assert-That 'the installer says when this version is there already' ($page -like "*Version $version is already installed*" -and $page -like '*nothing to update*' -and $page -like '*Reinstall*')
Close-Setup
Set-Content "$app\VERSION" '99.0.0'
[void](Start-Process $Setup)
$page = Wait-Page 'Cancel' '4-newer-version'
Assert-That 'and when a newer one is' ($page -like '*You have a newer version*' -and $page -like '*You have version 99.0.0*')
[void][Test.Windows]::Click('TWizardForm', 'Go back')
$page = Wait-Page 'Yes' '5-newer-version-asks' -Class '#32770' -Seconds 15
Assert-That 'and asks before going back' ($page -like '*Replace version 99.0.0 with the older version*' -and (Get-Content "$app\VERSION") -eq '99.0.0')
Close-Setup
Set-Content "$app\VERSION" '0.0.1'
Set-Theme 0
[void](Start-Process $Setup)
$page = Wait-Page 'Cancel' '6-update-dark'
Assert-That 'and what it updates' ($page -like "*Update to version $version*" -and $page -like "*You have version 0.0.1. This replaces it with version $version*")
# A run that starts while the installer waits on its first page.
$run = New-Object Threading.Mutex($true, 'Global\UpdateWindowsScript')
[void][Test.Windows]::Click('TWizardForm', 'Update')
$page = Wait-Page 'updating this PC right now' '7-run-going-on' -Seconds 15
Assert-That 'it does not install during a run' ($page -like '*updating this PC right now*' -and (Test-Path "$app\lib\Session.ps1") -and (Get-Content "$app\VERSION") -eq '0.0.1')
Close-Setup
Assert-That 'nor silently' ((Invoke-Setup $Setup "$env:RUNNER_TEMP\run.log") -ne 0 -and (Get-Content "$app\VERSION") -eq '0.0.1')
$run.ReleaseMutex(); $run.Dispose()
[void](Start-Process $Setup)
[void](Wait-Page 'Cancel')
[void][Test.Windows]::Click('TWizardForm', 'Update')
$page = Wait-Page 'Updated to version' '8-update-done-dark' -Seconds 180
Assert-That 'the last page says it was updated' ($page -like "*Updated to version $version*" -and $page -like '*are as they were*')
Close-Setup
Set-Theme 1

# An update that can't be finished leaves the version before as it was.
function Test-Whole { (Get-Content "$app\VERSION") -eq '0.0.1' -and (Test-Path "$app\Update Windows.exe") -and (Test-Path "$app\lib\Mark.ps1") -and (Test-Path "$app\steps\005-self-update.ps1") -and -not (Test-Path "$app\previous*") }
Set-Content "$app\VERSION" '0.0.1'; Set-Content "$app\lib\Mark.ps1" '# of the version before'
# The icon by the clock runs meanwhile, as on every PC that has it.
[void](Start-Process "$app\Update Windows.exe" -ArgumentList '-Tray')
Start-Sleep -Seconds 5
$icon = @(Get-Icons)
Assert-That 'the icon by the clock is one process, of the program itself' ($icon.Count -eq 1 -and $icon[0].Name -eq 'Update Windows.exe')
if ($icon.Count) { Write-Host "       (the icon takes $([math]::Round((Get-Process -Id $icon[0].ProcessId).WorkingSet64 / 1MB)) MB)" }
$held = [IO.File]::Open("$app\README.md", 'Open', 'Read', 'None')
Assert-That 'stops when a file is in use' ((Invoke-Setup $Setup "$env:RUNNER_TEMP\held.log") -ne 0)
$held.Dispose()
Assert-That 'and the version before is whole' (Test-Whole)
# A folder where a file goes: that fails in the middle of copying.
Remove-Item "$app\installed.txt"; New-Item -ItemType Directory "$app\installed.txt\x" -Force | Out-Null
Assert-That 'stops when copying fails' ((Invoke-Setup $Setup "$env:RUNNER_TEMP\broken.log") -ne 0)
Assert-That 'and puts the version before back' (Test-Whole)
Assert-That 'with its icon still there' (@(Get-Icons).Count -eq 1 -and @(Get-Icons)[0].ProcessId -eq $icon[0].ProcessId)
Remove-Item "$app\installed.txt" -Recurse -Force
New-Item -ItemType Directory "$app\updates" -Force | Out-Null; Set-Content "$app\updates\UpdateWindows-Setup-99.0.0.exe" 'x'

Assert-That 'installs' ((Invoke-Setup $Setup "$env:RUNNER_TEMP\install.log") -eq 0)
Assert-That 'cleans up after itself' (-not (Test-Path "$app\previous*") -and -not (Test-Path "$app\updates") -and -not (Test-Path "$app\lib\Mark.ps1"))
foreach ($i in 1..20) { $new = @(Get-Icons); if ($new.Count -eq 1) { break }; Start-Sleep -Milliseconds 500 }
Assert-That 'the icon by the clock started again as the new version' ($new.Count -eq 1 -and $new[0].Name -eq 'Update Windows.exe' -and $new[0].ProcessId -ne $icon[0].ProcessId)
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

# The program itself: a window, and no terminal. (This one is administrator already, so there is no question to wait for with a
# spinner: the window is the same process.)
function Get-Terminals { @([Test.Windows]::Visible() | Where-Object { $_ -match '^(ConsoleWindowClass|CASCADIA)' }) }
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
Assert-That 'opening it shows the window' ($windowAt -gt 0)
Assert-That 'and no terminal' ($terminals -eq 0)
Assert-That 'in the program itself, and nothing else' (-not $exe.HasExited -and @(Get-AppWindows).Count -eq 1 -and -not @([Test.Windows]::Visible() | Where-Object { $_ -match '^WindowsForms.*\|Update Windows$' }).Count)
Stop-AppWindows

$list = Invoke-App '-List'
Assert-That 'the installed copy lists its steps' ($list -like '*Self-update*' -and $list -like '*Disk cleanup*' -and $list -notlike '*Exception*')
$doctor = Invoke-App '-Doctor'
Assert-That 'its data is in the user''s folder' ($doctor -like "*$data*" -and $doctor -like "*$version, installed*" -and (Test-Path "$data\update-logs") -and -not (Test-Path "$app\update-logs"))

# The steps of a run, without the lists of installed apps that a run makes beside them.
function Get-OwnSteps($View) { @($View.Steps | Where-Object { $_ -and -not $_.Internal }) }
# The same in a window, as the menu starts it.
$clock = [Diagnostics.Stopwatch]::StartNew(); $terminals = 0; $view = $null; $seenWindow = $false
[void](Start-Process "$app\Update Windows.exe" -ArgumentList '-Window Run -Only "Hosts file"' -PassThru)
while ($clock.Elapsed.TotalSeconds -lt 300 -and -not ($view -and $view.Done -and $seenWindow)) {
    $terminals = [math]::Max($terminals, @(Get-Terminals).Count - $before)
    if (@([Test.Windows]::Visible() | Where-Object { $_ -match '^HwndWrapper.*\|Update Windows - run$' }).Count) { $seenWindow = $true }
    try { $view = Get-Content "$data\update-logs\state\run-view.json" -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json } catch { }
    Start-Sleep -Milliseconds 100
}
Assert-That 'a run in a window goes well' ($seenWindow -and $view.Done -and -not $view.Outcome -and @(Get-OwnSteps $view).Count -eq 1)
Assert-That 'and shows no terminal' ($terminals -eq 0)
Start-Sleep -Seconds 3
Stop-AppWindows

# A real run, of one step that changes nothing, the way the schedule starts it. (Not waiting until nobody has used
# the PC for a while: the clicks above count as someone.)
Set-Content "$data\settings.local.psd1" '@{ WaitWhileInUse = $false }'
$p = Start-Process "$app\Update Windows.exe" -ArgumentList '-Only "Hosts file" -Unattended' -PassThru
if (-not $p.WaitForExit(600000)) { $p.Kill() }
Assert-That 'the program waits for a scheduled run and gives its result' ($p.ExitCode -eq 0)
$view = Get-Content "$data\update-logs\state\run-view.json" -Raw -Encoding UTF8 | ConvertFrom-Json
Assert-That 'the run said how it went, for its window' ($view.Done -and -not $view.Outcome -and @(Get-OwnSteps $view).Count -eq 1 -and @(Get-OwnSteps $view)[0].State -like 'OK*')
# As administrator, the steps' PowerShells only talk to administrators: that must work, or they'd run one after another.
$log = Get-ChildItem "$data\update-logs\Full run" -Recurse -Filter *.log | Sort-Object LastWriteTime | Select-Object -Last 1 | Get-Content -Raw
Assert-That 'its steps ran in PowerShells of their own' ($log -like '*Running the steps, up to * at a time*' -and $log -notlike '*one after another*')
# Steps of your own, in a real run: one that asks something, and one that was moved in and could still be changed.
New-Item -ItemType Directory "$app\my-steps" -Force | Out-Null
Set-Content "$app\my-steps\145-asks.ps1" '@{ Name = "Own question"; Run = { cmd /c "set /p x=Go on? & echo it went on"; Set-StepNote "went on" } }'
Set-Content "$env:RUNNER_TEMP\146-moved.ps1" '@{ Name = "Own moved"; Run = { } }'
icacls "$env:RUNNER_TEMP\146-moved.ps1" /grant "*S-1-5-32-545:(M)" | Out-Null
Move-Item "$env:RUNNER_TEMP\146-moved.ps1" "$app\my-steps\146-moved.ps1"
icacls "$app\my-steps\146-moved.ps1" /grant "*S-1-5-32-545:(M)" | Out-Null   # as after a move on one drive
$clock = [Diagnostics.Stopwatch]::StartNew()
$p = Start-Process "$app\Update Windows.exe" -ArgumentList '-Only "Own question,Own moved" -Unattended' -PassThru
if (-not $p.WaitForExit(300000)) { $p.Kill() }
$mine = Get-Content "$data\update-logs\state\run-view.json" -Raw -Encoding UTF8 | ConvertFrom-Json
Write-Host "       ($([int]$clock.Elapsed.TotalSeconds) s: $(@($mine.Steps | ForEach-Object { "$($_.Name) $($_.State) $($_.Note)" }) -join '; '))"
$own = @(Get-OwnSteps $mine)
Assert-That 'a step of your own runs, and its question does not hold it up' (@($own).Count -eq 1 -and $own[0].Name -eq 'Own question' -and $own[0].State -eq 'OK' -and $own[0].Note -eq 'went on')
Assert-That 'one that others can change is left out' ((Invoke-App '-List') -like '*146-moved.ps1 was left out*')
$reports = @(Get-ChildItem "$data\update-logs\Report" -Recurse -Filter *.html -ErrorAction SilentlyContinue)
Write-Host "       (reports: $($reports.Name -join ', '))"
Assert-That 'all runs wrote their reports there' ($reports.Count -eq 3)

# Again over itself, as an update does.
Set-Content "$data\settings.local.psd1" "@{ TempFileAgeDays = 9 }"
Set-Content "$app\lib\Gone.ps1" '# from an older version'
Set-Content "$app\VERSION" '0.0.1'
# A schedule the way 1.0.0 made it, and the program running meanwhile.
[void](Invoke-App '-Schedule', '-Unattended')
$task = Get-ScheduledTask -TaskName 'Update Windows*'
$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$app\update.ps1`" -Unattended"
$trigger = New-ScheduledTaskTrigger -Weekly -DaysOfWeek Tuesday -At '04:44'
[void](Set-ScheduledTask -TaskName $task.TaskName -Action $action -Trigger $trigger)
[void](Disable-ScheduledTask -TaskName $task.TaskName)
$account = (Get-ScheduledTask -TaskName $task.TaskName).Principal.UserId
$running = Start-Process "$app\Update Windows.exe" -PassThru
foreach ($i in 1..60) { if (@([Test.Windows]::Visible() | Where-Object { $_ -match '^HwndWrapper.*\|Update Windows$' }).Count) { break }; Start-Sleep 1 }
Assert-That 'installs over an older version' ((Invoke-Setup $Setup "$env:RUNNER_TEMP\again.log" '/OPENAFTER=1') -eq 0)   # as Check for a new version does
foreach ($i in 1..60) { $open = @([Test.Windows]::Visible() | Where-Object { $_ -match '^HwndWrapper.*\|Update Windows$' }).Count; if ($open -ge 2) { break }; Start-Sleep 1 }
Assert-That 'and opens again when asked to' ($open -ge 2)   # the one from before, and the new one
Assert-That 'and the window from before is left alone' (-not $running.HasExited)
Stop-AppWindows
$last = @(Get-Icons)
Assert-That 'the icon by the clock is the new one again, and of the version before only the program of the open window stays' ($last.Count -eq 1 -and $last[0].Name -eq 'Update Windows.exe' -and $last[0].ProcessId -ne $new[0].ProcessId -and -not @(Get-ChildItem "$app\previous*" -Recurse -File | Where-Object { $_.Name -ne 'Update Windows.exe' }).Count)
Assert-That 'the version is the new one' ((Get-Content "$app\VERSION" -TotalCount 1).Trim() -eq $version)
Assert-That 'steps of your own stay' (Test-Path "$app\my-steps\145-asks.ps1")
Assert-That 'files the new version lacks are gone' (-not (Test-Path "$app\lib\Gone.ps1"))
Assert-That 'settings and reports stay' ((Get-Content "$data\settings.local.psd1" -Raw) -like '*TempFileAgeDays = 9*' -and (Test-Path "$data\update-logs\history.csv"))

Assert-That 'the schedule from before starts the program without a terminal now' ((Get-ScheduledTask -TaskName 'Update Windows*').Actions.Execute -eq "$app\Update Windows.exe")

$task = Get-ScheduledTask -TaskName 'Update Windows*'
Assert-That 'and keeps its day, time and account, and stays off' ("$($task.State)" -eq 'Disabled' -and $task.Principal.UserId -eq $account -and $task.Triggers[0].DaysOfWeek -eq 4 -and $task.Triggers[0].StartBoundary -like '*T04:44:00*')

# With its window open.
$known = @([Test.Windows]::Visible() | Where-Object { $_ -match '^HwndWrapper.*\|Update Windows$' }).Count
[void](Start-Process "$app\Update Windows.exe")
foreach ($i in 1..60) { if (@([Test.Windows]::Visible() | Where-Object { $_ -match '^HwndWrapper.*\|Update Windows$' }).Count -gt $known) { break }; Start-Sleep 1 }
Save-Picture '9-main-window'
# Started again: the open window comes to the front, without the spinner and a second window.
$open = @([Test.Windows]::Visible() | Where-Object { $_ -match '^HwndWrapper.*\|Update Windows$' }).Count; $splash = $false
$exe = Start-Process "$app\Update Windows.exe" -PassThru
$clock = [Diagnostics.Stopwatch]::StartNew()
while ($clock.Elapsed.TotalSeconds -lt 20 -and -not $exe.HasExited) { if (@([Test.Windows]::Visible() | Where-Object { $_ -match '^WindowsForms.*\|Update Windows$' }).Count) { $splash = $true }; Start-Sleep -Milliseconds 10 }
Assert-That 'started again, the window that is open comes to the front at once' ($exe.HasExited -and -not $splash -and @([Test.Windows]::Visible() | Where-Object { $_ -match '^HwndWrapper.*\|Update Windows$' }).Count -eq $open)
$code = Invoke-Setup "$app\unins000.exe" "$env:RUNNER_TEMP\uninstall.log"
foreach ($i in 1..60) { if (-not (Test-Path "$app\unins000.exe")) { break }; Start-Sleep 1 }   # it finishes in a copy of itself
Assert-That 'uninstalls' ($code -eq 0)
Assert-That 'and closes its windows' (-not @(Get-AppWindows).Count -and -not @(Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" | Where-Object { "$($_.CommandLine)" -like "*$app\update.ps1*" }).Count)
Assert-That 'and the icon by the clock' (-not @(Get-Icons).Count)
Assert-That 'the program is gone, and steps of your own stay' (-not (Test-Path "$app\update.ps1") -and -not (Test-Path "$app\Update Windows.exe") -and (Test-Path "$app\my-steps\145-asks.ps1"))
Assert-That 'and so are the schedule and the Start menu entry' (-not (Get-ScheduledTask -TaskName 'Update Windows*' -ErrorAction SilentlyContinue) -and -not (Test-Path "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\Update Windows.lnk") -and -not (Get-Entry))
Assert-That 'settings and reports are kept' (Test-Path "$data\update-logs\history.csv")

# From 1.6.0, whose icon by the clock was PowerShell: the last version that had it so.
$old = "$env:RUNNER_TEMP\UpdateWindows-Setup-1.6.0.exe"
Invoke-WebRequest 'https://github.com/nikolasil/update-windows/releases/download/v1.6.0/UpdateWindows-Setup-1.6.0.exe' -OutFile $old -UseBasicParsing
if ((Get-FileHash $old).Hash -ne '28A81E69986313559F01D307C7150556086C7BA7132203FD5FB00C736730973C') { throw 'The installer of 1.6.0 is not the one published.' }
[void](Invoke-Setup $old "$env:RUNNER_TEMP\old.log")
[void](Start-Process "$app\Update Windows.exe" -ArgumentList '-Tray')
foreach ($i in 1..40) { $icon = @(Get-Icons | Where-Object { $_.Name -eq 'powershell.exe' }); if ($icon.Count) { break }; Start-Sleep -Milliseconds 500 }
Start-Sleep -Seconds 10   # it has read its version by then
[void](Invoke-Setup $Setup "$env:RUNNER_TEMP\from-old.log")
foreach ($i in 1..90) { $new = @(Get-Icons); if ($new.Count -eq 1 -and $new[0].Name -eq 'Update Windows.exe') { break }; Start-Sleep -Milliseconds 500 }
Assert-That 'updated from 1.6.0, its PowerShell icon makes way for the new one' ($icon.Count -eq 1 -and $new.Count -eq 1 -and $new[0].Name -eq 'Update Windows.exe')
Assert-That 'which goes with the program too' ((Invoke-Setup "$app\unins000.exe" "$env:RUNNER_TEMP\uninstall2.log") -eq 0 -and -not @(Get-Icons).Count)
if ($failed) {
    Write-Host $list; Write-Host $doctor
    Get-ChildItem "$data\update-logs\Full run" -Recurse -Filter *.log | Sort-Object Name | ForEach-Object { Write-Host "--- $($_.Name)"; Get-Content $_.FullName -Tail 80 }
    Get-ChildItem "$env:RUNNER_TEMP\*.log" | ForEach-Object { Write-Host "--- $($_.Name)"; Get-Content $_ -Tail 60 }
    throw "$failed check(s) failed"
}
