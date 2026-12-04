# Step helpers (loaded by lib\StepHelpers.ps1). Files: duplicates, games on the Windows drive, the Downloads folder, biggest files.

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
