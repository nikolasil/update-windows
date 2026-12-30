# The menu's windows for things a run found: the unused apps (uninstall them, or leave them out of
# the list), going back to an older version of an app the last run updated, comparing two runs, and
# more. Like the menu, they run as administrator. Each Show-* function returns a message for the menu
# to show when there is nothing to open, or $null.
#
# New-*Form builds a window (lib\Ui.ps1) and Set-*View fills it, so tests needn't show one. A row's
# Data is what the row is about: buttons act on that, never on a row's place, which sorting changes.
# The handlers aren't closures: they run while Show-* shows the window, and see its variables.

# Asks a question in a message box over $Owner: 'Yes', 'No' or 'Cancel'. $Yes, $No: the words on those
# buttons. With the 'Warning' icon Enter gives the safe answer.
function Show-MenuQuestion($Owner, [string]$Text, [string]$Buttons = 'YesNo', [string]$Icon = 'Question', [string]$Yes = 'Yes', [string]$No = $(if ($Buttons -eq 'YesNo') { 'Cancel' } else { 'No' })) {
    "$(Show-Message @($Owner, $Text, 'Update Windows', $Buttons, $Icon) -Labels @{ Yes = $Yes; No = $No })"
}

function Show-MenuMessage($Owner, [string]$Text, [string]$Icon = 'Information') {
    [void](Show-Message @($Owner, $Text, 'Update Windows', 'OK', $Icon))
}

# ----- What the windows share -----

# A date in a table: '14 August 2026'; what isn't a date stays as it is.
function Format-ListDate($Date) {
    if (-not $Date) { return '' }
    $en = [Globalization.CultureInfo]::InvariantCulture
    try { ([datetime]$Date).ToString('d MMMM yyyy', $en) } catch { "$Date" }
}

# When a run was, in words: 'on 4 December at 03:00'.
function Format-RunDate($Run) { try { Format-When ([datetime]$Run) } catch { "on $Run" } }

# The Bytes of the items together.
function Get-TotalBytes($Items) {
    $sum = 0.0
    foreach ($i in @($Items)) { if ($i) { $sum += [double]$i.Bytes } }
    $sum
}

# Beside the buttons: '2 apps ticked, 70.7 GB' ($Rows: the ticked ones); nothing for an empty table.
function Get-TickedText($Ui, $Rows, [string]$One, [string]$Many = "${One}s") {
    if (-not $Ui.Rows.Count) { return '' }
    $n = @($Rows).Count
    "$(Format-Count $n $One $Many) ticked$(if ($n) { ", $(Format-Size (Get-TotalBytes @($Rows | ForEach-Object Data)))" })"
}

# A control in the row above the table, after a word of what it is.
function Add-WindowFilter($Ui, [string]$Label, $Control) {
    $box = New-Object Windows.Controls.StackPanel
    $box.Orientation = 'Horizontal'; $box.Margin = '0,0,16,4'
    if ($Label) {
        $word = New-UiText $Label
        $word.VerticalAlignment = 'Center'; $word.Margin = '0,0,8,0'
        [void]$box.Children.Add($word)
    }
    $Control.VerticalAlignment = 'Center'
    [void]$box.Children.Add($Control)
    $Ui.Filters.Margin = '0,12,0,0'
    [void]$Ui.Filters.Children.Add($box)
}

# What a button does, or why it's off: a tooltip that's there when the button is off, too.
function Set-ButtonTip($Button, [string]$Text) {
    $Button.ToolTip = $Text
    [Windows.Controls.ToolTipService]::SetShowOnDisabled($Button, $true)
    [Windows.Automation.AutomationProperties]::SetHelpText($Button, $Text)
}

# Saves what a window lists ($Save does it): '' when that worked, else a sentence that says it didn't.
# The window shows the new list first, so it's right even when this fails.
function Save-WindowList([scriptblock]$Save) {
    $ErrorActionPreference = 'Stop'
    try { [void](& $Save); '' } catch { "Couldn't save the changed list, so it may show them again next time: $($_.Exception.Message)" }
}

# Where the keyboard starts when the window opens.
function Set-FirstFocus($Ui, $Control) { [Windows.Input.FocusManager]::SetFocusedElement($Ui.Window, $Control) }

function New-WindowCheckBox([string]$Text, [bool]$Checked) {
    $c = New-Object Windows.Controls.CheckBox
    $c.Content = $Text; $c.IsChecked = $Checked
    $c
}

# A window with something to pick at the left ($ui.Side, a panel) and a text at the right: @{ Window;
# Summary; Filters; Side; Text; Count; Bar; CloseButton }.
function New-TextWindow([string]$Title, [string]$Summary, [double]$Width = 1000, [double]$Height = 640, [double]$SideWidth = 240) {
    $ui = New-UiWindow -Title "Update Windows - $($Title.Substring(0, 1).ToLower())$($Title.Substring(1))" -Width $Width -Height $Height -MinWidth 640 -MinHeight 400 -Xaml @'
<Grid><Grid.RowDefinitions><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
  <Grid Margin="24,12,24,16"><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
    <TextBlock x:Name="Head" Style="{StaticResource Title}"/>
    <TextBlock x:Name="Summary" Grid.Row="1" Style="{StaticResource Lead}"/>
    <WrapPanel x:Name="Filters" Grid.Row="2"/>
    <Grid Grid.Row="3" Margin="0,12,0,0"><Grid.ColumnDefinitions><ColumnDefinition x:Name="SideColumn" MinWidth="120"/><ColumnDefinition Width="8"/><ColumnDefinition Width="*" MinWidth="200"/></Grid.ColumnDefinitions>
      <Grid x:Name="Side"/>
      <GridSplitter Grid.Column="1" HorizontalAlignment="Stretch" Background="Transparent" Focusable="False"/>
      <Border Grid.Column="2" Style="{StaticResource CardBorder}">
        <TextBox x:Name="Text" IsReadOnly="True" AcceptsReturn="True" FontFamily="Consolas" FontSize="12" Margin="1" Padding="12,10" TextWrapping="NoWrap" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto">
          <TextBox.Template><ControlTemplate TargetType="TextBox">
            <Grid Background="Transparent"><ScrollViewer x:Name="PART_ContentHost" Padding="{TemplateBinding Padding}" Focusable="False">
              <ScrollViewer.Resources><SolidColorBrush x:Key="{x:Static SystemColors.ControlBrushKey}" Color="Transparent"/></ScrollViewer.Resources></ScrollViewer>
              <Border x:Name="Line" BorderThickness="0,0,0,2" CornerRadius="4" BorderBrush="{DynamicResource Accent}" Visibility="Hidden" IsHitTestVisible="False"/></Grid>
            <ControlTemplate.Triggers><Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Line" Property="Visibility" Value="Visible"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></TextBox.Template>
        </TextBox>
      </Border>
    </Grid>
  </Grid>
  <Border Grid.Row="1" Style="{StaticResource BarBorder}"><DockPanel Margin="24,12" LastChildFill="True">
    <StackPanel x:Name="Bar" DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center"/>
    <TextBlock x:Name="Count" VerticalAlignment="Center" TextWrapping="Wrap" AutomationProperties.LiveSetting="Polite"/>
  </DockPanel></Border>
</Grid>
'@
    foreach ($n in 'Summary', 'Filters', 'Side', 'Text', 'Bar', 'Count') { $ui[$n] = $ui.Window.FindName($n) }
    $ui.Window.FindName('Head').Text = $Title
    $ui.Summary.Text = $Summary
    $ui.Window.FindName('SideColumn').Width = New-Object Windows.GridLength $SideWidth
    $ui.CloseButton = Add-UiBarButton $ui 'Close'
    $ui.CloseButton.IsCancel = $true
    $ui
}

# Whether a window with switches may close: with $Changes not applied yet it asks once what to do with them.
# $Apply gets $Ui, and gives $false when that didn't work.
function Confirm-ListClose($Ui, [int]$Changes, [scriptblock]$Apply) {
    if (-not $Changes -or $Ui.Leaving) { return $true }
    $answer = Show-MenuQuestion $Ui "Apply your changes?`n`n$(Format-Count $Changes 'change') not applied yet." 'YesNoCancel' 'Question' -Yes 'Apply' -No "Don't apply"
    if ($answer -eq 'Yes') { return (& $Apply $Ui) -ne $false }
    $answer -eq 'No'
}

# ----- Unused apps -----

# The unused apps state (Read-UnusedAppsState) without the apps named in $Names.
function Remove-AppsFromUnusedState([hashtable]$State, [string[]]$Names) {
    $copy = @{}
    foreach ($k in $State.Keys) { $copy[$k] = $State[$k] }
    $copy.Apps = @($State.Apps | Where-Object { $Names -notcontains $_.Name })
    $copy
}

# The unused apps state without the apps uninstalled since (their registry key is gone).
function Select-StillInstalledApps([hashtable]$State) {
    $gone = @($State.Apps | Where-Object { $_.Key -and -not (Test-Path -LiteralPath $_.Key) } | ForEach-Object Name)
    if ($gone.Count) { Remove-AppsFromUnusedState $State $gone } else { $State }
}

# The unused apps window: a New-UiListWindow with UninstallButton and IgnoreButton; each row's Data is
# the app.
function New-UnusedAppsForm([hashtable]$State) {
    $ui = New-UiListWindow -Title 'Unused apps' -TickBoxes -Width 900 -Height 640 -Columns @(
        @{ Title = 'App'; Width = '*' }
        @{ Title = 'Size'; Width = 110; Align = 'Right' }
        @{ Title = 'Last used'; Width = 210 })
    $ui.IgnoreButton = Add-UiBarButton $ui 'Leave out of the list' -NeedsTicks
    $ui.UninstallButton = Add-UiBarButton $ui 'Uninstall...' -NeedsTicks
    Set-ButtonTip $ui.IgnoreButton "Keeps the ticked apps, and doesn't list them here again"
    Set-ButtonTip $ui.UninstallButton "Opens the ticked apps' uninstallers, one by one"
    Set-FirstFocus $ui $ui.List
    $ui.CountText = { param($Rows) Get-TickedText $Ui $Rows 'app' }
    Set-UiSort $ui 1 -Down
    Set-UnusedAppsView $ui $State
    $ui
}

