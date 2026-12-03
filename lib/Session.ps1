# Everything about the run as a whole: admin rights, settings, the single-run lock,
# keeping the PC awake, the checks before starting, and the end-of-run notification.

function Test-IsAdmin {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

# Starts update.ps1 again as administrator with the same options.
function Restart-Elevated([string]$ScriptPath, [string[]]$Only, [string[]]$Skip) {
    $argList = "-NoProfile -ExecutionPolicy Bypass -File `"$ScriptPath`""
    if ($Only) { $argList += " -Only `"$($Only -join ',')`"" }
    if ($Skip) { $argList += " -Skip `"$($Skip -join ',')`"" }
    Start-Process powershell -Verb RunAs -ArgumentList $argList
}

# "-Only a,b" can arrive as one string through update.cmd, so split on commas.
function Split-StepPatterns([string[]]$Value) {
    @($Value | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

# Default settings. settings.psd1 overrides any of them; document new ones there too.
function Get-DefaultSettings {
    @{
        LogRetentionMonths    = 6
        TempFileAgeDays       = 7
        RestorePointMaxGB     = 5
        MinFreeSpaceGB        = 10
        StepTimeoutMinutes    = 60
        StepTimeouts          = @{}
        DisabledSteps         = @()
        UpgradeAllPipPackages = $true
        UpgradeNodeToLts      = $true
        Notifications         = $true
        SuggestNewSteps       = $true
        IgnoredSuggestions    = @()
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

# Returns a list of problems that make running pointless (no internet, disk nearly full).
function Test-Preflight([hashtable]$Settings) {
    $problems = @()
    $oldPref = $ProgressPreference; $ProgressPreference = 'SilentlyContinue'
    try {
        # Windows' own connectivity check address.
        $r = Invoke-WebRequest 'http://www.msftconnecttest.com/connecttest.txt' -UseBasicParsing -TimeoutSec 15
        if ($r.Content -notmatch 'Microsoft Connect Test') {
            $problems += 'The internet connection looks blocked (sign-in page or proxy?).'
        }
    } catch {
        $problems += "No internet connection ($($_.Exception.Message))."
    } finally { $ProgressPreference = $oldPref }

    $freeGB = [math]::Round((Get-PSDrive $env:SystemDrive.TrimEnd(':')).Free / 1GB, 1)
    if ($freeGB -lt $Settings.MinFreeSpaceGB) {
        $problems += "Only $freeGB GB free on $env:SystemDrive (need $($Settings.MinFreeSpaceGB) GB). Free up space, or lower MinFreeSpaceGB in settings.psd1."
    }
    $problems
}

# Shows a Windows notification. Never fails the run if notifications are unavailable.
function Show-Toast([string]$Title, [string]$Body) {
    try {
        $null = [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
        $null = [Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]
        $t = [Security.SecurityElement]::Escape($Title)
        $b = [Security.SecurityElement]::Escape($Body)
        $xml = New-Object Windows.Data.Xml.Dom.XmlDocument
        $xml.LoadXml("<toast><visual><binding template=`"ToastGeneric`"><text>$t</text><text>$b</text></binding></visual></toast>")
        # Shown as coming from Windows PowerShell.
        $appId = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
        [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($appId).Show(
            [Windows.UI.Notifications.ToastNotification]::new($xml))
    } catch {
        Write-Host "(Couldn't show a notification: $_)"
    }
}
