# The settings window (settings.cmd, update.ps1 -Settings): every setting on tabs by section, with
# its help text from settings.psd1. Saving writes the settings that differ from settings.psd1 to
# settings.local.psd1 and, when the schedule changed, offers to apply it.

# "MinFreeSpaceGB" -> "Min free space GB"
function Get-SettingLabel([string]$Name) {
    $words = [regex]::Matches($Name, '[A-Z]{2,}s(?![a-z])|[A-Z]+(?![a-z])|[A-Z][a-z]+|[a-z]+|\d+') | ForEach-Object { $_.Value }
    $text = ($words | ForEach-Object { if ($_ -cmatch '^[A-Z][a-z]') { $_.ToLower() } else { $_ } }) -join ' '
    $text.Substring(0, 1).ToUpper() + $text.Substring(1)
}

# One control for a setting, plus how to read and set its value: @{ Control; Get; Set }.
# $StepNames: the steps to pick from for DisabledSteps and StepTimeouts.
function New-SettingEditor([string]$Name, [string[]]$StepNames = @()) {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    $names = @($StepNames)
    if ($Name -eq 'DisabledSteps') {
        # Tick the steps. A name from before that isn't a step's whole name (a part of one, or a
        # step since removed) stays in the list, ticked, so saving doesn't drop it.
        $c = New-Object Windows.Forms.CheckedListBox -Property @{ CheckOnClick = $true; Width = 320; Height = 170 }
        return @{
            Control = $c
            Get     = { [string[]]@($c.CheckedItems | ForEach-Object { "$_" }) }.GetNewClosure()
            Set     = {
                param($v)
                $picked = @($v | Where-Object { $_ })
                $c.Items.Clear()
                foreach ($n in @($names) + @($picked | Where-Object { $names -notcontains $_ })) { [void]$c.Items.Add($n, ($picked -contains $n)) }
            }.GetNewClosure()
        }
    }
    if ($Name -eq 'StepTimeouts') {
        # A table: pick a step in the first column, type its minutes in the second. A number that
        # isn't one keeps its text as the value, so Test-SettingValue reports it.
        $c = New-Object Windows.Forms.DataGridView -Property @{
            Width = 420; Height = 150; RowHeadersVisible = $false; AutoSizeColumnsMode = 'Fill'
            BackgroundColor = [Drawing.SystemColors]::Window; SelectionMode = 'FullRowSelect'; EditMode = 'EditOnEnter'
        }
        $stepColumn = New-Object Windows.Forms.DataGridViewComboBoxColumn -Property @{ HeaderText = 'Step'; FillWeight = 75; FlatStyle = 'Flat' }
        [void]$stepColumn.Items.AddRange([object[]]$names)
        $minutesColumn = New-Object Windows.Forms.DataGridViewTextBoxColumn -Property @{ HeaderText = 'Minutes'; FillWeight = 25 }
        [void]$c.Columns.Add($stepColumn); [void]$c.Columns.Add($minutesColumn)
        return @{
            Control = $c
            Get     = {
                $map = @{}
                foreach ($row in $c.Rows) {
                    if ($row.IsNewRow) { continue }
                    $step = "$($row.Cells[0].Value)".Trim(); $minutes = "$($row.Cells[1].Value)".Trim()
                    if (-not $step -and -not $minutes) { continue }
                    $map[$step] = $(if ($minutes -match '^\d+$') { [int]$minutes } else { $minutes })
                }
                $map
            }.GetNewClosure()
            Set     = {
                param($v)
                $c.Rows.Clear()
                foreach ($k in @($v.Keys | Sort-Object)) {
                    # A name that isn't a step's (yet) still has to be one of the column's choices.
                    if (-not $c.Columns[0].Items.Contains($k)) { [void]$c.Columns[0].Items.Add($k) }
                    [void]$c.Rows.Add($k, "$($v[$k])")
                }
            }.GetNewClosure()
        }
    }
    switch (Get-SettingKind $Name) {
        'bool' {
            $c = New-Object Windows.Forms.CheckBox -Property @{ Text = 'Yes'; AutoSize = $true }
            return @{ Control = $c; Get = { [bool]$c.Checked }.GetNewClosure(); Set = { param($v) $c.Checked = [bool]$v }.GetNewClosure() }
        }
        'int' {
            $max = if ($SettingRanges.ContainsKey($Name)) { $SettingRanges[$Name][1] } else { 100000 }
            $c = New-Object Windows.Forms.NumericUpDown -Property @{ Minimum = 0; Maximum = $max; Width = 90 }
            return @{ Control = $c; Get = { [int]$c.Value }.GetNewClosure(); Set = { param($v) $c.Value = [math]::Min([decimal]$v, $c.Maximum) }.GetNewClosure() }
        }
        'choice' {
            $c = New-Object Windows.Forms.ComboBox -Property @{ DropDownStyle = 'DropDownList'; Width = 140 }
            [void]$c.Items.AddRange([object[]]$SettingChoices[$Name])
            return @{ Control = $c; Get = { [string]$c.SelectedItem }.GetNewClosure(); Set = { param($v) $c.SelectedItem = [string]$v }.GetNewClosure() }
        }
        'days' {
            $c = New-Object Windows.Forms.FlowLayoutPanel -Property @{ AutoSize = $true; WrapContents = $false }
            $boxes = @{}
            foreach ($d in $DayNames) {
                $box = New-Object Windows.Forms.CheckBox -Property @{ Text = $d.Substring(0, 3); AutoSize = $true }
                $boxes[$d] = $box; [void]$c.Controls.Add($box)
            }
            $all = New-Object Windows.Forms.LinkLabel -Property @{ Text = 'every day'; AutoSize = $true; Padding = '6,4,0,0' }
            $all.add_LinkClicked({ foreach ($b in $boxes.Values) { $b.Checked = $true } }.GetNewClosure())
            [void]$c.Controls.Add($all)
            $names = $DayNames
            return @{
                Control = $c
                Get     = { @($names | Where-Object { $boxes[$_].Checked }) }.GetNewClosure()
                Set     = { param($v) foreach ($d in $names) { $boxes[$d].Checked = @($v) -contains $d } }.GetNewClosure()
            }
        }
        'time' {
            $c = New-Object Windows.Forms.DateTimePicker -Property @{ Format = 'Custom'; CustomFormat = 'HH:mm'; ShowUpDown = $true; Width = 80 }
            return @{
                Control = $c
                Get     = { $c.Value.ToString('HH:mm') }.GetNewClosure()
                Set     = { param($v) $c.Value = [datetime]::Today.Add([timespan]::Parse("$v")) }.GetNewClosure()
            }
        }
        'list' {
            $c = New-Object Windows.Forms.TextBox -Property @{ Multiline = $true; ScrollBars = 'Vertical'; Width = 300; Height = 64 }
            return @{
                Control = $c
                Get     = { [string[]]@($c.Lines | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }.GetNewClosure()
                Set     = { param($v) $c.Lines = [string[]]@($v) }.GetNewClosure()
            }
        }
        'map' {
            # "step name = minutes", one per line. A line that isn't a number of minutes keeps its text
            # as the value, so Test-SettingValue reports it.
            $c = New-Object Windows.Forms.TextBox -Property @{ Multiline = $true; ScrollBars = 'Vertical'; Width = 300; Height = 64 }
            return @{
                Control = $c
                Get     = {
                    $map = @{}
                    foreach ($line in $c.Lines) {
                        if ($line -match '^\s*(.+?)\s*=\s*(.*?)\s*$') {
                            $step = $Matches[1]; $minutes = $Matches[2]
                            $map[$step] = $(if ($minutes -match '^\d+$') { [int]$minutes } else { $minutes })
                        }
                        elseif ($line.Trim()) { $map[$line.Trim()] = '' }
                    }
                    $map
                }.GetNewClosure()
                Set     = { param($v) $c.Lines = [string[]]@($v.Keys | Sort-Object | ForEach-Object { "$_ = $($v[$_])" }) }.GetNewClosure()
            }
        }
        default {
            $c = New-Object Windows.Forms.TextBox -Property @{ Width = 420 }
            return @{ Control = $c; Get = { $c.Text.Trim() }.GetNewClosure(); Set = { param($v) $c.Text = "$v" }.GetNewClosure() }
        }
    }
}

# Builds the window, filled with $Current; Reset puts a setting back to $Base (settings.psd1).
# Returns @{ Form; Editors (name -> editor); SaveButton }; Show-SettingsWindow shows it.
function New-SettingsForm($Help, [hashtable]$Current, [hashtable]$Base, [string[]]$StepNames = @()) {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    $font = New-Object Drawing.Font('Segoe UI', 9)
    $form = New-Object Windows.Forms.Form -Property @{
        Text = 'Update Windows - settings'; Width = 860; Height = 680; StartPosition = 'CenterScreen'; Font = $font
        MinimumSize = New-Object Drawing.Size(700, 400)
    }
    $tabs = New-Object Windows.Forms.TabControl -Property @{ Dock = 'Fill' }
    $tip = New-Object Windows.Forms.ToolTip
    $editors = [ordered]@{}
    $pages = [ordered]@{}
    $rows = New-Object Collections.Generic.List[object]   # for the search box

    foreach ($name in $Help.Keys) {
        $section = $Help[$name].Section
        if (-not $pages.Contains($section)) {
            $page = New-Object Windows.Forms.TabPage -Property @{ Text = $section; Padding = '8,8,8,8' }
            $grid = New-Object Windows.Forms.TableLayoutPanel -Property @{ Dock = 'Fill'; AutoScroll = $true; ColumnCount = 2 }
            [void]$grid.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent', 100)))
            [void]$grid.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('AutoSize')))
            [void]$page.Controls.Add($grid); [void]$tabs.TabPages.Add($page)
            $pages[$section] = $grid
        }
        $grid = $pages[$section]

        $editor = New-SettingEditor $name $StepNames
        $editors[$name] = $editor
        & $editor.Set $Current[$name]

        # Left: name, help text and the control. Right: a link back to settings.psd1's value.
        $cell = New-Object Windows.Forms.FlowLayoutPanel -Property @{ FlowDirection = 'TopDown'; WrapContents = $false; AutoSize = $true; Margin = '0,0,0,14' }
        $title = New-Object Windows.Forms.Label -Property @{ Text = Get-SettingLabel $name; AutoSize = $true; Font = (New-Object Drawing.Font($font, [Drawing.FontStyle]::Bold)) }
        $tip.SetToolTip($title, "$name in settings.psd1")
        [void]$cell.Controls.Add($title)
        $text = $Help[$name].Help
        $how = switch ($name) {
            'DisabledSteps' { ' Tick the steps.' }
            'StepTimeouts' { ' Pick a step in the last row and type its minutes; to remove one, select its row and press Delete.' }
            default { if ((Get-SettingKind $name) -eq 'list') { ' One per line.' } elseif ((Get-SettingKind $name) -eq 'map') { " One 'name = value' per line." } }
        }
        $text = ($text + $how).Trim()
        if ($text) {
            [void]$cell.Controls.Add((New-Object Windows.Forms.Label -Property @{ Text = $text; AutoSize = $true; MaximumSize = New-Object Drawing.Size(640, 0); ForeColor = [Drawing.Color]::DimGray }))
        }
        [void]$cell.Controls.Add($editor.Control)

        $reset = New-Object Windows.Forms.LinkLabel -Property @{ Text = 'default'; AutoSize = $true }
        $tip.SetToolTip($reset, "Back to $(ConvertTo-SettingText $Base[$name]) (settings.psd1)")
        $set = $editor.Set; $value = $Base[$name]
        $reset.add_LinkClicked({ & $set $value }.GetNewClosure())

        $row = $grid.RowCount
        $grid.RowCount = $row + 1
        [void]$grid.RowStyles.Add((New-Object Windows.Forms.RowStyle('AutoSize')))
        $grid.Controls.Add($cell, 0, $row)
        $grid.Controls.Add($reset, 1, $row)
        $rows.Add([pscustomobject]@{ Name = $name; Text = "$name $(Get-SettingLabel $name) $text"; Section = $section; Controls = @($cell, $reset) })
    }

    # At the end of the Cleanup tab: run the cleanup now (Show-SettingsWindow handles the click).
    $cleanup = $null; $cleanupTotal = $null
    if ($pages.Contains('Cleanup')) {
        $grid = $pages['Cleanup']
        $cell = New-Object Windows.Forms.FlowLayoutPanel -Property @{ FlowDirection = 'TopDown'; WrapContents = $false; AutoSize = $true; Margin = '0,6,0,14' }
        $cleanup = New-Object Windows.Forms.Button -Property @{ Text = 'Clean up now'; Width = 140; Height = 30 }
        $about = New-Object Windows.Forms.Label -Property @{
            Text = 'Runs the "Disk cleanup" step now, with the settings above: old temp files and Windows Update downloads, ' +
                   'crash dumps, old Recycle Bin items, package caches and old Windows components. It opens in a window of its own.'
            AutoSize = $true; MaximumSize = New-Object Drawing.Size(640, 0); ForeColor = [Drawing.Color]::DimGray; Margin = '3,6,3,0'
        }
        $cleanupTotal = New-Object Windows.Forms.Label -Property @{
            Text = 'Measuring how much space they take up...'; AutoSize = $true; MaximumSize = New-Object Drawing.Size(640, 0); Margin = '3,6,3,0'
            Font = New-Object Drawing.Font($font, [Drawing.FontStyle]::Bold)
        }
        $cell.Controls.AddRange(@($cleanup, $about, $cleanupTotal))
        $row = $grid.RowCount
        $grid.RowCount = $row + 1
        [void]$grid.RowStyles.Add((New-Object Windows.Forms.RowStyle('AutoSize')))
        $grid.Controls.Add($cell, 0, $row)
        $rows.Add([pscustomobject]@{ Name = ''; Text = 'clean up now cleanup disk'; Section = 'Cleanup'; Controls = @($cell) })
    }

    # A search box above the tabs: only the settings whose name or help has the words stay.
    $searchBar = New-Object Windows.Forms.FlowLayoutPanel -Property @{ Dock = 'Top'; Height = 34; Padding = '6,5,6,0' }
    $search = New-Object Windows.Forms.TextBox -Property @{ Width = 260 }
    $found = New-Object Windows.Forms.Label -Property @{ AutoSize = $true; Padding = '8,4,0,0'; ForeColor = [Drawing.Color]::DimGray }
    $searchBar.Controls.AddRange(@((New-Object Windows.Forms.Label -Property @{ Text = 'Find a setting:'; AutoSize = $true; Padding = '0,4,0,0' }), $search, $found))

    # The bottom bar: the defaults, import and export on the left; Cancel, Save and a note on the right.
    $bottom = New-Object Windows.Forms.Panel -Property @{ Dock = 'Bottom'; Height = 44 }
    $bar = New-Object Windows.Forms.FlowLayoutPanel -Property @{ Dock = 'Fill'; FlowDirection = 'RightToLeft'; Padding = '0,6,8,6' }
    $left = New-Object Windows.Forms.FlowLayoutPanel -Property @{ Dock = 'Left'; FlowDirection = 'LeftToRight'; AutoSize = $true; WrapContents = $false; Padding = '8,6,0,6' }
    $cancel = New-Object Windows.Forms.Button -Property @{ Text = 'Cancel'; Width = 90; DialogResult = 'Cancel' }
    $save = New-Object Windows.Forms.Button -Property @{ Text = 'Save'; Width = 90 }
    $note = New-Object Windows.Forms.Label -Property @{ Text = 'Saved to settings.local.psd1 (this PC only).'; AutoSize = $true; Padding = '0,7,12,0'; ForeColor = [Drawing.Color]::DimGray }
    # Every setting back to settings.psd1's value, in the window only: Save keeps it, Cancel doesn't.
    $defaults = New-Object Windows.Forms.Button -Property @{ Text = 'Restore all defaults'; Width = 150 }
    $all = $editors; $baseValues = $Base
    # (Worked out here: the handler below can't call this file's functions.)
    $amber = ConvertTo-ThemeColor ([Drawing.Color]::FromArgb(154, 103, 0)) -Dark:(Test-DarkMode)
    $restoreDefaults = {
        foreach ($n in @($all.Keys)) { & $all[$n].Set $baseValues[$n] }
        $note.Text = 'Defaults set: Save keeps them.'
        $note.ForeColor = $amber
    }.GetNewClosure()
    $defaults.add_Click($restoreDefaults)
    # Export: the settings in the window that differ from settings.psd1, to a file; Import: a file
    # like that into the window (Save keeps it). Show-SettingsWindow handles the clicks.
    $import = New-Object Windows.Forms.Button -Property @{ Text = 'Import...'; Width = 80 }
    $export = New-Object Windows.Forms.Button -Property @{ Text = 'Export...'; Width = 80 }
    $tip.SetToolTip($import, 'Load settings from a file exported on this or another PC. Save keeps them.')
    $tip.SetToolTip($export, 'Save the settings in this window that differ from the defaults to a file, to use on another PC.')
    $bar.Controls.AddRange(@($cancel, $save, $note))
    $left.Controls.AddRange(@($defaults, $import, $export))
    $bottom.Controls.Add($bar); $bottom.Controls.Add($left)
    $form.Controls.Add($tabs); $form.Controls.Add($searchBar); $form.Controls.Add($bottom)
    $form.AcceptButton = $save; $form.CancelButton = $cancel

    @{ Form = $form; Editors = $editors; SaveButton = $save; CleanupButton = $cleanup; CleanupTotal = $cleanupTotal
       DefaultsButton = $defaults; RestoreDefaults = $restoreDefaults; Note = $note; ImportButton = $import; ExportButton = $export
       Tabs = $tabs; Rows = $rows; Search = $search; Found = $found }
}

