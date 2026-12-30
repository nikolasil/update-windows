# The window that shows a run while it goes on, and the one that shows a single command's output. What they show
# runs in a hidden PowerShell of its own, so no terminal opens, and closing the run's window doesn't stop the run.
#
# A run writes where it is to update-logs\state\run-view.json (Start-RunView and the others in lib\Logging.ps1),
# and what it prints to its transcript; the window follows both. So it can also show a run started elsewhere,
# like a scheduled one (update.ps1 -Window Progress).

# ----- The window -----

# @{ Window; Head, Lead, Note (texts); Spinner; Mark (the icon in its place at the end); Progress; Scroll, Steps
# (the list); Text (what was printed); Bar; Rows (step name -> its row) }. $Output: the printed text only.
function New-RunWindow([string]$Title = 'Update Windows - run', [switch]$Output, [switch]$Dark = (Test-DarkMode)) {
    $theme = @{}; if ($PSBoundParameters.ContainsKey('Dark')) { $theme.Dark = $Dark }
    $ui = New-UiWindow -Title $Title -Width 860 -Height $(if ($Output) { 560 } else { 680 }) @theme -Xaml @'
<Grid><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
  <DockPanel Margin="24,16,24,16">
    <Grid x:Name="MarkPlace" DockPanel.Dock="Left" Width="32" Height="32" Margin="0,2,16,0" VerticalAlignment="Top">
      <TextBlock x:Name="Mark" Style="{StaticResource Icon}" FontSize="28" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/></Grid>
    <StackPanel>
      <TextBlock x:Name="Head" Style="{StaticResource Title}" FontSize="22" TextWrapping="Wrap" AutomationProperties.LiveSetting="Polite"/>
      <TextBlock x:Name="Lead" Style="{StaticResource Lead}" TextWrapping="Wrap"/>
      <ProgressBar x:Name="Progress" Margin="0,12,0,0" AutomationProperties.Name="Steps done"/>
      <TextBlock x:Name="Note" Style="{StaticResource Caption}" Margin="0,10,0,0" TextWrapping="Wrap"/>
    </StackPanel>
  </DockPanel>
  <Border Grid.Row="1" Style="{StaticResource CardBorder}" Margin="24,0,24,16"><Grid>
    <ScrollViewer x:Name="Scroll" Style="{StaticResource PageScroll}" Focusable="True" FocusVisualStyle="{StaticResource FocusInside}" AutomationProperties.Name="The steps"><StackPanel x:Name="Steps" Margin="16,8"/></ScrollViewer>
    <TextBox x:Name="Text" IsReadOnly="True" AcceptsReturn="True" FontFamily="Consolas" FontSize="12" Padding="12,10" TextWrapping="Wrap" BorderThickness="0" Background="Transparent"
             VerticalContentAlignment="Top" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" Visibility="Collapsed" AutomationProperties.Name="What it printed">
      <TextBox.Template><ControlTemplate TargetType="TextBox"><ScrollViewer x:Name="PART_ContentHost" Padding="{TemplateBinding Padding}" Focusable="False"/></ControlTemplate></TextBox.Template>
    </TextBox>
  </Grid></Border>
  <Border Grid.Row="2" Style="{StaticResource BarBorder}"><StackPanel x:Name="Bar" Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="24,12"/></Border>
</Grid>
'@
    foreach ($n in 'MarkPlace', 'Mark', 'Head', 'Lead', 'Progress', 'Note', 'Scroll', 'Steps', 'Text', 'Bar') { $ui[$n] = $ui.Window.FindName($n) }
    $ui.Spinner = New-UiSpinner 32
    [void]$ui.MarkPlace.Children.Add($ui.Spinner)
    $ui.Rows = @{}; $ui.Shown = @{}; $ui.Current = ''
    $ui.LogPath = ''; $ui.LogAt = 0; $ui.LogRest = ''; $ui.LogStars = 2; $ui.Decoder = [Text.Encoding]::UTF8.GetDecoder()
    $ui.CloseButton = Add-UiBarButton $ui 'Close'
    $ui.CloseButton.IsCancel = $true
    if ($Output) { $ui.Progress.Visibility = 'Collapsed'; $ui.Head.FontSize = 28; $ui.MarkPlace.Margin = '0,4,16,0'; Set-RunDetails $ui $true }
    $ui
}

