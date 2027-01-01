# What this PC has that runs don't update: tools with an extra step (lib\KnownTools.ps1), and programs that
# neither winget, the Store nor Chocolatey knows. For the menu's windows and lib\Discovery.ps1.

# Whether a known tool is on this PC (its Detect, or else all the commands in Requires).
function Test-ToolFound([hashtable]$Tool) {
    if ($Tool.Detect) { return $(try { [bool](& $Tool.Detect) } catch { $false }) }
    -not (@($Tool.Requires) | Where-Object { -not (Test-Tool $_) })
}

# Where some of them are, found without starting anything; $null when they aren't there.
function Get-CondaPath {
    if (Test-Tool conda) { return 'conda' }   # its installer advises against that
    foreach ($base in $env:USERPROFILE, $env:ProgramData, $env:LOCALAPPDATA) {
        foreach ($name in 'miniconda3', 'anaconda3', 'miniforge3') {
            if ($base -and (Test-Path -LiteralPath "$base\$name\Scripts\conda.exe")) { return "$base\$name\Scripts\conda.exe" }
        }
    }
}
function Get-SdkManagerPath {
    $own = "$env:LOCALAPPDATA\Android\Sdk\cmdline-tools\latest\bin\sdkmanager.bat"   # Android Studio's
    if (Test-Path -LiteralPath $own) { $own } elseif (Test-Tool sdkmanager) { 'sdkmanager' }
}
# The parts in such a kit with their versions: 'platform-tools' = '37.0.3'. (What the tool says about them differs per version.)
function Get-SdkParts([string]$Kit) {
    $parts = @{}
    foreach ($f in Get-ChildItem -LiteralPath $Kit -Filter source.properties -File -Recurse -Depth 4 -ErrorAction SilentlyContinue) {
        $version = Select-String -LiteralPath $f.FullName -Pattern '^\s*Pkg\.Revision\s*=\s*(\S+)' | Select-Object -First 1
        if ($version) { $parts[$f.DirectoryName.Substring($Kit.Length).Trim('\').Replace('\', ';')] = $version.Matches[0].Groups[1].Value }
    }
    $parts
}
# Updates the Android developer kit. One of its parts is this very tool, and Windows doesn't let a program replace its own
# files while it runs: then the whole update fails. So a copy of it does the work.
function Update-AndroidSdk([string]$Path = (Get-SdkManagerPath)) {
    $file = (Get-Command $Path -ErrorAction Stop).Source
    $tool = Split-Path (Split-Path $file)   # <the kit>\cmdline-tools\latest
    if ((Split-Path (Split-Path $tool) -Leaf) -ne 'cmdline-tools') { @() | & $file --update; return }   # not in a kit: it knows where that is
    $kit = Split-Path (Split-Path $tool)
    $before = Get-SdkParts $kit
    $copy = Join-Path ([IO.Path]::GetTempPath()) "update-windows-sdk-$([guid]::NewGuid().ToString('N'))"
    try {
        Copy-Item -LiteralPath $tool -Destination $copy -Recurse -ErrorAction Stop
        @() | & "$copy\bin\$(Split-Path $file -Leaf)" "--sdk_root=$kit" --update
    } finally { Remove-Item -LiteralPath $copy -Recurse -Force -ErrorAction SilentlyContinue }
    if ($LASTEXITCODE) { return }   # (the log says which one failed)
    $after = Get-SdkParts $kit
    $new = @($after.Keys | Where-Object { $after[$_] -ne $before[$_] } | Sort-Object | ForEach-Object { "$_ $($after[$_])" })
    Set-StepNote $(if ($new.Count) { "$($new.Count) updated: $($new -join ', ')" } else { 'nothing to update' })
}
function Get-DellUpdatePath {
    @($env:ProgramFiles, ${env:ProgramFiles(x86)} | Where-Object { $_ } | ForEach-Object { "$_\Dell\CommandUpdate\dcu-cli.exe" } | Where-Object { Test-Path -LiteralPath $_ })[0]
}
# The Linux systems in WSL, without Docker Desktop's own.
function Get-LinuxSystems {
    if (-not (Test-WslInstalled)) { return }
    Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss\*' -ErrorAction SilentlyContinue |
        ForEach-Object { "$($_.DistributionName)" } | Where-Object { $_ -and $_ -notlike 'docker-desktop*' } | Sort-Object
}

# The names of the tools in the catalog $Path that are on this PC. $Stop: a CancellationToken.
function Find-KnownTools([string]$Path, $Stop) {
    foreach ($tool in @(& $Path)) {
        if ($Stop -and $Stop.IsCancellationRequested) { return }
        if (Test-ToolFound $tool) { $tool.Name }
    }
    $global:LASTEXITCODE = 0
}

# The installed programs as Windows lists them: Id (its registry key's name), Name, Version, Publisher, Folder,
# Uninstall, Site (the maker's page, when the program names one) and Part (belongs to another program, or is an update of one).
function Get-ListedPrograms {
    $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    foreach ($p in @(Get-ItemProperty $keys -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -and -not $_.SystemComponent })) {
        $site = @($p.URLUpdateInfo, $p.URLInfoAbout, $p.HelpLink | Where-Object { Test-WebAddress $_ })[0]
        [pscustomobject]@{
            Id = "$($p.PSChildName)"; Name = "$($p.DisplayName)".Trim(); Version = "$($p.DisplayVersion)"; Publisher = "$($p.Publisher)".Trim()
            Folder = "$($p.InstallLocation)".Trim('"', ' '); Uninstall = "$($p.UninstallString)"; Site = "$site"
            Part = [bool]($p.ParentKeyName -or $p.ReleaseType)
        }
    }
}

# Whether a text is a web page's address and nothing more: any program can write these.
function Test-WebAddress([string]$Text) { $Text -match '^https?://[\w.-]+\.[a-z]{2,}(:\d+)?(/[^\s"''<>|^`]*)?\z' }

# The programs that winget can't match to a package, as it lists them ($Rows: ConvertFrom-WingetTable of "winget
# list"): the names of their registry keys. A long one is cut off, and ends in an ellipsis.
function Get-UnmatchedIds($Rows) { @($Rows | Where-Object { "$($_.Id)" -match '^ARP\\[^\\]+\\[^\\]+\\(.+)$' } | ForEach-Object { $_.Id -replace '^ARP\\[^\\]+\\[^\\]+\\' }) }

# The programs in $Programs (Get-ListedPrograms) you have to keep up to date yourself, by name. Left out: what winget
# knows ($Unmatched: Get-UnmatchedIds) or Chocolatey does ($Choco: package names), games (their launcher updates them),
# Microsoft's own programs, drivers and runtimes (Windows Update, or the program they came with), and other parts of programs.
function Select-UnmanagedPrograms($Programs, [string[]]$Unmatched, [string[]]$Choco) {
    $plain = { param($t) ("$t" -replace '\.(install|portable)$').ToLowerInvariant() -replace '[^a-z0-9]' }
    $packages = @($Choco | ForEach-Object { & $plain $_ } | Where-Object { $_.Length -ge 4 })
    $cut = @($Unmatched | Where-Object { $_ -match '\u2026$' } | ForEach-Object { $_.TrimEnd([char]0x2026) })
    @(foreach ($p in @($Programs)) {
        $id = $p.Id
        if ($Unmatched -notcontains $id -and -not @($cut | Where-Object { $id.StartsWith($_, [StringComparison]::OrdinalIgnoreCase) }).Count) { continue }
        if ($p.Part -or $p.Publisher -match '^Microsoft\b' -or (Get-GameLauncher $p) -or (Test-UnusedAppIgnored $p.Name @())) { continue }
        if ($p.Name -match '(?i)\bdrivers?\b|\bchipset\b|\bfirmware\b|\(KB\d+\)') { continue }
        # Parts of another program (services, libraries), websites that Chrome or Edge keeps as an app, and this tool.
        if ($p.Name -match '(?i)services?( bundle)?$|\blibrary$|^[A-Za-z]+_|wireless bluetooth|^Microsoft Windows\b') { continue }
        if ($p.Publisher -match '^(Google\\Chrome|Microsoft\\Edge)$' -or ($p.Name -eq 'Update Windows' -and $p.Publisher -eq 'nikolasil')) { continue }
        $name = & $plain $p.Name
        if (@($packages | Where-Object { $name.StartsWith($_) }).Count) { continue }
        $p
    }) | Sort-Object Name -Unique
}

# The programs on this PC you have to keep up to date yourself (Select-UnmanagedPrograms). $Stop: a CancellationToken.
function Get-UnmanagedPrograms($Stop) {
    if (-not (Test-Tool winget)) { throw 'winget is not there. Open the Microsoft Store and update App Installer: winget is part of it.' }
    $rows = @(ConvertFrom-WingetTable (Get-WingetInstalled))
    if (-not $rows.Count) { throw "winget couldn't list the installed programs. Try again in a minute." }
    if ($Stop -and $Stop.IsCancellationRequested) { return }
    $choco = @(if (Test-Tool choco) { choco list --limit-output 2>$null | ForEach-Object { ("$_" -split '\|')[0] } })
    $global:LASTEXITCODE = 0
    Select-UnmanagedPrograms @(Get-ListedPrograms) (Get-UnmatchedIds $rows) $choco
}
