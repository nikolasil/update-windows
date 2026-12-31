# The tray icon (tray.cmd, update.ps1 -Tray): a mark by the clock showing how the last run went - a green
# circle with a tick (all OK), a yellow triangle (warnings), a red square with a cross (a step failed), a
# blue arrow going round (a run is going on), a grey ring (no runs yet). A click on it, left or right,
# opens a small panel in the windows' look (lib\Ui.ps1): how the PC is, and what you do most.
# The tray runs without admin rights and for days: the panel is one window, made at the first click (that
# loads WPF) and hidden and shown again after that.
# Shortcuts (the menu's This tool page): "Update Windows" on the desktop, and the tray icon at sign-in.

$TrayShortcutName = 'Update Windows tray.lnk'
$DesktopShortcutName = 'Update Windows.lnk'

# True while an update run is going on (it holds the lock from Enter-SingleRun in lib\Session.ps1).
function Test-RunInProgress([string]$LockName = 'Global\UpdateWindowsScript') {
    $m = $null
    try {
        if ([Threading.Mutex]::TryOpenExisting($LockName, [ref]$m)) { $m.Dispose(); return $true }
        $false
    } catch [UnauthorizedAccessException] {
        $true   # it exists, made by the run as administrator
    } catch { $false }
}

# ----- The icon -----

# A tray tooltip holds at most 63 characters; more would be an error.
function Limit-TrayText([string]$Text) { if ($Text.Length -gt 63) { $Text.Substring(0, 60).TrimEnd() + '...' } else { $Text } }

# What the icon shows: @{ Color = 'green' | 'yellow' | 'red' | 'blue' | 'gray'; Text (the tooltip) }.
# $Progress: the run's progress (Get-RunProgress), for the tooltip while it goes on.
# $Health: the last health score (0-100), shown after how the run went.
function Get-TrayStatus($History, [bool]$Running, $Progress = $null, $Health = $null) {
    if ($Running) {
        if (-not $Progress) { return @{ Color = 'blue'; Text = 'Update Windows: a run is going on...' } }
        return @{ Color = 'blue'; Text = Limit-TrayText "Update Windows: running`nStep $($Progress.Number) of $($Progress.Total)`n$($Progress.Step)" }
    }
    $steps = @(Get-LastRunRows $History)
    if (-not $steps.Count) { return @{ Color = 'gray'; Text = 'Update Windows: no runs yet' } }
    $last = $steps[0].Run
    $failed = @($steps | Where-Object { $_.Status -like 'FAILED*' })
    $warned = @($steps | Where-Object { $_.Status -like '*warnings*' })
    $color = if ($failed.Count) { 'red' } elseif ($warned.Count) { 'yellow' } else { 'green' }
    $what = if ($failed.Count) { "$($failed.Count) failed" } elseif ($warned.Count) { "$($warned.Count) with warnings" } else { 'all OK' }
    # With the health score it's the first line (there's no room for both).
    @{ Color = $color; Text = Limit-TrayText "$(if ($null -ne $Health) { "PC health $Health/100" } else { 'Update Windows' })`nLast run $last`n$what" }
}

# Whether the taskbar is dark: a setting of its own, apart from the apps' (Test-DarkMode).
function Test-TaskbarDark {
    [Microsoft.Win32.Registry]::GetValue('HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize', 'SystemUsesLightTheme', $null) -ne 1
}

# The icon's picture at a size in pixels, for a dark or a light taskbar. Each status has a shape of its
# own, so it doesn't take colours to tell them apart. Drawn at its real size: a scaled one is blurry.
function New-StatusImage([string]$Color, [int]$Size = 16, [switch]$Dark) {
    $ui = { param([string]$Name) [Drawing.ColorTranslator]::FromHtml((Get-UiColor $Name -Dark:$Dark)) }
    $fill = & $ui $(switch ($Color) { 'green' { 'Good' } 'yellow' { 'Warning' } 'red' { 'Bad' } 'blue' { 'Accent' } default { 'Text2' } })
    $k = $Size / 16.0
    $bmp = New-Object Drawing.Bitmap $Size, $Size
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.PixelOffsetMode = 'Half'
    $brush = New-Object Drawing.SolidBrush $fill
    $markBrush = New-Object Drawing.SolidBrush (& $ui 'OnAccent')
    $mark = New-Object Drawing.Pen (& $ui 'OnAccent'), ([single](1.9 * $k))
    $line = New-Object Drawing.Pen $fill, ([single](2 * $k))
    foreach ($p in $mark, $line) { $p.StartCap = 'Round'; $p.EndCap = 'Round'; $p.LineJoin = 'Round' }
    $at = { param([double[]]$Numbers) , [Drawing.PointF[]]@(for ($i = 0; $i -lt $Numbers.Count; $i += 2) { New-Object Drawing.PointF ([single]($Numbers[$i] * $k)), ([single]($Numbers[$i + 1] * $k)) }) }
    try {
        switch ($Color) {
            'green' {
                $g.FillEllipse($brush, [single](0.5 * $k), [single](0.5 * $k), [single](15 * $k), [single](15 * $k))
                $g.DrawLines($mark, (& $at 4.6, 8.3, 7.1, 10.8, 11.5, 5.6))
            }
            'yellow' {
                # The pen rounds the corners. The lower edge is on a whole pixel, so it's sharp.
                $base = [math]::Round(15 * $k) / $k - 1
                $points = & $at 8, 2, 14.6, $base, 1.4, $base
                $g.FillPolygon($brush, $points); $g.DrawPolygon($line, $points)
                # Whole pixels, so the mark is sharp.
                $w = 2 * [math]::Floor($Size / 16); $x = ($Size - $w) / 2
                $top = [math]::Round(5 * $k); $dot = [math]::Round(11.4 * $k)
                $g.FillRectangle($markBrush, [single]$x, [single]$top, [single]$w, [single]([math]::Round(10.1 * $k) - $top))
                $g.FillRectangle($markBrush, [single]$x, [single]$dot, [single]$w, [single]$w)
            }
            'red' {
                # Its sides are on whole pixels too.
                $edge = [math]::Round($k); $round = 5 * $k; $far = $Size - $edge - $round
                $path = New-Object Drawing.Drawing2D.GraphicsPath
                foreach ($c in @($edge, $edge, 180), @($far, $edge, 270), @($far, $far, 0), @($edge, $far, 90)) { $path.AddArc([single]$c[0], [single]$c[1], [single]$round, [single]$round, $c[2], 90) }
                $path.CloseFigure(); $g.FillPath($brush, $path); $path.Dispose()
                $g.DrawLines($mark, (& $at 5.2, 5.2, 10.8, 10.8)); $g.DrawLines($mark, (& $at 10.8, 5.2, 5.2, 10.8))
            }
            'blue' {
                $line.Width = [single](2.2 * $k); $line.EndCap = 'Flat'
                $g.DrawArc($line, [single](2 * $k), [single](2 * $k), [single](12 * $k), [single](12 * $k), 20, 285)
                $g.FillPolygon($brush, (& $at 8.6, 5.9, 15, 6.6, 14.4, 0.4))
            }
            default {
                $line.Width = [single](1.6 * $k)
                $g.DrawEllipse($line, [single](1.5 * $k), [single](1.5 * $k), [single](13 * $k), [single](13 * $k))
                $h = 2 * [math]::Floor($Size / 16); $y = ($Size - $h) / 2
                $g.FillRectangle($brush, [single][math]::Round(5 * $k), [single]$y, [single]($Size - 2 * [math]::Round(5 * $k)), [single]$h)
            }
        }
    } finally { foreach ($d in $brush, $markBrush, $mark, $line, $g) { $d.Dispose() } }
    $bmp
}

