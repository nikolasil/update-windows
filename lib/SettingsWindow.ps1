# The settings: a page of the main window, or a window of its own (settings.cmd, update.ps1 -Settings). The sections of
# settings.psd1 in a list at the left, a card for each setting with its help. Saving writes the settings that differ from
# settings.psd1 to settings.local.psd1 and, when the schedule changed, offers to apply it. The window closes with that;
# the page stays, and asks about unsaved changes when it's left.
#
# Each setting has an editor, a hashtable: Name, Section, Kind (Get-SettingKind), Slot (its place on the
# page) and Value. Its card is made when it's first shown (so the window opens quickly); from then on the
# value is what its control holds. Read-SettingEditor and Set-SettingEditor work either way. What only a card, the
# search or a list of steps needs (reading the steps' files takes a while) is also worked out when it's first needed.

# ----- Values -----

# A value the way its control gives it back: days from Monday on, times as HH:mm, lists as string
# arrays without empty lines, numbers as [int]. What isn't a number or a time stays the text it is, so
# Test-SettingValue reports it.
function ConvertTo-EditorValue([string]$Name, [string]$Kind, $Value, [string[]]$StepNames = @()) {
    switch ($Kind) {
        'bool' { return [bool]$Value }
        'int' { return ConvertTo-EditorNumber $Value }
        'choice' { foreach ($c in $SettingChoices[$Name]) { if ($c -eq "$Value") { return $c } }; return "$Value" }
        'days' { return , [string[]]@($DayNames | Where-Object { @($Value) -contains $_ }) }
        'time' { return $(if ("$Value".Trim() -match '^(\d{1,2}):(\d\d)$') { '{0:00}:{1}' -f [int]$Matches[1], $Matches[2] } else { "$Value".Trim() }) }
        'list' {
            $list = @($Value | ForEach-Object { "$_".Trim() } | Where-Object { $_ })
            # The steps in the order they run, and then names that aren't a step's whole name (a part of
            # one, or a step since removed), so saving doesn't drop them.
            if ($Name -eq 'DisabledSteps') { $list = @($StepNames | Where-Object { $list -contains $_ }) + @($list | Where-Object { $StepNames -notcontains $_ }) }
            return , [string[]]$list
        }
        'map' {
            $map = @{}
            if ($Value) { foreach ($k in $Value.Keys) { $map["$k".Trim()] = ConvertTo-EditorNumber $Value[$k] } }
            return $map
        }
        default { return "$Value".Trim() }
    }
}

function ConvertTo-EditorNumber($Value) {
    if ($Value -is [int]) { return $Value }
    $n = 0
    if ("$Value" -match '^\s*-?\d+\s*$' -and [int]::TryParse("$Value".Trim(), [ref]$n)) { $n } else { "$Value".Trim() }
}

# $Value the way the setting's control gives it back. Only DisabledSteps needs the steps' names for that, and only
# when it has any.
function ConvertTo-SettingValue($Editor, $Value) {
    $names = if ($Editor.Name -eq 'DisabledSteps' -and @($Value | Where-Object { $_ }).Count) { Get-SettingSteps $Editor } else { @() }
    , (ConvertTo-EditorValue $Editor.Name $Editor.Kind $Value $names)
}

# The names of the steps to pick from: read the first time they're needed, then kept for the window ($Editor.StepList).
function Get-SettingSteps($Editor) {
    $list = $Editor.StepList
    if ($null -eq $list.Names) { $list.Names = [string[]]@(Get-StepNames $list.Root) }
    $list.Names
}

# The value a setting has in the window.
function Read-SettingEditor($Editor) {
    $c = $Editor.Control
    if (-not $c) { return , $Editor.Value }
    $value = switch ($Editor.Kind) {
        'bool' { [bool]$c.IsChecked }
        'int' { $c.Text }
        'time' { $c.Text }
        'choice' { if ($c.SelectedIndex -ge 0) { $SettingChoices[$Editor.Name][$c.SelectedIndex] } else { '' } }
        'days' { @($c.Keys | Where-Object { $c[$_].IsChecked }) }
        'list' { if ($Editor.Name -eq 'DisabledSteps') { @($c.Children | Where-Object { $_.IsChecked } | ForEach-Object { $_.Tag }) } else { @($c.Text -split $(if ($Editor.Name -eq 'WingetExclude') { '\r?\n|,' } else { '\r?\n' })) } }
        'map' {
            $map = @{}
            foreach ($row in $c.Children) {
                $step = "$($row.Tag.Step.SelectedItem)".Trim(); $minutes = $row.Tag.Minutes.Text.Trim()
                if ($step -or $minutes) { $map[$step] = $minutes }
            }
            $map
        }
        default {
            if ($Editor.Name -ne 'QuietHours') { $c.Text }
            elseif ($Editor.Switch.IsChecked) { "$($c.Text.Trim())-$($Editor.Until.Text.Trim())" } else { '' }
        }
    }
    , (ConvertTo-SettingValue $Editor $value)
}

# Gives a setting a value in the window. (Afterwards: Update-SettingsView.)
function Set-SettingEditor($Editor, $Value) {
    $Value = ConvertTo-SettingValue $Editor $Value
    $Editor.Value = $Value
    $c = $Editor.Control
    if (-not $c) { return }
    switch ($Editor.Kind) {
        'bool' { $c.IsChecked = $Value }
        'int' { $c.Text = "$Value" }
        'time' { $c.Text = $Value }
        'choice' { $c.SelectedIndex = [array]::IndexOf($SettingChoices[$Editor.Name], $Value) }
        'days' { foreach ($d in $c.Keys) { $c[$d].IsChecked = $Value -contains $d } }
        'list' {
            if ($Editor.Name -ne 'DisabledSteps') { $c.Text = $Value -join "`r`n"; return }
            $c.Children.Clear()
            $steps = @(Get-SettingSteps $Editor)
            foreach ($n in $steps + @($Value | Where-Object { $steps -notcontains $_ })) {
                $box = New-Object Windows.Controls.CheckBox
                $word = New-UiText $n
                $word.TextTrimming = 'CharacterEllipsis'
                $box.Content = $word; $box.Height = 28; $box.Margin = '0,0,12,0'; $box.Tag = $n; $box.IsChecked = $Value -contains $n
                [Windows.Automation.AutomationProperties]::SetName($box, $n)
                [void]$c.Children.Add($box)
            }
        }
        'map' { $c.Children.Clear(); foreach ($k in @($Value.Keys | Sort-Object)) { Add-TimeoutRow $Editor $k "$($Value[$k])" } }
        default {
            if ($Editor.Name -ne 'QuietHours') { $c.Text = $Value; return }
            $Editor.Switch.IsChecked = [bool]$Value
            # Off, it keeps showing the times it would have (greyed out).
            if ($Value) { $c.Text, $Editor.Until.Text = $Value -split '-', 2 }
        }
    }
}

