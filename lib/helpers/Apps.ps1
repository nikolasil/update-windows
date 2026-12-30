# Step helpers (loaded by lib\StepHelpers.ps1). Apps: self-update, unused apps, reinstalling from app lists, step logs, leftovers of uninstalled apps.

# ----- Self-update (steps\005-self-update.ps1) -----

# What to do about newer versions of this script on GitHub: @{ Action = 'none', 'pull' or 'tell';
# Note }. $Behind: commits on GitHub this copy doesn't have; $Ahead: the other way round; $Changed:
# files here were edited; $Setting: SelfUpdate.
function Get-SelfUpdatePlan([int]$Behind, [int]$Ahead, [bool]$Changed, [string]$Setting) {
    if ($Behind -le 0) { return @{ Action = 'none'; Note = 'up to date' } }
    $what = "$Behind newer commit(s) on GitHub"
    if ($Setting -ne 'pull') { return @{ Action = 'tell'; Note = "$what - run 'git pull' in the script's folder to get them" } }
    if ($Changed) { return @{ Action = 'tell'; Note = "$what, not pulled: files in the script's folder were changed" } }
    if ($Ahead -gt 0) { return @{ Action = 'tell'; Note = "$what, not pulled: this copy has $Ahead commit(s) GitHub doesn't" } }
    @{ Action = 'pull'; Note = "updated with $what; used from the next run" }
}

# ----- Unused apps (steps\845-unused-apps.ps1) -----

# When Windows last started each program, from its Prefetch files: @{ Times = exe name (upper case)
# (its first 29 letters) -> time; Since = the oldest file's time, as far back as it can tell }. Needs admin rights; empty
# when Prefetch is off.
function Get-ProgramLastRunTimes([string]$Folder = (Join-Path $env:SystemRoot 'Prefetch')) {
    $times = @{}; $since = $null
    foreach ($f in @(Get-ChildItem -LiteralPath $Folder -Filter '*.pf' -File -ErrorAction SilentlyContinue)) {
        if ($f.Name -notmatch '^(.+)-[0-9A-F]{8}\.pf$') { continue }   # (the name's first 29 letters only)
        $exe = $Matches[1].ToUpperInvariant()
        if (-not $times.ContainsKey($exe) -or $f.LastWriteTime -gt $times[$exe]) { $times[$exe] = $f.LastWriteTime }
        if (-not $since -or $f.LastWriteTime -lt $since) { $since = $f.LastWriteTime }
    }
    @{ Times = $times; Since = $since }
}

