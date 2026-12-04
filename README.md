# update-windows

Keeps this PC up to date: Windows Update, Defender, winget, the Microsoft Store, Chocolatey, WSL,
Node.js/npm, VS Code extensions, pip (every Python), PowerShell modules, .NET tools, GitHub CLI
extensions, Flutter, Docker cleanup and disk cleanup.

Before changing anything it makes a restore point, saves lists of what is installed, and backs up
the drivers. Afterwards it shows what changed, checks security settings, drive and battery health,
crashes, activation and Windows' support end date, and (monthly) repairs Windows' own system files.

## Running it

Double-click `update.cmd`. It asks for admin rights once, checks the PC is ready, runs every step,
shows a summary and a Windows notification (click it to open the run's report), and saves logs in
`update-logs\`.

```powershell
.\update.cmd -List                    # show the steps and whether each would run
.\update.cmd -Check                   # show what would be updated, installing nothing
.\update.cmd -Only winget,pip         # run only steps whose names contain these words
.\update.cmd -Skip docker,"Disk cleanup"
.\update.cmd -History                 # open the history of past runs
.\update.cmd -Schedule                # run by itself on a schedule (same as enable-schedule.cmd)
.\update.cmd -Unschedule              # stop the scheduled runs (same as disable-schedule.cmd)
.\update.cmd -Unattended              # never wait for Enter
```

Settings are in `settings.psd1`, with a comment on each. Private values (such as `PushNotifyUrl`)
go in `settings.local.psd1` next to it, which overrides `settings.psd1` and isn't committed:

```powershell
@{ PushNotifyUrl = 'https://ntfy.sh/<a long random topic name>' }
```

### Scheduled runs

Double-click `enable-schedule.cmd` (or run `update.cmd -Schedule`) to add a Task Scheduler task
(`Update Windows (update-windows)`) that runs `update.ps1 -Unattended` as administrator on
`ScheduleDays` at `ScheduleTime` (Sunday 03:00 by default; list all seven days for every day). It
runs while you're signed in, so its window and notification show up. It wakes the PC from sleep
and doesn't start on battery. If the PC was off, it runs as soon as possible afterwards. Run
`enable-schedule.cmd` again after changing those settings; `-List` shows the next run.
`disable-schedule.cmd` (or `update.cmd -Unschedule`) stops the scheduled runs.

When updates need a restart, `RestartWhenNeeded` decides: `'ask'` (the default; scheduled runs
only say so), `'never'`, or `'auto'` (restart after `RestartDelayMinutes`; `shutdown /a` cancels).

### Before the run

The run is cancelled when there is no internet connection, `C:` is short of space (it then lists
the biggest folders), a laptop's battery is low (or it isn't plugged in, if `RequireACPower`), or
the connection is metered (unless `AllowMeteredConnection`). It warns, and carries on, when a
restart is pending (or cancels, if `CancelIfRestartPending`), the Windows Update service is
disabled, or another installation is running. `-Check` only needs the internet.

### Reports and alerts

- `update-logs\Report\<month>\<date>_<time>.html`: this run's results, how long each step took
  against how long it usually takes, warnings, **what changed** (every app and package that was
  updated, added or removed, with old and new versions), suggestions, and links to each step's log.
- `update-logs\History.html` (`update.cmd -History`): every run in one table, to spot failures that
  keep coming back and steps that are getting slower.
- `update-logs\App lists\<month>\<date>_<time>\before|after\`: winget, Chocolatey, npm, pip, VS
  Code, PowerShell module, Store app and installed-program lists. `winget import -i winget.json`
  reinstalls the apps.
- `update-logs\Driver backups\<date>\`: the drivers from before Windows Update. To put them back:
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
| `settings.psd1` | Your settings. Defaults are in `Get-DefaultSettings` in `lib\Session.ps1`. |
| `steps\` | One file per step, run in file-name order: updates up to `799`, health checks `800`-`899`, disk cleanup `900`. |
| `lib\Runner.ps1` | Loads step files and runs each step (own runspace, time limit, log, result). |
| `lib\StepHelpers.ps1` | Functions you can use inside steps (`Set-StepNote`, `Test-Tool`, ...). |
| `lib\Logging.ps1` | Log files and the end-of-run summary. |
| `lib\Report.ps1` | Run history, app list comparison, the HTML report and `History.html`. |
| `lib\Alerts.ps1` | Event Log entries and push notifications. |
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
- Any line containing `warning`/`warn` (or `Write-Warning`) marks the step "OK (warnings)".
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
