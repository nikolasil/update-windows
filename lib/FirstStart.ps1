# The page shown the first time the menu opens on a PC: what a run does, and a few choices. Scheduled runs and
# the riskier parts stay off until they are chosen. A copy of the tool used before on this PC (made with git,
# say) is found, and its settings and reports can be brought over.

function Get-FirstStartMark([string]$Root) { Join-Path (Get-DataFolder $Root) 'update-logs\state\first-start.txt' }

function Save-FirstStartMark([string]$Root) {
    $mark = Get-FirstStartMark $Root
    New-Item -ItemType Directory -Force -Path (Split-Path $mark) | Out-Null
    Set-Content -LiteralPath $mark -Value (Get-AppVersion $Root) -Encoding UTF8
}

# True until the page has been answered, or a run has been made.
function Test-FirstStart([string]$Root) {
    -not (Test-Path -LiteralPath (Get-FirstStartMark $Root)) -and -not (Test-Path -LiteralPath (Join-Path (Get-DataFolder $Root) 'update-logs\history.csv'))
}

# The folder of another copy that this PC's scheduled runs or tray icon use, or $null.
function Get-OtherCopy([string]$Root) {
    $commands = @()
    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($task) { $commands += @($task.Actions | ForEach-Object { "`"$($_.Execute)`" $($_.Arguments)" }) }
    $tray = (Get-ShortcutPaths).Tray
    if (Test-Path -LiteralPath $tray) { try { $l = (New-Object -ComObject WScript.Shell).CreateShortcut($tray); $commands += "`"$($l.TargetPath)`" $($l.Arguments)" } catch { } }
    foreach ($c in $commands) {
        if ($c -notmatch '"([^"]+)\\(update\.ps1|Update Windows\.exe)"') { continue }
        $folder = $Matches[1]
        if ($folder -ne $Root.TrimEnd('\') -and (Test-Path -LiteralPath (Join-Path $folder 'update-logs'))) { return $folder }
    }
}

# Copies the other copy's settings and logs here; the originals stay. Throws when files couldn't be copied.
function Copy-OtherCopy([string]$From, [string]$Root) {
    $data = Get-DataFolder $Root
    New-Item -ItemType Directory -Force -Path $data | Out-Null
    $own = Join-Path $From 'settings.local.psd1'
    if (Test-Path -LiteralPath $own) { Copy-Item -LiteralPath $own -Destination (Get-LocalSettingsPath $Root) -Force }
    & robocopy.exe (Join-Path $From 'update-logs') (Join-Path $data 'update-logs') /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
    $code = $LASTEXITCODE; $global:LASTEXITCODE = 0
    if ($code -ge 8) { throw "some of the reports in $From could not be copied" }
}

# What the switches start as: off, or as the other copy has it, or this one had it already.
function Get-FirstStartChoices([string]$Root, [string]$Other) {
    # The schedule would run as the wrong account: it can't be switched on here then.
    $wrong = Test-OtherAccount
    $owner = Get-OtherTaskOwner   # another account's schedule does it for the whole PC
    $on = -not $wrong -and -not $owner -and [bool](Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue)
    if (-not $Other) {
        $c = @{ Schedule = $on; Owner = $owner; WrongAccount = $wrong; Tray = -not $wrong; Desktop = -not $wrong -and (Test-Shortcut 'Desktop'); Pip = $false; Bin = $false }
        $own = Get-LocalSettingsPath $Root
        if (Test-Path -LiteralPath $own) { $had = Read-Settings (Join-Path $Root 'settings.psd1') $own; $c.Pip = $had.UpgradeAllPipPackages; $c.Bin = $had.RecycleBinAgeDays -gt 0 }
        return $c
    }
    $had = Read-Settings (Join-Path $Root 'settings.psd1') (Join-Path $Other 'settings.local.psd1')
    @{ Schedule = $on; Owner = $owner; WrongAccount = $wrong; Tray = -not $wrong -and (Test-Shortcut 'Tray'); Desktop = -not $wrong -and (Test-Shortcut 'Desktop'); Pip = $had.UpgradeAllPipPackages; Bin = $had.RecycleBinAgeDays -gt 0 }
}

# The window: @{ Window; Bring, Schedule, Tray, Desktop, Pip, Bin (switches; Bring is $null without another copy); StartButton }.
function New-FirstStartForm([hashtable]$Choices, [hashtable]$Settings, [string]$Other, [switch]$Dark = (Test-DarkMode)) {
    $ui = New-UiWindow -Title 'Update Windows' -Width 700 -Height 660 -Dark:$Dark -Xaml @'
<Grid><Grid.RowDefinitions><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
  <ScrollViewer Style="{StaticResource PageScroll}"><StackPanel x:Name="Body" Margin="24,12,24,24">
    <TextBlock Style="{StaticResource Title}" Text="Welcome to Update Windows"/>
    <TextBlock Style="{StaticResource Lead}" Text="One run updates Windows and your apps, checks the PC's health and cleans up old temporary files. It makes a restore point first when Windows allows one, doesn't restart the PC unless you set it to, and writes a report of what it did. Nothing runs until you say so here or press Update everything."/>
  </StackPanel></ScrollViewer>
  <Border Grid.Row="1" Style="{StaticResource BarBorder}"><StackPanel x:Name="Bar" Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="24,12"/></Border>
</Grid>
'@
    # Following Windows' theme, unless told which one.
    $ui.Follow = -not $PSBoundParameters.ContainsKey('Dark')
    $ui.Bar = $ui.Window.FindName('Bar')
    $body = $ui.Window.FindName('Body')
    $add = {
        param([int]$Icon, [string]$Title, [string]$Help, [bool]$On)
        $card = New-UiCard -Icon $Icon -Title $Title -Help $Help -Switch
        $card.Button.IsChecked = $On
        [void]$body.Children.Add($card.Root)
        $card.Button
    }
    $ui.Bring = $null
    if ($Other) {
        [void]$body.Children.Add((New-UiHeading 'You used this tool before'))
        $ui.Bring = & $add 0xE8B7 'Bring over your settings and reports' "Copies them from $Other. The old folder stays as it is; delete it once you're happy with this one." $true
    }
    [void]$body.Children.Add((New-UiHeading 'Your choices'))
    $days = if (@($Settings.ScheduleDays).Count -ge 7) { 'day' } else { $Settings.ScheduleDays -join ', ' }
    $ui.Schedule = & $add 0xE787 'Run by itself' $(if ($Choices.WrongAccount) { Get-OtherAccountText }
        elseif ($Choices.Owner) { "$($Choices.Owner) already has this PC updated by itself. That is enough for the whole PC." }
        else { "Every $days at $($Settings.ScheduleTime), while you're signed in$(if ($Settings.ScheduleWakePC) { ', also when the PC sleeps (it wakes it)' }). A laptop has to be plugged in. It waits while you use the PC. Off: it only runs when you say so." }) $Choices.Schedule
    $ui.Schedule.IsEnabled = -not $Choices.WrongAccount -and -not $Choices.Owner
    $ui.Tray = & $add 0xEA8F 'Icon by the clock' 'Shows how the last run went, from now on and at every sign-in. Click it for a small panel.' $Choices.Tray
    $ui.Desktop = & $add 0xE8FC 'Desktop shortcut' 'Opens this program from the desktop. It is always in the Start menu.' $Choices.Desktop
    if ($Choices.WrongAccount) { $ui.Tray.IsEnabled = $false; $ui.Desktop.IsEnabled = $false }
    [void]$body.Children.Add((New-UiHeading 'Only if you want'))
    $ui.Pip = & $add 0xE7B8 'Update all Python packages' "For programmers: newer packages can break a project that needs older ones. Off: only pip, Python's installer." $Choices.Pip
    $ui.Bin = & $add 0xE74D 'Empty old things from the Recycle Bin' 'Deletes what you threw away more than 30 days ago, for good. Off: the Recycle Bin is left alone.' $Choices.Bin
    $end = New-UiText 'You can change all of this later: the schedule, the icon and the shortcut under This tool, the rest in Settings. Each run also gets the newest version of Update Windows, unless you turn that off there.' 'Caption'
    $end.Margin = '0,8,0,0'
    [void]$body.Children.Add($end)
    $ui.StartButton = Add-UiBarButton $ui 'Continue' -Accent
    $ui.StartButton.IsDefault = $true
    $ui.CloseButton = Add-UiBarButton $ui 'Not now'
    $ui.CloseButton.IsCancel = $true
    $ui
}

# Does what was chosen ($Choices: Bring, Schedule, Tray, Desktop, Pip, Bin); needs admin rights for the schedule.
function Set-FirstStart([string]$Root, [hashtable]$Choices, [string]$Other) {
    if ($Other) {
        # The old tray icon makes way for this one (they show the same icon, and only one runs).
        foreach ($p in Get-ScriptProcesses (Join-Path $Other 'update.ps1')) { Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue }
        if ($Choices.Bring) { Copy-OtherCopy $Other $Root }
    }
    New-Item -ItemType Directory -Force -Path (Get-DataFolder $Root) | Out-Null
    $main = Join-Path $Root 'settings.psd1'; $local = Get-LocalSettingsPath $Root
    $base = Read-Settings $main $null
    $values = Read-Settings $main $local
    $values.UpgradeAllPipPackages = [bool]$Choices.Pip
    if (-not $Choices.Bin) { $values.RecycleBinAgeDays = 0 } elseif ($values.RecycleBinAgeDays -le 0) { $values.RecycleBinAgeDays = 30 }
    if ($Other -and -not $Choices.Bring -and $Choices.Schedule) {   # when the page said it would run
        $had = Read-Settings $main (Join-Path $Other 'settings.local.psd1')
        foreach ($k in 'ScheduleDays', 'ScheduleTime') { $values[$k] = $had[$k] }
    }
    [void](Save-LocalSettings $local $values $base)

    if ($Choices.Schedule) { Register-UpdateTask (Join-Path $Root 'update.ps1') $values } elseif (-not (Get-OtherTaskOwner)) { [void](Unregister-UpdateTask) }
    if ($Choices.Tray) { Set-Shortcut 'Tray' $Root } else { Set-Shortcut 'Tray' $Root -Remove }
    if ($Other -and $Choices.Desktop) {   # one that opens the other copy makes way
        $shared = (Get-ShortcutPaths).Shared
        if ($shared) { Remove-Item -LiteralPath $shared -Force -ErrorAction SilentlyContinue }
        Set-Shortcut 'Desktop' $Root
    } elseif ([bool]$Choices.Desktop -ne (Test-Shortcut 'Desktop')) { Set-Shortcut 'Desktop' $Root -Remove:(-not $Choices.Desktop) }

    Save-FirstStartMark $Root
}

# Shows the page. True once it's answered; False for "Not now" (it comes again next time).
function Show-FirstStart([string]$Root) {
    $other = Get-OtherCopy $Root
    $settings = Read-Settings (Join-Path $Root 'settings.psd1') $(if ($other) { Join-Path $other 'settings.local.psd1' })
    $ui = New-FirstStartForm (Get-FirstStartChoices $Root $other) $settings $other
    $ui.Answered = $false
    Add-UiHandler $ui.StartButton 'Click' {
        if ($other -and (Test-RunInProgress)) { Show-MenuMessage $ui 'A run is going on. Continue once it has finished.'; return }
        $ui.StartButton.Content = 'One moment...'
        Set-UiBusy $ui $true
        try {
            Set-FirstStart $Root @{ Bring = [bool]($ui.Bring -and $ui.Bring.IsChecked); Schedule = [bool]$ui.Schedule.IsChecked; Tray = [bool]$ui.Tray.IsChecked; Desktop = [bool]$ui.Desktop.IsChecked; Pip = [bool]$ui.Pip.IsChecked; Bin = [bool]$ui.Bin.IsChecked } $other
            $ui.Answered = $true
        } finally { Set-UiBusy $ui $false; $ui.StartButton.Content = 'Continue' }
        $ui.Window.Close()
    } 'First start'
    [void](Show-UiWindow $ui)
    $ui.Answered
}
