# Step helpers (loaded by lib\StepHelpers.ps1). Windows itself: backups, optional and failing updates, tasks and services, hosts and DNS, optional features, Secure Boot, network, temperatures, sleep, crashes, certificates.

# ----- Backups (steps\838-backups.ps1) -----

# What backs up this PC: @{ OneDriveFolders (Desktop, Documents, Pictures when OneDrive backs them
# up); FileHistory (set up or not); FileHistoryLast (when it last saved your files, or $null when that isn't known); SystemImage (when the newest Windows Backup image was made, or $null) }.
function Get-BackupState {
    $oneDrive = "$env:OneDrive"
    if (-not $oneDrive) { $oneDrive = (Get-ItemProperty 'HKCU:\Software\Microsoft\OneDrive\Accounts\Personal' -ErrorAction SilentlyContinue).UserFolder }
    $shell = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -ErrorAction SilentlyContinue
    $folders = @(foreach ($f in @(@('Desktop', 'Desktop'), @('Personal', 'Documents'), @('My Pictures', 'Pictures'))) {
        $p = [Environment]::ExpandEnvironmentVariables("$($shell.($f[0]))")
        if ($oneDrive -and $p -like "$oneDrive*") { $f[1] }
    })
    $fh = Test-Path (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\FileHistory\Configuration\Config1.xml')
    $fhLast = $null
    if ($fh) {
        try {
            $v = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\FileHistory' -ErrorAction SilentlyContinue).ProtectedUpToTime
            if ($v) { $fhLast = [datetime]::FromFileTime([long]$v) }
            if ($fhLast -gt (Get-Date) -or $fhLast -lt [datetime]'2012-01-01') { $fhLast = $null }   # Windows sometimes has nonsense there
        } catch { $fhLast = $null }
    }
    $image = $null
    try {
        foreach ($line in @(wbadmin get versions 2>$null)) {
            # The version identifier (03/31/2026-09:00, in UTC): the same in every language of Windows, unlike the rest.
            if ($line -match ':\s*(\d{2}/\d{2}/\d{4}-\d{2}:\d{2})\s*$') {
                $t = [datetime]::MinValue
                if ([datetime]::TryParseExact($Matches[1], 'MM/dd/yyyy-HH:mm', [Globalization.CultureInfo]::InvariantCulture, 'AssumeUniversal', [ref]$t) -and (-not $image -or $t -gt $image)) { $image = $t }
            }
        }
    } catch { }
    $global:LASTEXITCODE = 0
    @{ OneDriveFolders = $folders; FileHistory = $fh; FileHistoryLast = $fhLast; SystemImage = $image }
}

# When Windows threw away all restore points on the system drive since $Since: the space they may use was full.
function Get-LostRestorePoints([datetime]$Since) {
    @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'volsnap'; Id = 36; StartTime = $Since } -ErrorAction SilentlyContinue |
        Where-Object { "$($_.Message)" -like "*$env:SystemDrive*" } | ForEach-Object { $_.TimeCreated } | Sort-Object)
}

# When the newest restore point was made, or $null.
function Get-LastRestorePoint {
    try {
        $p = @(Get-ComputerRestorePoint -ErrorAction Stop | Sort-Object SequenceNumber)[-1]
        if ($p) { [Management.ManagementDateTimeConverter]::ToDateTime($p.CreationTime) }
    } catch { $null }
}

# What to say about the backups (Get-BackupState): @{ Lines; Warning ($null when your files are
# backed up somehow) }. A system image older than $MaxAgeDays doesn't count.
function Get-BackupFindings([hashtable]$State, [int]$MaxAgeDays, [datetime]$Now = (Get-Date)) {
    $lines = @(); $covered = $false
    $od = @($State.OneDriveFolders)
    if ($od.Count) { $lines += "OneDrive backs up: $($od -join ', ')."; if ($od -contains 'Documents') { $covered = $true } }
    else { $lines += "OneDrive doesn't back up Desktop, Documents or Pictures." }
    $oldHistory = $State.FileHistory -and $State.FileHistoryLast -and ($Now - $State.FileHistoryLast).TotalDays -gt $MaxAgeDays
    if ($State.FileHistory) {
        $lines += if ($State.FileHistoryLast) { "File History last saved your files on $($State.FileHistoryLast.ToString('yyyy-MM-dd'))." } else { "File History is set up; when it last ran isn't known." }
        if (-not $oldHistory) { $covered = $true }
    } else { $lines += "File History isn't set up." }
    if ($State.SystemImage) {
        $age = [math]::Floor(($Now - $State.SystemImage).TotalDays)
        $lines += "The newest system image is from $($State.SystemImage.ToString('yyyy-MM-dd')) ($age days ago)."
        if ($age -le $MaxAgeDays) { $covered = $true }
    } else { $lines += 'No system image (Windows Backup) found.' }
    $warning = if (-not $covered) {
        if ($oldHistory) { "File History last saved your files on $($State.FileHistoryLast.ToString('yyyy-MM-dd')), more than $MaxAgeDays days ago: connect its drive, then Control Panel > System and Security > File History > Run now." }
        elseif ($State.SystemImage) { "The only backup is a system image from $($State.SystemImage.ToString('yyyy-MM-dd')), more than $MaxAgeDays days old. Make a new one, or turn on OneDrive folder backup (Settings > Accounts > Windows backup) or File History (Control Panel > System and Security)." }
        else { "No backup of your files was found: turn on OneDrive folder backup (Settings > Accounts > Windows backup) or File History (Control Panel > System and Security), or copy them to another drive regularly. If another program backs them up, all is well: set Backups to 0 in the settings to stop this check." }
    }
    @{ Lines = $lines; Warning = $warning }
}

# ----- Windows Update (steps\030-windows-update.ps1, steps\832-optional-updates.ps1) -----

