# Whether Windows' apps use the dark theme (Settings > Personalization > Colors), the Windows functions
# the windows' look needs (lib\Ui.ps1), and the tray menu's colours.

Add-Type -AssemblyName System.Drawing

# True when Windows' apps use the dark theme.
function Test-DarkMode {
    $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
    $value = (Get-ItemProperty -Path $key -Name AppsUseLightTheme -ErrorAction SilentlyContinue).AppsUseLightTheme
    $value -eq 0
}

function Add-ThemeType {
    if ('UpdateWindows.DarkTheme' -as [type]) { return }
    Add-Type -Namespace UpdateWindows -Name DarkTheme -MemberDefinition @'
[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);
[DllImport("uxtheme.dll", EntryPoint = "#135")] public static extern int SetPreferredAppMode(int mode);
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hwnd, int cmd);
[DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hwnd);
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hwnd);
'@
    # Windows' dark scroll bars and list headers only show in apps that ask for them (no documented
    # way; File Explorer and Notepad use this one). 1 = follow Windows' theme.
    try { [void][UpdateWindows.DarkTheme]::SetPreferredAppMode(1) } catch { }
}

# ----- Menus (the tray icon's) -----

function Add-DarkMenuType {
    if ('UpdateWindows.DarkMenuColors' -as [type]) { return }
    Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition @'
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;
namespace UpdateWindows {
    // The colours of a right-click menu: its background, the row under the pointer, lines and text.
    public class MenuColors : ProfessionalColorTable {
        public readonly Color Back, Hover, Line, Text;
        public MenuColors(Color back, Color hover, Color line, Color text) { Back = back; Hover = hover; Line = line; Text = text; }
        public override Color ToolStripDropDownBackground { get { return Back; } }
        public override Color ImageMarginGradientBegin { get { return Back; } }
        public override Color ImageMarginGradientMiddle { get { return Back; } }
        public override Color ImageMarginGradientEnd { get { return Back; } }
        public override Color MenuBorder { get { return Line; } }
        public override Color MenuItemBorder { get { return Hover; } }
        public override Color MenuItemSelected { get { return Hover; } }
        public override Color SeparatorDark { get { return Line; } }
        public override Color SeparatorLight { get { return Back; } }
    }
    public class DarkMenuColors : MenuColors { public DarkMenuColors(Color b, Color h, Color l, Color t) : base(b, h, l, t) { } }
    public class LightMenuColors : MenuColors { public LightMenuColors(Color b, Color h, Color l, Color t) : base(b, h, l, t) { } }
    // Rounded rows, and arrows in the text's colour.
    public class MenuRenderer : ToolStripProfessionalRenderer {
        readonly MenuColors c;
        public MenuRenderer(MenuColors colors) : base(colors) { c = colors; RoundedEdges = false; }
        protected override void OnRenderMenuItemBackground(ToolStripItemRenderEventArgs e) {
            if (!e.Item.Enabled || !(e.Item.Selected || e.Item.Pressed)) return;
            var r = new Rectangle(4, 1, e.Item.Width - 8, e.Item.Height - 3);
            const int d = 8;
            using (var path = new GraphicsPath()) using (var brush = new SolidBrush(c.Hover)) {
                path.AddArc(r.X, r.Y, d, d, 180, 90); path.AddArc(r.Right - d, r.Y, d, d, 270, 90);
                path.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90); path.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
                path.CloseFigure();
                e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
                e.Graphics.FillPath(brush, path);
            }
        }
        protected override void OnRenderArrow(ToolStripArrowRenderEventArgs e) { e.ArrowColor = c.Text; base.OnRenderArrow(e); }
    }
}
'@
}

# A right-click menu in Windows' theme (dark or light), in the windows' colours: call it as the menu
# opens, so it follows a change of theme while the tray icon runs.
function Set-MenuTheme([Windows.Forms.ToolStrip]$Menu, [switch]$Dark = (Test-DarkMode)) {
    Add-DarkMenuType
    $color = { param([string]$Name) [Drawing.ColorTranslator]::FromHtml((Get-UiColor $Name -Dark:$Dark)) }
    $text = & $color 'Text'
    $type = if ($Dark) { 'UpdateWindows.DarkMenuColors' } else { 'UpdateWindows.LightMenuColors' }
    $renderer = New-Object UpdateWindows.MenuRenderer (New-Object $type (& $color 'Card'), (& $color 'Track'), (& $color 'ControlStroke'), $text)
    $set = {
        param($strip)
        $strip.Renderer = $renderer
        $strip.BackColor = & $color 'Card'
        foreach ($i in $strip.Items) {
            $i.ForeColor = $text
            if ($i -is [Windows.Forms.ToolStripMenuItem] -and $i.DropDownItems.Count) { & $set $i.DropDown }
        }
    }
    & $set $Menu
}
