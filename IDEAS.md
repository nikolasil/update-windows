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
- [ ] **Driver backups take most of `update-logs\`** (818 MB of 822 MB). Don't make a new backup
  of a driver whose version didn't change, and show the size on the dashboard with a warning
  when it gets big.
- [ ] **Get ready for PowerShell 7.** Run the tests under `pwsh` in CI too, to see what would
  break, without changing the target yet.
- [ ] **Test the windows.** `Menu.ps1`, `MenuWindows.ps1` and `Theme.ps1` have almost no tests.
  Move what the windows list and what their buttons do into functions that can be tested, and
  add a test that builds each window without showing it.

## Upkeep

- [ ] **Versions and a changelog.** Tag releases and keep `CHANGELOG.md`, so self-update can say
  what the new version brings ("updated to v1.4: ...") and going back to an older one is easy.
- [ ] **A LICENSE**, if the repository is public.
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