# The values in the window, and what's wrong with them (name -> reason).
function Get-SettingsFormValues($Editors) {
    $values = [ordered]@{}; $problems = [ordered]@{}
    foreach ($name in $Editors.Keys) {
        $values[$name] = Read-SettingEditor $Editors[$name]
        if ($why = Test-SettingValue $name $values[$name]) { $problems[$name] = if ($name -eq 'QuietHours') { 'needs two times like 22:00 and 07:00 (or switch it off)' } else { $why } }
        elseif ($values[$name] -is [hashtable] -and $values[$name].ContainsKey('')) { $problems[$name] = 'has minutes without a step' }
        # (Only here: a list in a file isn't ignored for one bad line, or what it protects would be updated.)
        elseif ($name -eq 'WindowsUpdateSkipKBs' -and ($bad = @($values[$name] | Where-Object { "$_".Trim() -and "$_" -notmatch '\d{6,8}' })).Count) { $problems[$name] = "has a line without an update's number, like KB5034441: $($bad[0])" }
        elseif ($name -eq 'WingetExclude' -and ($bad = @($values[$name] | Where-Object { "$_".Trim() -match '\s' })).Count) { $problems[$name] = "needs the app's ID, like Mozilla.Firefox, not its name: $($bad[0])" }
    }
    @{ Values = $values; Problems = $problems }
}

# ----- Controls -----

# A box for a time (HH:mm), with a list of half hours to pick from: @{ Root; Box }.
function New-SettingTimeBox([string]$Name) {
    $root = ConvertFrom-UiXaml @'
<Grid Width="112">
  <ComboBox x:Name="List" MinWidth="0" IsTabStop="False" MaxDropDownHeight="300"/>
  <TextBox x:Name="Box" Padding="8,0,32,0" MaxLength="5"/>
  <Button x:Name="Open" Width="30" MinHeight="0" Margin="0,2,2,2" HorizontalAlignment="Right" IsTabStop="False" Content="&#xE70D;" ToolTip="Pick a time" AutomationProperties.Name="Pick a time"/>
</Grid>
'@
    $box = $root.FindName('Box'); $list = $root.FindName('List'); $open = $root.FindName('Open')
    $open.Style = Get-UiStyle 'IconButton'; $open.MinHeight = 0
    Set-UiColor $open 'Foreground' 'Text2'
    [Windows.Automation.AutomationProperties]::SetName($box, $Name)
    [Windows.Automation.AutomationProperties]::SetName($list, $Name)
    Add-UiHandler $open 'Click' {
        param($Source)
        $grid = $Source.Parent
        $list = $grid.Children[0]
        if (-not $list.Items.Count) { foreach ($h in 0..23) { foreach ($m in '00', '30') { [void]$list.Items.Add(('{0:00}:{1}' -f $h, $m)) } } }
        # (Nothing picked when the time in the box isn't one of the list's.)
        $list.SelectedIndex = $list.Items.IndexOf($grid.Children[1].Text)
        $list.Tag = $list.SelectedItem
        $list.IsDropDownOpen = $true
    } 'Time box'
    Add-UiHandler $list 'DropDownClosed' {
        param($Source)
        Set-TimeFromList $Source
        [void]$Source.Parent.Children[1].Focus()
    } 'Time box'
    # Up and down on the keyboard: half an hour.
    Add-UiHandler $box 'PreviewKeyDown' {
        param($Source, $E)
        if ("$($E.Key)" -notin 'Up', 'Down') { return }
        $E.Handled = $true
        $at = [timespan]::Zero
        if ([timespan]::TryParse($Source.Text, [ref]$at)) { $Source.Text = ([datetime]::Today + $at).AddMinutes($(if ("$($E.Key)" -eq 'Up') { 30 } else { -30 })).ToString('HH:mm') }
    } 'Time box'
    @{ Root = $root; Box = $box }
}

# Puts the time picked in the list in its box, but only one picked since the list opened (its Tag: what
# was picked then): closing it without picking keeps what was typed.
function Set-TimeFromList($List) { if ($List.SelectedItem -and $List.SelectedItem -ne $List.Tag) { $List.Parent.Children[1].Text = $List.SelectedItem } }

# A row of the step limits: the step, its minutes, and a button to take it out.
function Add-TimeoutRow($Editor, [string]$Step, [string]$Minutes) {
    $row = ConvertFrom-UiXaml @'
<DockPanel Margin="0,0,0,8" MaxWidth="620" HorizontalAlignment="Stretch">
  <Button x:Name="Remove" DockPanel.Dock="Right" Margin="8,0,0,0" Content="&#xE74D;" ToolTip="Take this limit out" AutomationProperties.Name="Take this limit out"/>
  <Grid><ComboBox x:Name="Step" AutomationProperties.Name="Step"/><TextBlock x:Name="Hint" Text="Pick a step" Margin="11,0,34,0" VerticalAlignment="Center" IsHitTestVisible="False"/></Grid>
</DockPanel>
'@
    $row.HorizontalAlignment = 'Left'; $row.Width = 560
    $remove = $row.FindName('Remove'); $remove.Style = Get-UiStyle 'IconButton'; $remove.FontSize = 14
    $list = $row.FindName('Step'); $hint = $row.FindName('Hint')
    Set-UiColor $hint 'Foreground' 'Text2'
    # A name that isn't a step's (yet) still has to be one of the choices.
    $steps = @(Get-SettingSteps $Editor)
    foreach ($n in $steps + @(if ($Step -and $steps -notcontains $Step) { $Step })) { [void]$list.Items.Add($n) }
    if ($Step) { $list.SelectedItem = @($list.Items | Where-Object { $_ -eq $Step })[0]; $hint.Visibility = 'Collapsed' }
    $number = New-UiNumberBox 1 1 ([int]::MaxValue) 'minutes' 'Minutes'
    $number.Box.Text = $Minutes; $number.Root.Margin = '8,0,0,0'
    [Windows.Controls.DockPanel]::SetDock($number.Root, 'Right')
    $row.Children.Insert(1, $number.Root)
    $row.Tag = @{ Step = $list; Minutes = $number.Box }
    $list.Tag = $hint
    Add-UiHandler $list 'SelectionChanged' { param($Source) $Source.Tag.Visibility = if ($Source.SelectedItem) { 'Collapsed' } else { 'Visible' } } 'Step limits'
    Add-UiHandler $remove 'Click' {
        param($Source)
        $ui = Get-UiRoot $Source; $editor = Find-SettingEditor $Source
        $editor.Control.Children.Remove($Source.Parent)
        [void]$editor.AddButton.Focus()
        Update-SettingsView $ui $editor.Name
    } 'Step limits'
    [void]$Editor.Control.Children.Add($row)
}

# The setting a control in the window belongs to.
function Find-SettingEditor($Control) {
    while ($Control) {
        if ($Control -is [Windows.FrameworkElement] -and $Control.Tag -is [hashtable] -and $Control.Tag.Slot) { return $Control.Tag }
        $Control = [Windows.LogicalTreeHelper]::GetParent($Control)
    }
}

