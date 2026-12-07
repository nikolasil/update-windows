# The menu's windows for things a run found: the unused apps (uninstall them, or leave them out of
# the list), going back to an older version of an app the last run updated, and comparing two runs.
# Like the menu, they run as administrator. Each Show-* function returns a message for the menu to
# show when there is nothing to open, or $null.

# Asks a question in a message box over $Owner: 'Yes', 'No' or 'Cancel'.
function Show-MenuQuestion($Owner, [string]$Text, [string]$Buttons = 'YesNo', [string]$Icon = 'Question') {
    "$((Show-Message @($Owner, $Text, 'Update Windows', $Buttons, $Icon)))"
}

function Show-MenuMessage($Owner, [string]$Text, [string]$Icon = 'Information') {
    [void](Show-Message @($Owner, $Text, 'Update Windows', 'OK', $Icon))
}

# A window with a line of text at the top, a list in the middle and buttons at the bottom right:
# @{ Form; Summary; List; Bar (add buttons to it) }.
function New-ListWindow([string]$Title, [int]$Width = 720, [int]$Height = 460, [switch]$CheckBoxes) {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    $form = New-Object Windows.Forms.Form -Property @{
        Text = "Update Windows - $Title"; Width = $Width; Height = $Height; StartPosition = 'CenterParent'
        Font = New-Object Drawing.Font('Segoe UI', 9); MinimumSize = New-Object Drawing.Size(560, 300)
    }
    $summary = New-Object Windows.Forms.Label -Property @{ Dock = 'Top'; AutoSize = $false; Height = 74; Padding = '12,10,12,4' }
    $list = New-Object Windows.Forms.ListView -Property @{ Dock = 'Fill'; View = 'Details'; FullRowSelect = $true; GridLines = $true; HeaderStyle = 'Nonclickable'; CheckBoxes = [bool]$CheckBoxes; MultiSelect = $false }
    $bar = New-Object Windows.Forms.FlowLayoutPanel -Property @{ Dock = 'Bottom'; FlowDirection = 'RightToLeft'; Height = 44; Padding = '8,6,8,6' }
    $close = New-Object Windows.Forms.Button -Property @{ Text = 'Close'; Width = 90; DialogResult = 'Cancel' }
    $bar.Controls.Add($close)
    $form.Controls.Add($list); $form.Controls.Add($summary); $form.Controls.Add($bar)
    $form.CancelButton = $close
    @{ Form = $form; Summary = $summary; List = $list; Bar = $bar }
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

# The unused apps window: @{ Form; Summary; List; UninstallButton; IgnoreButton }.
function New-UnusedAppsForm([hashtable]$State) {
    $ui = New-ListWindow 'unused apps' -CheckBoxes
    [void]$ui.List.Columns.Add('App', 380); [void]$ui.List.Columns.Add('Size', 90, 'Right'); [void]$ui.List.Columns.Add('Last used', 180)
    $ui.UninstallButton = New-Object Windows.Forms.Button -Property @{ Text = 'Uninstall ticked...'; Width = 140 }
    $ui.IgnoreButton = New-Object Windows.Forms.Button -Property @{ Text = 'Leave ticked out of the list'; Width = 190 }
    $ui.Bar.Controls.AddRange(@($ui.UninstallButton, $ui.IgnoreButton))
    Set-UnusedAppsView $ui $State
    $ui
}

# Fills the window ($Ui from New-UnusedAppsForm) with the apps, biggest first.
function Set-UnusedAppsView($Ui, [hashtable]$State) {
    $apps = @($State.Apps)
    $total = ($apps | Measure-Object Bytes -Sum).Sum
    $Ui.Summary.Text = $(if ($apps.Count) { "$($apps.Count) app(s) not opened in $($State.Days)+ days, $(Format-Size $total) in all (found by the run on $($State.Run)). Tick the ones to uninstall; each one's own uninstaller opens." }
                         else { "No unused apps (as of the run on $($State.Run))." }) +
                       "`nWindows' records of when programs ran go back to $($State.Since)."
    $Ui.List.Items.Clear()
    foreach ($a in $apps) {
        $row = New-Object Windows.Forms.ListViewItem("$($a.Name)")
        $row.Tag = "$($a.Name)"
        [void]$row.SubItems.Add((Format-Size ([double]$a.Bytes)))
        [void]$row.SubItems.Add($(if ($a.LastUsed) { "$($a.LastUsed)" } else { 'not since the records began' }))
        [void]$Ui.List.Items.Add($row)
    }
}

# Runs an uninstall command (from ConvertTo-UninstallCommand) and waits for it, except for a link
# (steam://...), which hands it to the app that owns it.
function Start-Uninstall([hashtable]$Command) {
    if ($Command.Url) { Start-Process $Command.Url; return }
    if ("$($Command.Arguments)".Trim()) { Start-Process -FilePath $Command.File -ArgumentList $Command.Arguments -Wait -ErrorAction Stop }
    else { Start-Process -FilePath $Command.File -Wait -ErrorAction Stop }
}

function Show-UnusedApps([string]$Root) {
    $state = Read-UnusedAppsState $Run.LogRoot
    if (-not $state) { return 'No list yet: the Unused apps step makes it at the next run.' }
    # The handlers below change the state: keep it in a box they can update.
    $box = @{ State = Select-StillInstalledApps $state }
    $ui = New-UnusedAppsForm $box.State
    $form = $ui.Form
    # No GetNewClosure: the handlers run during ShowDialog, inside this function.
    $ui.UninstallButton.add_Click({
        $picked = @($ui.List.CheckedItems | ForEach-Object { "$($_.Tag)" })
        if (-not $picked.Count) { Show-MenuMessage $form 'Tick the apps to uninstall first.'; return }
        $started = @(); $skipped = @()
        foreach ($name in $picked) {
            $app = @($box.State.Apps | Where-Object { $_.Name -eq $name })[0]
            $command = ConvertTo-UninstallCommand $app.Uninstall
            if (-not $command) { $skipped += "$name (no uninstaller registered: try Settings > Apps > Installed apps)"; continue }
            $answer = Show-MenuQuestion $form "Uninstall $name ($(Format-Size ([double]$app.Bytes)))?`n`nIts own uninstaller opens: follow it there." 'YesNoCancel'
            if ($answer -eq 'Cancel') { break }
            if ($answer -ne 'Yes') { continue }
            if (-not $started.Count) { $form.UseWaitCursor = $true; [void](New-SafetyRestorePoint "uninstalling $name"); $form.UseWaitCursor = $false }
            try { Start-Uninstall $command; $started += $name } catch { $skipped += "$name ($_)" }
        }
        $before = @($box.State.Apps | ForEach-Object Name)
        $box.State = Select-StillInstalledApps $box.State
        $gone = @($before | Where-Object { @($box.State.Apps | ForEach-Object Name) -notcontains $_ })
        Save-UnusedAppsState $Run.LogRoot $box.State
        Set-UnusedAppsView $ui $box.State
        $waiting = @($started | Where-Object { $gone -notcontains $_ })
        $lines = @()
        if ($gone.Count) { $lines += "Uninstalled: $($gone -join ', ')." }
        if ($waiting.Count) { $lines += "Still installed: $($waiting -join ', '). Its uninstaller may still be open (or was cancelled); Steam and other launchers finish it there. The list drops it once it's gone." }
        if ($skipped.Count) { $lines += "Not uninstalled: $($skipped -join '; ')." }
        if ($lines.Count) { Show-MenuMessage $form ($lines -join "`n`n") }
    })
    $ui.IgnoreButton.add_Click({
        $picked = @($ui.List.CheckedItems | ForEach-Object { "$($_.Tag)" })
        if (-not $picked.Count) { Show-MenuMessage $form 'Tick the apps to leave out first.'; return }
        try { [void](Add-LocalSettingItems $Root 'UnusedAppsIgnore' $picked) }
        catch { Show-MenuMessage $form "Couldn't save the settings: $_" 'Error'; return }
        $box.State = Remove-AppsFromUnusedState $box.State $picked
        Save-UnusedAppsState $Run.LogRoot $box.State
        Set-UnusedAppsView $ui $box.State
        Show-MenuMessage $form "Left out of the list from now on: $($picked -join ', ').`n`n(UnusedAppsIgnore in the settings, on the Health checks tab.)"
    })
    Set-WindowTheme $form
    try { [void]$form.ShowDialog() } finally { $form.Dispose() }
    $null
}

# ----- Going back to an older version -----

# The undo window: @{ Form; Summary; List; RunBox; KeepBox; GoButton }. $Runs: Get-AppListRuns entries
# that have both lists.
function New-UndoForm($Runs) {
    $ui = New-ListWindow 'go back to an older version' 820 480
    foreach ($c in @(@('Where', 130), @('Name', 190), @('Before', 90), @('After', 90), @('Command that goes back', 290))) { [void]$ui.List.Columns.Add($c[0], $c[1]) }
    $top = New-Object Windows.Forms.FlowLayoutPanel -Property @{ Dock = 'Top'; Height = 34; Padding = '10,4,10,0' }
    $label = New-Object Windows.Forms.Label -Property @{ Text = 'Run:'; AutoSize = $true; Padding = '0,6,0,0' }
    $ui.RunBox = New-Object Windows.Forms.ComboBox -Property @{ DropDownStyle = 'DropDownList'; Width = 160 }
    foreach ($r in @($Runs)) { [void]$ui.RunBox.Items.Add($r.Run) }
    $top.Controls.AddRange(@($label, $ui.RunBox))
    $ui.Form.Controls.Add($top); $top.BringToFront(); $ui.List.BringToFront()
    $ui.GoButton = New-Object Windows.Forms.Button -Property @{ Text = 'Go back...'; Width = 110 }
    $ui.KeepBox = New-Object Windows.Forms.CheckBox -Property @{ Text = 'and keep it at that version'; AutoSize = $true; Padding = '0,4,8,0'; Checked = $true }
    $ui.Bar.Controls.AddRange(@($ui.GoButton, $ui.KeepBox))
    $ui
}

# Fills the window with what changed in the run $Entry (Get-AppListRuns), the ones that can go back first.
function Set-UndoView($Ui, $Entry) {
    $changes = @(Get-RunAppChanges $Entry)
    $rows = @($changes | Where-Object { Get-UndoCommand $_ }) + @($changes | Where-Object { -not (Get-UndoCommand $_) })
    $can = @($changes | Where-Object { Get-UndoCommand $_ }).Count
    $Ui.Summary.Text = $(if (-not $changes.Count) { "Nothing changed version in the run on $($Entry.Run)." }
                         else { "$($changes.Count) change(s) in the run on $($Entry.Run); $can can go back to the version from before. Pick one, then Go back: the command runs in a window of its own." }) +
                       "`nKeeping it at that version adds it to KeepPackages, so later runs leave it there."
    $Ui.List.Items.Clear()
    foreach ($c in $rows) {
        $command = Get-UndoCommand $c
        $row = New-Object Windows.Forms.ListViewItem("$($c.List)")
        $row.Tag = $c
        foreach ($v in @($c.Name, $(if ($c.Before) { $c.Before } else { 'new' }), $(if ($c.After) { $c.After } else { 'removed' }), $(if ($command) { $command } else { "(can't go back from here)" }))) { [void]$row.SubItems.Add("$v") }
        if (-not $command) { $row.ForeColor = Get-ThemeColor ([Drawing.Color]::Gray) }
        [void]$Ui.List.Items.Add($row)
    }
}

# Runs a command in a PowerShell window of its own that stays open until Enter is pressed.
function Start-CommandWindow([string]$Command) {
    $script = "Write-Host '> $($Command -replace "'", "''")'; $Command`nWrite-Host ''; Read-Host 'Done. Press Enter to close'"
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($script))
    Start-Process powershell.exe -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $encoded
}

# $PickRun and $PickName (from the report's Go back link) pick a run and an app in it.
function Show-UndoWindow([string]$Root, [string]$PickRun, [string]$PickName) {
    $runs = @(Get-AppListRuns $Run.LogRoot | Where-Object { $_.Before -and $_.After })
    if (-not $runs.Count) { return 'No run has saved its lists of installed apps before and after yet (SaveAppLists in the settings).' }
    $ui = New-UndoForm $runs
    $form = $ui.Form
    $ui.RunBox.add_SelectedIndexChanged({ Set-UndoView $ui $runs[$ui.RunBox.SelectedIndex] })
    $first = if ($PickRun) { [array]::IndexOf(@($runs | ForEach-Object Run), $PickRun) } else { -1 }
    $ui.RunBox.SelectedIndex = [math]::Max(0, $first)
    if ($PickName) {
        foreach ($item in $ui.List.Items) {
            if ("$($item.Tag.Name)" -eq $PickName) { $item.Selected = $true; $item.Focused = $true; $item.EnsureVisible(); $ui.List.Select(); break }
        }
    }
    $ui.GoButton.add_Click({
        $item = @($ui.List.SelectedItems)[0]
        $change = if ($item) { $item.Tag }
        $command = if ($change) { Get-UndoCommand $change }
        if (-not $command) { Show-MenuMessage $form 'Pick a row that has a command to go back first.'; return }
        $keep = $ui.KeepBox.Checked
        $question = "Put $($change.Name) back to $($change.Before)?`n`nThis runs, in a window of its own:`n$command" +
                    $(if ($keep) { "`n`nAnd later runs keep it at that version (KeepPackages)." })
        if ((Show-MenuQuestion $form $question 'YesNo' 'Warning') -ne 'Yes') { return }
        $form.UseWaitCursor = $true; [void](New-SafetyRestorePoint "going back to $($change.Name) $($change.Before)"); $form.UseWaitCursor = $false
        Start-CommandWindow $command
        if ($keep) {
            try { [void](Add-LocalSettingItems $Root 'KeepPackages' @("$($change.Name)")) }
            catch { Show-MenuMessage $form "It's going back, but the settings couldn't be saved: $_" 'Error'; return }
        }
        Show-MenuMessage $form "Going back to $($change.Name) $($change.Before) in its own window.$(if ($keep) { "`n`n$($change.Name) is in KeepPackages now; remove it there (settings, What gets updated) to let it update again." })"
    })
    Set-WindowTheme $form
    try { [void]$form.ShowDialog() } finally { $form.Dispose() }
    $null
}

