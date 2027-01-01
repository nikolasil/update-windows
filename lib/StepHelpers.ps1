# Helpers available inside every step (each step runs in its own runspace, which loads this file)
# and in update.ps1 itself. Keep this file free of side effects: it should only define functions.

# A script file of this tool, ready for . or &: several times faster than giving those the path, which adds up
# with dozens of files. The path itself (which works too) for one that isn't plain ASCII, as Windows PowerShell
# reads such a file its own way, or that has mistakes, so that it says what is wrong.
function Get-ScriptFile([string]$Path) {
    $text = [IO.File]::ReadAllText($Path)
    if ($text -match '[^\x00-\x7F]') { return $Path }
    $mistakes = $null
    $parsed = [Management.Automation.Language.Parser]::ParseInput($text, $Path, [ref]$null, [ref]$mistakes)
    if ($mistakes.Count) { $Path } else { $parsed.GetScriptBlock() }
}

# $Text in single quotes, for a script or a settings file. Curly quotes (Bob's, as phones and Word write it) end a text in
# PowerShell too, so they are doubled as well.
function ConvertTo-QuotedText([string]$Text) { "'" + [Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($Text) + "'" }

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

# For a step that began early, only to look: waits until the steps that prepare the PC (restore point, driver backup) are
# done and nobody else holds $Locks ('msi', 'network:shared'), which it has from then on. Before it, change nothing: the
# step's other locks are free meanwhile. $false: the run is being stopped, so change nothing and return. Without a run
# around it (a step by itself, one after another): $true at once. The wait doesn't count towards the time limit.
function Wait-StepGate([string[]]$Locks) {
    $worker = Get-Variable StepWorker -Scope Global -ValueOnly -ErrorAction SilentlyContinue   # StepWorker in launcher\StepRunner.cs
    if ($worker) { $worker.WaitAtGate($Locks) } else { $true }
}

# Writes a text file the safe way: to a .tmp file next to it first, then moved over the old one, so
# a power cut leaves the old file or the new one, never half of either (a broken settings.local.psd1
# loses KeepPackages, a broken history.csv the run history). The .tmp file is flushed to the disk
# before the move: otherwise Windows may save the move first and the data later, and a power cut in
# between leaves an empty file. The bytes are what Set-Content -Encoding UTF8 writes (BOM, CRLF).
function Write-FileSafely([string]$Path, [string[]]$Lines) {
    # .NET resolves a relative path against the process's folder, not PowerShell's.
    $Path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    $tmp = "$Path.$PID.tmp"
    try {
        $bytes = (New-Object Text.UTF8Encoding $true).GetPreamble() + [Text.Encoding]::UTF8.GetBytes((@($Lines | ForEach-Object { "$_`r`n" }) -join ''))
        $stream = [IO.File]::Open($tmp, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None)
        try { $stream.Write($bytes, 0, $bytes.Length); $stream.Flush($true) } finally { $stream.Dispose() }
        # An antivirus or a backup can have one of them open for a moment. (Not Move-Item -Force: that deletes the old one
        # first, and then may not get the new one in its place.)
        for ($try = 1; ; $try++) {
            try {
                if ([IO.File]::Exists($Path)) { [IO.File]::Replace($tmp, $Path, [NullString]::Value, $true) } else { [IO.File]::Move($tmp, $Path) }
                break
            } catch { if ($try -ge 4) { throw }; Start-Sleep -Milliseconds 200 }
        }
    } catch {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        throw
    }
}

# Writes one of the small files in update-logs\state that the program's windows read all the time: tried a few times, and
# never fails the run.
function Save-StateFile([string]$Path, [string]$Text) {
    foreach ($try in 1..3) {
        try { [void][IO.Directory]::CreateDirectory((Split-Path $Path)); Write-FileSafely $Path @($Text); return }
        catch { Start-Sleep -Milliseconds 40 }
    }
}

# Windows PowerShell 5.1 may default to old TLS versions that the PowerShell Gallery refuses.
function Enable-Tls12 {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
}

# Arguments every unattended winget install/upgrade needs.
function Get-WingetArgs {
    '--accept-source-agreements', '--accept-package-agreements', '--silent', '--disable-interactivity'
}

# Who signed the installer winget would use for package $Id: @{ Signer (the certificate's name, or
# $null); Status ('Valid', 'NotSigned', 'HashMismatch', ... or 'unknown' when it couldn't be
# downloaded or isn't a file Windows signs) }. Downloads it to a temporary folder, then deletes it.
function Get-InstallerSigner([string]$Id) {
    $dir = Join-Path ([IO.Path]::GetTempPath()) "update-windows-installer-$(Get-Random)"
    try {
        winget download --id $Id --exact --download-directory $dir --accept-source-agreements --accept-package-agreements --disable-interactivity *> $null
        $global:LASTEXITCODE = 0
        $file = Get-ChildItem -LiteralPath $dir -Recurse -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Extension -in '.exe', '.msi', '.msix', '.msixbundle', '.appx', '.appxbundle' } | Sort-Object Length -Descending | Select-Object -First 1
        if (-not $file) { return @{ Signer = $null; Status = 'unknown' } }
        $sig = Get-AuthenticodeSignature -LiteralPath $file.FullName
        $name = if ($sig.SignerCertificate) { ConvertTo-SignerName $sig.SignerCertificate.Subject }
        @{ Signer = $name; Status = "$($sig.Status)" }
    } catch {
        @{ Signer = $null; Status = 'unknown' }
    } finally {
        Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# A certificate subject ("CN=Google LLC, O=Google LLC, L=Mountain View, ...") as a name: its CN.
function ConvertTo-SignerName([string]$Subject) {
    if ($Subject -match '(^|,\s*)CN="?([^",]+)"?') { $Matches[2].Trim() } else { $Subject }
}

# Why an installer's signer ($New, from Get-InstallerSigner) is a worry, given the one seen last time
# ($Old): signed by someone else, or not validly signed any more. $null when it's fine, the first
# time, or when it couldn't be checked.
function Test-SignerChange([string]$Old, $New) {
    if (-not $Old -or -not $New -or $New.Status -eq 'unknown') { return $null }
    if ($New.Status -ne 'Valid') { return "its installer isn't validly signed any more ($($New.Status); last time by '$Old')" }
    if ($New.Signer -ne $Old) { return "its installer is signed by '$($New.Signer)', last time by '$Old'" }
    $null
}

# winget's own exit codes in words, for the ones that say what to do about it.
function Get-WingetFailure([int]$Code) {
    switch ($Code) {
        -1978335224 { 'the download failed' }                                          # 0x8A150008
        -1978335216 { 'it has no installer that fits this PC' }                        # 0x8A150010
        -1978334975 { 'the app is open: close it first' }                              # 0x8A150101
        -1978334974 { 'another installation was in progress' }                         # 0x8A150102
        -1978334973 { 'some of its files are in use: close it first' }                 # 0x8A150103
        -1978334971 { 'the disk is full' }                                             # 0x8A150105
        -1978334969 { 'it needs the Internet' }                                        # 0x8A150107
        -1978334966 { 'the PC needs a restart first' }                                 # 0x8A15010A
        -1978334964 { 'its installer was cancelled' }                                  # 0x8A15010C
        -1978334961 { "this PC's rules don't allow it" }                               # 0x8A15010F
        default { "winget exit code $Code" }
    }
}

# Whether winget lists package $Id at $Version (an installer that reported an error may have updated).
function Test-WingetVersionInstalled([string]$Id, [string]$Version) {
    $listed = @(winget list --id $Id --exact --accept-source-agreements --disable-interactivity 2>$null)
    $global:LASTEXITCODE = 0
    [bool]@($listed -match "(^|\s)$([regex]::Escape($Id))\s+$([regex]::Escape($Version))(\s|$)").Count
}

# How many runs in a row each package has failed (a hashtable, or what Get-StepState gives back),
# after this run: one more for those in $Failed, gone for those in $Updated and those that had no update waiting ($Listed: the
# ones that had).
function Update-FailStreaks($Old, [string[]]$Failed, [string[]]$Updated, [string[]]$Listed) {
    $h = @{}
    if ($Old -is [System.Collections.IDictionary]) { foreach ($k in $Old.Keys) { $h["$k"] = [int]$Old[$k] } }
    elseif ($Old) { foreach ($p in $Old.PSObject.Properties) { $h[$p.Name] = [int]$p.Value } }
    foreach ($id in @($Failed | Where-Object { $_ })) { $h[$id] = $(if ($h.ContainsKey($id)) { $h[$id] } else { 0 }) + 1 }
    foreach ($id in @($Updated | Where-Object { $_ })) { $h.Remove($id) }
    if ($PSBoundParameters.ContainsKey('Listed')) { foreach ($id in @($h.Keys)) { if ($Listed -notcontains $id) { $h.Remove($id) } } }
    $h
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
# cut at the header's column starts. Lines before the header and after the table are left out. A second table, or one after
# "... require explicit targeting for upgrade:", has the apps that winget only updates when asked for by name: Explicit.
function ConvertFrom-WingetTable([string[]]$Lines) {
    # Chinese, Japanese and Korean letters are two columns wide: a filler after each makes positions match the screen.
    $wide = '[\u1100-\u115F\u2E80-\uA4CF\uAC00-\uD7A3\uF900-\uFAFF\uFE30-\uFE6F\uFF00-\uFF60\uFFE0-\uFFE6]'
    $all = @($Lines | ForEach-Object { "$_" -replace '^.*\r', '' -replace $wide, "`$0$([char]0)" })   # progress spinners end in \r
    $h = -1
    for ($i = 0; $i -lt $all.Count; $i++) { if ($all[$i] -cmatch '^Name\s+Id\s+Version') { $h = $i; break } }
    if ($h -ge 0) {
        $head = $all[$h]
        $cols = @('Name', 'Id', 'Version', 'Available', 'Source') | Where-Object { $head -cmatch "\b$_\b" } |
            ForEach-Object { @{ Name = $_; Start = $head.IndexOf($_) } } | Sort-Object { $_.Start }
    } else {
        # In another language: the line above the dashes, when it has all five columns, which are always in this
        # order. (Without the last one when only one source was asked for.)
        for ($i = 1; $i -lt $all.Count; $i++) { if ($all[$i] -match '^-{5,}\s*$') { $h = $i - 1; break } }
        if ($h -lt 0) { return }
        $words = @([regex]::Matches($all[$h], '\S+'))
        if ($words.Count -notin 4, 5) { return }
        $names = 'Name', 'Id', 'Version', 'Available', 'Source'
        $cols = @(for ($c = 0; $c -lt $words.Count; $c++) { @{ Name = $names[$c]; Start = $words[$c].Index } })
    }
    $explicit = [bool]@($all | Select-Object -First $h | Where-Object { $_ -match 'explicit targeting' }).Count
    for ($i = $h + 1; $i -lt $all.Count; $i++) {
        $line = $all[$i]
        if ($line -match '^-{5,}') { continue }
        if (-not $line.Trim() -or $line -match '^\d+ (upgrades?|packages?) ') { break }
        # A row that doesn't line up (an emoji in the name) would have its Id cut short: there's no space before a column then.
        if (@($cols | Where-Object { $_.Start -and $_.Start -le $line.Length -and $line[$_.Start - 1] -ne ' ' }).Count) { continue }
        $row = [ordered]@{}
        for ($c = 0; $c -lt $cols.Count; $c++) {
            $from = $cols[$c].Start
            $to = if ($c + 1 -lt $cols.Count) { $cols[$c + 1].Start } else { $line.Length }
            $row[$cols[$c].Name] = if ($line.Length -gt $from) { $line.Substring($from, [math]::Min($to, $line.Length) - $from).Replace([string][char]0, '').Trim() } else { '' }
        }
        if (-not $row.Id -or $row.Id -match '\s') { continue }   # no app: the line under the table in another language
        if ($explicit) { $row.Explicit = $true }
        [pscustomobject]$row
    }
    if ($i -lt $all.Count) { ConvertFrom-WingetTable $Lines[$i..($Lines.Count - 1)] | ForEach-Object { $_ | Add-Member Explicit $true -Force -PassThru } }
}

# What "winget upgrade" lists ($More: more options for it). winget writes UTF-8, and a run has the old DOS letters: an
# accent in a name would move the columns. Only around this call, as Windows' own old tools do use those letters.
function Get-WingetUpgrades([string[]]$More) {
    $was = [Console]::OutputEncoding
    try { [Console]::OutputEncoding = New-Object Text.UTF8Encoding $false } catch { }
    try { @(winget upgrade @More --accept-source-agreements --disable-interactivity 2>$null) }
    finally { try { [Console]::OutputEncoding = $was } catch { } }
}

# Without winget no app is updated: a warning, not a step passed over in silence.
function Write-MissingWinget {
    Write-Warning 'Your apps were not looked at: winget is missing. Open the Microsoft Store, install or update App Installer (winget is part of it), and run this step again.'
    Set-StepNote 'winget is missing'
    $global:LASTEXITCODE = 0
}

# The version in what "winget show" prints: the first line that is a name and a version, as the names are in Windows'
# language ("Version :" in French).
function Get-WingetShowVersion([string[]]$Lines) {
    foreach ($line in $Lines) { if ($line -match '^\s*[^\s:\uFF1A][^:\uFF1A]*[:\uFF1A]\s*(\d+(\.\d+)+)\s*$') { return [version]$Matches[1] } }
}

# The same for "winget list": everything that is installed.
function Get-WingetInstalled {
    $was = [Console]::OutputEncoding
    try { [Console]::OutputEncoding = New-Object Text.UTF8Encoding $false } catch { }
    try { @(winget list --accept-source-agreements --disable-interactivity 2>$null) }
    finally { try { [Console]::OutputEncoding = $was } catch { } }
}

# The apps in that list that a run updates: not the Store's, nor those to leave alone.
function Select-WingetApps($Apps, [string[]]$LeaveOut = @(@($Settings.WingetExclude) + @(Get-KeptPackages) | Where-Object { $_ })) {
    foreach ($a in @($Apps | Where-Object { $_.Id -and $_.Source -ne 'msstore' })) {
        if ($leaveOut -contains $a.Id) { Write-Host "Leaving $($a.Name) at $($a.Version): the settings say so." }
        elseif ($a.Explicit) { Write-Host "Leaving $($a.Name) at $($a.Version) ($($a.Available) is out): it updates itself when you use it, says winget." }
        else { $a }
    }
}

# Why what "winget upgrade" printed ($Lines; $Code: its exit code) doesn't say what is waiting, or $null when it
# does. An empty list alone could also mean that winget failed.
function Get-WingetListProblem([string[]]$Lines, [int]$Code) {
    if (@(ConvertFrom-WingetTable $Lines).Count) { return $null }
    # 0x8A150014 and 0x8A15002B: nothing found, no update that fits.
    if ($Code -notin 0, -1978335212, -1978335189) { return "winget couldn't list the updates (exit code $Code)" }
    if (@($Lines | Where-Object { "$_" -match '^-{5,}\s*$' }).Count) { return "winget's list of updates couldn't be read" }
    $null
}

# Whether this can be a winget id: none of what winget allows in no id, no comma (they come with commas between them), and
# nothing that looks like an option. (Menu.AppId in launcher\MenuItems.cs is the same.)
function Test-AppId([string]$Id) { $Id -match '\A[^\s\\/:*?"<>|,''\x00-\x1f-][^\s\\/:*?"<>|,''\x00-\x1f]{0,254}\z' }

# What winget prints, for the windows, which have no console: @{ Lines; Code }. It ends with whoever asked for it.
function Invoke-HiddenWinget([string]$Arguments, [int]$Minutes = 3) {
    $start = New-Object Diagnostics.ProcessStartInfo (Get-Command winget -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source, $Arguments
    $start.UseShellExecute = $false; $start.CreateNoWindow = $true; $start.RedirectStandardOutput = $true
    $start.StandardOutputEncoding = New-Object Text.UTF8Encoding $false
    $p = [Diagnostics.Process]::Start($start)
    try {
        $text = $p.StandardOutput.ReadToEndAsync()
        $until = (Get-Date).AddMinutes($Minutes)
        while (-not $p.WaitForExit(200)) { if ((Get-Date) -gt $until) { throw "winget didn't answer in $Minutes minutes" } }
        @{ Lines = @($text.Result -split '\r?\n'); Code = $p.ExitCode }
    } finally {
        if (-not $p.HasExited) { try { $p.Kill() } catch { Write-Verbose "It ended by itself: $_" } }
        $p.Dispose()
    }
}

# The apps that the winget step would update now, without the ones in $LeaveOut, to pick from: Id, Name, Version, Available.
# It can't be asked to stop halfway ($Stop); what runs it ends it.
function Get-AppUpdates([string[]]$LeaveOut, $Stop) {
    if (-not (Test-Tool winget)) { throw 'winget is missing, so updates of apps can''t be looked up. Open the Microsoft Store and install or update App Installer: winget is part of it.' }
    $r = Invoke-HiddenWinget 'upgrade --include-unknown --accept-source-agreements --disable-interactivity'
    if ($Stop -and $Stop.IsCancellationRequested) { return }
    $problem = Get-WingetListProblem $r.Lines $r.Code
    if ($problem) { throw "$problem. Check the internet connection and look again." }
    Select-WingetApps (ConvertFrom-WingetTable $r.Lines) @($LeaveOut | Where-Object { $_ })
}

# Whether the Windows Subsystem for Linux is there: Windows 11 has a wsl.exe without it too, which only offers to
# install it. One of its services comes with it.
function Test-WslInstalled { [bool]@(Get-Service WslService, LxssManager -ErrorAction SilentlyContinue).Count }

# Every installed Python: version -> python.exe (through the py launcher, or just 'python' without it).
function Get-Pythons {
    $pythons = [ordered]@{}
    if (Test-Tool py) {
        foreach ($line in (py -0p 2>$null)) {
            if ($line -match '^\s*-V:(\S+)\s+\*?\s*(.+\.exe)\s*$') { $pythons[$Matches[1]] = $Matches[2].Trim() }
        }
    }
    if (-not $pythons.Count -and (Test-Tool python)) {
        # (Windows has a python.exe that only says Python isn't installed: no version comes out of that one.)
        $version = "$(python -c "import sys; print('%d.%d' % sys.version_info[:2])" 2>$null)".Trim()
        if ($version -match '^\d+\.\d+$') { $pythons[$version] = (Get-Command python).Source }
    }
    $global:LASTEXITCODE = 0
    $pythons
}

# Where the node that runs is: its folder.
function Get-NodeFolder { Split-Path "$((Get-Command node -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source)" }

# Why the Node.js step mustn't install a newer one here, or $null.
function Get-NodeSkipReason {
    if (@(@($Settings.WingetExclude) + @(Get-KeptPackages) | Where-Object { "$_" -like 'OpenJS.NodeJS*' }).Count) { return 'kept on its version (settings)' }
    $dir = Get-NodeFolder
    # nvm makes this folder a link to the version picked; the others have folders of their own.
    $link = [bool]("$dir" -and ([IO.File]::GetAttributes($dir) -band [IO.FileAttributes]::ReparsePoint))
    if ($link -or "$dir".TrimEnd('\') -ne (Join-Path $env:ProgramFiles 'nodejs')) { return 'not from the Node.js installer - left alone' }
    $null
}

# Which Windows updates to leave out, from the settings
# (WindowsUpdateSkipDrivers, WindowsUpdateSkipKBs). BrowseOnly: what Windows lists under 'Optional updates'
# (previews, some drivers); it installs those only when you ask, and so do runs.
function Get-WindowsUpdateFilter {
    $filter = @{ BrowseOnly = $false }
    if ($Settings.WindowsUpdateSkipDrivers) { $filter.UpdateType = 'Software' }   # (a category's name depends on the language)
    # Whatever was typed around the number: 'KB5034441', 'kb 5034441', a whole title.
    $kbs = @($Settings.WindowsUpdateSkipKBs | ForEach-Object { [regex]::Matches("$_", '\d{6,8}') } | ForEach-Object { $_.Value } | Select-Object -Unique)
    if ($kbs.Count) { $filter.NotKBArticleID = $kbs }
    $filter
}

# Saves lists of what is installed into $Dir (one file per source) and returns the sources saved.
# Compare-AppLists (lib\Report.ps1) reads them back. To reinstall apps: winget import -i winget.json
function Save-AppLists([string]$Dir) {
    New-Item -ItemType Directory -Force -Path $Dir | Out-Null
    $saved = @()
    $file = { param($name) Join-Path $Dir $name }

    # The package managers' lists are made at the same time, each by its own program.
    # Packages winget can't reinstall are listed as messages; the file still has the rest.
    $jobs = @()
    $start = {
        param([string]$What, [string]$Tool, [string[]]$Arguments, [string]$Out)
        $exe = (Get-Command $Tool -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
        if (-not $exe) { return }
        # .cmd tools (npm, code) run through cmd.
        $quoted = @($Arguments | ForEach-Object { if ($_ -match '\s') { "`"$_`"" } else { $_ } }) -join ' '
        # One tool that can't be started costs only its own list.
        $p = try { if ($exe -match '\.(cmd|bat)$') { Start-Process cmd.exe -ArgumentList "/d /c `"`"$exe`" $quoted`"" -RedirectStandardOutput $Out -RedirectStandardError "$Out.err" -WindowStyle Hidden -PassThru }
             else { Start-Process $exe -ArgumentList $quoted -RedirectStandardOutput $Out -RedirectStandardError "$Out.err" -WindowStyle Hidden -PassThru } } catch { Write-Host "Couldn't list what $What has: $_"; return }
        $null = $p.Handle   # (without it, ExitCode stays empty)
        @{ What = $What; Process = $p; Out = $Out }
    }
    if (Test-Tool winget) { $jobs += & $start 'winget' 'winget' @('export', '-o', (& $file 'winget.json'), '--include-versions', '--accept-source-agreements', '--disable-interactivity') (& $file 'winget.out') }
    if (Test-Tool choco) { $jobs += & $start 'Chocolatey' 'choco' @('export', (& $file 'chocolatey.config'), '--include-version-numbers') (& $file 'choco.out') }
    if (Test-Tool npm) { $jobs += & $start 'npm' 'npm' @('ls', '-g', '--depth=0', '--json') (& $file 'npm-global.json') }
    if (Test-Tool code) { $jobs += & $start 'VS Code' 'code' @('--list-extensions', '--show-versions') (& $file 'vscode-extensions.txt') }
    $pythons = Get-Pythons
    # (A Python can be called "3.14[-64]": not a name for a file.)
    foreach ($v in $pythons.Keys) { $jobs += & $start 'pip' $pythons[$v] @('-m', 'pip', 'list', '--format=freeze', '--disable-pip-version-check') (& $file "pip-$($v -replace '[^\w.-]', '_').txt") }
    foreach ($j in @($jobs | Where-Object { $_ })) {
        if (-not $j.Process.WaitForExit(300000)) { try { $j.Process.Kill() } catch { } }
        Remove-Item -LiteralPath "$($j.Out).err" -Force -ErrorAction SilentlyContinue
        if ($j.Out -like '*.out') { Remove-Item -LiteralPath $j.Out -Force -ErrorAction SilentlyContinue }
        # winget and choco say how it went with their exit code; the others with what they printed.
        $ok = if ($j.What -in 'winget', 'Chocolatey') { $j.Process.ExitCode -eq 0 } else { (Test-Path -LiteralPath $j.Out) -and (Get-Item -LiteralPath $j.Out).Length -gt 0 }
        if ($ok -and $saved -notcontains $j.What) { $saved += $j.What }
    }
    $global:LASTEXITCODE = 0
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

# The rest, by topic (lib\helpers). They only define functions too.
. (Get-ScriptFile (Join-Path $PSScriptRoot 'helpers\App.ps1'))
. (Get-ScriptFile (Join-Path $PSScriptRoot 'helpers\Apps.ps1'))
. (Get-ScriptFile (Join-Path $PSScriptRoot 'helpers\Browsers.ps1'))
. (Get-ScriptFile (Join-Path $PSScriptRoot 'helpers\Cleanup.ps1'))
. (Get-ScriptFile (Join-Path $PSScriptRoot 'helpers\Drivers.ps1'))
. (Get-ScriptFile (Join-Path $PSScriptRoot 'helpers\Files.ps1'))
. (Get-ScriptFile (Join-Path $PSScriptRoot 'helpers\More.ps1'))
. (Get-ScriptFile (Join-Path $PSScriptRoot 'helpers\System.ps1'))