# Asks Windows Update, from the server this PC uses for it (Microsoft's, or the one a company set), for everything that isn't
# installed: @{ Session; Updates; When and Drivers (Get-DriverStamp) as it began; Partial (it couldn't look everywhere) }.
# Each update: Id, Title, KBs (numbers), Kind ('driver' or 'software'), Optional (Windows only installs it when you ask), Bytes, Restart (installed, but for a restart), Update (Windows' own object). It takes
# half a minute, and two at once only wait for each other.
function Find-WindowsUpdates {
    $when = [datetime]::UtcNow; $drivers = try { Get-DriverStamp } catch { $null }
    try {
        $session = New-Object -ComObject Microsoft.Update.Session
        $result = $session.CreateUpdateSearcher().Search('IsInstalled=0 and IsHidden=0')
    } catch {
        $code = Get-WindowsErrorCode $_.Exception
        throw "Windows Update couldn't look for updates: $(Format-UpdateError $code "$($_.Exception.Message)".Trim())"
    }
    if ($result.ResultCode -in 4, 5) { throw "Windows Update couldn't look for updates: it stopped halfway." }
    if ($result.ResultCode -eq 3) { Write-Host 'Windows Update could only look at part of the updates this time.' }
    @{
        Session = $session; When = $when; Drivers = $drivers; Partial = $result.ResultCode -eq 3
        Updates = @(foreach ($u in @($result.Updates)) {
            [pscustomobject]@{
                Id = "$($u.Identity.UpdateID)"; Title = "$($u.Title)"; KBs = @($u.KBArticleIDs | ForEach-Object { "$_" })
                Kind = $(if ($u.Type -eq 2) { 'driver' } else { 'software' }); Optional = $u.BrowseOnly -or -not $u.AutoSelectOnWebSites; Bytes = [double]$u.MaxDownloadSize
                Restart = [bool]$u.RebootRequired; Update = $u
            }
        })
    }
}

# Those of $Updates that a run installs: not the optional ones, nor what the settings leave out ($Filter: Get-WindowsUpdateFilter).
function Select-UpdatesToInstall($Updates, [hashtable]$Filter) {
    @(foreach ($u in @($Updates | Where-Object { $_ })) {
        if ($u.Optional -or $u.Restart) { continue }
        if ($Filter.UpdateType -eq 'Software' -and $u.Kind -eq 'driver') { continue }
        $kbs = @($u.KBs) + @([regex]::Matches($u.Title, 'KB(\d{6,8})') | ForEach-Object { $_.Groups[1].Value })
        if (@($Filter.NotKBArticleID | Where-Object { $_ -and $kbs -contains $_ }).Count) { continue }
        $u
    })
}

# Whether it is Defender's virus definitions, which come several times a day.
function Test-VirusDefinitions($Update) { "KB$(@($Update.KBs) -join ' KB') $($Update.Title)" -match 'KB2267602' }

# Downloads and installs one update (from Find-WindowsUpdates): @{ Result ('Installed', 'InstalledWithErrors', 'Failed', 'Aborted',
# 'NotStarted', or 'NotNeeded': it came another way meanwhile); Code (like 0x800F0922, when it failed); Restart; Threw (Windows
# Update refused to start) }. One at a time, as some can't be installed together with others. Never restarts.
# ($BusyMinutes: how long to wait for Windows' own installing to end.)
function Install-FoundUpdate($Session, $Found, [double]$BusyMinutes = 10) {
    $u = $Found.Update
    $r = @{ Result = 'Failed'; Code = $null; Restart = $false; Threw = $false }
    $names = @{ 0 = 'NotStarted'; 1 = 'NotStarted'; 2 = 'Installed'; 3 = 'InstalledWithErrors'; 4 = 'Failed'; 5 = 'Aborted' }
    try {
        if (-not $u.EulaAccepted) { $u.AcceptEula() }
        $installer = $Session.CreateUpdateInstaller()
        # Windows may be installing something by itself, and refuses a second one meanwhile.
        $wait = [Diagnostics.Stopwatch]::StartNew()
        while ($installer.IsBusy -and $wait.Elapsed.TotalMinutes -lt $BusyMinutes) { Start-Sleep -Seconds 5 }
        if ($installer.IsBusy -or $installer.RebootRequiredBeforeInstallation) { $r.Result = 'NotStarted'; $r.Code = '0x80240016'; return $r }
        $one = New-Object -ComObject Microsoft.Update.UpdateColl
        [void]$one.Add($u)
        $done = $null
        if (-not $u.IsDownloaded) {
            $downloader = $Session.CreateUpdateDownloader()
            $downloader.Updates = $one
            $done = $downloader.Download()
        }
        if (-not $done -or $done.ResultCode -in 2, 3) {
            $installer.Updates = $one
            $done = $installer.Install()
            $r.Restart = [bool]$done.RebootRequired
        }
        $r.Result = $names[[int]$done.ResultCode]
        if ($r.Result -ne 'Installed') {
            $code = [int]$done.GetUpdateResult(0).HResult
            if (-not $code) { $code = [int]$done.HResult }
            if ($code) { $r.Code = '0x' + $code.ToString('X8') }
        }
    } catch {
        $r.Result = 'Failed'; $r.Threw = $true
        $r.Code = Get-WindowsErrorCode $_.Exception
        if (-not $r.Code) { $r.Code = "$($_.Exception.Message)".Trim() }
    }
    # Defender also gets its definitions by itself: there before we were.
    if ($r.Result -eq 'Failed' -and $r.Code -in '0x80240017', '0x80240024' -and (Test-VirusDefinitions $Found)) { $r.Result = 'NotNeeded' }
    $r
}

# The code of the Windows error behind an exception, like 0x8024402C, or $null when it isn't one.
function Get-WindowsErrorCode($Exception) {
    for ($e = $Exception; $e; $e = $e.InnerException) {
        if ($e -is [Runtime.InteropServices.COMException] -or $e -is [UnauthorizedAccessException]) { return '0x' + ([int]$e.HResult).ToString('X8') }
    }
}

# An error of Windows Update in words, with its code. $Text: what Windows said, for a code without words here.
function Format-UpdateError([string]$Code, [string]$Text) {
    $hint = Get-UpdateErrorHint $Code
    if ($hint -and $Code) { "$hint (error $Code)" } elseif ($Code -and $Text -and $Text -notlike "*$Code*") { "$Text (error $Code)" } elseif ($Text) { $Text } else { "error $Code" }
}

