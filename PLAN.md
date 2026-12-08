# How to do the open ideas

One plan for each open item in [IDEAS.md](IDEAS.md), under the same headings. Each says what to
change, where, how to test it, and how big it is: **S** an hour or two, **M** half a day to a
day, **L** several days. The suggested order is at the end.

Two items turned out not to need work as written; they are marked **Re-checked**.

## Security

### Lock the whole folder down (L, or S for a first step)
The scripts can't simply be made read-only where they are: this folder is also where you develop
them, so locking it would stop you editing your own code. Plan:

1. **First step (S):** remove the `Authenticated Users: Modify` that `D:\` passes down. At
   `enable-schedule.cmd`, run `icacls <folder> /inheritance:r` and grant only Administrators,
   SYSTEM and your account. That shuts out the other accounts on the PC today (not a program
   running as you).
2. **The real fix (L): run the scheduled task from an installed copy.**
   - `update.cmd -Install` copies the project to `C:\Program Files\update-windows\` (only
     administrators can write there by default) and points the task at that copy. Your checkout
     stays yours to edit; `-Install` again (or self-update, see the next item) refreshes the copy.
   - Data moves to `C:\ProgramData\update-windows\`, with Administrators and SYSTEM full control
     and Users read. Replace every `Join-Path $PSScriptRoot 'update-logs'` with one
     `Get-DataRoot` function. `settings.local.psd1` moves there too; the settings window already
     asks for admin rights to apply a schedule, and does so for saving as well.
   - The few things an unelevated window must write (the "stop the run" request) go to a
     `requests\` folder users may write to; the run only checks whether a file exists there and
     never reads its contents.
   - Before a scheduled run starts, `Test-InstallLocked` reads the ACLs of the program and data
     folders; if anyone but Administrators or SYSTEM can write, the run refuses to start, with a
     notification.
- **Test:** `Test-InstallLocked` against temp folders with different ACLs (Pester can set them
  with `Set-Acl`); the paths functions with a fake data root.
- Do this together with "Install without git" and the self-update item: they change the same code.

### Self-update takes whatever is on `main` (M)
- What protects against what: **CI must pass** stops a broken commit, not someone who gets into
  your GitHub account (they can push code that passes). **Signed tags** stop both, as long as the
  key that checks them isn't in the repository.
- Plan: update only to release tags signed with your SSH key (`git config gpg.format ssh`).
  `steps\005-self-update.ps1` fetches tags, takes the newest `v*` tag newer than `HEAD`, checks it
  with `git -c gpg.ssh.allowedSignersFile=<file> tag -v <tag>`, and only then runs
  `git merge --ff-only <tag>`. The allowed-signers file lives in the admin-only data folder (not the
  repository), written once at install.
- Until there are tags, a weaker interim: before pulling, ask GitHub
  (`GET /repos/nikolasil/update-windows/commits/<sha>/check-runs`, no sign-in needed for a public
  repository) and pull only when the `checks` job succeeded.
- **Test:** `Get-SelfUpdatePlan` already decides pull or tell; give it "tag verified yes/no" and
  test the new branches. Needs "Versions and a changelog" first.

### Go back commands are built from data in the logs folder (S)
- In `lib\report\Changes.ps1`, have the command function return an object:
  `@{ Exe = 'winget'; Args = @('install', '--id', $n, '--version', $v, '--exact', '--force'); Text = '...' }`.
  `Text` is only for showing; `lib\MenuWindows.ps1` runs `& $c.Exe @($c.Args)` instead of an
  `-EncodedCommand` string.
- Before building it, check each name and version against a pattern for its list (winget ID
  `^[\w.+-]+$`, npm `^(@[\w.-]+/)?[\w.-]+$`, pip `^[A-Za-z0-9._-]+$`, versions `^[\w.+-]+$`); anything
  else gets no Go back link.
- **Test:** names with `;`, `"`, `’`, spaces and `$(...)` get no command; normal ones give the right
  arguments.

### The morning summary waits as administrator (S)
- `enable-schedule.cmd` also registers a second task, `Update Windows morning summary`, with
  `-RunLevel Limited` and no trigger. `lib\Presence.ps1:134` starts it with `Start-ScheduledTask`
  instead of `Start-Process`, so the waiter runs without admin rights.
