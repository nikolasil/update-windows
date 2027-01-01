# Changes

What's new in each version, newest first. The release on GitHub shows its version's part. Versions are
`major.minor.patch`: patch for fixes, minor for something new, major for a change that needs your attention.

## 1.14.0

- **Pick apps to update** (on Update): see which apps have an update, with the version you have and the new one, and tick the
  ones to update now.
- **More repair buttons** (on Fix and go back): for Windows Update that stays stuck, a Microsoft Store that won't open, and a
  printer that does nothing. Each says what it will do and asks first.
- **Tips, suggestions and ads** (on Clean up): a switch for each kind that Windows shows in Start, search, the lock screen,
  Settings, notifications and File Explorer. Only for you, and you can switch them back on.

## 1.13.0

- **Duplicate files** no longer takes one file seen in two places (such as through a second drive letter) for two copies, so it
  can't send the only one to the Recycle Bin.
- When Windows isn't in English, the checks now find your backups, the Wi-Fi signal and what woke the PC.
- No more false warnings about Defender beside another antivirus, or about work-account certificates that Windows renews every day.
- The health score is fairer to big drives: 100 GB free is enough for all its points.
- A run no longer says "1 app" was updated when the lists of apps are off. The morning summary also shows after a run that only
  installed Windows updates or Android parts.
- Extra steps: Scoop names the apps it passed over because they were open; Azure CLI no longer warns each time; PowerShell 7
  modules are only installed again when there is a newer version; HP and Dell updates are reported right; Linux systems with
  zypper (openSUSE) or apk (Alpine) are updated too.
- A run that was cut off shows which step didn't finish, instead of one that seems to be working still.
- The window comes back at the same place and size when it opens again as administrator.
- Home's buttons show the shield too, the cleanup size in Settings says "at least" when some of it can't be measured, and bars
  and buttons that are off can be seen with high contrast.

## 1.12.3

- The Android SDK step no longer warns in every run that Google's update tool gets a successor, and names the parts it updated
  with the newest version of that tool too.

## 1.12.2

- After the window opened again as administrator, the icon by the clock and other starts couldn't reach it: a click there took
  seconds and opened a second window. They reach it now.
- The Android SDK step says which parts it updated, and the run no longer calls that "nothing new".

## 1.12.1

- The extra step "Android SDK" no longer fails when the kit's own update tool has an update: a copy of it does the work now.

## 1.12.0

- **The window opens without asking for admin rights.** Windows asks only when something needs them: a run, old driver versions,
  restore points, uninstalling, going back to an older version and the like. Those have a small shield. Reports, logs, the
  settings and the lists open without a question.
- After a Yes the window opens again at the same page, with what you had ticked, and doesn't ask again until you close it. After
  a No nothing changes. A run still asks once, and scheduled runs never ask.
- What starts with Windows only for you is switched without a question.
- "List everything", on Biggest files and What starts with Windows, also shows what only an administrator may see.
- The first time it opens on a PC, Windows still asks: your choices there can set up the schedule. An account that isn't
  an administrator is asked for one's password when the window opens, as before.

## 1.11.0

- **Runs are much shorter: steps that don't get in each other's way now run at the same time.** Nothing is installed before
  the restore point, the driver backup and the list of apps are done, two installers never run at once, and the cleanup
  still comes last. Your own steps run alone, as before.
- **New setting "Steps at the same time"** instead of the one for checks: automatic, or 1 for one after another. It's
  at most 2 on battery, or while you use the PC during a scheduled run.
- **Stopping a step, or its time limit, ends only what that step started**, and a step that crashes doesn't end the run.
- **Windows is searched for updates once per run** instead of twice. The PSWindowsUpdate module isn't needed any more; if you
  have it, it stays (`Uninstall-Module PSWindowsUpdate` removes it).
- **Faster on an SSD**: measuring folders takes about a third of the time, and deleting old temp files less than half. After a big
  cleanup, writing down what was removed takes under a second, and no longer close to a GB of memory.
- The run's window says it's done as soon as the report is there, and History shows how long a run really took.
- Windows updates that only wait for a restart are said as such, and their errors come in plain words. When Windows is
  installing something itself, the run waits for it, up to 10 minutes.