# Installed programs with their folder: Name, Folder, Bytes (Windows' estimate; 0 if none), Installed
# ([datetime] or $null), Uninstall (the command that uninstalls it) and Key (its registry key).
function Get-InstalledProgramFolders {
    $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    $skip = @($env:SystemRoot, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:SystemDrive + '\') | ForEach-Object { "$_".TrimEnd('\') }
    Get-ItemProperty $keys -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -and -not $_.SystemComponent -and $_.InstallLocation } |
        Sort-Object DisplayName -Unique | ForEach-Object {
            $folder = "$($_.InstallLocation)".Trim('"', ' ').TrimEnd('\')
            if ($folder -in $skip -or -not (Test-Path -LiteralPath $folder -PathType Container)) { return }
            $installed = $null
            if ("$($_.InstallDate)" -match '^(\d{4})(\d{2})(\d{2})$') { try { $installed = Get-Date -Year $Matches[1] -Month $Matches[2] -Day $Matches[3] } catch { } }
            [pscustomobject]@{ Name = $_.DisplayName; Folder = $folder; Bytes = [double]$_.EstimatedSize * 1KB; Installed = $installed
                               Uninstall = "$($_.UninstallString)"; Key = "$($_.PSPath)" }
        }
}

# Whether an app stays off the unused apps list: runtimes, shell extensions and anti-cheat services
# (nobody opens those), and the apps $Ignore (UnusedAppsIgnore) names, whole or in part.
function Test-UnusedAppIgnored([string]$Name, [string[]]$Ignore) {
    if ($Name -match '(?i)redistributable|\bruntime\b|shell extension|anti-?cheat') { return $true }
    [bool]@($Ignore | Where-Object { "$_".Trim() -and $Name -like "*$("$_".Trim())*" }).Count
}

# The apps ($Apps: Name, Exes (file names), Bytes, Installed, Uninstall, Key) none of whose programs
# ran in the last $Days days, biggest first: Name, LastUsed ($null: not since $Since), Bytes,
# Uninstall, Key. Apps installed within $Days, with no programs, that can't be told apart from "not
# seen yet", or that Test-UnusedAppIgnored leaves out ($Ignore) are left out.
function Select-UnusedApps($Apps, [hashtable]$Times, $Since, [int]$Days, [datetime]$Now = (Get-Date), [string[]]$Ignore = @()) {
    $cutoff = $Now.AddDays(-$Days)
    @(foreach ($a in @($Apps)) {
        $exes = @($a.Exes)
        if (-not $exes.Count) { continue }
        if (Test-UnusedAppIgnored $a.Name $Ignore) { continue }
        if ($a.Installed -and $a.Installed -gt $cutoff) { continue }
        $last = $exes | ForEach-Object { $k = "$_".ToUpperInvariant(); $Times[$k.Substring(0, [math]::Min(29, $k.Length))] } | Where-Object { $_ } | Sort-Object | Select-Object -Last 1
        if ($last -and $last -gt $cutoff) { continue }
        if (-not $last -and (-not $Since -or $Since -gt $cutoff)) { continue }
        [pscustomobject]@{ Name = $a.Name; LastUsed = $last; Bytes = [double]$a.Bytes; Uninstall = $a.Uninstall; Key = $a.Key }
    }) | Sort-Object Bytes -Descending
}

# The list the Unused apps step saved for the menu (state\unused-apps.json): @{ Run; Days; Since;
# Apps (Name, Bytes, LastUsed, Uninstall, Key) }, or $null.
function Read-UnusedAppsState([string]$Root) {
    try { $s = Get-Content -LiteralPath (Join-Path $Root 'state\unused-apps.json') -Raw -ErrorAction Stop | ConvertFrom-Json } catch { return $null }
    @{ Run = "$($s.Run)"; Days = [int]$s.Days; Since = "$($s.Since)"; Apps = @($s.Apps | Where-Object { $_ }) }
}

function Save-UnusedAppsState([string]$Root, [hashtable]$State) {
    $dir = Join-Path $Root 'state'
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    ConvertTo-Json -InputObject ([pscustomobject]@{ Run = $State.Run; Days = $State.Days; Since = $State.Since; Apps = @($State.Apps) }) -Depth 4 |
        Set-Content -LiteralPath (Join-Path $dir 'unused-apps.json') -Encoding UTF8
}

# An app's uninstall command as the registry has it now (the saved list can be old, and any program can change it):
# @{ Text; User (installed for you only, so any program of yours can change that too) }; $null when the app isn't there.
function Get-CurrentUninstall($App) {
    if ("$($App.Key)" -notmatch '^Microsoft\.PowerShell\.Core\\Registry::(HKEY_LOCAL_MACHINE|HKEY_CURRENT_USER)\\SOFTWARE\\(WOW6432Node\\)?Microsoft\\Windows\\CurrentVersion\\Uninstall\\[^\\]+\z') { return $null }
    $user = $Matches[1] -eq 'HKEY_CURRENT_USER'
    $now = Get-ItemProperty -LiteralPath $App.Key -ErrorAction SilentlyContinue
    if (-not $now -or "$($now.DisplayName)" -ne "$($App.Name)") { return $null }
    @{ Text = "$($now.UninstallString)"; User = $user }
}

# How to run an app's uninstall command (from the registry): @{ Url } for a link such as
# steam://uninstall/123, otherwise @{ File; Arguments }; Windows Installer's "/I{...}" (which opens
# the repair screen in some apps) becomes "/X{...}". $null for an empty command.
function ConvertTo-UninstallCommand([string]$Text) {
    $t = "$Text".Trim()
    if (-not $t) { return $null }
    if ($t -match '^[a-zA-Z][a-zA-Z0-9+.-]*://') { return @{ Url = $t } }
    if ($t -match '(?i)msiexec(\.exe)?"?\s+/[IX]\s*(\{[0-9A-F-]+\})') { return @{ File = 'msiexec.exe'; Arguments = "/X$($Matches[2])" } }
    if ($t -match '^"([^"]+)"\s*(.*)$') { return @{ File = $Matches[1]; Arguments = $Matches[2] } }
    if ($t -match '(?i)^(.+?\.exe)(\s+(.*))?$') { return @{ File = $Matches[1]; Arguments = "$($Matches[3])" } }
    @{ File = $t; Arguments = '' }
}

# ----- Reinstalling from a run's app lists (the menu) -----

# Whether a package's name and version are only made of what names and versions are made of: they go into a command
# that runs as administrator, and any program can change the lists they come from.
function Test-PackageText([string]$Name, [string]$Version) { $Name -match '^[@\w][\w./+-]*\z' -and (-not $Version -or $Version -match '^\w[\w.+~!-]*\z') }

# The commands that install what a saved app list folder ($Dir, before or after) holds: @{ Source;
# Count; Command; LeftOut (how many have an odd name or version) } per list. $SameVersions: the versions from then; otherwise the newest.
function Get-ReinstallCommands([string]$Dir, [bool]$SameVersions) {
    $file = { param($n) Join-Path $Dir $n }
    $q = { param($s) "'$($s -replace "'", "''")'" }
    $good = { param($list) @($list.Keys | Where-Object { Test-PackageText $_ $(if ($SameVersions) { "$($list[$_])" }) } | Sort-Object) }
    if (Test-Path -LiteralPath (& $file 'winget.json')) {
        $n = @((Read-AppList (& $file 'winget.json')).Keys).Count
        @{ Source = 'winget'; Count = $n; Command = "winget import -i $(& $q (& $file 'winget.json')) --ignore-unavailable --accept-package-agreements --accept-source-agreements$(if (-not $SameVersions) { ' --ignore-versions' })" }
    }
    if (Test-Path -LiteralPath (& $file 'chocolatey.config')) {
        $list = Read-AppList (& $file 'chocolatey.config')
        # Not the file itself: it can name other places to install from.
        $names = @(& $good $list)
        $cmd = if ($SameVersions) { @($names | ForEach-Object { "choco install $_ --version $($list[$_]) -y" }) -join "`n" } else { "choco install $($names -join ' ') -y" }
        $n = $names.Count
        if ($n) { @{ Source = 'Chocolatey'; Count = $n; Command = $cmd; LeftOut = $list.Count - $n } }
    }
    if (Test-Path -LiteralPath (& $file 'npm-global.json')) {
        $list = Read-AppList (& $file 'npm-global.json')
        $all = @($list.Keys | Where-Object { $_ -notin 'npm', 'corepack' })
        $names = @(& $good $list | Where-Object { $all -contains $_ })
        if ($names.Count) { @{ Source = 'npm'; Count = $names.Count; LeftOut = $all.Count - $names.Count; Command = 'npm install -g ' + (@($names | ForEach-Object { if ($SameVersions) { "$_@$($list[$_])" } else { $_ } }) -join ' ') } }
    }
    if (Test-Path -LiteralPath (& $file 'vscode-extensions.txt')) {
        $list = Read-AppList (& $file 'vscode-extensions.txt')
        $ids = @(& $good $list)
        if ($ids.Count) { @{ Source = 'VS Code extensions'; Count = $ids.Count; LeftOut = $list.Count - $ids.Count; Command = (@($ids | ForEach-Object { "code --install-extension $(if ($SameVersions) { "$_@$($list[$_])" } else { $_ }) --force" }) -join "`n") } }
    }
    foreach ($pip in @(Get-ChildItem -LiteralPath $Dir -Filter 'pip-*.txt' -File -ErrorAction SilentlyContinue | Sort-Object Name)) {
        $version = $pip.BaseName -replace '^pip-', ''
        if ($version -notmatch '^\d+\.\d+t?(-\w+)?\z') { continue }
        $list = Read-AppList $pip.FullName
        $all = @($list.Keys | Where-Object { $_ -notin 'pip', 'setuptools', 'wheel' })
        $names = @($all | Where-Object { Test-PackageText $_ $(if ($SameVersions) { "$($list[$_])" }) } | Sort-Object)
        if (-not $names.Count) { continue }
        $cmd = "py -$version -m pip install $(@($names | ForEach-Object { if ($SameVersions) { "$_==$($list[$_])" } else { $_ } }) -join ' ')"
        @{ Source = "pip (Python $version)"; Count = $names.Count; Command = $cmd; LeftOut = $all.Count - $names.Count }
    }
    if (Test-Path -LiteralPath (& $file 'powershell-modules.txt')) {
        $list = Read-AppList (& $file 'powershell-modules.txt')
        $names = @(& $good $list)
        if ($names.Count) { @{ Source = 'PowerShell modules'; Count = $names.Count; LeftOut = $list.Count - $names.Count; Command = (@($names | ForEach-Object { "Install-Module $_$(if ($SameVersions) { " -RequiredVersion $($list[$_])" }) -Force -AllowClobber" }) -join "`n") } }
    }
}

# ----- Step logs (the menu) -----

# The steps with logs in $LogRoot, by name: @{ Step; Files (newest first) }. Report, app list,
# backup and state folders aren't steps.
function Get-StepLogs([string]$LogRoot) {
    $notSteps = 'Report', 'App lists', 'Driver backups', 'state', 'Summary', 'Monthly', 'Cleanup records', 'pip'
    @(foreach ($d in Get-ChildItem -LiteralPath $LogRoot -Directory -ErrorAction SilentlyContinue | Where-Object { $notSteps -notcontains $_.Name } | Sort-Object Name) {
        # (There are some 50 folders: Get-ChildItem takes three times as long. It does go on after one it can't read.)
        $files = try { $d.GetFiles('*.log', 'AllDirectories') } catch { Get-ChildItem -LiteralPath $d.FullName -Recurse -File -Filter '*.log' -ErrorAction SilentlyContinue }
        $files = @($files | Sort-Object Name -Descending)
        if ($files.Count) { @{ Step = $d.Name; Files = @(foreach ($f in $files) { $f.FullName }) } }
    })
}

# The lines of a log that contain $Filter (case ignored; all of them without one).
function Select-LogLines([string[]]$Lines, [string]$Filter) {
    if (-not "$Filter".Trim()) { return @($Lines) }
    $f = $Filter.Trim()
    @($Lines | Where-Object { "$_".IndexOf($f, [StringComparison]::OrdinalIgnoreCase) -ge 0 })
}

# ----- Leftovers of uninstalled apps (steps\846-leftovers.ps1) -----

# A program's name with the version in it as #: "7-Zip # (x64)".
function Hide-NameVersion([string]$Name) { $Name -replace '\d+(\.\d+)+', '#' }

# The programs in the saved app lists (update-logs\App lists\...\installed-programs.csv) that
# aren't in $Installed (names) any more: Name, Publisher, LastSeen (the run folder's name).
function Get-UninstalledPrograms([string]$LogRoot, [string[]]$Installed) {
    # Also when only the version in its name is another one ("7-Zip 26.06 (x64)").
    $now = @{}; foreach ($n in @($Installed)) { if ($n) { $now[$n] = $true; $now[(Hide-NameVersion $n)] = $true } }
    $seen = @{}
    foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $LogRoot 'App lists') -Recurse -File -Filter 'installed-programs.csv' -ErrorAction SilentlyContinue | Sort-Object { $_.Directory.Parent.Name }, { $_.Directory.Name })) {
        foreach ($row in @(Import-Csv -LiteralPath $f.FullName -ErrorAction SilentlyContinue)) {
            if ($row.DisplayName -and -not $now.ContainsKey($row.DisplayName) -and -not $now.ContainsKey((Hide-NameVersion $row.DisplayName))) {
                $seen[$row.DisplayName] = [pscustomobject]@{ Name = $row.DisplayName; Publisher = "$($row.Publisher)"; LastSeen = $f.Directory.Parent.Name }
            }
        }
    }
    @($seen.Values | Sort-Object Name)
}

