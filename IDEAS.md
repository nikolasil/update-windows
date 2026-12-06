# Ideas

Things to do next, most important first. Tick one off when it's done.

## Security

- [ ] **The scheduled run can be used to get admin rights.** The task runs `update.ps1` as
  administrator (`RunLevel Highest`, `lib\Session.ps1`), but the scripts are in a folder your own
  account can write to: any program running as you could change a file in `steps\` and have it run
  as administrator at the next scheduled run, without a UAC prompt. Fix: when the schedule is
  turned on, let only Administrators write to `lib\`, `steps\` and `update.ps1`, and have a
  scheduled run refuse to start if that changed. Or install a copy to `C:\Program Files\`.
- [ ] **Self-update takes whatever is on `main`.** `steps\005-self-update.ps1` pulls any new
  commit, and the next run is elevated. Pull only commits whose CI checks passed, or only signed
  tags (`git verify-tag`).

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
- [ ] **Other checks that need English Windows.** `steps\833-sleep-wake.ps1` compares `powercfg`
  output with English sentences (`There are no active wake timers`, `NONE`), and a step turns
  yellow on the English word `warning`. Find every place that reads a program's text output,
  use a PowerShell or WMI way where one exists, and add tests with output in another language.
- [ ] **Don't kill an installer halfway.** When a step runs out of time, every process it started
  is stopped (`Stop-ChildProcesses` in `lib\Runner.ps1`), even `msiexec` or a Windows Update
  install in the middle of its work, which can leave an app or Windows half updated. For the
  update steps, give the installer running at that moment a few more minutes to finish, then
  stop the step, and say in the report which app it was.
- [ ] **Warn when the scheduled runs stopped happening.** If the task was turned off, its account's
  password changed, or the PC was off for weeks, nothing says so. Have the tray icon and the
  dashboard turn yellow when the last run is older than, say, twice the schedule's gap, with the
  reason from the task's last result.
- [ ] **Get ready for PowerShell 7.** Run the tests under `pwsh` in CI too, to see what would
  break, without changing the target yet.
- [ ] **Test the windows.** `Menu.ps1`, `MenuWindows.ps1` and `Theme.ps1` have almost no tests.
  Move what the windows list and what their buttons do into functions that can be tested, and
  add a test that builds each window without showing it.

## Upkeep

- [ ] **Versions and a changelog.** Tag releases and keep `CHANGELOG.md`, so self-update can say
  what the new version brings ("updated to v1.4: ...") and going back to an older one is easy.
- [ ] **A LICENSE**, if the repository is public.
- [ ] **See what the tests miss.** Turn on Pester's code coverage in `tests\Invoke-Tests.ps1`
  and upload the report from CI, to see which functions no test touches.
- [ ] **Keep the GitHub Actions current** with a `.github\dependabot.yml` for `github-actions`
  (`actions/checkout`, `actions/upload-artifact`).
- [ ] **Split `lib\MenuWindows.ps1`** (46 KB, every menu window in one file) into one file per
  window, as `lib\helpers\` and `lib\report\` already are.
- [ ] **Make "Store apps, second look" shorter.** It's the slowest step on average in the run
  history (2.2 minutes, the same every run), so it most likely waits a fixed time. It could stop
  waiting as soon as nothing is left waiting for the Store.
- [ ] **Install without git.** A one-line installer, or a release zip that updates itself from
  GitHub Releases.

## Features

- [ ] **Remember a warning until it's dealt with.** When a check warns about the same thing run
  after run, say "still there since 2026-12-03" instead of warning as if it were new.
- [ ] **Weekly digest to the phone too**, through `PushNotifyUrl`, not only as a Windows
  notification.
- [ ] **Hold an app back for a while** (e.g. "don't update Logitech Options+ for 30 days"),
  not only forever with `KeepPackages`.
- [ ] **Firmware updates from Windows Update on their own** (drives, docks, ...), since they carry
  more risk than other updates.
- [ ] **Compare with another PC**: from an exported settings file and app lists, show which
  settings and apps differ.
