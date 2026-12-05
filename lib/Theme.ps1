# Dark windows when Windows' apps use the dark theme (Settings > Personalization > Colors).
# Set-WindowTheme $form before showing a window: it recolours the window and everything in it
# (and anything added to it later), and gives it a dark title bar.

Add-Type -AssemblyName System.Drawing

# True when Windows' apps use the dark theme.
function Test-DarkMode {
    $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
    $value = (Get-ItemProperty -Path $key -Name AppsUseLightTheme -ErrorAction SilentlyContinue).AppsUseLightTheme
    $value -eq 0
}

# The dark-theme colours.
$script:DarkColors = @{
    Window = [Drawing.Color]::FromArgb(32, 32, 32)      # forms, panels, tabs
    Field  = [Drawing.Color]::FromArgb(43, 43, 43)      # lists, text boxes, grids
    Button = [Drawing.Color]::FromArgb(55, 55, 55)
    Border = [Drawing.Color]::FromArgb(90, 90, 90)
    Text   = [Drawing.Color]::FromArgb(232, 232, 232)
    Select = [Drawing.Color]::FromArgb(0, 84, 153)
}

# The colour to show for one picked for the light theme: on a dark window, dim grey text gets lighter,
# the status colours (green, amber, red, blue) brighter, and light row shading dark. Others stay.
function ConvertTo-ThemeColor([Drawing.Color]$Color, [switch]$Dark) {
    if (-not $Dark) { return $Color }
    if ($Color.IsSystemColor) {
        switch ($Color.Name) {
            { $_ -in 'Control', 'ButtonFace', 'Menu', 'MenuBar' } { return $script:DarkColors.Window }
            { $_ -in 'Window', 'Info' } { return $script:DarkColors.Field }
            { $_ -in 'ControlText', 'WindowText', 'MenuText', 'InfoText' } { return $script:DarkColors.Text }
            { $_ -in 'GrayText' } { return [Drawing.Color]::FromArgb(160, 160, 160) }
            { $_ -in 'Highlight' } { return $script:DarkColors.Select }
        }
        return $Color
    }
    $known = @{
        'ff696969' = @(170, 170, 170)   # DimGray
        'ff808080' = @(150, 150, 150)   # Gray
        'ff1a7f37' = @(87, 200, 110)    # green
        'ff9a6700' = @(230, 180, 60)    # amber
        'ffb08000' = @(230, 180, 60)    # amber
        'ffd1242f' = @(255, 110, 100)   # red
        'ff0969da' = @(100, 170, 255)   # blue
        'ffecf2fa' = @(48, 54, 64)      # light blue row shading
    }
    $c = $known[$Color.ToArgb().ToString('x8')]
    if ($c) { return [Drawing.Color]::FromArgb($c[0], $c[1], $c[2]) }
    $Color
}

