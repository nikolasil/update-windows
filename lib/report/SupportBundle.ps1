# Reports (loaded by lib\Report.ps1). The support bundle.

# ----- Support bundle (update-logs\Support\support-<date>_<time>.zip) -----

# Settings whose values stay private: they're left out of the bundle, and blanked wherever a log
# has them.
function Test-PrivateSetting([string]$Name) { $Name -match 'Url$|Token|Password|Secret|Key$' }

# A text without what is private in it: the values in $Private, addresses of notification services, what follows
# "token=" and the like, and the names of this user and PC.
# $Wifi: names of Wi-Fi networks. Each also as it's written in a link or a web page.
function Hide-PrivateText([string]$Text, [string[]]$Private, [string[]]$Wifi) {
    $forms = { param($t) @($t, [uri]::EscapeDataString($t), [Net.WebUtility]::HtmlEncode($t)) | Select-Object -Unique }
    $out = '(private - left out)'
    foreach ($p in $Private) { foreach ($f in & $forms $p) { $Text = $Text.Replace($f, $out) } }
    $Text = $Text -replace '(?i)https?://(?:ntfy\.sh|hooks\.slack\.com|(?:\w+\.)?discord(?:app)?\.com/api/webhooks|api\.telegram\.org)/[^\s"''<>)]+', $out
    $Text = $Text -replace '(?i)\b((?:[\w-]*[_-])?(?:token|password|passwd|pwd|secret|api-?key)=)[^\s"''<>&;]+', "`$1$out"
    $Text = $Text -replace '(?i)(https?://)[^/\s:@"''<>]+:[^/\s@"''<>]+@', "`$1$out@"
    $Text = $Text -replace '(?i)\b(Bearer|Basic)\s+[\w.~+/=-]{16,}', "`$1 $out"
    $Text = $Text -replace '(?i)\b[\w.+-]+@[\w-]+(\.[\w-]+)*\.[a-z]{2,}\b(?!\.\d)', '(email)'
    foreach ($n in @(@($env:USERPROFILE, '%USERPROFILE%'), @((Split-Path "$env:USERPROFILE" -Leaf), '(user)'), @($env:USERNAME, '(user)'), @($env:COMPUTERNAME, '(this PC)')) + @($Wifi | ForEach-Object { , @($_, '(Wi-Fi)') })) {
        if ("$($n[0])".Length -lt 3) { continue }
        foreach ($f in & $forms "$($n[0])") { $Text = $Text -replace "(?i)(?<![\w-])$([regex]::Escape($f))(?![\w-])", $n[1] }
    }
    # The other accounts' folders on this PC.
    $Text -replace '(?i)([A-Z]:(?:\\{1,2}|/)Users(?:\\{1,2}|/))(?!Public\b|Default\b|All Users\b|\(user\))[^\\/\s"''<>|:]+', '$1(user)'
}