# The picture as an icon. Made as an .ico in memory: the icon then frees its handle when it's disposed (one
# from GetHicon wouldn't, and the tray makes new ones for days).
function New-StatusIcon([string]$Color, [int]$Size = 16, [switch]$Dark) {
    $bmp = New-StatusImage $Color $Size -Dark:$Dark
    $ico = New-Object IO.MemoryStream
    try {
        $all = $bmp.LockBits((New-Object Drawing.Rectangle 0, 0, $Size, $Size), 'ReadOnly', 'Format32bppArgb')
        $pixels = New-Object byte[] ($all.Stride * $Size)
        [Runtime.InteropServices.Marshal]::Copy($all.Scan0, $pixels, 0, $pixels.Length)
        $bmp.UnlockBits($all)
        $mask = New-Object byte[] ([math]::Ceiling($Size / 32) * 4 * $Size)   # the see-through parts are in the pixels
        $w = New-Object IO.BinaryWriter $ico
        foreach ($n in 0, 1, 1) { $w.Write([uint16]$n) }                      # an icon file with one picture:
        foreach ($n in $Size, $Size, 0, 0) { $w.Write([byte]$n) }             # its size,
        foreach ($n in 1, 32) { $w.Write([uint16]$n) }                        # its colours,
        foreach ($n in (40 + $pixels.Length + $mask.Length), 22) { $w.Write([uint32]$n) }   # and where it is
        foreach ($n in 40, $Size, (2 * $Size)) { $w.Write([uint32]$n) }       # the picture, as a bitmap
        foreach ($n in 1, 32) { $w.Write([uint16]$n) }
        foreach ($n in 0, $pixels.Length, 0, 0, 0, 0) { $w.Write([uint32]$n) }
        for ($y = $Size - 1; $y -ge 0; $y--) { $w.Write($pixels, $y * $all.Stride, $all.Stride) }   # from the bottom up
        $w.Write($mask); $w.Flush()
        $ico.Position = 0
        New-Object Drawing.Icon $ico, $Size, $Size
    } finally { $bmp.Dispose(); $ico.Dispose() }
}

# ----- What the panel says -----

# The panel's Tools: the main window opens with that one (update.ps1 -Window <Action>). Label and
# Icon are the menu's own (Get-MenuItems).
function Get-TrayWindows {
    $items = @(Get-MenuItems $false)
    $helps = [ordered]@{
        Biggest = "A drive's 200 biggest files"
        Duplicates = 'Files stored more than once, to clear out'
        UnusedApps = "Apps you haven't opened in a while"
        Startup = 'A switch for everything that starts by itself'
        OldDrivers = 'Left behind by newer ones, to remove'
        Logs = 'What each step of a run wrote'
        RestorePoints = 'Moments Windows can be taken back to'
    }
    foreach ($action in $helps.Keys) {
        $item = $items | Where-Object { $_.Action -eq $action } | Select-Object -First 1
        [pscustomobject]@{ Label = $item.Title; Action = $action; Icon = $item.Icon; Help = $helps[$action] }
    }
}