# The printed text instead of the list of steps, or back.
function Set-RunDetails($Ui, [bool]$On) {
    $Ui.Text.Visibility = if ($On) { 'Visible' } else { 'Collapsed' }
    $Ui.Scroll.Visibility = if ($On) { 'Collapsed' } else { 'Visible' }
    if ($On) { $Ui.Text.ScrollToEnd() }
    if ($Ui.DetailsButton) { $Ui.DetailsButton.Content = if ($On) { 'Show the steps' } else { 'Show details' } }
}

# The end: an icon instead of the spinner.
function Set-RunMark($Ui, [int]$Icon, [string]$Tone) {
    $Ui.Spinner.Visibility = 'Collapsed'
    $Ui.Mark.Visibility = 'Visible'
    $Ui.Mark.Text = [string][char]$Icon
    Set-UiColor $Ui.Mark 'Foreground' $Tone
}

# How a step looks: its icon (0: the spinner) and colour. $State as in run-view.json.
function Get-RunStepLook([string]$State, [string]$Note, [string]$Kind) {
    switch -Wildcard ($State) {
        'waiting'  { return 0xEA3A, 'Text2' }
        'running'  { return 0, 'Accent' }
        'skipped'  { return 0xE738, 'Text2' }
        'FAILED*'  { return 0xEA39, 'Bad' }
        '*warn*'   { return 0xE7BA, 'Warning' }
        default    { if ($Kind -eq 'check' -and $Note -match 'available') { return 0xE896, 'Accent' }; return 0xE73E, 'Good' }
    }
}

# A step's row; made once, then only changed.
function Set-RunStepRow($Ui, $Step, [string]$Kind) {
    $name = "$($Step.Name)"; $state = "$($Step.State)"
    $look = "$state|$($Step.Note)"
    if ($Ui.Shown[$name] -eq $look) { return }
    $Ui.Shown[$name] = $look
    $row = $Ui.Rows[$name]
    if (-not $row) {
        $grid = ConvertFrom-UiXaml @'
<Grid MinHeight="30"><Grid.ColumnDefinitions><ColumnDefinition Width="32"/><ColumnDefinition Width="230"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
  <TextBlock x:Name="Icon" FontSize="14" VerticalAlignment="Center"/>
  <TextBlock x:Name="Name" Grid.Column="1" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Margin="0,0,12,0"/>
  <TextBlock x:Name="Note" Grid.Column="2" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/></Grid>
'@
        $row = @{ Root = $grid; Icon = $grid.FindName('Icon'); Name = $grid.FindName('Name'); Note = $grid.FindName('Note'); Spinner = $null }
        $row.Icon.Style = Get-UiStyle 'Icon'; $row.Note.Style = Get-UiStyle 'Caption'
        $row.Name.Text = $name
        $about = Get-StepHelp $name
        if ($about) { $row.Name.ToolTip = $about }
        $Ui.Rows[$name] = $row
        [void]$Ui.Steps.Children.Add($grid)
    }
    $icon, $tone = Get-RunStepLook $state "$($Step.Note)" $Kind
    if ($row.Spinner) { $row.Root.Children.Remove($row.Spinner); $row.Spinner = $null }
    $row.Icon.Text = if ($icon) { [string][char]$icon } else { '' }
    Set-UiColor $row.Icon 'Foreground' $tone
    if ($state -eq 'running') {
        $row.Spinner = New-UiSpinner 16
        $row.Spinner.HorizontalAlignment = 'Left'
        [void]$row.Root.Children.Add($row.Spinner)
    }
    $row.Name.Opacity = if ($state -in 'waiting', 'skipped') { 0.65 } else { 1 }
    $said = @($(if ($state -like 'FAILED*') { $state.Substring(0, 1) + $state.Substring(1, 5).ToLower() + $state.Substring(6) } elseif ($state -eq 'running') { 'Working on it...' }), "$($Step.Note)") | Where-Object { $_ }
    $row.Note.Text = $said -join ' - '
    $row.Note.ToolTip = if ($row.Note.Text) { $row.Note.Text }
    # Its icon in words, for a screen reader.
    [Windows.Automation.AutomationProperties]::SetName($row.Icon, $(switch -Wildcard ($state) { 'waiting' { 'Waiting' } 'running' { 'Running' } 'skipped' { 'Skipped' } 'FAILED*' { 'Failed' } '*warn*' { 'Done, with warnings' } default { 'Done' } }))
    if ($state -eq 'running' -and $row.Root.IsLoaded) { $row.Root.BringIntoView() }
}