# Recolours a control and everything in it for the dark theme.
function Set-ControlTheme([Windows.Forms.Control]$Control) {
    $d = $script:DarkColors
    $field = $Control -is [Windows.Forms.TextBoxBase] -or $Control -is [Windows.Forms.ListView] -or $Control -is [Windows.Forms.ListBox] -or
        $Control -is [Windows.Forms.ComboBox] -or $Control -is [Windows.Forms.TreeView] -or $Control -is [Windows.Forms.NumericUpDown]
    $Control.BackColor = if ($field) { $d.Field } else { ConvertTo-ThemeColor $Control.BackColor -Dark }
    $Control.ForeColor = ConvertTo-ThemeColor $Control.ForeColor -Dark
    if ($Control -is [Windows.Forms.Button]) {
        $Control.FlatStyle = 'Flat'; $Control.BackColor = $d.Button
        $Control.FlatAppearance.BorderColor = $d.Border
    } elseif ($Control -is [Windows.Forms.ComboBox]) {
        $Control.FlatStyle = 'Flat'
    } elseif ($Control -is [Windows.Forms.LinkLabel]) {
        $Control.LinkColor = [Drawing.Color]::FromArgb(100, 170, 255); $Control.ActiveLinkColor = $Control.LinkColor
        $Control.VisitedLinkColor = [Drawing.Color]::FromArgb(180, 150, 255)
    } elseif ($Control -is [Windows.Forms.ListView]) {
        # Light grid lines and headers don't go dark by themselves: no lines, and headers drawn here.
        $Control.GridLines = $false
        if (-not $Control.OwnerDraw) {
            $Control.OwnerDraw = $true
            $Control.add_DrawColumnHeader({
                param($s, $e)
                $e.Graphics.FillRectangle((New-Object Drawing.SolidBrush($script:DarkColors.Button)), $e.Bounds)
                $e.Graphics.DrawLine((New-Object Drawing.Pen($script:DarkColors.Border)), $e.Bounds.Right - 1, $e.Bounds.Top, $e.Bounds.Right - 1, $e.Bounds.Bottom)
                $r = New-Object Drawing.Rectangle(($e.Bounds.X + 4), $e.Bounds.Y, ($e.Bounds.Width - 4), $e.Bounds.Height)
                [Windows.Forms.TextRenderer]::DrawText($e.Graphics, $e.Header.Text, $s.Font, $r, $script:DarkColors.Text, [Windows.Forms.TextFormatFlags]'VerticalCenter, Left, EndEllipsis')
            })
            $Control.add_DrawItem({ $args[1].DrawDefault = $true })
            $Control.add_DrawSubItem({ $args[1].DrawDefault = $true })
        }
        foreach ($item in $Control.Items) {
            $item.BackColor = ConvertTo-ThemeColor $item.BackColor -Dark
            $item.ForeColor = ConvertTo-ThemeColor $item.ForeColor -Dark
        }
    } elseif ($Control -is [Windows.Forms.DataGridView]) {
        $Control.BackgroundColor = $d.Field; $Control.GridColor = $d.Border
        $Control.EnableHeadersVisualStyles = $false
        foreach ($style in $Control.DefaultCellStyle, $Control.ColumnHeadersDefaultCellStyle, $Control.RowHeadersDefaultCellStyle) {
            $style.BackColor = $d.Field; $style.ForeColor = $d.Text
            $style.SelectionBackColor = $d.Select; $style.SelectionForeColor = $d.Text
        }
    }
    # Dark scroll bars once the control exists on screen (and again when the window shows:
    # some controls set their own look when they're made).
    if (Test-NativeThemeable $Control) {
        if ($Control.IsHandleCreated) { Set-NativeDarkTheme $Control }
        elseif ($script:NativeThemed.Add($Control)) {
            $Control.add_HandleCreated({ param($s) Set-NativeDarkTheme $s })
            $Control.add_Disposed({ param($s) [void]$script:NativeThemed.Remove($s) })
        }
    }
    if ($Control -is [Windows.Forms.TabControl]) {
        foreach ($page in $Control.TabPages) { $page.UseVisualStyleBackColor = $false }
        # The tabs themselves, drawn dark (the selected one lighter).
        if ($Control.DrawMode -ne 'OwnerDrawFixed') {
            $Control.DrawMode = 'OwnerDrawFixed'
            $Control.add_DrawItem({
                param($s, $e)
                $selected = $e.Index -eq $s.SelectedIndex
                $back = if ($selected) { $script:DarkColors.Button } else { $script:DarkColors.Window }
                $e.Graphics.FillRectangle((New-Object Drawing.SolidBrush($back)), $e.Bounds)
                [Windows.Forms.TextRenderer]::DrawText($e.Graphics, $s.TabPages[$e.Index].Text, $s.Font, $e.Bounds, $script:DarkColors.Text, [Windows.Forms.TextFormatFlags]'VerticalCenter, HorizontalCenter')
            })
        }
    }
    foreach ($child in $Control.Controls) { Set-ControlTheme $child }
}

