# Whether Windows' apps use the dark theme (Settings > Personalization > Colors), and the Windows functions
# the windows' look needs (lib\Ui.ps1).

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