# The scheduled runs: @{ On ($null: Windows doesn't say); Next (a date, or $null) }. Asked of Task
# Scheduler directly: Get-ScheduledTask loads a lot for one date.
function Get-TraySchedule([string]$Name = $TaskName) {
    try {
        $service = New-Object -ComObject Schedule.Service
        $service.Connect()
        $task = $service.GetFolder('\').GetTask($Name)
        $next = [datetime]$task.NextRunTime
        @{ On = [bool]$task.Enabled; Next = $(if ($task.Enabled -and $next.Year -gt 2000) { $next }) }
    } catch [IO.FileNotFoundException] { @{ On = $false; Next = $null } }
    catch { @{ On = $null; Next = $null } }
}

# What the icon shows, and with -Panel what the panel does too: Running, Progress, Stopping, History, Last (its newest run),
# Health (the saved score), Dashboard (Get-DashboardData), Schedule (Get-TraySchedule), Report and HistoryPage
# (whether there are any), Admin (whether the tray itself is admin), SignIn (whether it starts at sign-in).
# $Cache keeps the history until history.csv changes: this is called every few seconds.
function Get-TrayData([hashtable]$Cache = @{}, [switch]$Panel) {
    $file = Get-Item -LiteralPath (Get-HistoryPath) -ErrorAction SilentlyContinue
    $stamp = if ($file) { "$($file.LastWriteTimeUtc.Ticks) $($file.Length) $((Get-Date).Date.Ticks)" } else { 'none' }
    if ($Cache.Stamp -ne $stamp) {
        $Cache.History = @(Get-RunHistory); $Cache.Last = @(Get-LastRunRows $Cache.History); $Cache.Dashboard = $null
        $Cache.Stamp = $stamp   # last: a file that couldn't be read is read again next time
    }
    $running = Test-RunInProgress
    $data = @{
        Running = $running; Progress = $(if ($running) { Get-RunProgress $Run.LogRoot }); History = $Cache.History; Last = $Cache.Last
        Health = (Get-SavedHealthScore $Run.LogRoot).Score
    }
    if (-not $Panel) { return $data }
    if (-not $Cache.Dashboard) { $Cache.Dashboard = Get-DashboardData $Run.LogRoot $Cache.History @() $Run.Settings }
    if (-not $Cache.ScheduleAt -or [math]::Abs(((Get-Date) - $Cache.ScheduleAt).TotalSeconds) -ge 30) { $Cache.Schedule = Get-TraySchedule; $Cache.ScheduleAt = Get-Date }
    $data.Dashboard = $Cache.Dashboard; $data.Schedule = $Cache.Schedule
    $data.Stopping = $running -and (Test-StopRequested)
    $data.Report = [bool](Get-LastReportPath $Run.LogRoot)
    $data.HistoryPage = Test-Path -LiteralPath (Join-Path $Run.LogRoot 'History.html')
    $data.Admin = Test-IsAdmin; $data.SignIn = Test-Shortcut 'Tray'
    $data
}

# ----- The panel -----

# The panel: @{ Window; Buttons (key -> what to click); Helps (key -> its line of text); Mark, Headline,
# Health, LastRun, NextRun, Start (the two main buttons), Going (the run going on), ..., Tools }.
# Set-TrayPanel fills it in, Show-TrayPanel shows it.
function New-TrayPanel([switch]$Dark = (Test-DarkMode)) {
    $theme = @{}; if ($PSBoundParameters.ContainsKey('Dark')) { $theme.Dark = $Dark }
    $ui = New-UiWindow -Title 'Update Windows' -Width 360 -Height 600 -MinWidth 0 -MinHeight 0 @theme -Xaml @'
<Grid x:Name="Panel" Background="{DynamicResource Card}" Focusable="True" KeyboardNavigation.IsTabStop="False" KeyboardNavigation.TabNavigation="Cycle">
  <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
  <Grid Margin="16,16,16,14">
    <Grid.ColumnDefinitions><ColumnDefinition Width="36"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
    <TextBlock x:Name="Mark" Style="{StaticResource Icon}" FontSize="20" VerticalAlignment="Top" Margin="0,2,0,0"/>
    <StackPanel Grid.Column="1">
      <TextBlock x:Name="Headline" FontSize="16" FontWeight="SemiBold" LineHeight="22" TextWrapping="Wrap" AutomationProperties.LiveSetting="Polite"/>
      <Grid Margin="0,6,0,0"><Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
        <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
        <TextBlock Text="PC health" Style="{StaticResource Caption}" Margin="0,1,14,1"/><TextBlock x:Name="Health" Grid.Column="1" Style="{StaticResource Caption}" Foreground="{DynamicResource Text}" Margin="0,1"/>
        <TextBlock Grid.Row="1" Text="Last run" Style="{StaticResource Caption}" Margin="0,1,14,1"/><TextBlock x:Name="LastRun" Grid.Row="1" Grid.Column="1" Style="{StaticResource Caption}" Foreground="{DynamicResource Text}" Margin="0,1"/>
        <TextBlock Grid.Row="2" Text="Next run" Style="{StaticResource Caption}" Margin="0,1,14,1"/><TextBlock x:Name="NextRun" Grid.Row="2" Grid.Column="1" Style="{StaticResource Caption}" Foreground="{DynamicResource Text}" Margin="0,1"/>
      </Grid>
    </StackPanel>
  </Grid>
  <Grid Grid.Row="1" Margin="16,0,16,14">
    <StackPanel x:Name="Start"/>
    <StackPanel x:Name="Going" Visibility="Collapsed">
      <TextBlock x:Name="Step" TextWrapping="Wrap" LineHeight="20"/>
      <ProgressBar x:Name="Progress" Margin="0,8,0,12" AutomationProperties.Name="Steps done"/>
    </StackPanel>
  </Grid>
  <Border Grid.Row="2" BorderBrush="{DynamicResource Divider}" BorderThickness="0,1,0,0">
    <ScrollViewer x:Name="Scroll" VerticalScrollBarVisibility="Auto" Focusable="False"><StackPanel x:Name="Rows" Margin="4"/></ScrollViewer>
  </Border>
  <Border Grid.Row="3" Background="{DynamicResource Window}" BorderBrush="{DynamicResource Divider}" BorderThickness="0,1,0,0"><StackPanel x:Name="Bottom" Margin="4,2"/></Border>
</Grid>
'@
    $w = $ui.Window
    foreach ($n in 'Panel', 'Mark', 'Headline', 'Health', 'LastRun', 'NextRun', 'Start', 'Going', 'Step', 'Progress', 'Scroll', 'Rows', 'Bottom') { $ui[$n] = $w.FindName($n) }
    $w.WindowStyle = 'None'; $w.ResizeMode = 'NoResize'; $w.ShowInTaskbar = $false; $w.Topmost = $true
    $w.WindowStartupLocation = 'Manual'; $ui.Panel.FocusVisualStyle = $null
    $ui.Buttons = [ordered]@{}; $ui.Helps = @{}; $ui.HiddenAt = [datetime]::MinValue

    foreach ($b in @(@('update', 'Update everything', 'AccentButton', 0xE895, $ui.Start), @('check', 'Check what would update', '', 0xE721, $ui.Start), @('progress', 'Show the run', '', 0, $ui.Going), @('stop', 'Stop the run', '', 0, $ui.Going))) {
        $button = New-UiButton $b[1] $b[2] $b[3]
        if ($b[0] -in 'check', 'stop') { $button.Margin = '0,8,0,0' }
        Connect-TrayButton $ui $button $b[0]
        [void]$b[4].Children.Add($button)
    }
    $ui.StartNote = New-UiText '' 'Caption'; $ui.StartNote.Margin = '0,8,0,0'
    [void]$ui.Start.Children.Add($ui.StartNote)
    $ui.StopNote = New-UiText 'The step running now is stopped, and the rest are not run. Asks first.' 'Caption'; $ui.StopNote.Margin = '0,8,0,0'
    [void]$ui.Going.Children.Add($ui.StopNote)

    Add-TrayRow $ui $ui.Rows 'home' 0xE80F 'Open Update Windows' ''
    foreach ($r in @(@('report', 'Report'), @('history', 'History'), @('AllReports', 'AllReports'))) {
        $item = Get-MenuItems $false | Where-Object { $_.Action -eq $r[1] }
        Add-TrayRow $ui $ui.Rows $r[0] $item.Icon $item.Title ''
    }
    Add-TrayRow $ui $ui.Rows 'settings' 0xE713 'Settings' 'When it runs, what it updates, and alerts'
    $ui.Arrow = New-UiText ([string][char]0xE70D) 'Icon' 'Text2'; $ui.Arrow.FontSize = 12
    Add-TrayRow $ui $ui.Rows 'tools' 0xE90F 'Tools' '' $ui.Arrow
    $ui.Tools = New-Object Windows.Controls.StackPanel
    [void]$ui.Rows.Children.Add($ui.Tools)
    foreach ($t in Get-TrayWindows) { Add-TrayRow $ui $ui.Tools $t.Action $t.Icon $t.Label $t.Help }
    Add-TrayRow $ui $ui.Bottom 'close' 0xE711 'Close the tray icon' ''
    Set-TrayTools $ui $false

    Add-UiHandler $w 'PreviewKeyDown' { param($Source, $E) if (Invoke-TrayKey $Source.Tag "$($E.Key)") { $E.Handled = $true } } 'Tray panel'
    # A click elsewhere.
    Add-UiHandler $w 'Deactivated' { param($Source) if ($Source.IsVisible) { Hide-TrayPanel $Source.Tag; $Source.Tag.HiddenAt = [datetime]::UtcNow } } 'Tray panel'
    # Opened again, WPF puts the keyboard back on the last button used, which may be the one that closes the
    # tray icon: start on none (see Show-TrayPanel).
    Add-UiHandler $w 'Activated' {
        param($Source)
        $panel = $Source.Tag.Panel
        [void]$Source.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Input, [Action]{ [void]$panel.Focus() }.GetNewClosure())
    } 'Tray panel'
    # Alt+F4 hides it too: a closed window can't be shown again.
    Add-UiHandler $w 'Closing' { param($Source, $E) if (-not $Source.Tag.Done) { $E.Cancel = $true; Hide-TrayPanel $Source.Tag } } 'Tray panel'
    $ui
}

