# update-windows

Keeps this PC up to date: Windows Update, Defender, winget, the Microsoft Store, Chocolatey, WSL,
Node.js/npm, VS Code extensions, pip (every Python), PowerShell modules, .NET tools, GitHub CLI
extensions, Flutter, Docker cleanup and disk cleanup.

First it checks GitHub for a newer version of itself and pulls it (`SelfUpdate`: `'pull'`,
`'tell'` or `'never'`; it only pulls when no files here were changed, and the new version is used
from the next run). Before changing anything it makes a restore point, saves lists of what is
installed, and backs up the drivers. Afterwards it shows what changed, checks security settings
(new administrators, unsigned drivers, tamper protection, the Guest account, SMBv1), what starts
with Windows, drive and battery health, whether the graphics driver or the BIOS is old (with where
to get a newer one), crashes, startup time, activation, Windows' support end date, what is waiting
for a restart, Windows updates that keep failing (with what usually fixes the error), whether
Chrome, Edge and Firefox are current (starting Chrome's and Edge's own updaters when one is behind,
`UpdateBrowsers`), which folders grew, which apps you haven't opened in `UnusedAppDays` (90) days
and how much space they take (runtimes, shell extensions and anti-cheat services left out, and
whatever `UnusedAppsIgnore` names), what in Downloads could go (installers of apps that are
installed now, and files of 100 MB or more untouched for `DownloadsOldDays` (90) days), old
versions of drivers left in Windows' driver store (removed too with `RemoveOldDrivers`), big files
stored more than once (every `DuplicateFilesEveryDays` (7) days), whether your files are backed up
(OneDrive folder backup, File History, or a system image newer than `BackupMaxAgeDays` (30) days),
the optional updates and drivers Windows Update has waiting (`ListOptionalUpdates`), the big games
on C: that would fit on another drive when C: runs low, new scheduled tasks and services
(`CheckTasksAndServices`), changes to the hosts file, the DNS servers or the proxy
(`CheckHostsAndDns`), Windows optional features most PCs don't need (`CheckWindowsFeatures`),
folders of `LeftoversMinMB` (50) MB or more left by apps you uninstalled, the Chrome, Edge, Brave
and Firefox extensions with a warning for new ones (`CheckBrowserExtensions`), the network (wired
link speed, Wi-Fi signal and drops, pings to the router and the internet; `CheckNetwork`),
temperatures and whether the processor was slowed down by heat (`CheckTemperatures`), what woke
the PC and what keeps it from sleeping (`CheckSleepWake`), certificates of yours about to expire
and your Windows password's expiry (`CertificateWarnDays`), and (monthly) repairs Windows' own
system files. App crashes are listed with the part that failed, the error in plain words, and
whether the app was updated since; with Secure Boot off, the security check says whether and how
it can be turned on; a battery losing capacity fast gets a warning. Every `DefenderScanEveryDays` (7) days it runs a Defender quick scan. Store apps are updated through winget's `msstore`
source as well as by the Store's own background scan, which can take hours to get to them.

`KeepPackages` keeps packages on the version they have, whatever installed them: winget IDs, npm,
pip, Chocolatey and PowerShell Gallery package names, and VS Code extension IDs (VS Code can only
update all its extensions, so the kept ones are put back afterwards).

## Running it