- **The cleanup checks each file's own dates right before deleting it.** In rare cases it could delete a new temp file.
- "Stop the run" says how many steps it stops.
- A cleanup that is stopped halfway leaves a list of what it had removed.
- Duplicate files over 2 GB are found too: they were skipped without a word. Folder sizes count files with very long paths.

## 1.10.0

- **A run no longer ends halfway because a window was reading its progress** at that moment. If an error does end one, it
  says so: in a notification, the morning summary and the history. Until now it just stopped.
- **Home says when a restart is waiting**, with a button to restart.
- **A run's window says about how many minutes are left.** At the end, what needs a look is on top, and it says what was
  updated and how long it took.
- **The morning summary no longer says "everything was already up to date"** when Windows was updated, a restart is
  waiting or something needs a look.
- Store apps that are ordinary programs, such as Viber, are no longer "waiting for the Store", which never updates those: it says
  to update them from their own menu.
- A warning when Windows threw away all restore points because they had too little space.
- Windows updates are counted right: virus definitions are said apart, and one that wasn't installed isn't counted.
- "Check for updates" no longer counts packages that a run leaves as they are.
- Stop the run also counts while the report is written: the PC then doesn't restart by itself.
- A check that ran out of time no longer leaves its programs running, and a changed clock no longer upsets the time limits.
- Smaller things: long lines in the step logs wrap, common winget errors are in words, "failed N runs in a row" only counts
  runs in a row, and apps that update themselves (such as Discord) are left to do so.

## 1.9.0

- **The windows open much faster**: the main window shows in about a third of a second, and settings, the tools and a
  run's window sooner too. They are a program of their own now, no longer PowerShell. They look and work the same.
- **Less memory** while a window is open, and a waiting morning summary takes about 15 MB.
- A run shows its progress on its icon in the taskbar.
- The question before something is deleted for good no longer opens behind the window.
- **A name with a curly apostrophe (Bob’s) in the settings** no longer makes the settings file unreadable.
- **The morning summary comes after a restart or a sign-out too**, not only if the PC stayed on (with the icon by the clock).
- A run that prints a lot no longer makes its window stop answering, and the last lines are always there.
- Two windows that save settings at the same time no longer lose each other's changes, and closing the settings stays
  open and says why when they can't be saved.
- Importing a file that isn't one with settings says so, instead of setting everything back to the standard.

## 1.8.0

- **The icon by the clock takes about 26 MB of memory instead of 160 MB**: it's a small program of its own now, no
  longer PowerShell. It looks and works the same. Once you've opened its panel it's
  about 60 MB. Windows may put the icon behind the arrow by the clock, as it's a new program to it: drag it back once.
- **After an update the icon is the new version at once**, instead of within 20 seconds.

## 1.7.0

- **Settings from the tray icon** open in the main window that is open already, not in a second one.
- **An open main window comes to the front at once** when you start the app again,
  or choose a tool in the tray icon's panel: nothing is loaded and Windows asks nothing.

## 1.6.0

- **One window**: the settings, step logs, unused apps, startup apps and all other tools open as pages of the main
  window, with the menu always at the left and the way back at the top (or Esc, or Alt+Left). Only a run, the first
  start and questions still have a window of their own.
- **Only one is open at a time**: the tray icon, links in reports and starting the app again bring the open window to the
  front, at the right page.
- **Opens faster**: the main window in about 1.8 seconds instead of 3, and a tool from there mostly in under half a second.
- **Settings**: a list of sections in words; Save stays on the page and says so; leaving with changes asks once.
- **Searches don't lock the window**: go anywhere meanwhile; leaving the page stops the search.
- Leaving "What starts with Windows" or "Extra steps" with changes not applied yet asks first.
- Unused apps without a known date no longer say "1 January 0001".

## 1.5.1

- **Extra steps work better**: the ones for Linux (WSL), Google Cloud, Azure, Composer and Android didn't work or got
  stuck. The Lenovo one no longer installs updates that restart the PC by themselves. New ones: Julia and MSYS2.
