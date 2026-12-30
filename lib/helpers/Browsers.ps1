# Step helpers (loaded by lib\StepHelpers.ps1). Browsers and browser extensions.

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

# The browser's own updater, to update it without opening it: @{ Path; Arguments }, or $null (Firefox
# updates itself while it's open; the winget step updates it too when winget installed it). Not one in your own
# folders: a run is administrator, and any program of yours can put something there.
function Get-BrowserUpdater([string]$Name, [string[]]$Roots = @(${env:ProgramFiles(x86)}, $env:ProgramFiles)) {
    foreach ($root in @($Roots | Where-Object { $_ })) {
        if ($Name -eq 'Chrome') {
            # The newer Google updater keeps one folder per version; the older one has GoogleUpdate.exe.
            $new = Get-ChildItem -LiteralPath (Join-Path $root 'Google\GoogleUpdater') -Directory -ErrorAction SilentlyContinue |
                Where-Object { (ConvertTo-Version $_.Name) -and (Test-Path -LiteralPath (Join-Path $_.FullName 'updater.exe')) } |
                Sort-Object { ConvertTo-Version $_.Name } | Select-Object -Last 1
            if ($new) { return @{ Path = Join-Path $new.FullName 'updater.exe'; Arguments = @('--wake', '--system') } }
            $old = Join-Path $root 'Google\Update\GoogleUpdate.exe'
            if (Test-Path -LiteralPath $old) { return @{ Path = $old; Arguments = @('/ua', '/installsource', 'scheduler') } }
        } elseif ($Name -eq 'Edge') {
            $p = Join-Path $root 'Microsoft\EdgeUpdate\MicrosoftEdgeUpdate.exe'
            if (Test-Path -LiteralPath $p) { return @{ Path = $p; Arguments = @('/ua', '/installsource', 'scheduler') } }
        }
    }
    $null
}

# The newest version a Chrome or Edge update has put next to the browser ($ExePath), waiting for the
# browser to restart (each version has its own folder there), or $null.
function Get-StagedBrowserVersion([string]$ExePath) {
    $dir = if ($ExePath) { Split-Path $ExePath }
    if (-not $dir) { return $null }
    Get-ChildItem -LiteralPath $dir -Directory -ErrorAction SilentlyContinue |
        ForEach-Object { ConvertTo-Version $_.Name } | Where-Object { $_ } | Sort-Object | Select-Object -Last 1
}

# Starts the browser's updater and waits (up to $WaitSeconds) for the new version: @{ State =
# 'updated' (it's in use now), 'staged' (applies when the browser restarts), 'waiting' (nothing yet)
# or 'failed'; Version; Why }.
# (From the temp folder: Google's updater writes a debug.log wherever it starts.)
function Update-Browser($Browser, $Updater, [version]$Want, [int]$WaitSeconds = 60) {
    try { [void](Start-Process -FilePath $Updater.Path -ArgumentList $Updater.Arguments -WorkingDirectory ([IO.Path]::GetTempPath()) -WindowStyle Hidden -PassThru -ErrorAction Stop) }
    catch { return @{ State = 'failed'; Why = "$_" } }
    $deadline = (Get-Date).AddSeconds($WaitSeconds)
    do {
        Start-Sleep -Seconds 10
        $now = @(Get-InstalledBrowsers | Where-Object { $_.Name -eq $Browser.Name })
        $have = if ($now.Count) { ConvertTo-Version $now[0].Version }
        if ($have -and $have -ge $Want) { return @{ State = 'updated'; Version = $now[0].Version } }
        $staged = Get-StagedBrowserVersion $Browser.Path
        if ($staged -and $staged -ge $Want) { return @{ State = 'staged'; Version = "$staged" } }
    } while ((Get-Date) -lt $deadline)
    @{ State = 'waiting' }
}

# "161.0.1" or "158.0.8127.91" as a [version]; $null for anything else.
function ConvertTo-Version([string]$Text) {
    if ($Text -match '^\d+(\.\d+){1,3}') { [version]$Matches[0] } elseif ($Text -match '^\d+$') { [version]"$Text.0" }
}