- In the waiter, open the report only if its full path is under `<data>\Report\` and ends in
  `.html`.
- Everywhere an elevated window opens a report, use `Start-Process explorer.exe $path`, so the
  browser isn't elevated either.
- **Test:** the path check (inside, outside, `..\`, `.bat`).

### A changed installer signer is accepted on the next run (S)
- In `steps\050-winget.ps1`, when the signer changed, save it to `installer-signers-pending`
  instead of the baseline, and keep skipping the app every run with the warning.
- The report and the menu get **Accept new signer** for the app (elevated), which moves it to the
  baseline.
- **Test:** two runs with a changed signer: both skip; after accepting, the third updates.

### A `update-windows:` link asks for admin rights before it's checked (S)
- In `update.ps1`, before the elevation at line 63: if `-Link` is given, parse it with
  `ConvertFrom-UpdateLink` (move that function where it's loaded before line 63); if it's not
  valid, exit without a prompt. Also check that the run ID looks like `2026-12-03_190100` and the
  name passes the Go back pattern.
- In `Get-RelaunchArguments` (`lib\Session.ps1:15`), refuse a value containing `"`.
- **Test:** invalid links exit before `Restart-Elevated` (mock it); values with `"` are refused.

### Deleting and zipping in `update-logs\` may follow junctions (S)
- Add `Get-FilesNoLinks $Path`: walks folders itself and never goes into one with the
  `ReparsePoint` attribute. Use it in `Remove-OldLogs`, `Compress-OldLogs`, disk cleanup's
  `Remove-OldFiles` and `Get-CleanupSizes`. Remove folders with a function that deletes a junction
  itself, never what it points to.
- The support bundle stages in `<data>\Support\staging` instead of `%TEMP%`.
- **Test:** `New-Item -ItemType Junction` works without admin rights: make one inside a temp
  "logs" folder pointing at another temp folder, run the cleanup, and check the target is
  untouched. This also turns the "(suspected)" into a yes or no.

### Anyone can hold the run lock (M)
- After the data folder is admin-only (first item), use a lock file there opened with
  `FileShare.None` as the lock; no other account can create it first.
- Keep the mutex only so the tray can tell a run is going on, and open it with
  `MutexRights.ReadPermissions` there.
- Until then: create the mutex with a `MutexSecurity` that gives full control to Administrators
  and SYSTEM only; if it already exists and its owner isn't Administrators, warn and stop.

## Could lose data or break a setup

### pip upgrades everything inside Anaconda Pythons (S)
- In the Python finder (`lib\StepHelpers.ps1:170`), take only tags like `3.12`, `3.12-32` or
  `3.12-arm64` (`^\d+\.\d+(-32|-arm64)?$`), and skip any Python with a `conda-meta` folder next to
  it. Conda's own update can be a suggested step later (`conda update --all` per environment).
- **Test:** fake `py -0p` output with a PythonCore and an Anaconda line.

### pip: `--user` packages get a second copy (S, verify first)
- Check it's real: on a Python with user-site packages, run an elevated upgrade and look for
  "Not uninstalling ... outside environment".
- If so: list user packages with `pip list --outdated --user --format=json`, upgrade them with
  `--user`, and the rest (the full list minus those) without it. JSON output also replaces the
  text parsing.
- **Test:** fakes for both lists; check which install command each package gets.

### Node.js ignores nvm, Volta and fnm (S)
- In `steps\090-nodejs.ps1`: when `nvm`, `volta` or `fnm` exists, or `(Get-Command node).Source` isn't
  under `$env:ProgramFiles\nodejs`, skip with the note "managed by <tool>".
- After a major version change, list global packages that have native parts (`binding.gyp` in
  their folder) and warn that they may need `npm rebuild -g`.
- **Test:** fakes for each case.

## Reliability

### Explain winget errors in plain words (S)
- `Get-WingetErrorText([int]$Code)`: turn the code into hex (`'0x{0:X8}' -f ($Code -band 0xFFFFFFFF)`)
  and look it up in a table copied from Microsoft's list of winget return codes (`returnCodes.md` in
  the winget-cli repository): what it means and what to do (package in use: close the app;
  install in progress: retry later; reboot required; blocked by policy; ...).
- Use it in `steps\050-winget.ps1:76` ("failed (winget exit code ...)") and the run's failure note.
- **Test:** `-1978335188` gives text; an unknown code falls back to the number.