# Shows only the settings whose name or help has every word of $Text (all with none), says how many
# on each tab, and goes to the first tab with any. Returns the names shown.
function Set-SettingsFilter($Ui, [string]$Text) {
    $words = @("$Text".Trim() -split '\s+' | Where-Object { $_ })
    $shown = @(); $perTab = @{}
    foreach ($r in $Ui.Rows) {
        $hit = -not @($words | Where-Object { $r.Text.IndexOf($_, [StringComparison]::OrdinalIgnoreCase) -lt 0 }).Count
        foreach ($c in $r.Controls) { $c.Visible = $hit }
        if ($hit) { $perTab[$r.Section] = 1 + [int]$perTab[$r.Section]; if ($r.Name) { $shown += $r.Name } }
    }
    $first = $null
    foreach ($page in $Ui.Tabs.TabPages) {
        if (-not $page.Tag) { $page.Tag = $page.Text }
        $n = [int]$perTab[$page.Tag]
        $page.Text = if ($words.Count) { "$($page.Tag) ($n)" } else { $page.Tag }
        if ($n -and -not $first) { $first = $page }
    }
    if ($words.Count -and $first) { $Ui.Tabs.SelectedTab = $first }
    $Ui.Found.Text = if (-not $words.Count) { '' } elseif ($shown.Count) { "$($shown.Count) found" } else { 'none found' }
    $shown
}