# Makes a setting's card, the first time it's shown.
function Add-SettingCard($Ui, $Editor) {
    if ($Editor.Card) { return }
    if (-not $Editor.Name) { Add-CleanupCard $Ui $Editor; return }
    $name = $Editor.Name
    $title = $Editor.Title
    $look = $SettingCards[$name]
    $right = $null; $below = $null
    $control = switch ($Editor.Kind) {
        'bool' { $right = New-Object Windows.Controls.Primitives.ToggleButton; $right.Style = Get-UiStyle 'Switch'; $right }
        'int' {
            $range = if ($SettingRanges.ContainsKey($name)) { $SettingRanges[$name] } else { @(0, [int]::MaxValue) }
            $n = New-UiNumberBox $range[0] $range[0] $range[1] $(if ($look) { $look[2] }) $title
            $right = $n.Root; $n.Box
        }
        'choice' {
            $right = New-UiComboBox @($SettingChoices[$name] | ForEach-Object { if ($SettingChoiceTexts[$name].$_) { $SettingChoiceTexts[$name].$_ } else { $_ } })
            $right
        }
        'days' { $d = New-UiDays @(); $right = $d.Root; , $d.Buttons }
        'time' { $t = New-SettingTimeBox $title; $right = $t.Root; $t.Box }
        'list' {
            if ($name -eq 'DisabledSteps') {
                $below = New-Object Windows.Controls.Primitives.UniformGrid
                $below.Columns = $Ui.Columns
                $Ui.StepGrids += $below
            } else {
                $below = New-Object Windows.Controls.TextBox
                $below.AcceptsReturn = $true; $below.MinHeight = 72; $below.MaxHeight = 200; $below.VerticalScrollBarVisibility = 'Auto'
            }
            , $below
        }
        'map' {
            $below = New-Object Windows.Controls.StackPanel
            $rows = New-Object Windows.Controls.StackPanel
            $Editor.AddButton = New-UiButton 'Add a limit' '' 0xE710
            $Editor.AddButton.HorizontalAlignment = 'Left'
            Add-UiHandler $Editor.AddButton 'Click' {
                param($Source)
                $editor = Find-SettingEditor $Source
                Add-TimeoutRow $editor '' ''
                $list = @($editor.Control.Children)[-1].Tag.Step
                [void]$list.Focus(); $list.BringIntoView()
            } 'Step limits'
            [void]$below.Children.Add($rows); [void]$below.Children.Add($Editor.AddButton)
            , $rows
        }
        default {
            if ($name -eq 'QuietHours') {
                $right = New-Object Windows.Controls.StackPanel
                $right.Orientation = 'Horizontal'
                $from = New-SettingTimeBox "$title, from"; $until = New-SettingTimeBox "$title, until"
                $from.Box.Text, $until.Box.Text = '22:00', '07:00'
                $to = New-UiText 'to' '' 'Text2'
                $to.VerticalAlignment = 'Center'; $to.Margin = '10,0'
                $Editor.Until = $until.Box
                $Editor.Switch = New-Object Windows.Controls.Primitives.ToggleButton
                $Editor.Switch.Style = Get-UiStyle 'Switch'; $Editor.Switch.Margin = '16,0,0,0'
                [Windows.Automation.AutomationProperties]::SetName($Editor.Switch, $title)
                $times = New-Object Windows.Controls.StackPanel
                $times.Orientation = 'Horizontal'; $times.IsEnabled = $false
                foreach ($c in $from.Root, $to, $until.Root) { [void]$times.Children.Add($c) }
                $Editor.Switch.Tag = $times
                foreach ($e in 'Checked', 'Unchecked') { Add-UiHandler $Editor.Switch $e { param($Source) $Source.Tag.IsEnabled = [bool]$Source.IsChecked } 'Settings' }
                [void]$right.Children.Add($times); [void]$right.Children.Add($Editor.Switch)
                $from.Box
            } else { $below = New-Object Windows.Controls.TextBox; $below.Tag = $(if ($name -eq 'PushNotifyUrl') { 'https://' }); $below }
        }
    }
    if ($control -is [Windows.FrameworkElement]) {
        if (-not [Windows.Automation.AutomationProperties]::GetName($control)) { [Windows.Automation.AutomationProperties]::SetName($control, $title) }
        [Windows.Automation.AutomationProperties]::SetHelpText($control, $Editor.Help)
    }

    # At the right: back to settings.psd1's value (there when it's another one), and the control.
    $end = New-Object Windows.Controls.StackPanel
    $end.Orientation = 'Horizontal'
    $resetText = Get-ResetText $Editor
    $Editor.Reset = New-UiButton $resetText 'LinkButton'
    $Editor.Reset.Visibility = 'Collapsed'
    $Editor.Reset.ToolTip = "Back to the default: $(Get-SettingValueText $Editor)"
    [Windows.Automation.AutomationProperties]::SetName($Editor.Reset, "$($title): $resetText")
    Add-UiHandler $Editor.Reset 'Click' {
        param($Source)
        $ui = Get-UiRoot $Source; $editor = Find-SettingEditor $Source
        Set-SettingEditor $editor $editor.Base
        Update-SettingsView $ui $editor.Name
        # The link is gone now: the keyboard goes on at the next control.
        [void]$Source.MoveFocus((New-Object Windows.Input.TraversalRequest ([Windows.Input.FocusNavigationDirection]::Next)))
    } 'Settings'
    [void]$end.Children.Add($Editor.Reset)
    if ($right) { $right.VerticalAlignment = 'Center'; $Editor.Reset.Margin = '0,0,16,0'; [void]$end.Children.Add($right) }
    $icon = if ($look) { $look[0] } else { 0xE713 }
    # ("0 = never" stays on one line.)
    $text = $Editor.Help -replace '\b([01]) = ', "`$1$([char]0xA0)=$([char]0xA0)"
    $card = New-UiCard -Icon $icon -Title $title -Help $text -Control $end -Below $below
    [Windows.Automation.AutomationProperties]::SetName($end, '')
    $card.Root.ToolTip = "$name in settings.psd1"
    [Windows.Controls.ToolTipService]::SetInitialShowDelay($card.Root, 800)
    $Editor.Card = $card
    $Editor.Control = $control
    Set-SettingEditor $Editor $Editor.Value
    $Editor.Slot.Child = $card.Root
    Set-SettingMark $Editor
}

# At the end of Cleanup: runs the cleanup now.
function Add-CleanupCard($Ui, $Editor) {
    $card = New-UiCard -Icon 0xEA99 -Title $Editor.Title -Help $Editor.Help -ButtonText 'Clean up now...'
    $total = New-UiText 'Measuring how much space they take up...' 'Caption' 'Text'
    $total.Margin = '0,6,0,0'
    [void]$card.Help.Parent.Children.Add($total)
    $Editor.Card = $card; $Editor.Slot.Child = $card.Root
    $Ui.CleanupButton = $card.Button; $Ui.CleanupTotal = $total; $Ui.CleanupFact = $card.Fact
    Add-UiHandler $card.Button 'Click' { param($Source) Start-SettingsCleanup (Get-UiRoot $Source) } 'Settings (cleanup)'
    if ($Ui.Root) { Start-SettingsMeasure $Ui }
}

# ----- The window -----