### Read winget's results as data (L)
- Use the `Microsoft.WinGet.Client` module when it's there: `Get-WinGetPackage` (objects with
  `Id`, `Name`, `InstalledVersion`, `IsUpdateAvailable`, `AvailableVersions`) and
  `Update-WinGetPackage -Id <id> -Mode Silent`, whose result has `Status`, `InstallerErrorCode` and
  `RebootRequired`. Install the module once in the PowerShell modules step. Check first that it
  works in Windows PowerShell 5.1 elevated, and from the scheduled task.
- Keep the table parser as the fallback, but find the heading as the line above the `-----` line
  instead of by English words, so it works in any language.
- Wrap both behind `Get-WingetUpgrades` returning the same objects, so the winget step, the Store
  steps and `-Check` share it.
- **Test:** fake module cmdlets with `Mock`; a Greek and a German table for the fallback.

### `--include-unknown` may update the same apps every run (S, verify first)
- Check the history: does any app appear in "updated" with the same version run after run?
  (`update-logs\App lists` and `changes.json` show it.)
- If so: leave out rows whose installed version is `Unknown`, unless `WingetIncludeUnknown` is on.

### Other checks that need English Windows (M)
Your Windows is in English, so this doesn't affect your PC; it matters for anyone else.
- Find them all: `Grep` for `-match`, `-notmatch` and `-like` on the output of native programs.
- For each: use a PowerShell or CIM way where one exists; otherwise parse by structure (columns,
  `GUID`, `:`) instead of English words; otherwise report the raw lines rather than conclude "none".
- Turning a step yellow: keep the English `warning` match for programs' own output, but have
  each step use `Write-Warning` for its own findings (most do), since that's language-independent.
- **Test:** fixtures with Greek or German output of `powercfg` and the others.

### Don't kill an installer halfway (M)
- In `Complete-StepExec` (`lib\Runner.ps1`): when a step times out, look at the processes it
  started (the tree `Stop-ChildProcesses` already walks). If one is an installer (`msiexec.exe`,
  or a process whose command line contains a winget/choco download path), wait up to
  `InstallerGraceMinutes` (10) for it to end, then stop the rest.
- The report names the installer that was running when the time ran out.
- Windows Update installs run in a Windows service, not under the step, so they aren't affected.
- **Test:** a fake step that starts a long `ping` named as an installer; check the grace and the
  note.

### Warn when the scheduled runs stopped happening (S)
- `Get-RunOverdue`: from `ScheduleDays`, the longest gap between two scheduled days; overdue when the
  last run in `history.csv` is older than twice that.
