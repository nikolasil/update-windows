# Changes

What's new in each version, newest first. The release on GitHub shows its version's part. Versions are
`major.minor.patch`: patch for fixes, minor for something new, major for a change that needs your attention.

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