# Reads an exported settings file over settings.psd1 ($MainPath): @{ Values; Problems } (Problems:
# what in the file was ignored and why).
function Import-SettingsFile([string]$Path, [string]$MainPath) {
    $values = Read-Settings $MainPath $Path
    @{ Values = $values; Problems = @($script:SettingProblems) }
}

# The settings whose values in the window ($Values) differ from $Saved.
function Get-ChangedSettings($Values, [hashtable]$Saved) {
    @($Values.Keys | Where-Object { (ConvertTo-SettingText $Values[$_]) -ne (ConvertTo-SettingText $Saved[$_]) })
}

# The values in the window, and what's wrong with them (name -> reason).
function Get-SettingsFormValues($Editors) {
    $values = [ordered]@{}; $problems = [ordered]@{}
    foreach ($name in $Editors.Keys) {
        # @() keeps an empty or one-item list a list: PowerShell unrolls what a block returns (and what
        # an if statement returns, so the assignment is inside each branch).
        if ((Get-SettingKind $name) -in 'list', 'days') { $values[$name] = [string[]]@(& $Editors[$name].Get) }
        else { $values[$name] = & $Editors[$name].Get }
        if ($why = Test-SettingValue $name $values[$name]) { $problems[$name] = $why }
    }
    @{ Values = $values; Problems = $problems }
}