- The tray (no admin rights, so it can't always read the task) turns yellow with "no run since
  ..."; the dashboard says the same; `update.cmd -Doctor` and the menu (elevated) add the task's
  `LastTaskResult` from `Get-ScheduledTaskInfo`, in words.
- **Test:** history fixtures with recent and old runs and different `ScheduleDays`.

### PowerShell modules: pre-releases skipped, one failure stops the rest (S)
- `Compare-ModuleVersion` that understands `3.0.0-beta1` (split on `-`; a pre-release is lower
  than the same release). Use `Find-Module -AllowPrerelease` only for modules installed as one.
- Put each `Update-Module` in its own `try`/`catch` with `Write-Warning`, so the rest go on.
- Optional `RemoveOldModuleVersions`: uninstall older versions of modules that updated, skipping
  those in use.
- **Test:** fakes for `Get-InstalledModule`, `Find-Module` and `Update-Module` (this also covers the
  missing test for this step).

### Flutter may fail under an elevated run — **Re-checked**
The history shows the scheduled (elevated) run upgrading Flutter on 12-05 (3.50.1 -> 3.50.2) and
OK since, so git's ownership check isn't stopping it. The item can be taken out of IDEAS.md.

### `-Check` counts things the run would skip (S)
- Move each step's filtering (kept packages, msstore, npm errors) into one function used by both
  its `Run` and `Check`.
- `steps\130-dotnet-tools.ps1`: if `dotnet tool update --all` isn't known, update each tool from
  `dotnet tool list -g` by name.
- **Test:** the same fake output through `Run` and `Check` gives the same list.

### Quotes in names (S)
- `ConvertTo-PSLiteral([string]$s)`: returns `'...'` with every quote character PowerShell accepts
  (`'`, `‘`, `’`, `‚`, `‛`) doubled. Replace the three hand-made escapes with it.
- **Test:** "Nick’s folder" round-trips through `Invoke-Expression` of the result.

## Checks that are wrong or missing

### The end of Windows support is wrong for LTSC (S)
- In `Get-WindowsSupportEnd`, before the general rules, a table for `EnterpriseS` and
  `IoTEnterpriseS` by build: 17763 (LTSC 2019), 19044 (LTSC 2021), 26100 (LTSC 2024), with
  their end dates from Microsoft's lifecycle pages (check each date there when writing it).
- Extended Security Updates: a PC with an ESU licence shows a `SoftwareLicensingProduct` whose name
  contains `ESU` with `LicenseStatus = 1`; and as a fallback, a cumulative update installed in the
  last 45 days means it's still getting them. Either one: no "unsupported" warning.
- **Test:** each edition and build; ESU yes and no.

### Backups: most real ones aren't seen (M)
- One general check covers any tool: `BackupCheckFolders = @('E:\Macrium')`: newest file in each
  must be younger than `BackupMaxAgeDays`.
- Built-in detection for the common ones: OneDrive for work (`HKCU:\Software\Microsoft\OneDrive\Accounts\Business1`
  with folder backup on), Backblaze (its service and the date of its last backup report), Veeam
  Agent (its service and last session in the event log), Macrium Reflect (its scheduled tasks and
  log), Google Drive.
- File History: count it only when the newest file in its target folder (from its configuration)
  is recent.
- **Test:** fake registry and folders for each; the health score gets the backup points back.

### BitLocker suspended, or no recovery key (S)
- From `Get-BitLockerVolume -MountPoint $env:SystemDrive`: warn when `VolumeStatus` is
  `FullyEncrypted` and `ProtectionStatus` is `Off` ("run `manage-bde -protectors -enable C:`"), and
  when no key protector is a `RecoveryPassword`.
- Where it's stored can't be read from Windows for a Microsoft account; say where to check
  (account.microsoft.com/devices/recoverykey) once, not every run.
- **Test:** fake `Get-BitLockerVolume` objects.

### Secure Boot's 2023 certificates (S)
- In the security step, when Secure Boot is on: read `Get-SecureBootUEFI db` and `KEK` and look for
  "Windows UEFI CA 2023" and "Microsoft Corporation KEK 2K CA 2023" in the bytes; also read
  `HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\Servicing` (`UEFICA2023Status`).
- Missing: warn, with what Windows Update does about it and the board maker's firmware page
  (the step already knows the board).
- **Test:** fake byte arrays and registry values.

### Hardware errors Windows corrected (WHEA) (S)
- In `steps\830-windows-status.ps1`, count `Microsoft-Windows-WHEA-Logger` events in the System log
  since the last run, by ID (17 and 19 corrected, 47 corrected memory, 18 fatal). Any 18: warn;
  corrected ones: warn above a few per day. Chart them with `Set-StepTrend`, beside crashes.
- **Test:** fake `Get-WinEvent` results.

### Defender finds between scans (S)
- Move the check out of the scan step into the security step, which runs every time: report
  `Get-MpThreatDetection` entries since the last run, and warn for any with
  `ActionSuccess = $false` or still active in `Get-MpThreat`.
- **Test:** fake detections before and after the last run.

### Warnings that fire on normal PCs (S)
- Processor slowed: warn only above `ThrottleWarnPerDay` (say 20) or when the same run saw a high
  temperature; otherwise just put the count in the note.
- Wired link: remember the speed in the step's state and warn only when it drops (1000 to 100), not
  when it's always been 100.
- Ping: warn at 3 or more lost of 10, or 1 or more in two runs in a row.
- **Test:** each rule's edges.

## Speed and the windows

### The menu re-reads `history.csv` every 5 seconds (S)
- Cache inside `Get-RunHistory`: keep the rows with the file's `LastWriteTimeUtc` and length, and
  read again only when they change. Every caller (menu, tray, dashboard) benefits at once.
- Same for `Get-StepTips`. Read `Get-ScheduledTask` once a minute instead of every tick.
- **Test:** two calls read the file once (mock `Import-Csv`); a changed file is read again.

### `History.html` gets slower to build every month (S)
- Replace `$b +=` in `lib\report\HistoryPage.ps1` (and the same in `Report.ps1` and `Monthly.ps1`)
  with a `List[string]`, joined at the end. Work out each row's status class once.
- **Check:** time it on a made-up history of 8,000 rows before and after; the existing page tests
  check nothing changed.

### Slow work freezes the windows (M)
- One helper, `Start-WindowWork $form $label { work } { when done }`: runs the work in a runspace
  (as `Start-CleanupSizes` does), polls it with a `Windows.Forms.Timer`, shows "3 of 12 ..." from
  the work's progress, and turns a button into **Cancel** (`PowerShell.Stop()`).
- Use it for the biggest-files scan, removing drivers, waiting for an uninstaller and making a
  restore point.
- **Test:** the helper with a short `Start-Sleep` work and a fake form (no window shown).

### The log viewer reloads the file on every key (S)
- Keep the file's lines in `$ui` per path; filter those. Restart a 300 ms timer on each key and
  filter when it fires.

### Blurry or cut-off windows at 150% and 200% (M)
- At the start of the window modes, call `SetProcessDPIAware` (user32, through `Add-Type`), then set
  `AutoScaleMode = 'Dpi'` and `AutoScaleDimensions = 96,96` on every form, so the fixed sizes are
  scaled instead of the whole window being stretched.
- **Check:** each window at 100%, 150% and 200% (Settings > Display > Scale); fix what's cut off.
  This is mostly looking, so do it in one sitting.

### Colour is the only signal (S)
- History.html: put ✓, ! or ✗ in each step cell and dot, with the status in words for screen
  readers (a visually hidden span).
- Menu: ✓ ! ✗ before the last-run line; show the step tip for the selected item in a label
  (`SelectedIndexChanged`), not only on mouse-over.
- Tray: draw a shape as well as the colour: circle OK, triangle warnings, square failed.

### A notification after every run (S, needs your choice)
- `NotifyWhen = 'problems' | 'changes' | 'always'`; you choose the default ('always' keeps
  today's behaviour; 'changes' is quieter). In `lib\Logging.ps1:279`, skip the notification
  accordingly; keep its text to two short lines and put the rest in the report.
- **Test:** each value with runs that had nothing, changes, and a failure.

## Tests and CI

### Disk cleanup deletes files and has no test (M)
- Move "which files are old" and "which Recycle Bin items are old" into `Get-OldFiles` and
  `Get-OldRecycleBinItems` in `lib\helpers\Cleanup.ps1`. `Get-CleanupSizes` measures what they
  return; the step deletes what they return. Put the Recycle Bin access in its own small function
  that tests can mock.
- **Test:** run the step against a temp folder with old, new and "just unzipped" files.
  Do this before or with the junction item.

### No tests for Restore point, PowerShell modules and Defender definitions (S)
- `Mock` `Checkpoint-Computer`, `Update-MpSignature` and the module cmdlets, the way
  `tests\Steps.Tests.ps1` does for the other steps. The modules one comes with its item above.

### A test measures the real PC's temp folders (S)
- Give `Start-CleanupSizes` a `-Paths` parameter (default `Get-CleanupPaths`) passed into the
  runspace; the test passes temp folders.

### A timing test may be flaky (S)
- Have the three test steps write their start and end times to files, and check that the times
  overlap, instead of the total being under 7 seconds.

### A test can leave a key in the real registry (S)
- Move the `Remove-Item` into a `finally` (the code under test reads a fixed `HKCU:` path, so
  Pester's `TestRegistry:\` would need that path passed in; `finally` is the small fix).

### Two analyzer rules are off for the whole project (M)
- First make PSScriptAnalyzer load here (it didn't from `.tools\modules` today), then turn the two
  rules on, run it, and fix or suppress each finding with
  `[Diagnostics.CodeAnalysis.SuppressMessageAttribute(...)]` on that function, with a comment.

### Folder size is measured in six places (S)
- Decide that hidden files count (`-Force`), make `Get-FolderBytes` do that, and call it from the
  six places. The disk-space numbers in reports may rise a little; say so in the commit.

### Very long functions (M)
- Split `Write-HistoryPage` and `Write-RunReport` into one function per section, each returning
  its HTML; the page function joins them. Tests check each section with small inputs instead of
  regexes over the whole page. Do it with the `History.html` speed item.

## Upkeep

### Get ready for PowerShell 7 (S to start)
- `tests\Invoke-Tests.ps1` starts `powershell.exe` for each file; use the running PowerShell's own
  path instead. Add a second CI job with `shell: pwsh` and `continue-on-error: true`, and read
  what fails. Fixing those is separate work.

### Test the windows (M)
- Split each `Show-*` window function into `New-*Form` (builds it, returns the form and `$ui`) and
  the part that shows it. A test per window calls `New-*Form` with test data, checks the key
  controls exist, and disposes it, without showing anything. Do this before splitting the file.

### Versions and a changelog (S)
- Tag `v1.0.0` on today's `main`; add `CHANGELOG.md` with a section per version. Self-update shows
  the new version's section after updating. Signed tags come from the self-update item.

### A LICENSE (S, needs your choice)
- Pick one (MIT is the usual choice for a tool like this) and add `LICENSE`.

### See what the tests miss (S)
- A CI job, weekly and on demand, that runs the tests one file after another with Pester's
  `CodeCoverage` on `lib\` and `steps\`, and uploads the JaCoCo report. It's slow in Windows
  PowerShell, so not on every push.

### Split `lib\MenuWindows.ps1` (S, after "Test the windows")
- One file per window in `lib\windows\`, loaded in `update.ps1` with a loop, like the others.
  Only moving code; the window tests show nothing broke.

### Make "Store apps, second look" shorter (S) — **Re-checked**
It already stops early once nothing is waiting (`steps\895-store-recheck.ps1:20-26`). It takes 2.2
minutes because the apps don't catch up within the wait. Change: wait only for apps that started
waiting in this run; for apps already waiting from earlier runs, look once and don't wait.

### Install without git (L)
- `install.ps1`: download the newest release zip from GitHub Releases, check its SHA-256 against
  the release's signed checksums file, unpack it to `C:\Program Files\update-windows\`, create the
  data folder, shortcuts and the task. Self-update for such installs does the same.
- Part of the same project as the folder lock-down and signed self-update.

## Features

### Weekly digest to the phone too (S)
- In `lib\Alerts.ps1`, where the weekly digest notification is shown, also call
  `Send-PushNotification` when `PushNotifyUrl` is set and the new `PushWeeklyDigest` is on.

### Hold an app back for a while (S)
- `HoldPackages = @{ 'Logitech.OptionsPlus' = '2027-01-06' }`: held until that date.
  `Get-KeptPackages` includes those not yet expired, so every package manager respects it.
- The Go back window gets **Hold for 30 days**; the report shows "held until ...".

### Firmware updates from Windows Update on their own (M)
- In `steps\030-windows-update.ps1`, separate the updates whose driver class is `Firmware`. New
  `WindowsUpdateFirmware = 'install' | 'list'`: with 'list', they're named in the report with
  their size and left for you; the BIOS advice from the drivers check goes with them.

### Compare with another PC (M)
- **Export this PC** in the menu writes one zip: the settings that differ from the defaults and the
  latest app lists. **Compare with another PC** opens one and shows, per list, what's only here,
  only there, and different versions, reusing the comparison the report already makes.

## Suggested order

1. **Quick security fixes** (all S): link check, Go back commands, morning summary, signer,
   junctions, and the first step of the folder lock-down.
2. **Could lose data:** Anaconda, Node.js managers, then verify pip `--user`.
3. **Quick reliability:** winget error text, `-Check` counts, quotes, PowerShell modules,
   scheduled runs stopped; verify `--include-unknown`.
4. **Checks:** LTSC, BitLocker, Secure Boot, WHEA, Defender, the noisy warnings, then backups.
5. **Speed:** history cache, `History.html`, log viewer; then the background helper; then colour,
   notifications and DPI.
6. **Tests and CI:** the small ones, then disk cleanup's test, then the analyzer rules.
7. **The installed copy** (one project): versions and changelog, signed self-update, installed copy
   with locked folders, the lock file, install without git.
8. **Bigger work:** winget as data, other languages, PowerShell 7, window tests, splitting
   `MenuWindows.ps1`, long functions.
9. **Features.**

**Your decisions needed:** the default for `NotifyWhen`, the licence, and whether to go ahead with
the installed copy (step 7), which changes where the data lives.