# ----- Comparing two runs -----

# The compare window: @{ Form; First; Second; CompareButton }, both lists with $Runs (newest first),
# the second run picked in the first and the newest in the second.
function New-CompareForm([string[]]$Runs) {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    $form = New-Object Windows.Forms.Form -Property @{
        Text = 'Update Windows - compare two runs'; Width = 420; Height = 210; StartPosition = 'CenterParent'
        Font = New-Object Drawing.Font('Segoe UI', 9); FormBorderStyle = 'FixedDialog'; MaximizeBox = $false; MinimizeBox = $false
    }
    $grid = New-Object Windows.Forms.TableLayoutPanel -Property @{ Dock = 'Fill'; ColumnCount = 2; Padding = '12,12,12,0' }
    $first = New-Object Windows.Forms.ComboBox -Property @{ DropDownStyle = 'DropDownList'; Width = 200 }
    $second = New-Object Windows.Forms.ComboBox -Property @{ DropDownStyle = 'DropDownList'; Width = 200 }
    foreach ($c in $first, $second) { [void]$c.Items.AddRange([object[]]$Runs) }
    if ($Runs.Count -ge 2) { $first.SelectedIndex = 1; $second.SelectedIndex = 0 }
    $grid.Controls.Add((New-Object Windows.Forms.Label -Property @{ Text = 'Compare the run on'; AutoSize = $true; Padding = '0,6,8,0' }), 0, 0)
    $grid.Controls.Add($first, 1, 0)
    $grid.Controls.Add((New-Object Windows.Forms.Label -Property @{ Text = 'with the run on'; AutoSize = $true; Padding = '0,6,8,0' }), 0, 1)
    $grid.Controls.Add($second, 1, 1)
    $bar = New-Object Windows.Forms.FlowLayoutPanel -Property @{ Dock = 'Bottom'; FlowDirection = 'RightToLeft'; Height = 44; Padding = '8,6,8,6' }
    $close = New-Object Windows.Forms.Button -Property @{ Text = 'Close'; Width = 90; DialogResult = 'Cancel' }
    $compare = New-Object Windows.Forms.Button -Property @{ Text = 'Compare'; Width = 100 }
    $bar.Controls.AddRange(@($close, $compare))
    $form.Controls.Add($grid); $form.Controls.Add($bar)
    $form.CancelButton = $close; $form.AcceptButton = $compare
    @{ Form = $form; First = $first; Second = $second; CompareButton = $compare }
}

