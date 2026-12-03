# Everything about the run as a whole: admin rights, settings, the single-run lock,
# keeping the PC awake, the checks before starting, and the end-of-run notification.

function Test-IsAdmin {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

# Starts update.ps1 again as administrator with the same options.
function Restart-Elevated([string]$ScriptPath, [string[]]$Only, [string[]]$Skip, [switch]$Unattended) {
    $argList = "-NoProfile -ExecutionPolicy Bypass -File `"$ScriptPath`""
    if ($Only) { $argList += " -Only `"$($Only -join ',')`"" }
    if ($Skip) { $argList += " -Skip `"$($Skip -join ',')`"" }
    if ($Unattended) { $argList += ' -Unattended' }
    Start-Process powershell -Verb RunAs -ArgumentList $argList
}

# "-Only a,b" can arrive as one string through update.cmd, so split on commas.
function Split-StepPatterns([string[]]$Value) {
    @($Value | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

# Waits for Enter, except in an unattended run (nobody is there to press it).
function Wait-ForUser([string]$Prompt) {
    if (-not $Run.Unattended) { Read-Host $Prompt | Out-Null }
}

# Default settings. settings.psd1 overrides any of them; document new ones there too.
function Get-DefaultSettings {
    @{
        LogRetentionMonths       = 6
        TempFileAgeDays          = 7
        RecycleBinAgeDays        = 30
        ClearPackageCaches       = $true
        RestorePointMaxGB        = 5
        MinFreeSpaceGB           = 10
        RequireACPower           = $false
        MinBatteryPercent        = 50
        AllowMeteredConnection   = $false
        CancelIfRestartPending   = $false
        StepTimeoutMinutes       = 60
        StepTimeouts             = @{}
        DisabledSteps            = @()
        WingetExclude            = @()
        UpgradeAllPipPackages    = $true
        UpgradeNodeToLts         = $true
        SystemFileCheckEveryDays = 30
        Notifications            = $true
        SuggestNewSteps          = $true
        IgnoredSuggestions       = @()
    }
}

# Returns the defaults merged with settings.psd1 (if it exists and can be read).
function Read-Settings([string]$Path) {
    $settings = Get-DefaultSettings
    if (-not (Test-Path -LiteralPath $Path)) { return $settings }
    try {
        $fromFile = Import-PowerShellDataFile -LiteralPath $Path
    } catch {
        Write-Host "Couldn't read $(Split-Path $Path -Leaf) ($_) - using the default settings." -ForegroundColor Yellow
        return $settings
    }
    foreach ($k in $fromFile.Keys) {
        if ($settings.ContainsKey($k)) { $settings[$k] = $fromFile[$k] }
        else { Write-Host "$(Split-Path $Path -Leaf): unknown setting '$k' ignored." -ForegroundColor Yellow }
    }
    $settings
}

# Only one run at a time: two runs would block each other's installers.
function Enter-SingleRun {
    $script:runMutex = New-Object System.Threading.Mutex($false, 'Global\UpdateWindowsScript')
    try { return $script:runMutex.WaitOne(0) }
    catch {
        # The previous run crashed without releasing the lock; it's ours now.
        if ($_.Exception.InnerException -is [System.Threading.AbandonedMutexException]) { return $true }
        throw
    }
}

function Exit-SingleRun {
    if ($script:runMutex) { $script:runMutex.ReleaseMutex(); $script:runMutex.Dispose(); $script:runMutex = $null }
}

# Keeps the PC from sleeping while the script runs (the display may still turn off).
function Start-KeepAwake {
    if (-not ('Win32.Power' -as [type])) {
        Add-Type -Namespace Win32 -Name Power -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint esFlags);'
    }
    $ES_CONTINUOUS = [uint32]2147483648; $ES_SYSTEM_REQUIRED = [uint32]1
    [void][Win32.Power]::SetThreadExecutionState($ES_CONTINUOUS -bor $ES_SYSTEM_REQUIRED)
}

function Stop-KeepAwake {
    if ('Win32.Power' -as [type]) { [void][Win32.Power]::SetThreadExecutionState([uint32]2147483648) }
}

# Facts about the PC that decide whether a run makes sense. Test-Preflight judges them;
# the tests pass in made-up values instead.
function Get-PreflightState {
    $state = @{
        Internet          = $null   # $null = OK, otherwise what's wrong
        FreeGB            = [math]::Round((Get-PSDrive $env:SystemDrive.TrimEnd(':')).Free / 1GB, 1)
        HasBattery        = $false
        OnBattery         = $false
        BatteryPercent    = 100
        Metered           = $false
        RestartPending    = Test-RestartPending
        UpdateServiceOff  = $false
        InstallerRunning  = $false
    }

    $oldPref = $ProgressPreference; $ProgressPreference = 'SilentlyContinue'
    try {
        # Windows' own connectivity check address.
        $r = Invoke-WebRequest 'http://www.msftconnecttest.com/connecttest.txt' -UseBasicParsing -TimeoutSec 15
        if ($r.Content -notmatch 'Microsoft Connect Test') { $state.Internet = 'blocked' }
    } catch {
        $state.Internet = $_.Exception.Message
    } finally { $ProgressPreference = $oldPref }

    try {
        Add-Type -AssemblyName System.Windows.Forms
        $power = [System.Windows.Forms.SystemInformation]::PowerStatus
        $state.HasBattery = $power.BatteryChargeStatus -ne [System.Windows.Forms.BatteryChargeStatus]::NoSystemBattery
        if ($state.HasBattery) {
            $state.OnBattery = $power.PowerLineStatus -eq [System.Windows.Forms.PowerLineStatus]::Offline
            $state.BatteryPercent = [int]($power.BatteryLifePercent * 100)
        }
    } catch { }

    try {
        $null = [Windows.Networking.Connectivity.NetworkInformation, Windows.Networking.Connectivity, ContentType = WindowsRuntime]
        $conn = [Windows.Networking.Connectivity.NetworkInformation]::GetInternetConnectionProfile()
        if ($conn) { $state.Metered = "$($conn.GetConnectionCost().NetworkCostType)" -notin 'Unrestricted', 'Unknown' }
    } catch { }

    $wu = Get-Service wuauserv -ErrorAction SilentlyContinue
    $state.UpdateServiceOff = [bool]($wu -and "$($wu.StartType)" -eq 'Disabled')

    # Held by Windows Installer while an MSI installation is running.
    $m = $null
    if ([System.Threading.Mutex]::TryOpenExisting('Global\_MSIExecute', [ref]$m)) { $state.InstallerRunning = $true; $m.Dispose() }
    $state
}

# Problems cancel the run; warnings are shown and the run goes on.
function Test-Preflight([hashtable]$Settings, [hashtable]$State = (Get-PreflightState)) {
    $problems = @(); $warnings = @()

    if ($State.Internet -eq 'blocked') { $problems += 'The internet connection looks blocked (sign-in page or proxy?).' }
    elseif ($State.Internet) { $problems += "No internet connection ($($State.Internet))." }

    if ($State.FreeGB -lt $Settings.MinFreeSpaceGB) {
        $problems += "Only $($State.FreeGB) GB free on $env:SystemDrive (need $($Settings.MinFreeSpaceGB) GB). Free up space, or lower MinFreeSpaceGB in settings.psd1."
    }

    if ($State.OnBattery) {
        if ($Settings.RequireACPower) {
            $problems += 'Running on battery. Plug in the charger, or set RequireACPower = $false in settings.psd1.'
        } elseif ($State.BatteryPercent -lt $Settings.MinBatteryPercent) {
            $problems += "Battery at $($State.BatteryPercent)% (need $($Settings.MinBatteryPercent)% when not plugged in). Plug in the charger, or lower MinBatteryPercent in settings.psd1."
        } else {
            $warnings += "Running on battery ($($State.BatteryPercent)%). Keep the charger nearby - Windows updates can take a while."
        }
    }

    if ($State.Metered) {
        if ($Settings.AllowMeteredConnection) { $warnings += 'The connection is metered - updates can download several GB.' }
        else { $problems += 'The connection is metered (e.g. a phone hotspot). Updates can download several GB. Set AllowMeteredConnection = $true in settings.psd1 to run anyway.' }
    }

    if ($State.RestartPending) {
        if ($Settings.CancelIfRestartPending) { $problems += 'A restart is pending from earlier updates. Restart first, or set CancelIfRestartPending = $false in settings.psd1.' }
        else { $warnings += 'A restart is pending from earlier updates - some updates may wait until after it.' }
    }

    if ($State.UpdateServiceOff) { $warnings += 'The Windows Update service is disabled, so the Windows Update step will fail.' }
    if ($State.InstallerRunning) { $warnings += 'Another installation is running - some installers may wait for it or fail.' }

    @{ Problems = $problems; Warnings = $warnings }
}

# Toast XML. $OpenPath (optional): a file that opens when the notification is clicked.
function New-ToastXml([string]$Title, [string]$Body, [string]$OpenPath) {
    $t = [Security.SecurityElement]::Escape($Title)
    $b = [Security.SecurityElement]::Escape($Body)
    if ($OpenPath) {
        $uri = [Security.SecurityElement]::Escape(([Uri]$OpenPath).AbsoluteUri)
        "<toast activationType=`"protocol`" launch=`"$uri`"><visual><binding template=`"ToastGeneric`"><text>$t</text><text>$b</text></binding></visual>" +
        "<actions><action content=`"Open report`" activationType=`"protocol`" arguments=`"$uri`"/></actions></toast>"
    } else {
        "<toast><visual><binding template=`"ToastGeneric`"><text>$t</text><text>$b</text></binding></visual></toast>"
    }
}

# Shows a Windows notification. Never fails the run if notifications are unavailable.
function Show-Toast([string]$Title, [string]$Body, [string]$OpenPath) {
    try {
        $null = [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
        $null = [Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]
        $xml = New-Object Windows.Data.Xml.Dom.XmlDocument
        $xml.LoadXml((New-ToastXml $Title $Body $OpenPath))
        # Shown as coming from Windows PowerShell.
        $appId = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
        [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($appId).Show(
            [Windows.UI.Notifications.ToastNotification]::new($xml))
    } catch {
        Write-Host "(Couldn't show a notification: $_)"
    }
}
