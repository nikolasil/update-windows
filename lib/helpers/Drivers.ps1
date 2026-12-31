# Step helpers (loaded by lib\StepHelpers.ps1). Driver backups, old driver versions, graphics driver and BIOS.

# ----- The list of drivers -----

# Changes when a driver package is added or removed: Windows keeps the .inf of each in one folder.
function Get-DriverStamp([string]$Folder = "$env:SystemRoot\INF") {
    $files = @(foreach ($f in ([IO.DirectoryInfo]$Folder).GetFiles('oem*.inf')) { "$($f.Name) $($f.Length) $($f.LastWriteTimeUtc.Ticks)" })
    [Array]::Sort($files, [StringComparer]::Ordinal)
    "$([Environment]::OSVersion.Version)|$($files -join '|')"
}

# The third-party drivers in Windows' driver store, as from Get-WindowsDriver -Online. That takes several seconds, so its list
# is kept, and used while no driver was added or removed since. $Fresh: ask Windows anyway.
function Get-ThirdPartyDrivers([switch]$Fresh) {
    $stamp = try { Get-DriverStamp } catch { $null }   # (before the list: a driver that comes meanwhile makes the list old)
    if (-not $Fresh -and $stamp) {
        $kept = Get-StepState 'drivers'
        if ($kept -and "$($kept.Stamp)" -eq $stamp -and @($kept.Drivers).Count) { return $kept.Drivers }
    }
    $drivers = @(Get-WindowsDriver -Online -ErrorAction Stop | Select-Object Driver, OriginalFileName, ProviderName, ClassName, Version, Date)
    if ($stamp) { try { Save-StepState 'drivers' ([ordered]@{ Stamp = $stamp; Drivers = $drivers }) } catch { Write-Host "Couldn't keep the list of drivers: $_" } }
    $drivers
}

# ----- Driver backups (steps\025-driver-backup.ps1) -----

# The folders the Driver backup step made, by their names. Never a link or another folder: these get deleted when they are
# old, as administrator, and any program of yours can put something here.
function Get-DriverBackupFolders([string]$Root) {
    @(Get-ChildItem -LiteralPath $Root -Directory -ErrorAction SilentlyContinue | Where-Object {
        $_.Name -match '^\d{4}-\d{2}-\d{2}_\d{6}$' -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) })
}

