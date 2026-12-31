# Step helpers (loaded by lib\StepHelpers.ps1). Files: duplicates, games on the Windows drive, the Downloads folder, biggest files.

# ----- Duplicate files (steps\848-duplicate-files.ps1) -----

# Every file of $MinBytes or more under $Root: Path, Bytes. Skips Windows' own folders, the Recycle Bin, app packages,
# folders it can't read, links, and OneDrive files that are only online (looking into one would download it). $Skip:
# folders to leave out. -SkipApps also skips where programs and games are installed (Program Files, ProgramData, Steam,
# Xbox, Epic, ...): they ship identical files on purpose, and those can't be deleted. $Stop: ends it early.
function Get-LargeFiles([string]$Root, [double]$MinBytes, [string[]]$Skip = @(), [switch]$SkipApps, [Threading.CancellationToken]$Stop = [Threading.CancellationToken]::None) {
    Add-LargeFilesType
    # Your own folder can be called Windows or Recovery too: those only count at the top of the drive.
    $top = '^(Windows|\$WinREAgent|\$SysReset|\$Windows\.~BT|\$Windows\.~WS|Recovery|Config\.Msi)$'
    $names = '\$Recycle\.Bin|System Volume Information|WindowsApps|WinSxS'
    if ($SkipApps) { $names += '|Program Files|Program Files \(x86\)|ProgramData|steamapps|SteamLibrary|XboxGames|Epic Games|Riot Games|GOG Games|GOG Galaxy|EA Games|Ubisoft Game Launcher|Battle\.net|ModifiableWindowsApps' }
    foreach ($f in [UpdateWindows.LargeFiles]::Find($Root, [long]$MinBytes, $top, "^($names)$", [string[]]@($Skip | Where-Object { $_ }), $Stop)) {
        [pscustomobject]@{ Path = $f.FullName; Bytes = [double]$f.Length }
    }
}

# Compiled, with a few threads: a whole drive takes PowerShell a minute or more.
function Add-LargeFilesType {
    if ('UpdateWindows.LargeFiles' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System; using System.Collections.Concurrent; using System.Collections.Generic; using System.IO; using System.Runtime.InteropServices; using System.Text.RegularExpressions; using System.Threading; using System.Threading.Tasks;
namespace UpdateWindows {
    public static class LargeFiles {
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode, Pack = 4)]
        struct FindData {
            public uint Attributes; public long Created, Accessed, Written; public uint SizeHigh, SizeLow, Tag, Reserved;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string Name;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 14)] public string Short;
        }
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr FindFirstFile(string name, out FindData data);
        [DllImport("kernel32.dll")] static extern bool FindClose(IntPtr find);

        // Links, but not OneDrive's folders, which have the same mark.
        static bool IsLink(FileSystemInfo f) {
            if ((f.Attributes & FileAttributes.ReparsePoint) == 0) return false;
            FindData data;
            IntPtr find = FindFirstFile(f.FullName, out data);
            if (find == new IntPtr(-1)) return true;
            FindClose(find);
            return (data.Tag & 0x20000000) != 0;
        }
        static void List(DirectoryInfo dir, long min, Regex skip, string[] skipPaths, Action<DirectoryInfo> into, ConcurrentQueue<FileInfo> found, CancellationToken stop) {
            try {
                foreach (var e in dir.EnumerateFileSystemInfos()) {
                    if (stop.IsCancellationRequested) return;
                    var sub = e as DirectoryInfo;
                    if (sub == null) {
                        var f = (FileInfo)e;
                        try { if (f.Length >= min && ((int)f.Attributes & 0x441000) == 0 && !IsLink(f)) found.Enqueue(f); } catch (IOException) { }
                        continue;
                    }
                    if (((int)sub.Attributes & 0x40000) != 0 || skip.IsMatch(sub.Name) || IsLink(sub)) continue;
                    string full = sub.FullName.TrimEnd('\\') + "\\";
                    if (Array.Exists(skipPaths, p => full.StartsWith(p.TrimEnd('\\') + "\\", StringComparison.OrdinalIgnoreCase))) continue;
                    into(sub);
                }
            } catch (UnauthorizedAccessException) { } catch (IOException) { } catch (System.Security.SecurityException) { }
        }
        public static FileInfo[] Find(string root, long min, string topNames, string names, string[] skipPaths, CancellationToken stop) {
            var how = RegexOptions.IgnoreCase | RegexOptions.CultureInvariant;
            var top = new Regex(topNames + "|" + names, how); var below = new Regex(names, how);
            var found = new ConcurrentQueue<FileInfo>();
            var level = new List<DirectoryInfo> { new DirectoryInfo(root) };
            for (bool first = true; level.Count > 0 && !stop.IsCancellationRequested; first = false) {
                var next = new ConcurrentQueue<DirectoryInfo>();
                var skip = first ? top : below;
                Parallel.ForEach(level, new ParallelOptions { MaxDegreeOfParallelism = 4 }, d => List(d, min, skip, skipPaths, next.Enqueue, found, stop));
                level = new List<DirectoryInfo>(next);
            }
            var all = found.ToArray();
            Array.Sort(all, (a, b) => string.Compare(a.FullName, b.FullName, StringComparison.OrdinalIgnoreCase));
            return all;
        }

        static int Fill(Stream s, byte[] buffer) {
            int n = 0, got;
            while (n < buffer.Length && (got = s.Read(buffer, n, buffer.Length - n)) > 0) n += got;
            return n;
        }
        // Whether two files hold the same, byte for byte.
        public static bool Same(string a, string b, CancellationToken stop) {
            using (var x = new FileStream(a, FileMode.Open, FileAccess.Read, FileShare.Read, 1, FileOptions.SequentialScan))
            using (var y = new FileStream(b, FileMode.Open, FileAccess.Read, FileShare.Read, 1, FileOptions.SequentialScan)) {
                if (x.Length != y.Length) return false;
                byte[] p = new byte[1 << 20], q = new byte[1 << 20];
                while (true) {
                    stop.ThrowIfCancellationRequested();
                    int n = Fill(x, p);
                    if (n != Fill(y, q)) return false;
                    if (n == 0) return true;
                    int i = 0;
                    for (; i + 8 <= n; i += 8) if (BitConverter.ToInt64(p, i) != BitConverter.ToInt64(q, i)) return false;
                    for (; i < n; i++) if (p[i] != q[i]) return false;
                }
            }
        }
    }
    public static class RecycleBin {
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct Op { public IntPtr Window; public uint Func; public string From, To; public ushort Flags; public int Aborted; public IntPtr Map; public string Title; }
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode, Pack = 1)]   // 32-bit Windows packs it
        struct Op32 { public IntPtr Window; public uint Func; public string From, To; public ushort Flags; public int Aborted; public IntPtr Map; public string Title; }
        [DllImport("shell32.dll", CharSet = CharSet.Unicode, EntryPoint = "SHFileOperationW")] static extern int Run(ref Op op);
        [DllImport("shell32.dll", CharSet = CharSet.Unicode, EntryPoint = "SHFileOperationW")] static extern int Run32(ref Op32 op);
        [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);
        // The window its question belongs to, or it could open behind it: this program's one in front, or else its main one. (Not
        // GetActiveWindow: in "Update Windows.exe" this runs on another thread than the windows.)
        static IntPtr Owner() {
            using (var me = System.Diagnostics.Process.GetCurrentProcess()) {
                IntPtr front = GetForegroundWindow(); uint of; GetWindowThreadProcessId(front, out of);
                return of == me.Id ? front : me.MainWindowHandle;
            }
        }
        // To the bin; Windows asks before it deletes for good what the bin can't hold (0x4000).
        public static int Send(string path, out bool stopped) {
            const ushort flags = 0x40 | 0x10 | 0x4 | 0x4000;
            string from = path + "\0\0"; int code;
            if (IntPtr.Size == 8) { var op = new Op { Window = Owner(), Func = 3, From = from, Flags = flags }; code = Run(ref op); stopped = op.Aborted != 0; }
            else { var op = new Op32 { Window = Owner(), Func = 3, From = from, Flags = flags }; code = Run32(ref op); stopped = op.Aborted != 0; }
            return code;
        }
    }
}
'@
}

