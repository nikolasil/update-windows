# Ideas

Things to do next, most important first in each section. Tick one off when it's done.
"(suspected)" means it was read in the code but not tried. How to do each open one:
[PLAN.md](PLAN.md).

## Security

The project folder is on `D:\`, and it inherits **Authenticated Users: Modify** from the drive:
every account on this PC, not only yours, can change the scripts, the settings and
`update-logs\`, and the scheduled run reads all of them as administrator. Most items below come
from that.

- [ ] **Lock the whole folder down, not only the scripts.** The task runs `update.ps1` as
  administrator (`RunLevel Highest`, `lib\Session.ps1`). Anything that can write to the folder can
  get its code run as administrator at the next scheduled run, without a UAC prompt: through
  `lib\`, `steps\` and `update.ps1`, and also through `settings.local.psd1` and `update-logs\`
  (`state\`, `changes.json`, `morning-summary.json`). Fix: when the schedule is turned on, let
  only Administrators write to the folder and give your account Read, and have a scheduled run
  refuse to start if that changed. Or install a copy to `C:\Program Files\` and keep the data
  under `C:\ProgramData\`.
- [ ] **Self-update takes whatever is on `main`.** `steps\005-self-update.ps1` pulls any new
  commit, and the next run is elevated. Pull only commits whose CI checks passed, or only signed
  tags (`git verify-tag`).
- [ ] **Go back commands are built from data in the logs folder.** `lib\report\Changes.ps1:80`
  writes `winget install --id $n --version $v ...` with the name and version unquoted, read from
  the cached `changes.json`. `lib\MenuWindows.ps1:176` runs the text with `-EncodedCommand`,
  elevated. A name such as `x; <anything>` in that file would run as administrator when Go back is
  clicked. Fix: check names and versions against a strict pattern, and start the program with
  separate arguments (`Start-Process winget -ArgumentList ...`) instead of a command line.
- [ ] **The morning summary waits as administrator.** `lib\Presence.ps1:134` starts it from the
  elevated run, and its **Open report** button runs `Start-Process $ReportPath` (`:173`) with a path
  read from `state\morning-summary.json`. Start it without admin rights, or accept only an `.html`
  file under `Report\`.
- [ ] **A changed installer signer is accepted on the next run.** `steps\050-winget.ps1:46` saves
  the new signer even when it skips the update, so a hijacked package is held back for one run
  only. Keep the old signer until you approve the change (in the menu, say).
- [ ] **A `update-windows:` link asks for admin rights before it's checked** (`update.ps1:63`, the
  link is parsed at `:105`). Any web page could raise a UAC prompt again and again. Parse the link
  first and elevate only for a valid one; `Session.ps1:15` also doesn't escape `"` in the values
  it passes on.