# The folders ($Folders: Path, Name) left behind by uninstalled programs ($Gone: Name), the ones
# whose name matches the program's (ConvertTo-ProductKey words, at least 4 letters) and no installed
# program's ($Installed: names and install folders): Path, App.
function Select-LeftoverFolders($Folders, $Gone, [string[]]$Installed) {
    $key = { param($s) (ConvertTo-ProductKey "$s") -replace ' ', '' }
    $inUse = @{}
    foreach ($i in @($Installed)) { if ($i) { $k = & $key (Split-Path "$i" -Leaf); if ($k) { $inUse[$k] = $true } } }
    $goneKeys = @(foreach ($g in @($Gone)) { $k = & $key $g.Name; if ($k.Length -ge 4) { @{ Key = $k; Name = $g.Name } } })
    # Every folder an installed program's path goes through: the maker's own ("JetBrains") holds its other programs too.
    $paths = @($Installed | Where-Object { "$_" -match '^[A-Za-z]:\\' })
    $parts = @{}; foreach ($p in $paths) { foreach ($n in @("$p" -split '\\' | Select-Object -Skip 1)) { if ($n) { $parts[$n] = $true } } }
    @(foreach ($f in @($Folders)) {
        $under = $f.Path.TrimEnd('\') + '\'
        if ($parts.ContainsKey("$($f.Name)") -or @($paths | Where-Object { "$_\".StartsWith($under, [StringComparison]::OrdinalIgnoreCase) }).Count) { continue }
        $fk = & $key $f.Name
        if ($fk.Length -lt 4 -or $inUse.ContainsKey($fk)) { continue }
        # An installed program whose name starts with the folder's (e.g. "Adobe" for Adobe Reader), or the other way round.
        if (@($inUse.Keys | Where-Object { $_.StartsWith($fk) -or ($_.Length -ge 4 -and $fk.StartsWith($_)) }).Count) { continue }
        $match = $goneKeys | Where-Object { $_.Key -eq $fk -or $_.Key.StartsWith($fk) -or $fk.StartsWith($_.Key) } | Select-Object -First 1
        if ($match) { [pscustomobject]@{ Path = $f.Path; App = $match.Name } }
    })
}

# The folders where apps keep their files: yours (AppData), everyone's (ProgramData) and Program Files.
function Get-AppDataFolders {
    foreach ($root in @($env:APPDATA, $env:LOCALAPPDATA, $env:ProgramData, $env:ProgramFiles, ${env:ProgramFiles(x86)}) | Where-Object { $_ } | Select-Object -Unique) {
        Get-ChildItem -LiteralPath $root -Directory -Force -ErrorAction SilentlyContinue |
            Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) } |
            ForEach-Object { [pscustomobject]@{ Path = $_.FullName; Name = $_.Name } }
    }
}

# The size of everything in a folder (what it can read), in bytes.
function Get-FolderBytes([string]$Path) {
    [double](Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
}