# Builds the window, filled with $Current; Reset puts a setting back to $Base (settings.psd1). The steps to pick from:
# $StepNames, or without them those of the copy in $StepRoot.
# Returns @{ Window; Editors (name -> editor); Sections (name -> @{ Panel; Editors; Nav; Count });
# Section (the one shown); SaveButton; UndoButton (a page's) or CancelButton (a window's); Bar; Unsaved; Note; Search;
# Found; ... }. Show-SettingsWindow shows it.
function New-SettingsForm($Help, [hashtable]$Current, [hashtable]$Base, [string[]]$StepNames = @(), [string]$StepRoot, [switch]$Dark = (Test-DarkMode)) {
    $theme = @{}; if ($PSBoundParameters.ContainsKey('Dark')) { $theme.Dark = $Dark }
    $ui = New-UiWindow -Title 'Update Windows - settings' -Width 1116 -Height 720 -MinWidth 860 -MinHeight 560 @theme -Xaml @'
<Grid>
  <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
  <Grid Margin="24,8,32,12"><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
    <TextBlock Style="{StaticResource Title}" Text="Settings"/>
    <Grid Grid.Column="1" Width="260" VerticalAlignment="Center"><TextBox x:Name="Search" Tag="Find a setting" Padding="8,0,28,0" AutomationProperties.Name="Find a setting"/>
      <TextBlock Style="{StaticResource Icon}" Text="&#xE721;" FontSize="12" Foreground="{DynamicResource Text2}" HorizontalAlignment="Right" Margin="0,0,11,0" IsHitTestVisible="False"/></Grid>
  </Grid>
  <Grid Grid.Row="1"><Grid.ColumnDefinitions><ColumnDefinition x:Name="ListColumn" Width="208"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
    <DockPanel Margin="12,0,12,16">
      <StackPanel x:Name="FileLinks" DockPanel.Dock="Bottom" Margin="12,10,0,0"/>
      <ScrollViewer Style="{StaticResource PageScroll}"><StackPanel x:Name="SectionList"/></ScrollViewer>
    </DockPanel>
    <ScrollViewer x:Name="Scroll" Grid.Column="1" Style="{StaticResource PageScroll}">
      <Grid Margin="4,0,32,24"><Grid.ColumnDefinitions><ColumnDefinition Width="*" MaxWidth="1000"/></Grid.ColumnDefinitions>
        <StackPanel x:Name="PageHost"><TextBlock x:Name="Found" AutomationProperties.LiveSetting="Polite"/>
          <TextBlock x:Name="FoundHint" Style="{StaticResource Lead}"/><Border Height="16"/></StackPanel>
      </Grid>
    </ScrollViewer>
  </Grid>
  <Border x:Name="Bar" Grid.Row="2" Style="{StaticResource BarBorder}" Visibility="Collapsed"><DockPanel Margin="24,12,32,12">
    <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center" Margin="16,0,0,0">
      <Button x:Name="SaveButton" Style="{StaticResource AccentButton}" Content="Save" MinWidth="72" IsDefault="True"/>
      <Button x:Name="UndoButton" Content="Discard" MinWidth="72" Margin="8,0,0,0" ToolTip="Put back what is saved" Visibility="Collapsed"/>
      <Button x:Name="CancelButton" Content="Cancel" MinWidth="72" Margin="8,0,0,0" ToolTip="Close without saving"/>
    </StackPanel>
    <StackPanel VerticalAlignment="Center"><TextBlock x:Name="Unsaved" LineHeight="20" AutomationProperties.LiveSetting="Polite"/><TextBlock x:Name="Note" Style="{StaticResource Caption}"/></StackPanel>
  </DockPanel></Border>
</Grid>
'@
    foreach ($n in 'ListColumn', 'SectionList', 'FileLinks', 'Search', 'Scroll', 'PageHost', 'Found', 'FoundHint', 'Bar', 'SaveButton', 'UndoButton', 'CancelButton', 'Unsaved', 'Note') { $ui[$n] = $ui.Window.FindName($n) }
    $ui.StepGrids = @(); $ui.Columns = 3; $ui.JustSaved = $false
    $ui.Editors = [ordered]@{}; $ui.Sections = [ordered]@{}; $ui.Section = $null; $ui.All = @()
    $ui.Base = $Base; $ui.Settings = $Current; $ui.Busy = $false; $ui.Close = $false; $ui.SavedValues = $null; $ui.NoteText = ''
    $ui.Root = $null; $ui.MainPath = $null; $ui.LocalPath = $null   # Show-SettingsWindow
    $ui.CleanupButton = $null; $ui.CleanupTotal = $null; $ui.CleanupFact = $null; $ui.Timer = $null

    $steps = @{ Names = $(if (-not $StepRoot) { , $StepNames }); Root = $StepRoot }
    foreach ($name in $Help.Keys) {
        $section = $Help[$name].Section
        if (-not $ui.Sections.Contains($section)) { Add-SettingsSection $ui $section }
        $look = $SettingCards[$name]
        $e = @{ Name = $name; Section = $section; Kind = Get-SettingKind $name; StepList = $steps; Title = Get-SettingTitle $name; Control = $null; Card = $null }
        $e.Help = if ($look -and $look[3]) { $look[3] } else { "$($Help[$name].Help)" }
        if ($e.Kind -eq 'list' -and $name -ne 'DisabledSteps') { $e.Help = "$($e.Help) One per line.".Trim() }
        $e.Base = ConvertTo-SettingValue $e $Base[$name]
        $e.BaseText = ConvertTo-SettingText $e.Base
        # Most settings are at their default: those needn't be converted twice.
        if ([object]::Equals($Current[$name], $Base[$name])) { $e.Value = $e.Base; $e.OpenedText = $e.BaseText }
        else { $e.Value = ConvertTo-SettingValue $e $Current[$name]; $e.OpenedText = ConvertTo-SettingText $e.Value }
        $e.SavedText = $e.OpenedText; $e.SavedValue = $e.Value
        $e.Changed = $e.OpenedText -cne $e.BaseText
        $e.Unsaved = $false
        $e.FileHelp = $Help[$name].Help   # for the search
        $ui.Editors[$name] = $e
        Add-SettingSlot $ui $e
    }
    if ($ui.Sections.Contains('Cleanup')) {
        Add-SettingSlot $ui @{
            Name = ''; Section = 'Cleanup'; Title = 'Clean up now'; Text = 'clean up now cleanup disk'
            Help = 'Runs "Disk cleanup" now with the settings above, and clears old Windows components. What it deletes is gone for good. ' +
                   'A window shows how it goes; Windows may ask for admin rights.'
        }
    }

    # Under the sections. Import: the values in a file like the exported ones (Save keeps them).
    foreach ($b in @(@('ImportButton', 'Import...', 'Load settings from an exported file. Nothing changes until you save.'),
                     @('ExportButton', 'Export...', 'Put the settings that differ from the defaults in a file, to use on another PC.'),
                     @('DefaultsButton', 'Restore all defaults', 'Put every setting back to its default. Nothing changes until you save.'))) {
        $button = New-UiButton $b[1] 'LinkButton'
        $button.HorizontalAlignment = 'Left'; $button.Margin = '0,5'
        [Windows.Automation.AutomationProperties]::SetName($button, $b[1])
        [Windows.Automation.AutomationProperties]::SetHelpText($button, $b[2])
        $button.ToolTip = $b[2]
        $ui[$b[0]] = $button
        [void]$ui.FileLinks.Children.Add($button)
    }
    Add-UiHandler $ui.ImportButton 'Click' { param($Source) Import-SettingsForm (Get-UiRoot $Source) } 'Settings (import)'
    Add-UiHandler $ui.ExportButton 'Click' { param($Source) Export-SettingsForm (Get-UiRoot $Source) } 'Settings (export)'
    Add-UiHandler $ui.DefaultsButton 'Click' { param($Source) Reset-SettingsForm (Get-UiRoot $Source) } 'Settings'
    Add-UiHandler $ui.SaveButton 'Click' { param($Source) $ui = Get-UiRoot $Source; if ((Save-SettingsPage $ui) -and -not $ui.Host) { $ui.Close = $true; $ui.Window.Close() } } 'Settings (save)'
    Add-UiHandler $ui.UndoButton 'Click' { param($Source) Undo-SettingsForm (Get-UiRoot $Source) } 'Settings'
    Add-UiHandler $ui.CancelButton 'Click' { param($Source) $ui = Get-UiRoot $Source; $ui.Close = $true; $ui.Window.Close() } 'Settings'
    # (Stays open if the question can't be asked: Cancel, or for a page Discard, still lets it close.)
    Add-UiHandler $ui.Window 'Closing' { param($Source, $E) $E.Cancel = $true; $E.Cancel = -not (Confirm-SettingsClose $Source.Tag) } 'Settings (close)'

    # Whatever changes in a card bubbles up to the page.
    $invoke = ${function:Invoke-UiHandler}
    $changed = {
        param($Source, $E)
        $ui = $Source.Tag
        if ($ui.Busy) { return }
        $editor = Find-SettingEditor $E.Source
        if ($editor -and $editor.Control) { Update-SettingsView $ui $editor.Name }
    }
    $ui.PageHost.Tag = $ui
    $on = { param($a, $b) & $invoke $a $b $changed 'Settings' }.GetNewClosure()
    $ui.PageHost.AddHandler([Windows.Controls.Primitives.TextBoxBase]::TextChangedEvent, [Windows.Controls.TextChangedEventHandler]$on)
    $ui.PageHost.AddHandler([Windows.Controls.Primitives.Selector]::SelectionChangedEvent, [Windows.Controls.SelectionChangedEventHandler]$on)
    $ui.PageHost.AddHandler([Windows.Controls.Primitives.ToggleButton]::CheckedEvent, [Windows.RoutedEventHandler]$on)
    $ui.PageHost.AddHandler([Windows.Controls.Primitives.ToggleButton]::UncheckedEvent, [Windows.RoutedEventHandler]$on)

    Add-UiHandler $ui.Search 'TextChanged' { param($Source) [void](Set-SettingsFilter (Get-UiRoot $Source) $Source.Text) } 'Settings search'
    # Ctrl+F searches, and Enter there goes to the first one found. Esc ends the search, or else closes
    # it (an open list handles its own Esc before it gets here).
    Add-UiHandler $ui.Window 'PreviewKeyDown' {
        param($Source, $E)
        $ui = $Source.Tag
        if ("$($E.Key)" -eq 'F' -and "$([Windows.Input.Keyboard]::Modifiers)" -eq 'Control') { [void]$ui.Search.Focus(); $ui.Search.SelectAll(); $E.Handled = $true }
        elseif ("$($E.Key)" -eq 'Return' -and $ui.Search.IsKeyboardFocused) {
            $E.Handled = $true
            $first = @($ui.All | Where-Object { $_.Hit })[0]
            if ($ui.Search.Text.Trim() -and $first) { [void]$first.Slot.MoveFocus((New-Object Windows.Input.TraversalRequest ([Windows.Input.FocusNavigationDirection]::First))) }
        }
    } 'Settings'
    Add-UiHandler $ui.Window 'KeyDown' {
        param($Source, $E)
        if ("$($E.Key)" -ne 'Escape') { return }
        $E.Handled = $true
        if ($Source.Tag.Search.Text) { $Source.Tag.Search.Text = '' } else { $Source.Close() }
    } 'Settings'
    Add-UiHandler $ui.Window 'SizeChanged' { param($Source) Set-SettingsLayout $Source.Tag (Get-UiWidth $Source.Tag) } 'Settings'
    Update-SettingsBar $ui
    Show-SettingsSection $ui @($ui.Sections.Keys)[0]
    # The keyboard starts at the sections.
    [Windows.Input.FocusManager]::SetFocusedElement($ui.Window, $ui.Sections[0].Nav)
    $ui
}