# Keeps what the Windows Update step left ($Updates) of what it found ($Found: from Find-WindowsUpdates), so that 'Optional
# updates' doesn't have to look again. It counts from when that began: Windows can install something by itself meanwhile.
function Save-WaitingUpdates($Found, $Updates) {
    if ($Found.Partial) { return }
    try {
        Save-StepState 'waiting-updates' ([ordered]@{
            When = $Found.When.ToString('o'); Drivers = $Found.Drivers
            Updates = @($Updates | Where-Object { $_ } | Select-Object Title, Kind, Optional, Bytes)
        })
    } catch { Write-Host "Couldn't keep the list of updates: $_" }
}

# Throws that list away: while the Windows Update step runs, and after it installed something that changes what Windows offers.
function Clear-WaitingUpdates { Remove-Item -LiteralPath (Join-Path $LogRoot 'state\waiting-updates.json') -Force -ErrorAction SilentlyContinue }

# That list, @{ When; Updates }, or $null when it doesn't count (any more): not of this run ($Results: the steps that ran), too
# old, or drivers or updates were installed since.
function Get-SavedWaitingUpdates($Results) {
    if (-not $Results -or -not $Results.'Windows Update') { return }
    $saved = Get-StepState 'waiting-updates'
    if (-not $saved -or -not $saved.When) { return }
    try {
        $when = ([datetime]$saved.When).ToUniversalTime()
        $age = ([datetime]::UtcNow - $when).TotalHours
        if ($age -lt 0 -or $age -gt 12 -or "$($saved.Drivers)" -ne (Get-DriverStamp)) { return }
        # (The Store's apps are in Windows Update's history too, and virus definitions change nothing here.)
        $since = @(Get-WindowsUpdateHistory | Where-Object { $_.Date.ToUniversalTime() -gt $when -and -not $_.Store -and $_.ResultCode -in 2, 3 -and $_.Title -notmatch 'KB2267602' })
        if ($since.Count) { return }
    } catch { return }
    @{ When = $when.ToLocalTime(); Updates = @($saved.Updates | Where-Object { $_ }) }
}

# The updates Windows Update offers but hasn't installed: Title, Kind, Optional, Bytes. From the Windows Update step's
# list when that still counts, else it looks itself.
function Get-WaitingUpdates($Results) {
    $saved = Get-SavedWaitingUpdates $Results
    if ($saved) { return $saved.Updates }
    @((Find-WindowsUpdates).Updates | Where-Object { -not $_.Restart } | Select-Object Title, Kind, Optional, Bytes)
}

# ----- Failing Windows updates (steps\830-windows-status.ps1) -----