function Add-ThemeType {
    if ('UpdateWindows.DarkTheme' -as [type]) { return }
    Add-Type -Namespace UpdateWindows -Name DarkTheme -MemberDefinition @'
[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);
[DllImport("uxtheme.dll", CharSet = CharSet.Unicode)] public static extern int SetWindowTheme(IntPtr hwnd, string app, string idList);
[DllImport("uxtheme.dll", EntryPoint = "#135")] public static extern int SetPreferredAppMode(int mode);
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hwnd, int cmd);
[DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hwnd);
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hwnd);
[DllImport("uxtheme.dll", EntryPoint = "#133")] public static extern bool AllowDarkModeForWindow(IntPtr hwnd, bool allow);
[StructLayout(LayoutKind.Sequential)] public struct GroupMetrics {
    public int Size, Mask, Left, Top, Right, Bottom, ColorLeft, ColorTop, ColorRight, ColorBottom, ColorHeader, ColorFooter;
}
[DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr hwnd, int msg, IntPtr wParam, ref GroupMetrics metrics);
// The colour of a list's group titles (LVM_SETGROUPMETRICS, LVGMF_TEXTCOLOR); colour as 0x00BBGGRR.
public static void SetGroupTitleColor(IntPtr list, int color) {
    var m = new GroupMetrics(); m.Size = Marshal.SizeOf(m); m.Mask = 4; m.ColorHeader = color; m.ColorFooter = color;
    SendMessage(list, 0x109B, IntPtr.Zero, ref m);
}
'@
    # Windows' dark scroll bars and list headers only show in apps that ask for them (no documented
    # way; File Explorer and Notepad use this one). 1 = follow Windows' theme.
    try { [void][UpdateWindows.DarkTheme]::SetPreferredAppMode(1) } catch { }
}

# The controls waiting for their window to get Windows' dark look.
$script:NativeThemed = New-Object 'System.Collections.Generic.HashSet[object]'

# Whether a control has scroll bars to make dark. Not number boxes: they hang the window (they
# keep repainting).
function Test-NativeThemeable([Windows.Forms.Control]$Control) {
    ($Control -is [Windows.Forms.ListView] -or $Control -is [Windows.Forms.TreeView] -or $Control -is [Windows.Forms.TextBoxBase] -or
        $Control -is [Windows.Forms.ListBox] -or $Control -is [Windows.Forms.DataGridView] -or $Control -is [Windows.Forms.ScrollableControl]) -and
        $Control -isnot [Windows.Forms.UpDownBase] -and $Control.Parent -isnot [Windows.Forms.UpDownBase]
}

# Windows' own dark look for a control's scroll bars (and a list's headers and group titles).
function Set-NativeDarkTheme([Windows.Forms.Control]$Control) {
    $look = if ($Control -is [Windows.Forms.ListView]) { 'DarkMode_ItemsView' } else { 'DarkMode_Explorer' }
    try {
        Add-ThemeType
        [void][UpdateWindows.DarkTheme]::AllowDarkModeForWindow($Control.Handle, $true)
        [void][UpdateWindows.DarkTheme]::SetWindowTheme($Control.Handle, $look, $null)
        if ($Control -is [Windows.Forms.ListView]) {
            $t = $script:DarkColors.Text
            [UpdateWindows.DarkTheme]::SetGroupTitleColor($Control.Handle, $t.R + 256 * $t.G + 65536 * $t.B)
        }
    } catch { }
}

# A dark title bar (Windows 10 2004 and later: attribute 20, DWMWA_USE_IMMERSIVE_DARK_MODE).
function Set-DarkTitleBar([IntPtr]$Handle) {
    try { Add-ThemeType; $on = 1; [void][UpdateWindows.DarkTheme]::DwmSetWindowAttribute($Handle, 20, [ref]$on, 4) } catch { }
}

# Whether the windows shown are dark (Set-WindowTheme sets it).
$script:DarkWindows = $false

# A colour picked for the light theme, as the windows show it (ConvertTo-ThemeColor).
function Get-ThemeColor([Drawing.Color]$Color) { ConvertTo-ThemeColor $Color -Dark:$script:DarkWindows }