# A fingerprint of a file from its size and 1 MB from its start, middle and end: files with the same
# one look the same (comparing every byte of big files would take too long; that's done before one is removed).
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

# ----- Biggest files (the menu) -----

# The $Top biggest files under $Root (Get-LargeFiles, from $MinBytes): Path, Bytes, Modified.
function Get-BiggestFiles([string]$Root, [int]$Top = 200, [double]$MinBytes = 50MB, [switch]$SkipApps, [Threading.CancellationToken]$Stop = [Threading.CancellationToken]::None) {
    @(Get-LargeFiles $Root $MinBytes -SkipApps:$SkipApps -Stop $Stop | Sort-Object Bytes -Descending | Select-Object -First $Top | ForEach-Object {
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

# Why each copy in $Ticked can't go, for those that can't: Path, Why. Compares all of it with a copy that stays
# ($Groups: Paths). ($Stop: ends it early; then nothing may go.)
function Compare-WithKeptCopy($Groups, [string[]]$Ticked, [Threading.CancellationToken]$Stop = [Threading.CancellationToken]::None) {
    Add-LargeFilesType
    foreach ($g in @($Groups)) {
        $going = @($g.Paths | Where-Object { $Ticked -contains $_ })
        if (-not $going.Count) { continue }
        $kept = @($g.Paths | Where-Object { $Ticked -notcontains $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) })
        foreach ($p in $going) {
            $why = 'it is not the same as the copy you keep'
            foreach ($k in $kept) {
                try { if ([UpdateWindows.LargeFiles]::Same($p, $k, $Stop)) { $why = $null; break } }
                catch { $why = "it couldn't be compared with the copy you keep ($($_.Exception.GetBaseException().Message))" }
            }
            if ($why) { [pscustomobject]@{ Path = $p; Why = $why } }
        }
    }
}

# Moves a file or folder to the Recycle Bin. When it doesn't fit there, Windows asks before it deletes it for good.
function Remove-FileToRecycleBin([string]$Path) {
    Add-LargeFilesType
    $stopped = $false
    $code = [UpdateWindows.RecycleBin]::Send([IO.Path]::GetFullPath($Path), [ref]$stopped)
    if ($stopped) { throw 'you kept it' }
    if ($code -ne 0 -or (Test-Path -LiteralPath $Path)) { throw "Windows couldn't move it: is it open in a program? (code $code)" }
}
