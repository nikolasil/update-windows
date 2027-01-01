# Step helpers (loaded by lib\StepHelpers.ps1). What "Disk cleanup" cleans, and measuring it.

# ----- What "Disk cleanup" (steps\900-disk-cleanup.ps1) cleans -----

# What a cleanup removed: .Add(group, path, bytes (-1 when not known)). It keeps totals per group and the largest 1000 of
# each, as a temp folder can hold hundreds of thousands of files.
function New-CleanupRecord {
    Add-FolderSizesType
    New-Object UpdateWindows.CleanupRecord
}

# The text of a cleanup record: listed by group, biggest first, after a total per group. $Items: from New-CleanupRecord, or
# a list of @{ Group; Path; Bytes ($null when not known) }.
function Format-CleanupRecord($Items, [string]$Summary, [datetime]$When = (Get-Date)) {
    $record = New-CleanupRecord
    if ($Items -is [UpdateWindows.CleanupRecord]) { $record = $Items }
    else { foreach ($i in $Items) { $record.Add($i.Group, $i.Path, $(if ($null -eq $i.Bytes) { -1 } else { $i.Bytes })) } }
    "Disk cleanup on $($When.ToString('yyyy-MM-dd HH:mm'))$(if ($Summary) { " - $Summary" })"
    $groups = $record.Groups
    if (-not $groups.Count) { ''; 'Nothing was removed.'; return }
    foreach ($g in $groups) {
        ''
        "$($g.Name): $($g.Count) item(s)$(if ($g.Known) { ", $(Format-Size $g.Bytes)" })"
        $largest = $record.Largest($g)
        foreach ($r in $largest) { "  $("$(if ($r.Bytes -ge 0) { Format-Size $r.Bytes })".PadLeft(10))  $($r.Path)" }
        if ($g.Count -gt $largest.Count) { "  ... and $($g.Count - $largest.Count) smaller ones" }
    }
}

# Saves the record of a cleanup in update-logs\Cleanup records\<month>\<date>_<time>.txt (kept as
# long as the logs); returns its path. $File: takes the place of that one instead, all at once: a run that is stopped
# halfway leaves the one before.
function Save-CleanupRecord($Items, [string]$Summary, [string]$File) {
    $now = Get-Date
    $dir = Join-Path $LogRoot "Cleanup records\$($now.ToString('yyyy-MM'))"
    try {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        if (-not $File) { $File = Join-Path $dir "$($now.ToString('yyyy-MM-dd_HHmmss')).txt" }
        Write-FileSafely $File @(Format-CleanupRecord $Items $Summary $now)
        $File
    } catch { if ($File -and (Test-Path -LiteralPath $File)) { $File } }   # the one before is still there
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
    $m = [UpdateWindows.FileWalker]::Measure($Path, $(if ($null -eq $Cutoff) { [datetime]::MaxValue } else { $Cutoff }), [UpdateWindows.Disk]::Threads($Path, 8))
    @{ Bytes = $m[0]; Old = $m[1] }
}

# Deletes the old files under a folder, or that single file, and returns what went (Count, Bytes); ones in use
# stay. Any account can write to some of these folders, and this runs as administrator: each file is opened first and
# only deleted when what was opened really is under $Path and old, so a folder swapped for a link meanwhile leads nowhere.
# A $Path that is itself a link, or goes through one, is left alone. What goes is added to $Record (New-CleanupRecord) under
# $Group; $Meanwhile runs every ten seconds, to save that. On an SSD four threads take less than half the time of one.
function Remove-OldFilesUnder([string]$Path, [datetime]$Cutoff, $Record, [string]$Group, [scriptblock]$Meanwhile = {}) {
    Add-FolderSizesType
    $work = [UpdateWindows.SafeDelete]::Old($Path, $Cutoff, $Record, $Group, [UpdateWindows.Disk]::Threads($Path, 4))
    $since = [Diagnostics.Stopwatch]::StartNew()
    try {
        while (-not $work.Wait(500)) { if ($since.Elapsed.TotalSeconds -ge 10) { [void](& $Meanwhile); $since.Restart() } }
    } finally { $work.Stop() }   # when this is stopped, so is the deleting
    $work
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
    [UpdateWindows.FolderSizer]::MeasureMany([string[]]@($Root), 8)[$Root]
}