# ----- Browser extensions (steps\852-browser-extensions.ps1) -----

# The name in an extension's manifest.json, looking up "__MSG_name__" in its _locales.
function Get-ExtensionName([string]$Dir) {
    $m = Get-Content -LiteralPath (Join-Path $Dir 'manifest.json') -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json
    $name = "$($m.name)"
    if ($name -match '^__MSG_(.+)__$') {
        $msg = $Matches[1]
        foreach ($loc in @($m.default_locale, 'en', 'en_US') | Where-Object { $_ } | Select-Object -Unique) {
            $file = Join-Path $Dir "_locales\$loc\messages.json"
            if (-not (Test-Path -LiteralPath $file)) { continue }
            $msgs = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json
            $p = $msgs.PSObject.Properties | Where-Object { $_.Name -eq $msg } | Select-Object -First 1
            if ($p) { return "$($p.Value.message)" }
        }
    }
    $name
}

# The extensions in Chrome, Edge, Brave and Firefox, every profile: Browser, Profile, Id, Name,
# Version, Key (Browser|Profile|Id). The parts Chrome and Edge come with are left out.
function Get-BrowserExtensions {
    $builtIn = 'nmmhkkegccagdldgiimedpiccmgmieda', 'ghbmnnjooekpmoecnnnilnnbdlolhkhi', 'lmjegmlicamnimmfhcmpkclmigmmcbeh', 'jmjflgjpcpepeafmmgdpfkogkghcpiha',
               'pkedcjkdefgpdelpbcmbmeomcjbeemfm', 'mhjfbmdgcfjbbpaeojofohoefgiehjai', 'neajdppkdcdipfabeoofebfddakdcjhd'
    $chromium = @{ Chrome = 'Google\Chrome'; Edge = 'Microsoft\Edge'; Brave = 'BraveSoftware\Brave-Browser' }
    foreach ($b in $chromium.Keys | Sort-Object) {
        $data = Join-Path $env:LOCALAPPDATA "$($chromium[$b])\User Data"
        foreach ($prof in @(Get-ChildItem -LiteralPath $data -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq 'Default' -or $_.Name -like 'Profile *' })) {
            foreach ($ext in @(Get-ChildItem -LiteralPath (Join-Path $prof.FullName 'Extensions') -Directory -ErrorAction SilentlyContinue | Where-Object { $builtIn -notcontains $_.Name })) {
                $ver = Get-ChildItem -LiteralPath $ext.FullName -Directory -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -Last 1
                if (-not $ver) { continue }
                $name = try { Get-ExtensionName $ver.FullName } catch { $null }
                if (-not $name) { continue }
                [pscustomobject]@{ Browser = $b; Profile = $prof.Name; Id = $ext.Name; Name = $name; Version = ($ver.Name -replace '_\d+$', ''); Key = "$b|$($prof.Name)|$($ext.Name)" }
            }
        }
    }
    foreach ($prof in @(Get-ChildItem -LiteralPath (Join-Path $env:APPDATA 'Mozilla\Firefox\Profiles') -Directory -ErrorAction SilentlyContinue)) {
        $file = Join-Path $prof.FullName 'extensions.json'
        if (-not (Test-Path -LiteralPath $file)) { continue }
        $addons = try { (Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json).addons } catch { @() }
        foreach ($a in @($addons | Where-Object { $_.type -eq 'extension' -and $_.location -eq 'app-profile' })) {
            [pscustomobject]@{ Browser = 'Firefox'; Profile = ($prof.Name -replace '^[^.]+\.', ''); Id = "$($a.id)"; Name = "$($a.defaultLocale.name)"; Version = "$($a.version)"; Key = "Firefox|$($prof.Name)|$($a.id)" }
        }
    }
}

# The items of $New whose $Key (a property) isn't among $Old's.
function Select-NewItems($Old, $New, [string]$Key = 'Key') {
    $before = @{}; foreach ($o in @($Old)) { if ($o) { $before["$($o.$Key)"] = $true } }
    @($New | Where-Object { $_ -and -not $before.ContainsKey("$($_.$Key)") })
}
