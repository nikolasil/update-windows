# Update Windows

Keeps a Windows 10 or 11 PC up to date with one click: Windows itself, your apps (winget, Microsoft Store,
Chocolatey), browsers and developer tools. Then it checks the PC's health, cleans up old temporary files and writes a
report of what changed. Free, open source, no account.

![The main window: PC health, what needs a look and the free space](docs/home.png)

- **Is it safe?** Nothing runs until you say so. A run makes a restore point first when Windows allows one (at most one
  a day), and doesn't restart the PC unless you set it to. An app can close while it's updated. Cleanup deletes old
  temporary files, downloads and caches for good, and old Recycle Bin items if you choose that. Many app updates can be
  undone under **Fix and go back**.
- **What goes online?** It gets updates from the makers' own services, looks for new versions of itself on GitHub, and
  checks the connection. Nothing about you or the PC is collected. Notifications go to your phone only if you
  give an address for them.
- **How do I remove it?** Windows' Settings > Apps > Update Windows.

![A run: each step, and how it went](docs/run.png)

![The settings, a page of the main window](docs/settings.png)

- [Getting started](#getting-started)
- [What a run does](#what-a-run-does): [updates](#updates), [checks](#checks), [cleanup](#cleanup)
- [The menu](#the-menu) and [the tray icon](#the-tray-icon)
- [Settings](#settings)
- [Scheduled runs](#scheduled-runs)
- [Before and during a run](#before-and-during-a-run)
- [Reports and alerts](#reports-and-alerts)
- [Using the code instead](#using-the-code-instead), [command line](#command-line)
- [Versions](#versions)
- [Layout](#layout), [extra steps](#extra-steps), [adding a step](#adding-a-step), [tests](#tests)

## Getting started

1. **[Download the newest version](https://github.com/nikolasil/update-windows/releases/latest)**: under *Assets*,
   the file that starts with `UpdateWindows-Setup`.
2. Open it. It's free and not signed, so Windows doesn't know its publisher and may say "Windows protected your PC":
   choose *More info*, then *Run anyway*. Only do that for a file from the page above.
3. Open **Update Windows** from the Start menu. It says what a run does and asks what you want; nothing runs by itself
   until you say so.

Each run looks for a newer version and installs it when the run is over. To look yourself: **This tool > Check for a new
version**, or download the newest installer and open it (see [Versions](#versions)). Settings and reports stay; they are in
`%LOCALAPPDATA%\Update Windows`. Windows' Settings > Apps removes the program.

The window opens without admin rights. What needs them, runs above all, has a small shield, and Windows asks then; the window may
open again at the same place for it. (The first time it asks right away: your choices there can set up the schedule.)

Windows 10 (1809) or later. The account that approves the admin question must be your own: with another
administrator's account, the settings and reports are in that account's folder.

Logs, reports and history are in `%LOCALAPPDATA%\Update Windows\update-logs` (in a copy of the code: `update-logs\` in its
folder). Below, `update-logs\` means that folder.

## What a run does

First it checks GitHub for a newer version of itself (`SelfUpdate`: `'pull'`, `'tell'` or `'never'`;
see [Versions](#versions)). Before changing anything it makes a restore point, saves lists of what is installed, and
backs up the drivers. Then come the updates, the checks and the cleanup, in file-name order
(`steps\`). Steps that need something missing (Docker, Flutter, ...) are left out by themselves.

### Updates

| Step | What it updates |
|---|---|
| Restore point | Makes one first, with the space System Restore may use capped (`RestorePointMaxGB`; a PC that allows more than the default keeps that). Warns when Windows threw them all away for lack of space. |
| PowerShell modules | Modules from the PowerShell Gallery. |
| Driver backup | Not an update: backs up the third-party drivers when they changed (see [Reports and alerts](#reports-and-alerts)). |
| Windows Update | What Windows Update installs by itself, drivers included (`WindowsUpdateSkipDrivers`, `WindowsUpdateSkipKBs`). Optional and preview updates are left to you. Never restarts by itself. |
| Defender definitions | Microsoft Defender's virus definitions. |
| winget apps | Every app winget knows, one at a time, so one that fails doesn't stop the rest; each app's result is in the log and the report. Retries ones blocked by another installation. With `CheckInstallerSigners` it first checks who signed each new installer and skips one signed by someone else than last time, with a warning, until a run on a later day finds the same signer again. When most of its 3 hours are gone, it starts no new app: the next run does the rest. A download that doesn't match winget's checksum, or an app installed only for you, is a warning with what to do, not a failed step. An app that fails `WingetFailStreak` runs in a row gets a warning saying what to do (reinstall it, or leave it out with `WingetExclude`). |
| Microsoft Store apps | Asks the Store to update, and updates what it can through winget's `msstore` source right away. Names the apps only the Store itself can update (winget says the update doesn't apply here), with a link to the Store's updates page, and the ordinary programs it only lists, which update from their own menu. |
| Chocolatey packages | All Chocolatey packages. |
| WSL | The Windows Subsystem for Linux itself. When Microsoft's update server turns the update down (403 and other HTTP errors), it tries again once, then warns instead of failing. |
| Node.js | Moves to the current LTS release when on an older major version. |
| npm global packages | Global packages, then npm itself (only to a version that supports the installed Node.js). |
| VS Code extensions | All extensions. |
| pip | One step per installed Python: pip itself, and all its packages with `UpgradeAllPipPackages`. |
| .NET tools, GitHub CLI extensions, Flutter | Each, when installed. |
| Docker cleanup | Dangling images and unused build cache. Stopped containers and networks stay, unless `DockerPruneAll` is on. |
| Browsers | Checks Chrome, Edge and Firefox are current; with `UpdateBrowsers` starts Chrome's and Edge's own updaters when one is behind. |

`KeepPackages` keeps packages on the version they have, whatever installed them: winget IDs, npm,
pip, Chocolatey and PowerShell Gallery package names, and VS Code extension IDs (VS Code can only
update all its extensions, so the kept ones are put back afterwards).

### Checks

The checks only look, except System file check (it repairs Windows' own files) and Old driver versions (it removes them if
you turn that on). They warn (the step turns yellow) when something needs a look. Most can
be turned off with the setting named.

Steps that don't get in each other's way run side by side, `StepsAtOnce` at a time (0: automatic, half of what the processor
can do at once, 2 to 8; 1: one after another). Nothing is installed before the restore point, the driver backup and the list of
apps are done, and two installers never run at once. Each step's output is shown in one piece when it ends.

| Step | What it looks at | Setting |
|---|---|---|
| Security status | Antivirus, tamper protection, firewall, UAC, the Guest account, SMBv1, BitLocker, new administrators, unsigned drivers. With Secure Boot off, whether and how it can be turned on (BIOS key for your board). | |
| Certificates and passwords | Your certificates about to expire (unless renewed), and your Windows password's expiry. | `CertificateWarnDays` |
| Defender scan | A quick scan, and what it found. Skipped when another antivirus is in charge. | `DefenderScanEveryDays` |
| Disk and battery health | Drive health, wear, temperature and read errors; battery capacity. A drive wearing 5% in 30 days, or a battery losing 5% in 90, gets a warning. | |
| Temperatures | The board's temperatures (when it reports them), the drives', and whether heat made the firmware slow the processor down. | `CheckTemperatures` |
| Graphics driver and BIOS | Whether the graphics driver, the BIOS or the motherboard's drivers (chipset, wired and Wi-Fi network, sound) are old, with the board maker's download page. It can't tell the newest version (makers' sites can't be read reliably), so it goes by age. An old BIOS comes with how to update it with the board's own tool (Q-Flash, EZ Flash, M-Flash, Instant Flash) and what to note down first. | `GraphicsDriverMaxAgeDays`, `BiosMaxAgeDays`, `BoardDriverMaxAgeDays` |
| Old driver versions | Old driver versions left in Windows' driver store (all but the newest two of each), with their size; removes them with `RemoveOldDrivers`. | `RemoveOldDrivers` |
| System file check | A quick DISM check first; DISM repairs Windows' files only when that finds damage (or when SFC can't fix something), then SFC. | `SystemFileCheckEveryDays` |
| Windows status | Days since the last restart, blue screens, unexpected shutdowns, app crashes (which app, the failing part, the error in plain words, whether it was updated since, and the usual fix), startup time, activation, support end date, what a restart is waiting for, Windows updates that keep failing. | |
| Optional updates | Updates and drivers Windows Update has waiting. | `ListOptionalUpdates` |
| Sleep and wake | What woke the PC (and how often at night), wake timers, devices that can wake it, what keeps it awake. | `CheckSleepWake` |
| Network | Wired link speed, Wi-Fi signal and drops, pings to the router and the internet. | `CheckNetwork` |
| Startup apps | What starts with Windows; warns about anything new or changed. | |
| Scheduled tasks and services | New scheduled tasks (outside Windows' own) and services. | `CheckTasksAndServices` |
| Hosts file and DNS | Changes to the hosts file, the proxy, or the DNS servers (only unknown public ones warn). | `CheckHostsAndDns` |
| Backups | Whether OneDrive folder backup, File History or a recent system image covers your files. | `BackupMaxAgeDays` |
| Windows features | Optional features that are on but most PCs don't need, with the command to turn each off. | `CheckWindowsFeatures` |
| Disk space report | Folders that grew (`TrackFolderGrowth`); when C: is low, its biggest folders and the big games that would fit on another drive. The drives, and each drive's top folders, are measured at the same time. | `LargeFolderReportBelowGB` |
| Downloads folder | Installers of apps installed now, and big files untouched for a while. | `DownloadsOldDays` |
| Unused apps | Apps not opened in `UnusedAppDays` days, biggest first. | `UnusedAppsIgnore` |
| Leftovers of uninstalled apps | Big folders uninstalled apps left in AppData, ProgramData and Program Files. | `LeftoversMinMB` |
| Duplicate files | Big files stored more than once (program and game folders left out). | `DuplicateFilesEveryDays` |
| Browser extensions | Chrome, Edge, Brave and Firefox extensions; warns about new ones. | `CheckBrowserExtensions` |
| Store apps, second look | The Store apps left waiting for the Store: asks the Store to look again near the end of the run, says which caught up, and warns about one that has waited too long. | `StoreWaitWarnDays` |

### Cleanup

**Disk cleanup** frees space: old temp files, the Windows Update and Delivery Optimization download
caches, old crash dumps and error reports, Recycle Bin items older than `RecycleBinAgeDays`,
package manager caches, and old Windows components. The settings window's Cleanup section has a
**Clean up now** button with how much space each item takes. Each cleanup keeps a list of what it
removed (every file, Recycle Bin item and cache, with sizes) in `update-logs\Cleanup records\`;
the menu's **What cleanup removed** (on Clean up) opens the last one.

## The menu

**Update Windows** in the Start menu (`menu.cmd` in a copy of the code) opens the main window: its pages at the left, and a box to find a task by its words. The tools and the settings open in it as pages too, with the way back at the top. Runs
open in a window of their own that shows each step, and what it prints under **Show details**. You can
close it: the run goes on, and **Show the run** opens it again. No terminal shows; only `update.cmd` with
options runs in one, because it was typed there.

**Home** (also **Open Update Windows** in the tray icon's panel) says in words how the PC is: how the last run went, the
health score with a bar for each area, what it looks at and what took points off, the checks that need
a look with what their log says to do (click one for the log), the free space on each drive and the next scheduled run, with buttons to update
everything or check what would update. While a run is going on it shows which step it's on, with a
button to stop it.

**Update**
- Update everything, check what would update, run only the ticked steps (or all but them), stop
  the run going on (the step running now stops, the rest are skipped). Each step says in a few words
  what it does (`$StepHelp` in `lib\WindowData.ps1`); point at one for when it last ran and how it went.
- **Pick apps to update**: the apps that have an update, with the version you have and the new one; tick some to update only
  those. (Apps from winget; the ones in `WingetExclude` and `KeepPackages` aren't listed.)
- **Extra steps**, **Programs to update yourself** and **Steps of your own**: see [Extra steps](#extra-steps).

**Clean up**
- **Clean up now**, with the space the cleanup items take up. It says what it deletes and asks first. It also works when the
  disk is too full for a whole run.
- **Unused apps**: tick apps to uninstall them (each one's own uninstaller opens, after asking) or
  to leave them out of the list from now on.
- **Duplicate files**: the copies the last search found, each file's copies together; tick
  the ones you don't need (one of each always stays) to send them to the Recycle Bin. Copies have the same size and the
  same content at the start, middle and end; the rest isn't compared.
- **Biggest files**: a drive's 200 biggest files, with a button to show one in File Explorer. It
  deletes nothing.
- **Old driver versions**: the ones Windows kept after installing newer ones: tick the ones to remove (not
  undoable). The two newest of each driver aren't listed and stay.
- **What starts with Windows**: a switch for each startup app, like Task Manager (from the next
  sign-in). A scheduled task switched off doesn't run at its other times either.
- **Tips, suggestions and ads**: a switch for each kind that Windows shows by itself (Start, search, the lock screen, Settings,
  notifications, File Explorer...), only for you. They are Windows' own switches, in one place. A big Windows update may switch some on again.

**Reports**
- The last report, the history, this month's summary, **All reports** (every run's report, the months,
  the history and the last comparison, to open any of them), comparing two runs side by side, each step's logs by day (with a
  filter box, and buttons to run a step again or to open the place in Windows that fixes it).
- **Support bundle**: one zip (`update-logs\Support\support-<date>_<time>.zip`) to send to
  someone helping with a problem: the last run's report, transcript and summary, the logs of the
  steps that failed or warned, `history.csv`, and `system.txt` (Windows version, PC, and the
  settings that differ from the defaults). Never `settings.local.psd1` or private values such as
  `PushNotifyUrl`; a log line that holds one has it blanked, and so have the names of your
  user and the PC and what follows `token=` and the like. Names of apps and files stay: look through it first. The newest five bundles are kept.
- Clearing all runs and the history (to the Recycle Bin; the driver backups and `state` stay).

**Fix and go back**
- **Go back to an older version**: pick a winget, npm, pip, VS Code, Chocolatey or PowerShell module
  update from a run to put the version from before back, and optionally keep it there
  (`KeepPackages`).
- The restore points (with a button to make one now), and how much space the driver backups take.
- **Install apps from a run's lists**: installs what was installed at a run (winget, Chocolatey,
  npm, pip, VS Code, PowerShell modules; the newest versions or the same ones), for a new PC or to
  get back what went missing.
- **Repair**, each after asking:
  - **Windows Update**: throws away what it had downloaded and its list of updates, for when it stays stuck. Windows makes both
    again; the update history in Windows' Settings starts empty.
  - **Microsoft Store**: sets it up again and empties its cache (`wsreset`).
  - **Printing**: throws away what is waiting to be printed and starts the print spooler again.
  - **Gaming Services**: reinstalls it from the Store, the usual fix when it keeps crashing.

**This tool**
- Settings, the scheduled runs, the desktop shortcut, the tray icon.
- **Check this setup** (`update.cmd -Doctor`): quick checks of what runs need - winget and its
  sources, the internet, the schedule and how its last run ended, the settings files, free space,
  the logs folder, a pending restart - with what to do about each one that isn't OK.

The menu, its windows, its messages and the tray icon's panel follow Windows' dark theme (Settings >
Personalization > Colors > app mode).

Before the menu removes drivers, uninstalls an app, goes back to an older version or repairs Gaming
Services, it makes a restore point (`RestorePointBeforeChanges`; Windows makes at most one a day,
so it may be today's run's).

## The tray icon

**Tray icon at sign-in**, on the This tool page (or `tray.cmd`, only for now), puts a mark by the
clock for how the last run went: a green circle with a tick (all OK), a yellow triangle (warnings), a
red square with a cross (a step failed), a blue arrow going round (a run is going on) or a grey ring
(no runs yet). Point at it for the health score and the last run, or the step a run is on.

Click it, left or right, for a small panel; click it again, click elsewhere or press Esc to close it.
A double-click opens the last report. The panel has:

- How the PC is: the health score, the last run and the next one.
- **Update everything** and **Check what would update**, or while a run is going on, how far it is and
  a button to stop it (it asks first).
- The menu's Home, the last report, the history, all reports and the settings.
- **Tools**: the biggest files, duplicate files, unused apps, what starts with Windows, old driver
  versions, step logs and restore points. Each opens in the main window; one that is open already is used.
- **Close the tray icon**. Scheduled runs go on without it.

It runs without admin rights; what needs them asks for them. The arrow keys, Tab and Enter work in it.

The icon is `Update Windows.exe` itself, without PowerShell, so it needs little memory: about 26 MB, and more once the
panel was opened. A copy without that program (one made with git) builds it when the icon first starts, with the
compiler that comes with Windows, and again when its files changed.

## Settings

**Settings** (or `settings.cmd`) opens every setting, in sections at the left, each with what it does, what its
value means and what 0 or off does. Type in
**Find a setting** to show only the settings with those words, from every section. **Save** writes
what you changed to `settings.local.psd1` (this PC only, not committed); `settings.psd1` keeps the
defaults, and a setting that differs has a link that resets it. **Restore all defaults** does that
for every setting. **Export...** saves the settings that differ from the defaults to a file, and
**Import...** loads such a file (from this or another PC) into the window. When the schedule
changed, it offers to apply it.

Editing by hand works too, in `settings.local.psd1` (installed: in `%LOCALAPPDATA%\Update Windows`). `settings.psd1` has a
comment on each setting, but don't edit that one: updates replace it.

```powershell
@{ PushNotifyUrl = 'https://ntfy.sh/<a long random topic name>' }
```

Each run checks both files. A misspelled name (`ScheduelTime`) is reported with the right one, and a
value that doesn't fit (`MinFreeSpaceGB = 'ten'`) is reported and the earlier one used instead.

## Scheduled runs

**Scheduled runs**, on the This tool page (or `enable-schedule.cmd`), adds a Task Scheduler task (`Update Windows (update-windows)`) that runs
`update.ps1 -Unattended` as administrator on `ScheduleDays` at `ScheduleTime`. It runs while you're
signed in, wakes the PC from sleep, and doesn't start on battery (one going on isn't cut off when you unplug the charger); if the
PC was off, it runs as soon as possible afterwards. After changing the days or the time, say yes when Save offers to apply them
(or run `enable-schedule.cmd` again). Use the installed program for scheduled runs, not a copy made with git: any
program of yours can change such a copy, and the runs start it as administrator.

- **Waits while you use the PC** (`WaitWhileInUse`): keyboard or mouse used in the last 10 minutes,
  a full-screen app or game, or the microphone or camera in use. It starts anyway after `WaitWhileInUseMinutes`.
- **Morning summary** (`MorningSummary`): when nobody was there as a scheduled run finished, its
  results show again the next time you use the PC.
- **Quiet hours** (`QuietHours`, `'22:00-07:00'`): a scheduled run shows no notification and sends
  none to your phone in those hours; its results are shown when you use the PC after them (unless
  `MorningSummary` is `'never'`). The weekly summary's push notification is still sent.
- **Restarting** (`RestartWhenNeeded`): `'never'` (the default: it only says so), `'ask'` (asks at the end of a run you started; scheduled runs only say so), or
  `'auto'` (after `RestartDelayMinutes`; `shutdown /a` cancels).

## Before and during a run

A run is cancelled when there is no internet connection, `C:` is short of space (it then lists the
biggest folders), a laptop's battery is low (or it isn't plugged in, with `RequireACPower`), or the
connection is metered (unless `AllowMeteredConnection`). It warns, and carries on, when a restart
is pending (or cancels, with `CancelIfRestartPending`), the Windows Update service is disabled, or
another installation is running. On battery, the heavy checks (Defender scan, duplicate files,
system file check) wait for a run on the charger (`LightRunOnBattery`).

Each step has a time limit (`StepTimeoutMinutes`, or `StepTimeouts` per step). A step that fails
with what looks like a network problem is tried once more (`RetryOnNetworkError`), unless it failed
the same way in each of its last 3 runs: then it gets no second try, and the summary and the report
say so, with the line of its output that most likely says why.

## Reports and alerts

- **Health score** (0-100): security 30, drives 20, crashes 15, backups 15 and free space on `C:`
  20 (all of them from 20% or 100 GB free). A check that passed gives its share, one with warnings half; what wasn't checked is left out.
  It's in the summary, the report, the tray icon's tooltip and the dashboard, and charted in the
  history.
- **This run's report** (`update-logs\Report\<month>\<date>_<time>.html`): warnings, the health
  score, whether a restart is needed and why, steps that got worse or better since the last run, each step's result
  and minutes against the usual (slow ones stand out), every app and package updated, added or
  removed, each once (with a link to its release notes, and a **Go back** link and the command that puts the old version back), each step's output, measurements, free
  space and folders that grew, steps that didn't run and why.
- **History** (`update-logs\History.html`, `update.cmd -History`): the last run, a search box
  (which runs mention an app or a step: `chrome`, `winget failed`), steps that keep
  coming back, charts (health score, free space, run length, where each run's time went by step, apps updated, crashes, startup time, drive wear and
  temperature, battery, board temperature, ping, Wi-Fi signal), each step's record, and every run
  by month.
- **Monthly summary** (`update-logs\Monthly\<month>.html`, linked from the history, and **This month** on the menu's Reports page): the month's
  runs, steps that warned or failed, every app updated (first and last version), added or removed,
  free space at the first and last run, crashes, and drive wear.
- **Weekly digest** (`WeeklyDigest`): a notification summing up the past week.
- **Health drop** (`HealthDropAlert`): a notification (and a push notification) when the health
  score falls 10 points or more since the last run, with what took the points; the report warns too.
- **Push notifications** (`PushNotifyUrl`): ntfy, Discord, Slack or Telegram; by default only when
  a step fails or the run is cancelled (`PushNotifyWhen`).
- **Windows Event Log**: Application log, source `UpdateWindows` (1000 OK, 1001 warnings, 1002 a
  step failed, 1003 cancelled).
- **Data**: `disk-space.csv` (free space per drive; warns about a drop of `DiskDropWarnGB` or a
  drive heading below `MinFreeSpaceGB` within `DiskForecastDays`), `trends.csv` (the other
  measurements), `history.csv` (every step of every run), and `state\` (what the checks saw last
  time, to point out what's new).
- **Old logs**: kept for `LogRetentionMonths`; months longer ago than `CompressLogsAfterMonths` are
  zipped (`<step>\<month>.zip`, about a tenth of the space).
- **App lists** (`update-logs\App lists\<month>\<date>_<time>\before|after\`): winget, Chocolatey,
  npm, pip, VS Code, PowerShell module, Store app and installed-program lists, saved side by side.
- **Go back links**: a run sets up `update-windows:` links for your user (in
  `HKCU\Software\Classes\update-windows`), so a report's **Go back** opens the main window at "Go back
  to an older version" with that run and app picked. Your browser asks before opening one, and
  nothing changes until you press Go back there. A link can't do anything else.
- **Driver backups** (`update-logs\Driver backups\<date>\`): at most `DriverBackupsToKeep` of them
  and `DriverBackupsMaxGB` in all, zipped (`DriverBackupsCompress`), optionally without the graphics
  driver (`DriverBackupsSkipGraphics`). To put them back, unzip `drivers.zip` there, then:
  `pnputil /add-driver "update-logs\Driver backups\<date>\*.inf" /subdirs /install`.

## Using the code instead

Clone the repository and double-click one of these. Its settings and reports then stay in
that folder.

| Double-click | What it does |
|---|---|
| `update.cmd` | Update everything now. Asks for admin rights once, shows each step in a window, and a notification at the end (click it for the report). |
| `menu.cmd` | A window with everything: runs, reports, cleanup tools, settings. |
| `settings.cmd` | Change the settings in a window. |
| `enable-schedule.cmd` / `disable-schedule.cmd` | Switch the scheduled runs on or off (Sunday 03:00 by default). |
| `tray.cmd` | A mark by the clock: how the last run went, or that one is going on. Click it for a small panel. |
| `uninstall.cmd` | Removes what it set up on this PC: the scheduled runs, the shortcuts, the tray icon, the reports' Go back links and the Event Log source. Lists them and asks first; then offers to move `update-logs\` to the Recycle Bin. Delete the folder afterwards. Also in the menu (This tool). |

## Command line

```powershell
.\update.cmd -List                    # the steps and whether each would run
.\update.cmd -Check                   # what would be updated, installing nothing
.\update.cmd -Only winget,pip         # only steps whose names contain these words
.\update.cmd -Skip docker,"Disk cleanup"
.\update.cmd -Apps Mozilla.Firefox   # only these apps (winget's ids), and no other step
.\update.cmd -History                 # the history of past runs
.\update.cmd -Menu                    # the menu (menu.cmd)
.\update.cmd -Settings                # the settings window (settings.cmd)
.\update.cmd -Window Biggest          # the main window with one of its tools open
.\update.cmd -Window Run -Only winget # a run in its window instead of here
.\update.cmd -Schedule                # run on a schedule (enable-schedule.cmd)
.\update.cmd -Unschedule              # stop the scheduled runs (disable-schedule.cmd)
.\update.cmd -Uninstall               # remove what it set up on this PC (uninstall.cmd)
.\update.cmd -Unattended              # never wait for Enter
.\update.cmd -Doctor                  # check winget, the internet, the schedule, settings and space
```

## Versions

`VERSION` holds the version, and [CHANGELOG.md](CHANGELOG.md) what changed in each. The This tool page, the reports
and `-Doctor` show it.

- **An installed copy** looks for a newer release at each run, downloads its installer to its own folder in Program
  Files, compares it with the checksum GitHub lists, and installs it when the run is over. A tray icon that is
  running starts again as the new version right away, and Home says that it's new. When installing fails, the version
  before is put back, and Home says so (`update-logs\installer.log` has the details).
- **A git clone** is pulled instead, when none of its files were changed; it's used from the next run.

To take a release back, delete it on GitHub but keep its tag, and raise `VERSION` for the next one: otherwise the next
change would publish it again.

To release one: raise `VERSION` and describe it in `CHANGELOG.md` in a pull request. When that is merged, GitHub runs
the tests, builds the installer, installs and uninstalls it on a test machine, and publishes the release. Pull
requests build and test the installer too, but never publish. `installer\Build.ps1` builds it here (it needs Inno
Setup 6.7).

## Layout

| Path | What it is |
|---|---|
| `update.cmd`, `menu.cmd`, `settings.cmd`, `tray.cmd`, `enable-schedule.cmd`, `disable-schedule.cmd`, `uninstall.cmd` | Double-click launchers. |
| `update.ps1` | Entry point: admin check, settings, lock, checks, app lists, the steps, summary. |
| `settings.psd1` | The settings, with a comment on each. Defaults are in `Get-DefaultSettings` in `lib\Session.ps1`. |
| `steps\` | One file per step, run in file-name order: updates up to `799`, checks `800`-`899`, cleanup `900`. |
| `lib\Runner.ps1` | Loads step files and runs each step (time limit, log, result). |
| `lib\Plan.ps1` | Which steps wait for which, and how many run at a time. |
| `lib\StepHost.ps1`, `launcher\StepRunner.cs` | The PowerShells that steps run in, and what starts, follows and stops them. |
| `lib\StepHelpers.ps1`, `lib\helpers\` | Functions the steps use (`Set-StepNote`, `Test-Tool`, ...); the ones for one step or the menu are in `lib\helpers\` by topic (the tool itself, apps, browsers, cleanup, drivers, files, system). |
| `lib\Session.ps1` | Admin rights, settings, lock, keep-awake, checks before the run, scheduling, restarts, notifications. |
| `lib\Settings.ps1` | Checking and saving settings. |
| `launcher\` | `Update Windows.exe` (C#), everything you see: the main window and its pages (`Shell*.cs`, `Menu*.cs`, `Home*.cs`, `Pages*.cs`, `Settings*.cs`), a run's window (`Run*.cs`), the icon by the clock (`Tray.cs`, `Panel.cs`) and the morning summary. How to make a page is at the top of `Page.cs` and `Ui.cs`. `installer\Build-Launcher.ps1` builds it; a git copy builds it by itself when needed, with the compiler that Windows has. |
| `launcher\AsAdmin.cs` | Asking Windows for admin rights, only for what needs them. |
| `lib\Engine.ps1`, `launcher\Engine.cs` | How the program calls PowerShell: in itself, loaded only when a page needs it. |
| `lib\WindowData.ps1` | What the windows list, look up and change. |
| `lib\Colors.csv`, `lib\Styles.xaml` | The windows' look. |
| `lib\Tray.ps1` | Starting the tray icon, and the desktop and sign-in shortcuts. |
| `VERSION`, `CHANGELOG.md`, `installer\` | The version, what changed, and the installer: its script, building, testing and publishing it. |
| `lib\Logging.ps1` | Log files and the end-of-run summary. |
| `lib\Report.ps1`, `lib\report\` | Run history and the run report; in `lib\report\`: what changed and release notes, `History.html` and comparing runs, the support bundle, the monthly summary. |
| `lib\Trends.ps1` | `disk-space.csv` and `trends.csv`, their warnings and the charts. |
| `lib\Alerts.ps1` | Event Log entries, push notifications and the weekly digest. |
| `lib\Presence.ps1` | Whether someone is using the PC, and the morning summary. |
| `lib\KnownTools.ps1`, `lib\Discovery.ps1` | The extra steps; putting all the steps of a run together. |
| `my-steps\` | Steps of your own. Made by the menu's **Steps of your own**. |
| `tests\` | Pester tests and `Invoke-Tests.ps1`. |
| `PSScriptAnalyzerSettings.psd1`, `.github\workflows\checks.yml` | Lint rules; the tests and the linter for every pull request (after a merge only if the files differ from the tested ones), and the releases. |
| `update-logs\` | `<step>\<month>\<day>.log`, `Full run\` transcripts, reports, history, data. |

## Extra steps

Not every PC has the same programs. Runs update what winget, the Microsoft Store and Chocolatey know, whatever is
installed, and pass over steps for tools that aren't there. For the rest, the menu has on its **Update** page:

- **Extra steps**: steps for tools found on this PC (rustup, pipx, Scoop, Go and Cargo tools, Poetry, WSL Linux
  systems, Office, Dell, Lenovo and HP drivers, ...), each with a switch. They are off until you switch them on
  (`ExtraSteps`). When a run finds a tool that has one, the report and the notification say so (`SuggestNewSteps`,
  `IgnoredSuggestions`).
- **Programs to update yourself**: programs that winget, the Store and Chocolatey don't know, with a link to the
  maker's page when the program names one. Games, drivers and Microsoft's own programs are left out.
- **Steps of your own**: opens the folder `my-steps`, with how to write one (see below). Updates of this tool replace
  `steps\` but never touch that folder, and uninstalling leaves it there too. In an installed copy only an
  administrator can change it, because steps run as administrator. Copy files in, don't move them: a moved file keeps
  its old rights, so any program could still change it, and it's left out.

To add an extra step for everyone, add an entry to `lib\KnownTools.ps1` in a pull request, or
[ask for one](https://github.com/nikolasil/update-windows/issues).

New Pythons need nothing: the pip step finds every installed Python by itself.

## Adding a step

Create a file in `my-steps\` (or in `steps\`, for a step that everyone gets); its number decides when it runs. It returns a hashtable:

```powershell
# steps\145-rustup.ps1 - updates the Rust toolchain.
@{
    Name     = 'Rust'                  # shown in the summary; matched by -Only / -Skip
    Requires = 'rustup'                # optional: left out when this command doesn't exist
    When     = { $Settings.SomeFlag }  # optional: left out when this returns false
    WhenNot  = 'the tool is not set up' # optional: why it's left out then (default: turned off in settings)
    Timeout  = 30                      # optional: minutes (default StepTimeoutMinutes)
    Heavy    = $true                   # optional: waits for a run on the charger (LightRunOnBattery)
    Phase    = 'check'                 # optional: lets it run beside others (see below); without it, it runs alone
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

Without a `Phase` a step runs alone, in its place. `Phase` lets it run beside others: `'prepare'` (before anything changes),
`'update'` (after those), `'check'` (after all updates) or `'last'`. `After` names steps it waits for too, `Locks` what it needs for
itself (`'msi'` for an installer: two steps with the same one never overlap), and `Anytime = $true` is for a check that updates
don't change. `lib\Plan.ps1` has the details. A step gets copies of `$Settings` and `$Results`.

Rules for `Run` and `Check`:

- They run in their own runspace, so they only see `$Settings`, `$Results` (earlier steps'
  results), `$LogRoot` (the `update-logs` folder), the functions in `lib\StepHelpers.ps1`, and any
  `Variables = @{ Name = value }` you pass. Variables from the rest of the step file are **not**
  visible inside them.
- The step fails if it throws or if the last program it ran exits with a non-zero code. Set
  `$global:LASTEXITCODE = 0` after a program whose failure you've handled.
- Any line containing `warning`/`warn` (or `Write-Warning`) marks the step "OK (warnings)", and so
  does an error in the step's own script that doesn't stop it. Add `-ErrorAction SilentlyContinue`
  where a failure is expected. A program writing to stderr doesn't count.
- A file can return several hashtables to create several steps (see `steps\120-pip.ps1`).
- For something that should only run every few days, use `Get-StepLastDone` / `Save-StepDone`
  (see `steps\820-system-file-check.ps1`); to point out what's new since the last run,
  `Get-StepState` / `Save-StepState` (see `steps\835-startup-apps.ps1`).
- A `Check` should end with a note containing "available" when there is something to update.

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

The test files run side by side, each in a PowerShell of its own (about half a minute in all;
`-AtOnce 1` runs them one after another with every test's name).

`tests\Steps.Tests.ps1` runs the steps against fake program output, so nothing on the PC is
updated; add a test there when you add or change a step.

To add a setting: add its default to `Get-DefaultSettings` in `lib\Session.ps1` and document it in
`settings.psd1` (a test checks both).

## License

[MIT](LICENSE): use it, change it and share it freely, and keep the copyright notice.