# The end of a run in words: @{ Head; Lead; Icon; Tone }.
function Get-RunEnding($View) {
    $steps = @($View.Steps | Where-Object { $_ })
    $failed = @($steps | Where-Object { "$($_.State)" -like 'FAILED*' }); $warned = @($steps | Where-Object { "$($_.State)" -like '*warn*' })
    $messages = @($View.Messages | Where-Object { $_ }) -join ' '
    if ($View.Outcome -eq 'cancelled') { return @{ Head = "The run didn't start"; Lead = "$messages Nothing was changed."; Icon = 0xE7BA; Tone = 'Warning' } }
    if ($View.Outcome -eq 'broken') { return @{ Head = 'The run ended too early'; Lead = "$messages The details may say why.".Trim(); Icon = 0xEA39; Tone = 'Bad' } }
    if ($View.Outcome -eq 'stopped') { return @{ Head = 'Stopped'; Lead = "The steps that were done stay done; the rest were not run. $messages".Trim(); Icon = 0xE7BA; Tone = 'Warning' } }
    if ($View.Kind -eq 'check') {
        $have = @($steps | Where-Object { "$($_.Note)" -match 'available' })
        if ($have.Count) { return @{ Head = 'There are updates'; Lead = "$(($have | ForEach-Object Name) -join ', '). Nothing was installed: Update everything does that."; Icon = 0xE896; Tone = 'Accent' } }
        if (-not $failed.Count -and -not $warned.Count) { return @{ Head = 'Everything checked is up to date'; Lead = 'Nothing was installed.'; Icon = 0xEC61; Tone = 'Good' } }
    }
    $end = if ($failed.Count) { @{ Head = "Finished, but $(Format-Count $failed.Count 'step') failed"; Lead = "What failed: $(($failed | ForEach-Object Name) -join ', ')."; Icon = 0xEA39; Tone = 'Bad' } }
           elseif ($warned.Count) { @{ Head = 'Finished'; Lead = "Worth a look: $(($warned | ForEach-Object Name) -join ', ')."; Icon = 0xE7BA; Tone = 'Warning' } }
           else { @{ Head = 'Finished'; Lead = 'Everything went well.'; Icon = 0xEC61; Tone = 'Good' } }
    $end.Lead = "$($end.Lead) $(if ($null -ne $View.Health) { "PC health: $($View.Health) out of 100. " })$messages$(if ($View.Restart) { ' Restart the PC to finish installing updates.' })" -replace '\s+', ' '
    $end
}