- [ ] **Deleting and zipping in `update-logs\` may follow junctions** (suspected). Old logs are
  removed with `Remove-Item -Recurse -Force` (`lib\Logging.ps1:28`), and temp cleanup recurses
  into `%TEMP%` (`steps\900-disk-cleanup.ps1:21`). In Windows PowerShell 5.1 a junction placed
  there could point the elevated run at another folder. Skip anything with the `ReparsePoint`
  attribute. The support bundle's staging folder in `%TEMP%` (`lib\report\SupportBundle.ps1`)
  has the same risk.
- [ ] **Anyone can hold the run lock** (suspected). The mutex `Global\UpdateWindowsScript`
  (`lib\Session.ps1:222`) has default security, so another account could create it first and every
  scheduled run would stop with "already in progress". Create it with an Administrators-only ACL.

## Could lose data or break a setup

- [x] **Docker cleanup deletes stopped containers on every run.** `steps\150-docker.ps1` runs
  `docker system prune -f`, with no setting to turn it off: a database container stopped for the
  night loses its data. Prune only dangling images and build cache by default
  (`docker image prune -f; docker builder prune -f`), and the rest behind a setting.
- [ ] **pip upgrades everything inside Anaconda Pythons.** `lib\StepHelpers.ps1:170` takes every
  Python `py -0p` lists, `ContinuumAnalytics/Anaconda...` too, and the step upgrades all their
  packages, which breaks conda's environments. Take only `-V:3.x` (PythonCore), or skip a Python
  with a `conda-meta` folder.
- [ ] **pip: packages installed with `--user` get a second copy, and the old one still loads**
  (suspected). The step lists them and upgrades without `--user` (`steps\120-pip.ps1:37,43`).
  Upgrade those with `--user`.
- [x] **Removing old drivers leaves nothing to roll back to.** `lib\helpers\Drivers.ps1:51` removes
  every version but the newest, so after a bad graphics driver Device Manager's Roll Back Driver
  has nothing. Keep the newest two of each driver.
- [x] **Temp cleanup goes by the date a file was changed only** (`steps\900-disk-cleanup.ps1:21`).
  Files unzipped into `%TEMP%` keep the archive's old dates and can be deleted right after they
  were put there. Use the newer of the created and changed dates.
- [ ] **Node.js ignores nvm, Volta and fnm.** `steps\090-nodejs.ps1` installs the LTS with winget
  whatever manages Node, so two Nodes fight over PATH. Skip it when `node` isn't from
  `Program Files\nodejs`, and say that global packages with native parts may need reinstalling.
- [x] **Files are rewritten in place.** `settings.local.psd1` (`lib\Settings.ps1:159`),
  `history.csv` (`lib\Report.ps1:24`) and the state files (`lib\helpers\Cleanup.ps1:267`) are
  overwritten directly; a power cut halfway leaves a broken file, and a broken
  `settings.local.psd1` means `KeepPackages` is lost and kept apps get updated. Write to a `.tmp`
  file and move it into place; have `Get-StepState` survive a file it can't read.

## Reliability

- [ ] **Explain winget errors in plain words.** A failure shows as `exit code -1978335188`
  (`0x8A15002C`). Add a table of the common `0x8A15xxxx` codes with what each means and what to
  do, for the summary, the report and push notifications.
- [ ] **Read winget's results as data, not as English text.** `ConvertFrom-WingetTable`
  (`lib\StepHelpers.ps1`) finds the table by its English heading `Name Id Version` and cuts the
  columns by position. With winget in another language there's no such heading, and the step
  quietly says "Nothing to update". A long name or ID winget shortens with "…" gives a wrong ID.
  The `Microsoft.WinGet.Client` module (`Get-WinGetPackage`, `Update-WinGetPackage`) returns
  objects; use it, and fall back to the table only when it's missing.
- [ ] **`--include-unknown` may update the same apps every run.** Apps whose installed version
  winget reports as Unknown always look out of date (`steps\050-winget.ps1:20,55`). Leave them out
  unless a setting says otherwise.
- [ ] **Other checks that need English Windows.** `steps\833-sleep-wake.ps1` compares `powercfg`
  output with English sentences (`There are no active wake timers`, `NONE`), the backup check reads
  `Backup time:` (`lib\helpers\System.ps1:19`), and a step turns yellow on the English word
  `warning`. Find every place that reads a program's text output, use a PowerShell or WMI way
  where one exists, and add tests with output in another language.
- [ ] **Don't kill an installer halfway.** When a step runs out of time, every process it started
  is stopped (`Stop-ChildProcesses` in `lib\Runner.ps1`), even `msiexec` or a Windows Update
  install in the middle of its work, which can leave an app or Windows half updated. For the
  update steps, give the installer running at that moment a few more minutes to finish, then
  stop the step, and say in the report which app it was.
- [x] **A run that was killed leaves no trace.** History, the report and the alerts are written at
  the end only (`update.ps1:327-341`); after a power cut, or the task's 8-hour limit, the tray stays
  green from the run before. Have the next run say "the last run stopped at step X" from the
  leftover `progress.json`.
- [ ] **Warn when the scheduled runs stopped happening.** If the task was turned off, its account's
  password changed, or the PC was off for weeks, nothing says so. Have the tray icon and the
  dashboard turn yellow when the last run is older than, say, twice the schedule's gap, with the
  reason from the task's last result.
- [x] **Chocolatey's "restart needed" turns the step red.** `steps\070-chocolatey.ps1` takes choco's
  exit code as it is; 3010, 1641 and 350 mean it worked and a restart is needed. Treat them as OK
  with a "restart needed" note.
- [x] **VS Code: kept extensions aren't put back when an update fails.**
  `steps\110-vscode-extensions.ps1:14` returns before the code that restores them. Restore first,
  then return the exit code.
- [ ] **PowerShell modules: pre-releases are skipped, and one failure stops the rest.**
  `steps\020-powershell-modules.ps1:14` turns `3.0.0-beta1` into nothing with `-as [version]`, and
  `Update-Module -ErrorAction Stop` ends the loop at the first failure. Old versions also pile up.
- [ ] **Flutter may fail under an elevated run** (suspected). git refuses folders owned by another
  user when elevated; the self-update step passes `safe.directory`, but `steps\160-flutter.ps1` and
  `flutter upgrade` don't.
- [ ] **`-Check` counts things the run would skip.** npm's Check counts an error as "1 available"
  (`steps\100-npm.ps1:70`), and winget's and PowerShell modules' Checks count kept packages. Use
  the same filtering as `Run`. `dotnet tool update --all` needs the .NET 8 SDK (suspected).
- [ ] **Quotes in names.** Escaping in `lib\MenuWindows.ps1:174`, `lib\Menu.ps1:104` and
  `lib\Settings.ps1:134` handles `'` but not `’`, which PowerShell also treats as a quote: a folder
  or app named "Nick’s" breaks them.

