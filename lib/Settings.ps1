# Checking, describing and saving settings: used by Read-Settings (lib\Session.ps1), the settings
# page (launcher\SettingsPage.cs) and the tests.

# Settings that take one of a few words.
$SettingChoices = @{
    RestartWhenNeeded = @('never', 'ask', 'auto')
    PushNotifyWhen    = @('problems', 'always', 'never')
    MorningSummary    = @('changes', 'always', 'never')
    WeeklyDigest      = @('never', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday')
    SelfUpdate        = @('pull', 'tell', 'never')
}

# Settings with a narrower range than "0 or more".
$SettingRanges = @{
    StepTimeoutMinutes = @(1, [int]::MaxValue)   # 0 would stop every step at once
    MinBatteryPercent = @(0, 100)
    StepsAtOnce = @(0, 16)
}

$DayNames = @('Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday')

# What kind of value a setting holds, from its default: bool, int, choice, days, time, list
# (of words), map (step name -> minutes) or text.
function Get-SettingKind([string]$Name) {
    if ($SettingChoices.ContainsKey($Name)) { return 'choice' }
    if ($Name -eq 'ScheduleDays') { return 'days' }
    if ($Name -eq 'ScheduleTime') { return 'time' }
    # Kept, as this is asked for every setting; only looked at, never changed.
    if (-not $script:KnownDefaults) { $script:KnownDefaults = Get-DefaultSettings }
    $default = $script:KnownDefaults[$Name]
    if ($default -is [bool]) { 'bool' }
    elseif ($default -is [int]) { 'int' }
    elseif ($default -is [hashtable]) { 'map' }
    elseif ($default -is [array]) { 'list' }
    else { 'text' }
}

# Why a value doesn't fit its setting, or $null when it's fine.
function Test-SettingValue([string]$Name, $Value) {
    # Most are on or off, or a number: those are seen at once, as all settings are checked each time the files are read.
    $default = if ($script:KnownDefaults) { $script:KnownDefaults[$Name] }
    if ($Value -is [bool] -and $default -is [bool]) { return }
    if ($Value -is [int] -and $default -is [int] -and $Value -ge 0 -and -not $SettingRanges.ContainsKey($Name)) { return }
    switch (Get-SettingKind $Name) {
        'bool' { if ($Value -isnot [bool]) { return "must be `$true or `$false" } }
        'int' {
            if ($Value -isnot [int] -and $Value -isnot [long]) { return 'must be a whole number' }
            $range = if ($SettingRanges.ContainsKey($Name)) { $SettingRanges[$Name] } else { @(0, [int]::MaxValue) }
            if ($Value -lt $range[0] -or $Value -gt $range[1]) {
                return $(if ($range[1] -eq [int]::MaxValue) { "must be $($range[0]) or more" } else { "must be from $($range[0]) to $($range[1])" })
            }
        }
        'choice' {
            $allowed = $SettingChoices[$Name]
            if ($Value -isnot [string] -or $allowed -notcontains $Value) { return "must be one of: $(($allowed | ForEach-Object { "'$_'" }) -join ', ')" }
        }
        'days' {
            $days = @($Value)
            if (-not $days.Count) { return 'needs at least one day' }
            $bad = @($days | Where-Object { $DayNames -notcontains "$_" })
            if ($bad.Count) { return "has unknown day(s): $($bad -join ', ') (use e.g. 'Monday')" }
        }
        'time' { if ("$Value" -notmatch '^([01]?\d|2[0-3]):[0-5]\d$') { return "must be a time like '03:00'" } }
        'list' {
            if (@($Value | Where-Object { $_ -isnot [string] }).Count) { return "must be a list of names, e.g. @('a', 'b')" }
        }
        'map' {
            if ($Value -isnot [hashtable]) { return "must look like @{ 'winget apps' = 90 }" }
            foreach ($k in $Value.Keys) {
                $v = $Value[$k]
                if (($v -isnot [int] -and $v -isnot [long]) -or $v -lt 1) { return "'$k' must be a whole number of minutes (1 or more)" }
            }
        }
        'text' {
            if ($Value -isnot [string]) { return 'must be text in quotes' }
            if ($Name -eq 'PushNotifyUrl' -and $Value -and $Value -notmatch '^https?://') { return 'must start with https://' }
            if ($Name -eq 'QuietHours' -and $Value -and $Value -notmatch '^([01]?\d|2[0-3]):[0-5]\d-([01]?\d|2[0-3]):[0-5]\d$') { return "must look like '22:00-07:00', or '' for none" }
        }
    }
    $null
}

# Number of single-letter edits between two words, case ignored.
function Get-EditDistance([string]$A, [string]$B) {
    $a = $A.ToLower(); $b = $B.ToLower()
    $prev = 0..$b.Length
    for ($i = 1; $i -le $a.Length; $i++) {
        $cur = @($i) + @(0) * $b.Length
        for ($j = 1; $j -le $b.Length; $j++) {
            $cost = [int]($a[$i - 1] -ne $b[$j - 1])
            $cur[$j] = [math]::Min([math]::Min($cur[$j - 1] + 1, $prev[$j] + 1), $prev[$j - 1] + $cost)
        }
        $prev = $cur
    }
    $prev[$b.Length]
}

# The known setting closest to a misspelled name, or $null when none is close.
function Get-ClosestSettingName([string]$Name) {
    $best = (Get-DefaultSettings).Keys | ForEach-Object { [pscustomobject]@{ Name = $_; Distance = Get-EditDistance $Name $_ } } |
        Sort-Object Distance | Select-Object -First 1
    if ($best -and $best.Distance -le [math]::Max(2, [math]::Floor($Name.Length / 4))) { $best.Name }
}

# The settings in settings.psd1's order, each with its section (the "# ----- X -----" lines) and
# help text (the comment lines just above it). Settings missing from the file come last.
function Get-SettingsHelp([string]$Path) {
    $help = [ordered]@{}
    $section = 'Other'; $comment = @()
    $known = Get-DefaultSettings
    if ($Path -and (Test-Path -LiteralPath $Path)) {
        foreach ($line in Get-Content -LiteralPath $Path) {
            if ($line -match '^\s*#\s*-{3,}\s*(.+?)\s*-{3,}') {
                $section = ($Matches[1] -replace '\s*\(.*\)$', ''); $comment = @()
            } elseif ($line -match '^\s*#( ?)(.*)$') {
                $comment += $Matches[2]
            } elseif ($line -match '^\s*(\w+)\s*=') {
                $name = $Matches[1]
                $text = ''
                foreach ($c in $comment) { $text += $(if ($c.StartsWith(' ')) { "`n" + $c.Trim() } elseif ($text) { ' ' + $c } else { $c }) }
                if ($known.ContainsKey($name)) { $help[$name] = @{ Section = $section; Help = $text } }
                $comment = @()
            } else {
                $comment = @()
            }
        }
    }
    foreach ($k in ($known.Keys | Sort-Object)) {
        if (-not $help.Contains($k)) { $help[$k] = @{ Section = 'Other'; Help = '' } }
    }
    $help
}

# A value written the way settings files hold it: $true, 10, 'text', @('a', 'b'), @{ 'a' = 1 }.
function ConvertTo-SettingText($Value) {
    if ($Value -is [bool]) { return $(if ($Value) { '$true' } else { '$false' }) }
    if ($Value -is [int] -or $Value -is [long] -or $Value -is [double]) { return "$Value" }
    if ($Value -is [hashtable]) {
        if (-not $Value.Count) { return '@{}' }
        return '@{ ' + (($Value.Keys | Sort-Object | ForEach-Object { "$(ConvertTo-QuotedText $_) = $(ConvertTo-SettingText $Value[$_])" }) -join '; ') + ' }'
    }
    if ($Value -is [array]) { return '@(' + ((@($Value) | ForEach-Object { ConvertTo-SettingText $_ }) -join ', ') + ')' }
    ConvertTo-QuotedText "$Value"
}

# Runs $UwDo (it reads, changes and writes the settings file $UwFile) while no other program does that: a change would get lost.
# (Its own names are odd ones: $UwDo sees them.)
function Invoke-WithSettingsFile([string]$UwFile, [scriptblock]$UwDo) {
    $UwSha = [Security.Cryptography.SHA256]::Create()
    try { $UwName = 'Local\UpdateWindows-Settings-' + ([BitConverter]::ToString($UwSha.ComputeHash([Text.Encoding]::UTF8.GetBytes($UwFile.ToLowerInvariant())), 0, 8) -replace '-') } finally { $UwSha.Dispose() }
    $UwLock = $null; $UwMine = $false
    try {
        # Without it (one that is administrator has it): as if alone.
        try { $UwLock = New-Object Threading.Mutex $false, $UwName; $UwMine = $UwLock.WaitOne(10000) }
        catch { $UwMine = $_.Exception.GetBaseException() -is [Threading.AbandonedMutexException] }
        & $UwDo
    } finally { if ($UwLock) { if ($UwMine) { $UwLock.ReleaseMutex() }; $UwLock.Dispose() } }
}

# Adds $Items to the list setting $Name in settings.local.psd1 (of the copy in $Root), keeping
# everything else; the menu uses it for KeepPackages and UnusedAppsIgnore. $Replace: the list becomes $Items (ExtraSteps). Returns the new list.
function Add-LocalSettingItems([string]$Root, [string]$Name, [string[]]$Items, [switch]$Replace) {
    $mainPath = Join-Path $Root 'settings.psd1'; $localPath = Get-LocalSettingsPath $Root
    $base = Read-Settings $mainPath $null
    Invoke-WithSettingsFile $localPath {
        $values = Read-Settings $mainPath $localPath
        if ($SettingsUnreadable) { throw "$SettingsUnreadable Correct the file, or open the settings and save them again." }
        $list = @(@(if (-not $Replace) { $values[$Name] }) + @($Items) | Where-Object { "$_".Trim() } | ForEach-Object { "$_".Trim() } | Select-Object -Unique)
        $values[$Name] = [string[]]$list
        [void](Save-LocalSettings $localPath $values $base)
        $list
    }
}

# Writes settings.local.psd1 with the settings in $Values that differ from $Base (settings.psd1 and
# the defaults); the rest keep following settings.psd1. Returns the names written. $Comment: the
# lines at the top (the settings window's Export writes its own). A file there that can't be read (a typing
# mistake) is first copied to <file>.broken-<time>; when that fails, nothing is written.
function Save-LocalSettings([string]$Path, [System.Collections.IDictionary]$Values, [hashtable]$Base,
                            [string[]]$Comment = @('# Settings for this PC only: they override settings.psd1 and are not committed to git.',
                                                   '# Written by the settings window (settings.cmd); editing it by hand works too.')) {
    $changed = @($Values.Keys | Where-Object { (ConvertTo-SettingText $Values[$_]) -cne (ConvertTo-SettingText $Base[$_]) })
    $lines = @($Comment) + '@{'
    foreach ($k in $changed) { $lines += "    $k = $(ConvertTo-SettingText $Values[$k])" }
    $lines += '}'
    # Never a file that can't be read back: a run doesn't start with one.
    $mistakes = $null
    [void][Management.Automation.Language.Parser]::ParseInput($lines -join "`r`n", [ref]$null, [ref]$mistakes)
    if ($mistakes.Count) { throw "These settings can't be written in a file: $($mistakes[0].Message)" }
    if (Test-Path -LiteralPath $Path) {
        $readable = try { [void](Import-PowerShellDataFile -LiteralPath $Path -ErrorAction Stop); $true } catch { $false }
        if (-not $readable) { Copy-Item -LiteralPath $Path -Destination "$Path.broken-$((Get-Date).ToString('yyyyMMdd-HHmmss', [Globalization.CultureInfo]::InvariantCulture))" -ErrorAction Stop }
    }
    Write-FileSafely $Path $lines
    $changed
}