# A setting's default in words, for the link's tooltip.
function Get-SettingValueText($Editor) {
    $v = $Editor.Base
    switch ($Editor.Kind) {
        'bool' { if ($v) { 'On' } else { 'Off' } }
        'choice' { if ($SettingChoiceTexts[$Editor.Name].$v) { $SettingChoiceTexts[$Editor.Name].$v } else { "$v" } }
        'map' { if ($v.Count) { @($v.Keys | Sort-Object | ForEach-Object { "$_ $($v[$_])" }) -join ', ' } else { 'none' } }
        default { if (@($v | Where-Object { "$_" }).Count) { @($v) -join ', ' } else { 'none' } }
    }
}

# "Reset to 120", or just "Reset" (the link's tooltip says the value) when that would be long.
function Get-ResetText($Editor) {
    $v = $Editor.Base
    $text = switch ($Editor.Kind) {
        'bool' { if ($v) { 'on' } else { 'off' } }
        'choice' { if ($SettingChoiceTexts[$Editor.Name].$v) { $SettingChoiceTexts[$Editor.Name].$v } else { "$v" } }
        'days' { if ($v.Count -eq 1) { $v[0] } }
        { $_ -in 'int', 'time' } { "$v" }
    }
    if ($text -and $text.Length -le 12) { "Reset to $text" } else { 'Reset' }
}

# A section: its entry in the list, and its (still empty) page.
function Add-SettingsSection($Ui, [string]$Name) {
    $nav = New-Object Windows.Controls.RadioButton
    $nav.Style = Get-UiStyle 'NavItem'; $nav.GroupName = 'Sections'; $nav.Tag = $Name
    $nav.Height = [double]::NaN; $nav.MinHeight = 34; $nav.Margin = '0,0,0,2'
    $line = New-Object Windows.Controls.StackPanel
    $line.Margin = '0,5'
    $word = New-UiText $Name
    $word.TextWrapping = 'Wrap'
    # Under it, the number of settings changed (or found).
    $count = New-UiText '' 'Caption'
    $count.FontWeight = 'Normal'
    [void]$line.Children.Add($word); [void]$line.Children.Add($count)
    $nav.Content = $line
    Add-UiHandler $nav 'Click' { param($Source) $ui = Get-UiRoot $Source; $ui.Search.Text = ''; Show-SettingsSection $ui $Source.Tag } 'Settings'
    [void]$Ui.SectionList.Children.Add($nav)

    $panel = New-Object Windows.Controls.StackPanel
    $panel.Visibility = 'Collapsed'
    $head = New-UiText $Name 'Heading'
    $head.Margin = '0,7,0,8'
    [void]$panel.Children.Add($head)
    [void]$Ui.PageHost.Children.Add($panel)
    $Ui.Sections[$Name] = @{ Name = $Name; Panel = $panel; Nav = $nav; Count = $count; Editors = @() }
}

# The place of a setting's card on its section's page.
function Add-SettingSlot($Ui, $Editor) {
    $Editor.Slot = New-Object Windows.Controls.Border
    $Editor.Slot.Tag = $Editor
    $Editor.Hit = $true
    [void]$Ui.Sections[$Editor.Section].Panel.Children.Add($Editor.Slot)
    $Ui.Sections[$Editor.Section].Editors += $Editor
    $Ui.All += $Editor
}