# Get-FolderSizes for several drives at once: root -> (path -> size). Separate disks at the same time (it takes about as
# long as the slowest one), the drives on one disk together.
function Get-FolderSizesAll([string[]]$Roots) {
    if (-not @($Roots).Count) { return @{} }
    Add-FolderSizesType
    $all = [UpdateWindows.FolderSizer]::MeasureMany([string[]]@($Roots), 8)
    $out = @{}
    foreach ($k in $all.Keys) { $out[$k] = $all[$k] }
    $out
}

# Everything here that reads or cleans whole folders, on as many threads as the disk is good for.
function Add-FolderSizesType {
    if (-not ('UpdateWindows.FolderSizer' -as [type])) {
        Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.ComponentModel; using System.IO; using System.Runtime.InteropServices; using System.Security.Cryptography; using System.Text;
using System.Text.RegularExpressions; using System.Threading; using System.Threading.Tasks; using Microsoft.Win32.SafeHandles;
namespace UpdateWindows {
    // What kind of disk a path is on, for how many threads help there.
    public static class Disk {
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern SafeFileHandle CreateFile(string name, uint access, uint share, IntPtr security, uint mode, uint flags, IntPtr template);
        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool DeviceIoControl(SafeFileHandle device, uint code, int[] ask, int askSize, byte[] answer, int answerSize, out int got, IntPtr overlapped);
        [StructLayout(LayoutKind.Sequential)] struct Power { public byte OnMains, Battery, Percent, Saver; public int Left, Full; }
        [DllImport("kernel32.dll")] static extern bool GetSystemPowerStatus(out Power power);

        // Number: the physical disk (null when not known). Threads: 8 for NVMe, 4 for another SSD, 1 for a hard disk (its head
        // would only go back and forth), USB and what isn't known.
        static int Look(string path, out string number) {
            string root = ""; number = null;
            try { root = Path.GetPathRoot(Path.GetFullPath(path)).TrimEnd('\\'); } catch (ArgumentException) { } catch (NotSupportedException) { } catch (IOException) { }
            if (root.Length != 2) return 1;   // a network folder
            using (var h = CreateFile(@"\\.\" + root, 0, 3, IntPtr.Zero, 3, 0, IntPtr.Zero)) {
                if (h.IsInvalid) return 1;
                var a = new byte[1024]; int got;
                if (!DeviceIoControl(h, 0x2D1080, null, 0, a, a.Length, out got, IntPtr.Zero) || got < 12) return 1;   // several disks, say
                number = BitConverter.ToInt32(a, 0) + "." + BitConverter.ToInt32(a, 4);
                if (!DeviceIoControl(h, 0x2D1400, new[] { 7, 0, 0 }, 12, a, a.Length, out got, IntPtr.Zero) || got < 9 || a[8] != 0) return 1;   // it has to seek
                if (!DeviceIoControl(h, 0x2D1400, new[] { 0, 0, 0 }, 12, a, a.Length, out got, IntPtr.Zero) || got < 32) return 1;
                int bus = BitConverter.ToInt32(a, 28);
                return bus == 17 ? 8 : bus == 3 || bus == 8 || bus == 10 || bus == 11 || bus == 16 ? 4 : 1;   // ATA, RAID, SAS, SATA, Storage Spaces
            }
        }
        public static int Threads(string path, int most) { string number; return Limit(Look(path, out number), most); }
        static int Limit(int threads, int most) {
            Power p;
            if (GetSystemPowerStatus(out p) && p.OnMains == 0) most = Math.Min(most, 2);
            return Math.Max(1, Math.Min(Math.Min(threads, most), Environment.ProcessorCount));
        }
        // Does work for paths on several disks: the disks at the same time, those on one disk together.
        public static void Each(IEnumerable<string> paths, int most, Action<List<string>, int> work) {
            var disks = new Dictionary<string, List<string>>(); var threads = new Dictionary<string, int>(); var roots = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            foreach (string path in paths) {
                string root = Path.GetPathRoot(Path.GetFullPath(path)), disk;
                if (!roots.TryGetValue(root, out disk)) {
                    int n = Look(root, out disk);
                    roots[root] = disk = disk ?? "";
                    if (!disks.ContainsKey(disk)) { disks[disk] = new List<string>(); threads[disk] = Limit(n, most); }
                }
                disks[disk].Add(path);
            }
            var tasks = new List<Task>();
            foreach (var d in disks) { var mine = d.Value; int n = threads[d.Key]; tasks.Add(Task.Factory.StartNew(() => work(mine, n), TaskCreationOptions.LongRunning)); }
            Task.WaitAll(tasks.ToArray());
        }
    }

    // Work that a few threads take from one pile; doing a piece can add more. (One thread per top folder leaves one of them
    // alone with the biggest.)
    static class Pile {
        public static void Work<T>(IEnumerable<T> first, int threads, ThreadPriority priority, CancellationToken stop, Action<T, List<T>> each) {
            var pile = new Stack<T>(first); var gate = new object(); int busy = 0; Exception wrong = null;
            ThreadStart run = () => {
                var more = new List<T>();
                while (true) {
                    T piece;
                    lock (gate) {
                        while (pile.Count == 0 && busy > 0 && wrong == null) Monitor.Wait(gate);
                        if (pile.Count == 0 || wrong != null || stop.IsCancellationRequested) { Monitor.PulseAll(gate); return; }
                        piece = pile.Pop(); busy++;
                    }
                    more.Clear();
                    Exception e = null;
                    try { each(piece, more); } catch (Exception x) { e = x; }
                    lock (gate) {
                        busy--; wrong = wrong ?? e;
                        foreach (var m in more) pile.Push(m);
                        if (more.Count > 0 || busy == 0 || wrong != null) Monitor.PulseAll(gate);
                    }
                }
            };
            var all = new Thread[threads];
            for (int i = 0; i < threads; i++) { all[i] = new Thread(run) { IsBackground = true, Priority = priority }; all[i].Start(); }
            foreach (var t in all) t.Join();
            if (wrong != null) throw new InvalidOperationException(wrong.Message, wrong);
        }
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode, Pack = 4)]
    struct Entry {
        public uint Attributes; public long Created, Accessed, Written; public uint SizeHigh, SizeLow, Tag, Reserved;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string Name;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 14)] public string Short;
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr FindFirstFileEx(string name, int level, out Entry data, int op, IntPtr filter, int flags);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool FindNextFile(IntPtr find, out Entry data);
        [DllImport("kernel32.dll")] static extern bool FindClose(IntPtr find);

        public long Size { get { return ((long)SizeHigh << 32) + SizeLow; } }
        public bool IsFolder { get { return (Attributes & 0x10) != 0; } }
        public bool HasTag { get { return (Attributes & 0x400) != 0; } }
        // A real link: OneDrive's folders have a tag too.
        public bool IsLink { get { return HasTag && (Tag & 0x20000000) != 0; } }
        // What is in a folder, read in big pieces and without short names; nothing when it may not be read.
        public static IEnumerable<Entry> In(string folder) {
            Entry e;
            IntPtr find = FindFirstFileEx(folder + "\\*", 1, out e, 0, IntPtr.Zero, 2);
            if (find == new IntPtr(-1)) yield break;
            try { do { if (e.Name != "." && e.Name != "..") yield return e; } while (FindNextFile(find, out e)); }
            finally { FindClose(find); }
        }
    }

    // What a cleanup removed: totals per group and the largest things, for there can be hundreds of thousands.
    public sealed class CleanupRecord {
        public const int Most = 1000;
        public sealed class Item { public string Path; public long Bytes; }   // Bytes: -1 when not known
        public sealed class Group {
            public string Name; public int Count, Known; public double Bytes;
            internal List<Item> Items = new List<Item>();
            internal void Trim() {
                Items.Sort((a, b) => a.Bytes != b.Bytes ? b.Bytes.CompareTo(a.Bytes) : string.Compare(a.Path, b.Path, StringComparison.OrdinalIgnoreCase));
                if (Items.Count > Most) Items.RemoveRange(Most, Items.Count - Most);
            }
        }
        readonly List<Group> groups = new List<Group>();
        public void Add(string group, string path, long bytes) {
            lock (groups) {
                Group g = groups.Find(x => string.Equals(x.Name, group, StringComparison.OrdinalIgnoreCase));
                if (g == null) groups.Add(g = new Group { Name = group });
                g.Count++;
                if (bytes >= 0) { g.Known++; g.Bytes += bytes; }
                g.Items.Add(new Item { Path = path, Bytes = Math.Max(-1, bytes) });
                if (g.Items.Count >= 4 * Most) g.Trim();
            }
        }
        public Group[] Groups { get { lock (groups) return groups.ToArray(); } }
        // The largest of a group, biggest first.
        public Item[] Largest(Group group) { lock (groups) { group.Trim(); return group.Items.ToArray(); } }
    }

    // Deleting that goes on on threads of its own.
    public sealed class Removal {
        internal int count; internal long bytes; internal Task Task; readonly CancellationTokenSource stop = new CancellationTokenSource();
        internal CancellationToken Token { get { return stop.Token; } }
        public int Count { get { return count; } }
        public long Bytes { get { return Interlocked.Read(ref bytes); } }
        public bool Wait(int milliseconds) { return Task.Wait(milliseconds); }
        public void Stop() { stop.Cancel(); try { Task.Wait(5000); } catch (AggregateException) { } }
    }

    public static class SafeDelete {
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern SafeFileHandle CreateFile(string name, uint access, uint share, IntPtr security, uint mode, uint flags, IntPtr template);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern uint GetFinalPathNameByHandle(SafeFileHandle file, StringBuilder path, uint size, uint flags);
        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool SetFileInformationByHandle(SafeFileHandle file, int kind, ref int info, int size);
        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool GetFileTime(SafeFileHandle file, out long created, out long accessed, out long written);
        const uint Delete = 0x00010000, List = 1, ReadAttributes = 0x80, ShareAll = 7, ShareReadWrite = 3, Existing = 3, Folders = 0x02000000, NoFollow = 0x00200000;

        [ThreadStatic] static StringBuilder buffer;   // 64 KB, so not a new one for each file
        static string Final(SafeFileHandle file) {
            var path = buffer ?? (buffer = new StringBuilder(32768));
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
        // Starts deleting the old files under a folder, or that single file. What goes is added to the record, when there is one.
        public static Removal Old(string path, DateTime cutoff, CleanupRecord record, string group, int threads) {
            var gone = new Removal();
            gone.Task = Task.Factory.StartNew(() => Old(path, cutoff, record, group, threads, gone), TaskCreationOptions.LongRunning);
            return gone;
        }
        static void Old(string path, DateTime cutoff, CleanupRecord record, string group, int threads, Removal gone) {
            bool single = File.Exists(path);
            if (!single && !Directory.Exists(path)) return;
            string root = single ? Path.GetDirectoryName(Path.GetFullPath(path)) : path;
            // Held open while it works, so it can't be swapped itself.
            using (var held = CreateFile(root, List | ReadAttributes, ShareReadWrite, IntPtr.Zero, Existing, Folders | NoFollow, IntPtr.Zero)) {
                if (held.IsInvalid) return;
                if ((File.GetAttributes(root) & FileAttributes.ReparsePoint) != 0) return;
                string under = Final(held);
                if (under == null || !string.Equals(Plain(under), Long(root), StringComparison.OrdinalIgnoreCase)) return;
                under = under.TrimEnd('\\') + "\\";
                long before = cutoff.ToFileTimeUtc();
                FileWalker.Walk(path, threads, gone.Token, cutoff, (file, bytes, old) => {
                    if (!old || !One(file, under, before)) return;
                    Interlocked.Increment(ref gone.count); Interlocked.Add(ref gone.bytes, bytes);
                    if (record != null) record.Add(group, file, bytes);
                });
            }
        }
        // Asks the open file itself for its dates: the folder's list can be behind (a file being written, or with a second
        // name), the file can be a new one by now, and Windows takes the name "x." for "x".
        public static bool One(string file, string under, long before) {
            using (var h = CreateFile(file, Delete | ReadAttributes, ShareAll, IntPtr.Zero, Existing, NoFollow, IntPtr.Zero)) {
                if (h.IsInvalid) return false;
                string real = Final(h);
                if (real == null || !real.StartsWith(under, StringComparison.OrdinalIgnoreCase)) return false;
                long created, accessed, written;
                if (!GetFileTime(h, out created, out accessed, out written) || created >= before || written >= before) return false;
                int how = 0x11;   // delete, read-only ones too (FileDispositionInfoEx); not every file system knows it
                if (SetFileInformationByHandle(h, 21, ref how, 4)) return true;
                how = 1;
                return SetFileInformationByHandle(h, 4, ref how, 4);
            }
        }
    }

    public static class FileWalker {
        // Bytes of all files, and of the old ones.
        public static long[] Measure(string path, DateTime cutoff, int threads) {
            long all = 0, old = 0;
            Walk(path, threads, CancellationToken.None, cutoff, (f, bytes, isOld) => { Interlocked.Add(ref all, bytes); if (isOld) Interlocked.Add(ref old, bytes); });
            return new[] { all, old };
        }
        internal delegate void Seen(string file, long bytes, bool old);
        struct Piece { public string Folder; public List<Entry> Files; }   // a folder to look into (Files: null), or some of its files
        // Calls each, on several threads, for every file under a folder (or that single file). Old: both its dates are before the
        // cutoff. (Without \\?\ in front, so that paths of 260 characters or more are left alone, as everywhere in the cleanup.)
        internal static void Walk(string path, int threads, CancellationToken stop, DateTime cutoff, Seen each) {
            long before = cutoff.ToFileTimeUtc();
            if (File.Exists(path)) {
                var f = new FileInfo(path);
                each(f.FullName, f.Length, f.LastWriteTimeUtc.ToFileTimeUtc() < before && f.CreationTimeUtc.ToFileTimeUtc() < before);
                return;
            }
            if (!Directory.Exists(path)) return;
            Pile.Work(new[] { new Piece { Folder = Path.GetFullPath(path).TrimEnd('\\') } }, threads, ThreadPriority.Normal, stop, (piece, more) => {
                var files = piece.Files;
                if (files == null) {
                    files = new List<Entry>();
                    foreach (var e in Entry.In(piece.Folder)) {
                        if (!e.IsFolder) files.Add(e);
                        else if (!e.HasTag) more.Add(new Piece { Folder = piece.Folder + "\\" + e.Name });
                    }
                    // A folder with very many files is shared between the threads.
                    for (int i = 256; i < files.Count; i += 256) more.Add(new Piece { Folder = piece.Folder, Files = files.GetRange(i, Math.Min(256, files.Count - i)) });
                    if (files.Count > 256) files.RemoveRange(256, files.Count - 256);
                }
                foreach (var e in files) {
                    if (stop.IsCancellationRequested) return;
                    each(piece.Folder + "\\" + e.Name, e.Size, e.Written < before && e.Created < before);
                }
            });
        }
    }

    public static class FolderSizer {
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern uint GetCompressedFileSizeW(string name, out uint high);
        // The space a file takes up: a sparse one, or one that is only in the cloud, says it is far bigger.
        static long OnDisk(Entry e, string folder) {
            const uint partly = 0x200 | 0x1000 | 0x400000;   // sparse, offline, recalled when read
            if ((e.Attributes & partly) == 0) return e.Size;
            uint high, low = GetCompressedFileSizeW(folder + "\\" + e.Name, out high);
            return low == 0xFFFFFFFF && Marshal.GetLastWin32Error() != 0 ? e.Size : ((long)high << 32) + low;
        }
        class Total { public long Bytes; }
        // First, Second: the level-1 and level-2 folders this one belongs to.
        struct Folder { public string Path; public Dictionary<string, Total> Sizes; public Total First, Second; public int Level; }

        // Sizes of the level-1 and level-2 folders under each root. Several threads read folders from one pile per disk;
        // links are not followed.
        public static Dictionary<string, Dictionary<string, long>> MeasureMany(string[] roots, int most) {
            var found = new Dictionary<string, Dictionary<string, Total>>(StringComparer.OrdinalIgnoreCase);
            foreach (string root in roots) found[root] = new Dictionary<string, Total>(StringComparer.OrdinalIgnoreCase);
            Disk.Each(found.Keys, most, (mine, threads) => {
                var first = new List<Folder>();
                foreach (string root in mine) first.Add(new Folder { Path = Path.GetFullPath(root).TrimEnd('\\'), Sizes = found[root] });
                Pile.Work(first, threads, ThreadPriority.Normal, CancellationToken.None, Look);
            });
            var all = new Dictionary<string, Dictionary<string, long>>(StringComparer.OrdinalIgnoreCase);
            foreach (var f in found) {
                var sizes = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
                foreach (var s in f.Value) sizes[s.Key] = s.Value.Bytes;
                all[f.Key] = sizes;
            }
            return all;
        }
        static void Look(Folder d, List<Folder> more) {
            string full = d.Path.StartsWith(@"\\") ? d.Path : @"\\?\" + d.Path;   // paths of any length
            long bytes = 0;
            foreach (var e in Entry.In(full)) {
                if (e.HasTag) continue;
                if (!e.IsFolder) { if (d.Level > 0) bytes += OnDisk(e, full); continue; }
                var sub = new Folder { Path = d.Path + "\\" + e.Name, Sizes = d.Sizes, First = d.First, Second = d.Second, Level = d.Level + 1 };
                if (sub.Level <= 2) {   // empty ones are listed too
                    var total = new Total();
                    lock (d.Sizes) d.Sizes[sub.Path] = total;
                    if (sub.Level == 1) sub.First = total; else sub.Second = total;
                }
                more.Add(sub);
            }
            if (d.First != null) Interlocked.Add(ref d.First.Bytes, bytes);
            if (d.Second != null) Interlocked.Add(ref d.Second.Bytes, bytes);
        }
    }

    public static class BigFiles {
        public sealed class Found { public string Path; public long Bytes; }
        // The files of min bytes or more. Not: links, files that are only online, the folders named (topNames: only at the top) and skipPaths.
        public static Found[] Find(string root, long min, string topNames, string names, string[] skipPaths, int threads, CancellationToken stop) {
            var how = RegexOptions.IgnoreCase | RegexOptions.CultureInvariant;
            var top = new Regex(topNames + "|" + names, how); var below = new Regex(names, how);
            var skip = Array.ConvertAll(skipPaths, p => p.TrimEnd('\\') + "\\");
            var found = new List<Found>();
            string start = Path.GetFullPath(root).TrimEnd('\\');
            Pile.Work(new[] { start }, threads, ThreadPriority.BelowNormal, stop, (dir, more) => {
                var not = dir == start ? top : below;
                foreach (var e in Entry.In(dir)) {
                    if (stop.IsCancellationRequested) return;
                    if (!e.IsFolder) {
                        if (e.Size >= min && (e.Attributes & 0x441000) == 0 && !e.IsLink) lock (found) found.Add(new Found { Path = dir + "\\" + e.Name, Bytes = e.Size });
                        continue;
                    }
                    if ((e.Attributes & 0x40000) != 0 || e.IsLink || not.IsMatch(e.Name)) continue;
                    string full = dir + "\\" + e.Name;
                    if (!Array.Exists(skip, p => (full + "\\").StartsWith(p, StringComparison.OrdinalIgnoreCase))) more.Add(full);
                }
            });
            found.Sort((a, b) => string.Compare(a.Path, b.Path, StringComparison.OrdinalIgnoreCase));
            return found.ToArray();
        }

        // A fingerprint from its size and 1 MB from its start, middle and end.
        public static string Fingerprint(string path) {
            const int chunk = 1 << 20;
            using (var s = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite, 1))
            using (var sha = SHA256.Create()) {
                var buffer = new byte[chunk]; long length = s.Length, last = -1;
                foreach (long at in new[] { 0, Math.Max(0, length / 2 - chunk / 2), Math.Max(0, length - chunk) }) {
                    if (at == last) continue;
                    s.Position = last = at;
                    int n = 0, got;
                    while (n < chunk && (got = s.Read(buffer, n, chunk - n)) > 0) n += got;
                    sha.TransformBlock(buffer, 0, n, null, 0);
                }
                sha.TransformFinalBlock(buffer, 0, 0);
                return length + "-" + BitConverter.ToString(sha.Hash).Replace("-", "");
            }
        }
        // Those of many files, on a few threads with a low priority; null for one that can't be read.
        public static string[] Fingerprints(string[] paths, int most) {
            var prints = new Dictionary<string, string>();
            Disk.Each(new HashSet<string>(paths), most, (mine, threads) => Pile.Work(mine, threads, ThreadPriority.BelowNormal, CancellationToken.None, (path, more) => {
                string print = null;
                try { print = Fingerprint(path); } catch (IOException) { } catch (UnauthorizedAccessException) { } catch (System.Security.SecurityException) { } catch (ArgumentException) { } catch (NotSupportedException) { }
                lock (prints) prints[path] = print;
            }));
            return Array.ConvertAll(paths, p => prints[p]);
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

# The tips, suggestions and ads that Windows shows, each with the values that switch it, under
# HKCU:\Software\Microsoft\Windows\CurrentVersion: 1 (or not there) is on, 0 is off. The same as the switches in Windows' own
# Settings, which has them on six pages.
$QuietItems = @(
    @{ Key = 'start'; Name = 'Suggestions in Start'; Where = 'Start'; What = 'Tips, and apps from the Store to try'
       Values = 'Explorer\Advanced|Start_IrisRecommendations', 'ContentDeliveryManager|SubscribedContent-338388Enabled' }
    @{ Key = 'search'; Name = 'Search highlights'; Where = 'Search'; What = 'Pictures and links about the day in the search box'
       Values = @('SearchSettings|IsDynamicSearchBoxEnabled') }
    @{ Key = 'lock'; Name = 'Fun facts and tips'; Where = 'Lock screen'; What = 'The lines of text over the picture; the picture stays'
       Values = 'ContentDeliveryManager|RotatingLockScreenOverlayEnabled', 'ContentDeliveryManager|SubscribedContent-338387Enabled' }
    @{ Key = 'settings'; Name = 'Suggestions in Settings'; Where = 'Settings'; What = 'Offers and content at the top of its pages'
       Values = 'ContentDeliveryManager|SubscribedContent-338393Enabled', 'ContentDeliveryManager|SubscribedContent-353694Enabled', 'ContentDeliveryManager|SubscribedContent-353696Enabled' }
    @{ Key = 'tips'; Name = 'Tips about Windows'; Where = 'Notifications'; What = 'Notifications with tips and suggestions while you work'
       Values = @('ContentDeliveryManager|SubscribedContent-338389Enabled') }
    @{ Key = 'welcome'; Name = "What's new after an update"; Where = 'After signing in'; What = 'The welcome page that opens after a big Windows update'
       Values = @('ContentDeliveryManager|SubscribedContent-310093Enabled') }
    @{ Key = 'finish'; Name = 'Finish setting up this PC'; Where = 'After signing in'; What = 'Questions about Microsoft 365, OneDrive and your phone'
       Values = @('UserProfileEngagement|ScoobeSystemSettingEnabled') }
    @{ Key = 'explorer'; Name = 'Offers in File Explorer'; Where = 'File Explorer'; What = 'Messages from OneDrive and the like above your files'
       Values = @('Explorer\Advanced|ShowSyncProviderNotifications') }
    @{ Key = 'apps'; Name = 'Apps that come by themselves'; Where = 'Start'; What = 'Games and apps that Windows installs as a suggestion'
       Values = @('ContentDeliveryManager|SilentInstalledAppsEnabled') }
    @{ Key = 'ads'; Name = 'Ads picked for you'; Where = 'Apps'; What = 'Ads that go by what you do. Off: other ads, not fewer'
       Values = @('AdvertisingInfo|Enabled') }
    @{ Key = 'personal'; Name = 'Tips picked for you'; Where = 'All of Windows'; What = 'Tips and offers that go by how you use this PC'
       Values = @('Privacy|TailoredExperiencesWithDiagnosticDataEnabled') }
)
$QuietRoot = 'HKCU:\Software\Microsoft\Windows\CurrentVersion'

# Those, each with Enabled: on as long as one of its values is.
function Get-QuietSwitches([string]$Root = $QuietRoot) {
    foreach ($q in $QuietItems) {
        $on = $false
        foreach ($v in $q.Values) {
            $path, $name = $v -split '\|'
            $now = (Get-ItemProperty -LiteralPath "$Root\$path" -Name $name -ErrorAction SilentlyContinue).$name
            if ($null -eq $now -or "$now" -ne '0') { $on = $true }
        }
        [pscustomobject]@{ Key = $q.Key; Name = $q.Name; Where = $q.Where; What = $q.What; Enabled = $on }
    }
}

# Switches one of them, for the account that runs this.
function Set-QuietSwitch([string]$Key, [bool]$Enabled, [string]$Root = $QuietRoot) {
    $item = @($QuietItems | Where-Object { $_.Key -eq $Key })[0]
    if (-not $item) { throw "There is no switch '$Key'." }
    foreach ($v in $item.Values) {
        $path, $name = $v -split '\|'
        if (-not (Test-Path -LiteralPath "$Root\$path")) { [void](New-Item -Path "$Root\$path" -Force -ErrorAction Stop) }
        Set-ItemProperty -LiteralPath "$Root\$path" -Name $name -Value ([int]$Enabled) -Type DWord -ErrorAction Stop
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