# One zip to send to someone helping with a problem: the last run's report and transcript, the
# day's summary, the logs of the steps that failed or warned in it, history.csv, and system.txt (the
# Windows version, the PC, and the settings that differ from the defaults). Never settings.local.psd1
# or private values (Test-PrivateSetting). Returns the zip's path, or $null when there are no runs.
# The newest $Keep bundles stay; older ones go to the Recycle Bin.
function Export-SupportBundle([string]$LogRoot, [hashtable]$Settings, [datetime]$Now = (Get-Date), [int]$Keep = 5) {
    $newest = { param($dir, $filter) Get-ChildItem -LiteralPath (Join-Path $LogRoot $dir) -Recurse -File -Filter $filter -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -Last 1 }
    $history = Join-Path $LogRoot 'history.csv'
    $rows = if (Test-Path -LiteralPath $history) { @(Import-Csv -LiteralPath $history) } else { @() }
    $transcripts = @(Get-ChildItem -LiteralPath (Join-Path $LogRoot 'Full run') -Recurse -File -Filter '*.log' -ErrorAction SilentlyContinue | Sort-Object Name)
    $transcript = $transcripts | Select-Object -Last 1
    if (-not $rows.Count -and -not $transcript) { return $null }

    $files = [ordered]@{}   # name in the zip -> file
    # The last run's (it starts a moment after the time in the history), and the newest when that is another one: a
    # check, or a run still going on.
    if ($rows.Count) {
        $start = "$(($rows | Sort-Object Run | Select-Object -Last 1).Run)" -replace ' ', '_' -replace ':', ''
        $of = $transcripts | Where-Object { $_.BaseName -ge $start } | Select-Object -First 1
        if ($of) { $files["Full run - $($of.Name)"] = $of.FullName }
    }
    if ($transcript) { $files["Full run - $($transcript.Name)"] = $transcript.FullName }
    $report = & $newest 'Report' '*.html'
    if ($report) { $files["Report - $($report.Name)"] = $report.FullName }
    $summary = & $newest 'Summary' '*.log'
    if ($summary) { $files["Summary - $($summary.Name)"] = $summary.FullName }
    if ($rows.Count) {
        $files['history.csv'] = $history
        # The logs of the last run's steps that didn't go well (each step logs to one file a day).
        $lastRun = ($rows | Sort-Object Run | Select-Object -Last 1).Run
        $day = $lastRun.Substring(0, 10)
        foreach ($r in @($rows | Where-Object { $_.Run -eq $lastRun -and (Get-StatusClass $_.Status) -ne 'ok' })) {
            $log = Join-Path $LogRoot "$($r.Step)\$($day.Substring(0, 7))\$day.log"
            if (Test-Path -LiteralPath $log) { $files["Step - $($r.Step) - $day.log"] = $log }
        }
    }

    # Private values, to blank wherever they turn up.
    $private = @($Settings.Keys | Where-Object { (Test-PrivateSetting $_) -and "$($Settings[$_])".Length -ge 4 } | ForEach-Object { "$($Settings[$_])" })
    $wifi = @()
    try { $wifi = @(Import-Csv -LiteralPath (Join-Path $LogRoot 'trends.csv') -ErrorAction Stop | Where-Object { $_.Measure -like 'Wi-Fi*' -and $_.Item } | ForEach-Object { "$($_.Item)" } | Select-Object -Unique) } catch { }
    $stage = Join-Path ([IO.Path]::GetTempPath()) "update-windows-support-$PID-$(Get-Random)"
    New-Item -ItemType Directory -Force -Path $stage | Out-Null
    try {
        foreach ($name in $files.Keys) {
            # (Also while a run writes to it.)
            $reader = New-Object IO.StreamReader ([IO.File]::Open($files[$name], 'Open', 'Read', 'ReadWrite, Delete'))
            try { $text = $reader.ReadToEnd() } finally { $reader.Dispose() }
            $text = Hide-PrivateText $text $private $wifi
            [IO.File]::WriteAllText((Join-Path $stage ($name -replace '[\\/:*?"<>|]', '_')), $text, (New-Object Text.UTF8Encoding($true)))
        }

        $info = @("Support bundle made $($Now.ToString('yyyy-MM-dd HH:mm'))", '')
        $ctx = Get-RunContext
        $info += "Update Windows: $(Get-AppVersion)$(if (Test-Installed) { ' (installed)' })"
        $info += "Windows: $($ctx.Windows)"
        if ($ctx.LastBoot) { $info += "Last started: $($ctx.LastBoot.ToString('yyyy-MM-dd HH:mm'))" }
        $pc = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
        if ($pc) { $info += "PC: $($pc.Manufacturer) $($pc.Model), $([math]::Round($pc.TotalPhysicalMemory / 1GB)) GB memory" }
        $info += "PowerShell: $($PSVersionTable.PSVersion)"
        $info += '', 'Settings that differ from the defaults (private ones left out):'
        $defaults = Get-DefaultSettings
        $changed = @($Settings.Keys | Sort-Object | Where-Object { -not (Test-PrivateSetting $_) -and (ConvertTo-SettingText $Settings[$_]) -ne (ConvertTo-SettingText $defaults[$_]) })
        $info += if ($changed.Count) { $changed | ForEach-Object { "  $_ = $(ConvertTo-SettingText $Settings[$_])" } } else { '  none' }
        $info += '', 'Look through these before sending them: names of apps, files and folders are still in them.', '', 'In this bundle:'
        $info += @($files.Keys | ForEach-Object { "  $_" })
        Set-Content -LiteralPath (Join-Path $stage 'system.txt') -Value $info -Encoding UTF8

        $dir = Join-Path $LogRoot 'Support'
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        $zip = Join-Path $dir "support-$($Now.ToString('yyyy-MM-dd_HHmm')).zip"
        Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $zip -Force
        @(Get-ChildItem -LiteralPath $dir -Filter 'support-*.zip' -File | Sort-Object Name -Descending | Select-Object -Skip $Keep) |
            ForEach-Object { Remove-FileToRecycleBin $_.FullName }
        $zip
    } finally {
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    }
}