# A process started hidden (the tray icon starts windows with Start-Process -WindowStyle Hidden, for
# their console) has Windows hide the first window it shows, whatever the window asks for: when it
# runs as administrator already there's no relaunch to clear that, and the window never appeared.
# Shows it, in front, when that happened.
function Show-HiddenWindow([Windows.Forms.Form]$Form) {
    try {
        Add-ThemeType
        if ([UpdateWindows.DarkTheme]::IsWindowVisible($Form.Handle)) { return }
        [void][UpdateWindows.DarkTheme]::ShowWindow($Form.Handle, 1)   # SW_SHOWNORMAL
        [void][UpdateWindows.DarkTheme]::SetForegroundWindow($Form.Handle)
        $Form.Activate()
    } catch { }
}

# Makes a window dark when Windows uses the dark theme (and makes sure it shows: Show-HiddenWindow).
function Set-WindowTheme([Windows.Forms.Form]$Form, [switch]$Dark = (Test-DarkMode)) {
    $Form.add_Shown({ param($form) Show-HiddenWindow $form })
    $script:DarkWindows = [bool]$Dark
    if (-not $Dark) { return }
    Set-ControlTheme $Form
    # Once the window and its controls exist: the title bar, scroll bars and headers.
    $Form.add_Load({
        param($form)
        Set-DarkTitleBar $form.Handle
        Set-ControlTheme $form
    })
    $Form.add_Shown({
        param($form)
        $all = { param($c) foreach ($child in $c.Controls) { if ($child.IsHandleCreated -and (Test-NativeThemeable $child)) { Set-NativeDarkTheme $child }; & $all $child } }
        & $all $form
        $form.Refresh()
    })
    # Rows and controls added later (the dashboard refreshes, lists are filled after showing).
    $theme = { Set-ControlTheme $args[1].Control }  # (Set-ControlTheme covers what's inside it)
    $add = {
        param($c)
        $c.add_ControlAdded($theme)
        foreach ($child in $c.Controls) { & $add $child }
    }
    & $add $Form
}

# ----- Menus and messages -----

function Add-DarkMenuType {
    if ('UpdateWindows.DarkMenuColors' -as [type]) { return }
    Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition @'
using System.Drawing;
using System.Windows.Forms;
namespace UpdateWindows {
    // The colours of a dark right-click menu.
    public class DarkMenuColors : ProfessionalColorTable {
        static readonly Color Back = Color.FromArgb(43, 43, 43), Hover = Color.FromArgb(65, 65, 65), Line = Color.FromArgb(80, 80, 80);
        public override Color ToolStripDropDownBackground { get { return Back; } }
        public override Color ImageMarginGradientBegin { get { return Back; } }
        public override Color ImageMarginGradientMiddle { get { return Back; } }
        public override Color ImageMarginGradientEnd { get { return Back; } }
        public override Color MenuBorder { get { return Line; } }
        public override Color MenuItemBorder { get { return Hover; } }
        public override Color MenuItemSelected { get { return Hover; } }
        public override Color MenuItemSelectedGradientBegin { get { return Hover; } }
        public override Color MenuItemSelectedGradientEnd { get { return Hover; } }
        public override Color MenuItemPressedGradientBegin { get { return Hover; } }
        public override Color MenuItemPressedGradientEnd { get { return Hover; } }
        public override Color SeparatorDark { get { return Line; } }
        public override Color SeparatorLight { get { return Back; } }
    }
}
'@
}

# A right-click menu in Windows' theme (dark or light): call it as the menu opens, so it follows a
# change of theme while the tray icon runs.
function Set-MenuTheme([Windows.Forms.ToolStrip]$Menu, [switch]$Dark = (Test-DarkMode)) {
    if ($Dark) {
        Add-DarkMenuType
        $Menu.Renderer = New-Object Windows.Forms.ToolStripProfessionalRenderer (New-Object UpdateWindows.DarkMenuColors)
    } else {
        $Menu.Renderer = New-Object Windows.Forms.ToolStripProfessionalRenderer
    }
    $text = if ($Dark) { $script:DarkColors.Text } else { [Drawing.SystemColors]::MenuText }
    $set = {
        param($items)
        foreach ($i in $items) {
            $i.ForeColor = $text
            if ($i -is [Windows.Forms.ToolStripMenuItem] -and $i.DropDownItems.Count) {
                $i.DropDown.Renderer = $Menu.Renderer
                & $set $i.DropDownItems
            }
        }
    }
    & $set $Menu.Items
}