# Makes a button of the panel do $Key (Invoke-TrayAction).
function Connect-TrayButton($Ui, $Button, [string]$Key) {
    $Button.Tag = $Key
    Add-UiHandler $Button 'Click' { param($Source) Invoke-TrayAction (Get-UiRoot $Source) $Source.Tag } 'Tray panel'
    $Ui.Buttons[$Key] = $Button
}

# A row to click: an icon, a name and what it does. $End: what's at its right.
function Add-TrayRow($Ui, $To, [string]$Key, [int]$Icon, [string]$Title, [string]$Help, $End) {
    $body = New-UiCardBody $Icon '' $Title $Help 16 '12,4' 56
    if ($End) { Add-UiCardEnd $body $End }
    $b = New-Object Windows.Controls.Button
    $b.Style = Get-UiStyle 'RowButton'
    $b.Content = $body.Grid
    [Windows.Automation.AutomationProperties]::SetName($b, $Title)
    Connect-TrayButton $Ui $b $Key
    $Ui.Helps[$Key] = $body.Help
    Set-TrayHelp $Ui $Key $Help
    [void]$To.Children.Add($b)
}

# A row's line of text, and whether it can be clicked (the text then says why not).
function Set-TrayHelp($Ui, [string]$Key, [string]$Help, [bool]$Enabled = $true) {
    $Ui.Helps[$Key].Text = $Help
    $b = $Ui.Buttons[$Key]
    $b.IsEnabled = $Enabled
    # Its icon and name are greyed; the reason stays easy to read.
    foreach ($part in $b.Content.Children[0], $Ui.Helps[$Key].Parent.Children[0]) { $part.Opacity = if ($Enabled) { 1 } else { 0.5 } }
    [Windows.Automation.AutomationProperties]::SetHelpText($b, $Help)
}

# Opens or closes the Tools part.
function Set-TrayTools($Ui, [bool]$Open) {
    $Ui.Tools.Visibility = if ($Open) { 'Visible' } else { 'Collapsed' }
    $Ui.Arrow.Text = [string][char]$(if ($Open) { 0xE70E } else { 0xE70D })
    [Windows.Automation.AutomationProperties]::SetItemStatus($Ui.Buttons['tools'], $(if ($Open) { 'Open' } else { 'Closed' }))
}

# Shows $Data (Get-TrayData -Panel) in the panel.
function Set-TrayPanel($Ui, [hashtable]$Data) {
    $d = $Data.Dashboard
    $running = [bool]$Data.Running
    # The words are Home's (Get-MenuHeadline), and its marks.
    $Ui.Headline.Text = if ($running) { 'A run is going on' } else { Get-MenuHeadline $d }
    $problems = @($d.Problems | Where-Object { $_ })
    $icon, $tone = if ($running) { 0xE895, 'Accent' } elseif (-not $d.LastRun) { 0xE946, 'Text2' }
                   elseif (@($problems | Where-Object { "$($_.Status)" -like 'FAILED*' }).Count) { 0xEA39, 'Bad' }
                   elseif ($problems.Count -or [datetime]$d.LastRun -lt (Get-Date).AddDays(-30)) { 0xE7BA, 'Warning' }
                   elseif (@($d.NotChecked) -contains 'Security') { 0xE946, 'Text2' } else { 0xEC61, 'Good' }
    $Ui.Mark.Text = [string][char]$icon
    Set-UiColor $Ui.Mark 'Foreground' $tone

    $Ui.Health.Text = if ($null -ne $Data.Health) { "$($Data.Health) out of 100" } else { 'known after the first full run' }
    $Ui.LastRun.Text = if ($d.LastRun) { "$((Format-When ([datetime]$d.LastRun)) -replace '^on ', ''), $($d.LastResult)" } else { 'none yet' }
    $Ui.NextRun.Text = if ($Data.Schedule.Next) { (Format-When $Data.Schedule.Next) -replace '^on ', '' } elseif ($Data.Schedule.On) { 'on schedule' }
                       elseif ($null -eq $Data.Schedule.On) { "not known: Windows didn't say" } else { 'none, scheduled runs are off' }

    $Ui.Start.Visibility = if ($running) { 'Collapsed' } else { 'Visible' }
    $Ui.Going.Visibility = if ($running) { 'Visible' } else { 'Collapsed' }
    $ask = if ($Data.Admin) { '' } else { ' Both ask for admin rights.' }
    $Ui.StartNote.Text = "Updating takes 5-30 minutes; checking only lists what is waiting.$ask"
    $p = $Data.Progress
    $step = if ($p) { Format-RunProgress $p } else { 'It is getting ready.' }
    $Ui.Step.Text = $step.Substring(0, 1).ToUpper() + $step.Substring(1)
    $Ui.Progress.Visibility = if ($p) { 'Visible' } else { 'Hidden' }
    if ($p) { $Ui.Progress.Maximum = [math]::Max(1, [int]$p.Total); $Ui.Progress.Value = [int]$p.Number }
    $Ui.Buttons['stop'].IsEnabled = -not $Data.Stopping
    $Ui.Buttons['stop'].Content = if ($Data.Stopping) { 'Stopping the run...' } else { 'Stop the run' }

    $admin = if ($Data.Admin) { '' } else { '. Asks for admin rights' }
    Set-TrayHelp $Ui 'home' "Everything in one window$admin"
    if ($Data.Report) { Set-TrayHelp $Ui 'report' 'What it did and found, in your browser' } else { Set-TrayHelp $Ui 'report' 'None yet: a run writes one' $false }
    if ($Data.HistoryPage) { Set-TrayHelp $Ui 'history' 'Every run, with charts, in your browser' } else { Set-TrayHelp $Ui 'history' 'Nothing yet: a run writes it' $false }
    Set-TrayHelp $Ui 'AllReports' "Pick any page the runs wrote$admin"
    Set-TrayHelp $Ui 'tools' "Space, startup, logs$admin"
    Set-TrayHelp $Ui 'close' (@($(if ($Data.Schedule.On) { 'Updates still run on schedule.' }), $(if ($Data.SignIn) { 'Back at sign-in.' }) | Where-Object { $_ }) -join ' ')
}