# Shows $View (Get-RunView; $null: nothing yet) in the window.
function Set-RunWindowView($Ui, $View) {
    if (-not $View) { return }
    $steps = @($View.Steps | Where-Object { $_ })
    foreach ($s in $steps) { Set-RunStepRow $Ui $s "$($View.Kind)" }
    $ended = @($steps | Where-Object { "$($_.State)" -notin 'waiting', 'running' }).Count
    $Ui.Progress.Maximum = [math]::Max(1, $steps.Count); $Ui.Progress.Value = $ended
    if ($View.Done) {
        $end = Get-RunEnding $View
        $Ui.Head.Text = $end.Head; $Ui.Lead.Text = $end.Lead.Trim()
        Set-RunMark $Ui $end.Icon $end.Tone
        $Ui.Progress.Visibility = 'Collapsed'
        $Ui.Note.Text = if ($View.Report) { 'The report has all of it: what changed, what to look at, and how long each step took.' } else { '' }
        $Ui.StopButton.Visibility = 'Collapsed'
        $Ui.ReportButton.Visibility = if ($View.Report) { 'Visible' } else { 'Collapsed' }
        $Ui.ReportButton.Tag = "$($View.Report)"
        $Ui.RestartButton.Visibility = if ($View.Restart) { 'Visible' } else { 'Collapsed' }
        if ($Ui.KeepButton) { $Ui.KeepButton.Visibility = if ($View.Restart -and "$($Run.Settings.RestartWhenNeeded)" -eq 'auto') { 'Visible' } else { 'Collapsed' } }
        $Ui.Ended = $true
        return
    }
    $now = @($steps | Where-Object { $_.State -eq 'running' })
    Set-UiLiveText $Ui.Head $(if ($View.Kind -eq 'check') { 'Checking for updates' } elseif ($steps.Count -eq 1) { "Running: $($steps[0].Name)" } else { 'Updating this PC' })
    $Ui.Lead.Text = if ($now.Count -gt 1) { "$ended of $($steps.Count) steps done. Now: $(($now | ForEach-Object Name) -join ', ')." }
                    elseif ($now.Count) { $about = Get-StepHelp $now[0].Name; "$ended of $($steps.Count) steps done. Now: $($now[0].Name).$(if ($about) { " $($about.TrimEnd('.'))." })" }
                    else { "$($View.Phase)" }
}

# Adds what the run printed since the last time to the text (transcript: without its head and foot).
function Update-RunText($Ui, [string]$Path) {
    if (-not $Path -or -not [IO.File]::Exists($Path)) { return }
    if ($Path -ne $Ui.LogPath) { $Ui.LogPath = $Path; $Ui.LogAt = 0; $Ui.LogRest = ''; $Ui.Text.Text = '' }
    $file = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite, Delete')
    try {
        if ($file.Length -le $Ui.LogAt) { return }
        [void]$file.Seek($Ui.LogAt, 'Begin')
        $bytes = New-Object byte[] ([int][math]::Min($file.Length - $Ui.LogAt, 1MB))
        $n = $file.Read($bytes, 0, $bytes.Length)
    } finally { $file.Dispose() }
    $Ui.LogAt += $n
    $chars = New-Object char[] ($n + 4)
    $count = $Ui.Decoder.GetChars($bytes, 0, $n, $chars, 0)
    $parts = ($Ui.LogRest + (New-Object string ($chars, 0, $count))) -split "`r?`n"
    $Ui.LogRest = $parts[-1]
    $lines = foreach ($l in @($parts | Select-Object -SkipLast 1)) {
        $l = $l.TrimStart([char]0xFEFF)
        if ($l -match '^\*{20,}$') { $Ui.LogStars++; continue }
        if ($Ui.LogStars -lt 2 -or $Ui.LogStars -gt 2 -or ($l.Trim() -and (Test-ProgressLine $l))) { continue }
        $l
    }
    if ($null -eq $lines) { return }
    $atEnd = $Ui.Text.VerticalOffset + $Ui.Text.ViewportHeight -ge $Ui.Text.ExtentHeight - 20
    $Ui.Text.AppendText((@($lines) -join "`r`n") + "`r`n")
    if ($atEnd) { $Ui.Text.ScrollToEnd() }
}