# The backups in $Root, newest first: Name, Path, Bytes.
function Get-DriverBackups([string]$Root) {
    @(Get-DriverBackupFolders $Root | Sort-Object Name -Descending | ForEach-Object {
        $bytes = (Get-ChildItem -LiteralPath $_.FullName -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
        [pscustomobject]@{ Name = $_.Name; Path = $_.FullName; Bytes = [double]$bytes }
    })
}

# The backups to remove ($Backups newest first): beyond the newest $Keep, and once they add up to
# more than $MaxGB (0 = no limit). The newest is always kept.
function Select-OldDriverBackups($Backups, [int]$Keep, [double]$MaxGB) {
    $sum = 0; $i = 0
    foreach ($b in @($Backups)) {
        $sum += $b.Bytes
        if ($i -gt 0 -and ($i -ge $Keep -or ($MaxGB -gt 0 -and $sum -gt $MaxGB * 1GB))) { $b }
        $i++
    }
}

# Saves how many backups there are and their size to state\driver-backups.json, for the menu.
function Save-DriverBackupsState([string]$LogRoot, $Backups) {
    $b = @($Backups)
    $dir = Join-Path $LogRoot 'state'
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    [pscustomobject]@{ Count = $b.Count; Bytes = [double]($b | Measure-Object Bytes -Sum).Sum; Newest = $(if ($b.Count) { $b[0].Name }) } |
        ConvertTo-Json | Set-Content -LiteralPath (Join-Path $dir 'driver-backups.json') -Encoding UTF8
}

# ----- Old driver versions (steps\817-old-drivers.ps1) -----

# The third-party drivers in Windows' driver store (Get-WindowsDriver -Online objects) of which
# $Keep newer versions of the same driver are there too (the newest two stay: after a bad driver,
# Device Manager's Roll Back Driver needs the one before): Published (oemNN.inf, for pnputil), Name
# (its .inf), Provider, Class, Version, Date, Folder (in the store), Bytes. Oldest first per driver.
function Select-OldDrivers($Drivers, [int]$Keep = 2) {
    $groups = @($Drivers | Where-Object { $_.OriginalFileName } |
        Group-Object { "$($_.ProviderName)|$($_.ClassName)|$(Split-Path $_.OriginalFileName -Leaf)" })
    foreach ($g in $groups) {
        if ($g.Count -le $Keep) { continue }
        $sorted = @($g.Group | Sort-Object { ConvertTo-Version "$($_.Version)" }, { $_.Date })
        foreach ($d in $sorted[0..($sorted.Count - $Keep - 1)]) {
            $folder = Split-Path $d.OriginalFileName
            [pscustomobject]@{
                Published = "$($d.Driver)"; Name = Split-Path $d.OriginalFileName -Leaf; Provider = "$($d.ProviderName)"; Class = "$($d.ClassName)"
                Version = "$($d.Version)"; Date = $d.Date; Folder = $folder
                Bytes = [double]$(if ($d.PSObject.Properties['Bytes'] -and $null -ne $d.Bytes) { $d.Bytes } else { (Get-ChildItem -LiteralPath $folder -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum })
            }
        }
    }
}

# The old versions on this PC, for the menu. It takes a few seconds, and can't be stopped halfway ($Stop).
function Get-OldDrivers($Stop) {
    $all = @(Get-WindowsDriver -Online -ErrorAction Stop)
    if ($Stop -and $Stop.IsCancellationRequested) { return }
    Select-OldDrivers $all
}

# Removes a driver package from the store ('oemNN.inf'); Windows refuses while a device uses it.
# Returns $null when it worked, or why not.
function Remove-DriverPackage([string]$Published) {
    $out = @(pnputil /delete-driver $Published 2>&1 | ForEach-Object { "$_" })
    $code = $LASTEXITCODE
    $global:LASTEXITCODE = 0
    if ($code -eq 0) { return $null }
    $why = @($out | Where-Object { $_ -match '\S' -and $_ -notmatch '^Microsoft PnP Utility' }) -join ' '
    if ($why) { $why } else { "pnputil exit code $code" }
}

# The folders of the drivers to leave out of a driver backup with DriverBackupsSkipGraphics: the
# graphics drivers (class Display) and the add-on parts their makers install with them (software
# components and extensions from the same provider), as Get-WindowsDriver objects' folder names.
function Get-GraphicsDriverFolders($Drivers) {
    $makers = @($Drivers | Where-Object ClassName -eq 'Display' | ForEach-Object ProviderName | Select-Object -Unique)
    @($Drivers | Where-Object { $_.OriginalFileName -and ($_.ClassName -eq 'Display' -or ($_.ClassName -in 'SoftwareComponent', 'Extension' -and $makers -contains $_.ProviderName)) } |
        ForEach-Object { Split-Path (Split-Path $_.OriginalFileName) -Leaf } | Select-Object -Unique)
}

# ----- Graphics driver and BIOS (steps\815-drivers-firmware.ps1) -----

# Where to download a graphics driver, from the adapter's name; $null if the maker isn't known.
function Get-GraphicsDriverPage([string]$Adapter) {
    switch -Regex ($Adapter) {
        'NVIDIA'          { 'https://www.nvidia.com/en-us/drivers/' }
        'AMD|Radeon'      { 'https://www.amd.com/en/support/download/drivers.html' }
        'Intel'           { 'https://www.intel.com/content/www/us/en/support/detect.html' }
        'Qualcomm|Adreno' { 'https://www.qualcomm.com/support' }
        default           { $null }
    }
}

# Where to look for a newer BIOS: the PC maker's support page, or for a self-built PC the
# motherboard maker's; $null if neither is known.
function Get-BiosSupportPage([string]$Maker, [string]$BoardMaker) {
    foreach ($m in @($Maker, $BoardMaker)) {
        $page = switch -Regex ($m) {
            'Dell'                 { 'https://www.dell.com/support/home' }
            '^HP|Hewlett'          { 'https://support.hp.com/drivers' }
            'Lenovo'               { 'https://pcsupport.lenovo.com' }
            'ASUS'                 { 'https://www.asus.com/support/download-center/' }
            'Acer'                 { 'https://www.acer.com/support' }
            'Micro-Star|MSI'       { 'https://www.msi.com/support/download' }
            'Microsoft'            { 'https://support.microsoft.com/surface/download-drivers-and-firmware-for-surface' }
            'Gigabyte'             { 'https://www.gigabyte.com/Support' }
            'ASRock'               { 'https://www.asrock.com/support/' }
            'Samsung'              { 'https://www.samsung.com/support/' }
            'Razer'                { 'https://mysupport.razer.com' }
            'Framework'            { 'https://knowledgebase.frame.work' }
            default                { $null }
        }
        if ($page) { return $page }
    }
    $null
}

# The motherboard's own drivers among $Drivers (Win32_PnPSignedDriver): the chipset (the newest of
# AMD's or Intel's chipset parts: the chipset package installs them together), the wired and Wi-Fi
# network adapters and the onboard sound. Windows Update rarely brings newer ones; the board maker
# (or AMD, Intel, Realtek) does. (Intel dates its chipset files 1968 on purpose: those say nothing.) Each: @{ Kind; Name; Version; Date }.
function Select-BoardDrivers($Drivers) {
    $rows = @($Drivers | Where-Object { $_.DriverDate -and ([datetime]$_.DriverDate).Year -ge 2000 -and $_.DeviceName -and "$($_.DriverProviderName)" -notmatch '^Microsoft' })
    $chipset = @($rows | Where-Object { $_.DeviceClass -eq 'SYSTEM' -and "$($_.DriverProviderName) $($_.Manufacturer)" -match 'AMD|Advanced Micro|Intel' -and
        $_.DeviceName -match 'SMBus|PSP|GPIO|Chipset|Management Engine|Serial IO|I2C|PCI\b|Platform|Power Management|PPM' } |
        Sort-Object { [datetime]$_.DriverDate } -Descending | Select-Object -First 1)
    foreach ($c in $chipset) { [pscustomobject]@{ Kind = 'Chipset'; Name = "$($c.DeviceName)"; Version = "$($c.DriverVersion)"; Date = [datetime]$c.DriverDate } }
    $virtual = 'Virtual|VirtualBox|Hyper-V|VMware|VPN|TAP-|WAN Miniport|Loopback|Bluetooth|Npcap|WireGuard|Tailscale|ZeroTier|Wi-Fi Direct'
    foreach ($n in @($rows | Where-Object { $_.DeviceClass -eq 'NET' -and $_.DeviceName -notmatch $virtual -and $_.DeviceName -match 'Ethernet|GbE|LAN|Gigabit|Network|Controller|Wi-?Fi|Wireless|WLAN' })) {
        $kind = if ($n.DeviceName -match 'Wi-?Fi|Wireless|WLAN') { 'Wi-Fi' } else { 'Network (wired)' }
        [pscustomobject]@{ Kind = $kind; Name = "$($n.DeviceName)"; Version = "$($n.DriverVersion)"; Date = [datetime]$n.DriverDate }
    }
    # Onboard sound, not the graphics card's HDMI sound (that comes with its driver) or app devices.
    foreach ($a in @($rows | Where-Object { $_.DeviceClass -eq 'MEDIA' -and $_.DeviceName -match 'Realtek|High Definition Audio|USB Audio|Audio' -and
            $_.DeviceName -notmatch 'AMD High Definition|NVIDIA|Intel\(R\) Display|Streaming|Steam|Virtual|Voicemeeter|VB-Audio|Oculus|Sonar' })) {
        [pscustomobject]@{ Kind = 'Sound'; Name = "$($a.DeviceName)"; Version = "$($a.DriverVersion)"; Date = [datetime]$a.DriverDate }
    }
}

# What to do about drive encryption before changing something in the BIOS.
function Get-BitLockerAdvice {
    "If the drive is encrypted (BitLocker or 'Device encryption'), make sure you have the recovery key (https://aka.ms/myrecoverykey), then pause it in a terminal opened as administrator: manage-bde -protectors -disable $env:SystemDrive -RebootCount 3 (it comes back on after 3 restarts)."
}

# How to update the BIOS on a board from $Maker (the PC's or the board's maker), step by step:
# the lines to show under the warning about an old BIOS. $Model and $Version: the board and the
# BIOS version it has now, to look for on the maker's page.
function Get-BiosUpdateSteps([string]$Maker, [string]$Model, [string]$Version) {
    $tool = switch -Regex ($Maker) {
        'Gigabyte'       { @{ Name = 'Q-Flash'; Key = 'press End at startup, or pick Q-Flash in the BIOS'; Folder = 'the root of the stick' } }
        'ASUS'           { @{ Name = 'EZ Flash'; Key = 'press Del at startup, then Tool > EZ Flash'; Folder = 'the stick' } }
        'Micro-Star|MSI' { @{ Name = 'M-Flash'; Key = 'press Del at startup, then M-Flash'; Folder = 'the stick' } }
        'ASRock'         { @{ Name = 'Instant Flash'; Key = 'press F6 at startup, or pick Tool > Instant Flash in the BIOS'; Folder = 'the root of the stick' } }
        default          { $null }
    }
    $look = "Find $(if ($Model) { $Model } else { 'your board' }) on the maker's support page and open its BIOS downloads$(if ($Version) { " (you have $Version)" })."
    if (-not $tool) {
        # PC makers (Dell, HP, Lenovo, ...) ship BIOS updates as a program, or through their update app.
        return @(
            "  How to update it:"
            "    1. $look"
            '    2. Download the newest BIOS and read its notes: some need an older one first.'
            "    3. $(Get-BitLockerAdvice)"
            '    4. Plug in the charger (on a laptop), close everything, run it, and let the PC restart by itself - don''t turn it off.')
    }
    @(
        "  How to update it ($($tool.Name)):"
        "    1. $look"
        '    2. Read the notes of the newest one: some need an older one first, or a newer chipset driver.'
        "    3. Unzip it to a USB stick formatted FAT32, in $($tool.Folder)."
        '    4. Write down what you changed in the BIOS (XMP/EXPO memory speed, fan curves, boot order, Secure Boot, virtualization): an update puts it all back to the defaults.'
        "    5. $(Get-BitLockerAdvice)"
        "    6. Restart and open $($tool.Name): $($tool.Key). Pick the file and let it finish - don't turn the PC off."
        '    7. In the BIOS, load the defaults, then set back what you wrote down.')
}

# "1 year 3 months" / "8 months" / "20 days" for an age in days.
function Format-Age([int]$Days) {
    $years = [math]::Floor($Days / 365); $months = [math]::Floor(($Days % 365) / 30)
    if ($years) { "$years year$(if ($years -gt 1) { 's' })$(if ($months) { " $months month$(if ($months -gt 1) { 's' })" })" }
    elseif ($months) { "$months month$(if ($months -gt 1) { 's' })" }
    else { "$Days day$(if ($Days -ne 1) { 's' })" }
}
