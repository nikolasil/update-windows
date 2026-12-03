# update-windows

Keeps this PC up to date: Windows Update, Defender, winget, the Microsoft Store, Chocolatey, WSL,
Node.js/npm, VS Code extensions, pip (every Python), PowerShell modules, .NET tools, GitHub CLI
extensions, Flutter, Docker cleanup and disk cleanup. Before changing anything it makes a restore
point and saves lists of what is installed; afterwards it checks security settings, drive and
battery health, and (monthly) Windows' own system files.

## Running it

Double-click `update.cmd`. It asks for admin rights once, checks the PC is ready, runs every step,
shows a summary and a Windows notification (click it to open the run's report), and saves logs in
`update-logs\`.

```powershell
.\update.cmd -List                    # show the steps and whether each would run
.\update.cmd -Only winget,pip         # run only steps whose names contain these words
.\update.cmd -Skip docker,"Disk cleanup"
.\update.cmd -History                 # open the history of past runs
.\update.cmd -Unattended              # never wait for Enter (for Task Scheduler)
```

Settings (log retention, restore point size, time limits, steps to always skip, winget packages to
leave alone, ...) are in `settings.psd1`, with a comment on each.

### Before the run

The run is cancelled when there is no internet connection, `C:` is short of space, a laptop's
battery is low (or it isn't plugged in, if `RequireACPower`), or the connection is metered (unless
`AllowMeteredConnection`). It warns, and carries on, when a restart is pending (or cancels, if
`CancelIfRestartPending`), the Windows Update service is disabled, or another installation is
running.

### Reports

- `update-logs\Report\<month>\<date>_<time>.html`: this run's results, how long each step took
  against how long it usually takes, warnings and suggestions, with links to each step's log.
- `update-logs\History.html` (`update.cmd -History`): every run in one table, to spot failures that
  keep coming back and steps that are getting slower.
- `update-logs\App lists\<month>\<day>\`: winget, Chocolatey, npm, VS Code, PowerShell module and
  installed-program lists from before the run. `winget import -i winget.json` reinstalls the apps.

## Layout

| Path | What it is |
|---|---|
| `update.cmd` | Double-click launcher; passes options through to `update.ps1`. |
| `update.ps1` | Entry point: admin check, settings, single-run lock, checks, runs the steps, summary. |
| `settings.psd1` | Your settings. Defaults are in `Get-DefaultSettings` in `lib\Session.ps1`. |
| `steps\` | One file per step, run in file-name order (`010-...` first, `900-...` last). |
| `lib\Runner.ps1` | Loads step files and runs each step (own runspace, time limit, log, result). |
| `lib\StepHelpers.ps1` | Functions you can use inside steps (`Set-StepNote`, `Test-Tool`, ...). |
| `lib\Logging.ps1` | Log files and the end-of-run summary. |
| `lib\Report.ps1` | Run history (`history.csv`), the HTML report and `History.html`. |
| `lib\Session.ps1` | Admin rights, settings, lock, keep-awake, pre-run checks, notifications. |
| `lib\KnownTools.ps1` | Tools the script can suggest steps for when they show up on the PC. |
| `lib\Discovery.ps1` | Finds those tools, drafts step files, tracks which were already reported. |
| `suggested-steps\` | Created when something new is found: ready-made step files + `README.md`. |
| `tests\Test-Runner.ps1` | Checks the runner, step files, checks, reports without updating anything. |
| `PSScriptAnalyzerSettings.psd1` | Lint rules (used by CI). |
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
}
```

Rules for `Run`:

- It runs in its own runspace, so it only sees `$Settings`, `$Results` (earlier steps' results),
  `$LogRoot` (the `update-logs` folder), the functions in `lib\StepHelpers.ps1`, and any
  `Variables = @{ Name = value }` you pass. Variables from the rest of the step file are **not**
  visible inside it.
- The step fails if it throws or if the last program it ran exits with a non-zero code. Set
  `$global:LASTEXITCODE = 0` after a program whose failure you've handled.
- Any line containing `warning`/`warn` (or `Write-Warning`) marks the step "OK (warnings)".
- A file can return several hashtables to create several steps (see `steps\120-pip.ps1`).
- For something that should only run every few days, use `Get-StepLastDone` / `Save-StepDone`
  (see `steps\820-system-file-check.ps1`).

After changing anything, run the checks:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests\Test-Runner.ps1
Invoke-ScriptAnalyzer -Path . -Recurse -Settings .\PSScriptAnalyzerSettings.psd1
```

To add a setting: add its default to `Get-DefaultSettings` in `lib\Session.ps1` and document it in
`settings.psd1`.
