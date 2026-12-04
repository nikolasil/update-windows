# Helpers available inside every step (each step runs in its own runspace, which loads this file)
# and in update.ps1 itself. Keep this file free of side effects: it should only define functions.

# True when a command (program, cmdlet or function) with this name exists.
function Test-Tool([string]$Name) {
    [bool](Get-Command $Name -ErrorAction SilentlyContinue)
}

# True when Windows says a restart is needed to finish installing updates.
function Test-RestartPending {
    $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending',
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
    [bool]($keys | Where-Object { Test-Path $_ })
}

# What is waiting for a restart, read from the registry: @{ WindowsUpdate; Servicing; Installer;
# Renamed (bool each); FileRenames (the files waiting to be replaced or deleted) }.
function Get-RestartPendingState {
    $sm = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name PendingFileRenameOperations -ErrorAction SilentlyContinue
    $active = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\ComputerName\ActiveComputerName' -ErrorAction SilentlyContinue).ComputerName
    $next = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\ComputerName\ComputerName' -ErrorAction SilentlyContinue).ComputerName
    @{
        WindowsUpdate = Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
        Servicing     = Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'
        Installer     = [bool](Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Updates' -Name UpdateExeVolatile -ErrorAction SilentlyContinue).UpdateExeVolatile
        Renamed       = [bool]($active -and $next -and $active -ne $next)
        FileRenames   = @($sm.PendingFileRenameOperations)
    }
}

# Why a restart is pending, in words, from Get-RestartPendingState: one line per reason, none when
# nothing is waiting. The files waiting to be replaced are named (the first 3).
function Get-RestartPendingReasons([hashtable]$State = (Get-RestartPendingState)) {
    if ($State.WindowsUpdate) { 'Windows Update installed updates that finish on restart' }
    if ($State.Servicing) { 'Windows components (servicing) are part-way installed' }
    if ($State.Installer) { 'an app installer asked for a restart' }
    if ($State.Renamed) { 'the computer was renamed' }
    # Pairs of (file, new name or empty = delete); the paths start with \??\.
    $files = @(for ($i = 0; $i -lt @($State.FileRenames).Count; $i += 2) {
        $f = "$(@($State.FileRenames)[$i])" -replace '^\\\?\?\\', '' -replace '^\*\d+', ''
        if ($f.Trim()) { Split-Path $f -Leaf }
    })
    if ($files.Count) {
        $names = @($files | Select-Object -Unique)
        "$($files.Count) file(s) are waiting to be replaced or deleted ($(($names | Select-Object -First 3) -join ', ')$(if ($names.Count -gt 3) { ', ...' }))"
    }
}

# Sets the short note shown next to the step in the summary, e.g. "5 updated".
# It works by writing a marker line to the step's output, so call it as a plain
# statement (don't assign or pipe its result). The last note a step sets wins.
function Set-StepNote([string]$Text) {
    "##note: $Text"   # the marker Invoke-Step looks for (lib\Runner.ps1)
}

# Records a measurement for update-logs\trends.csv, charted in History.html, e.g.
# Set-StepTrend 'Drive wear %' 'Samsung SSD 990' 3. Like Set-StepNote, call it as a plain statement.
function Set-StepTrend([string]$Measure, [string]$Item, [double]$Value) {
    $m = $Measure -replace '\|', '/'; $i = $Item -replace '\|', '/'
    "##trend: $m|$i|$($Value.ToString([Globalization.CultureInfo]::InvariantCulture))"
}

# Windows PowerShell 5.1 may default to old TLS versions that the PowerShell Gallery refuses.
function Enable-Tls12 {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
}

# Arguments every unattended winget install/upgrade needs.
function Get-WingetArgs {
    '--accept-source-agreements', '--accept-package-agreements', '--silent', '--disable-interactivity'
}

# The Store apps waiting for the Store (rows of ConvertFrom-WingetTable, $Behind), each with Since:
# the day it was first seen waiting, kept from $Old (the list saved last time). Apps no longer
# behind are dropped.
function Merge-StoreWaiting($Old, $Behind, [datetime]$Now = (Get-Date)) {
    $since = @{}
    foreach ($o in @($Old | Where-Object { $_ })) { $since["$($o.Id)"] = "$($o.Since)" }
    foreach ($b in @($Behind | Where-Object { $_ })) {
        [pscustomobject]@{
            Name = "$($b.Name)"; Id = "$($b.Id)"; Version = "$($b.Version)"; Available = "$($b.Available)"
            Since = $(if ($since["$($b.Id)"]) { $since["$($b.Id)"] } else { $Now.ToString('yyyy-MM-dd') })
        }
    }
}

# The rows of a table winget prints (winget upgrade, winget list): Name, Id, Version, Available,
# cut at the header's column starts. Lines before the header and after the table are left out.
function ConvertFrom-WingetTable([string[]]$Lines) {
    $all = @($Lines | ForEach-Object { "$_" -replace '^.*\r', '' })   # progress spinners end in \r
    $h = -1
    for ($i = 0; $i -lt $all.Count; $i++) { if ($all[$i] -match '^Name\s+Id\s+Version') { $h = $i; break } }
    if ($h -lt 0) { return }
    $head = $all[$h]
    $cols = @('Name', 'Id', 'Version', 'Available', 'Source') | Where-Object { $head -match "\b$_\b" } |
        ForEach-Object { @{ Name = $_; Start = $head.IndexOf($_) } } | Sort-Object { $_.Start }
    for ($i = $h + 1; $i -lt $all.Count; $i++) {
        $line = $all[$i]
        if ($line -match '^-{5,}') { continue }
        if (-not $line.Trim() -or $line -match '^\d+ (upgrades?|packages?) ') { break }
        $row = [ordered]@{}
        for ($c = 0; $c -lt $cols.Count; $c++) {
            $from = $cols[$c].Start
            $to = if ($c + 1 -lt $cols.Count) { $cols[$c + 1].Start } else { $line.Length }
            $row[$cols[$c].Name] = if ($line.Length -gt $from) { $line.Substring($from, [math]::Min($to, $line.Length) - $from).Trim() } else { '' }
        }
        [pscustomobject]$row
    }
}

# Every installed Python: version -> python.exe (through the py launcher, or just 'python' without it).
function Get-Pythons {
    $pythons = [ordered]@{}
    if (Test-Tool py) {
        foreach ($line in (py -0p 2>$null)) {
            if ($line -match '^\s*-V:(\S+)\s+\*?\s*(.+\.exe)\s*$') { $pythons[$Matches[1]] = $Matches[2].Trim() }
        }
    }
    if (-not $pythons.Count -and (Test-Tool python)) {
        $pythons[(python -c "import sys; print('%d.%d' % sys.version_info[:2])").Trim()] = (Get-Command python).Source
    }
    $global:LASTEXITCODE = 0
    $pythons
}

# Splatting parameters for PSWindowsUpdate's Get-/Install-WindowsUpdate from the settings
# (WindowsUpdateSkipDrivers, WindowsUpdateSkipKBs).
function Get-WindowsUpdateFilter {
    $filter = @{}
    if ($Settings.WindowsUpdateSkipDrivers) { $filter.NotCategory = 'Drivers' }
    $kbs = @($Settings.WindowsUpdateSkipKBs | Where-Object { $_ } | ForEach-Object { "$_" -replace '^KB', '' })
    if ($kbs.Count) { $filter.NotKBArticleID = $kbs }
    $filter
}

# Saves lists of what is installed into $Dir (one file per source) and returns the sources saved.
# Compare-AppLists (lib\Report.ps1) reads them back. To reinstall apps: winget import -i winget.json
function Save-AppLists([string]$Dir) {
    New-Item -ItemType Directory -Force -Path $Dir | Out-Null
    $saved = @()
    $file = { param($name) Join-Path $Dir $name }

    if (Test-Tool winget) {
        # Packages winget can't reinstall are listed as messages; the file still has the rest.
        winget export -o (& $file 'winget.json') --include-versions --accept-source-agreements --disable-interactivity | Out-Null
        if ($LASTEXITCODE -eq 0) { $saved += 'winget' }
    }
    if (Test-Tool choco) {
        choco export (& $file 'chocolatey.config') --include-version-numbers | Out-Null
        if ($LASTEXITCODE -eq 0) { $saved += 'Chocolatey' }
    }
    if (Test-Tool npm) {
        npm ls -g --depth=0 --json 2>$null | Set-Content -LiteralPath (& $file 'npm-global.json') -Encoding UTF8
        $saved += 'npm'
    }
    if (Test-Tool code) {
        code --list-extensions --show-versions 2>$null | Set-Content -LiteralPath (& $file 'vscode-extensions.txt') -Encoding UTF8
        $saved += 'VS Code'
    }
    $pythons = Get-Pythons
    foreach ($v in $pythons.Keys) {
        & $pythons[$v] -m pip list --format=freeze --disable-pip-version-check 2>$null | Set-Content -LiteralPath (& $file "pip-$v.txt") -Encoding UTF8
    }
    if ($pythons.Count) { $saved += 'pip' }
    $modules = @(Get-InstalledModule -ErrorAction SilentlyContinue)
    if ($modules.Count) {
        $modules | ForEach-Object { "$($_.Name) $($_.Version)" } | Set-Content -LiteralPath (& $file 'powershell-modules.txt') -Encoding UTF8
        $saved += 'PowerShell modules'
    }
    $appx = @(Get-AppxPackage -ErrorAction SilentlyContinue | Where-Object { -not $_.IsFramework -and $_.SignatureKind -eq 'Store' })
    if ($appx.Count) {
        $appx | Sort-Object Name -Unique | ForEach-Object { "$($_.Name) $($_.Version)" } | Set-Content -LiteralPath (& $file 'store-apps.txt') -Encoding UTF8
        $saved += 'Store apps'
    }
    # Every installed program Windows knows about (includes ones no package manager handles).
    $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    Get-ItemProperty $keys -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -and -not $_.SystemComponent } |
        Sort-Object DisplayName -Unique |
        Select-Object DisplayName, DisplayVersion, Publisher |
        Export-Csv -LiteralPath (& $file 'installed-programs.csv') -NoTypeInformation -Encoding UTF8
    $saved += 'installed programs'

    $global:LASTEXITCODE = 0
    $saved
}

# When Microsoft stops sending security updates for this Windows version, or $null if unknown.
# Windows 11 yearly releases (YYH2) get 24 months (Home, Pro) or 36 months (Enterprise, Education),
# ending on the second Tuesday of October; 23H2 was the exception, ending in November.
# Windows 10 ended on 14 October 2025 (later only with paid Extended Security Updates).
function Get-WindowsSupportEnd([int]$Build, [string]$DisplayVersion, [string]$EditionID) {
    if ($Build -lt 22000) { return [datetime]'2025-10-14' }
    if ($DisplayVersion -notmatch '^(\d{2})H2$') { return $null }
    $released = 2000 + [int]$Matches[1]
    $long = $EditionID -match '^(Enterprise|Education|IoTEnterprise)'
    if ($DisplayVersion -eq '23H2') { return $(if ($long) { [datetime]'2026-11-10' } else { [datetime]'2025-11-11' }) }
    $year = $released + $(if ($long) { 3 } else { 2 })
    # Second Tuesday of October.
    $first = [datetime]::new($year, 10, 1)
    $first.AddDays((([int][DayOfWeek]::Tuesday - [int]$first.DayOfWeek + 7) % 7) + 7)
}

function Format-Size([double]$Bytes) {
    if ($Bytes -ge 1GB) { '{0:N1} GB' -f ($Bytes / 1GB) } else { '{0:N0} MB' -f ($Bytes / 1MB) }
}

# ----- What "Disk cleanup" (steps\900-disk-cleanup.ps1) cleans -----

# The text of a cleanup record: $Items are @{ Group; Path; Bytes ($null when not known) }, listed by
# group, biggest first, after a total per group.
function Format-CleanupRecord($Items, [string]$Summary, [datetime]$When = (Get-Date)) {
    # Not @($Items): on a List Windows PowerShell fails with "Argument types do not match".
    $rows = @($Items | ForEach-Object { $_ })
    "Disk cleanup on $($When.ToString('yyyy-MM-dd HH:mm'))$(if ($Summary) { " - $Summary" })"
    if (-not $rows.Count) { ''; 'Nothing was removed.'; return }
    foreach ($g in @($rows | Group-Object Group)) {
        $known = @($g.Group | Where-Object { $null -ne $_.Bytes })
        $sum = ($known | ForEach-Object { [double]$_.Bytes } | Measure-Object -Sum).Sum
        ''
        "$($g.Name): $($g.Count) item(s)$(if ($known.Count) { ", $(Format-Size $sum)" })"
        foreach ($r in @($g.Group | Sort-Object { if ($null -eq $_.Bytes) { -1 } else { [double]$_.Bytes } } -Descending)) {
            "  $(if ($null -ne $r.Bytes) { (Format-Size $r.Bytes).PadLeft(10) } else { ''.PadLeft(10) })  $($r.Path)"
        }
    }
}

# Saves the record of a cleanup in update-logs\Cleanup records\<month>\<date>_<time>.txt (kept as
# long as the logs); returns its path.
function Save-CleanupRecord($Items, [string]$Summary) {
    $now = Get-Date
    $dir = Join-Path $LogRoot "Cleanup records\$($now.ToString('yyyy-MM'))"
    try {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        $file = Join-Path $dir "$($now.ToString('yyyy-MM-dd_HHmmss')).txt"
        Format-CleanupRecord $Items $Summary $now | Set-Content -LiteralPath $file -Encoding UTF8
        $file
    } catch { $null }
}

# The saved cleanup records, newest first: @{ When; Path }.
function Get-CleanupRecords([string]$Root = $LogRoot) {
    @(Get-ChildItem -LiteralPath (Join-Path $Root 'Cleanup records') -Recurse -File -Filter '*.txt' -ErrorAction SilentlyContinue |
        Sort-Object Name -Descending | ForEach-Object {
            [pscustomobject]@{ When = [datetime]::ParseExact($_.BaseName, 'yyyy-MM-dd_HHmmss', $null); Path = $_.FullName }
        })
}

