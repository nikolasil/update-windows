# update-windows

Keeps this PC up to date: Windows Update, Defender, winget, the Microsoft Store, Chocolatey, WSL,
Node.js/npm, VS Code extensions, pip (every Python), PowerShell modules, .NET tools, GitHub CLI
extensions, Docker cleanup and disk cleanup. A restore point is made first.

## Running it

Double-click `update.cmd`. It asks for admin rights once, runs every step, shows a summary and a
Windows notification, and saves logs in `update-logs\`.

```powershell
.\update.cmd -List                    # show the steps and whether each would run
.\update.cmd -Only winget,pip         # run only steps whose names contain these words
.\update.cmd -Skip docker,"Disk cleanup"
```

Settings (log retention, restore point size, time limits, steps to always skip, ...) are in
`settings.psd1`, with a comment on each.

## Layout

| Path | What it is |
|---|---|
| `update.cmd` | Double-click launcher; passes options through to `update.ps1`. |
| `update.ps1` | Entry point: admin check, settings, single-run lock, runs the steps, summary. |
| `settings.psd1` | Your settings. Defaults are in `Get-DefaultSettings` in `lib\Session.ps1`. |
| `steps\` | One file per step, run in file-name order (`010-...` first, `900-...` last). |
| `lib\Runner.ps1` | Loads step files and runs each step (own runspace, time limit, log, result). |
| `lib\StepHelpers.ps1` | Functions you can use inside steps (`Set-StepNote`, `Test-Tool`, ...). |
| `lib\Logging.ps1` | Log files and the end-of-run summary. |
| `lib\Session.ps1` | Admin rights, settings, lock, keep-awake, pre-run checks, notifications. |
| `lib\KnownTools.ps1` | Tools the script can suggest steps for when they show up on the PC. |
| `lib\Discovery.ps1` | Finds those tools, drafts step files, tracks which were already reported. |
| `suggested-steps\` | Created when something new is found: ready-made step files + `README.md`. |
| `tests\Test-Runner.ps1` | Checks the runner and step files without updating anything. |
| `update-logs\` | `<step>\<month>\<day>.log`, `Full run\` transcripts, `Summary\`. |

## Suggested steps for new tools

At the end of every run the script looks for tools listed in `lib\KnownTools.ps1` (rustup, pipx,
Scoop, Flutter, WSL Linux distributions, Office, ...) that are installed but have no step. For each
one it writes a ready-to-use step file to `suggested-steps\`, lists them in the summary, and the
notification mentions the ones you haven't been told about before.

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
  the functions in `lib\StepHelpers.ps1`, and any `Variables = @{ Name = value }` you pass.
  Variables from the rest of the step file are **not** visible inside it.
- The step fails if it throws or if the last program it ran exits with a non-zero code. Set
  `$global:LASTEXITCODE = 0` after a program whose failure you've handled.
- Any line containing `warning`/`warn` (or `Write-Warning`) marks the step "OK (warnings)".
- A file can return several hashtables to create several steps (see `steps\120-pip.ps1`).

After changing anything, run the checks:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests\Test-Runner.ps1
```

To add a setting: add its default to `Get-DefaultSettings` in `lib\Session.ps1` and document it in
`settings.psd1`.
