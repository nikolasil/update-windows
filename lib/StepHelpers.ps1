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

# Sets the short note shown next to the step in the summary, e.g. "5 updated".
# It works by writing a marker line to the step's output, so call it as a plain
# statement (don't assign or pipe its result). The last note a step sets wins.
function Set-StepNote([string]$Text) {
    "##note: $Text"   # the marker Invoke-Step looks for (lib\Runner.ps1)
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
function Show-BiggestFolders([string]$Root = "$env:SystemDrive\", [int]$Top = 8, [int]$Sub = 3) {
    Write-Host "Finding the biggest folders on $Root (can take a few minutes)..."
    $sizes = Get-FolderSizes $Root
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

# Pins the winget packages in WingetExclude so "winget upgrade --all" leaves them alone, and returns
# the IDs it pinned. Pins that already existed are left as they are (and not returned).
function Add-WingetExclusions {
    $added = @()
    foreach ($id in @($Settings.WingetExclude | Where-Object { $_ })) {
        winget pin add --id $id --exact --accept-source-agreements --disable-interactivity *> $null
        if ($LASTEXITCODE -eq 0) { $added += $id; Write-Host "Excluded $id from this run (WingetExclude)." }
        else { Write-Host "Not pinning $id - it isn't installed or is already pinned." }
    }
    $global:LASTEXITCODE = 0
    $added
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

# "161.0.1" or "158.0.8127.91" as a [version]; $null for anything else.
function ConvertTo-Version([string]$Text) {
    if ($Text -match '^\d+(\.\d+){1,3}') { [version]$Matches[0] } elseif ($Text -match '^\d+$') { [version]"$Text.0" }
}
