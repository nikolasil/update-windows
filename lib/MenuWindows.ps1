# The menu's windows for things a run found: the unused apps (uninstall them, or leave them out of
# the list), going back to an older version of an app the last run updated, and comparing two runs.
# Like the menu, they run as administrator. Each Show-* function returns a message for the menu to
# show when there is nothing to open, or $null.

# Asks a question in a message box over $Owner: 'Yes', 'No' or 'Cancel'.
function Show-MenuQuestion($Owner, [string]$Text, [string]$Buttons = 'YesNo', [string]$Icon = 'Question') {
    "$([Windows.Forms.MessageBox]::Show($Owner, $Text, 'Update Windows', $Buttons, $Icon))"
}

function Show-MenuMessage($Owner, [string]$Text, [string]$Icon = 'Information') {
    [void][Windows.Forms.MessageBox]::Show($Owner, $Text, 'Update Windows', 'OK', $Icon)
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
    $changes = @(Compare-AppLists $Entry.Before $Entry.After)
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
        if (-not $command) { $row.ForeColor = [Drawing.Color]::Gray }
        [void]$Ui.List.Items.Add($row)
    }
}

# Runs a command in a PowerShell window of its own that stays open until Enter is pressed.
function Start-CommandWindow([string]$Command) {
    $script = "Write-Host '> $($Command -replace "'", "''")'; $Command`nWrite-Host ''; Read-Host 'Done. Press Enter to close'"
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($script))
    Start-Process powershell.exe -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $encoded
}

function Show-UndoWindow([string]$Root) {
    $runs = @(Get-AppListRuns $Run.LogRoot | Where-Object { $_.Before -and $_.After })
    if (-not $runs.Count) { return 'No run has saved its lists of installed apps before and after yet (SaveAppLists in the settings).' }
    $ui = New-UndoForm $runs
    $form = $ui.Form
    $ui.RunBox.add_SelectedIndexChanged({ Set-UndoView $ui $runs[$ui.RunBox.SelectedIndex] })
    $ui.RunBox.SelectedIndex = 0
    $ui.GoButton.add_Click({
        $item = @($ui.List.SelectedItems)[0]
        $change = if ($item) { $item.Tag }
        $command = if ($change) { Get-UndoCommand $change }
        if (-not $command) { Show-MenuMessage $form 'Pick a row that has a command to go back first.'; return }
        $keep = $ui.KeepBox.Checked
        $question = "Put $($change.Name) back to $($change.Before)?`n`nThis runs, in a window of its own:`n$command" +
                    $(if ($keep) { "`n`nAnd later runs keep it at that version (KeepPackages)." })
        if ((Show-MenuQuestion $form $question 'YesNo' 'Warning') -ne 'Yes') { return }
        Start-CommandWindow $command
        if ($keep) {
            try { [void](Add-LocalSettingItems $Root 'KeepPackages' @("$($change.Name)")) }
            catch { Show-MenuMessage $form "It's going back, but the settings couldn't be saved: $_" 'Error'; return }
        }
        Show-MenuMessage $form "Going back to $($change.Name) $($change.Before) in its own window.$(if ($keep) { "`n`n$($change.Name) is in KeepPackages now; remove it there (settings, What gets updated) to let it update again." })"
    })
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
    try { [void]$form.ShowDialog() } finally { $form.Dispose() }
    $null
}
