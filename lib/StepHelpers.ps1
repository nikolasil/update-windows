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