# Windows Update's history of installs, newest first: Date, Title, ResultCode (2 = succeeded,
# 3 = succeeded with errors, 4 = failed, 5 = cancelled), HResult, Store (an app of the Microsoft Store).
function Get-WindowsUpdateHistory([int]$Max = 300) {
    $searcher = (New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher()
    $count = $searcher.GetTotalHistoryCount()
    if (-not $count) { return @() }
    @($searcher.QueryHistory(0, [math]::Min($count, $Max)) | Where-Object { $_.Operation -eq 1 -and $_.Title } | ForEach-Object {
        [pscustomobject]@{ Date = $_.Date.ToLocalTime(); Title = $_.Title; ResultCode = [int]$_.ResultCode; HResult = [int]$_.HResult; Store = "$($_.ServiceID)" -eq '855e8a7c-ecb4-4ca3-b045-1dfa50104289' }
    })
}

# The updates that keep failing ($Entries from Get-WindowsUpdateHistory): $MinFails or more failed
# tries in the last $Days days, and none worked since. Each: Title, KB, Fails, LastTry, Code (like
# 0x800F0922). An update is told apart by its KB number, or its title without one; next month's of the same kind
# ("2026-12 Cumulative Update for ...") replaces this month's, so when that worked this one doesn't matter any more.
function Select-FailingUpdates($Entries, [int]$Days = 60, [int]$MinFails = 2, [datetime]$Now = (Get-Date)) {
    $cutoff = $Now.AddDays(-$Days)
    $recent = @($Entries | Where-Object { $_.Date -ge $cutoff })
    $family = { param($t) if ($t -match '^\d{4}-\d{2}\b') { ($t -replace '^\d{4}-\d{2}\s*', '' -replace '\(?KB\d+\)?', '' -replace '\(\d+\.\d+\)', '' -replace '\s+', ' ').Trim() } }
    $worked = @{}   # kind -> when one last worked
    foreach ($e in $recent) { if ($e.ResultCode -in 2, 3) { $k = & $family $e.Title; if ($k -and (-not $worked[$k] -or $e.Date -gt $worked[$k])) { $worked[$k] = $e.Date } } }
    foreach ($g in @($recent | Group-Object { if ($_.Title -match 'KB\d+') { $Matches[0] } else { $_.Title } })) {
        $tries = @($g.Group | Sort-Object Date)
        $lastOk = @($tries | Where-Object { $_.ResultCode -in 2, 3 } | Select-Object -Last 1)
        $k = & $family $tries[-1].Title
        $okAt = @(@($lastOk | ForEach-Object Date) + @($(if ($k) { $worked[$k] })) | Where-Object { $_ } | Sort-Object | Select-Object -Last 1)
        # (5 without an error is one you cancelled.)
        $fails = @($tries | Where-Object { ($_.ResultCode -eq 4 -or ($_.ResultCode -eq 5 -and $_.HResult)) -and (-not $okAt.Count -or $_.Date -gt $okAt[0]) })
        if ($fails.Count -lt $MinFails) { continue }
        $last = $fails[-1]
        [pscustomobject]@{
            Title = $last.Title; KB = $(if ($g.Name -match '^KB\d+$') { $g.Name }); Fails = $fails.Count; LastTry = $last.Date
            Code = '0x' + ([int]$last.HResult).ToString('X8')
        }
    }
}

# What usually fixes a Windows Update error code, or $null when there's nothing specific to say.
function Get-UpdateErrorHint([string]$Code) {
    switch ($Code.ToUpperInvariant()) {
        { $_ -in '0X80073712', '0X800F081F', '0X800F0831', '0X80073701', '0X800F0984' } { return "Windows' store of components is damaged: the System file check step (DISM) repairs it." }
        '0X800F0922' { return 'Often too little space on the hidden System Reserved partition, or no connection to Microsoft during the install.' }
        '0X80070070' { return 'Not enough free disk space.' }
        { $_ -in '0X80240034', '0X80070002', '0X80070003' } { return 'The download was incomplete: clearing Windows Update''s download folder (the Disk cleanup step does) usually helps.' }
        { $_ -in '0X80240016', '0X80240044' } { return 'Another installation is going on, or Windows waits for a restart first.' }
        '0X80070422' { return 'The Windows Update service is switched off on this PC.' }
        '0X8024002E' { return "This PC's updates are managed by a company or school, which doesn't allow it." }
        { $_ -in '0X80240438', '0X8024402C', '0X80072EE2', '0X80072EE7', '0X80072EFD', '0X80072EFE' } { return "No connection to Microsoft's update server." }
        '0X80070005' { return 'Windows refused: this needs administrator rights.' }
    }
    $null
}

# ----- Scheduled tasks and services (steps\836-tasks-services.ps1) -----

# The scheduled tasks outside Windows' own folders (\Microsoft\, and \SoftLanding\ where Windows
# makes short-lived per-user notification tasks, with no program of their own): Key (path + name),
# Name, Command, Enabled.
function Get-OtherScheduledTasks {
    foreach ($t in @(Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.TaskPath -notlike '\Microsoft\*' -and $_.TaskPath -notlike '\SoftLanding\*' })) {
        $cmd = @($t.Actions | ForEach-Object { if ($_.Execute) { "$($_.Execute) $($_.Arguments)".Trim() } }) -join '; '
        [pscustomobject]@{ Key = "$($t.TaskPath)$($t.TaskName)"; Name = "$($t.TaskPath)$($t.TaskName)".TrimStart('\'); Command = $cmd; Enabled = "$($t.State)" -ne 'Disabled' }
    }
}

# The services: Key (the name without the per-sign-in suffix Windows adds, as in CDPUserSvc_4f2a1),
# Name (display name), Command, StartMode.
function Get-ServiceList {
    foreach ($s in @(Get-CimInstance Win32_Service -ErrorAction SilentlyContinue)) {
        [pscustomobject]@{ Key = ("$($s.Name)" -replace '_[0-9a-f]{4,8}$', ''); Name = "$($s.DisplayName)"; Command = "$($s.PathName)"; StartMode = "$($s.StartMode)" }
    }
}

# The program a command line runs (startup item, scheduled task, service): its full path, or $null
# when it can't be found. Only the first command of a "a; b" list counts.
function Get-CommandFile([string]$Command) {
    $c = [Environment]::ExpandEnvironmentVariables((($Command -split '; ')[0]).Trim())
    if (-not $c) { return $null }
    $p = if ($c -match '^"([^"]+)"') { $Matches[1] }
         elseif ($c -match '^(.+?\.(exe|com|bat|cmd|ps1|vbs|js|msc|dll))(\s|,|$)') { $Matches[1] }
         else { ($c -split '\s+')[0] }
    if (Test-Path -LiteralPath $p -PathType Leaf -ErrorAction SilentlyContinue) { return (Get-Item -LiteralPath $p).FullName }
    if (-not [IO.Path]::IsPathRooted($p)) {
        $found = Get-Command $p -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($found) { return $found.Source }
    }
    $null
}

# Who signed the program a command line runs: @{ File; Signer; Status } - Status as from
# Get-AuthenticodeSignature ('Valid', 'NotSigned', ...), 'NotFound' when the file isn't there, or
# 'Host' when it's Windows' own program for running something else (rundll32, a script host, a
# shell): its signature says nothing about what it runs.
function Get-CommandSigner([string]$Command) {
    $file = Get-CommandFile $Command
    if (-not $file) { return @{ File = $null; Signer = $null; Status = 'NotFound' } }
    $leaf = [IO.Path]::GetFileNameWithoutExtension($file).ToLowerInvariant()
    if ($leaf -in 'rundll32', 'regsvr32', 'cmd', 'powershell', 'pwsh', 'wscript', 'cscript', 'mshta', 'conhost', 'explorer') {
        return @{ File = $file; Signer = $null; Status = 'Host' }
    }
    try {
        $sig = Get-AuthenticodeSignature -LiteralPath $file -ErrorAction Stop
        $name = if ($sig.SignerCertificate) { ConvertTo-SignerName $sig.SignerCertificate.Subject }
        @{ File = $file; Signer = $name; Status = "$($sig.Status)" }
    } catch { @{ File = $file; Signer = $null; Status = 'unknown' } }
}

# Get-CommandSigner's answer in words, for a message.
function Format-CommandSigner($Sig) {
    switch ($Sig.Status) {
        'Valid' { "signed by $($Sig.Signer)" }
        'NotFound' { 'its file was not found' }
        'Host' { "runs through $(Split-Path $Sig.File -Leaf), so who made it can't be told" }
        'NotSigned' { 'not signed' }
        default { "not validly signed ($($Sig.Status))" }
    }
}

# Whether two command lines differ only in version numbers (as in ...\OneDrive\26.213.1101.0009\...,
# which changes whenever the app updates itself).
function Test-VersionOnlyChange([string]$Old, [string]$New) {
    $strip = { param($s) $s -replace '\d+(\.\d+)+', '#' }
    $Old -ne $New -and (& $strip $Old) -eq (& $strip $New)
}

# ----- Hosts file and DNS (steps\837-hosts-dns.ps1) -----

# What decides where this PC's web traffic goes: Hosts (the hosts file's entries), Dns (adapter:
# servers) and Proxy (the proxy you're set to use, or '').
function Get-NetworkRedirects {
    $hostsFile = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
    # Docker Desktop rewrites its own entries whenever its network changes.
    $hosts = @(Get-Content -LiteralPath $hostsFile -ErrorAction SilentlyContinue | ForEach-Object { ($_ -replace '#.*$', '').Trim() -replace '\s+', ' ' } |
        Where-Object { $_ -and $_ -notmatch '\.docker\.internal$' })
    $dns = @(Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.ServerAddresses } |
        ForEach-Object { "$($_.InterfaceAlias): $(@($_.ServerAddresses) -join ', ')" } | Sort-Object -Unique)
    $net = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
    $proxy = @()
    if ($net.ProxyEnable -eq 1 -and $net.ProxyServer) { $proxy += "server $($net.ProxyServer)" }
    if ($net.AutoConfigURL) { $proxy += "script $($net.AutoConfigURL)" }
    @{ Hosts = $hosts; Dns = $dns; Proxy = ($proxy -join ', ') }
}

# Whether a DNS server is one to worry about: not on your own network and not a well-known public one.
function Test-UnknownDnsServer([string]$Address) {
    # Google, Cloudflare, Quad9, OpenDNS and AdGuard, each with the ones that also block malware or adult sites.
    if ($Address -match '^(8\.8\.(8\.8|4\.4)|1\.(1\.1|0\.0)\.[123]|(9\.9\.9|149\.112\.112)\.(9|10|11|112)|208\.67\.22[02]\.(220|222|123)|94\.140\.1[45]\.1[456])$') { return $false }
    $Address -notmatch '^(10\.|127\.|192\.168\.|169\.254\.|172\.(1[6-9]|2\d|3[01])\.|::1$|fe80:|fd|fc)'
}

# What changed between two Get-NetworkRedirects: @{ Warnings; Notes } - DNS servers that are just
# another network's (your router's, a well-known public one) are notes; unknown ones warnings.
function Compare-NetworkRedirects($Old, $New) {
    $out = @(); $notes = @()
    # (Sets: an ad blocker's hosts file has 100,000 lines or more.)
    $set = { param($list) , (New-Object 'Collections.Generic.HashSet[string]' ([string[]]@($list | Where-Object { $_ })), ([StringComparer]::OrdinalIgnoreCase)) }
    $was = & $set $Old.Hosts; $is = & $set $New.Hosts
    $added = @(foreach ($h in @($New.Hosts)) { if ($h -and -not $was.Contains($h)) { $h } })
    $gone = @(foreach ($h in @($Old.Hosts)) { if ($h -and -not $is.Contains($h)) { $h } })
    # Lines that only block a site: many at once is an ad blocker's list; a few can be malware blocking antivirus sites.
    $blocks = { param($h) $h -match '^(0\.0\.0\.0|127\.0\.0\.1|::1?)\s' }
    $a = @($added | Where-Object { & $blocks $_ }).Count; $g = @($gone | Where-Object { & $blocks $_ }).Count
    if ($a + $g -gt 10) {
        $notes += "The hosts file blocks other sites than before: $a added, $g gone (an ad blocker's list does this)"
        $added = @($added | Where-Object { -not (& $blocks $_) }); $gone = @($gone | Where-Object { -not (& $blocks $_) })
    }
    $lines = @(@($added | ForEach-Object { "New in the hosts file: $_" }) + @($gone | ForEach-Object { "Gone from the hosts file: $_" }))
    $out += @($lines | Select-Object -First 20)
    if ($lines.Count -gt 20) { $out += "... and $($lines.Count - 20) more changes in the hosts file" }
    $oldDns = @{}; foreach ($d in @($Old.Dns)) { if ("$d" -match '^(.+?): (.*)$') { $oldDns[$Matches[1]] = $Matches[2] } }
    foreach ($d in @($New.Dns)) {
        if ("$d" -match '^(.+?): (.*)$' -and $oldDns.ContainsKey($Matches[1]) -and $oldDns[$Matches[1]] -ne $Matches[2]) {
            $line = "DNS servers of $($Matches[1]) changed: $($oldDns[$Matches[1]]) -> $($Matches[2])"
            if (@($Matches[2] -split ', ' | Where-Object { Test-UnknownDnsServer $_ }).Count) { $out += "$line (not your router's or a well-known one)" } else { $notes += $line }
        }
    }
    if ("$($Old.Proxy)" -ne "$($New.Proxy)") { $out += "Proxy changed: $(if ($Old.Proxy) { $Old.Proxy } else { 'none' }) -> $(if ($New.Proxy) { $New.Proxy } else { 'none' })" }
    @{ Warnings = $out; Notes = $notes }
}

# ----- Windows optional features (steps\839-windows-features.ps1) -----

# Optional features that are on but most PCs don't need: Feature, Label, Why. $InUse: feature
# names known to be in use here (left out).
function Select-UnneededFeatures([string[]]$Enabled, [string[]]$InUse = @()) {
    $known = [ordered]@{
        'MicrosoftWindowsPowerShellV2Root' = @('PowerShell 2.0', 'old, and lets scripts get around the security logging of newer PowerShell')
        'TelnetClient' = @('Telnet client', 'sends everything unencrypted; rarely needed')
        'TFTP' = @('TFTP client', 'unencrypted file transfer; rarely needed')
        'SimpleTCP' = @('Simple TCP/IP services', 'old test services nothing uses')
        'Internet-Explorer-Optional-amd64' = @('Internet Explorer 11', 'retired by Microsoft')
        'IIS-WebServerRole' = @('IIS web server', 'only needed to host web sites on this PC')
        'Microsoft-Hyper-V-All' = @('Hyper-V', "no virtual machines in it; Docker Desktop and WSL 2 don't need it (they use Virtual Machine Platform)")
        'Containers-DisposableClientVM' = @('Windows Sandbox', 'only needed if you use Windows Sandbox')
        'WorkFolders-Client' = @('Work Folders', 'only for syncing with a workplace file server')
        'MSMQ-Container' = @('Message Queuing', 'only some business software uses it')
        'Printing-Foundation-LPDPrintService' = @('LPD print service', 'only for sharing a printer with Unix computers')
        'DirectPlay' = @('DirectPlay', 'only games from before about 2008 need it')
    }
    @(foreach ($f in $known.Keys) {
        if (@($Enabled) -contains $f -and @($InUse) -notcontains $f) { [pscustomobject]@{ Feature = $f; Label = $known[$f][0]; Why = $known[$f][1] } }
    })
}

# ----- Secure Boot (steps\800-security-status.ps1) -----

# What this PC needs for Secure Boot: @{ Uefi; Gpt; Maker } from the firmware, the Windows disk and the board.
function Get-SecureBootReadiness {
    $gpt = try { "$((Get-Partition -DriveLetter $env:SystemDrive.TrimEnd(':') -ErrorAction Stop | Get-Disk -ErrorAction Stop).PartitionStyle)" -eq 'GPT' } catch { $null }
    @{ Uefi = "$env:firmware_type" -eq 'UEFI'; Gpt = $gpt; Maker = "$((Get-CimInstance Win32_BaseBoard -ErrorAction SilentlyContinue).Manufacturer)".Trim() }
}

# How to turn Secure Boot on, from Get-SecureBootReadiness: lines to show.
function Get-SecureBootAdvice([hashtable]$State) {
    $keys = [ordered]@{ 'Gigabyte' = 'press Del at start-up; Secure Boot is under Boot'; 'ASUS' = 'press Del or F2 at start-up; Secure Boot is under Boot (OS Type: Windows UEFI mode)'
                        'Micro-Star|MSI' = 'press Del at start-up; Secure Boot is under Settings > Security'; 'ASRock' = 'press F2 at start-up; Secure Boot is under Security'
                        'Dell' = 'press F2 at start-up'; 'HP|Hewlett' = 'press F10 at start-up'; 'Lenovo' = 'press F1 or F2 at start-up' }
    $key = 'press the key shown at start-up, often Del or F2'
    foreach ($k in $keys.Keys) { if ($State.Maker -match $k) { $key = $keys[$k]; break } }
    $lines = @()
    if (-not $State.Uefi -and $State.Gpt -eq $false) {
        $lines += "Secure Boot needs Windows to start in UEFI mode, and this PC starts the old way (Legacy/CSM) from an MBR disk. First convert the disk (back up first):"
        $lines += '  mbr2gpt /validate /allowFullOS    then    mbr2gpt /convert /allowFullOS'
        $lines += "Then in the BIOS ($key): turn CSM off (boot mode UEFI) and Secure Boot on."
    } elseif (-not $State.Uefi) {
        $lines += "This PC starts the old way (Legacy/CSM) although the Windows disk is ready for UEFI. In the BIOS ($key): turn CSM off (boot mode UEFI), then Secure Boot on."
    } else {
        $lines += "This PC can use Secure Boot (it starts in UEFI mode from a GPT disk). In the BIOS ($key): turn CSM off if it's on, then Secure Boot on; if it asks for keys, choose Standard / install the default keys."
    }
    $lines += "First: $(Get-BitLockerAdvice)"
    $lines
}

# ----- Network (steps\834-network.ps1) -----

# The Wi-Fi connection from "netsh wlan show interfaces": @{ Ssid; Signal (%); RxMbps; TxMbps }, or
# $null when not on Wi-Fi. Its words are in the language of Windows, so this goes by what they look like: only a
# connection has a percentage (the signal), and the speeds, down and then up, have their unit in brackets.
function ConvertFrom-WlanInterfaces([string[]]$Lines) {
    $ssid = $null; $signal = $null; $rates = @()
    foreach ($l in @($Lines)) {
        if ($l -notmatch '^\s*([^:]+?)\s*:\s*(.*?)\s*$') { continue }
        $name = $Matches[1]; $value = $Matches[2]
        if ($name -eq 'SSID') { if ($null -eq $ssid) { $ssid = $value } }
        elseif ($null -eq $signal -and $value -match '^(\d{1,3}\s*%|%\s*\d{1,3})$') { $signal = [int]($value -replace '\D', '') }
        elseif ($name -match '\)$' -and $value -match '^\d+([.,]\d+)?$') { $rates += [double]($value -replace ',', '.') }
    }
    if ($null -eq $signal) { return $null }
    @{ Ssid = $ssid; Signal = $signal; RxMbps = [double]$rates[0]; TxMbps = [double]$rates[1] }
}

# $Count pings of $Target: @{ Target; Sent; Lost; AvgMs ($null when none came back) }.
function Get-PingStats([string]$Target, [int]$Count = 10) {
    $ping = New-Object Net.NetworkInformation.Ping
    $times = @(); $lost = 0
    for ($i = 0; $i -lt $Count; $i++) {
        try { $r = $ping.Send($Target, 1000); if ($r.Status -eq 'Success') { $times += $r.RoundtripTime } else { $lost++ } } catch { $lost++ }
    }
    $ping.Dispose()
    @{ Target = $Target; Sent = $Count; Lost = $lost; AvgMs = $(if ($times.Count) { [math]::Round(($times | Measure-Object -Average).Average) }) }
}

# What to say about the network: @{ Lines; Warnings; Note }. $Wifi: ConvertFrom-WlanInterfaces;
# $Wired: Name, Mbps (connected wired adapters); $Router, $Internet: Get-PingStats; $Drops: Wi-Fi
# disconnections since the last run.
function Get-NetworkFindings($Wifi, $Wired, $Router, $Internet, [int]$Drops) {
    $lines = @(); $warn = @(); $note = @()
    foreach ($w in @($Wired)) {
        $lines += "Wired: $($w.Name) at $(if ($w.Mbps -ge 1000) { "$($w.Mbps / 1000) Gbps" } else { "$($w.Mbps) Mbps" })"
        if ($w.Mbps -lt 1000) { $warn += "$($w.Name) is connected at only $($w.Mbps) Mbps - usually a damaged cable, or a router port or switch that's only that fast." }
        $note += "wired $(if ($w.Mbps -ge 1000) { "$($w.Mbps / 1000) Gbps" } else { "$($w.Mbps) Mbps" })"
    }
    if ($Wifi) {
        $lines += "Wi-Fi: $($Wifi.Ssid), signal $($Wifi.Signal)%, $($Wifi.RxMbps) Mbps down / $($Wifi.TxMbps) Mbps up (link)"
        if ($Wifi.Signal -lt 40) { $warn += "The Wi-Fi signal is weak ($($Wifi.Signal)%) - move closer to the router, or use a cable or a mesh point." }
        $note += "Wi-Fi $($Wifi.Signal)%"
    }
    if ($Drops) {
        $lines += "Wi-Fi disconnected $Drops time(s) since the last run."
        if ($Drops -ge 5) { $warn += "Wi-Fi dropped $Drops times since the last run - check the signal, the router, or update the Wi-Fi driver." }
        $note += "$Drops Wi-Fi drop(s)"
    }
    foreach ($p in @(@($Router, 'router'), @($Internet, 'internet'))) {
        $s = $p[0]; if (-not $s) { continue }
        $lines += "Ping $($p[1]) ($($s.Target)): $(if ($null -ne $s.AvgMs) { "$($s.AvgMs) ms" } else { 'no answer' }), $($s.Lost) of $($s.Sent) lost"
        if ($s.Lost -ge 3 -and $s.Lost -lt $s.Sent)   # one or two is normal
            { $warn += "$($s.Lost) of $($s.Sent) pings to the $($p[1]) were lost - the connection is unreliable." }
    }
    if ($Internet -and $null -ne $Internet.AvgMs) { $note += "ping $($Internet.AvgMs) ms" }
    elseif ($Internet) { $note += 'internet not answering' }
    @{ Lines = $lines; Warnings = $warn; Note = ($note -join ', ') }
}

# ----- Temperatures (steps\812-temperatures.ps1) -----

# What to say about heat: @{ Lines; Warnings }. $Zones: Name, Celsius (the board's thermal zones; odd
# values left out); $Throttles: how often the firmware slowed the processor since the last run;
# $Drives: Name, Celsius, MaxCelsius.
function Get-ThermalFindings($Zones, [int]$Throttles, $Drives) {
    $lines = @(); $warn = @()
    foreach ($z in @($Zones | Where-Object { $_.Celsius -ge 15 -and $_.Celsius -le 115 })) {
        $lines += "$($z.Name): $($z.Celsius) C"
        if ($z.Celsius -ge 90) { $warn += "$($z.Name) is at $($z.Celsius) C - clean the dust out and check the cooler and fans." }
    }
    foreach ($d in @($Drives | Where-Object { $_.Celsius -gt 0 })) {
        $lines += "$($d.Name): $($d.Celsius) C$(if ($d.MaxCelsius -gt 0) { " (highest it reports: $($d.MaxCelsius) C)" })"
    }
    if ($Throttles) {
        $lines += "The processor was slowed down $Throttles time(s) since the last run."
        $warn += "The firmware slowed the processor down $Throttles time(s) since the last run - usually heat (dust, a dried-out cooler, a blocked vent) or a power limit."
    }
    if (-not $lines.Count) { $lines += "This PC doesn't report its temperatures to Windows (the board maker's tool can show them)." }
    @{ Lines = $lines; Warnings = $warn }
}

# ----- Sleep and wake (steps\833-sleep-wake.ps1) -----

# What keeps the PC awake, from "powercfg /requests": the entries under DISPLAY, SYSTEM and
# AWAYMODE, each "[kind] what: why".
function ConvertFrom-PowerRequests([string[]]$Lines) {
    $section = $null; $out = @()
    for ($i = 0; $i -lt @($Lines).Count; $i++) {
        $l = "$($Lines[$i])".Trim()
        if ($l -match '^([A-Z]+):$') { $section = $Matches[1]; continue }
        if ($section -notin 'DISPLAY', 'SYSTEM', 'AWAYMODE' -or -not $l -or $l -eq 'None.') { continue }
        if ($l -match '^\[') {
            $why = if ($i + 1 -lt @($Lines).Count -and "$($Lines[$i + 1])".Trim() -and "$($Lines[$i + 1])".Trim() -notmatch '^(\[|[A-Z]+:$)') { "$($Lines[$i + 1])".Trim() }
            $out += "$l$(if ($why) { ": $why" }) (keeps the $($section.ToLower()) on)"
        }
    }
    $out
}

# The wake-ups ($Events: Time, Source) grouped by what woke the PC: Source, Count, Night (between
# midnight and 6), Own (this script's scheduled run). Most first.
function Get-WakeSummary($Events, [string]$OwnTask) {
    @($Events | Group-Object Source | ForEach-Object {
        [pscustomobject]@{ Source = $_.Name; Count = $_.Count; Night = @($_.Group | Where-Object { ([datetime]$_.Time).Hour -lt 6 }).Count
                           Own = [bool]($OwnTask -and $_.Name -like "*$OwnTask*") }
    } | Sort-Object Count -Descending)
}

# The wake-ups since $Since from the System log: Time, Source. (What woke it is the last line of the event, after a colon;
# the words before that are in the language of Windows.)
function Get-WakeEvents([datetime]$Since) {
    foreach ($e in @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Power-Troubleshooter'; Id = 1; StartTime = $Since } -ErrorAction SilentlyContinue)) {
        $src = if ("$($e.Message)".Trim() -match '(?:^|\n)[^:\uFF1A\n]+[:\uFF1A][ \t]*([^\r\n]+)$') { $Matches[1].Trim() } else { 'Unknown' }
        [pscustomobject]@{ Time = $e.TimeCreated; Source = $src }
    }
}

# ----- App crashes (steps\830-windows-status.ps1) -----

# A plain word for an exception code in a crash.
function Get-CrashCodeHint([string]$Code) {
    switch -Regex ($Code.ToLower() -replace '^0x', '') {
        '^c0000005$' { 'memory access error' }
        '^c0000409$' { 'the app stopped itself (a check failed)' }
        '^c0000374$' { 'memory corruption' }
        '^e0434352$' { '.NET error' }
        '^c06d007e$' { 'a missing DLL' }
        '^80000003$' { 'breakpoint' }
        '^c00000fd$' { 'stack overflow' }
        '^c000027b$' { 'a Store app error' }
        default { $null }
    }
}

# The apps that crashed ($Events: App, Version, Module, Code, Path, Time), most first: App, Count,
# Module, Code, Hint, Version (at the last crash), Now (installed now), Fixed (updated since).
function Get-CrashSummary($Events, [scriptblock]$CurrentVersion = { param($p) if ($p -and (Test-Path -LiteralPath $p)) { (Get-Item -LiteralPath $p).VersionInfo.FileVersion } }) {
    @($Events | Group-Object App | ForEach-Object {
        $last = $_.Group | Sort-Object Time | Select-Object -Last 1
        $now = "$(& $CurrentVersion $last.Path)".Trim()
        $was = ConvertTo-Version "$($last.Version)"; $is = ConvertTo-Version ($now -replace '[^\d.].*$', '')
        [pscustomobject]@{
            App = $_.Name; Count = $_.Count; Module = "$($last.Module)"; Code = "$($last.Code)"; Hint = Get-CrashCodeHint "$($last.Code)"
            Version = "$($last.Version)"; Now = $now; Fixed = [bool]($was -and $is -and $is -gt $was)
        }
    } | Sort-Object Count -Descending)
}

# What usually fixes an app that keeps crashing, for the ones where something specific does.
function Get-CrashFixHint([string]$App) {
    switch ($App) {
        'GamingServices.exe' { "the menu's Repair Gaming Services usually fixes this" }
        'PhoneExperienceHost.exe' { 'Phone Link: Settings > Apps > Installed apps > Phone Link > Advanced options > Repair' }
        default { $null }
    }
}

# The app crashes since $Since from the Application log: App, Version, Module, Code, Path, Time.
function Get-CrashEvents([datetime]$Since) {
    foreach ($e in @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'Application Error'; Id = 1000; StartTime = $Since } -ErrorAction SilentlyContinue)) {
        $p = $e.Properties
        [pscustomobject]@{ App = "$($p[0].Value)"; Version = "$($p[1].Value)"; Module = "$($p[3].Value)"; Code = "$($p[6].Value)"; Path = "$($p[10].Value)"; Time = $e.TimeCreated }
    }
}