Double-click `update.cmd`. It asks for admin rights once, checks the PC is ready, runs every step,
shows a summary and a Windows notification (click it to open the run's report), and saves logs in
`update-logs\`.

Or double-click **`menu.cmd`** for a window with everything, on three tabs like the settings
window: **Update** (everything, check what would update, stop the run going on, clean up now with
the space the cleanup items take up, the unused apps, removing duplicate files, the biggest files, removing old driver versions, only the
steps you tick, or all but those), **Reports** (the last report, the history, going back to an
older version, comparing two runs, each step's logs, the restore points with the space they use and
a button to make one now, clearing all runs and the history, the steps) and **Setup** (settings,
what starts with Windows, installing apps from a run's lists, the scheduled runs, the desktop
shortcut, the tray icon). **Show the unused apps** lists what the last run found: tick apps to uninstall them (each
one's own uninstaller opens, after you say yes to each; Steam and other launchers finish it there)
or to leave them out of the list from now on (`UnusedAppsIgnore`). **Go back to an older version**
lists what a run changed: pick a winget, npm, pip, VS Code, Chocolatey or PowerShell module update
to put the version from before back (the command runs in a window of its own), and to keep it there
(`KeepPackages`). **Compare two runs** opens a page with both runs side by side: each step's result,
note and minutes (the ones that differ first), the measurements and free space, and the apps and
packages installed at the end of each that differ. **Choose what starts with Windows** switches
startup apps on and off like Task Manager does. **Install apps from a run's lists** installs what
was installed at a run (winget, Chocolatey, npm, pip, VS Code, PowerShell modules; the newest
versions or the same ones), for a new PC or to get back what went missing. **Open a step's log**
shows each step's log by day, with a box to show only the lines with a word in them. **Remove old
driver versions** lists the old ones in the driver store, ticked, to remove. **Show the biggest
files** lists a drive's 200 biggest files, with a button to show one in File Explorer. **Remove
duplicate files** lists the copies the last search found: tick the ones you don't need (one of each
always stays) to send them to the Recycle Bin. The tray icon's **Open** menu opens these windows
(and the unused apps, startup apps, step logs and restore points) without the menu. Clearing asks first and moves everything to the Recycle Bin,
except the driver backups and the `state` folder the checks compare with. Its top line says how
the last run went (green, yellow or red), or while a run is going on which step it's on and for
how long; below it, whether runs are scheduled and how much space the driver backups take. It
stays current. Point at a step in the list for when it last ran, how it went and how long it
usually takes. **Stop the run** stops the step running now (as if it timed out) and skips the
rest; the report says what was done. Runs open in a window of their own; the menu stays open. In the
settings window too, steps are picked from a list: tick the ones to never run (Disabled steps), and
choose a step from a drop-down to give it its own time limit (Step timeouts).

| Double-click | What it does |
|---|---|
| `update.cmd` | Update everything. |
| `menu.cmd` | The menu. |
| `settings.cmd` | Change the settings in a window. |
| `enable-schedule.cmd` / `disable-schedule.cmd` | Switch the scheduled runs on or off. |
| `tray.cmd` | A dot by the clock: green, yellow or red for the last run, blue while one runs. |

The tray icon's right-click menu opens the last report (or double-click it), the history, starts
a run or a check, stops the run going on, and opens the menu or the settings. While a run is going
on, its tooltip says which step it's on. In the menu's Setup tab, "Add a desktop
shortcut" puts **Update Windows** on the desktop (it opens the menu), and "Show the tray icon"
starts the tray icon now and whenever you sign in. Each button says "Remove" or "Stop" once it's
on, to undo it.

```powershell
.\update.cmd -List                    # show the steps and whether each would run
.\update.cmd -Check                   # show what would be updated, installing nothing
.\update.cmd -Only winget,pip         # run only steps whose names contain these words
.\update.cmd -Skip docker,"Disk cleanup"
.\update.cmd -History                 # open the history of past runs
.\update.cmd -Menu                    # the menu (same as menu.cmd)
.\update.cmd -Settings                # the settings window (same as settings.cmd)
.\update.cmd -Schedule                # run by itself on a schedule (same as enable-schedule.cmd)
.\update.cmd -Unschedule              # stop the scheduled runs (same as disable-schedule.cmd)
.\update.cmd -Unattended              # never wait for Enter
```

### Settings

Double-click `settings.cmd`: a window with every setting on tabs (Schedule, Restarting, Checks
before the run, ...), each with its explanation. **Save** writes the settings you changed to
`settings.local.psd1` (this PC only, not committed); `settings.psd1` keeps the defaults, and
"default" next to a setting goes back to its value there; **Restore all defaults** does that for
every setting (Save keeps it, Cancel doesn't). **Export...** saves the settings that differ from
the defaults to a file, and **Import...** loads such a file (from this or another PC) into the
window, for Save to keep. When the schedule changed, it offers to
apply it (Windows asks for admin rights). On the Cleanup tab, **Clean up now** runs the Disk
cleanup step right away with those settings, in a window of its own (it offers to save your
changes first).

Editing the files by hand works too: `settings.psd1` has a comment on each setting, and
`settings.local.psd1` overrides it, e.g. for private values:

```powershell
@{ PushNotifyUrl = 'https://ntfy.sh/<a long random topic name>' }
```

Each run checks both files. A misspelled name (`ScheduelTime`) is reported with the right one, and a
value that doesn't fit (`MinFreeSpaceGB = 'ten'`, `ScheduleTime = '25:00'`) is reported and the
earlier one used instead; the run's report lists these too.

### Scheduled runs

Double-click `enable-schedule.cmd` (or run `update.cmd -Schedule`) to add a Task Scheduler task
(`Update Windows (update-windows)`) that runs `update.ps1 -Unattended` as administrator on
`ScheduleDays` at `ScheduleTime` (Sunday 03:00 by default; list all seven days for every day). It
runs while you're signed in, so its window and notification show up. It wakes the PC from sleep
and doesn't start on battery. If the PC was off, it runs as soon as possible afterwards. Run
`enable-schedule.cmd` again after changing those settings; `-List` shows the next run.
`disable-schedule.cmd` (or `update.cmd -Unschedule`) stops the scheduled runs.

A scheduled run doesn't start while you're using the PC (`WaitWhileInUse`): the keyboard or mouse
used in the last 10 minutes, a full-screen app, game or presentation, or an app using the
microphone or camera (a call). It checks every minute and starts anyway after
`WaitWhileInUseMinutes` (2 hours).

When nobody was at the PC as a scheduled run finished, its results are shown again in a small
window the next time you use the PC (`MorningSummary`): `'changes'` (the default: only when
something was updated or there was a problem), `'always'` or `'never'`. A hidden
`update.ps1 -MorningSummary` waits for you, for up to a day.

When updates need a restart, `RestartWhenNeeded` decides: `'ask'` (the default; scheduled runs
only say so), `'never'`, or `'auto'` (restart after `RestartDelayMinutes`; `shutdown /a` cancels).

### Before the run

The run is cancelled when there is no internet connection, `C:` is short of space (it then lists
the biggest folders), a laptop's battery is low (or it isn't plugged in, if `RequireACPower`), or
the connection is metered (unless `AllowMeteredConnection`). It warns, and carries on, when a
restart is pending (or cancels, if `CancelIfRestartPending`), the Windows Update service is
disabled, or another installation is running. `-Check` only needs the internet.

### During the run

Each step has a time limit (`StepTimeoutMinutes`, or `StepTimeouts` per step). A step that fails
with what looks like a network problem (no connection, a timeout, a server that didn't answer) is
tried once more after `NetworkRetryDelaySeconds`; its note then says "(worked on the second try)".
`RetryOnNetworkError = $false` turns that off.

### Reports and alerts

- `update-logs\Report\<month>\<date>_<time>.html`: this run's report, with a bar of links at the
  top that stays in view:
  - warnings, whether a **restart** is needed and why (Windows Update, half-installed Windows
    components, an installer, a rename, files waiting to be replaced), and which steps got worse
    or better **since the last run**;
  - each step's result, how long it took against how long it usually takes, its note and its log;
  - **what changed**: every app and package that was updated, added or removed, with old and new
    versions, and for winget, npm, pip, VS Code, Chocolatey and PowerShell modules the command that
    puts the old version back;
  - **each step's output**: its last lines, with the warnings and errors picked out; steps that
    warned or failed are open (click a step's name to jump there);
  - this run's **measurements** (drive wear and temperature, battery, startup time, crashes) against
    the last ones;
  - **free space** on each drive and its change since the last run, and the folders that grew;
  - the steps that **didn't run** and why, suggestions, and the **run details**: when it started and
    finished, whether the schedule or you started it, the Windows version and build, and when the
    PC last started. Links go to the previous run's report and to all runs.
- `update-logs\History.html` (`update.cmd -History`): a bar of links at the top that stays in view
  (Last run, Disk space, Runs, Health, Steps, Every run). It starts with the last run, what didn't
  go well in it and a link to its report, and lists steps that **keep coming back** (warned or
  failed in 3 of their last 5 runs); then charts of the free space on each drive, how long runs
  take, apps updated and crashes per week, startup time, and each drive's wear and temperature;
  then **each step's record** (how often it worked, its last 10 results as coloured squares, its
  usual minutes and its last problem; click a step for a chart of its minutes over time, its dots
  coloured by result); then every run in one table, by month, with how many apps it
  updated, to spot steps that are getting slower. Click a run to open its report; hover a dot or
  square for its value.
- `update-logs\disk-space.csv`: the free space on each local fixed drive at each run. The run
  warns when a drive's free space dropped by `DiskDropWarnGB` (5) or more since the last run
  (naming the folders that grew most), or when, at the rate of the last 30 days, it will be below
  `MinFreeSpaceGB` within `DiskForecastDays` (30). (Only `C:` running short cancels a run.)
- Folder growth (`TrackFolderGrowth`): "Disk space report" measures the folders on every drive,
  two levels deep, and lists those that grew by `FolderGrowthMinGB` (1) or more since the last run.
- `update-logs\trends.csv`: the other measurements per run, from the steps (`Set-StepTrend`):
  drive wear and temperature, battery capacity, startup time, blue screens, unexpected
  shutdowns, app crashes and hangs, and apps updated. A drive wearing 5% or more within 30 days
  gets a warning.
- `update-logs\state\`: what some steps saw last time, to point out what's new - startup apps,
  administrator accounts, unsigned drivers, folder sizes, scheduled tasks and services, the hosts
  file and DNS, browser extensions; and the unused apps, for the menu.
- Weekly digest (`WeeklyDigest`, Monday by default): on the first run on or after that day, a
  notification (and a push, with `PushNotifyUrl`) summing up the past week - runs, apps updated,
  free space change per drive, crashes, average startup time.
- `update-logs\App lists\<month>\<date>_<time>\before|after\`: winget, Chocolatey, npm, pip, VS
  Code, PowerShell module, Store app and installed-program lists. `winget import -i winget.json`
  reinstalls the apps.
- `update-logs\Driver backups\<date>\`: the drivers from before Windows Update, at most
  `DriverBackupsToKeep` (2) of them and `DriverBackupsMaxGB` (10) in all, the oldest going first;
  zipped as `drivers.zip` (`DriverBackupsCompress`), and without the graphics driver with
  `DriverBackupsSkipGraphics`. To put them back, unzip `drivers.zip` there first, then:
  `pnputil /add-driver "update-logs\Driver backups\<date>\*.inf" /subdirs /install`.
- Windows Event Log: Application log, source `UpdateWindows` (1000 OK, 1001 warnings, 1002 a step
  failed, 1003 cancelled), for Event Viewer or any monitoring tool.
- Push notifications (`PushNotifyUrl`): ntfy, Discord, Slack or Telegram; by default only when a
  step fails or the run is cancelled (`PushNotifyWhen`).

## Layout

| Path | What it is |
|---|---|
| `update.cmd` | Double-click launcher; passes options through to `update.ps1`. |
| `enable-schedule.cmd`, `disable-schedule.cmd` | Double-click to switch the scheduled runs on or off. |
| `update.ps1` | Entry point: admin check, settings, lock, checks, app lists, the steps, summary. |
| `menu.cmd`, `settings.cmd` | Double-click: the menu, the settings window. |
| `settings.psd1` | Your settings. Defaults are in `Get-DefaultSettings` in `lib\Session.ps1`. |
| `lib\Settings.ps1` | Checks setting values, reads the help text from `settings.psd1`, writes `settings.local.psd1`. |
| `lib\SettingsWindow.ps1` | The settings window. |
| `lib\Menu.ps1` | The menu. |
| `lib\MenuWindows.ps1` | The menu's windows: unused apps, going back to an older version, comparing two runs, startup apps, installing from a run's lists, step logs, old driver versions, biggest files, duplicate files. |
| `steps\` | One file per step, run in file-name order: updates up to `799`, health checks `800`-`899`, disk cleanup `900`. |
| `lib\Runner.ps1` | Loads step files and runs each step (own runspace, time limit, log, result). |
| `lib\StepHelpers.ps1` | Functions you can use inside steps (`Set-StepNote`, `Test-Tool`, ...). |
| `lib\Logging.ps1` | Log files and the end-of-run summary. |
| `lib\Report.ps1` | Run history, app list comparison, the HTML report and `History.html`. |
| `lib\Alerts.ps1` | Event Log entries, push notifications and the weekly digest. |
| `lib\Trends.ps1` | `disk-space.csv` and `trends.csv` (measurements over time), their warnings and the `History.html` charts. |
| `lib\Tray.ps1`, `tray.cmd` | The tray icon, and the desktop and sign-in shortcuts. |
| `lib\Presence.ps1` | Whether someone is using the PC, waiting for that, and the morning summary. |
| `lib\Session.ps1` | Admin rights, settings, lock, keep-awake, pre-run checks, scheduling, restarts, notifications. |
| `lib\KnownTools.ps1` | Tools the script can suggest steps for when they show up on the PC. |
| `lib\Discovery.ps1` | Finds those tools, drafts step files, tracks which were already reported. |
| `suggested-steps\` | Created when something new is found: ready-made step files + `README.md`. |
| `tests\` | Pester tests (`*.Tests.ps1`) and `Invoke-Tests.ps1` to run them. |
| `PSScriptAnalyzerSettings.psd1` | Lint rules. |
| `.github\workflows\checks.yml` | Runs the tests and PSScriptAnalyzer on every push. |
| `update-logs\` | `<step>\<month>\<day>.log`, `Full run\` transcripts, `Summary\`, reports, history. |

## Suggested steps for new tools

At the end of every run the script looks for tools listed in `lib\KnownTools.ps1` (rustup, pipx,
Scoop, Go/Cargo tools, Poetry, WSL Linux distributions, Office, Dell/Lenovo/HP driver and BIOS
updaters, ...) that are installed but have no step. For each one it writes a ready-to-use step file
to `suggested-steps\`, lists them in the summary, and the notification mentions the ones you
haven't been told about before.

- To accept one: check the file and move it into `steps\`.
- To silence one: add its name to `IgnoredSuggestions` in `settings.psd1`.
- To teach it a new tool: add an entry to `lib\KnownTools.ps1`.
- `.\update.cmd -List` also shows current suggestions.

New Pythons need nothing: the pip step finds every installed Python by itself.

## Adding a step

Create a file in `steps\`; its number decides when it runs. It returns a hashtable:

```powershell
# steps\145-rustup.ps1 - updates the Rust toolchain.
@{
    Name     = 'Rust'                  # shown in the summary; matched by -Only / -Skip
    Requires = 'rustup'                # optional: left out when this command doesn't exist
    When     = { $Settings.SomeFlag }  # optional: left out when this returns false
    Timeout  = 30                      # optional: minutes (default StepTimeoutMinutes)
    Run      = {
        rustup update
        Set-StepNote 'toolchains updated'   # optional: short note for the summary
    }
    Check    = {                       # optional: for update.cmd -Check; must change nothing
        rustup check
        Set-StepNote 'see the log'
    }
}
```

Rules for `Run` and `Check`:

- They run in their own runspace, so they only see `$Settings`, `$Results` (earlier steps'
  results), `$LogRoot` (the `update-logs` folder), the functions in `lib\StepHelpers.ps1`, and any
  `Variables = @{ Name = value }` you pass. Variables from the rest of the step file are **not**
  visible inside them.
- The step fails if it throws or if the last program it ran exits with a non-zero code. Set
  `$global:LASTEXITCODE = 0` after a program whose failure you've handled.
- Any line containing `warning`/`warn` (or `Write-Warning`) marks the step "OK (warnings)", and so
  does an error in the step's own script that doesn't stop it (a bad command, a cmdlet that
  failed). Add `-ErrorAction SilentlyContinue` where a failure is expected. A program writing to
  stderr doesn't count.
- A file can return several hashtables to create several steps (see `steps\120-pip.ps1`).
- For something that should only run every few days, use `Get-StepLastDone` / `Save-StepDone`
  (see `steps\820-system-file-check.ps1`).
- A `Check` should end with a note containing "available" when there is something to update; the
  `-Check` notification lists those.

## Tests

The tests need Pester 5 or newer (Windows comes with Pester 3). Install it once:

```powershell
Install-Module Pester -Scope CurrentUser -Force -SkipPublisherCheck
```

Then, after changing anything:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests\Invoke-Tests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests\Invoke-Tests.ps1 -Filter '*winget*'
Invoke-ScriptAnalyzer -Path . -Recurse -Settings .\PSScriptAnalyzerSettings.psd1
```

`tests\Steps.Tests.ps1` runs the steps against fake program output (see the comment at its top),
so nothing on the PC is updated; add a test there when you add or change a step.

To add a setting: add its default to `Get-DefaultSettings` in `lib\Session.ps1` and document it in
`settings.psd1` (a test checks both).
