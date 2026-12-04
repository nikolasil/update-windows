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
    if (-not ('UpdateWindows.FolderSizes' -as [type])) {
        Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.IO;
namespace UpdateWindows {
    public static class FolderSizes {
        public static Dictionary<string, long> Measure(string root) {
            var sizes = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
            root = root.TrimEnd('\\') + "\\";
            var stack = new Stack<string>();
            stack.Push(root);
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
                            // List empty level-1 and level-2 folders too.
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
    [UpdateWindows.FolderSizes]::Measure($Root)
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
            @{ Key = "$($k.Where)|$($p.Name)"; Name = $p.Name; Where = $k.Where; Command = "$($p.Value)"; Enabled = -not (& $isOff $k.Hive $k.Sub $p.Name) }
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
            @{ Key = "$($f.Where)|$($item.Name)"; Name = $item.BaseName; Where = $f.Where; Command = $target; Enabled = -not (& $isOff $f.Hive 'StartupFolder' $item.Name) }
        }
    }
    foreach ($t in @(Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.TaskPath -notlike '\Microsoft\*' })) {
        $atStart = @($t.Triggers | Where-Object { $_.CimClass.CimClassName -in 'MSFT_TaskLogonTrigger', 'MSFT_TaskBootTrigger' })
        if (-not $atStart.Count) { continue }
        $cmd = (@($t.Actions) | ForEach-Object { "$($_.Execute) $($_.Arguments)".Trim() }) -join '; '
        @{ Key = "Task|$($t.TaskPath)$($t.TaskName)"; Name = $t.TaskName; Where = 'Scheduled task'; Command = $cmd; Enabled = "$($t.State)" -ne 'Disabled' }
    }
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
function Update-Browser($Browser, $Updater, [version]$Want, [int]$WaitSeconds = 240) {
    try { [void](Start-Process -FilePath $Updater.Path -ArgumentList $Updater.Arguments -WindowStyle Hidden -PassThru -ErrorAction Stop) }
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

# "1 year 3 months" / "8 months" / "20 days" for an age in days.
function Format-Age([int]$Days) {
    $years = [math]::Floor($Days / 365); $months = [math]::Floor(($Days % 365) / 30)
    if ($years) { "$years year$(if ($years -gt 1) { 's' })$(if ($months) { " $months month$(if ($months -gt 1) { 's' })" })" }
    elseif ($months) { "$months month$(if ($months -gt 1) { 's' })" }
    else { "$Days day$(if ($Days -ne 1) { 's' })" }
}