- **No step waits for an answer nobody can give**: a question ends at once instead of holding up the run.
- **Without winget, a run says your apps weren't looked at**, instead of "Everything went well".
- **Right numbers**: what Docker cleanup and small cleanups freed, folders that only seemed to grow, what is "usual" for
  a step, and an app update that was listed three times.
- **Shorter runs**: npm's cache is checked once a month, and the end of a run is faster.
- **The Update page shows a step as soon as you switch it on**, and says what is wrong with a step of your own.
- **Safer**: steps of your own that other programs could change are left out, the PC isn't restarted while a new
  version is being installed, and the support bundle hides mail addresses and other accounts.
- **Clearer when someone else's password or schedule is used** on the PC, and other texts put right.

## 1.5.0

- **Extra steps, each with a switch** (Update, Extra steps): the app finds tools on your PC that it can update too, such
  as Scoop, Rust, Office, and Dell, Lenovo or HP drivers. They stay off until you switch them on.
- **Programs to update yourself** (Update): what no run can update, with a link to the maker's page when there is one.
- **Steps of your own** (Update): a folder for them that updates of this tool leave alone.

## 1.4.2

- **The taskbar shows Update Windows' own icon**, no longer Windows PowerShell's, also while a run is going.

## 1.4.1

- **Runs leave optional and preview updates alone**, as Windows does. The step "Optional updates" still lists them, and
  you can install them in Windows' settings: Windows Update, Advanced options, Optional updates.

## 1.4.0

- **Apps with é, ®, … or Chinese letters in their name are updated again.** In 1.3.0 winget's list was read wrongly
  when it had one: that app, or all of them, could be skipped.
- **An update that takes too long no longer spoils the run.** The winget step starts no new app when most of its time is
  gone, and the next run does the rest. It can take 3 hours now. A stopped run is shown as stopped, not as failed.
- **Safer deleting.** A duplicate only goes when it's the same as the copy you keep, compared from beginning to end.
  Links to other folders are never followed, and the temporary files are only cleaned in a folder that's meant for them.
- **Your settings can't get lost.** A settings file with a typing mistake is kept as a copy when you save, and a run
  doesn't start while it can't be read. An open settings window no longer undoes what the menu saved meanwhile, and the
  schedule uses the time you saved last.
- **Home is honest about what it doesn't know.** It no longer says "Everything is fine" before the security checks have
  run once, and it says so when the schedule is switched off in Windows. Protection that's off now halves the security
  part of the health score, so your score can drop once.
- **Restart now works when a restart was already planned**, and "Don't restart now" cancels a planned one.
- **Repairing Gaming Services** first checks that the Store answers, and can install it when it's missing.
- **Uninstalling an app no longer freezes the window.** Going back to an older PowerShell module now really does.
- **Easier with the keyboard and a screen reader**: switches and ticks work and are said aloud, and long messages scroll.
  The mouse wheel no longer changes a setting while you scroll past it.
- The support bundle also hides your name in links and the name of your Wi-Fi, and can be made during a run.

## 1.3.0

- **Clean up now works when the disk is full**, when it's needed most. Before, it was cancelled for lack of space. It also
  says what it deletes, and asks first.
- **Fewer riddles.** Warnings no longer ask you to type commands. A step's log opens at its first warning, with a button
  to run the step again, or to open the place in Windows that fixes it.
- **The search knows everyday words**, like slow, disk full, undo or phone, and finds the steps too.
- **Scheduled runs are cut off less.** Unplugging the charger no longer ends one, sleep no longer counts towards a step's
  time limit, and a PC that just woke up gets time to connect.
- **winget failing is no longer reported as nothing to update**, and its list is read in more languages.
- **PCs without Python** get their app lists, What changed and Go back again.
- **Safer as administrator.** Cleanup can't be led to files elsewhere by a swapped folder, and modules in your Documents no longer
  come first. An unfinished download of a new version is never installed.
- **More private.** A mistake in the settings file no longer puts a private address in the logs, and the support bundle leaves out
  your user name, the PC's name and passwords in commands.
- Restore points: a PC that allows them more space than the default keeps it.
- Old driver versions start unticked. What starts with Windows is on the Clean up page.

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
