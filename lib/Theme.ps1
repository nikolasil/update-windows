# Whether Windows' apps use the dark theme (Settings > Personalization > Colors), and the Windows functions
# the windows' look needs (lib\Ui.ps1).

Add-Type -AssemblyName System.Drawing

# True when Windows' apps use the dark theme.
function Test-DarkMode {
    # (Not Get-ItemProperty: it takes 20 times as long, and open windows look every few seconds.)
    [Microsoft.Win32.Registry]::GetValue('HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize', 'AppsUseLightTheme', $null) -eq 0
}

function Add-ThemeType {
    if ('UpdateWindows.DarkTheme' -as [type]) { return }
    Add-Type -Namespace UpdateWindows -Name DarkTheme -MemberDefinition @'
[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);
[DllImport("uxtheme.dll", EntryPoint = "#135")] public static extern int SetPreferredAppMode(int mode);
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hwnd, int cmd);
[DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hwnd);
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hwnd);
[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
[DllImport("shell32.dll")] public static extern int SetCurrentProcessExplicitAppUserModelID([MarshalAs(UnmanagedType.LPWStr)] string id);
[DllImport("shell32.dll")] public static extern int GetCurrentProcessExplicitAppUserModelID([MarshalAs(UnmanagedType.LPWStr)] out string id);
'@
    # Windows' dark scroll bars and list headers only show in apps that ask for them (no documented
    # way; File Explorer and Notepad use this one). 1 = follow Windows' theme.
    try { [void][UpdateWindows.DarkTheme]::SetPreferredAppMode(1) } catch { }
}