# ----- Certificates and passwords (steps\803-certificates.ps1) -----

# Your certificates (with a private key) that expire within $Days or expired in the last 90 days,
# unless one with the same subject is valid for longer (renewed): Subject, Store, NotAfter, Expired. Not those made for
# $Days or less, such as the one-day ones of a work account: they always expire soon, and Windows renews them by itself.
function Select-ExpiringCertificates($Certs, [int]$Days = 30, [datetime]$Now = (Get-Date)) {
    $mine = @($Certs | Where-Object HasPrivateKey)
    @(foreach ($c in $mine) {
        if ($c.NotAfter -gt $Now.AddDays($Days) -or $c.NotAfter -lt $Now.AddDays(-90)) { continue }
        if ($c.NotBefore -and ($c.NotAfter - $c.NotBefore).TotalDays -le $Days) { continue }
        if (@($mine | Where-Object { $_.Subject -eq $c.Subject -and $_.NotAfter -gt $Now.AddDays($Days) }).Count) { continue }
        [pscustomobject]@{ Subject = "$($c.Subject)"; Store = "$($c.Store)"; NotAfter = $c.NotAfter; Expired = $c.NotAfter -lt $Now }
    }) | Sort-Object NotAfter
}

# The certificates in your and the PC's personal stores: Subject, NotBefore, NotAfter, HasPrivateKey, Store.
function Get-PersonalCertificates {
    foreach ($store in 'CurrentUser', 'LocalMachine') {
        foreach ($c in @(Get-ChildItem "Cert:\$store\My" -ErrorAction SilentlyContinue)) {
            [pscustomobject]@{ Subject = $c.Subject; NotBefore = $c.NotBefore; NotAfter = $c.NotAfter; HasPrivateKey = $c.HasPrivateKey; Store = $(if ($store -eq 'CurrentUser') { 'yours' } else { "the PC's" }) }
        }
    }
}