# What a key does in the panel; true when it did something. (Tab and Enter work by themselves.)
function Invoke-TrayKey($Ui, [string]$Key) {
    if ($Key -eq 'Escape') { Hide-TrayPanel $Ui; return $true }
    if ($Key -notin 'Down', 'Up', 'Home', 'End') { return $false }
    $all = @($Ui.Buttons.Values | Where-Object { $_.IsVisible -and $_.IsEnabled })
    if (-not $all.Count) { return $false }
    $at = [array]::IndexOf($all, [Windows.Input.Keyboard]::FocusedElement)
    $to = switch ($Key) { 'Home' { 0 } 'End' { $all.Count - 1 } 'Down' { ($at + 1) % $all.Count } 'Up' { if ($at -le 0) { $all.Count - 1 } else { $at - 1 } } }
    [void]$all[$to].Focus()
    $true
}

# ----- Where the panel goes -----

function Add-TrayType {
    if ('UpdateWindows.TrayNative' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace UpdateWindows {
    public static class TrayNative {
        [StructLayout(LayoutKind.Sequential)] struct Rect { public int Left, Top, Right, Bottom; }
        [StructLayout(LayoutKind.Sequential)] struct AppBar { public int Size; public IntPtr Window; public uint Message, Edge; public Rect Area; public IntPtr Param; }
        [DllImport("shell32.dll")] static extern IntPtr SHAppBarMessage(uint message, ref AppBar data);
        [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
        [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr window, IntPtr after, int x, int y, int width, int height, uint flags);
        // Real pixels instead of a blurry picture made bigger. Only works before the first window.
        public static void UseRealPixels() { SetProcessDPIAware(); }
        // Moves and sizes in one go, on top of the others, without taking the keyboard.
        public static void Place(IntPtr window, int x, int y, int width, int height) { SetWindowPos(window, new IntPtr(-1), x, y, width, height, 0x10); }
        // The main taskbar's left, top, right and bottom, also when it's hidden automatically.
        public static int[] Taskbar() {
            var d = new AppBar(); d.Size = Marshal.SizeOf(typeof(AppBar));
            if (SHAppBarMessage(5, ref d) == IntPtr.Zero) return null;
            return new[] { d.Area.Left, d.Area.Top, d.Area.Right, d.Area.Bottom };
        }
    }
}
'@
}

# Where the panel goes on a screen, in pixels: @{ X; Y; Width; Height }. In the corner by the clock, next
# to the taskbar whatever edge that's on, and never outside the working area. $Bounds and $Area: the
# screen and its working area; $Taskbar: the main taskbar (it may be on another screen, or $null);
# $Width and $Height as WPF counts, $Scale times as many pixels.
function Get-TrayPanelPlace([Drawing.Rectangle]$Bounds, [Drawing.Rectangle]$Area, $Taskbar, [double]$Width, [double]$Height, [double]$Scale = 1) {
    $edge = if ($Area.Top -gt $Bounds.Top) { 'Top' } elseif ($Area.Left -gt $Bounds.Left) { 'Left' } else { 'Bottom' }
    $left, $top, $right, $bottom = $Area.Left, $Area.Top, $Area.Right, $Area.Bottom
    if ($Taskbar -and $Bounds.IntersectsWith($Taskbar)) {
        $edge = if ($Taskbar.Width -ge $Taskbar.Height) { if ($Taskbar.Top -le $Bounds.Top) { 'Top' } else { 'Bottom' } }
                elseif ($Taskbar.Left -le $Bounds.Left) { 'Left' } else { 'Right' }
        # One that hides automatically isn't left out of the working area: keep off it, or the icon is covered.
        switch ($edge) {
            'Top' { $top = [math]::Max($top, $Taskbar.Bottom) } 'Bottom' { $bottom = [math]::Min($bottom, $Taskbar.Top) }
            'Left' { $left = [math]::Max($left, $Taskbar.Right) } 'Right' { $right = [math]::Min($right, $Taskbar.Left) }
        }
    }
    $gap = [int][math]::Round(12 * $Scale)
    $w = [int][math]::Min([math]::Ceiling($Width * $Scale), $right - $left - 2 * $gap)
    $h = [int][math]::Min([math]::Ceiling($Height * $Scale), $bottom - $top - 2 * $gap)
    @{ X = $(if ($edge -eq 'Left') { $left + $gap } else { $right - $gap - $w }); Y = $(if ($edge -eq 'Top') { $top + $gap } else { $bottom - $gap - $h }); Width = $w; Height = $h }
}

# Puts the panel in its place, as tall as what's in it (longer than fits: the rows scroll).
function Set-TrayPanelPlace($Ui) {
    if (-not $Ui.Screen) { return }   # not shown yet
    $t = [UpdateWindows.TrayNative]::Taskbar()
    $taskbar = if ($t) { [Drawing.Rectangle]::FromLTRB($t[0], $t[1], $t[2], $t[3]) }
    $handle = (New-Object Windows.Interop.WindowInteropHelper $Ui.Window).Handle
    $scale = [Windows.Interop.HwndSource]::FromHwnd($handle).CompositionTarget.TransformToDevice.M22
    # What changed inside first, or the old height is taken; then how tall it would like to be.
    $Ui.Window.UpdateLayout()
    $Ui.Panel.InvalidateMeasure()
    $Ui.Panel.Measure((New-Object Windows.Size 360, ([double]::PositiveInfinity)))
    $place = Get-TrayPanelPlace $Ui.Screen.Bounds $Ui.Screen.WorkingArea $taskbar 360 $Ui.Panel.DesiredSize.Height $scale
    [UpdateWindows.TrayNative]::Place($handle, $place.X, $place.Y, $place.Width, $place.Height)
    $Ui.Panel.InvalidateMeasure()
}

# Shows the panel on a screen, with the keyboard in it.
function Show-TrayPanel($Ui, $Screen = [Windows.Forms.Screen]::PrimaryScreen) {
    $w = $Ui.Window
    if (-not $Ui.Ready) {
        Add-TrayType; Add-ThemeType
        # Without this, keys don't reach a WPF window in a Windows Forms program (the tray icon is one).
        Add-Type -AssemblyName WindowsFormsIntegration
        [Windows.Forms.Integration.ElementHost]::EnableModelessKeyboardInterop($w)
        $handle = (New-Object Windows.Interop.WindowInteropHelper $w).EnsureHandle()
        # Windows 11's round corners and shadow; Windows 10 has neither, and gets a line around it.
        $round = 2
        if ([UpdateWindows.DarkTheme]::DwmSetWindowAttribute($handle, 33, [ref]$round, 4) -ne 0) { $w.BorderThickness = '1'; Set-UiColor $w 'BorderBrush' 'ControlStroke' }
        $Ui.Ready = $true
    }
    $Ui.Screen = $Screen
    Update-UiTheme $Ui
    Set-TrayTools $Ui $false
    $Ui.Scroll.ScrollToTop()
    Set-TrayPanelPlace $Ui
    $w.Show()
    Set-TrayPanelPlace $Ui
    Show-HiddenUiWindow $w
    [void][UpdateWindows.DarkTheme]::SetForegroundWindow((New-Object Windows.Interop.WindowInteropHelper $w).Handle)
    [void]$w.Activate()
    # The keyboard is in the panel, on no button yet: an Enter too many doesn't start a run.
    [void]$Ui.Panel.Focus()
}

function Hide-TrayPanel($Ui) { if ($Ui -and $Ui.Window.IsVisible) { $Ui.Window.Hide() } }

# ----- What clicks do -----

# A message by the clock.
function Show-TrayTip([string]$Text) { if ($script:TrayState) { $script:TrayState.Icon.ShowBalloonTip(3000, 'Update Windows', $Text, 'Info') } }

# The main window with one of its tools open, or a run's window (they ask for admin rights).
function Start-TrayWindow([string]$Root, [string]$Action) {
    Start-App $Root @('-Window', $Action)
}

function Open-TrayPage([string]$Path, [string]$Missing) { if ($Path -and (Test-Path -LiteralPath $Path)) { Open-Report $Path } else { Show-TrayTip $Missing } }

# Does what the panel's $Key says; the panel goes away first. $Ui: the panel, or $null (the plain menu).
function Invoke-TrayAction($Ui, [string]$Key, [string]$Root = $script:TrayState.Root) {
    if ($Key -eq 'tools') { Set-TrayTools $Ui ("$($Ui.Tools.Visibility)" -ne 'Visible'); Set-TrayPanelPlace $Ui; return }
    Hide-TrayPanel $Ui
    try {
        switch ($Key) {
            'home' { Start-TrayWindow $Root 'Dashboard' }
            'report' { Open-TrayPage (Get-LastReportPath $Run.LogRoot) 'No reports yet.' }
            'history' { Open-TrayPage (Join-Path $Run.LogRoot 'History.html') 'No runs recorded yet.' }
            'settings' { Start-App $Root @('-Settings') }
            'update' { Start-App $Root @('-Window', 'Run') }
            'check' { Start-App $Root @('-Window', 'Run', '-Check') }
            'progress' { Start-TrayWindow $Root 'Progress' }
            'stop' {
                $item = Get-MenuItems $false | Where-Object { $_.Key -eq 'stop' }
                $message = Invoke-MenuItem $item $Root @() { param($Question) (Show-Message @($Question, 'Update Windows', 'YesNo', 'Warning') -Labels @{ Yes = $item.Yes }) -eq 'Yes' }
                if ($message) { Show-TrayTip $message }
            }
            'close' { [Windows.Forms.Application]::Exit() }
            default { Start-TrayWindow $Root $Key }
        }
    } catch {
        Write-WindowError 'Tray icon' $_
        Show-TrayTip "That didn't work: $_"
    }
}

# If the panel can't be made (WPF doesn't load): a plain menu with what matters most.
function New-TrayMenu {
    $menu = New-Object Windows.Forms.ContextMenuStrip
    foreach ($m in @(@('home', 'Open Update Windows'), @('report', 'The last report'), @('update', 'Update everything'), @('settings', 'Settings'), @('close', 'Close the tray icon'))) {
        $item = $menu.Items.Add($m[1])
        $item.Tag = $m[0]
        $item.add_Click({ param($Source) try { Invoke-TrayAction $null $Source.Tag } catch { Write-WindowError 'Tray icon' $_ } })
    }
    $menu
}

# Opens the panel, or the plain menu once the panel has failed.
function Open-TrayPanel([hashtable]$State) {
    if (-not $State.Menu) {
        try {
            if (-not $State.Panel) {
                $State.Panel = New-TrayPanel
                # An error in WPF itself would end the program too.
                $State.Panel.Window.Dispatcher.add_UnhandledException({ $E = $args[1]; $E.Handled = $true; Write-WindowError 'Tray panel' $E.Exception })
            }
            Set-TrayPanel $State.Panel (Get-TrayData $State.Cache -Panel)
            Show-TrayPanel $State.Panel ([Windows.Forms.Screen]::FromPoint([Windows.Forms.Cursor]::Position))
            if ($State.Timer) { $State.Timer.Interval = 2000 }   # a run's progress, while it's looked at
            return
        } catch {
            Write-WindowError 'Tray panel' $_
            $State.Menu = New-TrayMenu
        }
    }
    # As NotifyIcon shows a menu itself: with the right window in front, so a click elsewhere closes it.
    if (-not $State.Icon.ContextMenuStrip) { $State.Icon.ContextMenuStrip = $State.Menu }
    [void][Windows.Forms.NotifyIcon].GetMethod('ShowContextMenu', [Reflection.BindingFlags]'Instance, NonPublic').Invoke($State.Icon, $null)
}

# Pressing the button on the icon while the panel is open already closes it (it's a click elsewhere): remember
# that it was open, so letting go doesn't open it again.
function Test-TrayPanelOpen([hashtable]$State) {
    [bool]($State.Panel -and ($State.Panel.Window.IsVisible -or ([datetime]::UtcNow - $State.Panel.HiddenAt).TotalMilliseconds -lt 300))
}

# The icon and its tooltip; and the panel, while it's open. The icon only changes when it looks different.
function Update-TrayIcon([hashtable]$State) {
    $open = [bool]($State.Panel -and $State.Panel.Window.IsVisible)
    $data = Get-TrayData $State.Cache -Panel:$open
    $status = Get-TrayStatus $data.Last $data.Running $data.Progress $data.Health
    $size = [Windows.Forms.SystemInformation]::SmallIconSize.Width
    $dark = Test-TaskbarDark
    $look = "$($status.Color) $size $dark"
    if ($look -ne $State.Look) {
        $old = $State.Icon.Icon
        $State.Icon.Icon = New-StatusIcon $status.Color $size -Dark:$dark
        if ($old) { $old.Dispose() }
        $State.Look = $look
    }
    if ($State.Icon.Text -ne $status.Text) { $State.Icon.Text = $status.Text }
    if ($open) { Set-TrayPanel $State.Panel $data; Update-UiTheme $State.Panel; Set-TrayPanelPlace $State.Panel }
    elseif ($State.Timer) { $State.Timer.Interval = 20000 }
}

# Whether the tool was updated since this tray icon started: it then starts again, as the new version. (Not while
# its panel is open, or the version file is missing for a moment during the update.)
function Test-TrayOutdated([hashtable]$State) {
    if ($State.Panel -and $State.Panel.Window.IsVisible) { return $false }
    $now = Get-AppVersion $State.Root
    [bool]($now -and $now -ne $State.Version)
}

# $LockName: one tray icon at a time.
function Show-TrayIcon([string]$Root, [string]$LockName = 'Local\UpdateWindowsTray') {
    $single = New-Object Threading.Mutex($false, $LockName)
    try { if (-not $single.WaitOne(0)) { return } } catch [Threading.AbandonedMutexException] { }   # the last one was ended: it's ours now
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    try { Add-TrayType; [UpdateWindows.TrayNative]::UseRealPixels() } catch { Write-WindowError 'Tray icon' $_ }
    [Windows.Forms.Application]::EnableVisualStyles()
    # An error nothing caught is written down, and the icon stays.
    try { [Windows.Forms.Application]::SetUnhandledExceptionMode('CatchException') } catch { Write-WindowError 'Tray icon' $_ }
    [Windows.Forms.Application]::add_ThreadException({ $E = $args[1]; Write-WindowError 'Tray icon' $E.Exception })

    # The handlers find everything here ($script:, as a window opened meanwhile has variables of its own).
    $script:TrayState = @{ Root = $Root; Icon = New-Object Windows.Forms.NotifyIcon; Panel = $null; Menu = $null; Timer = $null; Cache = @{}; Look = ''; WasOpen = $false; Version = Get-AppVersion $Root; Restart = $false }
    $tray = $script:TrayState.Icon
    $tray.add_MouseDown({ try { $script:TrayState.WasOpen = Test-TrayPanelOpen $script:TrayState } catch { Write-WindowError 'Tray icon' $_ } })
    $tray.add_MouseClick({
        $E = $args[1]
        try {
            $s = $script:TrayState
            if ($s.Menu -and "$($E.Button)" -eq 'Right') { return }   # Windows Forms shows that one itself
            if ("$($E.Button)" -notin 'Left', 'Right') { return }
            if ($s.WasOpen) { Hide-TrayPanel $s.Panel } else { Open-TrayPanel $s }
            $s.WasOpen = $false
        } catch { Write-WindowError 'Tray icon' $_ }
    })
    # The first click of the two opened the panel: it makes way for the report.
    $tray.add_MouseDoubleClick({ $E = $args[1]; if ("$($E.Button)" -eq 'Left') { try { Invoke-TrayAction $script:TrayState.Panel 'report' } catch { Write-WindowError 'Tray icon' $_ } } })

    try {
        try { Update-TrayIcon $script:TrayState }
        catch { Write-WindowError 'Tray icon' $_; if (-not $tray.Icon) { $tray.Icon = New-StatusIcon 'gray' -Dark:(Test-TaskbarDark) }; $tray.Text = 'Update Windows' }
        $tray.Visible = $true
        $timer = New-Object Windows.Forms.Timer
        $script:TrayState.Timer = $timer
        $timer.Interval = 20000
        $timer.add_Tick({ try { if (Test-TrayOutdated $script:TrayState) { $script:TrayState.Restart = $true; [Windows.Forms.Application]::Exit(); return }; Update-TrayIcon $script:TrayState } catch { Write-WindowError 'Tray icon' $_ } })
        $timer.Start()
        [Windows.Forms.Application]::Run()
    } finally {
        if ($timer) { $timer.Dispose() }
        $tray.Visible = $false; $tray.Dispose()
        if ($script:TrayState.Panel) { $script:TrayState.Panel.Done = $true; $script:TrayState.Panel.Window.Close() }
        $again = $script:TrayState.Restart
        $script:TrayState = $null
        $single.ReleaseMutex(); $single.Dispose()
        if ($again -and (Test-IsAdmin) -and (Test-Shortcut 'Tray')) { Open-AsUser (Get-ShortcutPaths).Tray }
        elseif ($again) { Start-Process powershell.exe -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$(Join-Path $Root 'update.ps1')`" -Tray" }
    }
}
$script:TrayState = $null

# ----- Starting the icon (update.ps1 -Tray) -----

# What "Update Windows.exe" is built from in $Root (Stale in launcher\Launcher.cs looks at the same files); nothing in
# an installed copy.
function Get-LauncherSource([string]$Root) {
    if ((Test-Installed $Root) -or -not (Test-Path -LiteralPath (Join-Path $Root 'launcher'))) { return }
    Get-ChildItem -LiteralPath (Join-Path $Root 'launcher') -File
    foreach ($f in 'Colors.csv', 'Styles.xaml', 'app.ico') { Get-Item -LiteralPath (Join-Path $Root "lib\$f") }
}

# Builds the program in a git copy that has none, or an older one than its files. Throws when that doesn't work.
function Update-Launcher([string]$Root) {
    $exe = Join-Path $Root $LauncherName
    $newest = Get-LauncherSource $Root | Sort-Object LastWriteTimeUtc | Select-Object -Last 1
    $now = Get-Item -LiteralPath $exe -ErrorAction SilentlyContinue
    if ($now -and (-not $newest -or $newest.LastWriteTimeUtc -le $now.LastWriteTimeUtc)) { return }
    if (-not $newest) { throw "$LauncherName is missing. Install Update Windows again." }
    $dir = Join-Path ([IO.Path]::GetTempPath()) "update-windows-build-$PID-$(Get-Random)"
    New-Item -ItemType Directory -Path $dir | Out-Null
    try {
        $new = Join-Path $dir $LauncherName
        $said = New-Object 'System.Collections.Generic.List[string]'
        try { & (Join-Path $Root 'installer\Build-Launcher.ps1') -Out $new | ForEach-Object { $said.Add("$_") } } catch { throw "$_`n$($said | Select-Object -First 1)".Trim() }
        # Never older than its files, whatever their dates say: it would be built at each start.
        $built = Get-Item -LiteralPath $new
        if ($built.LastWriteTimeUtc -lt $newest.LastWriteTimeUtc) { $built.LastWriteTimeUtc = $newest.LastWriteTimeUtc }
        # The one there may be running: that can't be overwritten or deleted, but moved.
        Remove-Item -Path (Join-Path ([Management.Automation.WildcardPattern]::Escape($Root)) 'Update Windows.old-*.exe') -Force -ErrorAction SilentlyContinue
        if ($now) { Move-Item -LiteralPath $exe -Destination (Join-Path $Root "Update Windows.old-$(Get-Random).exe") -ErrorAction Stop }
        Move-Item -LiteralPath $new -Destination $exe -ErrorAction Stop
    } finally { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
}

# Starts the icon by the clock: "Update Windows.exe" is it (launcher\Tray.cs). Older versions' icons, and shortcuts from
# before a git copy had that program, come this way.
function Start-TrayIcon([string]$Root) {
    try {
        Update-Launcher $Root
        Start-Process (Join-Path $Root $LauncherName) -ArgumentList '-Tray' -WorkingDirectory $Root -ErrorAction Stop
    } catch { [void](Show-Message @("The icon by the clock can't be started.`n`n$_", 'Update Windows', 'OK', 'Warning')) }
}

# ----- Shortcuts -----

# Shared: on every user's desktop, where the installers before 1.2.0 put it.
function Get-ShortcutPaths {
    @{
        Shared  = Join-Path ([Environment]::GetFolderPath('CommonDesktopDirectory')) $DesktopShortcutName
        Desktop = Join-Path ([Environment]::GetFolderPath('Desktop')) $DesktopShortcutName
        Tray    = Join-Path ([Environment]::GetFolderPath('Startup')) $TrayShortcutName
    }
}

# Whether a shortcut is there: 'Desktop' (the menu, on the desktop) or 'Tray' (the tray icon at sign-in).
function Test-Shortcut([ValidateSet('Desktop', 'Tray')][string]$Which) {
    $paths = Get-ShortcutPaths
    (Test-Path -LiteralPath $paths[$Which]) -or ($Which -eq 'Desktop' -and $paths.Shared -and (Test-Path -LiteralPath $paths.Shared))
}

# Adds (or with -Remove, removes) one shortcut: 'Desktop' opens the menu; 'Tray' starts the tray icon
# when you sign in, and adding it starts the tray icon now too (not with -NoStart).
function Set-Shortcut([ValidateSet('Desktop', 'Tray')][string]$Which, [string]$Root, [switch]$Remove, [switch]$NoStart) {
    $path = (Get-ShortcutPaths)[$Which]
    $what = if ($Which -eq 'Desktop') { "the 'Update Windows' shortcut on the desktop" } else { 'the tray icon at sign-in' }
    if ($Remove) {
        Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
        $shared = (Get-ShortcutPaths).Shared
        if ($Which -eq 'Desktop' -and $shared) { Remove-Item -LiteralPath $shared -Force -ErrorAction SilentlyContinue }
        Write-Host "Removed $what.$(if ($Which -eq 'Tray') { ' To close the one running now, click it > Close the tray icon.' })" -ForegroundColor Green
        return
    }
    $lnk = (New-Object -ComObject WScript.Shell).CreateShortcut($path)
    $lnk.WorkingDirectory = $Root
    $lnk.IconLocation = Join-Path $Root 'lib\app.ico'
    if ($Which -eq 'Desktop') {
        $app = Get-AppCommand $Root '-Window Dashboard'
        $lnk.Description = 'Update Windows: update everything, check, reports, settings'
    } else {
        $app = Get-AppCommand $Root '-Tray'
        $lnk.Description = 'Update Windows tray icon'
    }
    $lnk.TargetPath = $app.File; $lnk.Arguments = $app.Arguments
    $lnk.WindowStyle = if ($app.File -like '*powershell.exe') { 7 } else { 1 }   # minimized: the terminal of a copy without the launcher
    $lnk.Save()
    if ($NoStart) { return }
    if ($Which -eq 'Tray') { Open-AsUser $path }   # only one tray icon runs, so this is safe if it's already there
    Write-Host "Added $what.$(if ($Which -eq 'Tray') { " It's running now." })" -ForegroundColor Green
}