# ----- A run -----

# Starts update.ps1 with $Options in a hidden PowerShell; returns the process.
function Start-HiddenRun([string]$Root, [string[]]$Options) {
    $p = Start-Process powershell.exe -WindowStyle Hidden -PassThru -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$(Join-Path $Root 'update.ps1')`" -Windowed $(ConvertTo-OptionText $Options)".TrimEnd()
    [void]$p.Handle   # keeps its exit code readable
    $p
}

# One look at the run: what it wrote since the last one, and whether it ended.
function Update-RunWindow($Ui) {
    if ($Ui.Ended) { return }
    $gone = if ($Ui.Worker) { $Ui.Worker.HasExited } else { -not (Test-RunInProgress) }   # before reading, so nothing written last is missed
    # Nothing new said since the last look: only what it printed. (It looks several times a second.)
    $stamp = [IO.File]::GetLastWriteTimeUtc((Get-RunViewPath)).Ticks
    if (-not $gone -and $Ui.LastView -and $stamp -eq $Ui.ViewStamp) { Update-RunText $Ui "$($Ui.LastView.Log)"; return }
    $view = Get-RunView $Run.LogRoot
    $Ui.ViewStamp = if ($view) { $stamp } else { 0 }   # one that couldn't be read is read again
    # Only the run this window started; one left by an earlier run doesn't count.
    if ($view -and $Ui.Worker -and [int]$view.Process -ne $Ui.Worker.Id) { $view = $null }
    if ($view) { $Ui.LastView = $view; Update-RunText $Ui "$($view.Log)" }
    if ($gone -and -not ($view -and $view.Done)) {
        # Another run got in just before: show that one instead.
        if ($Ui.Worker -and -not $Ui.LastView -and (Test-RunInProgress)) { $Ui.Worker = $null; return }
        $view = if ($Ui.LastView) { $Ui.LastView } else { [pscustomobject]@{ Kind = 'run'; Steps = @() } }
        $view | Add-Member -Force -NotePropertyMembers @{ Done = $true; Outcome = 'broken'; Messages = @($(if ($Ui.Worker) { 'It was ended from outside, or something went wrong before it could finish.' } else { 'There is no run going on now.' })); Report = ''; Restart = $false; Health = $null }
    }
    Set-RunWindowView $Ui $view
}

# Windows' shutdown command; returns its exit code (0: it worked).
function Invoke-Shutdown([string]$Options) {
    cmd.exe /c "shutdown.exe $Options >nul 2>&1"
    $LASTEXITCODE
}

# Starts a run with $Options (such as '-Only', 'Disk cleanup') and shows it. $null, or a run going on: shows that one.
function Show-RunWindow([string]$Root, $Options) {
    $ui = New-RunWindow
    $ui.LogStars = 0
    $ui.Root = $Root
    $ui.Head.Text = 'Getting ready'
    $ui.Lead.Text = 'Starting the run...'
    $ui.Note.Text = "You can use the PC meanwhile, but an app may close while it's updated. You can also close this window: the run goes on without it."
    $ui.DetailsButton = Add-UiBarButton $ui 'Show details'
    $ui.StopButton = Add-UiBarButton $ui 'Stop the run'
    $ui.RestartButton = Add-UiBarButton $ui 'Restart now...'
    $ui.KeepButton = Add-UiBarButton $ui "Don't restart now"
    $ui.KeepButton.Visibility = 'Collapsed'
    $ui.ReportButton = Add-UiBarButton $ui 'Open the report' -Accent
    $ui.RestartButton.Visibility = 'Collapsed'; $ui.ReportButton.Visibility = 'Collapsed'
    Add-UiHandler $ui.DetailsButton 'Click' { param($Source) $u = Get-UiRoot $Source; Set-RunDetails $u ("$($u.Text.Visibility)" -ne 'Visible') } 'Run window'
    Add-UiHandler $ui.StopButton 'Click' {
        param($Source)
        $u = Get-UiRoot $Source
        $item = Get-MenuItems $false | Where-Object { $_.Key -eq 'stop' }
        $message = Invoke-MenuItem $item $u.Root @() { param($Question) (Show-MenuQuestion $u $Question 'YesNo' 'Warning' -Yes $item.Yes) -eq 'Yes' }
        if ($message -and (Test-StopRequested)) { $u.StopButton.IsEnabled = $false; $u.StopButton.Content = 'Stopping...' }
    } 'Run window'
    Add-UiHandler $ui.ReportButton 'Click' { param($Source) Open-Report $Source.Tag } 'Run window'
    Add-UiHandler $ui.RestartButton 'Click' {
        param($Source)
        $u = Get-UiRoot $Source
        if (Test-AppInstalling $u.Root $u.Worker) { Show-MenuMessage $u 'Update Windows is installing its own new version. Press this again in a minute.'; return }
        if ((Show-MenuQuestion $u 'Restart the PC now? Save your work in other apps first.' 'YesNo' 'Warning' -Yes 'Restart') -ne 'Yes') { return }
        [void](Invoke-Shutdown '/a')   # one planned already (RestartWhenNeeded = 'auto') would be in the way
        if (Invoke-Shutdown '/r /t 5 /d p:2:17 /c "Restarting to finish installing updates."') { Show-MenuMessage $u "Windows didn't restart. Restart it from the Start menu." }
    } 'Run window'
    Add-UiHandler $ui.KeepButton 'Click' {
        param($Source)
        $u = Get-UiRoot $Source
        if (Invoke-Shutdown '/a') { Show-MenuMessage $u 'No restart is planned right now. If Windows says it restarts in a moment, press this again.'; return }
        $u.KeepButton.Visibility = 'Collapsed'
        Show-MenuMessage $u 'The PC stays on. Restart it yourself when it suits you: the updates finish then.'
    } 'Run window'
    if ($null -ne $Options -and -not (Test-RunInProgress)) { $ui.Worker = Start-HiddenRun $Root @($Options) }
    $timer = New-Object Windows.Threading.DispatcherTimer
    $timer.Interval = [timespan]::FromMilliseconds(400); $timer.Tag = $ui
    Add-UiHandler $timer 'Tick' { param($Source) Update-RunWindow $Source.Tag; Update-UiTheme $Source.Tag } 'Run window'
    Update-RunWindow $ui
    $timer.Start()
    try { [void](Show-UiWindow $ui) } finally { $timer.Stop() }
}

# ----- One command -----

# The script a command runs in: what it prints goes to $Log as it comes, and errors count (exit code 1).
function New-CommandScript([string]$Command, [string]$Log) {
    @"
`$ProgressPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
`$log = New-Object IO.StreamWriter '$($Log -replace "'", "''")', `$false, (New-Object Text.UTF8Encoding `$false)
`$log.AutoFlush = `$true
`$bad = `$false; `$part = ''; `$global:LASTEXITCODE = 0
try {
    & {
$Command
    } *>&1 | ForEach-Object {
        if (`$_ -is [Management.Automation.ErrorRecord]) {
            if ("`$(`$_.FullyQualifiedErrorId)" -notlike 'NativeCommandError*') { `$bad = `$true }
            "`$(`$_.Exception.Message)"
        } elseif (`$_ -is [Management.Automation.InformationRecord] -and `$_.MessageData -is [Management.Automation.HostInformationMessage]) {
            # Write-Host -NoNewline: what comes next is on the same line.
            `$part += "`$(`$_.MessageData.Message)"
            if (-not `$_.MessageData.NoNewLine) { `$part; `$part = '' }
        } else { `$_ }
    } | Out-String -Stream -Width 220 | ForEach-Object { `$log.WriteLine("`$_".TrimEnd()) }
} catch { `$bad = `$true; `$log.WriteLine("`$_") }
if (`$part) { `$log.WriteLine(`$part) }
if (`$LASTEXITCODE) { `$bad = `$true; `$log.WriteLine("(It ended with code `$LASTEXITCODE.)") }
`$log.Dispose()
exit [int]`$bad
"@
}

# Runs $Command without a terminal and shows what it prints. $Lead: a line about it. $Done: what to say when it went
# well. Nobody can answer a question it asks, so it gets none: the command must not need any. True when it went well;
# $CommandGoesOn says whether the window was closed before the end, and it goes on without it. -OnlyLooks: it changes
# nothing, so closing the window ends it, without asking.
function Show-CommandWindow([string]$Title, [string]$Command, [string]$Lead = '', [string]$Done = 'Done.', [switch]$OnlyLooks) {
    $log = Join-Path ([IO.Path]::GetTempPath()) "update-windows-$([guid]::NewGuid().ToString('N')).log"
    $none = "$log.in"
    [IO.File]::WriteAllText($log, ''); [IO.File]::WriteAllText($none, '')
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes((New-CommandScript $Command $log)))
    $ui = New-RunWindow -Title "Update Windows - $($Title.Substring(0, 1).ToLower())$($Title.Substring(1))" -Output
    $ui.Head.Text = $Title; $ui.Lead.Text = $Lead; $ui.Note.Text = ''
    $ui.Log = $log; $ui.DoneText = $Done; $ui.WentWell = $false; $ui.Ended = $false; $ui.OnlyLooks = [bool]$OnlyLooks
    $ui.Worker = Start-Process powershell.exe -WindowStyle Hidden -PassThru -RedirectStandardInput $none -ArgumentList '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $encoded
    [void]$ui.Worker.Handle
    $timer = New-Object Windows.Threading.DispatcherTimer
    $timer.Interval = [timespan]::FromMilliseconds(300); $timer.Tag = $ui
    Add-UiHandler $timer 'Tick' { param($Source) Update-CommandWindow $Source.Tag } 'Command window'
    Add-UiHandler $ui.Window 'Closing' {
        param($Source, $E)
        $u = $Source.Tag
        if ($u.Ended -or $u.Leaving) { return }
        if ($u.OnlyLooks) { Stop-CommandWindow $u; return }
        $page = [bool]$u.Host
        $E.Cancel = (Show-MenuQuestion $u "$(if ($page) { 'Leave this page?' } else { 'Close this window?' })`n`nIt isn't finished yet. It goes on by itself, but you won't see how it ends." 'YesNo' 'Question' -Yes $(if ($page) { 'Leave' } else { 'Close' })) -ne 'Yes'
    } 'Command window'
    $timer.Start()
    try { [void](Show-UiWindow $ui) } finally { $timer.Stop() }
    foreach ($f in $log, $none) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }
    $script:CommandGoesOn = -not $ui.Ended
    $ui.WentWell
}
# Ends the command, with what it started.
function Stop-CommandWindow($Ui) {
    $Ui.Ended = $true
    Stop-ChildProcesses $Ui.Worker.Id
    try { $Ui.Worker.Kill(); [void]$Ui.Worker.WaitForExit(2000) } catch { }   # it has just ended
}
function Update-CommandWindow($Ui) {
    if ($Ui.Ended) { return }
    $gone = $Ui.Worker.HasExited
    Update-RunText $Ui $Ui.Log
    if (-not $gone) { return }
    $Ui.Ended = $true
    $Ui.WentWell = $Ui.Worker.ExitCode -eq 0
    if ($Ui.OnlyLooks) { $Ui.Text.ScrollToHome() }   # to read from the top
    if ($Ui.WentWell) { Set-RunMark $Ui 0xEC61 'Good'; $Ui.Lead.Text = $Ui.DoneText }
    else { Set-RunMark $Ui 0xEA39 'Bad'; $Ui.Lead.Text = "That didn't go well. What it said is below." }
}
