# Reports (loaded by lib\Report.ps1). The support bundle.

# ----- Support bundle (update-logs\Support\support-<date>_<time>.zip) -----

# Settings whose values stay private: they're left out of the bundle, and blanked wherever a log
# has them.
function Test-PrivateSetting([string]$Name) { $Name -match 'Url$|Token|Password|Secret|Key$' }

# A text without what is private in it: the values in $Private, addresses of notification services, what follows
# "token=" and the like, and the names of this user and PC.
function Hide-PrivateText([string]$Text, [string[]]$Private) {
    $out = '(private - left out)'
    foreach ($p in $Private) { $Text = $Text.Replace($p, $out) }
    $Text = $Text -replace '(?i)https?://(?:ntfy\.sh|hooks\.slack\.com|(?:\w+\.)?discord(?:app)?\.com/api/webhooks|api\.telegram\.org)/[^\s"''<>)]+', $out
    $Text = $Text -replace '(?i)\b((?:[\w-]*[_-])?(?:token|password|passwd|pwd|secret|api-?key)=)[^\s"''<>&;]+', "`$1$out"
    foreach ($n in @(@($env:USERPROFILE, '%USERPROFILE%'), @($env:USERNAME, '(user)'), @($env:COMPUTERNAME, '(this PC)'))) {
        if ("$($n[0])".Length -ge 3) { $Text = $Text -replace "(?i)(?<![\w-])$([regex]::Escape($n[0]))(?![\w-])", $n[1] }
    }
    $Text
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
    $transcript = & $newest 'Full run' '*.log'
    if (-not $rows.Count -and -not $transcript) { return $null }

    $files = [ordered]@{}   # name in the zip -> file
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
    $stage = Join-Path ([IO.Path]::GetTempPath()) "update-windows-support-$PID-$(Get-Random)"
    New-Item -ItemType Directory -Force -Path $stage | Out-Null
    try {
        foreach ($name in $files.Keys) {
            $text = Hide-PrivateText ([IO.File]::ReadAllText($files[$name])) $private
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