function Show-SettingsWindow([string]$Root) {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    [Windows.Forms.Application]::EnableVisualStyles()
    $mainPath = Join-Path $Root 'settings.psd1'
    $localPath = Join-Path $Root 'settings.local.psd1'
    $base = Read-Settings $mainPath $null
    $current = Read-Settings $mainPath $localPath
    $ui = New-SettingsForm (Get-SettingsHelp $mainPath) $current $base (Get-StepNames $Root)
    $form = $ui.Form; $editors = $ui.Editors
    $ui.Search.add_TextChanged({ [void](Set-SettingsFilter $ui $ui.Search.Text) })

    # No GetNewClosure here: the handler runs inside this function (during ShowDialog), so it sees
    # these variables and the script's functions; a closure would see neither of the functions.
    $ui.SaveButton.add_Click({
        $r = Get-SettingsFormValues $editors
        if ($r.Problems.Count) {
            $list = ($r.Problems.Keys | ForEach-Object { "- $(Get-SettingLabel $_): $($r.Problems[$_])" }) -join "`n"
            [void][Windows.Forms.MessageBox]::Show($form, "Please fix these first:`n`n$list", 'Settings', 'OK', 'Warning')
            return
        }
        try { [void](Save-LocalSettings $localPath $r.Values $base) }
        catch { [void][Windows.Forms.MessageBox]::Show($form, "Couldn't save settings.local.psd1: $_", 'Settings', 'OK', 'Error'); return }
        $form.Tag = $r.Values
        $form.DialogResult = 'OK'
    })

    $fileFilter = 'Settings (*.psd1)|*.psd1|All files (*.*)|*.*'
    $ui.ExportButton.add_Click({
        $r = Get-SettingsFormValues $editors
        if ($r.Problems.Count) {
            $list = ($r.Problems.Keys | ForEach-Object { "- $(Get-SettingLabel $_): $($r.Problems[$_])" }) -join "`n"
            [void][Windows.Forms.MessageBox]::Show($form, "Please fix these first:`n`n$list", 'Settings', 'OK', 'Warning')
            return
        }
        $dialog = New-Object Windows.Forms.SaveFileDialog -Property @{ Filter = $fileFilter; FileName = "update-windows-settings-$env:COMPUTERNAME.psd1" }
        try {
            if ($dialog.ShowDialog($form) -ne 'OK') { return }
            $names = @(Save-LocalSettings $dialog.FileName $r.Values $base @(
                "# Update Windows settings exported from $env:COMPUTERNAME on $(Get-Date -Format 'yyyy-MM-dd')."
                '# Import them in the settings window (Import...), or copy this file to settings.local.psd1.'))
            [void][Windows.Forms.MessageBox]::Show($form, "Exported $($names.Count) setting(s) that differ from the defaults to:`n$($dialog.FileName)", 'Settings', 'OK', 'Information')
        } catch { [void][Windows.Forms.MessageBox]::Show($form, "Couldn't export the settings: $_", 'Settings', 'OK', 'Error') }
        finally { $dialog.Dispose() }
    })
    $ui.ImportButton.add_Click({
        $dialog = New-Object Windows.Forms.OpenFileDialog -Property @{ Filter = $fileFilter }
        try {
            if ($dialog.ShowDialog($form) -ne 'OK') { return }
            $r = Import-SettingsFile $dialog.FileName $mainPath
            foreach ($n in @($editors.Keys)) { & $editors[$n].Set $r.Values[$n] }
            $ui.Note.Text = 'Imported: Save keeps it.'
            $ui.Note.ForeColor = Get-ThemeColor ([Drawing.Color]::FromArgb(154, 103, 0))
            if ($r.Problems.Count) {
                [void][Windows.Forms.MessageBox]::Show($form, "Imported, except:`n`n$(($r.Problems | ForEach-Object { "- $_" }) -join "`n")", 'Settings', 'OK', 'Warning')
            }
        } catch { [void][Windows.Forms.MessageBox]::Show($form, "Couldn't import the settings: $_", 'Settings', 'OK', 'Error') }
        finally { $dialog.Dispose() }
    })

    # "Clean up now": a run of the Disk cleanup step only. It reads the saved settings, so offer to
    # save changes first.
    if ($ui.CleanupButton) {
        $ui.CleanupButton.add_Click({
            $r = Get-SettingsFormValues $editors
            $saved = Read-Settings $mainPath $localPath
            if ((Get-ChangedSettings $r.Values $saved).Count) {
                $answer = [Windows.Forms.MessageBox]::Show($form, "Save your changes first? The cleanup uses the saved settings.", 'Settings', 'YesNoCancel', 'Question')
                if ($answer -eq 'Cancel') { return }
                if ($answer -eq 'Yes') {
                    if ($r.Problems.Count) {
                        $list = ($r.Problems.Keys | ForEach-Object { "- $(Get-SettingLabel $_): $($r.Problems[$_])" }) -join "`n"
                        [void][Windows.Forms.MessageBox]::Show($form, "Please fix these first:`n`n$list", 'Settings', 'OK', 'Warning')
                        return
                    }
                    try { [void](Save-LocalSettings $localPath $r.Values $base) }
                    catch { [void][Windows.Forms.MessageBox]::Show($form, "Couldn't save settings.local.psd1: $_", 'Settings', 'OK', 'Error'); return }
                }
            }
            Start-UpdateScript (Join-Path $Root 'update.ps1') @('-Only', 'Disk cleanup') $false
        })
        # How much space what it cleans takes up, measured in the background (a few seconds).
        $measure = @{ Job = Start-CleanupSizes $current }
        $poll = New-Object Windows.Forms.Timer -Property @{ Interval = 1000 }
        $poll.add_Tick({
            $sizes = Receive-CleanupSizes $measure.Job
            if ($null -eq $sizes) { return }
            $poll.Stop()
            $ui.CleanupTotal.Text = Format-CleanupTotal $sizes
        })
        $poll.Start()
        $form.add_FormClosed({ $poll.Dispose() })
    }

    if ($form.ShowDialog() -ne 'OK') { return }
    $saved = $form.Tag
    Write-Host 'Settings saved to settings.local.psd1.' -ForegroundColor Green

    # A new schedule only applies once the task is registered again (that needs admin rights).
    $scheduleChanged = @('ScheduleDays', 'ScheduleTime', 'ScheduleWakePC') |
        Where-Object { (ConvertTo-SettingText $saved[$_]) -ne (ConvertTo-SettingText $current[$_]) }
    if (-not $scheduleChanged) { return }
    $scheduled = [bool](Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue)
    $question = if ($scheduled) { 'The schedule changed. Apply it now? (Windows asks for admin rights.)' }
                else { 'Scheduled runs are off. Turn them on with this schedule now? (Windows asks for admin rights.)' }
    if ([Windows.Forms.MessageBox]::Show($question, 'Settings', 'YesNo', 'Question') -eq 'Yes') {
        $script = Join-Path $Root 'update.ps1'
        if (Test-IsAdmin) { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $script -Schedule }
        else { Restart-Elevated $script @{ Schedule = $true } }
    } else {
        Write-Host 'The new schedule applies after enable-schedule.cmd runs.'
    }
}
