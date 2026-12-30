# Step helpers (loaded by lib\StepHelpers.ps1). What "Disk cleanup" cleans, and measuring it.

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
        $sorted = @($g.Group | Sort-Object { if ($null -eq $_.Bytes) { -1 } else { [double]$_.Bytes } } -Descending)
        foreach ($r in @($sorted | Select-Object -First 1000)) {   # a temp folder can hold hundreds of thousands
            "  $(if ($null -ne $r.Bytes) { (Format-Size $r.Bytes).PadLeft(10) } else { ''.PadLeft(10) })  $($r.Path)"
        }
        if ($sorted.Count -gt 1000) { "  ... and $($sorted.Count - 1000) smaller ones" }
    }
}

# Saves the record of a cleanup in update-logs\Cleanup records\<month>\<date>_<time>.txt (kept as
# long as the logs); returns its path. $File: writes over that one instead.
function Save-CleanupRecord($Items, [string]$Summary, [string]$File) {
    $now = Get-Date
    $dir = Join-Path $LogRoot "Cleanup records\$($now.ToString('yyyy-MM'))"
    try {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        if (-not $File) { $File = Join-Path $dir "$($now.ToString('yyyy-MM-dd_HHmmss')).txt" }
        Format-CleanupRecord $Items $Summary $now | Set-Content -LiteralPath $File -Encoding UTF8
        $File
    } catch { $null }
}

# The saved cleanup records, newest first: @{ When; Path }.
function Get-CleanupRecords([string]$Root = $LogRoot) {
    @(Get-ChildItem -LiteralPath (Join-Path $Root 'Cleanup records') -Recurse -File -Filter '*.txt' -ErrorAction SilentlyContinue |
        Sort-Object Name -Descending | ForEach-Object {
            [pscustomobject]@{ When = [datetime]::ParseExact($_.BaseName, 'yyyy-MM-dd_HHmmss', $null); Path = $_.FullName }
        })
}

# Whether old files may be deleted from the folder that TEMP names: some point it at a drive, their profile or a folder
# with other things in it.
function Test-SafeTempFolder([string]$Path) {
    if (-not $Path) { return $false }
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) { return $true }   # nothing there
    [bool](Get-SafeTempFolder $Path)
}