# How "sfc /scannow" ended: 'fine', 'repaired', 'broken' (damaged files it couldn't repair) or 'unknown'. $Text: what
# it printed. In another language that says nothing here: then from what it wrote in $Log since $Since, always in English.
function Get-SfcResult([string]$Text, [datetime]$Since, [string]$Log = "$env:SystemRoot\Logs\CBS\CBS.log") {
    if ($Text -match 'did not find any integrity violations') { return 'fine' }
    if ($Text -match 'unable to fix') { return 'broken' }
    if ($Text -match 'found corrupt files and successfully repaired') { return 'repaired' }
    $result = 'unknown'
    try {
        $reader = New-Object IO.StreamReader ([IO.File]::Open($Log, 'Open', 'Read', 'ReadWrite, Delete'))
        try {
            $from = $Since.ToString('yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture)
            while ($null -ne ($line = $reader.ReadLine())) {
                if (-not $line.Contains('[SR]') -or [string]::CompareOrdinal($line, 0, $from, 0, 19) -lt 0) { continue }
                if ($line -match 'Cannot repair member file') { return 'broken' }
                if ($line -match 'Repaired file|Repairing corrupted file') { $result = 'repaired' }
                elseif ($result -eq 'unknown' -and $line -match 'Verify complete') { $result = 'fine' }
            }
        } finally { $reader.Dispose() }
    } catch { }
    $result
}

# The most space restore points may take on the Windows drive now, in GB ($null: not known, or none set).
function Get-RestorePointSpace {
    try {
        $volume = (Get-CimInstance Win32_Volume -Filter "DriveLetter = '$env:SystemDrive'" -ErrorAction Stop).DeviceID
        $s = @(Get-CimInstance Win32_ShadowStorage -ErrorAction Stop | Where-Object { $_.Volume.DeviceID -eq $volume })[0]
        if ($s) { [math]::Round([math]::Min([double]$s.MaxSpace, 1PB) / 1GB, 1) }   # no limit is a huge number
    } catch { }
}

# The names of antivirus programs other than Defender that are on, or $null.
function Get-OtherAntivirus {
    $names = @(Get-CimInstance -Namespace 'root/SecurityCenter2' -ClassName AntiVirusProduct -ErrorAction SilentlyContinue |
        Where-Object { ('{0:x6}' -f $_.productState).Substring(2, 2) -in '10', '11' -and $_.displayName -notmatch 'Defender' } | ForEach-Object displayName | Select-Object -Unique)
    if ($names.Count) { $names -join ', ' }
}