# In little room, a narrower list of sections and the steps in two columns.
function Set-SettingsLayout($Ui, [double]$Width) {
    if (-not $Width) { return }
    $Ui.ListColumn.Width = New-Object Windows.GridLength $(if ($Width -lt 800) { 168 } else { 208 })
    $Ui.Columns = if ($Width -lt 1000) { 2 } else { 3 }
    foreach ($g in $Ui.StepGrids) { $g.Columns = $Ui.Columns }
}

# Shows one section.
function Show-SettingsSection($Ui, [string]$Name) {
    $Ui.Section = $Name
    $s = $Ui.Sections[$Name]
    Show-SettingCards $Ui $s.Editors
    foreach ($e in $s.Editors) { $e.Slot.Visibility = 'Visible' }
    foreach ($o in $Ui.Sections.Values) { $o.Panel.Visibility = if ($o -eq $s) { 'Visible' } else { 'Collapsed' } }
    foreach ($c in 0..2) { $Ui.PageHost.Children[$c].Visibility = 'Collapsed' }
    $s.Nav.IsChecked = $true
    $Ui.Scroll.ScrollToTop()
    if ($Ui.JustSaved) { $Ui.JustSaved = $false; Update-SettingsBar $Ui }
}

# Makes the cards that aren't there yet (without taking that for changes).
function Show-SettingCards($Ui, $Editors) {
    $was = $Ui.Busy
    $Ui.Busy = $true
    try { foreach ($e in $Editors) { Add-SettingCard $Ui $e } } finally { $Ui.Busy = $was }
}

# Makes the other sections' cards while the open window has nothing else to do, one at a time, so that a section or the
# search shows at once too. (Not "Clean up now": its card starts measuring.)
function Start-SettingCards($Ui) {
    $next = ${function:Add-NextSettingCard}; $shown = ${function:Test-UiShown}
    $Ui.MakeNext = [Action]{ if ((& $shown $Ui) -and -not $Ui.Leaving) { & $next $Ui } }.GetNewClosure()
    Add-NextSettingCard $Ui
}
function Add-NextSettingCard($Ui) {
    Invoke-UiHandler $Ui $null {
        param($Source)
        $left = @(foreach ($e in $Source.Editors.Values) { if (-not $e.Card) { $e } })
        if (-not $left.Count) { return }
        # The steps' names take the longest: those by themselves.
        if ($null -eq $left[0].StepList.Names) { [void](Get-SettingSteps $left[0]) } else { Show-SettingCards $Source $left[0] }
        [void]$Source.Window.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::ApplicationIdle, $Source.MakeNext)
    } 'Settings'
}

# Goes to a setting.
function Show-Setting($Ui, [string]$Name) {
    $e = $Ui.Editors[$Name]
    $Ui.Search.Text = ''
    Show-SettingsSection $Ui $e.Section
    Update-UiNow
    $e.Slot.BringIntoView()
    [void]$e.Slot.MoveFocus((New-Object Windows.Input.TraversalRequest ([Windows.Input.FocusNavigationDirection]::First)))
}

# What the search looks through.
function Get-SettingSearchText($Editor) {
    if (-not $Editor.Text) {
        $name = $Editor.Name
        $choices = if ($Editor.Kind -eq 'choice') { "$($SettingChoiceTexts[$name].Values)" }
        $Editor.Text = "$name $(Get-SettingLabel $name) $($Editor.Title) $($Editor.Help) $($Editor.FileHelp) $choices"
    }
    $Editor.Text
}

# Shows only the settings whose name or help has every word of $Text, from all sections (with none:
# the section shown before), and says how many in each section. Returns the names shown.
function Set-SettingsFilter($Ui, [string]$Text) {
    $words = @("$Text".Trim() -split '\s+' | Where-Object { $_ })
    foreach ($e in $Ui.All) {
        $e.Hit = $true
        foreach ($w in $words) { if ((Get-SettingSearchText $e).IndexOf($w, [StringComparison]::OrdinalIgnoreCase) -lt 0) { $e.Hit = $false; break } }
    }
    $shown = @($Ui.All | Where-Object { $_.Hit -and $_.Name } | ForEach-Object { $_.Name })
    $Ui.Searching = $words.Count -gt 0
    if (-not $words.Count) { Show-SettingsSection $Ui $Ui.Section; Update-SettingsCounts $Ui; return $shown }

    $hits = @($Ui.All | Where-Object { $_.Hit })
    Show-SettingCards $Ui $hits
    foreach ($e in $Ui.All) { $e.Slot.Visibility = if ($e.Hit) { 'Visible' } else { 'Collapsed' } }
    foreach ($s in $Ui.Sections.Values) {
        $any = @($s.Editors | Where-Object { $_.Hit }).Count -gt 0
        $s.Panel.Visibility = if ($any) { 'Visible' } else { 'Collapsed' }
        $s.Nav.IsChecked = $false
    }
    $Ui.Found.Margin = '0,7,0,0'
    $Ui.Found.Text = if ($hits.Count) { "$($hits.Count) found" } else { 'Nothing found' }
    $Ui.FoundHint.Text = if ($hits.Count) { '' } else { 'Try another word, or fewer of them.' }
    $Ui.FoundHint.ClearValue([Windows.UIElement]::VisibilityProperty)
    foreach ($c in 0, 2) { $Ui.PageHost.Children[$c].Visibility = 'Visible' }
    $Ui.Scroll.ScrollToTop()
    Update-SettingsCounts $Ui
    $shown
}

# After values changed ($Names; none: maybe all of them): the reset links, the counts and the bar.
function Update-SettingsView($Ui, [string[]]$Names) {
    foreach ($n in $(if ($Names) { $Names } else { @($Ui.Editors.Keys) })) {
        $e = $Ui.Editors[$n]
        $text = ConvertTo-SettingText (Read-SettingEditor $e)
        $e.Changed = $text -cne $e.BaseText
        $e.Unsaved = $text -cne $e.SavedText
        Set-SettingMark $e
    }
    if ($Names -and -not (Test-SettingsUnsaved $Ui)) { $Ui.NoteText = '' }
    Update-SettingsBar $Ui
}

function Test-SettingsUnsaved($Ui) { foreach ($e in $Ui.Editors.Values) { if ($e.Unsaved) { return $true } }; $false }

# The counts, and the bar with Save. After saving, the page's bar says so, until something else is changed or opened.
function Update-SettingsBar($Ui) {
    Update-SettingsCounts $Ui
    $n = 0
    foreach ($e in $Ui.Editors.Values) { if ($e.Unsaved) { $n++ } }
    $Ui.UnsavedCount = $n
    if ($n -or $Ui.NoteText) { $Ui.JustSaved = $false }
    $undo = if ($Ui.Host) { $Ui.UndoButton } else { $Ui.CancelButton }
    $said = if ($n) { "$n unsaved change$(if ($n -ne 1) { 's' })" } elseif ($Ui.JustSaved) { 'Saved' } else { 'Nothing to save' }
    $Ui.Note.Text = if ($Ui.JustSaved) { 'The next run uses it.' }
                    elseif (-not $Ui.NoteText) { 'Nothing changes until you save. The next run uses it.' }
                    elseif ($n) { "$($Ui.NoteText), not saved yet: Save keeps them, $($undo.Content) doesn't." }
                    else { "$($Ui.NoteText): the same as what's saved." }
    Set-UiColor $Ui.Note 'Foreground' $(if ($Ui.NoteText) { 'Warning' } else { 'Text2' })
    # The keyboard mustn't be left on a button that goes.
    if (-not $n -and $Ui.Section -and $Ui.Bar.IsKeyboardFocusWithin) { [void]$Ui.Sections[$Ui.Section].Nav.Focus() }
    $Ui.SaveButton.IsEnabled = $n -gt 0
    foreach ($b in $Ui.SaveButton, $Ui.UndoButton, $Ui.CancelButton) { $b.Visibility = if (-not $Ui.JustSaved -and $b -in $Ui.SaveButton, $undo) { 'Visible' } else { 'Collapsed' } }
    $Ui.Bar.Visibility = if ($n -or $Ui.NoteText -or $Ui.JustSaved) { 'Visible' } else { 'Collapsed' }
    Set-UiLiveText $Ui.Unsaved $said
}