## Checks that are wrong or missing

- [ ] **The end of Windows support is wrong for LTSC.** `lib\StepHelpers.ps1:256` gives every
  Windows 10 build 2025-10-14, and `EnterpriseS` (LTSC) matches `^Enterprise` and gets 3 years.
  Windows 10 LTSC 2021 (to 2027-01, IoT to 2032) is told it's unsupported; Windows 11 LTSC 2024
  gets 2027 instead of 2029. PCs with Extended Security Updates are warned too.
- [ ] **Backups: most real ones aren't seen.** `lib\helpers\System.ps1:8-19` knows OneDrive
  (personal), File History by its config file, and a system image. Macrium, Veeam, Backblaze,
  OneDrive for work and Google Drive count as no backup, which costs 15 health points every run,
  while File History to a drive unplugged for months counts as fine. Add a setting for "I use
  another backup", and count File History only when its last backup is recent.
- [ ] **BitLocker suspended, or its recovery key nowhere, doesn't warn**
  (`steps\800-security-status.ps1:52` only notes the status). Warn when a drive is encrypted but
  protection is off (common after a BIOS update), and when there's no recovery password protector.
- [ ] **Secure Boot's 2023 certificates.** Microsoft's 2011 Secure Boot certificates expired in
  June and October 2026; a PC without "Windows UEFI CA 2023" in its firmware can't get new
  boot-manager fixes. Check `Get-SecureBootUEFI db` and
  `HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\Servicing`.
- [ ] **Hardware errors Windows corrected (WHEA).** `steps\830-windows-status.ps1` counts blue
  screens and crashes but not `WHEA-Logger` events, which often come weeks before blue screens from
  bad RAM, overclocking or a failing SSD. Count them since the last run and chart them.
- [ ] **Defender finds between scans aren't reported.** `steps\805-defender-scan.ps1:23` looks only
  at what this scan found, and only when a scan is due. Report every run what was found since the
  last one, and anything still active.
- [ ] **Warnings that fire on normal PCs.** Any slowdown of the processor warns about dust
  (`lib\helpers\System.ps1:337`), though many laptops log it on battery; a wired link under
  1000 Mbps warns every run (`:300`); one lost ping in ten warns (`:316`). Warn only above a rate,
  together with high temperatures, or when it changed since earlier runs.

## Speed and the windows

- [ ] **The menu re-reads all of `history.csv` every 5 seconds** (`lib\Menu.ps1:464`), the tray
  every 20 and the dashboard every 60, plus `Get-ScheduledTask` each time. With six months of runs
  that's thousands of rows on the window's thread. Re-read only when the file or the lock changed.
- [ ] **`History.html` gets slower to build every month.** `lib\report\HistoryPage.ps1:309-335`
  builds it with `$b +=`, which copies the whole array on each add. Use a `List[string]` or
  `StringBuilder`.