function Show-CompareRuns {
    $runs = @(Get-RunHistory | ForEach-Object Run | Sort-Object -Unique -Descending)
    if ($runs.Count -lt 2) { return 'There need to be two runs to compare.' }
    $ui = New-CompareForm $runs
    $form = $ui.Form
    $ui.CompareButton.add_Click({
        $a = "$($ui.First.SelectedItem)"; $b = "$($ui.Second.SelectedItem)"
        if ($a -eq $b) { Show-MenuMessage $form 'Pick two different runs.'; return }
        try { Start-Process (Write-RunComparePage $a $b) }
        catch { Show-MenuMessage $form "Couldn't compare them: $_" 'Error' }
    })
    Set-WindowTheme $form
    try { [void]$form.ShowDialog() } finally { $form.Dispose() }
    $null
}

# ----- What starts with Windows -----

# The startup apps window: @{ Form; Summary; List; ApplyButton } - each item ticked when it's on;
# the item's Tag is the app (from Get-StartupApps).
function New-StartupAppsForm($Apps) {
    $ui = New-ListWindow 'what starts with Windows' 820 520 -CheckBoxes
    foreach ($c in @(@('Name', 220), @('Where', 170), @('Command', 400))) { [void]$ui.List.Columns.Add($c[0], $c[1]) }
    $ui.ApplyButton = New-Object Windows.Forms.Button -Property @{ Text = 'Apply'; Width = 100 }
    $ui.Bar.Controls.Add($ui.ApplyButton)
    Set-StartupAppsView $ui $Apps
    $ui
}

function Set-StartupAppsView($Ui, $Apps) {
    $apps = @($Apps | Sort-Object { -not $_.Enabled }, { $_.Where }, { $_.Name })
    $on = @($apps | Where-Object Enabled).Count
    $Ui.Summary.Text = "$on of $($apps.Count) start with Windows. Untick what doesn't need to (it stays installed and still works when you open it), then Apply.`n" +
                       'The same switch as in Task Manager > Startup apps; scheduled tasks are switched on or off themselves.'
    $Ui.List.Items.Clear()
    foreach ($a in $apps) {
        $row = New-Object Windows.Forms.ListViewItem("$($a.Name)")
        $row.Tag = $a; $row.Checked = [bool]$a.Enabled
        [void]$row.SubItems.Add("$($a.Where)"); [void]$row.SubItems.Add("$($a.Command)")
        [void]$Ui.List.Items.Add($row)
    }
}