function Set-SettingMark($Editor) { if ($Editor.Reset) { $Editor.Reset.Visibility = if ($Editor.Changed) { 'Visible' } else { 'Collapsed' } } }

# In the list: how many settings differ from the defaults, or during a search, how many it found.
function Update-SettingsCounts($Ui) {
    foreach ($s in $Ui.Sections.Values) {
        $n = 0
        foreach ($e in $s.Editors) { if ($(if ($Ui.Searching) { $e.Hit } else { $e.Changed })) { $n++ } }
        $s.Count.Text = if ($n) { "$n $(if ($Ui.Searching) { 'found' } else { 'changed' })" } else { '' }
        $s.Nav.ToolTip = if ($n -and -not $Ui.Searching) { 'Settings that differ from their default' }
        [Windows.Automation.AutomationProperties]::SetName($s.Nav, "$($s.Name)$(if ($n) { ", $($s.Count.Text)" })")
    }
}

# Every setting to the value in $Values, here only: Save keeps them. The bar says $Note (what was done).
function Set-SettingsForm($Ui, $Values, [string]$Note) {
    $Ui.Busy = $true
    try { foreach ($e in $Ui.Editors.Values) { Set-SettingEditor $e $Values[$e.Name] } } finally { $Ui.Busy = $false }
    $Ui.NoteText = $Note
    Update-SettingsView $Ui
}

function Reset-SettingsForm($Ui) { Set-SettingsForm $Ui $Ui.Base 'Defaults set' }

# "Discard": the changed settings back to what's saved.
function Undo-SettingsForm($Ui) {
    $Ui.Busy = $true
    try { foreach ($e in $Ui.Editors.Values) { if ($e.Unsaved) { Set-SettingEditor $e $e.SavedValue } } } finally { $Ui.Busy = $false }
    $Ui.NoteText = ''
    Update-SettingsView $Ui
}

# ----- What the buttons do -----

# The values in the window, or nothing when some don't fit: then it says which, and goes to the first.
function Get-CheckedSettings($Ui) {
    $r = Get-SettingsFormValues $Ui.Editors
    if (-not $r.Problems.Count) { return $r.Values }
    $list = ($r.Problems.Keys | ForEach-Object { "- $(Get-SettingTitle $_): $($r.Problems[$_])" }) -join "`n"
    [void](Show-Message @($Ui.Window, "Please fix these first:`n`n$list", 'Settings', 'OK', 'Warning'))
    Show-Setting $Ui @($r.Problems.Keys)[0]
}

# What Save writes: the values changed in the window, over what the file says now (the menu may have added to it
# since the window opened: an app to leave alone, say).
function Get-ValuesToSave($Ui, $Values) {
    $write = [ordered]@{}
    foreach ($k in $Values.Keys) { $write[$k] = $Values[$k] }
    if (-not $Ui.MainPath) { return $write }
    $now = Read-Settings $Ui.MainPath $Ui.LocalPath
    if ($SettingsUnreadable) { return $write }
    foreach ($k in @($write.Keys)) {
        if (-not $Ui.Editors[$k].Unsaved) { $write[$k] = $now[$k] }
        elseif ($k -in 'KeepPackages', 'UnusedAppsIgnore' -and $Ui.FileValues) {
            $new = @($now[$k] | Where-Object { @($Ui.FileValues[$k]) -notcontains $_ })
            $write[$k] = [string[]]@(@($write[$k]) + $new | Where-Object { $_ } | Select-Object -Unique)
        }
    }
    $write
}

# Writes settings.local.psd1. True when that worked.
function Save-SettingsForm($Ui) {
    $values = Get-CheckedSettings $Ui
    if (-not $values) { return $false }
    try {
        $write = Get-ValuesToSave $Ui $values
        [void](Save-LocalSettings $Ui.LocalPath $write $Ui.Base)
        $Ui.FileValues = $write
    }
    catch { [void](Show-Message @($Ui.Window, "Couldn't save the settings: $_", 'Settings', 'OK', 'Error')); return $false }
    $Ui.SavedValues = $write
    # What the file has now is shown too: also what was added to it meanwhile, or the next Save would take that out.
    $Ui.Busy = $true
    try {
        foreach ($e in $Ui.Editors.Values) {
            $e.SavedValue = ConvertTo-SettingValue $e $write[$e.Name]
            $e.SavedText = ConvertTo-SettingText $e.SavedValue
            if ((ConvertTo-SettingText (Read-SettingEditor $e)) -cne $e.SavedText) { Set-SettingEditor $e $e.SavedValue }
        }
    } finally { $Ui.Busy = $false }
    $Ui.NoteText = ''
    Update-SettingsView $Ui
    $true
}

# Saves. The page stays, so there the rest comes with it: it says so, asks about a changed schedule, and the main window
# shows what's new. True when it's saved.
function Save-SettingsPage($Ui) {
    if (-not (Save-SettingsForm $Ui)) { return $false }
    if ($Ui.Host) {
        $Ui.JustSaved = $true
        Update-SettingsBar $Ui
        [void](Confirm-SettingsSchedule $Ui)
        $main = $Ui.Host
        Update-RunSettings $Ui.Root
        $main.Cache.Stamp = $null
        [void](Update-MenuSteps $main)
        [void](Update-MenuForm $main)
    }
    $true
}

# Whether it may close: with unsaved changes it asks what to do with them.
function Confirm-SettingsClose($Ui) {
    if ($Ui.Close -or $Ui.Leaving -or -not $Ui.UnsavedCount) { return $true }
    $n = $Ui.UnsavedCount
    $answer = Show-Message @($Ui.Window, "Save your changes?`n`n$n setting$(if ($n -ne 1) { 's' }) changed and not saved yet.", 'Settings', 'YesNoCancel', 'Question') -Labels @{ Yes = 'Save'; No = "Don't save"; Cancel = 'Stay' }
    if ($answer -eq 'Yes') { return Save-SettingsPage $Ui }
    $answer -eq 'No'
}

# The schedule that's saved, to see whether it changed.
function Get-SettingsSchedule($Ui) { @('ScheduleDays', 'ScheduleTime', 'ScheduleWakePC' | ForEach-Object { $Ui.Editors[$_].SavedText }) -join ' ' }

