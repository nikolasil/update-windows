# Changes

What's new in each version, newest first. The release on GitHub shows its version's part. Versions are
`major.minor.patch`: patch for fixes, minor for something new, major for a change that needs your attention.

## 1.2.1

- **Faster, and far less memory.** Counting the temporary files, which happens at the end of a run and when the main
  window opens, takes seconds instead of minutes when there are hundreds of thousands of them, and no longer fills the memory.
- **Shorter runs.** More checks run side by side, and a run no longer waits two minutes for Store apps that have been
  waiting for days.
- The windows open sooner, and the icon by the clock and a run's window use less of the processor.

## 1.2.0

- **An update that fails changes nothing.** When a file is in use or the disk is full, the version you had is put back
  whole. Before, a stopped update could leave the program without its files. The main window then says so.
- **A shorter installer.** One click installs. Its button says what it does (Install, Update, Reinstall or Go back), it is
  light or dark as Windows is, and it asks before replacing a newer version with an older one.
- **It says what's new.** Before installing a new version it lists what changed, and after an update the main window
  says so. **What's new**, on the This tool page, has every version.
- **The desktop shortcut** is chosen on the first page or the This tool page, no longer in the installer, which could
  make a second one.
- **Updates leave the schedule alone**: its days, its account, and whether it is switched off.
- Going back to an older version stays that way when updating this tool is off in the settings.
- The icon by the clock no longer runs as administrator until the next sign-in.
- Removing the program also closes its windows.

## 1.1.1

- **The installer says what you have.** Its first page tells which version is installed already and what it will do:
  update it, install the same one again, or go back to an older one.

## 1.1.0

- **No more terminals.** A run has a window of its own: each step with how it went, what it's doing now, and what it
  prints under Show details. You can close it while the run goes on, and open it again from the tray icon or the main
  window (Show the run). Scheduled runs are hidden; the notification still tells how they went. Going back to an
  older version, installing from a list, repairing Gaming Services, Check this setup and Show the steps use a window too.
- **It opens at once.** The window is there right away, with a spinner while the rest loads.
- **Check for a new version**, on the This tool page: says whether there is one, and installs it if you say so.
- **Closing is quick.** The main window no longer freezes for a second now and then, and a closing window says so with
  a spinner right away.
- After installing updates that need a restart, the run's window has a Restart button.

## 1.0.0

The first numbered version.

- **An installer.** Update Windows is installed like any other app: in the Start menu, in Windows' list of apps,
  and removed from there. The program is in Program Files, where only administrators can change it; your settings
  and reports are in `%LOCALAPPDATA%\Update Windows` and stay when it's updated.
- **It updates itself.** Each run looks for a newer version on GitHub, checks the download, and installs it when
  the run is over (Settings > What gets updated > Newer versions of this tool).
- **A first page** that says what a run does. Scheduled runs, updating every Python package and emptying old things
  from the Recycle Bin are off until you choose them. It can bring over the settings and reports of a copy you used
  before.
- The version is on the This tool page, in the reports and in the support bundle.