# The folders it removes old files from, by what they hold.
function Get-CleanupPaths {
    [ordered]@{
        'Temp files'                    = @($env:TEMP, (Join-Path $env:SystemRoot 'Temp'))
        'Windows Update downloads'      = @(Join-Path $env:SystemRoot 'SoftwareDistribution\Download')
        'Crash dumps and error reports' = @(
            (Join-Path $env:LOCALAPPDATA 'CrashDumps'), (Join-Path $env:SystemRoot 'Minidump'), (Join-Path $env:SystemRoot 'MEMORY.DMP'),
            (Join-Path $env:ProgramData 'Microsoft\Windows\WER\ReportArchive'), (Join-Path $env:ProgramData 'Microsoft\Windows\WER\ReportQueue'))
    }
}

# Package manager download caches: Cleared = whether it empties the cache (if ClearPackageCaches);
# npm's is only checked ("npm cache verify" drops what's no longer needed).
function Get-PackageCachePaths {
    @(
        @{ Name = 'pip cache'; Path = Join-Path $env:LOCALAPPDATA 'pip\Cache'; Cleared = $true }
        @{ Name = 'npm cache'; Path = Join-Path $env:LOCALAPPDATA 'npm-cache'; Cleared = $false }
        @{ Name = 'Yarn cache'; Path = Join-Path $env:LOCALAPPDATA 'Yarn\Cache'; Cleared = $true }
        @{ Name = 'NuGet download cache'; Path = Join-Path $env:LOCALAPPDATA 'NuGet\v3-cache'; Cleared = $true }
    )
}

# How much space what it cleans takes up now: one row per kind with Name, Bytes, and Freeable (what
# the next cleanup would remove with these $Settings). Old Windows components aren't counted:
# measuring them takes minutes.
function Get-CleanupSizes([hashtable]$Settings) {
    # Bytes of all files under the paths, and of those last written before $Before (all if $null).
    $measure = {
        param([string[]]$Paths, $Before)
        $all = 0; $old = 0
        foreach ($p in $Paths) {
            if (-not $p -or -not (Test-Path -LiteralPath $p)) { continue }
            foreach ($f in @(Get-ChildItem -LiteralPath $p -Recurse -Force -File -ErrorAction SilentlyContinue)) {
                $all += $f.Length
                if ($null -eq $Before -or $f.LastWriteTime -lt $Before) { $old += $f.Length }
            }
        }
        , @($all, $old)
    }
    $cutoff = (Get-Date).AddDays(-[int]$Settings.TempFileAgeDays)
    $groups = Get-CleanupPaths
    foreach ($k in $groups.Keys) {
        $s = & $measure $groups[$k] $cutoff
        [pscustomobject]@{ Name = $k; Bytes = [double]$s[0]; Freeable = [double]$s[1] }
    }

    # The Recycle Bin: items deleted more than RecycleBinAgeDays ago go (none when it's 0).
    $all = 0; $old = 0
    $binCutoff = if ($Settings.RecycleBinAgeDays -gt 0) { (Get-Date).AddDays(-$Settings.RecycleBinAgeDays) }
    try {
        foreach ($item in @((New-Object -ComObject Shell.Application).Namespace(10).Items())) {
            $size = [double]$item.ExtendedProperty('Size')
            $all += $size
            $deleted = $item.ExtendedProperty('System.Recycle.DateDeleted') -as [datetime]
            if ($binCutoff -and $deleted -and $deleted -lt $binCutoff) { $old += $size }
        }
    } catch { }
    [pscustomobject]@{ Name = 'Recycle Bin'; Bytes = [double]$all; Freeable = [double]$old }

    foreach ($c in Get-PackageCachePaths) {
        $s = & $measure @($c.Path) $null
        if (-not $s[0]) { continue }
        [pscustomobject]@{ Name = $c.Name; Bytes = [double]$s[0]; Freeable = $(if ($Settings.ClearPackageCaches -and $c.Cleared) { [double]$s[1] } else { 0.0 }) }
    }
}

# "Temp files, ... take up 9.8 GB (Recycle Bin 7.9 GB, npm cache 1.0 GB); the cleanup would free
# about 2.1 GB of it now." The parts named are the biggest, 100 MB or more. ($Sizes from Get-CleanupSizes)
function Format-CleanupTotal($Sizes) {
    $rows = @($Sizes)
    $total = ($rows | Measure-Object Bytes -Sum).Sum
    $free = ($rows | Measure-Object Freeable -Sum).Sum
    $big = @($rows | Where-Object { $_.Bytes -ge 100MB } | Sort-Object Bytes -Descending | Select-Object -First 3 | ForEach-Object { "$($_.Name) $(Format-Size $_.Bytes)" })
    "Temp files, update downloads, crash dumps, the Recycle Bin and package caches take up $(Format-Size $total)" +
    $(if ($big.Count) { " ($($big -join ', '))" }) + "; the cleanup would free about $(Format-Size $free) of it now."
}

# Measures Get-CleanupSizes in the background, for a window that mustn't wait for it: returns
# @{ PowerShell; Handle }; Receive-CleanupSizes gives the sizes once it's done ($null before).
function Start-CleanupSizes([hashtable]$Settings) {
    $rs = [runspacefactory]::CreateRunspace()
    $rs.ApartmentState = 'STA'   # for the Recycle Bin (Shell.Application)
    $rs.Open()
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    [void]$ps.AddScript('param($Helpers, $Settings) . $Helpers; Get-CleanupSizes $Settings').AddArgument((Join-Path $PSScriptRoot 'StepHelpers.ps1')).AddArgument($Settings)
    @{ PowerShell = $ps; Handle = $ps.BeginInvoke() }
}
function Receive-CleanupSizes($Job) {
    if (-not $Job -or -not $Job.Handle.IsCompleted) { return $null }
    try { , @($Job.PowerShell.EndInvoke($Job.Handle)) }
    catch { , @() }
    finally { $Job.PowerShell.Runspace.Dispose(); $Job.PowerShell.Dispose() }
}

# Sizes of the folders one and two levels below $Root, in bytes: path -> size. Skips links and
# folders it may not read. Compiled C#, because walking a whole drive in PowerShell takes far too long.
function Get-FolderSizes([string]$Root) {
    Add-FolderSizesType
    [UpdateWindows.FolderSizer]::Measure($Root)
}

# Get-FolderSizes for several drives at once, each on its own thread (they're separate disks, so
# it takes about as long as the slowest one): root -> (path -> size).
function Get-FolderSizesAll([string[]]$Roots) {
    if (-not @($Roots).Count) { return @{} }
    Add-FolderSizesType
    $all = [UpdateWindows.FolderSizer]::MeasureMany([string[]]@($Roots))
    $out = @{}
    foreach ($k in $all.Keys) { $out[$k] = $all[$k] }
    $out
}

function Add-FolderSizesType {
    if (-not ('UpdateWindows.FolderSizer' -as [type])) {
        Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.IO; using System.Threading.Tasks;
namespace UpdateWindows {
    public static class FolderSizer {
        public static Dictionary<string, Dictionary<string, long>> MeasureMany(string[] roots) {
            var tasks = new Task<Dictionary<string, long>>[roots.Length];
            for (int i = 0; i < roots.Length; i++) { string r = roots[i]; tasks[i] = Task.Run(() => Measure(r)); }
            Task.WaitAll(tasks);
            var all = new Dictionary<string, Dictionary<string, long>>(StringComparer.OrdinalIgnoreCase);
            for (int i = 0; i < roots.Length; i++) all[roots[i]] = tasks[i].Result;
            return all;
        }
        // Each level-1 folder is walked on its own thread: on an SSD that's several times faster.
        public static Dictionary<string, long> Measure(string root) {
            root = root.TrimEnd('\\') + "\\";
            var sizes = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
            var level1 = new List<string>();
            try {
                foreach (var d in new DirectoryInfo(root).EnumerateDirectories()) {
                    if ((d.Attributes & FileAttributes.ReparsePoint) != 0) continue;
                    sizes[d.FullName] = 0;   // empty ones are listed too
                    level1.Add(d.FullName);
                }
            } catch (UnauthorizedAccessException) { } catch (IOException) { } catch (System.Security.SecurityException) { }
            var tasks = new Task<Dictionary<string, long>>[level1.Count];
            for (int i = 0; i < level1.Count; i++) { string d = level1[i]; tasks[i] = Task.Run(() => Walk(root, d)); }
            Task.WaitAll(tasks);
            foreach (var t in tasks) foreach (var kv in t.Result) sizes[kv.Key] = (sizes.ContainsKey(kv.Key) ? sizes[kv.Key] : 0) + kv.Value;
            return sizes;
        }

        // Sizes of the level-1 and level-2 folders under root, for everything below start.
        static Dictionary<string, long> Walk(string root, string start) {
            var sizes = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
            var stack = new Stack<string>();
            stack.Push(start);
            while (stack.Count > 0) {
                string dir = stack.Pop();
                // The level-1 and level-2 folders this one belongs to.
                string rel = dir.Substring(root.Length);
                string[] parts = rel.Split(new[] { '\\' }, StringSplitOptions.RemoveEmptyEntries);
                string k1 = parts.Length >= 1 ? root + parts[0] : null;
                string k2 = parts.Length >= 2 ? k1 + "\\" + parts[1] : null;
                try {
                    foreach (var f in new DirectoryInfo(dir).EnumerateFileSystemInfos()) {
                        if ((f.Attributes & FileAttributes.ReparsePoint) != 0) continue;
                        if ((f.Attributes & FileAttributes.Directory) != 0) {
                            // List empty level-2 folders too.
                            if (parts.Length <= 1 && !sizes.ContainsKey(f.FullName)) sizes[f.FullName] = 0;
                            stack.Push(f.FullName);
                        } else {
                            long len = ((FileInfo)f).Length;
                            if (k1 != null) sizes[k1] = (sizes.ContainsKey(k1) ? sizes[k1] : 0) + len;
                            if (k2 != null) sizes[k2] = (sizes.ContainsKey(k2) ? sizes[k2] : 0) + len;
                        }
                    }
                } catch (UnauthorizedAccessException) { } catch (IOException) { } catch (System.Security.SecurityException) { }
            }
            return sizes;
        }
    }
}
'@
    }
}