# The items whose tick differs from whether they're on: @{ App; Enabled (what it should become) }.
function Get-StartupChanges($Items) {
    @(foreach ($i in @($Items)) { if ([bool]$i.Checked -ne [bool]$i.Tag.Enabled) { @{ App = $i.Tag; Enabled = [bool]$i.Checked } } })
}

function Show-StartupApps {
    $ui = New-StartupAppsForm @(Get-StartupApps)
    $form = $ui.Form
    $ui.ApplyButton.add_Click({
        $changes = @(Get-StartupChanges $ui.List.Items)
        if (-not $changes.Count) { Show-MenuMessage $form 'Nothing changed.'; return }
        $failed = @()
        foreach ($c in $changes) {
            try { Set-StartupAppEnabled $c.App $c.Enabled } catch { $failed += "$($c.App.Name): $_" }
        }
        Set-StartupAppsView $ui @(Get-StartupApps)
        $done = $changes.Count - $failed.Count
        Show-MenuMessage $form ("Switched $done item(s) $(if ($done) { 'from the next sign-in' })." + $(if ($failed.Count) { "`n`nCouldn't switch:`n$($failed -join "`n")" }))
    })
    Set-WindowTheme $form
    try { [void]$form.ShowDialog() } finally { $form.Dispose() }
    $null
}

# ----- Reinstalling apps from a run's lists -----

# The reinstall window: @{ Form; Summary; RunBox; SameBox; Sources (CheckedListBox); Preview; InstallButton }.
function New-ReinstallForm($Runs) {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    $form = New-Object Windows.Forms.Form -Property @{
        Text = "Update Windows - install apps from a run's lists"; Width = 820; Height = 560; StartPosition = 'CenterParent'
        Font = New-Object Drawing.Font('Segoe UI', 9); MinimumSize = New-Object Drawing.Size(600, 400)
    }
    $summary = New-Object Windows.Forms.Label -Property @{ Dock = 'Top'; AutoSize = $false; Height = 58; Padding = '12,10,12,4'
        Text = "Installs what was installed at a run: on a new PC (copy this folder there first), or to get back what went missing. Tick the lists to install from; the commands run in a window of their own." }
    $top = New-Object Windows.Forms.FlowLayoutPanel -Property @{ Dock = 'Top'; Height = 34; Padding = '10,4,10,0' }
    $runBox = New-Object Windows.Forms.ComboBox -Property @{ DropDownStyle = 'DropDownList'; Width = 160 }
    foreach ($r in @($Runs)) { [void]$runBox.Items.Add($r.Run) }
    $same = New-Object Windows.Forms.CheckBox -Property @{ Text = 'the same versions as then (otherwise the newest)'; AutoSize = $true; Padding = '12,4,0,0' }
    $top.Controls.AddRange(@((New-Object Windows.Forms.Label -Property @{ Text = 'Run:'; AutoSize = $true; Padding = '0,6,0,0' }), $runBox, $same))
    $split = New-Object Windows.Forms.SplitContainer -Property @{ Dock = 'Fill'; FixedPanel = 'Panel1' }
    $form.add_Load({ $split.SplitterDistance = 260 }.GetNewClosure())
    $sources = New-Object Windows.Forms.CheckedListBox -Property @{ Dock = 'Fill'; CheckOnClick = $true }
    $preview = New-Object Windows.Forms.TextBox -Property @{ Dock = 'Fill'; Multiline = $true; ReadOnly = $true; ScrollBars = 'Both'; WordWrap = $false; Font = New-Object Drawing.Font('Consolas', 9) }
    $split.Panel1.Controls.Add($sources); $split.Panel2.Controls.Add($preview)
    $bar = New-Object Windows.Forms.FlowLayoutPanel -Property @{ Dock = 'Bottom'; FlowDirection = 'RightToLeft'; Height = 44; Padding = '8,6,8,6' }
    $close = New-Object Windows.Forms.Button -Property @{ Text = 'Close'; Width = 90; DialogResult = 'Cancel' }
    $install = New-Object Windows.Forms.Button -Property @{ Text = 'Install ticked...'; Width = 130 }
    $bar.Controls.AddRange(@($close, $install))
    $form.Controls.Add($split); $form.Controls.Add($top); $form.Controls.Add($summary); $form.Controls.Add($bar)
    $form.CancelButton = $close
    @{ Form = $form; Summary = $summary; RunBox = $runBox; SameBox = $same; Sources = $sources; Preview = $preview; InstallButton = $install; Commands = @() }
}

# Fills the lists to tick from the run $Entry (Get-AppListRuns: its after lists, or else its before
# ones), all ticked, and the commands they'd run.
function Set-ReinstallView($Ui, $Entry) {
    $dir = if ($Entry.After) { $Entry.After } else { $Entry.Before }
    $Ui.Commands = @(Get-ReinstallCommands $dir $Ui.SameBox.Checked)
    $Ui.Sources.Items.Clear()
    foreach ($c in $Ui.Commands) { [void]$Ui.Sources.Items.Add("$($c.Source) ($($c.Count))", $true) }
    Update-ReinstallPreview $Ui
}

# The commands of the ticked lists, as one script.
function Get-ReinstallScript($Ui) {
    @(for ($i = 0; $i -lt $Ui.Commands.Count; $i++) { if ($Ui.Sources.GetItemChecked($i)) { "# $($Ui.Commands[$i].Source)"; $Ui.Commands[$i].Command -replace "`r?`n", "`r`n" } }) -join "`r`n"
}

function Update-ReinstallPreview($Ui) { $Ui.Preview.Text = Get-ReinstallScript $Ui }

function Show-ReinstallWindow {
    $runs = @(Get-AppListRuns $Run.LogRoot | Where-Object { $_.Before -or $_.After })
    if (-not $runs.Count) { return 'No run has saved its lists of installed apps yet (SaveAppLists in the settings).' }
    $ui = New-ReinstallForm $runs
    $form = $ui.Form
    $ui.RunBox.add_SelectedIndexChanged({ Set-ReinstallView $ui $runs[$ui.RunBox.SelectedIndex] })
    $ui.SameBox.add_CheckedChanged({ if ($ui.RunBox.SelectedIndex -ge 0) { Set-ReinstallView $ui $runs[$ui.RunBox.SelectedIndex] } })
    # The tick changes after this event: look again once it has.
    $ui.Sources.add_ItemCheck({ $form.BeginInvoke([Action]{ Update-ReinstallPreview $ui }) | Out-Null })
    $ui.RunBox.SelectedIndex = 0
    $ui.InstallButton.add_Click({
        $script = Get-ReinstallScript $ui
        if (-not $script.Trim()) { Show-MenuMessage $form 'Tick the lists to install from first.'; return }
        if ((Show-MenuQuestion $form "Install everything in the ticked lists?`n`nIt runs in a window of its own and can take a while; what's installed already is skipped or updated." 'YesNo' 'Question') -ne 'Yes') { return }
        Start-CommandWindow ($script -replace "`r`n", "`n")
    })
    Set-WindowTheme $form
    try { [void]$form.ShowDialog() } finally { $form.Dispose() }
    $null
}

# ----- Step logs -----

# The log window: @{ Form; Steps (ListBox); Files (ComboBox); Filter; Text; Count }.
function New-LogForm($Logs) {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    $form = New-Object Windows.Forms.Form -Property @{
        Text = 'Update Windows - step logs'; Width = 1000; Height = 640; StartPosition = 'CenterParent'
        Font = New-Object Drawing.Font('Segoe UI', 9); MinimumSize = New-Object Drawing.Size(700, 400)
    }
    $split = New-Object Windows.Forms.SplitContainer -Property @{ Dock = 'Fill'; FixedPanel = 'Panel1' }
    $form.add_Load({ $split.SplitterDistance = 220 }.GetNewClosure())
    $steps = New-Object Windows.Forms.ListBox -Property @{ Dock = 'Fill'; IntegralHeight = $false }
    foreach ($l in @($Logs)) { [void]$steps.Items.Add($l.Step) }
    $split.Panel1.Controls.Add($steps)
    $top = New-Object Windows.Forms.FlowLayoutPanel -Property @{ Dock = 'Top'; Height = 34; Padding = '6,4,6,0' }
    $files = New-Object Windows.Forms.ComboBox -Property @{ DropDownStyle = 'DropDownList'; Width = 160 }
    $filter = New-Object Windows.Forms.TextBox -Property @{ Width = 240 }
    $count = New-Object Windows.Forms.Label -Property @{ AutoSize = $true; Padding = '8,6,0,0'; ForeColor = [Drawing.Color]::DimGray }
    $top.Controls.AddRange(@((New-Object Windows.Forms.Label -Property @{ Text = 'Day:'; AutoSize = $true; Padding = '0,6,0,0' }), $files,
                             (New-Object Windows.Forms.Label -Property @{ Text = 'Only lines with:'; AutoSize = $true; Padding = '12,6,0,0' }), $filter, $count))
    $text = New-Object Windows.Forms.TextBox -Property @{ Dock = 'Fill'; Multiline = $true; ReadOnly = $true; ScrollBars = 'Both'; WordWrap = $false; Font = New-Object Drawing.Font('Consolas', 9) }
    $split.Panel2.Controls.Add($text); $split.Panel2.Controls.Add($top)
    $close = New-Object Windows.Forms.Button -Property @{ Text = 'Close'; DialogResult = 'Cancel' }
    $form.Controls.Add($split); $form.CancelButton = $close
    @{ Form = $form; Steps = $steps; Files = $files; Filter = $filter; Text = $text; Count = $count; Logs = @($Logs) }
}

# Lists the days of the step picked; then shows the log of the day picked, filtered.
function Set-LogFiles($Ui) {
    $Ui.Files.Items.Clear()
    $log = $Ui.Logs[$Ui.Steps.SelectedIndex]
    foreach ($f in $log.Files) { [void]$Ui.Files.Items.Add([IO.Path]::GetFileNameWithoutExtension($f)) }
    if ($Ui.Files.Items.Count) { $Ui.Files.SelectedIndex = 0 }
}

function Set-LogText($Ui) {
    if ($Ui.Steps.SelectedIndex -lt 0 -or $Ui.Files.SelectedIndex -lt 0) { $Ui.Text.Text = ''; return }
    $path = $Ui.Logs[$Ui.Steps.SelectedIndex].Files[$Ui.Files.SelectedIndex]
    $all = @(Get-Content -LiteralPath $path -ErrorAction SilentlyContinue)
    $shown = @(Select-LogLines $all $Ui.Filter.Text)
    $Ui.Text.Text = $shown -join "`r`n"
    $Ui.Count.Text = if ($Ui.Filter.Text.Trim()) { "$($shown.Count) of $($all.Count) lines" } else { "$($all.Count) lines" }
}

function Show-LogWindow {
    $logs = @(Get-StepLogs $Run.LogRoot)
    if (-not $logs.Count) { return 'No logs yet.' }
    $ui = New-LogForm $logs
    $ui.Steps.add_SelectedIndexChanged({ Set-LogFiles $ui; Set-LogText $ui })
    $ui.Files.add_SelectedIndexChanged({ Set-LogText $ui })
    $ui.Filter.add_TextChanged({ Set-LogText $ui })
    $ui.Steps.SelectedIndex = 0
    Set-WindowTheme $ui.Form
    try { [void]$ui.Form.ShowDialog() } finally { $ui.Form.Dispose() }
    $null
}

# ----- Old driver versions -----

# The old drivers window: @{ Form; Summary; List; RemoveButton }; each item's Tag is the driver.
function New-OldDriversForm($Drivers) {
    $ui = New-ListWindow 'old driver versions' 820 460 -CheckBoxes
    foreach ($c in @(@('Driver', 230), @('Version', 130), @('Date', 90), @('Class', 120), @('Size', 80, 'Right'), @('Maker', 150))) {
        if ($c.Count -gt 2) { [void]$ui.List.Columns.Add($c[0], $c[1], $c[2]) } else { [void]$ui.List.Columns.Add($c[0], $c[1]) }
    }
    $ui.RemoveButton = New-Object Windows.Forms.Button -Property @{ Text = 'Remove ticked...'; Width = 130 }
    $ui.Bar.Controls.Add($ui.RemoveButton)
    Set-OldDriversView $ui $Drivers
    $ui
}

function Set-OldDriversView($Ui, $Drivers) {
    $d = @($Drivers)
    $Ui.Summary.Text = $(if ($d.Count) { "$($d.Count) old version(s) of drivers that have a newer one installed, $(Format-Size ($d | Measure-Object Bytes -Sum).Sum) in Windows' driver store. All ticked: Remove takes them out of the store." }
                         else { 'No old driver versions in the driver store.' }) +
                       "`nWindows refuses to remove one a device still uses. The driver backups (update-logs) aren't affected."
    $Ui.List.Items.Clear()
    foreach ($x in $d) {
        $row = New-Object Windows.Forms.ListViewItem("$($x.Name)")
        $row.Tag = $x; $row.Checked = $true
        foreach ($v in @($x.Version, $(if ($x.Date) { ([datetime]$x.Date).ToString('yyyy-MM-dd') }), $x.Class, (Format-Size $x.Bytes), $x.Provider)) { [void]$row.SubItems.Add("$v") }
        [void]$Ui.List.Items.Add($row)
    }
}

function Show-OldDrivers {
    Add-Type -AssemblyName System.Windows.Forms
    [Windows.Forms.Cursor]::Current = [Windows.Forms.Cursors]::WaitCursor
    try { $old = @(Select-OldDrivers @(Get-WindowsDriver -Online -ErrorAction Stop)) }
    catch { return "Couldn't read the driver store: $_" }
    finally { [Windows.Forms.Cursor]::Current = [Windows.Forms.Cursors]::Default }
    $box = @{ Drivers = $old }
    $ui = New-OldDriversForm $old
    $form = $ui.Form
    $ui.RemoveButton.add_Click({
        $picked = @($ui.List.CheckedItems | ForEach-Object Tag)
        if (-not $picked.Count) { Show-MenuMessage $form 'Tick the drivers to remove first.'; return }
        $size = Format-Size ($picked | Measure-Object Bytes -Sum).Sum
        if ((Show-MenuQuestion $form "Remove $($picked.Count) old driver version(s) ($size) from Windows' driver store?`n`nThis can't be undone from here, but the two newest versions of each stay installed (to roll back to)." 'YesNo' 'Warning') -ne 'Yes') { return }
        $form.UseWaitCursor = $true
        [void](New-SafetyRestorePoint 'removing old driver versions')
        $removed = @(); $kept = @()
        foreach ($d in $picked) {
            [Windows.Forms.Application]::DoEvents()
            $why = Remove-DriverPackage $d.Published
            if ($why) { $kept += "$($d.Name) $($d.Version): $why" } else { $removed += $d }
        }
        $form.UseWaitCursor = $false
        $box.Drivers = @($box.Drivers | Where-Object { $removed -notcontains $_ })
        Set-OldDriversView $ui $box.Drivers
        Show-MenuMessage $form ("Removed $($removed.Count), freeing $(Format-Size ($removed | Measure-Object Bytes -Sum).Sum)." + $(if ($kept.Count) { "`n`nKept (still in use, or refused):`n$($kept -join "`n")" }))
    })
    Set-WindowTheme $form
    try { [void]$form.ShowDialog() } finally { $form.Dispose() }
    $null
}

# ----- Biggest files -----

# The biggest files window: @{ Form; Summary; List; DriveBox; SkipBox; ScanButton; OpenButton }; each
# item's Tag is the file's path.
function New-BiggestFilesForm([string[]]$Drives) {
    $ui = New-ListWindow 'biggest files' 900 560
    foreach ($c in @(@('Size', 80, 'Right'), @('Changed', 90, 'Left'), @('File', 680, 'Left'))) { [void]$ui.List.Columns.Add($c[0], $c[1], $c[2]) }
    $ui.List.MultiSelect = $false
    $ui.DriveBox = New-Object Windows.Forms.ComboBox -Property @{ DropDownStyle = 'DropDownList'; Width = 60 }
    foreach ($d in @($Drives)) { [void]$ui.DriveBox.Items.Add($d) }
    if ($ui.DriveBox.Items.Count) { $ui.DriveBox.SelectedIndex = 0 }
    $ui.SkipBox = New-Object Windows.Forms.CheckBox -Property @{ Text = 'leave out programs and games'; AutoSize = $true; Padding = '6,6,0,0' }
    $ui.ScanButton = New-Object Windows.Forms.Button -Property @{ Text = 'Look'; Width = 80 }
    $ui.OpenButton = New-Object Windows.Forms.Button -Property @{ Text = 'Open its folder'; Width = 120; Enabled = $false }
    $ui.Bar.Controls.AddRange(@($ui.OpenButton, $ui.ScanButton, $ui.SkipBox, $ui.DriveBox))
    $ui.Summary.Text = "Pick a drive and press Look to list its 200 biggest files (50 MB or more). It can take a minute.`nDouble-click a file, or pick one and press Open its folder, to see it in File Explorer."
    $ui
}

function Set-BiggestFilesView($Ui, $Files, [string]$Drive) {
    $f = @($Files)
    $Ui.Summary.Text = if ($f.Count) { "The $($f.Count) biggest files on $Drive (50 MB or more), $(Format-Size ($f | Measure-Object Bytes -Sum).Sum) in all.`nDouble-click one, or pick it and press Open its folder, to see it in File Explorer." }
                       else { "No files of 50 MB or more on $Drive." }
    $Ui.List.BeginUpdate()
    $Ui.List.Items.Clear()
    foreach ($x in $f) {
        $row = New-Object Windows.Forms.ListViewItem((Format-Size $x.Bytes))
        $row.Tag = $x.Path
        [void]$row.SubItems.Add($(if ($x.Modified) { ([datetime]$x.Modified).ToString('yyyy-MM-dd') }))
        [void]$row.SubItems.Add("$($x.Path)")
        [void]$Ui.List.Items.Add($row)
    }
    $Ui.List.EndUpdate()
    $Ui.OpenButton.Enabled = $false
}

# Shows a file in File Explorer, picked.
function Show-FileInExplorer([string]$Path) { Start-Process explorer.exe -ArgumentList "/select,`"$Path`"" }

function Show-BiggestFiles {
    $drives = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | Where-Object { $_.Size -gt 0 } | Sort-Object { $_.DeviceID -ne $env:SystemDrive }, DeviceID | ForEach-Object DeviceID)
    $ui = New-BiggestFilesForm $drives
    $form = $ui.Form
    $ui.ScanButton.add_Click({
        $drive = "$($ui.DriveBox.SelectedItem)"
        $form.UseWaitCursor = $true; $ui.ScanButton.Enabled = $false
        $ui.Summary.Text = "Looking at $drive ..."
        [Windows.Forms.Application]::DoEvents()
        try { Set-BiggestFilesView $ui @(Get-BiggestFiles "$drive\" -SkipApps:$ui.SkipBox.Checked) $drive }
        finally { $form.UseWaitCursor = $false; $ui.ScanButton.Enabled = $true }
    })
    $ui.List.add_SelectedIndexChanged({ $ui.OpenButton.Enabled = $ui.List.SelectedItems.Count -gt 0 })
    $open = { if ($ui.List.SelectedItems.Count) { Show-FileInExplorer $ui.List.SelectedItems[0].Tag } }
    $ui.OpenButton.add_Click($open)
    $ui.List.add_DoubleClick($open)
    Set-WindowTheme $form
    try { [void]$form.ShowDialog() } finally { $form.Dispose() }
    $null
}

# ----- Duplicate files -----

# The duplicates window: @{ Form; Summary; List; RemoveButton }; one list group per file, each copy
# an item (Tag: its path), none ticked.
function New-DuplicatesForm($State) {
    $ui = New-ListWindow 'duplicate files' 900 560 -CheckBoxes
    [void]$ui.List.Columns.Add('Copy', 760)
    [void]$ui.List.Columns.Add('Size', 80, 'Right')
    $ui.RemoveButton = New-Object Windows.Forms.Button -Property @{ Text = 'To the Recycle Bin...'; Width = 140 }
    $ui.Bar.Controls.Add($ui.RemoveButton)
    Set-DuplicatesView $ui $State
    $ui
}

function Set-DuplicatesView($Ui, $State) {
    $groups = @($State.Groups)
    $when = if ($State.Run) { ([datetime]$State.Run).ToString('yyyy-MM-dd HH:mm') }
    $Ui.Summary.Text = if ($groups.Count) {
        "$($groups.Count) file(s) stored more than once, $(Format-Size ($groups | Measure-Object Wasted -Sum).Sum) in extra copies (found by the run on $when). Tick the copies you don't need - at least one of each stays - then send them to the Recycle Bin.`nProgram and game folders are left out of the search."
    } else { 'No duplicate files left from the last search.' }
    $Ui.List.BeginUpdate()
    $Ui.List.Items.Clear(); $Ui.List.Groups.Clear()
    # Each file's copies together, shaded in turn (and in a group where Windows draws them).
    $shade = $false
    foreach ($g in $groups) {
        $lg = New-Object Windows.Forms.ListViewGroup("$($g.Count) copies of $(Split-Path @($g.Paths)[0] -Leaf), $(Format-Size $g.Bytes) each")
        [void]$Ui.List.Groups.Add($lg)
        foreach ($p in @($g.Paths)) {
            $row = New-Object Windows.Forms.ListViewItem("$p", $lg)
            $row.Tag = "$p"
            [void]$row.SubItems.Add((Format-Size $g.Bytes))
            if ($shade) { $row.BackColor = Get-ThemeColor ([Drawing.Color]::FromArgb(236, 242, 250)) }
            [void]$Ui.List.Items.Add($row)
        }
        $shade = -not $shade
    }
    $Ui.List.EndUpdate()
}

function Show-DuplicateFiles {
    $state = Get-StepState 'duplicate-files'
    if (-not $state) { return "No search for duplicate files yet: the Duplicate files step runs every DuplicateFilesEveryDays days." }
    $box = @{ State = [pscustomobject]@{ Run = $state.Run; Groups = @($state.Groups) } }
    $ui = New-DuplicatesForm $box.State
    $form = $ui.Form
    $ui.RemoveButton.add_Click({
        $ticked = @($ui.List.CheckedItems | ForEach-Object Tag)
        if (-not $ticked.Count) { Show-MenuMessage $form 'Tick the copies to remove first.'; return }
        $all = @(Select-FullyTickedGroups $box.State.Groups $ticked)
        if ($all.Count) { Show-MenuMessage $form "Leave at least one copy of each file unticked:`n$($all -join "`n")"; return }
        if ((Show-MenuQuestion $form "Send $($ticked.Count) copie(s) to the Recycle Bin?`n`nYou can get them back from there until it's emptied." 'YesNo' 'Question') -ne 'Yes') { return }
        $gone = @(); $failed = @()
        foreach ($p in $ticked) { try { Remove-FileToRecycleBin $p; $gone += $p } catch { $failed += "${p}: $($_.Exception.Message)" } }
        $box.State.Groups = @(Remove-PathsFromGroups $box.State.Groups $gone)
        Save-StepState 'duplicate-files' $box.State
        Set-DuplicatesView $ui $box.State
        Show-MenuMessage $form ("Sent $($gone.Count) to the Recycle Bin." + $(if ($failed.Count) { "`n`nCouldn't move:`n$($failed -join "`n")" }))
    })
    Set-WindowTheme $form
    try { [void]$form.ShowDialog() } finally { $form.Dispose() }
    $null
}

# ----- Opening a menu window by itself (from the tray icon) -----

# Opens the window of the menu entry whose Action is $Action, without the menu; a message it
# returns is shown in a box.
function Show-MenuWindow([string]$Root, [string]$Action) {
    Add-Type -AssemblyName System.Windows.Forms
    [Windows.Forms.Application]::EnableVisualStyles()
    $item = Get-MenuItems $false | Where-Object { $_.Action -eq $Action } | Select-Object -First 1
    $msg = if ($item) { Invoke-MenuItem $item $Root @() } else { "No menu entry '$Action'." }
    if ($msg) { [void](Show-Message @("$msg", 'Update Windows')) }
}

# ----- Dashboard (the PC's state at a glance) -----

# What the dashboard shows: Health (the saved score, or $null), Fresh (a score worked out now from
# the history and today's free space), LastRun ('yyyy-MM-dd HH:mm' or $null), LastResult ("all
# OK", "2 with warnings", ...), Problems (@{ Step; Status; Note } of steps whose last result wasn't OK),
# Drives (Get-DiskSpace).
function Get-DashboardData([string]$LogRoot, $History, $Drives, [hashtable]$Settings) {
    $rows = @($History)
    $last = if ($rows.Count) { ($rows | Sort-Object Run | Select-Object -Last 1).Run }
    $mine = @($rows | Where-Object { $_.Run -eq $last })
    $failed = @($mine | Where-Object { "$($_.Status)" -like 'FAILED*' }).Count
    $warned = @($mine | Where-Object { "$($_.Status)" -like '*warnings*' }).Count
    $latest = Get-LatestStatuses $rows
    @{
        Health     = Get-SavedHealthScore $LogRoot
        Fresh      = Get-HealthScore $latest @($Drives) $Settings
        LastRun    = $last
        LastResult = if (-not $last) { 'no runs yet' } elseif ($failed) { "$failed failed$(if ($warned) { ", $warned with warnings" })" } elseif ($warned) { "$warned with warnings" } else { 'all OK' }
        Problems   = @($latest.Keys | Sort-Object | Where-Object { $latest[$_] -ne 'OK' } | ForEach-Object {
                         $step = $_
                         $note = @($rows | Where-Object { $_.Step -eq $step } | Sort-Object Run | Select-Object -Last 1)[0].Note
                         [pscustomobject]@{ Step = $step; Status = $latest[$step]; Note = "$note" } })
        Drives     = @($Drives)
    }
}

# The menu entries the dashboard has buttons for (keys of Get-MenuItems), in order.
function Get-DashboardButtons {
    @(
        @{ Key = 'update'; Text = 'Update now' }
        @{ Key = 'check'; Text = 'Check for updates' }
        @{ Key = 'cleanup'; Text = 'Clean up now' }
        @{ Key = 'report'; Text = 'Last report' }
        @{ Key = 'history'; Text = 'History' }
        @{ Key = 'biggest'; Text = 'Biggest files' }
        @{ Key = 'duplicates'; Text = 'Duplicates' }
        @{ Key = 'unused'; Text = 'Unused apps' }
        @{ Key = 'settings'; Text = 'Settings' }
    ) | ForEach-Object { [pscustomobject]$_ }
}

# The dashboard window: @{ Form; Summary; List; Bar; Score (the big number); Buttons (Key -> button) }.
function New-DashboardForm($Data) {
    $ui = New-ListWindow 'dashboard' 760 600
    $ui.Bar.Height = 84; $ui.Bar.FlowDirection = 'LeftToRight'
    $ui.Summary.Height = 96; $ui.Summary.Padding = '120,14,12,4'
    $ui.Score = New-Object Windows.Forms.Label -Property @{ AutoSize = $false; Width = 104; Height = 70; Location = New-Object Drawing.Point(10, 12); TextAlign = 'MiddleCenter'
                                                           Font = New-Object Drawing.Font('Segoe UI', 26, [Drawing.FontStyle]::Bold) }
    $ui.Summary.Controls.Add($ui.Score)
    foreach ($c in @(@('What', 200), @('How it is', 520))) { [void]$ui.List.Columns.Add($c[0], $c[1]) }
    $ui.Buttons = @{}
    $close = $ui.Bar.Controls[0]; $ui.Bar.Controls.Remove($close); $close.Width = 136; $close.Height = 28
    foreach ($b in Get-DashboardButtons) {
        $btn = New-Object Windows.Forms.Button -Property @{ Text = $b.Text; Width = 136; Height = 28; Tag = $b.Key }
        $ui.Buttons[$b.Key] = $btn
        $ui.Bar.Controls.Add($btn)
    }
    $ui.Bar.Controls.Add($close)
    Set-DashboardView $ui $Data
    $ui
}

function Set-DashboardView($Ui, $Data) {
    $h = if ($Data.Health) { $Data.Health } else { $Data.Fresh }
    $Ui.Score.Text = if ($h) { "$($h.Score)" } else { '?' }
    $Ui.Score.ForeColor = Get-ThemeColor $(if (-not $h) { [Drawing.Color]::Gray } elseif ($h.Score -ge 85) { [Drawing.Color]::FromArgb(26, 127, 55) } elseif ($h.Score -ge 60) { [Drawing.Color]::FromArgb(176, 128, 0) } else { [Drawing.Color]::FromArgb(209, 36, 47) })
    $when = if ($Data.Health -and $Data.Health.When) { " (worked out at the run of $($Data.Health.When))" } elseif ($h) { ' (from the last results and the free space now)' } else { '' }
    $Ui.Summary.Text = "Health $(if ($h) { "$($h.Score) of 100" } else { 'not known yet - it comes with the first run' })$when.`n" +
                       "Last run: $(if ($Data.LastRun) { "$($Data.LastRun), $($Data.LastResult)" } else { 'none yet' }).`n" +
                       "$(if (@($Data.Problems).Count) { "$(@($Data.Problems).Count) check(s) need a look - listed below." } else { 'Nothing needs a look.' })"
    $Ui.List.BeginUpdate()
    $Ui.List.Items.Clear(); $Ui.List.Groups.Clear()
    $add = {
        param([string]$Group, [string]$What, [string]$How)
        $g = @($Ui.List.Groups | Where-Object { $_.Header -eq $Group })[0]
        if (-not $g) { $g = New-Object Windows.Forms.ListViewGroup($Group); [void]$Ui.List.Groups.Add($g) }
        $row = New-Object Windows.Forms.ListViewItem($What, $g)
        [void]$row.SubItems.Add($How)
        [void]$Ui.List.Items.Add($row)
    }
    foreach ($p in @($h.Parts)) { if ($p) { & $add 'Health' $p.Name "$($p.Points) of $($p.Of)$(if ($p.Why) { " - $($p.Why)" })" } }
    foreach ($d in @($Data.Drives)) {
        & $add 'Space' "$($d.Drive) $($d.Label)".Trim() "$($d.FreeGB) GB free of $($d.SizeGB) GB ($([math]::Round(100 * $d.FreeGB / [math]::Max(1, $d.SizeGB)))%)"
    }
    foreach ($p in @($Data.Problems)) { & $add 'Needs a look' $p.Step "$($p.Status)$(if ($p.Note) { " - $($p.Note)" })" }
    $Ui.List.EndUpdate()
}

function Show-Dashboard([string]$Root) {
    $data = { Get-DashboardData $Run.LogRoot (Get-RunHistory) @(try { Get-DiskSpace } catch { }) $Run.Settings }
    $ui = New-DashboardForm (& $data)
    $form = $ui.Form
    $items = @(Get-MenuItems $false)
    foreach ($btn in $ui.Buttons.Values) {
        $btn.add_Click({
            param($s)
            $item = $items | Where-Object { $_.Key -eq $s.Tag } | Select-Object -First 1
            $msg = Invoke-MenuItem $item $Root @() { param($q) (Show-Message @($q, 'Update Windows', 'YesNo', 'Question')) -eq 'Yes' }
            if ($msg) { [void](Show-Message @("$msg", 'Update Windows')) }
        }.GetNewClosure())
    }
    # Up to date while it's open (a run may finish meanwhile).
    $timer = New-Object Windows.Forms.Timer -Property @{ Interval = 60000 }
    $timer.add_Tick({ try { Set-DashboardView $ui (& $data) } catch { Write-WindowError 'Dashboard' $_ } }.GetNewClosure())
    $timer.Start()
    Set-WindowTheme $form
    try { [void]$form.ShowDialog() } finally { $timer.Dispose(); $form.Dispose() }
    $null
}