# Where that folder really is, without links, when old files may be deleted from it; $null otherwise. The cleanup uses
# this place, so a link that is changed afterwards leads nowhere else.
function Get-SafeTempFolder([string]$Path) {
    if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Container)) { return $null }
    Add-FolderSizesType
    $real = { param($p) if ($p -and (Test-Path -LiteralPath $p)) { "$([UpdateWindows.SafeDelete]::Real($p))".TrimEnd('\') } }   # without links and short names
    $t = & $real $Path
    if (-not $t) { return $null }
    if ($t -eq (& $real (Join-Path $env:LOCALAPPDATA 'Temp')) -and $t -like '*\AppData\Local\Temp') { return $t }
    if ($t -match '^([A-Za-z]:|\\\\[^\\]+\\[^\\]+)$') { return $null }
    $own = @([Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('MyDocuments'), [Environment]::GetFolderPath('MyPictures'),
             [Environment]::GetFolderPath('MyMusic'), [Environment]::GetFolderPath('MyVideos'), (Get-DownloadsFolder)) | ForEach-Object { & $real $_ } | Where-Object { $_ }
    $keep = @($env:USERPROFILE, $env:SystemRoot, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData, $AppRoot, (Get-DataFolder)) | ForEach-Object { & $real $_ } | Where-Object { $_ }
    foreach ($k in @($own) + @($keep)) { if ("$k\".StartsWith("$t\", [StringComparison]::OrdinalIgnoreCase)) { return $null } }
    foreach ($k in $own) { if ("$t\".StartsWith("$k\", [StringComparison]::OrdinalIgnoreCase)) { return $null } }
    if (@($t -split '\\' | Where-Object { $_ -match '^(te?mp|temporary.*|.*[ _.-]te?mp|te?mp[ _.-].*)$' }).Count) { $t }
}

# The folders it removes old files from, by what they hold.
function Get-CleanupPaths {
    [ordered]@{
        'Temp files'                    = @((Get-SafeTempFolder $env:TEMP), (Join-Path $env:SystemRoot 'Temp') | Where-Object { $_ })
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

# The files under a folder (or a single file), compiled: a Temp folder can hold hundreds of thousands, which take
# PowerShell minutes and gigabytes of memory. A file is old when both its dates are before $Cutoff: files unzipped
# into a folder keep the archive's old "changed" date but get a new "created" one, and must not go right after they
# were put there. Folders that are links are left alone, and so are ones that may not be read.
function Measure-Files([string]$Path, $Cutoff) {
    Add-FolderSizesType
    $m = [UpdateWindows.FileWalker]::Measure($Path, $(if ($null -eq $Cutoff) { [datetime]::MaxValue } else { $Cutoff }))
    @{ Bytes = $m[0]; Old = $m[1] }
}

# Deletes the old files under a folder, or that single file, and returns those deleted; ones in use
# stay. Any account can write to some of these folders, and this runs as administrator: each file is opened first and
# only deleted when what was opened really is under $Path, so a folder swapped for a link meanwhile leads nowhere.
# A $Path that is itself a link, or goes through one, is left alone.
function Remove-OldFilesUnder([string]$Path, [datetime]$Cutoff) {
    Add-FolderSizesType
    , [UpdateWindows.SafeDelete]::Old($Path, $Cutoff)
}

# How much space what it cleans takes up now: one row per kind with Name, Bytes, and Freeable (what
# the next cleanup would remove with these $Settings). Old Windows components aren't counted:
# measuring them takes minutes.
function Get-CleanupSizes([hashtable]$Settings) {
    # Bytes of all files under the paths, and of those older than $Before (all if $null).
    $measure = {
        param([string[]]$Paths, $Before)
        $all = 0; $old = 0
        foreach ($p in $Paths) {
            if (-not $p) { continue }
            $m = Measure-Files $p $Before
            $all += $m.Bytes; $old += $m.Old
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
    [void]$ps.AddScript('param($Helpers, $Settings) . $Helpers; Get-CleanupSizes $Settings').AddArgument((Join-Path (Split-Path $PSScriptRoot) 'StepHelpers.ps1')).AddArgument($Settings)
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
using System; using System.Collections.Generic; using System.IO; using System.Runtime.InteropServices; using System.Text; using System.Threading.Tasks;
using Microsoft.Win32.SafeHandles;
namespace UpdateWindows {
    public static class SafeDelete {
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern SafeFileHandle CreateFile(string name, uint access, uint share, IntPtr security, uint mode, uint flags, IntPtr template);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern uint GetFinalPathNameByHandle(SafeFileHandle file, StringBuilder path, uint size, uint flags);
        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool SetFileInformationByHandle(SafeFileHandle file, int kind, ref int info, int size);
        const uint Delete = 0x00010000, List = 1, ReadAttributes = 0x80, ShareAll = 7, ShareReadWrite = 3, Existing = 3, Folders = 0x02000000, NoFollow = 0x00200000;

        static string Final(SafeFileHandle file) {
            var path = new StringBuilder(32768);
            uint n = GetFinalPathNameByHandle(file, path, (uint)path.Capacity, 0);
            return n == 0 || n >= path.Capacity ? null : path.ToString();
        }
        // Where a file or folder really is, without links and short names.
        public static string Real(string path) {
            using (var h = CreateFile(path, ReadAttributes, ShareAll, IntPtr.Zero, Existing, Folders, IntPtr.Zero)) {
                string real = h.IsInvalid ? null : Final(h);
                if (real == null) return null;
                return Plain(real);
            }
        }
        static string Plain(string real) {
            return (real.StartsWith(@"\\?\UNC\") ? @"\\" + real.Substring(8) : real.StartsWith(@"\\?\") ? real.Substring(4) : real).TrimEnd('\\');
        }
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern uint GetLongPathName(string path, StringBuilder full, uint size);
        // The same path without short names (NIKOLA~1); links stay.
        static string Long(string path) {
            var full = new StringBuilder(32768);
            uint n = GetLongPathName(path, full, (uint)full.Capacity);
            return Path.GetFullPath(n == 0 || n >= full.Capacity ? path : full.ToString()).TrimEnd('\\');
        }
        public static List<FileInfo> Old(string path, DateTime cutoff) {
            var gone = new List<FileInfo>();
            bool single = File.Exists(path);
            if (!single && !Directory.Exists(path)) return gone;
            string root = single ? Path.GetDirectoryName(Path.GetFullPath(path)) : path;
            // Held open while it works, so it can't be swapped itself.
            using (var held = CreateFile(root, List | ReadAttributes, ShareReadWrite, IntPtr.Zero, Existing, Folders | NoFollow, IntPtr.Zero)) {
                if (held.IsInvalid) return gone;
                if ((File.GetAttributes(root) & FileAttributes.ReparsePoint) != 0) return gone;
                string under = Final(held);
                if (under == null || !string.Equals(Plain(under), Long(root), StringComparison.OrdinalIgnoreCase)) return gone;
                under = under.TrimEnd('\\') + "\\";
                foreach (var f in FileWalker.Old(path, cutoff)) if (One(f.FullName, under)) gone.Add(f);
            }
            return gone;
        }
        public static bool One(string file, string under) {
            using (var h = CreateFile(file, Delete | ReadAttributes, ShareAll, IntPtr.Zero, Existing, NoFollow, IntPtr.Zero)) {
                if (h.IsInvalid) return false;
                string real = Final(h);
                if (real == null || !real.StartsWith(under, StringComparison.OrdinalIgnoreCase)) return false;
                int how = 0x11;   // delete, read-only ones too (FileDispositionInfoEx); not every file system knows it
                if (SetFileInformationByHandle(h, 21, ref how, 4)) return true;
                how = 1;
                return SetFileInformationByHandle(h, 4, ref how, 4);
            }
        }
    }
    public static class FileWalker {
        // Bytes of all files, and of the old ones.
        public static long[] Measure(string path, DateTime cutoff) {
            long all = 0, old = 0;
            Walk(path, f => { long n = f.Length; all += n; if (IsOld(f, cutoff)) old += n; });
            return new[] { all, old };
        }
        public static List<FileInfo> Old(string path, DateTime cutoff) {
            var found = new List<FileInfo>();
            Walk(path, f => { if (IsOld(f, cutoff)) found.Add(f); });
            return found;
        }
        static bool IsOld(FileInfo f, DateTime cutoff) { return f.LastWriteTime < cutoff && f.CreationTime < cutoff; }
        static void Walk(string path, Action<FileInfo> each) {
            if (File.Exists(path)) { each(new FileInfo(path)); return; }
            if (!Directory.Exists(path)) return;
            var stack = new Stack<DirectoryInfo>();
            stack.Push(new DirectoryInfo(path));
            while (stack.Count > 0) {
                try {
                    foreach (var f in stack.Pop().EnumerateFileSystemInfos()) {
                        var dir = f as DirectoryInfo;
                        if (dir == null) { try { each((FileInfo)f); } catch (IOException) { } }   // gone meanwhile
                        else if ((dir.Attributes & FileAttributes.ReparsePoint) == 0) stack.Push(dir);
                    }
                } catch (UnauthorizedAccessException) { } catch (IOException) { } catch (System.Security.SecurityException) { }
            }
        }
    }
    public static class FolderSizer {
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern uint GetCompressedFileSizeW(string name, out uint high);
        // The space a file takes up: a sparse one, or one that is only in the cloud, says it is far bigger.
        static long OnDisk(FileInfo f) {
            const int partly = 0x200 | 0x1000 | 0x400000;   // sparse, offline, recalled when read
            if (((int)f.Attributes & partly) == 0) return f.Length;
            uint high, low = GetCompressedFileSizeW(f.FullName, out high);
            return low == 0xFFFFFFFF && Marshal.GetLastWin32Error() != 0 ? f.Length : ((long)high << 32) + low;
        }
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
                            long len = OnDisk((FileInfo)f);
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
    # A file that can't be read (cut off by a power cut, say) counts as no state: the step starts over.
    if (Test-Path -LiteralPath $file) { try { Get-Content -LiteralPath $file -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop } catch { $null } }
}

function Save-StepState([string]$Key, $Value) {
    $dir = Join-Path $LogRoot 'state'
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    Write-FileSafely (Join-Path $dir "$Key.json") @(ConvertTo-Json -InputObject $Value -Depth 5)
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
    foreach ($t in @(Get-OtherTasks)) {
        $task = $t.Definition
        # 8 and 9: at boot, and at sign-in.
        if (-not @(foreach ($x in $task.Triggers) { if ($x.Type -in 8, 9) { $x } }).Count) { continue }
        # (Only an action that starts a program, type 0, has these.)
        $cmd = @(foreach ($x in $task.Actions) { if ($x.Type -eq 0) { "$($x.Path) $($x.Arguments)".Trim() } else { '' } }) -join '; '
        @{ Key = "Task|$($t.Path)"; Name = $t.Name; Where = 'Scheduled task'; Command = $cmd; Enabled = [bool]$t.Enabled
           Switch = @{ TaskPath = $t.Path.Substring(0, $t.Path.Length - $t.Name.Length); TaskName = $t.Name } }
    }
}

# The scheduled tasks that aren't Windows' own. (Not with Get-ScheduledTask: that always gets all of them, which takes
# half a second or more.)
function Get-OtherTasks {
    try {
        $service = New-Object -ComObject Schedule.Service
        $service.Connect()
        $folders = New-Object Collections.Queue
        $folders.Enqueue($service.GetFolder('\'))
    } catch { return }
    while ($folders.Count) {
        $folder = $folders.Dequeue()
        if ($folder.Path -in '\Microsoft', '\SoftLanding') { continue }
        try { foreach ($t in $folder.GetTasks(1)) { $t } } catch { }   # 1: the hidden ones too
        try { foreach ($f in $folder.GetFolders(0)) { $folders.Enqueue($f) } } catch { }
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
    # Pins of a run that was cut off are still there: away with them first.
    $left = @(Get-StepState 'winget-pins' | Where-Object { $_ } | ForEach-Object { "$_" })
    if ($left.Count) { Remove-WingetExclusions $left }
    $added = @()
    $note = { param($id) Save-StepState 'winget-pins' @(@(Get-StepState 'winget-pins' | Where-Object { $_ }) + $id | Select-Object -Unique) }
    foreach ($id in @($Settings.WingetExclude | Where-Object { $_ })) {
        winget pin add --id $id --exact --accept-source-agreements --disable-interactivity *> $null
        if ($LASTEXITCODE -eq 0) { & $note $id; $added += $id; Write-Host "Excluded $id from this run (WingetExclude)." }
        else { Write-Host "Not pinning $id - it isn't installed or is already pinned." }
    }
    # KeepPackages names packages of every kind: only the ones winget knows get pinned, quietly.
    foreach ($id in @(Get-KeptPackages | Where-Object { $_ -match '^[^\s.]+\.\S+$' -and $added -notcontains $_ -and @($Settings.WingetExclude) -notcontains $_ })) {
        winget pin add --id $id --exact --accept-source-agreements --disable-interactivity *> $null
        if ($LASTEXITCODE -eq 0) { & $note $id; $added += $id; Write-Host "Kept $id at its version (KeepPackages)." }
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
    $gone = @(foreach ($id in $Ids) { winget pin remove --id $id --exact --disable-interactivity *> $null; if ($LASTEXITCODE -eq 0) { $id } })
    if ($gone.Count) { Save-StepState 'winget-pins' @(Get-StepState 'winget-pins' | Where-Object { $_ -and $gone -notcontains $_ }) }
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