# A new schedule only applies once the task is registered again (that needs admin rights): asks, once for each change saved.
function Confirm-SettingsSchedule($Ui) {
    $schedule = Get-SettingsSchedule $Ui
    if ($schedule -eq $Ui.Schedule) { return }
    $Ui.Schedule = $schedule
    $scheduled = [bool](Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue)
    $question = if ($scheduled) { 'The schedule changed. Apply it now? (Windows asks for admin rights.)' }
                else { 'Scheduled runs are off. Turn them on with this schedule now? (Windows asks for admin rights.)' }
    if ((Show-Message @($question, 'Settings', 'YesNo', 'Question')) -eq 'Yes') {
        $script = Join-Path $Ui.Root 'update.ps1'
        try { if (Test-IsAdmin) { Register-UpdateTask $script (Read-Settings $Ui.MainPath $Ui.LocalPath) } else { Restart-Elevated $script @{ Schedule = $true; Windowed = $true } } }
        catch { [void](Show-Message @("Your settings are saved, but the schedule wasn't changed: $($_.Exception.Message)`n`nSwitch Scheduled runs off and on again (on the This tool page) to try again.", 'Settings', 'OK', 'Warning')) }
    } else {
        Write-Host 'The new schedule applies once Scheduled runs is switched off and on again (on the This tool page).'
    }
}

$SettingsFileFilter = 'Settings (*.psd1)|*.psd1|All files (*.*)|*.*'

function Export-SettingsForm($Ui) {
    $values = Get-CheckedSettings $Ui
    if (-not $values) { return }
    $dialog = New-Object Microsoft.Win32.SaveFileDialog
    $dialog.Filter = $SettingsFileFilter; $dialog.FileName = "update-windows-settings-$env:COMPUTERNAME.psd1"
    try {
        if (-not $dialog.ShowDialog((Get-UiTop $Ui).Window)) { return }
        $names = @(Save-LocalSettings $dialog.FileName $values $Ui.Base @(
            "# Update Windows settings exported from $env:COMPUTERNAME on $(Get-Date -Format 'yyyy-MM-dd')."
            '# Import them in the settings (Import...), or copy this file to settings.local.psd1.'))
        [void](Show-Message @($Ui.Window, ("Exported $($names.Count) $(if ($names.Count -eq 1) { 'setting that differs' } else { 'settings that differ' }) from the defaults to:`n$($dialog.FileName)`n`nOn the other PC, open the settings and press Import..." +
            $(if ($names -contains 'PushNotifyUrl') { "`n`nThe address for your phone is in it: keep the file private." })), 'Settings', 'OK', 'Information'))
    } catch { [void](Show-Message @($Ui.Window, "Couldn't export the settings: $_", 'Settings', 'OK', 'Error')) }
}

function Import-SettingsForm($Ui) {
    $dialog = New-Object Microsoft.Win32.OpenFileDialog
    $dialog.Filter = $SettingsFileFilter
    try {
        if (-not $dialog.ShowDialog((Get-UiTop $Ui).Window)) { return }
        $r = Import-SettingsFile $dialog.FileName $Ui.MainPath
        Set-SettingsForm $Ui $r.Values 'Imported'
        if ($r.Problems.Count) {
            [void](Show-Message @($Ui.Window, "Imported, except:`n`n$(($r.Problems | ForEach-Object { "- $_" }) -join "`n")", 'Settings', 'OK', 'Warning'))
        }
    } catch { [void](Show-Message @($Ui.Window, "Couldn't import the settings: $_", 'Settings', 'OK', 'Error')) }
}

# "Clean up now": a run of the Disk cleanup step only. It reads the saved settings, so offer to save
# changes first.
function Start-SettingsCleanup($Ui) {
    if ($Ui.UnsavedCount) {
        $answer = Show-Message @($Ui.Window, 'Save your changes first? The cleanup uses the saved settings.', 'Settings', 'YesNoCancel', 'Question') -Labels @{ Yes = 'Save'; No = "Don't save" }
        if ($answer -eq 'Cancel') { return }
        if ($answer -eq 'Yes' -and -not (Save-SettingsPage $Ui)) { return }
    }
    $question = Get-CleanupQuestion (Read-Settings $Ui.MainPath $Ui.LocalPath)
    if ((Show-Message @($Ui.Window, $question, 'Settings', 'YesNo', 'Warning') -Labels @{ Yes = 'Clean up' }) -ne 'Yes') { return }
    Start-App $Ui.Root @('-Window', 'Run', '-Only', 'Disk cleanup')
}

# How much space what the cleanup cleans takes up, measured in the background (a few seconds).
function Start-SettingsMeasure($Ui) {
    $Ui.CleanupJob = Start-CleanupSizes $Ui.Settings
    $Ui.CleanupFact.Text = 'Measuring...'
    $Ui.Timer = New-Object Windows.Threading.DispatcherTimer
    $Ui.Timer.Interval = [timespan]::FromSeconds(1); $Ui.Timer.Tag = $Ui
    $Ui.Timer.add_Tick({
        param($Source)
        try {
            $sizes = Receive-CleanupSizes $Source.Tag.CleanupJob
            if ($null -eq $sizes) { return }
            $Source.Stop()
            Set-SettingsCleanupSize $Source.Tag $sizes
        } catch { $Source.Stop(); Write-WindowError 'Settings (cleanup size)' $_ }
    })
    $Ui.Timer.Start()
}
function Set-SettingsCleanupSize($Ui, $Sizes) {
    $Ui.CleanupTotal.Text = Format-CleanupTotal $Sizes
    $Ui.CleanupFact.Text = "Frees about $(Format-Size ($Sizes | Measure-Object Freeable -Sum).Sum)"
}

function Show-SettingsWindow([string]$Root) {
    $mainPath = Join-Path $Root 'settings.psd1'
    $localPath = Get-LocalSettingsPath $Root
    $base = Read-Settings $mainPath $null
    $current = Read-Settings $mainPath $localPath
    $problems = @($SettingProblems | Where-Object { $_ }); $unreadable = $SettingsUnreadable
    $ui = New-SettingsForm (Get-SettingsHelp $mainPath) $current $base -StepRoot $Root
    $ui.Root = $Root; $ui.MainPath = $mainPath; $ui.LocalPath = $localPath; $ui.FileValues = $current
    $ui.MenuKey = 'settings'   # its button at the left of the main window
    $ui.Schedule = Get-SettingsSchedule $ui
    if ($problems.Count) {
        $ui.Trouble = if ($unreadable) { "$unreadable`n`nThe standard settings are shown here instead. Save keeps the old file next to the new one, as settings.local.psd1.broken- and the time." }
                      else { "Some settings were left out.`n`n$(($problems | ForEach-Object { "- $_" }) -join "`n")`n`nWhat is used instead is shown here." }
        Add-UiHandler $ui.Window 'ContentRendered' { param($Source) $u = $Source.Tag; if ($u.Trouble) { $text = $u.Trouble; $u.Trouble = $null; [void](Show-Message @($Source, $text, 'Settings', 'OK', 'Warning')) } } 'Settings'
    }
    Set-UiFill $ui { Start-SettingCards $ui } 'Settings'
    try { [void](Show-UiWindow $ui) } finally { if ($ui.Timer) { $ui.Timer.Stop() } }
    if (-not $ui.SavedValues) { return }
    Write-Host 'Settings saved to settings.local.psd1.' -ForegroundColor Green
    Confirm-SettingsSchedule $ui
}