# Fills the window ($Ui from New-UnusedAppsForm) with the apps, biggest first.
function Set-UnusedAppsView($Ui, [hashtable]$State) {
    $apps = @($State.Apps)
    $Ui.Summary.Text = if ($apps.Count) { "$(Format-Count $apps.Count 'app') not opened in $($State.Days) days or more, $(Format-Size (Get-TotalBytes $apps)) in all. Found by the run $(Format-RunDate $State.Run). Tick the ones you don't need." }
    $Ui.Empty.Text = "No unused apps, as of the run $(Format-RunDate $State.Run).`nThe next run looks again."
    $Ui.Note.Text = if ($apps.Count) { "Last used: when Windows last started one of its programs (its records go back to $(Format-ListDate $State.Since)). An app that only works in the background can be listed while you still need it." }
    $Ui.CountNote.Text = if ($apps.Count) { "Uninstall asks for each app. Leave out keeps it and hides it here." }
    Set-UiRows $Ui @(foreach ($a in $apps) {
        New-UiRow @("$($a.Name)", (Format-Size ([double]$a.Bytes)), $(if ("$($a.LastUsed)") { Format-ListDate $a.LastUsed } else { 'not since the records began' })) `
            -Data $a -Tip "$($a.Name)" -Sort @($null, [double]$a.Bytes, "$($a.LastUsed)")
    })
}

# Runs a helper ($Command, with $Parameters) in the background while the window waits: it can still be moved, and
# closing it ends the work ($Command has to take -Stop). Returns what it gives. Closed meanwhile, it ends the handler it's
# called from instead (OperationCanceledException: see Invoke-UiHandler), so nothing is done with half an answer.
function Invoke-UiJob($Ui, [string]$Command, [hashtable]$Parameters) {
    $stop = New-Object Threading.CancellationTokenSource
    $rs = [runspacefactory]::CreateRunspace(); $rs.Open()
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript('param($Helpers, $Command, $Parameters) . $Helpers; & $Command @Parameters').AddArgument((Join-Path $PSScriptRoot 'StepHelpers.ps1')).AddArgument($Command).AddArgument($Parameters + @{ Stop = $stop.Token })
    $shown = Test-UiShown $Ui
    # Those left before, once they have ended.
    foreach ($old in @($script:UiLeftJobs)) { if ($old.Job.IsCompleted) { $old.Shell.Dispose(); $old.Runspace.Dispose(); [void]$script:UiLeftJobs.Remove($old) } }
    $left = $false
    Set-UiBusy $Ui $true -PageOnly
    try {
        $job = $ps.BeginInvoke()
        while (-not $job.IsCompleted -and -not $left) {
            Update-UiNow
            if ($shown -and -not (Test-UiShown $Ui)) { $left = $true; $stop.Cancel() }
            [void]$job.AsyncWaitHandle.WaitOne($(if ($left) { 300 } else { 30 }))
        }
        if ($left) { throw (New-Object OperationCanceledException) }
        $ps.EndInvoke($job)
    } finally {
        Set-UiBusy $Ui $false -PageOnly
        # One that can't stop at once (winget is answering, say) isn't waited for: the next page opens now.
        if ($left -and -not $job.IsCompleted) { [void]$script:UiLeftJobs.Add(@{ Job = $job; Shell = $ps; Runspace = $rs }) } else { $ps.Dispose(); $rs.Dispose(); $stop.Dispose() }
    }
}
$script:UiLeftJobs = New-Object Collections.ArrayList

# Runs an uninstall command (from ConvertTo-UninstallCommand) and waits for it, except for a link
# (steam://...), which hands it to the app that owns it.
# $App: it waits until that one's uninstaller has closed, and what it started (many go on in a copy of themselves,
# for as long as the app is still there; 15 minutes at most). $Ui stays drawn and open meanwhile.
function Start-Uninstall([hashtable]$Command, $Ui, $App) {
    if ($Command.Url) { Open-AsUser $Command.Url; return }   # not as administrator
    $how = @{ FilePath = $Command.File; PassThru = $true; ErrorAction = 'Stop' }
    if ("$($Command.Arguments)".Trim()) { $how.ArgumentList = $Command.Arguments }
    $p = Start-Process @how
    if (-not $p) { return }
    if ($Ui) { $Ui.Stays = $true; Set-UiBusy $Ui $true }
    try {
        while (-not $p.HasExited) { if ($Ui) { Update-UiNow }; Start-Sleep -Milliseconds 200 }
        $until = (Get-Date).AddMinutes(15)
        while ((Get-Date) -lt $until -and $App -and (Get-CurrentUninstall $App) -and @(Get-CimInstance Win32_Process -Filter "ParentProcessId=$($p.Id)" -ErrorAction SilentlyContinue).Count) {
            for ($i = 0; $i -lt 5; $i++) { if ($Ui) { Update-UiNow }; Start-Sleep -Milliseconds 200 }
        }
    } finally { if ($Ui) { Set-UiBusy $Ui $false; $Ui.Stays = $false } }
}

function Show-UnusedApps([string]$Root) {
    $state = Read-UnusedAppsState $Run.LogRoot
    if (-not $state) { return 'No list yet: the next run looks for apps you no longer use.' }
    # The handlers below change the state: keep it in a box they can update.
    $box = @{ State = Select-StillInstalledApps $state }
    $ui = New-UnusedAppsForm $box.State
    Add-UiHandler $ui.UninstallButton 'Click' {
        $picked = @(Get-UiTicked $ui | ForEach-Object { $_.Data })
        if (-not $picked.Count) { Show-MenuMessage $ui 'Tick the apps to uninstall first.'; return }
        $started = @(); $skipped = @()
        foreach ($app in $picked) {
            $name = "$($app.Name)"
            $now = Get-CurrentUninstall $app
            if (-not $now) { $skipped += "$name (it isn't as the list has it any more: the next run looks again)"; continue }
            $command = ConvertTo-UninstallCommand $now.Text
            if (-not $command) { $skipped += "$name (it has no uninstaller of its own: try Windows Settings > Apps > Installed apps)"; continue }
            # (Several: No goes on with the next one, Cancel stops.)
            $several = $picked.Count -gt 1
            $how = if ($now.User) { "It is installed for you only: Windows' list of installed apps opens. Uninstall it there." }
                   else { "Its own uninstaller opens: follow it there. It starts $(if ($command.Url) { $command.Url } else { $command.File })." }
            $answer = Show-MenuQuestion $ui "Uninstall $name ($(Format-Size ([double]$app.Bytes)))?`n`n$how To get the app back you'd install it again." $(if ($several) { 'YesNoCancel' } else { 'YesNo' }) 'Warning' -Yes 'Uninstall' -No $(if ($several) { 'Skip this one' } else { 'Cancel' })
            if ($answer -eq 'Cancel') { break }
            if ($answer -ne 'Yes') { continue }
            if ($now.User) { Open-AsUser 'ms-settings:appsfeatures'; $started += $name; continue }
            if (-not $started.Count) {
                Set-UiBusy $ui $true
                try { [void](New-SafetyRestorePoint "uninstalling $name") } finally { Set-UiBusy $ui $false }
            }
            try { Start-Uninstall $command $ui $app; $started += $name } catch { $skipped += "$name ($_)" }
        }
        $before = @($box.State.Apps | ForEach-Object Name)
        $box.State = Select-StillInstalledApps $box.State
        $gone = @($before | Where-Object { @($box.State.Apps | ForEach-Object Name) -notcontains $_ })
        Set-UnusedAppsView $ui $box.State
        $unsaved = Save-WindowList { Save-UnusedAppsState $Run.LogRoot $box.State }
        $waiting = @($started | Where-Object { $gone -notcontains $_ })
        $lines = @()
        if ($gone.Count) { $lines += "Uninstalled: $($gone -join ', ')." }
        if ($waiting.Count) { $lines += "Still installed: $($waiting -join ', '). Its uninstaller may still be open (or was cancelled); Steam and other launchers finish it there. The list drops it once it's gone." }
        if ($skipped.Count) { $lines += "Not uninstalled: $($skipped -join '; ')." }
        if ($unsaved) { $lines += $unsaved }
        if ($lines.Count) { Show-MenuMessage $ui ($lines -join "`n`n") }
    } 'Unused apps'
    Add-UiHandler $ui.IgnoreButton 'Click' {
        $picked = @(Get-UiTicked $ui | ForEach-Object { "$($_.Data.Name)" })
        if (-not $picked.Count) { Show-MenuMessage $ui 'Tick the apps to leave out first.'; return }
        try { [void](Add-LocalSettingItems $Root 'UnusedAppsIgnore' $picked) }
        catch { Show-MenuMessage $ui "Couldn't save the settings: $_" 'Error'; return }
        $box.State = Remove-AppsFromUnusedState $box.State $picked
        Set-UnusedAppsView $ui $box.State
        # (If this fails, the settings leave them out at the next run all the same.)
        $unsaved = Save-WindowList { Save-UnusedAppsState $Run.LogRoot $box.State }
        Show-MenuMessage $ui "Left out of the list from now on: $($picked -join ', ').`n`nTo list them again, take them out of `"$(Get-SettingTitle 'UnusedAppsIgnore')`" in the settings (Health checks).$(if ($unsaved) { "`n`n$unsaved" })"
    } 'Unused apps'
    [void](Show-UiWindow $ui)
    $null
}

# ----- Going back to an older version -----

# The undo window: a New-UiListWindow with RunBox, KeepBox and GoButton (on while a row that can go
# back is picked); each row's Data is the change. $Runs: Get-AppListRuns entries that have both lists.
function New-UndoForm($Runs) {
    $ui = New-UiListWindow -Title 'Go back to an older version' -Width 1040 -Height 620 -Columns @(
        @{ Title = 'Name'; Width = '*'; Min = 140 }
        @{ Title = 'Installed with'; Width = 110 }
        @{ Title = 'Before the run'; Width = 130 }
        @{ Title = 'After the run'; Width = 130 }
        @{ Title = 'Can it go back?'; Width = 170 })
    $ui.RunBox = New-UiComboBox @($Runs | ForEach-Object Run) -Name 'Run'
    $ui.RunBox.MinWidth = 170
    Add-WindowFilter $ui 'Run' $ui.RunBox
    $ui.GoButton = Add-UiBarButton $ui 'Go back...'
    $ui.KeepBox = New-WindowCheckBox 'and keep it at that version' $true
    $ui.KeepBox.VerticalAlignment = 'Center'; $ui.KeepBox.Margin = '16,0,8,0'
    $ui.Bar.Children.Insert(0, $ui.KeepBox)
    $ui.Note.Text = "Go back installs the version from before the run. Unless you keep it at that version, the next run updates it again. Grey ones can't go back: they're new, or weren't installed with a tool that has their older versions."
    Set-FirstFocus $ui $ui.List
    Add-UiHandler $ui.List 'SelectionChanged' { param($Source) Update-UndoPick (Get-UiRoot $Source) } 'Go back'
    Update-UndoPick $ui
    $ui
}

# Says beside the button what is picked, and has the button on when that can go back.
function Update-UndoPick($Ui) {
    $change = if ($Ui.List.SelectedItem) { $Ui.List.SelectedItem.Data }
    $can = [bool]($change -and (Get-UndoCommand $change))
    $Ui.GoButton.IsEnabled = $can
    Set-ButtonTip $Ui.GoButton $(if ($can) { 'Puts the older version back, after asking' } else { 'Pick one that can go back first' })
    $Ui.Count.Text = if ($can) { "$($change.Name), back to $($change.Before)" } elseif ($change) { "$($change.Name) can't go back from here" } else { '' }
}

# Fills the window with what changed in the run $Entry (Get-AppListRuns), the ones that can go back first.
function Set-UndoView($Ui, $Entry) {
    $changes = @(Get-RunAppChanges $Entry)
    $rows = @($changes | Where-Object { Get-UndoCommand $_ }) + @($changes | Where-Object { -not (Get-UndoCommand $_) })
    $can = @($changes | Where-Object { Get-UndoCommand $_ }).Count
    $Ui.Summary.Text = if ($changes.Count) { "$(Format-Count $changes.Count 'change') in the run on $($Entry.Run); $can can go back to the version from before. If an update broke something, pick it and press Go back." }
    $Ui.Empty.Text = "Nothing changed version in the run on $($Entry.Run)."
    Set-UiRows $Ui @(foreach ($c in $rows) {
        $command = Get-UndoCommand $c
        New-UiRow @("$($c.Name)", "$($c.List)", $(if ($c.Before) { "$($c.Before)" } else { 'new' }), $(if ($c.After) { "$($c.After)" } else { 'removed' }), $(if ($command) { 'Yes' } elseif (-not $c.Before) { 'No, it was new' } else { 'No older version available' })) `
            -Data $c -Tone $(if ($command) { '' } else { 'Dim' }) -Tip $command
    })
    Update-UndoPick $Ui
}

# Picks the app $Name in the undo window, if it's there.
function Select-UndoApp($Ui, [string]$Name) {
    $row = @($Ui.Rows | Where-Object { "$($_.Data.Name)" -eq $Name })[0]
    if (-not $row) { return }
    $Ui.List.SelectedItem = $row
    $Ui.List.ScrollIntoView($row)
}

# $PickRun and $PickName (from the report's Go back link) pick a run and an app in it.
function Show-UndoWindow([string]$Root, [string]$PickRun, [string]$PickName) {
    $runs = @(Get-AppListRuns $Run.LogRoot | Where-Object { $_.Before -and $_.After })
    if (-not $runs.Count) { return "No run has saved its lists of installed apps yet, so there's nothing to go back to. Runs save them when `"$(Get-SettingTitle 'SaveAppLists')`" is on in the settings." }
    $ui = New-UndoForm $runs
    Add-UiHandler $ui.RunBox 'SelectionChanged' { if ($ui.RunBox.SelectedIndex -ge 0) { Set-UndoView $ui $runs[$ui.RunBox.SelectedIndex] } } 'Go back'
    $first = if ($PickRun) { [array]::IndexOf(@($runs | ForEach-Object Run), $PickRun) } else { -1 }
    $ui.RunBox.SelectedIndex = [math]::Max(0, $first)
    if ($PickName) {
        Select-UndoApp $ui $PickName
        # Once the window shows: at the row picked, with the keyboard there too.
        Add-UiHandler $ui.Window 'ContentRendered' {
            $row = $ui.List.SelectedItem
            if (-not $row) { return }
            $ui.List.ScrollIntoView($row); $ui.List.UpdateLayout()
            $item = $ui.List.ItemContainerGenerator.ContainerFromItem($row)
            if ($item) { [void]$item.Focus() }
        } 'Go back'
    }
    Add-UiHandler $ui.GoButton 'Click' {
        $row = $ui.List.SelectedItem
        $change = if ($row) { $row.Data }
        $command = if ($change) { Get-UndoCommand $change }
        if (-not $command) { Show-MenuMessage $ui 'Pick a row that has a command to go back first.'; return }
        $keep = [bool]$ui.KeepBox.IsChecked
        $question = "Put $($change.Name) back to $($change.Before)?`n`nThis runs:`n$command" +
                    $(if ($keep) { "`n`nLater runs then keep it at that version." })
        if ((Show-MenuQuestion $ui $question 'YesNo' 'Warning' -Yes 'Go back') -ne 'Yes') { return }
        Set-UiBusy $ui $true
        try { [void](New-SafetyRestorePoint "going back to $($change.Name) $($change.Before)") } finally { Set-UiBusy $ui $false }
        # Nobody can answer winget there: its agreements were accepted when the app was installed.
        $run = if ($command -like 'winget install *') { "$command --accept-package-agreements --accept-source-agreements --disable-interactivity" } else { $command }
        $what = "$($change.Name) $($change.Before)"
        $well = Show-CommandWindow "Going back to $what" $run $command "$what is back.$(if ($keep) { ' Later runs keep it at that version.' })"
        if (-not $well -and -not $script:CommandGoesOn) { return }   # closed early, it still goes back
        if ($keep) {
            try { [void](Add-LocalSettingItems $Root 'KeepPackages' @("$($change.Name)")) }
            catch { Show-MenuMessage $ui "It went back, but the settings couldn't be saved: $_" 'Error'; return }
        }
        if ($keep) { Show-MenuMessage $ui "Later runs keep $what. To let it update again, take it out of '$(Get-SettingTitle 'KeepPackages')' in the settings (What gets updated)." }
    } 'Go back'
    [void](Show-UiWindow $ui)
    $null
}

# ----- Comparing two runs -----

# The compare window: @{ Window; First; Second; CompareButton }, both lists with $Runs (newest first),
# the second run picked in the first and the newest in the second.
function New-CompareForm([string[]]$Runs) {
    $ui = New-UiWindow -Title 'Update Windows - compare two runs' -Width 480 -Fixed -Xaml @'
<Grid><Grid.RowDefinitions><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
  <StackPanel Margin="24,12,24,24" VerticalAlignment="Top">
    <TextBlock Style="{StaticResource Title}" Text="Compare two runs"/>
    <TextBlock Style="{StaticResource Lead}" Text="Side by side: how each step went, the measurements, and the apps and packages that differ. It opens in your browser."/>
    <Grid x:Name="Fields" Margin="0,20,0,0" HorizontalAlignment="Left">
      <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="260"/></Grid.ColumnDefinitions>
      <Grid.RowDefinitions><RowDefinition/><RowDefinition Height="8"/><RowDefinition/><RowDefinition Height="20"/><RowDefinition/></Grid.RowDefinitions>
      <TextBlock Text="Compare the run on" VerticalAlignment="Center" Margin="0,0,16,0"/>
      <TextBlock Text="with the run on" Grid.Row="2" VerticalAlignment="Center" Margin="0,0,16,0"/>
    </Grid>
  </StackPanel>
  <Border Grid.Row="1" Style="{StaticResource BarBorder}"><StackPanel x:Name="Bar" Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="24,12"/></Border>
</Grid>
'@
    $ui.Bar = $ui.Window.FindName('Bar')
    $ui.First = New-UiComboBox $Runs -Name 'Compare the run on'
    $ui.Second = New-UiComboBox $Runs -Name 'with the run on'
    if ($Runs.Count -ge 2) { $ui.First.SelectedIndex = 1; $ui.Second.SelectedIndex = 0 }
    $fields = $ui.Window.FindName('Fields')
    foreach ($c in $ui.First, $ui.Second) { [Windows.Controls.Grid]::SetColumn($c, 1); [void]$fields.Children.Add($c) }
    [Windows.Controls.Grid]::SetRow($ui.Second, 2)
    $ui.CompareButton = New-UiButton 'Compare' 'AccentButton'
    $ui.CompareButton.IsDefault = $true; $ui.CompareButton.MinWidth = 88; $ui.CompareButton.HorizontalAlignment = 'Left'
    [Windows.Controls.Grid]::SetRow($ui.CompareButton, 4); [Windows.Controls.Grid]::SetColumn($ui.CompareButton, 1)
    [void]$fields.Children.Add($ui.CompareButton)
    $ui.CloseButton = Add-UiBarButton $ui 'Close'
    $ui.CloseButton.IsCancel = $true
    $ui.Fixed = $false   # a page over the main window, small only by itself
    Set-FirstFocus $ui $ui.First
    $ui
}

function Show-CompareRuns {
    $runs = @(Get-RunHistory | ForEach-Object Run | Sort-Object -Unique -Descending)
    if ($runs.Count -lt 2) { return 'There need to be two runs to compare.' }
    $ui = New-CompareForm $runs
    Add-UiHandler $ui.CompareButton 'Click' {
        $a = "$($ui.First.SelectedItem)"; $b = "$($ui.Second.SelectedItem)"
        if ($a -eq $b) { Show-MenuMessage $ui 'Pick two different runs.'; return }
        try { Open-Report (Write-RunComparePage $a $b) }
        catch { Show-MenuMessage $ui "Couldn't compare them: $_" 'Error' }
    } 'Compare two runs'
    [void](Show-UiWindow $ui)
    $null
}

# ----- All reports -----

# Every HTML page in the logs folder, newest first in each group: @{ Path; Group; Title; Result; Sort }.
# $History: history.csv rows, for how each run went. A page of a kind not known here is listed too.
function Get-ReportPages([string]$LogRoot, $History) {
    $en = [Globalization.CultureInfo]::InvariantCulture
    $byRun = @{}
    foreach ($r in @($History)) { if ($r) { if (-not $byRun["$($r.Run)"]) { $byRun["$($r.Run)"] = New-Object Collections.ArrayList }; [void]$byRun["$($r.Run)"].Add($r) } }
    $order = 'Overview', 'Months', 'Runs', 'Others'
    $root = (Get-Item -LiteralPath $LogRoot -ErrorAction SilentlyContinue).FullName
    if (-not $root) { return }
    $pages = foreach ($f in Get-ChildItem -LiteralPath $root -Recurse -Filter '*.html' -File -ErrorAction SilentlyContinue) {
        $rel = $f.FullName.Substring($root.Length).TrimStart('\')
        $page = @{ Path = $f.FullName; Group = 'Others'; Title = $rel; Result = ''; Sort = $f.LastWriteTime.ToString('yyyy-MM-dd HH:mm') }
        if ($rel -eq 'History.html') { $page.Group = 'Overview'; $page.Title = 'History'; $page.Result = 'Every run, with charts' }
        elseif ($rel -eq 'Compare.html') { $page.Group = 'Overview'; $page.Title = 'The last comparison of two runs'; $page.Result = "Made $(Format-When $f.LastWriteTime)" }
        elseif ($rel -match '^Monthly\\(\d{4}-\d\d)\.html$') {
            $page.Group = 'Months'; $page.Sort = $Matches[1]
            $page.Title = [datetime]::ParseExact($Matches[1], 'yyyy-MM', $en).ToString('MMMM yyyy', $en); $page.Result = 'All its runs together'
        } elseif ($rel -match '^Report\\.*?(\d{4}-\d\d-\d\d)_(\d\d)(\d\d)\d*\.html$') {
            $page.Group = 'Runs'; $page.Sort = "$($Matches[1]) $($Matches[2]):$($Matches[3])"
            $page.Title = "$(Format-ListDate $Matches[1]), $($page.Sort.Substring(11))"
            $steps = @($byRun[$page.Sort] | Where-Object { $_ })
            $failed = @($steps | Where-Object { "$($_.Status)" -like 'FAILED*' }).Count
            $warned = @($steps | Where-Object { "$($_.Status)" -like '*warnings*' }).Count
            $page.Result = if (-not $steps.Count) { '' } elseif ($failed) { "$failed failed$(if ($warned) { ", $warned with warnings" })" } elseif ($warned) { "$warned with warnings" } else { 'All OK' }
        }
        [pscustomobject]$page
    }
    foreach ($g in $order) { $pages | Where-Object { $_.Group -eq $g } | Sort-Object Sort -Descending }
}

# The window with $Pages (Get-ReportPages): a New-UiListWindow with OpenButton; each row's Data is the page. Without
# $Pages, Set-AllReportsView fills it later.
function New-AllReportsForm($Pages) {
    $ui = New-UiListWindow -Title 'All reports' -Width 820 -Height 640 -Columns @(
        @{ Title = 'Report'; Width = '*' }
        @{ Title = 'Result'; Width = 260 })
    $ui.OpenButton = Add-UiBarButton $ui 'Open' -Accent
    $ui.OpenButton.IsEnabled = $false
    $ui.OpenButton.IsDefault = $true
    Set-ButtonTip $ui.OpenButton 'Opens the report picked in your browser'
    Set-FirstFocus $ui $ui.List
    Add-UiHandler $ui.List 'SelectionChanged' { param($Source) (Get-UiRoot $Source).OpenButton.IsEnabled = $null -ne $Source.SelectedItem } 'All reports'
    $ui.Summary.Text = 'Every run writes a report of what it did and found. Pick one and press Open, or double-click it: it opens in your browser.'
    $ui.Empty.Text = 'Looking for the reports...'
    if ($PSBoundParameters.ContainsKey('Pages')) { Set-AllReportsView $ui $Pages }
    $ui
}

function Set-AllReportsView($Ui, $Pages) {
    $Ui.Empty.Text = 'No reports yet. The next run writes the first one.'
    Set-UiRows $Ui @(foreach ($p in @($Pages | Where-Object { $_ })) {
        $tone = @{}
        if ($p.Result -match 'failed') { $tone.Tone = 'Bad' }
        New-UiRow @($p.Title, $p.Result) -Data $p -Group $p.Group -Sort @($p.Sort, $null) @tone
    })
}

function Show-AllReports {
    $ui = New-AllReportsForm
    Set-UiFill $ui { Set-AllReportsView $ui @(Get-ReportPages $Run.LogRoot (Get-RunHistory)) } 'All reports'
    $open = { param($Page) if (Test-Path -LiteralPath $Page.Path) { Open-Report $Page.Path } else { Show-MenuMessage $ui "It's no longer there: $($Page.Path)" } }
    Add-UiHandler $ui.OpenButton 'Click' { if ($ui.List.SelectedItem) { & $open $ui.List.SelectedItem.Data } } 'All reports'
    # A double-click on a row, not on a header or the scroll bar.
    Add-UiHandler $ui.List 'MouseDoubleClick' {
        param($Source, $E)
        $item = [Windows.Controls.ItemsControl]::ContainerFromElement($Source, $E.OriginalSource)
        if ($item -is [Windows.Controls.ListViewItem]) { & $open $item.Content.Data }
    } 'All reports'
    [void](Show-UiWindow $ui)
    $null
}

# ----- What starts with Windows -----

# Where a startup app is set, in words (Get-StartupApps' Where).
function Format-StartupWhere([string]$Where) {
    $who = if ($Where -like '*all users*') { 'Everyone' } elseif ($Where -like '*(you)*') { 'Only you' } else { return $Where }
    if ($Where -like 'Startup folder*') { "$who (Startup folder)" } else { $who }
}

# The startup apps window: a New-UiListWindow with ApplyButton (on once a switch was changed) - each
# row's switch on when the app is; its Data is the app (from Get-StartupApps). Without $Apps, Set-StartupAppsView
# fills it later.
function New-StartupAppsForm($Apps) {
    $ui = New-UiListWindow -Title 'What starts with Windows' -Switches -Width 1000 -Height 640 -Columns @(
        @{ Title = 'Name'; Width = 240 }
        @{ Title = 'Starts for'; Width = 190 }
        @{ Title = 'What it runs'; Width = '*' })
    $ui.Empty.Text = 'Looking at what starts with Windows...'
    $ui.Note.Text = "Apps from the Microsoft Store aren't in this list: Store apps opens their switches in Windows Settings. You can switch anything back on here. A scheduled task that's off doesn't run at its other times either."
    $ui.StoreButton = Add-UiBarButton $ui 'Store apps...'
    Add-UiHandler $ui.StoreButton 'Click' { Open-AsUser 'ms-settings:startupapps' } 'What starts with Windows'
    $ui.ApplyButton = Add-UiBarButton $ui 'Apply' -Accent
    $ui.CountText = {
        $n = @(Get-StartupChanges $Ui.Rows).Count
        $Ui.ApplyButton.IsEnabled = $n -gt 0
        $Ui.CountNote.Text = if ($n) { 'Nothing changes before you press Apply.' }
        if ($n) { "$(Format-Count $n 'change') to apply" }
    }
    Set-ButtonTip $ui.ApplyButton 'Switches what you changed, from the next sign-in'
    Set-FirstFocus $ui $ui.List
    if ($PSBoundParameters.ContainsKey('Apps')) { Set-StartupAppsView $ui $Apps }
    $ui
}

function Set-StartupAppsView($Ui, $Apps) {
    $apps = @($Apps | Sort-Object { -not $_.Enabled }, { $_.Where }, { $_.Name })
    $on = @($apps | Where-Object Enabled).Count
    $Ui.Empty.Text = 'Nothing starts with Windows.'
    $Ui.Summary.Text = if ($apps.Count) { "$on of the $($apps.Count) listed here start with Windows. Switch off what you don't need: it stays installed and works when you open it. Not sure? Leave it on." }
    Set-UiRows $Ui @(foreach ($a in $apps) { New-UiRow @("$($a.Name)", (Format-StartupWhere $a.Where), "$($a.Command)") -Data $a -Ticked:([bool]$a.Enabled) -Tip "$($a.Command)" })
}

# The rows whose switch differs from whether they're on: @{ App; Enabled (what it should become) }.
function Get-StartupChanges($Rows) {
    @(foreach ($r in @($Rows)) { if ($r -and [bool]$r.Ticked -ne [bool]$r.Data.Enabled) { @{ App = $r.Data; Enabled = [bool]$r.Ticked } } })
}

function Show-StartupApps {
    $ui = New-StartupAppsForm
    Set-UiFill $ui { Set-StartupAppsView $ui @(Get-StartupApps) } 'What starts with Windows'
    $apply = {
        param($Ui)
        $changes = @(Get-StartupChanges $Ui.Rows)
        $failed = @()
        foreach ($c in $changes) {
            try { Set-StartupAppEnabled $c.App $c.Enabled } catch { $failed += "$($c.App.Name): $_" }
        }
        Set-StartupAppsView $Ui @(Get-StartupApps)
        $done = $changes.Count - $failed.Count
        Show-MenuMessage $Ui ($(if ($done) { "Switched $(Format-Count $done 'app'). It counts from the next sign-in." } else { 'Nothing was switched.' }) + $(if ($failed.Count) { "`n`nCouldn't switch:`n$($failed -join "`n")" }))
        -not $failed.Count
    }
    Add-UiHandler $ui.ApplyButton 'Click' { [void](& $apply $ui) } 'What starts with Windows'
    Add-UiHandler $ui.Window 'Closing' { param($Source, $E) if (-not (Confirm-ListClose $Source.Tag @(Get-StartupChanges $Source.Tag.Rows).Count $apply)) { $E.Cancel = $true } } 'What starts with Windows'
    [void](Show-UiWindow $ui)
    $null
}

# ----- Extra steps -----

# The extra steps window: a New-UiListWindow with ApplyButton (on once a switch was changed); each row's Data is
# @{ Name; On } (On: as it's saved).
function New-ExtraStepsForm {
    $ui = New-UiListWindow -Title 'Extra steps' -Switches -Width 860 -Height 560 -Columns @(
        @{ Title = 'Step'; Width = 240 }
        @{ Title = 'What it updates'; Width = '*' })
    $ui.Summary.Text = 'Things this PC has that runs can update too. Switch on the ones you want: every full run then updates them.'
    $ui.Empty.Text = 'Looking at what this PC has...'
    $ui.ApplyButton = Add-UiBarButton $ui 'Apply' -Accent
    Set-ButtonTip $ui.ApplyButton 'Saves what you switched, for the next run'
    $ui.CountText = {
        $n = @(Get-ExtraStepChanges $Ui.Rows).Count
        $Ui.ApplyButton.IsEnabled = $n -gt 0
        $Ui.CountNote.Text = if ($n) { 'Nothing changes before you press Apply.' }
        if ($n) { "$(Format-Count $n 'change') to apply" }
    }
    $ui.ApplyButton.IsEnabled = $false
    Set-FirstFocus $ui $ui.List
    $ui
}

# Fills it. $Tools: the known ones; $Found: the names of those on this PC; $On: the names switched on.
function Set-ExtraStepsView($Ui, $Tools, [string[]]$Found, [string[]]$On) {
    $shown = @($Tools | Where-Object { $Found -contains $_.Name -or $On -contains $_.Name })
    if (-not $shown.Count) { $Ui.Summary.Text = '' }
    $Ui.Empty.Text = "Nothing more: runs already update all the tools they found on this PC.`nThey look for new ones at every run."
    $Ui.Note.Text = if ($shown.Count) { "Most of these couldn't be tested on a real PC yet: after switching one on, look at the first run's report. They run as administrator, like every step." }
    Set-UiRows $Ui @(foreach ($t in $shown) {
        $isOn = $On -contains $t.Name
        $text = "$($t.Help)$(if ($Found -notcontains $t.Name) { ' (not found on this PC now)' })"
        New-UiRow @($t.Name, $text) -Data @{ Name = $t.Name; On = $isOn } -Ticked:$isOn -Tip $(if ($t.Note) { "$text. $($t.Note)" } else { $text })
    })
}

function Get-ExtraStepChanges($Rows) { @(@($Rows) | Where-Object { $_ -and [bool]$_.Ticked -ne [bool]$_.Data.On }) }

function Show-ExtraSteps([string]$Root) {
    $ui = New-ExtraStepsForm
    $box = @{ Tools = @(); Found = @() }
    Set-UiFill $ui {
        # What a step file does already isn't offered.
        $have = @(Get-AllSteps $Root | Where-Object { -not $_.Extra } | ForEach-Object { $_.Name })
        $box.Tools = @(& $KnownToolsPath | Where-Object { $have -notcontains $_.Name })
        $box.Found = @(Invoke-UiJob $ui 'Find-KnownTools' @{ Path = $KnownToolsPath })
        Set-ExtraStepsView $ui $box.Tools $box.Found @($Run.Settings.ExtraSteps)
    } 'Extra steps'
    $apply = {
        param($Ui)
        $n = @(Get-ExtraStepChanges $Ui.Rows).Count
        # Names that aren't in the list (typed in the settings) stay.
        $listed = @($Ui.Rows | ForEach-Object { $_.Data.Name })
        $on = @($Run.Settings.ExtraSteps | Where-Object { $_ -and $listed -notcontains $_ }) + @($Ui.Rows | Where-Object { $_.Ticked } | ForEach-Object { $_.Data.Name })
        try { $Run.Settings.ExtraSteps = @(Add-LocalSettingItems $Root 'ExtraSteps' $on -Replace) }
        catch { Show-MenuMessage $Ui "Couldn't save the settings: $_" 'Error'; return $false }
        Set-ExtraStepsView $Ui $box.Tools $box.Found $on
        Show-MenuMessage $Ui "Saved $(Format-Count $n 'change'). It counts from the next run."
        $true
    }
    Add-UiHandler $ui.ApplyButton 'Click' { [void](& $apply $ui) } 'Extra steps'
    Add-UiHandler $ui.Window 'Closing' { param($Source, $E) if (-not (Confirm-ListClose $Source.Tag @(Get-ExtraStepChanges $Source.Tag.Rows).Count $apply)) { $E.Cancel = $true } } 'Extra steps'
    [void](Show-UiWindow $ui)
    $null
}

# ----- Programs to update yourself -----

# The window: a New-UiListWindow with SiteButton (on while a program with a page is picked); each row's Data is the
# program (Get-UnmanagedPrograms).
function New-UnmanagedForm {
    $ui = New-UiListWindow -Title 'Programs to update yourself' -Width 940 -Height 640 -Columns @(
        @{ Title = 'Program'; Width = '*' }
        @{ Title = 'Version'; Width = 150 }
        @{ Title = 'Made by'; Width = 220 }
        @{ Title = "Maker's page"; Width = 200 })
    $ui.Empty.Text = 'Asking winget what it knows. This takes a few seconds...'
    $ui.SiteButton = Add-UiBarButton $ui "Open the maker's page"
    $ui.SiteButton.IsEnabled = $false
    Set-ButtonTip $ui.SiteButton 'Opens the page the program itself names, in your browser'
    Add-UiHandler $ui.List 'SelectionChanged' { param($Source) $row = $Source.SelectedItem; (Get-UiRoot $Source).SiteButton.IsEnabled = [bool]($row -and $row.Data.Site) } 'Programs to update yourself'
    Set-FirstFocus $ui $ui.List
    $ui
}

function Set-UnmanagedView($Ui, $Programs) {
    $all = @($Programs | Where-Object { $_ })
    $Ui.Summary.Text = if ($all.Count) { "Runs can't update $(if ($all.Count -eq 1) { 'this program' } else { "these $($all.Count) programs" }): winget, the Store and Chocolatey don't know them. Some update themselves; look in the others now and then." }
    $Ui.Empty.Text = 'Nothing here: runs can update every program they found.'
    $Ui.Note.Text = if ($all.Count) { "Left out: games (their launcher updates them), drivers, and Microsoft's own programs. Double-click one to open its maker's page." }
    Set-UiRows $Ui @(foreach ($p in $all) {
        $page = if ($p.Site) { ([uri]$p.Site).Host -replace '^www\.' } else { '' }
        New-UiRow @($p.Name, $p.Version, $p.Publisher, $page) -Data $p -Tip $(if ($p.Site) { "$($p.Name)`n$($p.Site)" } else { $p.Name })
    })
}

function Open-ProgramSite($Row) { if ($Row -and (Test-WebAddress $Row.Data.Site)) { Open-AsUser $Row.Data.Site } }

function Show-UnmanagedPrograms {
    $ui = New-UnmanagedForm
    Set-UiFill $ui {
        try { Set-UnmanagedView $ui @(Invoke-UiJob $ui 'Get-UnmanagedPrograms' @{}) }
        catch { $ui.Empty.Text = "Couldn't look: $($_.Exception.GetBaseException().Message)" }
    } 'Programs to update yourself'
    Add-UiHandler $ui.SiteButton 'Click' { Open-ProgramSite $ui.List.SelectedItem } 'Programs to update yourself'
    Add-UiHandler $ui.List 'MouseDoubleClick' {
        param($Source, $E)
        $item = [Windows.Controls.ItemsControl]::ContainerFromElement($Source, $E.OriginalSource)
        if ($item -is [Windows.Controls.ListViewItem]) { Open-ProgramSite $item.Content }
    } 'Programs to update yourself'
    [void](Show-UiWindow $ui)
    $null
}

# ----- Reinstalling apps from a run's lists -----

# The reinstall window: a New-TextWindow with RunBox, SameBox, Sources (a panel with a check box per
# list, its Tag the commands) and InstallButton (on while a list is ticked); Text shows the commands.
function New-ReinstallForm($Runs) {
    $ui = New-TextWindow "Install apps from a run's lists" ('Installs the apps a run found on the PC: to get back what went missing, or to set up a new PC (install Update Windows there, and first copy this folder to the same place on it: ' + (Join-Path $Run.LogRoot 'App lists') + '). ' +
        'Tick the lists you want. Install runs the commands at the right and shows what they say.') -Width 940 -Height 600 -SideWidth 270
    $ui.RunBox = New-UiComboBox @($Runs | ForEach-Object Run) -Name 'Run'
    $ui.RunBox.MinWidth = 170
    Add-WindowFilter $ui 'Run' $ui.RunBox
    $ui.SameBox = New-WindowCheckBox 'the same versions as then (without the tick: the newest)' $false
    Add-WindowFilter $ui '' $ui.SameBox
    $card = ConvertFrom-UiXaml '<Border><ScrollViewer VerticalScrollBarVisibility="Auto" Focusable="False"><StackPanel Margin="16,10,8,10"/></ScrollViewer></Border>'
    $card.Style = Get-UiStyle 'CardBorder'
    [void]$ui.Side.Children.Add($card)
    $ui.Sources = $card.Child.Content
    [Windows.Automation.AutomationProperties]::SetName($ui.Text, 'The commands')
    $ui.InstallButton = Add-UiBarButton $ui 'Install...'
    Set-ButtonTip $ui.InstallButton 'Installs everything in the ticked lists'
    Set-FirstFocus $ui $ui.RunBox
    Update-ReinstallPreview $ui
    $ui
}

# A list's name with what's in it ($Source from Get-ReinstallCommands).
function Format-ListSource([string]$Source) {
    switch -Regex ($Source) {
        '^winget$'     { 'Apps (winget)' }
        '^Chocolatey$' { 'Apps (Chocolatey)' }
        '^npm$'        { 'Node.js tools (npm)' }
        '^pip \((.+)\)$' { "$($Matches[1]) packages (pip)" }
        default        { $Source }
    }
}

# Fills the lists to tick from the run $Entry (Get-AppListRuns: its after lists, or else its before
# ones), all ticked, and the commands they'd run.
function Set-ReinstallView($Ui, $Entry) {
    $dir = if ($Entry.After) { $Entry.After } else { $Entry.Before }
    $Ui.Sources.Children.Clear()
    foreach ($c in @(Get-ReinstallCommands $dir ([bool]$Ui.SameBox.IsChecked))) {
        $box = New-WindowCheckBox "$(Format-ListSource $c.Source): $($c.Count)$(if ($c.LeftOut) { " ($($c.LeftOut) left out: odd names)" })" $true
        $box.Tag = $c; $box.MinHeight = 32
        Add-UiHandler $box 'Click' { param($Source) Update-ReinstallPreview (Get-UiRoot $Source) } 'Install from lists'
        [void]$Ui.Sources.Children.Add($box)
    }
    Update-ReinstallPreview $Ui
}

# The commands of the ticked lists, as one script.
function Get-ReinstallScript($Ui) {
    @(foreach ($box in $Ui.Sources.Children) { if ($box.IsChecked) { "# $($box.Tag.Source)"; $box.Tag.Command -replace "`r?`n", "`r`n" } }) -join "`r`n"
}

function Update-ReinstallPreview($Ui) {
    $Ui.Text.Text = Get-ReinstallScript $Ui
    $ticked = @($Ui.Sources.Children | Where-Object { $_.IsChecked }).Count
    $Ui.Count.Text = "$ticked of $(Format-Count $Ui.Sources.Children.Count 'list') ticked"
    $Ui.InstallButton.IsEnabled = $ticked -gt 0
}

function Show-ReinstallWindow {
    $runs = @(Get-AppListRuns $Run.LogRoot | Where-Object { $_.Before -or $_.After })
    if (-not $runs.Count) { return "No run has saved its lists of installed apps yet. Runs save them when `"$(Get-SettingTitle 'SaveAppLists')`" is on in the settings." }
    $ui = New-ReinstallForm $runs
    $fill = { if ($ui.RunBox.SelectedIndex -ge 0) { Set-ReinstallView $ui $runs[$ui.RunBox.SelectedIndex] } }
    Add-UiHandler $ui.RunBox 'SelectionChanged' $fill 'Install from lists'
    Add-UiHandler $ui.SameBox 'Click' $fill 'Install from lists'
    $ui.RunBox.SelectedIndex = 0
    Add-UiHandler $ui.InstallButton 'Click' {
        $script = Get-ReinstallScript $ui
        if (-not $script.Trim()) { Show-MenuMessage $ui 'Tick the lists to install from first.'; return }
        if ((Show-MenuQuestion $ui "Install everything in the ticked lists?`n`nIt can take a while. What's installed already is skipped or updated. To undo it, uninstall what you don't want." 'YesNo' 'Question' -Yes 'Install') -ne 'Yes') { return }
        [void](Show-CommandWindow 'Installing from the lists' ($script -replace "`r`n", "`n") 'This can take a while. What it prints is below.' 'The commands have finished. What they installed is below.')
    } 'Install from lists'
    [void](Show-UiWindow $ui)
    $null
}

# ----- Step logs -----

# The log window: a New-TextWindow with Steps (a ListBox), Files (a ComboBox: the days), Filter and
# Logs (Get-StepLogs, in the order of Steps); Text shows the log.
function New-LogForm($Logs) {
    $ui = New-TextWindow 'Step logs' "What each step of a run wrote while it worked. Pick a step and a day to see why it failed or warned. Months that were zipped to save space aren't listed." -Width 1060 -Height 680
    $ui.Logs = @($Logs)
    $ui.Runnable = @()   # the steps that can be run again: Set-LogRunnable
    $ui.Steps = New-Object Windows.Controls.ListBox
    [Windows.Automation.AutomationProperties]::SetName($ui.Steps, 'Steps')
    foreach ($l in $ui.Logs) { [void]$ui.Steps.Items.Add($l.Step) }
    [void]$ui.Side.Children.Add($ui.Steps)
    $ui.Files = New-UiComboBox @() -Name 'Day'
    $ui.Files.MinWidth = 150
    Add-WindowFilter $ui 'Day' $ui.Files
    $ui.Filter = New-Object Windows.Controls.TextBox
    $ui.Filter.Width = 280; $ui.Filter.Tag = 'Only lines with...'
    [Windows.Automation.AutomationProperties]::SetName($ui.Filter, 'Only lines with')
    Add-WindowFilter $ui '' $ui.Filter
    [Windows.Automation.AutomationProperties]::SetName($ui.Text, 'The log')
    # What can be done about the step picked: where to fix it, and running it again.
    $ui.FixButton = Add-UiBarButton $ui 'Fix'
    Add-UiHandler $ui.FixButton 'Click' { param($Source) Open-AsUser $Source.Tag } 'Step logs'
    $ui.AgainButton = Add-UiBarButton $ui 'Run this step again'
    Set-ButtonTip $ui.AgainButton 'Starts a run of this step only, in its own window'
    Add-UiHandler $ui.AgainButton 'Click' { param($Source) Start-App $AppRoot @('-Window', 'Run', '-Only', ("$((Get-UiRoot $Source).Steps.SelectedItem)" -replace ',', '?')) } 'Step logs'
    Set-FirstFocus $ui $ui.Steps
    $ui
}

# Where in Windows to do something about what a step warns of: @(button, address).
$StepFixes = @{
    'Backups'                 = 'Open backup settings', 'ms-settings:backup'
    'Security status'         = 'Open Windows Security', 'windowsdefender:'
    'Microsoft Store apps'    = "Open the Store's updates", 'ms-windows-store://downloadsandupdates'
    'Store apps, second look' = "Open the Store's updates", 'ms-windows-store://downloadsandupdates'
    'Optional updates'        = 'Open Windows Update', 'ms-settings:windowsupdate-optionalupdates'
}

# The buttons for the step picked. (Disk cleanup deletes: it starts from its own page, which asks.)
function Set-LogButtons($Ui) {
    $step = "$($Ui.Steps.SelectedItem)"
    $fix = $StepFixes[$step]
    $Ui.FixButton.Visibility = if ($fix) { 'Visible' } else { 'Collapsed' }
    if ($fix) { $Ui.FixButton.Content = $fix[0]; $Ui.FixButton.Tag = $fix[1] }
    $Ui.AgainButton.Visibility = if ($Ui.Runnable -contains $step -and $step -ne 'Disk cleanup') { 'Visible' } else { 'Collapsed' }
}

function Set-LogRunnable($Ui, [string[]]$Steps) { $Ui.Runnable = $Steps; Set-LogButtons $Ui }

# Shows the first warning or error of the log's last run, or where that run starts, instead of the top.
function Show-FirstWarning($Ui) {
    $lines = @("$($Ui.Text.Text)" -split "`r`n")
    $at = -1; $start = 0
    for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -like '===== Run started*') { $at = -1; $start = $i } elseif ($at -lt 0 -and $lines[$i] -match '^(WARNING|ERROR): ') { $at = $i } }
    if ($at -lt 0) { $at = $start }   # the last run of the day
    if ($at -le 0) { return }
    # From the end: it then stops with that line at the top.
    try { $Ui.Text.ScrollToEnd(); $Ui.Text.UpdateLayout(); $Ui.Text.ScrollToLine($at) } catch { }
}

# Lists the days of the step picked; then shows the log of the day picked, filtered.
function Set-LogFiles($Ui) {
    $Ui.Files.Items.Clear()
    Set-LogButtons $Ui
    if ($Ui.Steps.SelectedIndex -lt 0) { return }
    $log = $Ui.Logs[$Ui.Steps.SelectedIndex]
    foreach ($f in $log.Files) { [void]$Ui.Files.Items.Add([IO.Path]::GetFileNameWithoutExtension($f)) }
    if ($Ui.Files.Items.Count) { $Ui.Files.SelectedIndex = 0 }
}

function Set-LogText($Ui) {
    if ($Ui.Steps.SelectedIndex -lt 0 -or $Ui.Files.SelectedIndex -lt 0) { $Ui.Text.Text = ''; $Ui.Count.Text = ''; return }
    $path = $Ui.Logs[$Ui.Steps.SelectedIndex].Files[$Ui.Files.SelectedIndex]
    $all = @(Get-Content -LiteralPath $path -ErrorAction SilentlyContinue)
    $shown = @(Select-LogLines $all $Ui.Filter.Text)
    $Ui.Text.Text = $shown -join "`r`n"
    $Ui.Text.ScrollToHome()
    if (-not $Ui.Filter.Text.Trim()) { Show-FirstWarning $Ui }
    $Ui.Count.Text = if ($Ui.Filter.Text.Trim() -and -not $shown.Count) { "None of the $($all.Count) lines has that" } elseif ($Ui.Filter.Text.Trim()) { "$($shown.Count) of $($all.Count) lines" } else { "$($all.Count) lines" }
}

# $PickStep: the step to show; without a log of it, a message says so instead.
function Show-LogWindow([string]$PickStep) {
    $logs = @(Get-StepLogs $Run.LogRoot)
    if (-not $logs.Count) { return 'No logs yet. Each run writes one for every step.' }
    $at = if ($PickStep) { [array]::IndexOf(@($logs | ForEach-Object Step), $PickStep) } else { 0 }
    if ($at -lt 0) { return "There is no log for $PickStep any more. Old ones are zipped or deleted after some months (settings, Reports and alerts)." }
    $ui = New-LogForm $logs
    # Listing the days picks the newest one, which shows its log.
    Add-UiHandler $ui.Steps 'SelectionChanged' { Set-LogFiles $ui } 'Step logs'
    Add-UiHandler $ui.Files 'SelectionChanged' { Set-LogText $ui } 'Step logs'
    Add-UiHandler $ui.Filter 'TextChanged' { Set-LogText $ui } 'Step logs'
    $ui.Steps.SelectedIndex = $at
    Add-UiHandler $ui.Window 'ContentRendered' { $ui.Steps.ScrollIntoView($ui.Steps.SelectedItem); Show-FirstWarning $ui } 'Step logs'
    Set-UiFill $ui { Set-LogRunnable $ui @(Get-StepNames $AppRoot) } 'Step logs'
    [void](Show-UiWindow $ui)
    $null
}

# ----- Old driver versions -----

# The kind of device in words (Windows' own names of driver classes); others as they are.
function Format-DriverClass([string]$Class) {
    $words = @{ Display = 'Graphics'; Net = 'Network'; MEDIA = 'Sound'; HIDClass = 'Input'; USB = 'USB'; System = 'Motherboard' }
    if ($words[$Class]) { $words[$Class] } else { $Class }
}

# The old drivers window: a New-UiListWindow with RemoveButton; each row's Data is the driver. Without $Drivers,
# Set-OldDriversView fills it later.
function New-OldDriversForm($Drivers) {
    $ui = New-UiListWindow -Title 'Old driver versions' -TickBoxes -Width 1060 -Height 600 -Columns @(
        @{ Title = 'Driver file'; Width = 130 }
        @{ Title = 'Version'; Width = 115 }
        @{ Title = 'Date'; Width = 140 }
        @{ Title = 'For'; Width = 100 }
        @{ Title = 'Size'; Width = 90; Align = 'Right' }
        @{ Title = 'Maker'; Width = '*'; Min = 110 })
    $ui.Empty.Text = 'Looking at the drivers Windows has. This takes a few seconds...'
    $ui.Note.Text = "Removing can't be undone from here. Windows refuses to remove one that a device still uses, and your driver backups stay."
    $ui.RemoveButton = Add-UiBarButton $ui 'Remove...' -NeedsTicks
    Set-ButtonTip $ui.RemoveButton 'Removes the ticked versions, after asking'
    Set-FirstFocus $ui $ui.List
    $ui.CountText = { param($Rows) Get-TickedText $Ui $Rows 'driver' }
    if ($PSBoundParameters.ContainsKey('Drivers')) { Set-OldDriversView $ui $Drivers }
    $ui
}

function Set-OldDriversView($Ui, $Drivers) {
    $d = @($Drivers | Where-Object { $_ })
    $Ui.Empty.Text = "No old driver versions.`nWindows leaves them behind when it installs newer ones."
    $Ui.Summary.Text = if ($d.Count) { "$(Format-Count $d.Count 'old version') of drivers that have a newer one installed, $(Format-Size (Get-TotalBytes $d)) in all. They only take up space: the two newest versions of each driver aren't listed and stay. Tick the ones to remove, or the box at the top for all." }
    Set-UiRows $Ui @(foreach ($x in $d) {
        $version = "$($x.Version)" -as [version]
        New-UiRow @("$($x.Name)", "$($x.Version)", (Format-ListDate $x.Date), (Format-DriverClass $x.Class), (Format-Size $x.Bytes), "$($x.Provider)") -Data $x -Tip "$($x.Name) $($x.Version), $($x.Provider)" `
            -Sort @($null, $(if ($version) { $version } else { [version]'0.0' }), $(if ($x.Date) { [datetime]$x.Date } else { [datetime]::MinValue }), $null, [double]$x.Bytes, $null)
    })
}

function Show-OldDrivers {
    $box = @{ Drivers = @() }
    $ui = New-OldDriversForm
    Set-UiFill $ui {
        try { $box.Drivers = @(Invoke-UiJob $ui 'Get-OldDrivers' @{}); Set-OldDriversView $ui $box.Drivers }
        catch { $ui.Empty.Text = "Couldn't read the list of drivers: $($_.Exception.GetBaseException().Message)" }
    } 'Old driver versions'
    Add-UiHandler $ui.RemoveButton 'Click' {
        $picked = @(Get-UiTicked $ui | ForEach-Object { $_.Data })
        if (-not $picked.Count) { Show-MenuMessage $ui 'Tick the drivers to remove first.'; return }
        $size = Format-Size (Get-TotalBytes $picked)
        if ((Show-MenuQuestion $ui "Remove $(Format-Count $picked.Count 'old driver version') ($size)?`n`nThis can't be undone from here. The two newest versions of each stay, so a device can still go back one version." 'YesNo' 'Warning' -Yes 'Remove') -ne 'Yes') { return }
        $removed = @(); $kept = @()
        Set-UiBusy $ui $true
        try {
            [void](New-SafetyRestorePoint 'removing old driver versions')
            foreach ($d in $picked) {
                Update-UiNow
                $why = Remove-DriverPackage $d.Published
                if ($why) { $kept += "$($d.Name) $($d.Version): $why" } else { $removed += $d }
            }
        } finally { Set-UiBusy $ui $false }
        $box.Drivers = @($box.Drivers | Where-Object { $removed -notcontains $_ })
        Set-OldDriversView $ui $box.Drivers
        Show-MenuMessage $ui ("Removed $($removed.Count), freeing $(Format-Size (Get-TotalBytes $removed))." + $(if ($kept.Count) { "`n`nKept (still in use, or refused):`n$($kept -join "`n")" }))
    } 'Old driver versions'
    [void](Show-UiWindow $ui)
    $null
}

# ----- Biggest files -----

# The biggest files window: a New-UiListWindow with DriveBox, SkipBox, ScanButton and OpenButton (on
# while a file is picked); each row's Data is the file's path.
function New-BiggestFilesForm([string[]]$Drives) {
    $ui = New-UiListWindow -Title 'Biggest files' -Width 1000 -Height 640 -Columns @(
        @{ Title = 'File'; Width = 290 }
        @{ Title = 'Folder'; Width = '*' }
        @{ Title = 'Size'; Width = 90; Align = 'Right' }
        @{ Title = 'Changed'; Width = 150 })
    $ui.DriveBox = New-UiComboBox $Drives -Name 'Drive'
    $ui.DriveBox.MinWidth = 80
    if ($ui.DriveBox.Items.Count) { $ui.DriveBox.SelectedIndex = 0 }
    Add-WindowFilter $ui 'Drive' $ui.DriveBox
    $ui.SkipBox = New-WindowCheckBox 'leave out programs and games' $false
    Add-WindowFilter $ui '' $ui.SkipBox
    $ui.ScanButton = New-UiButton 'Look' 'AccentButton'
    $ui.ScanButton.MinWidth = 88
    Add-WindowFilter $ui '' $ui.ScanButton
    $ui.OpenButton = Add-UiBarButton $ui 'Open its folder'
    $ui.OpenButton.IsEnabled = $false
    Add-UiHandler $ui.List 'SelectionChanged' { param($Source) (Get-UiRoot $Source).OpenButton.IsEnabled = $null -ne $Source.SelectedItem } 'Biggest files'
    $ui.Summary.Text = "See what fills a drive: pick it and press Look to list its 200 biggest files (50 MB or more). It can take a minute, and nothing is deleted."
    $ui.Empty.Text = 'No drive looked at yet: press Look.'
    Set-ButtonTip $ui.OpenButton 'Shows the file picked in File Explorer'
    Set-FirstFocus $ui $ui.ScanButton
    Set-UiSort $ui 2 -Down
    $ui
}

function Set-BiggestFilesView($Ui, $Files, [string]$Drive) {
    $f = @($Files | Where-Object { $_ })
    $Ui.Summary.Text = if ($f.Count) { "The $($f.Count) biggest files on $Drive (50 MB or more), $(Format-Size (Get-TotalBytes $f)) in all." }
    $Ui.Empty.Text = "No files of 50 MB or more on $Drive."
    $Ui.Note.Text = if ($f.Count) { "Double-click one to see it in File Explorer; nothing is deleted here. Windows' own folders, and OneDrive files that are only online, are left out. To clear a program's files, uninstall the program." }
    Set-UiRows $Ui @(foreach ($x in $f) {
        $path = "$($x.Path)"
        New-UiRow @([IO.Path]::GetFileName($path), [IO.Path]::GetDirectoryName($path), (Format-Size $x.Bytes), (Format-ListDate $x.Modified)) -Data $path -Tip $path `
            -Sort @($null, $null, [double]$x.Bytes, $(if ($x.Modified) { [datetime]$x.Modified } else { [datetime]::MinValue }))
    })
    $Ui.OpenButton.IsEnabled = $null -ne $Ui.List.SelectedItem
}

# Shows a file in File Explorer, picked.
function Show-FileInExplorer([string]$Path) { Start-Process explorer.exe -ArgumentList "/select,`"$Path`"" }

function Show-BiggestFiles {
    $drives = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | Where-Object { $_.Size -gt 0 } | Sort-Object { $_.DeviceID -ne $env:SystemDrive }, DeviceID | ForEach-Object DeviceID)
    $ui = New-BiggestFilesForm $drives
    Add-UiHandler $ui.ScanButton 'Click' {
        $drive = "$($ui.DriveBox.SelectedItem)"
        $ui.Summary.Text = "Looking at $drive ... This can take a minute. $(if ($ui.Host) { 'Going back' } else { 'Closing this window' }) stops it."
        $ui.Empty.Text = 'Looking...'
        Set-BiggestFilesView $ui @(Invoke-UiJob $ui 'Get-BiggestFiles' @{ Root = "$drive\"; SkipApps = [bool]$ui.SkipBox.IsChecked }) $drive
    } 'Biggest files'
    Add-UiHandler $ui.OpenButton 'Click' { if ($ui.List.SelectedItem) { Show-FileInExplorer $ui.List.SelectedItem.Data } } 'Biggest files'
    # A double-click on a row, not on a header or the scroll bar.
    Add-UiHandler $ui.List 'MouseDoubleClick' {
        param($Source, $E)
        $item = [Windows.Controls.ItemsControl]::ContainerFromElement($Source, $E.OriginalSource)
        if ($item -is [Windows.Controls.ListViewItem]) { Show-FileInExplorer $item.Content.Data }
    } 'Biggest files'
    [void](Show-UiWindow $ui)
    $null
}

# ----- Duplicate files -----

# The duplicates window: a New-UiListWindow with RemoveButton; a heading per file, each copy a row
# under it (its Data: @{ Path; Bytes }), none ticked.
function New-DuplicatesForm($State) {
    $ui = New-UiListWindow -Title 'Duplicate files' -TickBoxes -Width 1000 -Height 640 -Columns @(
        @{ Title = 'Copy'; Width = '*' }
        @{ Title = 'Size'; Width = 90; Align = 'Right' })
    # No box that ticks all: one copy of each file has to stay.
    $ui.List.View.Columns[0].Header = $null
    $ui.AllBox = $null
    $ui.Empty.Text = "No duplicate files left from the last search.`nRuns look again every few days (`"$(Get-SettingTitle 'DuplicateFilesEveryDays')`" in the settings)."
    $ui.Note.Text = 'They look the same: the size, and the content at the start, middle and end. Before one goes, all of it is compared with the copy you keep. Program and game folders and OneDrive are left out.'
    $ui.RemoveButton = Add-UiBarButton $ui 'To the Recycle Bin...' -NeedsTicks
    Set-ButtonTip $ui.RemoveButton 'Sends the ticked copies to the Recycle Bin, after asking'
    Set-FirstFocus $ui $ui.List
    $ui.CountText = { param($Rows) Get-TickedText $Ui $Rows 'copy' 'copies' }
    Set-DuplicatesView $ui $State
    $ui
}

function Set-DuplicatesView($Ui, $State) {
    $groups = @($State.Groups | Where-Object { $_ })
    $Ui.Summary.Text = if ($groups.Count) {
        "$(Format-Count $groups.Count 'file') stored more than once, $(Format-Size ($groups | Measure-Object Wasted -Sum).Sum) in extra copies. Found by the run $(Format-RunDate $State.Run). Tick the copies you don't need; one of each has to stay."
    }
    $seen = @{}
    Set-UiRows $Ui @(foreach ($g in $groups) {
        # Two files can have the same name and size: a heading each, or they'd look like copies of one another.
        $heading = "$($g.Count) copies of $(Split-Path @($g.Paths)[0] -Leaf), $(Format-Size $g.Bytes) each"
        $seen[$heading] = 1 + $seen[$heading]
        if ($seen[$heading] -gt 1) { $heading += " (another file, $($seen[$heading]))" }
        foreach ($p in @($g.Paths)) {
            New-UiRow @("$p", (Format-Size $g.Bytes)) -Data @{ Path = "$p"; Bytes = [double]$g.Bytes } -Group $heading -Tip "$p" -Sort @($null, [double]$g.Bytes)
        }
    })
}

# The first ticked copy of each file that would have no copy left on disk: none of its unticked ones exist.
function Select-GroupsWithoutCopy($Groups, [string[]]$Ticked) {
    @(foreach ($g in @($Groups)) {
        $going = @($g.Paths | Where-Object { @($Ticked) -contains $_ })
        if (-not $going.Count) { continue }
        if (-not @($g.Paths | Where-Object { @($Ticked) -notcontains $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) }).Count) { $going[0] }
    })
}

function Show-DuplicateFiles {
    $state = Get-StepState 'duplicate-files'
    if (-not $state) { return "No search for duplicate files yet: a run looks for them every few days (`"$(Get-SettingTitle 'DuplicateFilesEveryDays')`" in the settings)." }
    $box = @{ State = [pscustomobject]@{ Run = $state.Run; Groups = @($state.Groups) } }
    $ui = New-DuplicatesForm $box.State
    Add-UiHandler $ui.RemoveButton 'Click' {
        $ticked = @(Get-UiTicked $ui | ForEach-Object { $_.Data.Path })
        if (-not $ticked.Count) { Show-MenuMessage $ui 'Tick the copies to remove first.'; return }
        $known = @($box.State.Groups | ForEach-Object { $_.Paths })
        if (@($ticked | Where-Object { $known -notcontains $_ }).Count) {
            Set-DuplicatesView $ui $box.State
            Show-MenuMessage $ui 'The list was out of date, and is right again now. Tick the copies once more.'
            return
        }
        $all = @(Select-FullyTickedGroups $box.State.Groups $ticked)
        if ($all.Count) { Show-MenuMessage $ui "Leave at least one copy of each file unticked:`n$($all -join "`n")"; return }
        $last = @(Select-GroupsWithoutCopy $box.State.Groups $ticked)
        if ($last.Count) { Show-MenuMessage $ui "Nothing was removed. The copies you'd keep of these aren't there any more, so the ticked ones may be the last:`n$($last -join "`n")" 'Warning'; return }
        if ((Show-MenuQuestion $ui "Send $(Format-Count $ticked.Count 'copy' 'copies') to the Recycle Bin?`n`nYou can get them back from there until it's emptied." 'YesNo' 'Warning' -Yes 'To the Recycle Bin') -ne 'Yes') { return }
        $gone = @(); $failed = @()
        $Ui.Summary.Text = 'Comparing the files...'
        $odd = @{}; foreach ($o in @(Invoke-UiJob $ui 'Compare-WithKeptCopy' @{ Groups = @($box.State.Groups); Ticked = $ticked })) { if ($o) { $odd["$($o.Path)"] = "$($o.Why)" } }
        foreach ($p in $ticked) { if ($odd[$p]) { $failed += "${p}: $($odd[$p])"; continue }; try { Remove-FileToRecycleBin $p; $gone += $p } catch { $failed += "${p}: $($_.Exception.Message)" } }
        $box.State.Groups = @(Remove-PathsFromGroups $box.State.Groups $gone)
        Set-DuplicatesView $ui $box.State
        $unsaved = Save-WindowList { Save-StepState 'duplicate-files' $box.State }
        Show-MenuMessage $ui ("Sent $(Format-Count $gone.Count 'copy' 'copies') to the Recycle Bin." + $(if ($failed.Count) { "`n`nCouldn't move:`n$($failed -join "`n")" }) + $(if ($unsaved) { "`n`n$unsaved" }))
    } 'Duplicate files'
    [void](Show-UiWindow $ui)
    $null
}

# ----- Opening from outside (shortcuts, the tray icon, links) -----

# Opens the main window with the menu entry whose Action is $Action, in the one that is open already if there is one.
# $Link: the update-windows: link that asked for it. An entry that shows no page is only done; a message it returns is
# shown in a box.
function Show-MenuWindow([string]$Root, [string]$Action, [string]$Link) {
    Add-Type -AssemblyName System.Windows.Forms
    [Windows.Forms.Application]::EnableVisualStyles()
    $item = Get-MenuItems $false | Where-Object { $_.Action -eq $Action } | Select-Object -First 1
    if ($item.Key -eq 'dashboard' -or $MenuPageKeys -contains $item.Key) {
        # Starting the app once more (no page asked for) only brings the open window to the front, as it was left.
        $what = if ($Link) { $Link } elseif ($item.Key -ne 'dashboard') { $item.Key }
        if (Send-MenuRequest $what) { Close-Splash; return }
        $open = ConvertFrom-MenuRequest $what
        if ($item.Key -eq 'dashboard' -or -not $open) { Show-Menu $Root } else { Show-Menu $Root -Open $open.Key -Pick $open.Pick }
        return
    }
    $msg = if ($item) { Invoke-MenuItem $item $Root @() } else { "No menu entry '$Action'." }
    if ($msg) { [void](Show-Message @("$msg", 'Update Windows')) }
    Close-Splash   # what opened may be no window of ours
}

# ----- Dashboard (the PC's state at a glance) -----

# What the dashboard shows: Health (the saved score, or $null), Fresh (a score worked out now from
# the history and today's free space), LastRun ('yyyy-MM-dd HH:mm' or $null), LastResult ("all
# OK", "2 with warnings", ...), Problems (@{ Step; Status; Note } of steps whose last result wasn't OK),
# Drives (Get-DiskSpace), NotChecked (Get-UncheckedAreas).
function Get-DashboardData([string]$LogRoot, $History, $Drives, [hashtable]$Settings) {
    $mine = @(Get-LastRunRows $History)
    $last = if ($mine.Count) { $mine[0].Run }
    $failed = 0; $warned = 0
    foreach ($r in $mine) { if ("$($r.Status)" -like 'FAILED*') { $failed++ }; if ("$($r.Status)" -like '*warnings*') { $warned++ } }
    $newest = Get-NewestStepRows $History
    $latest = Get-LatestStatuses $newest.Values
    @{
        Health     = Get-SavedHealthScore $LogRoot
        Fresh      = Get-HealthScore $latest @($Drives) $Settings
        LastRun    = $last
        LastResult = if (-not $last) { 'no runs yet' } elseif ($failed) { "$failed failed$(if ($warned) { ", $warned with warnings" })" } elseif ($warned) { "$warned with warnings" } else { 'all OK' }
        Problems   = @(foreach ($step in @($latest.Keys | Sort-Object)) {
                         if ($latest[$step] -ne 'OK') { [pscustomobject]@{ Step = $step; Status = $latest[$step]; Note = "$($newest[$step].Note)" } } })
        Drives     = @($Drives)
        NotChecked = @(Get-UncheckedAreas $latest $Settings)
    }
}

# The dashboard is the menu's Home page (lib\Menu.ps1).
function Show-Dashboard([string]$Root) {
    Show-Menu $Root 'Home'
    $null
}
