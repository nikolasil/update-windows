# Whether Windows' apps use the dark theme (Settings > Personalization > Colors), and the Windows functions
# the windows' look needs, and a table's row (lib\Ui.ps1). They're compiled together: that takes a while each time.

Add-Type -AssemblyName System.Drawing

# True when Windows' apps use the dark theme.
function Test-DarkMode {
    # (Not Get-ItemProperty: it takes 20 times as long, and open windows look every few seconds.)
    [Microsoft.Win32.Registry]::GetValue('HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize', 'AppsUseLightTheme', $null) -eq 0
}

$ThemeTypeCode = @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
namespace UpdateWindows {
    public static class DarkTheme {
        [DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);
        [DllImport("uxtheme.dll", EntryPoint = "#135")] public static extern int SetPreferredAppMode(int mode);
        [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hwnd, int cmd);
        [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hwnd);
        [DllImport("user32.dll")] public static extern bool IsWindowEnabled(IntPtr hwnd);
        [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hwnd);
        [DllImport("user32.dll")] public static extern bool AllowSetForegroundWindow(int processId);
        [DllImport("user32.dll")] public static extern IntPtr GetLastActivePopup(IntPtr hwnd);
        [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
        [DllImport("shell32.dll")] public static extern int SetCurrentProcessExplicitAppUserModelID([MarshalAs(UnmanagedType.LPWStr)] string id);
        [DllImport("shell32.dll")] public static extern int GetCurrentProcessExplicitAppUserModelID([MarshalAs(UnmanagedType.LPWStr)] out string id);
    }
    // Waits for one of these on a thread of its own, taking no processor time, and then says no to Continue (the setter of
    // a DispatcherFrame's Continue, as a script can't run on that thread). which[0]: the one that was set.
    public static class Waiting {
        public static void Start(System.Threading.WaitHandle[] handles, int[] which, Action<bool> setContinue) {
            var thread = new System.Threading.Thread(delegate() { which[0] = System.Threading.WaitHandle.WaitAny(handles); setContinue(false); });
            thread.IsBackground = true; thread.Start();
        }
    }
    // What WPF needs to notice a tick set in code.
    public class UiRow : INotifyPropertyChanged {
        bool ticked;
        public event PropertyChangedEventHandler PropertyChanged;
        public bool Ticked { get { return ticked; } set { ticked = value; if (PropertyChanged != null) { PropertyChanged(this, new PropertyChangedEventArgs("Ticked")); PropertyChanged(this, new PropertyChangedEventArgs("Said")); } } }
        public bool CanTick { get; set; }
        public string[] Cells { get; set; }
        public object[] Sort { get; set; }
        public object Data { get; set; }
        public string Tone { get; set; }
        public string Group { get; set; }
        public string Tip { get; set; }
        // For screen readers: whether it's ticked (Words: how that is said), and what it is.
        public string[] Words { get; set; }
        public string Said { get { return (Words == null || !CanTick ? "" : Words[ticked ? 0 : 1] + ", ") + ToString(); } }
        public override string ToString() { return Cells == null ? "" : string.Join(", ", Cells); }
    }
}
'@
function Add-ThemeType {
    # Maybe compiled just now by the thread that got ahead (lib\WarmUp.ps1); otherwise it leaves it to this one.
    if ($WarmUp -and -not $WarmUp.Taken.TryAdd('Add-ThemeType', 1)) { for ($i = 0; $i -lt 1000 -and $WarmUp.Taken['Add-ThemeType'] -eq 0; $i++) { [Threading.Thread]::Sleep(1) } }
    if ('UpdateWindows.DarkTheme' -as [type]) { return }
    Add-Type -TypeDefinition $ThemeTypeCode
    # Windows' dark scroll bars and list headers only show in apps that ask for them (no documented
    # way; File Explorer and Notepad use this one). 1 = follow Windows' theme.
    try { [void][UpdateWindows.DarkTheme]::SetPreferredAppMode(1) } catch { }
}