# A message, like [Windows.Forms.MessageBox]::Show, but dark when Windows uses the dark theme. Takes
# the same values in one array: @([owner,] text, title, buttons ('OK', 'YesNo', 'YesNoCancel',
# 'OKCancel'), icon ('Information', 'Warning', 'Error', 'Question')). Returns the button pressed
# ([Windows.Forms.DialogResult]).
function Show-Message([object[]]$Parts, [switch]$Dark = (Test-DarkMode)) {
    $p = @($Parts)
    $owner = $null
    # An owner first (or $null for none, from callers that may have one).
    if ($p.Count -ge 2 -and ($null -eq $p[0] -or $p[0] -is [Windows.Forms.IWin32Window])) { $owner = $p[0]; $p = @($p[1..($p.Count - 1)]) }
    $text = "$($p[0])"
    $title = if ($p.Count -gt 1) { "$($p[1])" } else { 'Update Windows' }
    $buttons = if ($p.Count -gt 2) { "$($p[2])" } else { 'OK' }
    $icon = if ($p.Count -gt 3) { "$($p[3])" } else { 'None' }
    if (-not $Dark) {
        if ($owner) { return [Windows.Forms.MessageBox]::Show($owner, $text, $title, $buttons, $icon) }
        return [Windows.Forms.MessageBox]::Show($text, $title, $buttons, $icon)
    }

    $form = New-Object Windows.Forms.Form -Property @{
        Text = $title; FormBorderStyle = 'FixedDialog'; MaximizeBox = $false; MinimizeBox = $false; ShowInTaskbar = (-not $owner)
        StartPosition = $(if ($owner) { 'CenterParent' } else { 'CenterScreen' }); AutoSize = $true; AutoSizeMode = 'GrowAndShrink'
        Font = New-Object Drawing.Font('Segoe UI', 9); Padding = '12,12,12,8'
    }
    $layout = New-Object Windows.Forms.TableLayoutPanel -Property @{ AutoSize = $true; ColumnCount = 2; RowCount = 2; Dock = 'Fill' }
    $sysIcon = switch ($icon) {
        { $_ -in 'Information', 'Asterisk' } { [Drawing.SystemIcons]::Information }
        { $_ -in 'Warning', 'Exclamation' } { [Drawing.SystemIcons]::Warning }
        { $_ -in 'Error', 'Hand', 'Stop' } { [Drawing.SystemIcons]::Error }
        'Question' { [Drawing.SystemIcons]::Question }
    }
    if ($sysIcon) {
        $layout.Controls.Add((New-Object Windows.Forms.PictureBox -Property @{ Image = $sysIcon.ToBitmap(); SizeMode = 'AutoSize'; Margin = '0,0,12,0' }), 0, 0)
    }
    $label = New-Object Windows.Forms.Label -Property @{ Text = $text; AutoSize = $true; MaximumSize = New-Object Drawing.Size(480, 0); Margin = '0,2,0,12' }
    $layout.Controls.Add($label, 1, 0)
    $bar = New-Object Windows.Forms.FlowLayoutPanel -Property @{ FlowDirection = 'RightToLeft'; AutoSize = $true; Dock = 'Fill'; Margin = '0,0,0,0' }
    $names = switch ($buttons) { 'YesNo' { 'Yes', 'No' } 'YesNoCancel' { 'Yes', 'No', 'Cancel' } 'OKCancel' { 'OK', 'Cancel' } default { , 'OK' } }
    $made = @(foreach ($n in $names) { New-Object Windows.Forms.Button -Property @{ Text = $n; DialogResult = $n; Width = 80 } })
    for ($i = $made.Count - 1; $i -ge 0; $i--) { $bar.Controls.Add($made[$i]) }
    $layout.Controls.Add($bar, 0, 1)
    $layout.SetColumnSpan($bar, 2)
    $form.Controls.Add($layout)
    $form.AcceptButton = $made[0]
    $form.CancelButton = $made[-1]
    Set-WindowTheme $form -Dark
    try { if ($owner) { $form.ShowDialog($owner) } else { $form.ShowDialog() } } finally { $form.Dispose() }
}