- [ ] **Slow work freezes the windows.** The biggest-files scan (`lib\MenuWindows.ps1:543`, "it can
  take a minute"), removing drivers, waiting for an uninstaller, and making a restore point
  (`lib\Menu.ps1:404`) all run on the window's thread: "Not responding", no progress, no Cancel.
  One helper that runs the work in the background (as `Start-CleanupSizes` does) with
  "3 of 12..." would cover them all.
- [ ] **The log viewer reloads the file on every key typed** in the filter box
  (`lib\MenuWindows.ps1:428`). Keep the lines in memory and wait 300 ms after typing stops.
- [ ] **Blurry or cut-off windows at 150% and 200%** (suspected). Nothing makes the windows
  DPI-aware, and sizes are fixed pixels. Call `SetProcessDPIAware`, use `AutoScaleMode = 'Dpi'`,
  and try them at 150% and 200%.
- [ ] **Colour is the only signal** in History.html's step cells and dots, the menu's last-run
  line and the tray dot; and the menu's step tips show only on mouse-over. Add ✓ ! ✗, and show the
  tip for the selected step in a label too.
- [ ] **A notification after every run, even when nothing happened.** Add
  `NotifyWhen = 'problems' | 'changes' | 'always'`, and keep the details in the report, since
  long text is cut off in the notification.

## Tests and CI

- [x] **A test file that fails to load counts as passing.** `tests\Invoke-Tests.ps1` adds up
  `FailedCount` (failed tests) but not Pester's failed containers, so a file with a syntax error
  shows "0 passed, 0 failed" in green and CI passes without its tests. Count failed containers,
  and fail a file with no tests run when no `-Filter` was given.
- [ ] **Disk cleanup deletes files and has no test**, and repeats the rules `Get-CleanupSizes`
  (tested) has. Use one function for "what is old enough to delete" for both measuring and
  deleting, and test the deleting on a temp folder.
- [ ] **No tests for Restore point, PowerShell modules and Defender definitions** in
  `tests\Steps.Tests.ps1`.
- [ ] **A test measures the real PC's temp folders and Recycle Bin.** "measures in the background"
  (`tests\Helpers.Tests.ps1:286`) calls `Start-CleanupSizes`, whose runspace doesn't see the
  mock. Pass the paths in.
- [ ] **A timing test may be flaky** (`tests\Runner.Tests.ps1:171`, "less than 7 seconds" while up
  to 6 test files run at once). Check from start and end times that the steps overlapped.
- [ ] **A test can leave a key in the real registry** (`tests\Settings.Tests.ps1:438-452`; the
  removal isn't in `finally`). Use Pester's `TestRegistry:\`.
- [x] **CI installs the newest Pester and PSScriptAnalyzer every time**, so a new release can fail
  CI with no change here. Pin their versions, cache them, pin the actions by commit SHA, and run
  `push:` on `main` only (pull requests already run). Done, except caching the modules.
- [ ] **Two analyzer rules are off for the whole project**: `PSUseDeclaredVarsMoreThanAssignments`
  (catches misspelled variables) and `PSAvoidUsingEmptyCatchBlock`. Turn them on and suppress them
  only where needed.
- [ ] **Folder size is measured in six places**, some with `-Force` (hidden files counted) and some
  without. Use `Get-FolderBytes` (`lib\helpers\Apps.ps1`) everywhere.
- [ ] **Very long functions**: `Write-HistoryPage`, `Write-RunReport` (about 200 lines each), and
  the settings window's. One function per section of a page would let tests check each section
  instead of regexes over the whole page.

## Upkeep

- [ ] **Get ready for PowerShell 7.** Run the tests under `pwsh` in CI too, to see what would
  break, without changing the target yet.
- [ ] **Test the windows.** `Menu.ps1`, `MenuWindows.ps1` and `Theme.ps1` have almost no tests.
  Move what the windows list and what their buttons do into functions that can be tested, and
  add a test that builds each window without showing it.
- [ ] **Versions and a changelog.** Tag releases and keep `CHANGELOG.md`, so self-update can say
  what the new version brings ("updated to v1.4: ...") and going back to an older one is easy.
- [ ] **A LICENSE**, if the repository is public.
- [ ] **See what the tests miss.** Turn on Pester's code coverage in `tests\Invoke-Tests.ps1`
  and upload the report from CI, to see which functions no test touches.
- [x] **Keep the GitHub Actions current** with a `.github\dependabot.yml` for `github-actions`
  (`actions/checkout`, `actions/upload-artifact`).
- [ ] **Split `lib\MenuWindows.ps1`** (46 KB, every menu window in one file) into one file per
  window, as `lib\helpers\` and `lib\report\` already are.
- [ ] **Make "Store apps, second look" shorter.** It's the slowest step on average in the run
  history (2.2 minutes, the same every run), so it most likely waits a fixed time. It could stop
  waiting as soon as nothing is left waiting for the Store.
- [ ] **Install without git.** A one-line installer, or a release zip that updates itself from
  GitHub Releases.
- [x] A comment in `steps\900-disk-cleanup.ps1:33` says `Get-CleanupPaths` is in
  `lib\StepHelpers.ps1`; it's in `lib\helpers\Cleanup.ps1` now.

## Features

- [x] **Remember a warning until it's dealt with.** When a check warns about the same thing run
  after run, say "still there since 2026-12-03" instead of warning as if it were new.
- [ ] **Weekly digest to the phone too**, through `PushNotifyUrl`, not only as a Windows
  notification.
- [ ] **Hold an app back for a while** (e.g. "don't update Logitech Options+ for 30 days"),
  not only forever with `KeepPackages`.
- [ ] **Firmware updates from Windows Update on their own** (drives, docks, ...), since they carry
  more risk than other updates.
- [ ] **Compare with another PC**: from an exported settings file and app lists, show which
  settings and apps differ.