# Prints the biggest folders on a drive: the top level-1 folders, each with its biggest subfolders.
# $Sizes: from Get-FolderSizes, when already measured.
function Show-BiggestFolders([string]$Root = "$env:SystemDrive\", [int]$Top = 8, [int]$Sub = 3, $Sizes) {
    if ($Sizes) { $sizes = $Sizes } else {
        Write-Host "Finding the biggest folders on $Root (can take a few minutes)..."
        $sizes = Get-FolderSizes $Root
    }
    $rootTrim = $Root.TrimEnd('\')
    $level1 = @($sizes.GetEnumerator() | Where-Object { ($_.Key.Substring($rootTrim.Length + 1) -split '\\').Count -eq 1 } |
        Sort-Object Value -Descending | Select-Object -First $Top)
    foreach ($f in $level1) {
        Write-Host ("  {0,9}  {1}" -f (Format-Size $f.Value), $f.Key)
        $sizes.GetEnumerator() | Where-Object { $_.Key -like "$($f.Key)\*" -and $_.Key.Substring($f.Key.Length + 1) -notmatch '\\' } |
            Sort-Object Value -Descending | Select-Object -First $Sub |
            ForEach-Object { Write-Host ("  {0,9}      {1}" -f (Format-Size $_.Value), $_.Key) }
    }
    $level1
}

# Folders that grew by $MinBytes or more between two Get-FolderSizes results (path -> bytes), the
# most first: @{ Path; Bytes }. A level-1 folder is left out when one of its subfolders is listed
# (the subfolder says more). New folders count from 0; shrinking and removed folders are left out.
function Compare-FolderSizes($Old, $New, [double]$MinBytes) {
    $grown = @(foreach ($k in @($New.Keys)) {
        $before = if ($Old.Contains($k)) { [double]$Old[$k] } else { 0 }
        $diff = [double]$New[$k] - $before
        if ($diff -ge $MinBytes) { @{ Path = $k; Bytes = $diff } }
    })
    $grown = @($grown | Where-Object { $p = "$($_.Path)\"; -not ($grown | Where-Object { $_.Path.StartsWith($p, [StringComparison]::OrdinalIgnoreCase) }) })
    @($grown | Sort-Object { $_.Bytes } -Descending)
}

# What a step saw last time, for steps that report what changed since then (kept as JSON in
# update-logs\state\<Key>.json): $null the first time.
function Get-StepState([string]$Key) {
    $file = Join-Path (Join-Path $LogRoot 'state') "$Key.json"
    if (Test-Path -LiteralPath $file) { Get-Content -LiteralPath $file -Raw | ConvertFrom-Json }
}

function Save-StepState([string]$Key, $Value) {
    $dir = Join-Path $LogRoot 'state'
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    ConvertTo-Json -InputObject $Value -Depth 5 | Set-Content -LiteralPath (Join-Path $dir "$Key.json") -Encoding UTF8
}

# Everything set to start with Windows: Run keys (yours and all users'), the Startup folders, and
# scheduled tasks that start at sign-in or at boot (except Windows' own, under \Microsoft\).
# Each: @{ Key (unique); Name; Where; Command; Enabled } - Enabled is $false when switched off in
# Task Manager's Startup apps.
function Get-StartupApps {
    $approvedBase = 'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved'
    # Task Manager keeps a switched-off item in StartupApproved, with an odd first byte.
    $isOff = {
        param($Hive, $Sub, $Name)
        $v = (Get-ItemProperty "${Hive}:\$approvedBase\$Sub" -Name $Name -ErrorAction SilentlyContinue).$Name
        [bool]($v -and ($v[0] -band 1))
    }
    $runKeys = @(
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'; Where = 'Run (you)'; Hive = 'HKCU'; Sub = 'Run' }
        @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'; Where = 'Run (all users)'; Hive = 'HKLM'; Sub = 'Run' }
        @{ Path = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'; Where = 'Run (all users, 32-bit)'; Hive = 'HKLM'; Sub = 'Run32' }
    )
    foreach ($k in $runKeys) {
        $props = Get-ItemProperty $k.Path -ErrorAction SilentlyContinue
        if (-not $props) { continue }
        foreach ($p in $props.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' }) {
            @{ Key = "$($k.Where)|$($p.Name)"; Name = $p.Name; Where = $k.Where; Command = "$($p.Value)"; Enabled = -not (& $isOff $k.Hive $k.Sub $p.Name)
               Switch = @{ Hive = $k.Hive; Sub = $k.Sub; Value = $p.Name } }
        }
    }
    foreach ($f in @(@{ Folder = 'Startup'; Hive = 'HKCU'; Where = 'Startup folder (you)' }, @{ Folder = 'CommonStartup'; Hive = 'HKLM'; Where = 'Startup folder (all users)' })) {
        $dir = [Environment]::GetFolderPath($f.Folder)
        if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { continue }
        foreach ($item in Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue | Where-Object Name -ne 'desktop.ini') {
            $target = $item.FullName
            if ($item.Extension -eq '.lnk') {
                try { $lnk = (New-Object -ComObject WScript.Shell).CreateShortcut($item.FullName); $target = "$($lnk.TargetPath) $($lnk.Arguments)".Trim() } catch { }
            }
            @{ Key = "$($f.Where)|$($item.Name)"; Name = $item.BaseName; Where = $f.Where; Command = $target; Enabled = -not (& $isOff $f.Hive 'StartupFolder' $item.Name)
               Switch = @{ Hive = $f.Hive; Sub = 'StartupFolder'; Value = $item.Name } }
        }
    }
    foreach ($t in @(Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.TaskPath -notlike '\Microsoft\*' })) {
        $atStart = @($t.Triggers | Where-Object { $_.CimClass.CimClassName -in 'MSFT_TaskLogonTrigger', 'MSFT_TaskBootTrigger' })
        if (-not $atStart.Count) { continue }
        $cmd = (@($t.Actions) | ForEach-Object { "$($_.Execute) $($_.Arguments)".Trim() }) -join '; '
        @{ Key = "Task|$($t.TaskPath)$($t.TaskName)"; Name = $t.TaskName; Where = 'Scheduled task'; Command = $cmd; Enabled = "$($t.State)" -ne 'Disabled'
           Switch = @{ TaskPath = $t.TaskPath; TaskName = $t.TaskName } }
    }
}

# The value Task Manager writes to StartupApproved to switch a startup item on (2) or off (3,
# followed by when it was switched off).
function Get-StartupApprovedBytes([bool]$Enabled, [datetime]$When = (Get-Date)) {
    $bytes = New-Object byte[] 12
    $bytes[0] = if ($Enabled) { 2 } else { 3 }
    if (-not $Enabled) { [BitConverter]::GetBytes($When.ToFileTimeUtc()).CopyTo($bytes, 4) }
    , $bytes
}

# Switches a startup item (from Get-StartupApps) on or off, the way Task Manager's Startup apps does:
# its StartupApproved value, or for a scheduled task the task itself. HKLM ones need admin rights.
function Set-StartupAppEnabled($App, [bool]$Enabled) {
    $s = $App.Switch
    if ($s.TaskName) {
        if ($Enabled) { [void](Enable-ScheduledTask -TaskPath $s.TaskPath -TaskName $s.TaskName -ErrorAction Stop) }
        else { [void](Disable-ScheduledTask -TaskPath $s.TaskPath -TaskName $s.TaskName -ErrorAction Stop) }
        return
    }
    $key = "$($s.Hive):\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\$($s.Sub)"
    if (-not (Test-Path -LiteralPath $key)) { New-Item -Path $key -Force -ErrorAction Stop | Out-Null }
    Set-ItemProperty -LiteralPath $key -Name $s.Value -Value (Get-StartupApprovedBytes $Enabled) -Type Binary -ErrorAction Stop
}

# Members of the local Administrators group (found by its SID, whatever the language of Windows).
function Get-AdminAccounts {
    try { @(Get-LocalGroupMember -SID 'S-1-5-32-544' -ErrorAction Stop | ForEach-Object { "$($_.Name)" }) }
    catch {
        # Get-LocalGroupMember fails on a member whose account no longer exists; ask the group directly.
        $group = (New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-544').Translate([Security.Principal.NTAccount]).Value.Split('\')[-1]
        @(([ADSI]"WinNT://./$group,group").Invoke('Members') | ForEach-Object {
            $_.GetType().InvokeMember('ADsPath', 'GetProperty', $null, $_, $null) -replace '^WinNT://', '' -replace '/', '\'
        })
    }
}

# Devices using a driver without a valid signature: "device (provider)".
function Get-UnsignedDrivers {
    @(Get-CimInstance Win32_PnPSignedDriver -Filter 'IsSigned = FALSE' -ErrorAction SilentlyContinue | Where-Object DeviceName |
        ForEach-Object { "$($_.DeviceName) ($($_.DriverProviderName))" } | Sort-Object -Unique)
}

# What changed between two Get-StartupApps lists (the old one may come back from JSON):
# @{ Added; Changed } - only items that are switched on; Changed: its command is different now.
function Compare-StartupApps($Old, $New) {
    $before = @{}; foreach ($o in @($Old)) { if ($o) { $before[$o.Key] = $o } }
    $added = @(); $changed = @()
    foreach ($n in @($New | Where-Object { $_.Enabled })) {
        if (-not $before.ContainsKey($n.Key)) { $added += $n }
        elseif ("$($before[$n.Key].Command)" -ne "$($n.Command)") { $changed += $n }
    }
    @{ Added = $added; Changed = $changed }
}

# For steps that should run only every few days: the date the step last finished ($null if never).
# Kept in update-logs\state\, which log clean-up leaves alone. Uses $LogRoot (set for every step).
function Get-StepLastDone([string]$Key) {
    $file = Join-Path (Join-Path $LogRoot 'state') "$Key.txt"
    if (Test-Path -LiteralPath $file) { (Get-Content -LiteralPath $file -TotalCount 1) -as [datetime] }
}

function Save-StepDone([string]$Key) {
    $dir = Join-Path $LogRoot 'state'
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    Set-Content -LiteralPath (Join-Path $dir "$Key.txt") -Value (Get-Date -Format 's') -Encoding UTF8
}

# Pins the winget packages in WingetExclude, and those in KeepPackages that are winget IDs, so
# "winget upgrade --all" leaves them alone, and returns the IDs it pinned. Pins that already existed
# are left as they are (and not returned).
function Add-WingetExclusions {
    $added = @()
    foreach ($id in @($Settings.WingetExclude | Where-Object { $_ })) {
        winget pin add --id $id --exact --accept-source-agreements --disable-interactivity *> $null
        if ($LASTEXITCODE -eq 0) { $added += $id; Write-Host "Excluded $id from this run (WingetExclude)." }
        else { Write-Host "Not pinning $id - it isn't installed or is already pinned." }
    }
    # KeepPackages names packages of every kind: only the ones winget knows get pinned, quietly.
    foreach ($id in @(Get-KeptPackages | Where-Object { $_ -match '^[^\s.]+\.\S+$' -and $added -notcontains $_ -and @($Settings.WingetExclude) -notcontains $_ })) {
        winget pin add --id $id --exact --accept-source-agreements --disable-interactivity *> $null
        if ($LASTEXITCODE -eq 0) { $added += $id; Write-Host "Kept $id at its version (KeepPackages)." }
    }
    $global:LASTEXITCODE = 0
    $added
}

# The packages in KeepPackages: names of winget, npm, pip, Chocolatey or PowerShell Gallery packages,
# or VS Code extension IDs, that the steps leave on the version they have.
function Get-KeptPackages {
    @($Settings.KeepPackages | Where-Object { "$_".Trim() } | ForEach-Object { "$_".Trim() })
}

# Whether KeepPackages names this package (case doesn't matter).
function Test-KeptPackage([string]$Name) {
    @(Get-KeptPackages) -contains $Name
}

# Removes the pins Add-WingetExclusions added, so nothing is left changed after the run.
function Remove-WingetExclusions([string[]]$Ids) {
    $code = $LASTEXITCODE
    foreach ($id in $Ids) { winget pin remove --id $id --exact --disable-interactivity *> $null }
    $global:LASTEXITCODE = $code
}

# Whether a version satisfies an npm-style range such as "^20.17.0 || >=22.9.0".
# Understands ||, hyphen ranges, ^, ~, >, >=, <, <=, =, x/* wildcards and partial versions.
# Returns $true or $false, or $null when the range can't be understood.
function Test-VersionInRange([string]$Version, [string]$Range) {
    $v = $Version.Trim().TrimStart('v') -replace '[-+].*$', ''
    $have = $v -as [version]
    if (-not $have) { return $null }
    $have = [version]::new($have.Major, [math]::Max($have.Minor, 0), [math]::Max($have.Build, 0))

    # "1.2" -> 1.2.0 and how many parts were given (for ^, ~ and bare partial versions).
    $parse = {
        param($text)
        $parts = @($text -split '\.' | Where-Object { $_ -notmatch '^[xX*]?$' })
        if (-not $parts.Count) { return @{ Version = [version]'0.0.0'; Given = 0 } }
        if ($parts | Where-Object { $_ -notmatch '^\d+$' }) { return $null }
        $n = @($parts | ForEach-Object { [int]$_ }) + @(0, 0, 0)
        @{ Version = [version]::new($n[0], $n[1], $n[2]); Given = [math]::Min($parts.Count, 3) }
    }
    # Upper bound (exclusive) for a version where only the first $Given parts count.
    $bump = {
        param($ver, $given)
        switch ($given) {
            1 { [version]::new($ver.Major + 1, 0, 0) }
            2 { [version]::new($ver.Major, $ver.Minor + 1, 0) }
            default { $null }
        }
    }

    if (-not $Range.Trim() -or $Range.Trim() -in '*', 'x') { return $true }
    foreach ($alt in ($Range -split '\|\|')) {
        $alt = $alt.Trim() -replace '(?<=^|\s)(>=|<=|>|<|=|\^|~)\s+', '$1'
        if ($alt -match '^(\S+)\s+-\s+(\S+)$') { $alt = ">=$($Matches[1]) <=$($Matches[2])" }
        $ok = $true
        foreach ($c in ($alt -split '\s+' | Where-Object { $_ })) {
            if ($c -notmatch '^(>=|<=|>|<|=|\^|~)?v?(.+)$') { return $null }
            $op = $Matches[1]; $p = & $parse ($Matches[2] -replace '[-+].*$', '')
            if (-not $p) { return $null }
            $low = $p.Version; $given = $p.Given
            $pass = switch ($op) {
                '>=' { $have -ge $low }
                '>'  { if ($given -lt 3) { $have -ge (& $bump $low $given) } else { $have -gt $low } }
                '<'  { $have -lt $low }
                '<=' { if ($given -lt 3) { $have -lt (& $bump $low $given) } else { $have -le $low } }
                '^'  {
                    $high = if ($low.Major -gt 0 -or $given -eq 1) { [version]::new($low.Major + 1, 0, 0) }
                            elseif ($low.Minor -gt 0 -or $given -eq 2) { [version]::new(0, $low.Minor + 1, 0) }
                            else { [version]::new(0, 0, $low.Build + 1) }
                    $have -ge $low -and $have -lt $high
                }
                '~'  {
                    $high = if ($given -eq 1) { [version]::new($low.Major + 1, 0, 0) } else { [version]::new($low.Major, $low.Minor + 1, 0) }
                    $have -ge $low -and $have -lt $high
                }
                default {
                    if ($given -eq 0) { $true }
                    elseif ($given -lt 3) { $have -ge $low -and $have -lt (& $bump $low $given) }
                    else { $have -eq $low }
                }
            }
            if (-not $pass) { $ok = $false; break }
        }
        if ($ok) { return $true }
    }
    $false
}

# Number of lines that match a regex.
function Measure-Match($Lines, [string]$Pattern) {
    @($Lines | Where-Object { $_ -match $Pattern }).Count
}

# ----- Browsers (steps\850-browsers.ps1) -----

# Installed Chrome, Edge and Firefox: @{ Name; Version; Path } each, from the program files' own
# version numbers.
function Get-InstalledBrowsers {
    $places = [ordered]@{
        'Chrome'  = @('chrome.exe', 'Google\Chrome\Application\chrome.exe')
        'Edge'    = @('msedge.exe', 'Microsoft\Edge\Application\msedge.exe')
        'Firefox' = @('firefox.exe', 'Mozilla Firefox\firefox.exe')
    }
    foreach ($name in $places.Keys) {
        $exe, $sub = $places[$name]
        $candidates = @(
            foreach ($hive in 'HKLM:', 'HKCU:') {
                (Get-ItemProperty "$hive\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\$exe" -ErrorAction SilentlyContinue).'(default)'
            }
            foreach ($root in $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:LOCALAPPDATA) { if ($root) { Join-Path $root $sub } }
        )
        $path = $candidates | Where-Object { $_ } | ForEach-Object { $_.Trim('"') } | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
        if (-not $path) { continue }
        $version = (Get-Item -LiteralPath $path).VersionInfo.ProductVersion
        if ($version) { @{ Name = $name; Version = $version.Trim(); Path = $path } }
    }
}

# The version most people currently get for a browser, or $null if it can't be looked up.
# Chrome: the stable release served to the largest share of users (a new version starts with a
# small share, so the newest number would flag most PCs as behind for days). Edge: the current
# stable Windows x64 release. Firefox: the latest release, or the latest ESR for an ESR install
# (same major version as $Installed).
function Get-LatestBrowserVersion([string]$Name, [string]$Installed) {
    $ProgressPreference = 'SilentlyContinue'
    try {
        switch ($Name) {
            'Chrome' {
                $r = Invoke-RestMethod 'https://versionhistory.googleapis.com/v1/chrome/platforms/win64/channels/stable/versions/all/releases?filter=endtime=none' -TimeoutSec 20
                return ($r.releases | Sort-Object { [double]$_.fraction }, { [version]$_.version } | Select-Object -Last 1).version
            }
            'Edge' {
                $r = Invoke-RestMethod 'https://edgeupdates.microsoft.com/api/products' -TimeoutSec 20
                return (($r | Where-Object Product -eq 'Stable').Releases | Where-Object { $_.Platform -eq 'Windows' -and $_.Architecture -eq 'x64' } |
                        Sort-Object { [version]$_.ProductVersion } | Select-Object -Last 1).ProductVersion
            }
            'Firefox' {
                $r = Invoke-RestMethod 'https://product-details.mozilla.org/1.0/firefox_versions.json' -TimeoutSec 20
                $esr = "$($r.FIREFOX_ESR)" -replace 'esr$', ''
                if ($Installed -and $esr -and ([version]$esr).Major -eq (ConvertTo-Version $Installed).Major) { return $esr }
                return $r.LATEST_FIREFOX_VERSION
            }
        }
    } catch { return $null }
}

# The browser's own updater, to update it without opening it: @{ Path; Arguments }, or $null (Firefox
# updates itself while it's open; the winget step updates it too when winget installed it).
function Get-BrowserUpdater([string]$Name, [string[]]$Roots = @(${env:ProgramFiles(x86)}, $env:ProgramFiles, $env:LOCALAPPDATA)) {
    foreach ($root in @($Roots | Where-Object { $_ })) {
        if ($Name -eq 'Chrome') {
            # The newer Google updater keeps one folder per version; the older one has GoogleUpdate.exe.
            $new = Get-ChildItem -LiteralPath (Join-Path $root 'Google\GoogleUpdater') -Directory -ErrorAction SilentlyContinue |
                Where-Object { (ConvertTo-Version $_.Name) -and (Test-Path -LiteralPath (Join-Path $_.FullName 'updater.exe')) } |
                Sort-Object { ConvertTo-Version $_.Name } | Select-Object -Last 1
            $scope = if ($root -eq $env:LOCALAPPDATA) { '--user' } else { '--system' }
            if ($new) { return @{ Path = Join-Path $new.FullName 'updater.exe'; Arguments = @('--wake', $scope) } }
            $old = Join-Path $root 'Google\Update\GoogleUpdate.exe'
            if (Test-Path -LiteralPath $old) { return @{ Path = $old; Arguments = @('/ua', '/installsource', 'scheduler') } }
        } elseif ($Name -eq 'Edge') {
            $p = Join-Path $root 'Microsoft\EdgeUpdate\MicrosoftEdgeUpdate.exe'
            if (Test-Path -LiteralPath $p) { return @{ Path = $p; Arguments = @('/ua', '/installsource', 'scheduler') } }
        }
    }
    $null
}

# The newest version a Chrome or Edge update has put next to the browser ($ExePath), waiting for the
# browser to restart (each version has its own folder there), or $null.
function Get-StagedBrowserVersion([string]$ExePath) {
    $dir = if ($ExePath) { Split-Path $ExePath }
    if (-not $dir) { return $null }
    Get-ChildItem -LiteralPath $dir -Directory -ErrorAction SilentlyContinue |
        ForEach-Object { ConvertTo-Version $_.Name } | Where-Object { $_ } | Sort-Object | Select-Object -Last 1
}

# Starts the browser's updater and waits (up to $WaitSeconds) for the new version: @{ State =
# 'updated' (it's in use now), 'staged' (applies when the browser restarts), 'waiting' (nothing yet)
# or 'failed'; Version; Why }.
# (From the temp folder: Google's updater writes a debug.log wherever it starts.)
function Update-Browser($Browser, $Updater, [version]$Want, [int]$WaitSeconds = 240) {
    try { [void](Start-Process -FilePath $Updater.Path -ArgumentList $Updater.Arguments -WorkingDirectory ([IO.Path]::GetTempPath()) -WindowStyle Hidden -PassThru -ErrorAction Stop) }
    catch { return @{ State = 'failed'; Why = "$_" } }
    $deadline = (Get-Date).AddSeconds($WaitSeconds)
    do {
        Start-Sleep -Seconds 10
        $now = @(Get-InstalledBrowsers | Where-Object { $_.Name -eq $Browser.Name })
        $have = if ($now.Count) { ConvertTo-Version $now[0].Version }
        if ($have -and $have -ge $Want) { return @{ State = 'updated'; Version = $now[0].Version } }
        $staged = Get-StagedBrowserVersion $Browser.Path
        if ($staged -and $staged -ge $Want) { return @{ State = 'staged'; Version = "$staged" } }
    } while ((Get-Date) -lt $deadline)
    @{ State = 'waiting' }
}

# "161.0.1" or "158.0.8127.91" as a [version]; $null for anything else.
function ConvertTo-Version([string]$Text) {
    if ($Text -match '^\d+(\.\d+){1,3}') { [version]$Matches[0] } elseif ($Text -match '^\d+$') { [version]"$Text.0" }
}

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

# ----- Driver backups (steps\025-driver-backup.ps1) -----

# The backups in $Root, newest first: Name, Path, Bytes.
function Get-DriverBackups([string]$Root) {
    @(Get-ChildItem -LiteralPath $Root -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending | ForEach-Object {
        $bytes = (Get-ChildItem -LiteralPath $_.FullName -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
        [pscustomobject]@{ Name = $_.Name; Path = $_.FullName; Bytes = [double]$bytes }
    })
}

# The backups to remove ($Backups newest first): beyond the newest $Keep, and once they add up to
# more than $MaxGB (0 = no limit). The newest is always kept.
function Select-OldDriverBackups($Backups, [int]$Keep, [double]$MaxGB) {
    $sum = 0; $i = 0
    foreach ($b in @($Backups)) {
        $sum += $b.Bytes
        if ($i -gt 0 -and ($i -ge $Keep -or ($MaxGB -gt 0 -and $sum -gt $MaxGB * 1GB))) { $b }
        $i++
    }
}

# Saves how many backups there are and their size to state\driver-backups.json, for the menu.
function Save-DriverBackupsState([string]$LogRoot, $Backups) {
    $b = @($Backups)
    $dir = Join-Path $LogRoot 'state'
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    [pscustomobject]@{ Count = $b.Count; Bytes = [double]($b | Measure-Object Bytes -Sum).Sum; Newest = $(if ($b.Count) { $b[0].Name }) } |
        ConvertTo-Json | Set-Content -LiteralPath (Join-Path $dir 'driver-backups.json') -Encoding UTF8
}

# "Driver backups: 3, 9.3 GB (the newest from 2026-11-30)." from that file; $null when there are none.
function Get-DriverBackupsText([string]$LogRoot) {
    try { $s = Get-Content -LiteralPath (Join-Path $LogRoot 'state\driver-backups.json') -Raw -ErrorAction Stop | ConvertFrom-Json } catch { return $null }
    if (-not $s.Count) { return $null }
    "Driver backups: $($s.Count), $(Format-Size $s.Bytes) (the newest from $("$($s.Newest)".Substring(0, [math]::Min(10, "$($s.Newest)".Length))))."
}

# ----- Unused apps (steps\845-unused-apps.ps1) -----

# When Windows last started each program, from its Prefetch files: @{ Times = exe name (upper case)
# -> time; Since = the oldest file's time, as far back as it can tell }. Needs admin rights; empty
# when Prefetch is off.
function Get-ProgramLastRunTimes([string]$Folder = (Join-Path $env:SystemRoot 'Prefetch')) {
    $times = @{}; $since = $null
    foreach ($f in @(Get-ChildItem -LiteralPath $Folder -Filter '*.pf' -File -ErrorAction SilentlyContinue)) {
        if ($f.Name -notmatch '^(.+\.EXE)-[0-9A-F]{8}\.pf$') { continue }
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
        $last = $exes | ForEach-Object { $Times["$_".ToUpperInvariant()] } | Where-Object { $_ } | Sort-Object | Select-Object -Last 1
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

# ----- Old driver versions (steps\817-old-drivers.ps1) -----

# The third-party drivers in Windows' driver store (Get-WindowsDriver -Online objects) of which a
# newer version of the same driver is there too: Published (oemNN.inf, for pnputil), Name (its
# .inf), Provider, Class, Version, Date, Folder (in the store), Bytes. Oldest first per driver.
function Select-OldDrivers($Drivers) {
    $groups = @($Drivers | Where-Object { $_.OriginalFileName } |
        Group-Object { "$($_.ProviderName)|$($_.ClassName)|$(Split-Path $_.OriginalFileName -Leaf)" })
    foreach ($g in $groups) {
        if ($g.Count -lt 2) { continue }
        $sorted = @($g.Group | Sort-Object { ConvertTo-Version "$($_.Version)" }, { $_.Date })
        foreach ($d in $sorted[0..($sorted.Count - 2)]) {
            $folder = Split-Path $d.OriginalFileName
            [pscustomobject]@{
                Published = "$($d.Driver)"; Name = Split-Path $d.OriginalFileName -Leaf; Provider = "$($d.ProviderName)"; Class = "$($d.ClassName)"
                Version = "$($d.Version)"; Date = $d.Date; Folder = $folder
                Bytes = [double]$(if ($d.PSObject.Properties['Bytes'] -and $null -ne $d.Bytes) { $d.Bytes } else { (Get-ChildItem -LiteralPath $folder -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum })
            }
        }
    }
}

# Removes a driver package from the store ('oemNN.inf'); Windows refuses while a device uses it.
# Returns $null when it worked, or why not.
function Remove-DriverPackage([string]$Published) {
    $out = @(pnputil /delete-driver $Published 2>&1 | ForEach-Object { "$_" })
    $code = $LASTEXITCODE
    $global:LASTEXITCODE = 0
    if ($code -eq 0) { return $null }
    $why = @($out | Where-Object { $_ -match '\S' -and $_ -notmatch '^Microsoft PnP Utility' }) -join ' '
    if ($why) { $why } else { "pnputil exit code $code" }
}

# The folders of the drivers to leave out of a driver backup with DriverBackupsSkipGraphics: the
# graphics drivers (class Display) and the add-on parts their makers install with them (software
# components and extensions from the same provider), as Get-WindowsDriver objects' folder names.
function Get-GraphicsDriverFolders($Drivers) {
    $makers = @($Drivers | Where-Object ClassName -eq 'Display' | ForEach-Object ProviderName | Select-Object -Unique)
    @($Drivers | Where-Object { $_.OriginalFileName -and ($_.ClassName -eq 'Display' -or ($_.ClassName -in 'SoftwareComponent', 'Extension' -and $makers -contains $_.ProviderName)) } |
        ForEach-Object { Split-Path (Split-Path $_.OriginalFileName) -Leaf } | Select-Object -Unique)
}

# ----- Duplicate files (steps\848-duplicate-files.ps1) -----

# Every file of $MinBytes or more under $Root: Path, Bytes. Skips Windows' own folders, the Recycle
# Bin, app packages and folders it can't read, and doesn't follow links. -SkipApps also skips where
# programs and games are installed (Program Files, ProgramData, Steam, Xbox, Epic, ...): they ship
# identical files on purpose, and those can't be deleted.
function Get-LargeFiles([string]$Root, [double]$MinBytes, [string[]]$Skip = @(), [switch]$SkipApps) {
    $skipNames = '^(Windows|\$Recycle\.Bin|System Volume Information|\$WinREAgent|\$SysReset|\$Windows\.~BT|\$Windows\.~WS|Recovery|WindowsApps|WinSxS|Config\.Msi)$'
    if ($SkipApps) { $skipNames = $skipNames.TrimEnd(')$'.ToCharArray()) + '|Program Files|Program Files \(x86\)|ProgramData|steamapps|SteamLibrary|XboxGames|Epic Games|Riot Games|GOG Games|GOG Galaxy|EA Games|Ubisoft Game Launcher|Battle\.net|ModifiableWindowsApps)$' }
    $stack = New-Object System.Collections.Generic.Stack[IO.DirectoryInfo]
    $stack.Push((New-Object IO.DirectoryInfo $Root))
    while ($stack.Count) {
        $dir = $stack.Pop()
        try { $items = $dir.GetFileSystemInfos() } catch { continue }
        foreach ($i in $items) {
            if ($i.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            if ($i -is [IO.DirectoryInfo]) {
                if ($i.Name -match $skipNames) { continue }
                if (@($Skip | Where-Object { $i.FullName -like "$_*" }).Count) { continue }
                $stack.Push($i)
            } elseif ($i.Length -ge $MinBytes) {
                [pscustomobject]@{ Path = $i.FullName; Bytes = [double]$i.Length }
            }
        }
    }
}

# A fingerprint of a file from its size and 1 MB from its start, middle and end: files with the same
# one are, in practice, the same (comparing every byte of big files would take too long).
function Get-FileFingerprint([string]$Path) {
    $stream = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
    try {
        $sha = [Security.Cryptography.SHA256]::Create()
        $chunk = 1MB; $buffer = New-Object byte[] $chunk
        $len = $stream.Length
        foreach ($at in @(0, [math]::Max(0, [math]::Floor($len / 2) - $chunk / 2), [math]::Max(0, $len - $chunk)) | Select-Object -Unique) {
            [void]$stream.Seek([long]$at, 'Begin')
            $n = $stream.Read($buffer, 0, $chunk)
            [void]$sha.TransformBlock($buffer, 0, $n, $null, 0)
        }
        [void]$sha.TransformFinalBlock((New-Object byte[] 0), 0, 0)
        "$len-" + [BitConverter]::ToString($sha.Hash).Replace('-', '')
    } finally { $stream.Dispose() }
}

# Groups of identical files ($Files: Path, Bytes), the most space wasted first: Bytes (each), Count,
# Wasted (all copies but one), Paths. $Fingerprint: how to fingerprint a path (Get-FileFingerprint).
function Find-DuplicateFiles($Files, [scriptblock]$Fingerprint = { param($p) Get-FileFingerprint $p }) {
    @(foreach ($sameSize in @($Files | Group-Object Bytes | Where-Object Count -gt 1)) {
        $prints = @($sameSize.Group | ForEach-Object {
            $print = try { & $Fingerprint $_.Path } catch { $null }
            if ($print) { [pscustomobject]@{ Path = $_.Path; Bytes = $_.Bytes; Print = $print } }
        })
        foreach ($same in @($prints | Group-Object Print | Where-Object Count -gt 1)) {
            $bytes = [double]$same.Group[0].Bytes
            [pscustomobject]@{ Bytes = $bytes; Count = $same.Count; Wasted = $bytes * ($same.Count - 1); Paths = @($same.Group | ForEach-Object Path | Sort-Object) }
        }
    }) | Sort-Object Wasted -Descending
}

# ----- Backups (steps\838-backups.ps1) -----

# What backs up this PC: @{ OneDriveFolders (Desktop, Documents, Pictures when OneDrive backs them
# up); FileHistory (on or not); SystemImage (when the newest Windows Backup image was made, or $null) }.
function Get-BackupState {
    $oneDrive = "$env:OneDrive"
    if (-not $oneDrive) { $oneDrive = (Get-ItemProperty 'HKCU:\Software\Microsoft\OneDrive\Accounts\Personal' -ErrorAction SilentlyContinue).UserFolder }
    $shell = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -ErrorAction SilentlyContinue
    $folders = @(foreach ($f in @(@('Desktop', 'Desktop'), @('Personal', 'Documents'), @('My Pictures', 'Pictures'))) {
        $p = [Environment]::ExpandEnvironmentVariables("$($shell.($f[0]))")
        if ($oneDrive -and $p -like "$oneDrive*") { $f[1] }
    })
    $fh = Test-Path (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\FileHistory\Configuration\Config1.xml')
    $image = $null
    try {
        foreach ($line in @(wbadmin get versions 2>$null)) {
            if ($line -match '^\s*Backup time:\s*(.+)$') {
                $t = [datetime]::MinValue
                if ([datetime]::TryParse($Matches[1].Trim(), [ref]$t) -and (-not $image -or $t -gt $image)) { $image = $t }
            }
        }
    } catch { }
    $global:LASTEXITCODE = 0
    @{ OneDriveFolders = $folders; FileHistory = $fh; SystemImage = $image }
}

# What to say about the backups (Get-BackupState): @{ Lines; Warning ($null when your files are
# backed up somehow) }. A system image older than $MaxAgeDays doesn't count.
function Get-BackupFindings([hashtable]$State, [int]$MaxAgeDays, [datetime]$Now = (Get-Date)) {
    $lines = @(); $covered = $false
    $od = @($State.OneDriveFolders)
    if ($od.Count) { $lines += "OneDrive backs up: $($od -join ', ')."; if ($od -contains 'Documents') { $covered = $true } }
    else { $lines += "OneDrive doesn't back up Desktop, Documents or Pictures." }
    if ($State.FileHistory) { $lines += 'File History is set up.'; $covered = $true } else { $lines += "File History isn't set up." }
    if ($State.SystemImage) {
        $age = [math]::Floor(($Now - $State.SystemImage).TotalDays)
        $lines += "The newest system image is from $($State.SystemImage.ToString('yyyy-MM-dd')) ($age days ago)."
        if ($age -le $MaxAgeDays) { $covered = $true }
    } else { $lines += 'No system image (Windows Backup) found.' }
    $warning = if (-not $covered) {
        if ($State.SystemImage) { "The only backup is a system image from $($State.SystemImage.ToString('yyyy-MM-dd')), more than $MaxAgeDays days old. Make a new one, or turn on OneDrive folder backup or File History (Settings > Accounts > Windows backup)." }
        else { 'Your files are not backed up: turn on OneDrive folder backup (Settings > Accounts > Windows backup) or File History, or copy them to another drive regularly.' }
    }
    @{ Lines = $lines; Warning = $warning }
}

# ----- Optional updates (steps\832-optional-updates.ps1) -----

# The updates Windows Update offers but hasn't installed: Title, Kind ('driver' or 'software'),
# Optional (Windows only installs it when you ask), Bytes.
function Get-WaitingUpdates {
    $searcher = (New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher()
    $result = $searcher.Search('IsInstalled=0 and IsHidden=0')
    @(foreach ($u in @($result.Updates)) {
        [pscustomobject]@{ Title = "$($u.Title)"; Kind = $(if ($u.Type -eq 2) { 'driver' } else { 'software' }); Optional = [bool]$u.BrowseOnly; Bytes = [double]$u.MaxDownloadSize }
    })
}

# ----- Games on the Windows drive (steps\840-disk-space.ps1) -----

# Whether an installed program (Get-InstalledProgramFolders) is a game, from where it's installed
# or how it's uninstalled; the launcher ('Steam', 'Epic', 'Xbox', ...) or $null.
function Get-GameLauncher($Program) {
    $f = "$($Program.Folder)"; $u = "$($Program.Uninstall)"
    if ($u -like 'steam://*' -or $f -match '\\steamapps\\common\\') { return 'Steam' }
    if ($f -match '\\XboxGames\\') { return 'Xbox' }
    if ($f -match '\\Epic Games\\' -or $u -match 'EpicGamesLauncher') { return 'Epic' }
    if ($u -match 'Battle\.net') { return 'Battle.net' }
    if ($f -match '\\EA Games\\' -or $u -match 'EADesktop|EA Desktop') { return 'EA' }
    if ($f -match '\\Ubisoft Game Launcher\\' -or $u -match 'uplay|Ubisoft') { return 'Ubisoft' }
    if ($f -match '\\GOG Galaxy\\Games\\|\\GOG Games\\') { return 'GOG' }
    if ($f -match '\\Riot Games\\') { return 'Riot' }
    $null
}

# Games of $MinBytes or more on the Windows drive that would fit on another drive ($Drives: Drive,
# FreeBytes): Name, Bytes, Launcher, To (the drive with the most free space), How. Biggest first.
function Select-GamesToMove($Programs, $Drives, [double]$MinBytes = 5GB, [string]$SystemDrive = $env:SystemDrive) {
    $how = @{
        Steam = 'Steam > Settings > Storage: pick the game, then Move'
        Xbox = 'Xbox app > the game > Manage > Files > Move'
        Epic = 'Epic: uninstall it, install it on the other drive (or move its folder there and choose Verify)'
        'Battle.net' = 'Battle.net: uninstall it and install it on the other drive'
    }
    $others = @($Drives | Where-Object { $_.Drive -ne $SystemDrive } | Sort-Object FreeBytes -Descending)
    @(foreach ($p in @($Programs)) {
        if ("$($p.Folder)" -notlike "$SystemDrive\*" -or [double]$p.Bytes -lt $MinBytes) { continue }
        $launcher = Get-GameLauncher $p
        if (-not $launcher) { continue }
        $to = $others | Where-Object { $_.FreeBytes -gt [double]$p.Bytes * 1.1 } | Select-Object -First 1
        if (-not $to) { continue }
        [pscustomobject]@{ Name = $p.Name; Bytes = [double]$p.Bytes; Launcher = $launcher; To = $to.Drive
                           How = $(if ($how[$launcher]) { $how[$launcher] } else { "uninstall it in $launcher and install it on $($to.Drive)" }) }
    }) | Sort-Object Bytes -Descending
}

# ----- Reinstalling from a run's app lists (the menu) -----

# The commands that install what a saved app list folder ($Dir, before or after) holds: @{ Source;
# Count; Command } per list. $SameVersions: the versions from then; otherwise the newest.
function Get-ReinstallCommands([string]$Dir, [bool]$SameVersions) {
    $file = { param($n) Join-Path $Dir $n }
    $q = { param($s) "'$($s -replace "'", "''")'" }
    if (Test-Path -LiteralPath (& $file 'winget.json')) {
        $n = @((Read-AppList (& $file 'winget.json')).Keys).Count
        @{ Source = 'winget'; Count = $n; Command = "winget import -i $(& $q (& $file 'winget.json')) --ignore-unavailable --accept-package-agreements --accept-source-agreements$(if (-not $SameVersions) { ' --ignore-versions' })" }
    }
    if (Test-Path -LiteralPath (& $file 'chocolatey.config')) {
        $list = Read-AppList (& $file 'chocolatey.config')
        $cmd = if ($SameVersions) { "choco install $(& $q (& $file 'chocolatey.config')) -y" } else { "choco install $(@($list.Keys | Sort-Object) -join ' ') -y" }
        if ($list.Count) { @{ Source = 'Chocolatey'; Count = $list.Count; Command = $cmd } }
    }
    if (Test-Path -LiteralPath (& $file 'npm-global.json')) {
        $list = Read-AppList (& $file 'npm-global.json')
        $names = @($list.Keys | Where-Object { $_ -notin 'npm', 'corepack' } | Sort-Object)
        if ($names.Count) { @{ Source = 'npm'; Count = $names.Count; Command = 'npm install -g ' + (@($names | ForEach-Object { if ($SameVersions) { "$_@$($list[$_])" } else { $_ } }) -join ' ') } }
    }
    if (Test-Path -LiteralPath (& $file 'vscode-extensions.txt')) {
        $list = Read-AppList (& $file 'vscode-extensions.txt')
        $ids = @($list.Keys | Sort-Object)
        if ($ids.Count) { @{ Source = 'VS Code extensions'; Count = $ids.Count; Command = (@($ids | ForEach-Object { "code --install-extension $(if ($SameVersions) { "$_@$($list[$_])" } else { $_ }) --force" }) -join "`n") } }
    }
    foreach ($pip in @(Get-ChildItem -LiteralPath $Dir -Filter 'pip-*.txt' -File -ErrorAction SilentlyContinue | Sort-Object Name)) {
        $version = $pip.BaseName -replace '^pip-', ''
        $list = Read-AppList $pip.FullName
        $names = @($list.Keys | Where-Object { $_ -notin 'pip', 'setuptools', 'wheel' } | Sort-Object)
        if (-not $names.Count) { continue }
        $cmd = if ($SameVersions) { "py -$version -m pip install -r $(& $q $pip.FullName)" } else { "py -$version -m pip install $($names -join ' ')" }
        @{ Source = "pip (Python $version)"; Count = $names.Count; Command = $cmd }
    }
    if (Test-Path -LiteralPath (& $file 'powershell-modules.txt')) {
        $list = Read-AppList (& $file 'powershell-modules.txt')
        $names = @($list.Keys | Sort-Object)
        if ($names.Count) { @{ Source = 'PowerShell modules'; Count = $names.Count; Command = (@($names | ForEach-Object { "Install-Module $_$(if ($SameVersions) { " -RequiredVersion $($list[$_])" }) -Force -AllowClobber" }) -join "`n") } }
    }
}

# ----- Step logs (the menu) -----

# The steps with logs in $LogRoot, by name: @{ Step; Files (newest first) }. Report, app list,
# backup and state folders aren't steps.
function Get-StepLogs([string]$LogRoot) {
    $notSteps = 'Report', 'App lists', 'Driver backups', 'state', 'Summary', 'Monthly', 'Cleanup records', 'pip'
    @(Get-ChildItem -LiteralPath $LogRoot -Directory -ErrorAction SilentlyContinue | Where-Object { $notSteps -notcontains $_.Name } | Sort-Object Name | ForEach-Object {
        $files = @(Get-ChildItem -LiteralPath $_.FullName -Recurse -File -Filter '*.log' -ErrorAction SilentlyContinue | Sort-Object Name -Descending)
        if ($files.Count) { @{ Step = $_.Name; Files = @($files | ForEach-Object FullName) } }
    })
}

# The lines of a log that contain $Filter (case ignored; all of them without one).
function Select-LogLines([string[]]$Lines, [string]$Filter) {
    if (-not "$Filter".Trim()) { return @($Lines) }
    $f = $Filter.Trim()
    @($Lines | Where-Object { "$_".IndexOf($f, [StringComparison]::OrdinalIgnoreCase) -ge 0 })
}

# ----- Downloads folder (steps\842-downloads.ps1) -----

# Your Downloads folder (wherever it was moved to).
function Get-DownloadsFolder {
    $p = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -ErrorAction SilentlyContinue).'{374DE290-123F-4565-9164-39C4925E467B}'
    if ($p) { [Environment]::ExpandEnvironmentVariables($p) } else { Join-Path $env:USERPROFILE 'Downloads' }
}

# The product name inside an .msi file, or $null.
function Get-MsiProductName([string]$Path) {
    $installer = $null; $db = $null; $view = $null
    try {
        $installer = New-Object -ComObject WindowsInstaller.Installer
        $db = $installer.GetType().InvokeMember('OpenDatabase', 'InvokeMethod', $null, $installer, @($Path, 0))
        $view = $db.GetType().InvokeMember('OpenView', 'InvokeMethod', $null, $db, @("SELECT Value FROM Property WHERE Property = 'ProductName'"))
        [void]$view.GetType().InvokeMember('Execute', 'InvokeMethod', $null, $view, $null)
        $record = $view.GetType().InvokeMember('Fetch', 'InvokeMethod', $null, $view, $null)
        if ($record) { $record.GetType().InvokeMember('StringData', 'GetProperty', $null, $record, 1) }
    } catch { $null }
    finally {
        if ($view) { try { [void]$view.GetType().InvokeMember('Close', 'InvokeMethod', $null, $view, $null) } catch { } }
        foreach ($o in @($view, $db, $installer)) { if ($o) { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($o) } }
    }
}

# The words of a product or installer name without versions, architectures and installer words:
# "Node.js 22.1.0 (x64)" and "node-v22.1.0-x64.msi" both give "node js", "ChromeSetup.exe" "chrome".
function ConvertTo-ProductKey([string]$Name) {
    $text = $Name.ToLowerInvariant() -replace '\.(exe|msi|msix|msixbundle|appx|appxbundle)$', '' -replace '[^a-z0-9]+', ' '
    $skip = '^(v?\d+[a-z]?\d*|x64|x86|amd64|arm64|win|win32|win64|windows|setup|installer|install|full|offline|online|web|stable|release|latest|bit|64bit|32bit|en|us|portable|user|system)$'
    $words = @($text.Split(' ') | ForEach-Object { $_ -replace '(.{3,})(setup|installer)$', '$1' } | Where-Object { $_ -and $_ -notmatch $skip })
    $words -join ' '
}

# The files in Downloads worth a look ($Files: Name, Path, Bytes, Date, Product (an installer's
# product name, if known)), biggest first: installers of apps that are installed now ($Installed:
# the installed programs' names), and other files of $MinBytes or more not changed in $Days days.
# Each: Name, Path, Bytes, Date, Kind ('installer' or 'old'), App (the installed app it installs).
function Select-DownloadsToReview($Files, [string[]]$Installed, [int]$Days, [double]$MinBytes = 100MB, [datetime]$Now = (Get-Date)) {
    $cutoff = $Now.AddDays(-$Days)
    $apps = @($Installed | Where-Object { $_ } | ForEach-Object { @{ Name = $_; Words = @((ConvertTo-ProductKey $_).Split(' ') | Where-Object { $_ }) } })
    $vague = '^(microsoft|google|adobe|mozilla|the|for|and|app|apps|tool|tools|client|driver|drivers|update|pro)$'
    @(foreach ($f in @($Files)) {
        $app = $null
        if ($f.Name -match '(?i)\.(exe|msi|msix|msixbundle|appx|appxbundle)$') {
            # Its product name, or else its file name; every word of it in an installed app's name.
            foreach ($source in @($f.Product, $f.Name)) {
                $words = @((ConvertTo-ProductKey "$source").Split(' ') | Where-Object { $_ })
                if (-not @($words | Where-Object { $_.Length -ge 3 -and $_ -notmatch $vague }).Count) { continue }
                $app = $apps | Where-Object { $w = $_.Words; -not @($words | Where-Object { $w -notcontains $_ }).Count } | Select-Object -First 1
                if ($app) { break }
            }
        }
        if ($app) { [pscustomobject]@{ Name = $f.Name; Path = $f.Path; Bytes = [double]$f.Bytes; Date = $f.Date; Kind = 'installer'; App = $app.Name } }
        elseif ($f.Date -lt $cutoff -and $f.Bytes -ge $MinBytes) { [pscustomobject]@{ Name = $f.Name; Path = $f.Path; Bytes = [double]$f.Bytes; Date = $f.Date; Kind = 'old'; App = $null } }
    }) | Sort-Object Bytes -Descending
}

# ----- Failing Windows updates (steps\830-windows-status.ps1) -----

# Windows Update's history of installs, newest first: Date, Title, ResultCode (2 = succeeded,
# 3 = succeeded with errors, 4 = failed, 5 = cancelled), HResult.
function Get-WindowsUpdateHistory([int]$Max = 300) {
    $searcher = (New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher()
    $count = $searcher.GetTotalHistoryCount()
    if (-not $count) { return @() }
    @($searcher.QueryHistory(0, [math]::Min($count, $Max)) | Where-Object { $_.Operation -eq 1 -and $_.Title } | ForEach-Object {
        [pscustomobject]@{ Date = $_.Date.ToLocalTime(); Title = $_.Title; ResultCode = [int]$_.ResultCode; HResult = [int]$_.HResult }
    })
}

# The updates that keep failing ($Entries from Get-WindowsUpdateHistory): $MinFails or more failed
# tries in the last $Days days, and none worked since. Each: Title, KB, Fails, LastTry, Code (like
# 0x800F0922). An update is told apart by its KB number, or its title without one.
function Select-FailingUpdates($Entries, [int]$Days = 60, [int]$MinFails = 2, [datetime]$Now = (Get-Date)) {
    $cutoff = $Now.AddDays(-$Days)
    $recent = @($Entries | Where-Object { $_.Date -ge $cutoff })
    foreach ($g in @($recent | Group-Object { if ($_.Title -match 'KB\d+') { $Matches[0] } else { $_.Title } })) {
        $tries = @($g.Group | Sort-Object Date)
        $lastOk = @($tries | Where-Object { $_.ResultCode -in 2, 3 } | Select-Object -Last 1)
        $fails = @($tries | Where-Object { $_.ResultCode -in 4, 5 -and (-not $lastOk.Count -or $_.Date -gt $lastOk[0].Date) })
        if ($fails.Count -lt $MinFails) { continue }
        $last = $fails[-1]
        [pscustomobject]@{
            Title = $last.Title; KB = $(if ($g.Name -match '^KB\d+$') { $g.Name }); Fails = $fails.Count; LastTry = $last.Date
            Code = '0x' + ([int]$last.HResult).ToString('X8')
        }
    }
}

# What usually fixes a Windows Update error code, or $null when there's nothing specific to say.
function Get-UpdateErrorHint([string]$Code) {
    switch ($Code.ToUpperInvariant()) {
        { $_ -in '0X80073712', '0X800F081F', '0X800F0831', '0X80073701', '0X800F0984' } { return "Windows' store of components is damaged: the System file check step (DISM) repairs it." }
        '0X800F0922' { return 'Often too little space on the hidden System Reserved partition, or no connection to Microsoft during the install.' }
        '0X80070070' { return 'Not enough free disk space.' }
        { $_ -in '0X80240034', '0X80070002', '0X80070003' } { return 'The download was incomplete: clearing Windows Update''s download folder (the Disk cleanup step does) usually helps.' }
    }
    $null
}

# ----- Graphics driver and BIOS (steps\815-drivers-firmware.ps1) -----

# Where to download a graphics driver, from the adapter's name; $null if the maker isn't known.
function Get-GraphicsDriverPage([string]$Adapter) {
    switch -Regex ($Adapter) {
        'NVIDIA'          { 'https://www.nvidia.com/en-us/drivers/' }
        'AMD|Radeon'      { 'https://www.amd.com/en/support/download/drivers.html' }
        'Intel'           { 'https://www.intel.com/content/www/us/en/support/detect.html' }
        'Qualcomm|Adreno' { 'https://www.qualcomm.com/support' }
        default           { $null }
    }
}

# Where to look for a newer BIOS: the PC maker's support page, or for a self-built PC the
# motherboard maker's; $null if neither is known.
function Get-BiosSupportPage([string]$Maker, [string]$BoardMaker) {
    foreach ($m in @($Maker, $BoardMaker)) {
        $page = switch -Regex ($m) {
            'Dell'                 { 'https://www.dell.com/support/home' }
            '^HP|Hewlett'          { 'https://support.hp.com/drivers' }
            'Lenovo'               { 'https://pcsupport.lenovo.com' }
            'ASUS'                 { 'https://www.asus.com/support/download-center/' }
            'Acer'                 { 'https://www.acer.com/support' }
            'Micro-Star|MSI'       { 'https://www.msi.com/support/download' }
            'Microsoft'            { 'https://support.microsoft.com/surface/download-drivers-and-firmware-for-surface' }
            'Gigabyte'             { 'https://www.gigabyte.com/Support' }
            'ASRock'               { 'https://www.asrock.com/support/' }
            'Samsung'              { 'https://www.samsung.com/support/' }
            'Razer'                { 'https://mysupport.razer.com' }
            'Framework'            { 'https://knowledgebase.frame.work' }
            default                { $null }
        }
        if ($page) { return $page }
    }
    $null
}

# The motherboard's own drivers among $Drivers (Win32_PnPSignedDriver): the chipset (the newest of
# AMD's or Intel's chipset parts: the chipset package installs them together), the wired and Wi-Fi
# network adapters and the onboard sound. Windows Update rarely brings newer ones; the board maker
# (or AMD, Intel, Realtek) does. Each: @{ Kind; Name; Version; Date }.
function Select-BoardDrivers($Drivers) {
    $rows = @($Drivers | Where-Object { $_.DriverDate -and $_.DeviceName -and "$($_.DriverProviderName)" -notmatch '^Microsoft' })
    $chipset = @($rows | Where-Object { $_.DeviceClass -eq 'SYSTEM' -and "$($_.DriverProviderName) $($_.Manufacturer)" -match 'AMD|Advanced Micro|Intel' -and
        $_.DeviceName -match 'SMBus|PSP|GPIO|Chipset|Management Engine|Serial IO|I2C|PCI\b|Platform|Power Management|PPM' } |
        Sort-Object { [datetime]$_.DriverDate } -Descending | Select-Object -First 1)
    foreach ($c in $chipset) { [pscustomobject]@{ Kind = 'Chipset'; Name = "$($c.DeviceName)"; Version = "$($c.DriverVersion)"; Date = [datetime]$c.DriverDate } }
    $virtual = 'Virtual|VirtualBox|Hyper-V|VMware|VPN|TAP-|WAN Miniport|Loopback|Bluetooth|Npcap|WireGuard|Tailscale|ZeroTier|Wi-Fi Direct'
    foreach ($n in @($rows | Where-Object { $_.DeviceClass -eq 'NET' -and $_.DeviceName -notmatch $virtual -and $_.DeviceName -match 'Ethernet|GbE|LAN|Gigabit|Network|Controller|Wi-?Fi|Wireless|WLAN' })) {
        $kind = if ($n.DeviceName -match 'Wi-?Fi|Wireless|WLAN') { 'Wi-Fi' } else { 'Network (wired)' }
        [pscustomobject]@{ Kind = $kind; Name = "$($n.DeviceName)"; Version = "$($n.DriverVersion)"; Date = [datetime]$n.DriverDate }
    }
    # Onboard sound, not the graphics card's HDMI sound (that comes with its driver) or app devices.
    foreach ($a in @($rows | Where-Object { $_.DeviceClass -eq 'MEDIA' -and $_.DeviceName -match 'Realtek|High Definition Audio|USB Audio|Audio' -and
            $_.DeviceName -notmatch 'AMD High Definition|NVIDIA|Intel\(R\) Display|Streaming|Steam|Virtual|Voicemeeter|VB-Audio|Oculus|Sonar' })) {
        [pscustomobject]@{ Kind = 'Sound'; Name = "$($a.DeviceName)"; Version = "$($a.DriverVersion)"; Date = [datetime]$a.DriverDate }
    }
}

# How to update the BIOS on a board from $Maker (the PC's or the board's maker), step by step:
# the lines to show under the warning about an old BIOS. $Model and $Version: the board and the
# BIOS version it has now, to look for on the maker's page.
function Get-BiosUpdateSteps([string]$Maker, [string]$Model, [string]$Version) {
    $tool = switch -Regex ($Maker) {
        'Gigabyte'       { @{ Name = 'Q-Flash'; Key = 'press End at startup, or pick Q-Flash in the BIOS'; Folder = 'the root of the stick' } }
        'ASUS'           { @{ Name = 'EZ Flash'; Key = 'press Del at startup, then Tool > EZ Flash'; Folder = 'the stick' } }
        'Micro-Star|MSI' { @{ Name = 'M-Flash'; Key = 'press Del at startup, then M-Flash'; Folder = 'the stick' } }
        'ASRock'         { @{ Name = 'Instant Flash'; Key = 'press F6 at startup, or pick Tool > Instant Flash in the BIOS'; Folder = 'the root of the stick' } }
        default          { $null }
    }
    $look = "Find $(if ($Model) { $Model } else { 'your board' }) on the maker's support page and open its BIOS downloads$(if ($Version) { " (you have $Version)" })."
    if (-not $tool) {
        # PC makers (Dell, HP, Lenovo, ...) ship BIOS updates as a program, or through their update app.
        return @(
            "  How to update it:"
            "    1. $look"
            '    2. Download the newest BIOS and read its notes: some need an older one first.'
            '    3. Plug in the charger (on a laptop), close everything, run it, and let the PC restart by itself - don''t turn it off.')
    }
    @(
        "  How to update it ($($tool.Name)):"
        "    1. $look"
        '    2. Read the notes of the newest one: some need an older one first, or a newer chipset driver.'
        "    3. Unzip it to a USB stick formatted FAT32, in $($tool.Folder)."
        '    4. Write down what you changed in the BIOS (XMP/EXPO memory speed, fan curves, boot order, Secure Boot, virtualization): an update puts it all back to the defaults.'
        '    5. If BitLocker is on, suspend it first (manage-bde -protectors -disable C:), or Windows asks for the recovery key.'
        "    6. Restart and open $($tool.Name): $($tool.Key). Pick the file and let it finish - don't turn the PC off."
        '    7. In the BIOS, load the defaults, then set back what you wrote down.')
}

# "1 year 3 months" / "8 months" / "20 days" for an age in days.
function Format-Age([int]$Days) {
    $years = [math]::Floor($Days / 365); $months = [math]::Floor(($Days % 365) / 30)
    if ($years) { "$years year$(if ($years -gt 1) { 's' })$(if ($months) { " $months month$(if ($months -gt 1) { 's' })" })" }
    elseif ($months) { "$months month$(if ($months -gt 1) { 's' })" }
    else { "$Days day$(if ($Days -ne 1) { 's' })" }
}

# ----- Leftovers of uninstalled apps (steps\846-leftovers.ps1) -----

# The programs in the saved app lists (update-logs\App lists\...\installed-programs.csv) that
# aren't in $Installed (names) any more: Name, Publisher, LastSeen (the run folder's name).
function Get-UninstalledPrograms([string]$LogRoot, [string[]]$Installed) {
    $now = @{}; foreach ($n in @($Installed)) { if ($n) { $now[$n] = $true } }
    $seen = @{}
    foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $LogRoot 'App lists') -Recurse -File -Filter 'installed-programs.csv' -ErrorAction SilentlyContinue | Sort-Object { $_.Directory.Parent.Name }, { $_.Directory.Name })) {
        foreach ($row in @(Import-Csv -LiteralPath $f.FullName -ErrorAction SilentlyContinue)) {
            if ($row.DisplayName -and -not $now.ContainsKey($row.DisplayName)) {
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
    @(foreach ($f in @($Folders)) {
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

# ----- Browser extensions (steps\852-browser-extensions.ps1) -----

# The name in an extension's manifest.json, looking up "__MSG_name__" in its _locales.
function Get-ExtensionName([string]$Dir) {
    $m = Get-Content -LiteralPath (Join-Path $Dir 'manifest.json') -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json
    $name = "$($m.name)"
    if ($name -match '^__MSG_(.+)__$') {
        $msg = $Matches[1]
        foreach ($loc in @($m.default_locale, 'en', 'en_US') | Where-Object { $_ } | Select-Object -Unique) {
            $file = Join-Path $Dir "_locales\$loc\messages.json"
            if (-not (Test-Path -LiteralPath $file)) { continue }
            $msgs = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json
            $p = $msgs.PSObject.Properties | Where-Object { $_.Name -eq $msg } | Select-Object -First 1
            if ($p) { return "$($p.Value.message)" }
        }
    }
    $name
}

# The extensions in Chrome, Edge, Brave and Firefox, every profile: Browser, Profile, Id, Name,
# Version, Key (Browser|Profile|Id). The parts Chrome and Edge come with are left out.
function Get-BrowserExtensions {
    $builtIn = 'nmmhkkegccagdldgiimedpiccmgmieda', 'ghbmnnjooekpmoecnnnilnnbdlolhkhi', 'lmjegmlicamnimmfhcmpkclmigmmcbeh', 'jmjflgjpcpepeafmmgdpfkogkghcpiha',
               'pkedcjkdefgpdelpbcmbmeomcjbeemfm', 'mhjfbmdgcfjbbpaeojofohoefgiehjai', 'neajdppkdcdipfabeoofebfddakdcjhd'
    $chromium = @{ Chrome = 'Google\Chrome'; Edge = 'Microsoft\Edge'; Brave = 'BraveSoftware\Brave-Browser' }
    foreach ($b in $chromium.Keys | Sort-Object) {
        $data = Join-Path $env:LOCALAPPDATA "$($chromium[$b])\User Data"
        foreach ($prof in @(Get-ChildItem -LiteralPath $data -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq 'Default' -or $_.Name -like 'Profile *' })) {
            foreach ($ext in @(Get-ChildItem -LiteralPath (Join-Path $prof.FullName 'Extensions') -Directory -ErrorAction SilentlyContinue | Where-Object { $builtIn -notcontains $_.Name })) {
                $ver = Get-ChildItem -LiteralPath $ext.FullName -Directory -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -Last 1
                if (-not $ver) { continue }
                $name = try { Get-ExtensionName $ver.FullName } catch { $null }
                if (-not $name) { continue }
                [pscustomobject]@{ Browser = $b; Profile = $prof.Name; Id = $ext.Name; Name = $name; Version = ($ver.Name -replace '_\d+$', ''); Key = "$b|$($prof.Name)|$($ext.Name)" }
            }
        }
    }
    foreach ($prof in @(Get-ChildItem -LiteralPath (Join-Path $env:APPDATA 'Mozilla\Firefox\Profiles') -Directory -ErrorAction SilentlyContinue)) {
        $file = Join-Path $prof.FullName 'extensions.json'
        if (-not (Test-Path -LiteralPath $file)) { continue }
        $addons = try { (Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json).addons } catch { @() }
        foreach ($a in @($addons | Where-Object { $_.type -eq 'extension' -and $_.location -eq 'app-profile' })) {
            [pscustomobject]@{ Browser = 'Firefox'; Profile = ($prof.Name -replace '^[^.]+\.', ''); Id = "$($a.id)"; Name = "$($a.defaultLocale.name)"; Version = "$($a.version)"; Key = "Firefox|$($prof.Name)|$($a.id)" }
        }
    }
}

# The items of $New whose $Key (a property) isn't among $Old's.
function Select-NewItems($Old, $New, [string]$Key = 'Key') {
    $before = @{}; foreach ($o in @($Old)) { if ($o) { $before["$($o.$Key)"] = $true } }
    @($New | Where-Object { $_ -and -not $before.ContainsKey("$($_.$Key)") })
}

# ----- Scheduled tasks and services (steps\836-tasks-services.ps1) -----

# The scheduled tasks outside Windows' own folder (\Microsoft\): Key (path + name), Name, Command, Enabled.
function Get-OtherScheduledTasks {
    foreach ($t in @(Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.TaskPath -notlike '\Microsoft\*' })) {
        $cmd = @($t.Actions | ForEach-Object { if ($_.Execute) { "$($_.Execute) $($_.Arguments)".Trim() } }) -join '; '
        [pscustomobject]@{ Key = "$($t.TaskPath)$($t.TaskName)"; Name = "$($t.TaskPath)$($t.TaskName)".TrimStart('\'); Command = $cmd; Enabled = "$($t.State)" -ne 'Disabled' }
    }
}

# The services: Key (the name without the per-sign-in suffix Windows adds, as in CDPUserSvc_4f2a1),
# Name (display name), Command, StartMode.
function Get-ServiceList {
    foreach ($s in @(Get-CimInstance Win32_Service -ErrorAction SilentlyContinue)) {
        [pscustomobject]@{ Key = ("$($s.Name)" -replace '_[0-9a-f]{4,8}$', ''); Name = "$($s.DisplayName)"; Command = "$($s.PathName)"; StartMode = "$($s.StartMode)" }
    }
}

# ----- Hosts file and DNS (steps\837-hosts-dns.ps1) -----

# What decides where this PC's web traffic goes: Hosts (the hosts file's entries), Dns (adapter:
# servers) and Proxy (the proxy you're set to use, or '').
function Get-NetworkRedirects {
    $hostsFile = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
    # Docker Desktop rewrites its own entries whenever its network changes.
    $hosts = @(Get-Content -LiteralPath $hostsFile -ErrorAction SilentlyContinue | ForEach-Object { ($_ -replace '#.*$', '').Trim() -replace '\s+', ' ' } |
        Where-Object { $_ -and $_ -notmatch '\.docker\.internal$' })
    $dns = @(Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.ServerAddresses } |
        ForEach-Object { "$($_.InterfaceAlias): $(@($_.ServerAddresses) -join ', ')" } | Sort-Object -Unique)
    $net = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
    $proxy = @()
    if ($net.ProxyEnable -eq 1 -and $net.ProxyServer) { $proxy += "server $($net.ProxyServer)" }
    if ($net.AutoConfigURL) { $proxy += "script $($net.AutoConfigURL)" }
    @{ Hosts = $hosts; Dns = $dns; Proxy = ($proxy -join ', ') }
}

# Whether a DNS server is one to worry about: not on your own network and not a well-known public one.
function Test-UnknownDnsServer([string]$Address) {
    $known = '8.8.8.8', '8.8.4.4', '1.1.1.1', '1.0.0.1', '9.9.9.9', '149.112.112.112', '208.67.222.222', '208.67.220.220', '94.140.14.14', '94.140.15.15'
    if ($known -contains $Address) { return $false }
    $Address -notmatch '^(10\.|127\.|192\.168\.|169\.254\.|172\.(1[6-9]|2\d|3[01])\.|::1$|fe80:|fd|fc)'
}

# What changed between two Get-NetworkRedirects: @{ Warnings; Notes } - DNS servers that are just
# another network's (your router's, a well-known public one) are notes; unknown ones warnings.
function Compare-NetworkRedirects($Old, $New) {
    $out = @(); $notes = @()
    foreach ($h in @($New.Hosts)) { if (@($Old.Hosts) -notcontains $h) { $out += "New in the hosts file: $h" } }
    foreach ($h in @($Old.Hosts)) { if ($h -and @($New.Hosts) -notcontains $h) { $out += "Gone from the hosts file: $h" } }
    $oldDns = @{}; foreach ($d in @($Old.Dns)) { if ("$d" -match '^(.+?): (.*)$') { $oldDns[$Matches[1]] = $Matches[2] } }
    foreach ($d in @($New.Dns)) {
        if ("$d" -match '^(.+?): (.*)$' -and $oldDns.ContainsKey($Matches[1]) -and $oldDns[$Matches[1]] -ne $Matches[2]) {
            $line = "DNS servers of $($Matches[1]) changed: $($oldDns[$Matches[1]]) -> $($Matches[2])"
            if (@($Matches[2] -split ', ' | Where-Object { Test-UnknownDnsServer $_ }).Count) { $out += "$line (not your router's or a well-known one)" } else { $notes += $line }
        }
    }
    if ("$($Old.Proxy)" -ne "$($New.Proxy)") { $out += "Proxy changed: $(if ($Old.Proxy) { $Old.Proxy } else { 'none' }) -> $(if ($New.Proxy) { $New.Proxy } else { 'none' })" }
    @{ Warnings = $out; Notes = $notes }
}

# ----- Windows optional features (steps\839-windows-features.ps1) -----

# Optional features that are on but most PCs don't need: Feature, Label, Why. $InUse: feature
# names known to be in use here (left out).
function Select-UnneededFeatures([string[]]$Enabled, [string[]]$InUse = @()) {
    $known = [ordered]@{
        'MicrosoftWindowsPowerShellV2Root' = @('PowerShell 2.0', 'old, and lets scripts get around the security logging of newer PowerShell')
        'TelnetClient' = @('Telnet client', 'sends everything unencrypted; rarely needed')
        'TFTP' = @('TFTP client', 'unencrypted file transfer; rarely needed')
        'SimpleTCP' = @('Simple TCP/IP services', 'old test services nothing uses')
        'Internet-Explorer-Optional-amd64' = @('Internet Explorer 11', 'retired by Microsoft')
        'IIS-WebServerRole' = @('IIS web server', 'only needed to host web sites on this PC')
        'Microsoft-Hyper-V-All' = @('Hyper-V', "no virtual machines in it; Docker Desktop and WSL 2 don't need it (they use Virtual Machine Platform)")
        'Containers-DisposableClientVM' = @('Windows Sandbox', 'only needed if you use Windows Sandbox')
        'WorkFolders-Client' = @('Work Folders', 'only for syncing with a workplace file server')
        'MSMQ-Container' = @('Message Queuing', 'only some business software uses it')
        'Printing-Foundation-LPDPrintService' = @('LPD print service', 'only for sharing a printer with Unix computers')
        'DirectPlay' = @('DirectPlay', 'only games from before about 2008 need it')
    }
    @(foreach ($f in $known.Keys) {
        if (@($Enabled) -contains $f -and @($InUse) -notcontains $f) { [pscustomobject]@{ Feature = $f; Label = $known[$f][0]; Why = $known[$f][1] } }
    })
}

# ----- Biggest files (the menu) -----

# The $Top biggest files under $Root (Get-LargeFiles, from $MinBytes): Path, Bytes, Modified.
function Get-BiggestFiles([string]$Root, [int]$Top = 200, [double]$MinBytes = 50MB, [switch]$SkipApps) {
    @(Get-LargeFiles $Root $MinBytes -SkipApps:$SkipApps | Sort-Object Bytes -Descending | Select-Object -First $Top | ForEach-Object {
        [pscustomobject]@{ Path = $_.Path; Bytes = $_.Bytes; Modified = (Get-Item -LiteralPath $_.Path -Force -ErrorAction SilentlyContinue).LastWriteTime }
    })
}

# ----- Duplicate files: removing copies (the menu) -----

# The groups ($Groups: Paths) whose copies would all go if $Ticked went: none may, so one copy of
# each file stays. Returns the first path of each such group.
function Select-FullyTickedGroups($Groups, [string[]]$Ticked) {
    @(foreach ($g in @($Groups)) { if (-not @($g.Paths | Where-Object { @($Ticked) -notcontains $_ }).Count) { $g.Paths[0] } })
}

# The groups without the removed paths; a group with one copy left is no longer a duplicate.
function Remove-PathsFromGroups($Groups, [string[]]$Removed) {
    @(foreach ($g in @($Groups)) {
        $left = @($g.Paths | Where-Object { @($Removed) -notcontains $_ })
        if ($left.Count -ge 2) { [pscustomobject]@{ Bytes = [double]$g.Bytes; Count = $left.Count; Wasted = [double]$g.Bytes * ($left.Count - 1); Paths = $left } }
    })
}

# Moves a file to the Recycle Bin.
function Remove-FileToRecycleBin([string]$Path) {
    Add-Type -AssemblyName Microsoft.VisualBasic
    [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($Path, 'OnlyErrorDialogs', 'SendToRecycleBin')
}

# ----- Secure Boot (steps\800-security-status.ps1) -----

# What this PC needs for Secure Boot: @{ Uefi; Gpt; Maker } from the firmware, the Windows disk and the board.
function Get-SecureBootReadiness {
    $gpt = try { "$((Get-Partition -DriveLetter $env:SystemDrive.TrimEnd(':') -ErrorAction Stop | Get-Disk -ErrorAction Stop).PartitionStyle)" -eq 'GPT' } catch { $null }
    @{ Uefi = "$env:firmware_type" -eq 'UEFI'; Gpt = $gpt; Maker = "$((Get-CimInstance Win32_BaseBoard -ErrorAction SilentlyContinue).Manufacturer)".Trim() }
}

# How to turn Secure Boot on, from Get-SecureBootReadiness: lines to show.
function Get-SecureBootAdvice([hashtable]$State) {
    $keys = [ordered]@{ 'Gigabyte' = 'press Del at start-up; Secure Boot is under Boot'; 'ASUS' = 'press Del or F2 at start-up; Secure Boot is under Boot (OS Type: Windows UEFI mode)'
                        'Micro-Star|MSI' = 'press Del at start-up; Secure Boot is under Settings > Security'; 'ASRock' = 'press F2 at start-up; Secure Boot is under Security'
                        'Dell' = 'press F2 at start-up'; 'HP|Hewlett' = 'press F10 at start-up'; 'Lenovo' = 'press F1 or F2 at start-up' }
    $key = 'press the key shown at start-up, often Del or F2'
    foreach ($k in $keys.Keys) { if ($State.Maker -match $k) { $key = $keys[$k]; break } }
    $lines = @()
    if (-not $State.Uefi -and $State.Gpt -eq $false) {
        $lines += "Secure Boot needs Windows to start in UEFI mode, and this PC starts the old way (Legacy/CSM) from an MBR disk. First convert the disk (back up first):"
        $lines += '  mbr2gpt /validate /allowFullOS    then    mbr2gpt /convert /allowFullOS'
        $lines += "Then in the BIOS ($key): turn CSM off (boot mode UEFI) and Secure Boot on."
    } elseif (-not $State.Uefi) {
        $lines += "This PC starts the old way (Legacy/CSM) although the Windows disk is ready for UEFI. In the BIOS ($key): turn CSM off (boot mode UEFI), then Secure Boot on."
    } else {
        $lines += "This PC can use Secure Boot (it starts in UEFI mode from a GPT disk). In the BIOS ($key): turn CSM off if it's on, then Secure Boot on; if it asks for keys, choose Standard / install the default keys."
    }
    $lines += 'With BitLocker on, suspend it first (Manage BitLocker > Suspend protection).'
    $lines
}

# ----- Network (steps\834-network.ps1) -----

# The Wi-Fi connection from "netsh wlan show interfaces": @{ Ssid; Signal (%); RxMbps; TxMbps }, or
# $null when not on Wi-Fi.
function ConvertFrom-WlanInterfaces([string[]]$Lines) {
    $v = @{}
    foreach ($l in @($Lines)) { if ($l -match '^\s*([^:]+?)\s*:\s*(.*)$') { if (-not $v.ContainsKey($Matches[1])) { $v[$Matches[1]] = $Matches[2].Trim() } } }
    if ("$($v['State'])" -ne 'connected' -or -not $v['Signal']) { return $null }
    @{ Ssid = $v['SSID']; Signal = [int]("$($v['Signal'])" -replace '\D', ''); RxMbps = [double]("$($v['Receive rate (Mbps)'])" -replace '[^\d.]', ''); TxMbps = [double]("$($v['Transmit rate (Mbps)'])" -replace '[^\d.]', '') }
}

# $Count pings of $Target: @{ Target; Sent; Lost; AvgMs ($null when none came back) }.
function Get-PingStats([string]$Target, [int]$Count = 10) {
    $ping = New-Object Net.NetworkInformation.Ping
    $times = @(); $lost = 0
    for ($i = 0; $i -lt $Count; $i++) {
        try { $r = $ping.Send($Target, 1000); if ($r.Status -eq 'Success') { $times += $r.RoundtripTime } else { $lost++ } } catch { $lost++ }
    }
    $ping.Dispose()
    @{ Target = $Target; Sent = $Count; Lost = $lost; AvgMs = $(if ($times.Count) { [math]::Round(($times | Measure-Object -Average).Average) }) }
}

# What to say about the network: @{ Lines; Warnings; Note }. $Wifi: ConvertFrom-WlanInterfaces;
# $Wired: Name, Mbps (connected wired adapters); $Router, $Internet: Get-PingStats; $Drops: Wi-Fi
# disconnections since the last run.
function Get-NetworkFindings($Wifi, $Wired, $Router, $Internet, [int]$Drops) {
    $lines = @(); $warn = @(); $note = @()
    foreach ($w in @($Wired)) {
        $lines += "Wired: $($w.Name) at $(if ($w.Mbps -ge 1000) { "$($w.Mbps / 1000) Gbps" } else { "$($w.Mbps) Mbps" })"
        if ($w.Mbps -lt 1000) { $warn += "$($w.Name) is connected at only $($w.Mbps) Mbps - usually a damaged cable, or a router port or switch that's only that fast." }
        $note += "wired $(if ($w.Mbps -ge 1000) { "$($w.Mbps / 1000) Gbps" } else { "$($w.Mbps) Mbps" })"
    }
    if ($Wifi) {
        $lines += "Wi-Fi: $($Wifi.Ssid), signal $($Wifi.Signal)%, $($Wifi.RxMbps) Mbps down / $($Wifi.TxMbps) Mbps up (link)"
        if ($Wifi.Signal -lt 40) { $warn += "The Wi-Fi signal is weak ($($Wifi.Signal)%) - move closer to the router, or use a cable or a mesh point." }
        $note += "Wi-Fi $($Wifi.Signal)%"
    }
    if ($Drops) {
        $lines += "Wi-Fi disconnected $Drops time(s) since the last run."
        if ($Drops -ge 5) { $warn += "Wi-Fi dropped $Drops times since the last run - check the signal, the router, or update the Wi-Fi driver." }
        $note += "$Drops Wi-Fi drop(s)"
    }
    foreach ($p in @(@($Router, 'router'), @($Internet, 'internet'))) {
        $s = $p[0]; if (-not $s) { continue }
        $lines += "Ping $($p[1]) ($($s.Target)): $(if ($null -ne $s.AvgMs) { "$($s.AvgMs) ms" } else { 'no answer' }), $($s.Lost) of $($s.Sent) lost"
        if ($s.Lost -and $s.Lost -lt $s.Sent) { $warn += "$($s.Lost) of $($s.Sent) pings to the $($p[1]) were lost - the connection is unreliable." }
    }
    if ($Internet -and $null -ne $Internet.AvgMs) { $note += "ping $($Internet.AvgMs) ms" }
    elseif ($Internet) { $note += 'internet not answering' }
    @{ Lines = $lines; Warnings = $warn; Note = ($note -join ', ') }
}

# ----- Temperatures (steps\812-temperatures.ps1) -----

# What to say about heat: @{ Lines; Warnings }. $Zones: Name, Celsius (the board's thermal zones; odd
# values left out); $Throttles: how often the firmware slowed the processor since the last run;
# $Drives: Name, Celsius, MaxCelsius.
function Get-ThermalFindings($Zones, [int]$Throttles, $Drives) {
    $lines = @(); $warn = @()
    foreach ($z in @($Zones | Where-Object { $_.Celsius -ge 15 -and $_.Celsius -le 115 })) {
        $lines += "$($z.Name): $($z.Celsius) C"
        if ($z.Celsius -ge 90) { $warn += "$($z.Name) is at $($z.Celsius) C - clean the dust out and check the cooler and fans." }
    }
    foreach ($d in @($Drives | Where-Object { $_.Celsius -gt 0 })) {
        $lines += "$($d.Name): $($d.Celsius) C$(if ($d.MaxCelsius -gt 0) { " (highest it reports: $($d.MaxCelsius) C)" })"
    }
    if ($Throttles) {
        $lines += "The processor was slowed down $Throttles time(s) since the last run."
        $warn += "The firmware slowed the processor down $Throttles time(s) since the last run - usually heat (dust, a dried-out cooler, a blocked vent) or a power limit."
    }
    if (-not $lines.Count) { $lines += "This PC doesn't report its temperatures to Windows (the board maker's tool can show them)." }
    @{ Lines = $lines; Warnings = $warn }
}

# ----- Sleep and wake (steps\833-sleep-wake.ps1) -----

# What keeps the PC awake, from "powercfg /requests": the entries under DISPLAY, SYSTEM and
# AWAYMODE, each "[kind] what: why".
function ConvertFrom-PowerRequests([string[]]$Lines) {
    $section = $null; $out = @()
    for ($i = 0; $i -lt @($Lines).Count; $i++) {
        $l = "$($Lines[$i])".Trim()
        if ($l -match '^([A-Z]+):$') { $section = $Matches[1]; continue }
        if ($section -notin 'DISPLAY', 'SYSTEM', 'AWAYMODE' -or -not $l -or $l -eq 'None.') { continue }
        if ($l -match '^\[') {
            $why = if ($i + 1 -lt @($Lines).Count -and "$($Lines[$i + 1])".Trim() -and "$($Lines[$i + 1])".Trim() -notmatch '^(\[|[A-Z]+:$)') { "$($Lines[$i + 1])".Trim() }
            $out += "$l$(if ($why) { ": $why" }) (keeps the $($section.ToLower()) on)"
        }
    }
    $out
}

# The wake-ups ($Events: Time, Source) grouped by what woke the PC: Source, Count, Night (between
# midnight and 6), Own (this script's scheduled run). Most first.
function Get-WakeSummary($Events, [string]$OwnTask) {
    @($Events | Group-Object Source | ForEach-Object {
        [pscustomobject]@{ Source = $_.Name; Count = $_.Count; Night = @($_.Group | Where-Object { ([datetime]$_.Time).Hour -lt 6 }).Count
                           Own = [bool]($OwnTask -and $_.Name -like "*$OwnTask*") }
    } | Sort-Object Count -Descending)
}

# The wake-ups since $Since from the System log: Time, Source.
function Get-WakeEvents([datetime]$Since) {
    foreach ($e in @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Power-Troubleshooter'; Id = 1; StartTime = $Since } -ErrorAction SilentlyContinue)) {
        $src = if ("$($e.Message)" -match 'Wake Source:\s*(.+)') { $Matches[1].Trim() } else { 'Unknown' }
        [pscustomobject]@{ Time = $e.TimeCreated; Source = $src }
    }
}

# ----- App crashes (steps\830-windows-status.ps1) -----

# A plain word for an exception code in a crash.
function Get-CrashCodeHint([string]$Code) {
    switch -Regex ($Code.ToLower() -replace '^0x', '') {
        '^c0000005$' { 'memory access error' }
        '^c0000409$' { 'the app stopped itself (a check failed)' }
        '^c0000374$' { 'memory corruption' }
        '^e0434352$' { '.NET error' }
        '^c06d007e$' { 'a missing DLL' }
        '^80000003$' { 'breakpoint' }
        '^c00000fd$' { 'stack overflow' }
        '^c000027b$' { 'a Store app error' }
        default { $null }
    }
}

# The apps that crashed ($Events: App, Version, Module, Code, Path, Time), most first: App, Count,
# Module, Code, Hint, Version (at the last crash), Now (installed now), Fixed (updated since).
function Get-CrashSummary($Events, [scriptblock]$CurrentVersion = { param($p) if ($p -and (Test-Path -LiteralPath $p)) { (Get-Item -LiteralPath $p).VersionInfo.FileVersion } }) {
    @($Events | Group-Object App | ForEach-Object {
        $last = $_.Group | Sort-Object Time | Select-Object -Last 1
        $now = "$(& $CurrentVersion $last.Path)".Trim()
        $was = ConvertTo-Version "$($last.Version)"; $is = ConvertTo-Version ($now -replace '[^\d.].*$', '')
        [pscustomobject]@{
            App = $_.Name; Count = $_.Count; Module = "$($last.Module)"; Code = "$($last.Code)"; Hint = Get-CrashCodeHint "$($last.Code)"
            Version = "$($last.Version)"; Now = $now; Fixed = [bool]($was -and $is -and $is -gt $was)
        }
    } | Sort-Object Count -Descending)
}

# What usually fixes an app that keeps crashing, for the ones where something specific does.
function Get-CrashFixHint([string]$App) {
    switch ($App) {
        'GamingServices.exe' { "the menu's Repair Gaming Services usually fixes this" }
        'PhoneExperienceHost.exe' { 'Phone Link: Settings > Apps > Installed apps > Phone Link > Advanced options > Repair' }
        default { $null }
    }
}

# The app crashes since $Since from the Application log: App, Version, Module, Code, Path, Time.
function Get-CrashEvents([datetime]$Since) {
    foreach ($e in @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'Application Error'; Id = 1000; StartTime = $Since } -ErrorAction SilentlyContinue)) {
        $p = $e.Properties
        [pscustomobject]@{ App = "$($p[0].Value)"; Version = "$($p[1].Value)"; Module = "$($p[3].Value)"; Code = "$($p[6].Value)"; Path = "$($p[10].Value)"; Time = $e.TimeCreated }
    }
}

# ----- Certificates and passwords (steps\803-certificates.ps1) -----

# Your certificates (with a private key) that expire within $Days or expired in the last 90 days,
# unless one with the same subject is valid for longer (renewed): Subject, Store, NotAfter, Expired.
function Select-ExpiringCertificates($Certs, [int]$Days = 30, [datetime]$Now = (Get-Date)) {
    $mine = @($Certs | Where-Object HasPrivateKey)
    @(foreach ($c in $mine) {
        if ($c.NotAfter -gt $Now.AddDays($Days) -or $c.NotAfter -lt $Now.AddDays(-90)) { continue }
        if (@($mine | Where-Object { $_.Subject -eq $c.Subject -and $_.NotAfter -gt $Now.AddDays($Days) }).Count) { continue }
        [pscustomobject]@{ Subject = "$($c.Subject)"; Store = "$($c.Store)"; NotAfter = $c.NotAfter; Expired = $c.NotAfter -lt $Now }
    }) | Sort-Object NotAfter
}

# The certificates in your and the PC's personal stores: Subject, NotAfter, HasPrivateKey, Store.
function Get-PersonalCertificates {
    foreach ($store in 'CurrentUser', 'LocalMachine') {
        foreach ($c in @(Get-ChildItem "Cert:\$store\My" -ErrorAction SilentlyContinue)) {
            [pscustomobject]@{ Subject = $c.Subject; NotAfter = $c.NotAfter; HasPrivateKey = $c.HasPrivateKey; Store = $(if ($store -eq 'CurrentUser') { 'yours' } else { "the PC's" }) }
        }
    }
}
