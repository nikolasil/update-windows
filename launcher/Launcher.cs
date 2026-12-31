// "Update Windows.exe": starts update.ps1 (beside it) without a terminal, and shows the window with a spinner
// at once, because Windows PowerShell takes a few seconds to load. Its options are update.ps1's; none opens the
// main window. Built by installer\Build-Launcher.ps1 with the compiler that comes with Windows (C# 5).
//
// The spinner goes away when update.ps1's first window is on the screen (it sets the event it gets with
// -Splash, see Close-Splash in lib\Ui.ps1), when a main window that was open already shows what was asked for, or
// when update.ps1 ends without a window.
//
// With -Tray it is the icon by the clock itself (Tray.cs), without PowerShell.

using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;

[assembly: AssemblyTitle("Update Windows")]
[assembly: AssemblyProduct("Update Windows")]
[assembly: AssemblyCopyright("MIT License, nikolasil")]

static class Launcher
{
    [DllImport("user32.dll")] static extern bool AllowSetForegroundWindow(int processId);
    [DllImport("shell32.dll")] internal static extern int SetCurrentProcessExplicitAppUserModelID([MarshalAs(UnmanagedType.LPWStr)] string id);

    static readonly string[] NoAdmin = { "-List", "-Settings", "-EditSettings", "-MorningSummary", "-Tray", "-Doctor" };
    static readonly string[] NoWindow = { "-Unattended", "-Tray", "-MorningSummary", "-Quiet", "-AfterInstall" };

    static bool Has(string[] args, string[] names)
    {
        foreach (string a in args) foreach (string n in names) if (string.Equals(a, n, StringComparison.OrdinalIgnoreCase)) return true;
        return false;
    }

    // Whether this program is older than the files it's built from, in a git copy: update.ps1 -Tray builds it then. (The
    // same files as Get-LauncherSource in lib\Tray.ps1. An installed copy has none of them to build with.)
    internal static bool Stale(string root, string exe)
    {
        if (File.Exists(Path.Combine(root, "installed.txt")) || !Directory.Exists(Path.Combine(root, "launcher"))) return false;
        DateTime built = File.GetLastWriteTimeUtc(exe);
        foreach (string f in Directory.GetFiles(Path.Combine(root, "launcher"), "*.cs")) if (File.GetLastWriteTimeUtc(f) > built) return true;
        foreach (string f in new[] { @"launcher\app.manifest", @"lib\Colors.csv", @"lib\Styles.xaml", @"lib\app.ico" }) if (File.GetLastWriteTimeUtc(Path.Combine(root, f)) > built) return true;
        return false;
    }

    [STAThread]
    static int Main(string[] args)
    {
        // Apart from the rest, so that the icon loads nothing of it.
        string root = UpdateWindowsApp.App.Root;
        // update.ps1 -Tray starts it with this set: it has looked already whether the program is old, so never back to it.
        bool looked = Environment.GetEnvironmentVariable("UPDATE_WINDOWS_TRAY") != null;
        Environment.SetEnvironmentVariable("UPDATE_WINDOWS_TRAY", null);   // not for what this starts
        if (Has(args, new[] { "-Tray" }) && File.Exists(Path.Combine(root, "update.ps1")) && (looked || !Stale(root, Path.Combine(root, UpdateWindowsApp.App.Name + ".exe"))))
            return UpdateWindowsApp.Tray.Run(@"Local\UpdateWindowsTray");
        return Open(args);
    }

    static int Open(string[] args)
    {
        string script = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "update.ps1");
        if (!File.Exists(script))
        {
            MessageBox.Show("update.ps1 is missing beside this program. Install Update Windows again.", "Update Windows", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
        if (args.Length == 0) args = new[] { "-Window", "Dashboard" };
        foreach (string a in args) if (a.IndexOf('"') >= 0) return 1;
        // A link comes from outside (a web page can open one): it is one value, never more options.
        if (string.Equals(args[0], "-Link", StringComparison.OrdinalIgnoreCase) && args.Length != 2) return 1;

        // A main window that is open already shows it at once: no question from Windows, and nothing to load.
        Request request = Request.For(args);
        if (request != null && request.Give(700)) return 0;

        bool admin = new WindowsPrincipal(WindowsIdentity.GetCurrent()).IsInRole(WindowsBuiltInRole.Administrator);
        bool elevate = !admin && !Has(args, NoAdmin);
        bool splash = !Has(args, NoWindow);
        string signal = "UpdateWindows-" + Guid.NewGuid().ToString("N");

        var line = new List<string> { "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", Quote(script) };
        foreach (string a in args) line.Add(a.StartsWith("-") ? a : Quote(a));
        if (splash) { line.Add("-Splash"); line.Add(signal); }
        var start = new ProcessStartInfo
        {
            FileName = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe"),
            Arguments = string.Join(" ", line.ToArray()),
            WorkingDirectory = AppDomain.CurrentDomain.BaseDirectory,
            UseShellExecute = true,                    // hidden from its first moment, also as administrator
            WindowStyle = ProcessWindowStyle.Hidden
        };
        if (elevate) start.Verb = "runas";

        if (!splash)
        {
            try
            {
                using (Process p = Process.Start(start))
                {
                    // Task Scheduler sees the run as going on, and gets its result.
                    if (p == null || !Has(args, new[] { "-Unattended" })) return 0;
                    p.WaitForExit();
                    return p.ExitCode;
                }
            }
            catch (Win32Exception) { return 1; }
        }

        // Without Windows' question it starts right away, while the spinner's window is made. The question waits for that
        // window, which says why it comes. (And a main window that is just loading gets a little longer.)
        bool soon = request != null && request.Expected;
        Func<Process> open = delegate { return Process.Start(start); };
        IAsyncResult opening = elevate || soon ? null : open.BeginInvoke(null, null);

        SetCurrentProcessExplicitAppUserModelID("nikolasil.UpdateWindows");   // one taskbar button with the windows of lib\Ui.ps1
        Application.EnableVisualStyles();
        using (var ready = new EventWaitHandle(false, EventResetMode.ManualReset, @"Local\" + signal))
        using (var window = new Splash(SizeFor(args), elevate && !soon))
        {
            string problem = null;
            var worker = new Thread(delegate()
            {
                try
                {
                    window.WaitUntilShown();
                    if (soon)
                    {
                        if (request.Give(8000)) { window.Finish(); return; }
                        if (elevate) window.Ask();
                    }
                    using (Process p = opening == null ? open() : open.EndInvoke(opening))
                    {
                        window.Say("Opening...");
                        if (p != null)
                        {
                            AllowSetForegroundWindow(p.Id);   // so its window comes in front
                            for (int i = 0; i < 1200 && !p.HasExited; i++) if (ready.WaitOne(100)) break;
                            // These always show a window.
                            if (p.HasExited && !ready.WaitOne(0) && p.ExitCode != 0 && Has(args, new[] { "-Window", "-Menu", "-Settings", "-EditSettings" }))
                                problem = "it stopped before its window opened. If it happens again, install it again; your settings and reports stay.";
                        }
                    }
                }
                catch (Win32Exception e)
                {
                    if (e.NativeErrorCode != 1223) problem = e.Message;   // 1223: "No" to Windows' question
                }
                catch (Exception e) { problem = e.Message; }
                window.Finish();
            });
            worker.IsBackground = true;
            worker.Start();
            Application.Run(window);
            if (problem == null) return 0;
            MessageBox.Show("Update Windows could not start: " + problem, "Update Windows", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }

    static string Quote(string s) { return "\"" + (s.EndsWith("\\") ? s + "\\" : s) + "\""; }

    // As big as the window that comes, so that one takes its place.
    static Size SizeFor(string[] args)
    {
        string what = Has(args, new[] { "-Menu", "-Link", "-Settings", "-EditSettings" }) ? "main" : "";
        for (int i = 0; i + 1 < args.Length; i++) if (string.Equals(args[i], "-Window", StringComparison.OrdinalIgnoreCase)) what = args[i + 1];
        switch (what.ToLowerInvariant())
        {
            case "run": case "progress": return new Size(860, 680);
            case "": case "list": case "doctor": return new Size(860, 560);
            default: return new Size(1116, 720);   // the main window, whatever it opens
        }
    }
}

// What a main window that is there already is asked for, the way update.ps1 does it: see "Only one main window" in
// lib\Menu.ps1, which also decides what may be asked for.
class Request
{
    // -Window's names for the pages, and what the window calls them ("": only come to the front).
    static readonly string[,] Pages = {
        { "Dashboard", "" }, { "ExtraSteps", "extra" }, { "Unmanaged", "unmanaged" }, { "UnusedApps", "unused" }, { "Duplicates", "duplicates" },
        { "Biggest", "biggest" }, { "OldDrivers", "olddrivers" }, { "Startup", "startup" }, { "AllReports", "reports" }, { "Compare", "compare" },
        { "Logs", "logs" }, { "Undo", "undo" }, { "RestorePoints", "restore" }, { "Reinstall", "reinstall" } };

    [DllImport("user32.dll")] static extern bool AllowSetForegroundWindow(int processId);

    readonly string what, file, id;

    public static Request For(string[] args)
    {
        string what = null;
        if (args.Length == 1 && Is(args[0], "-Menu")) what = "";
        if (args.Length == 1 && (Is(args[0], "-Settings") || Is(args[0], "-EditSettings"))) what = "settings";
        if (args.Length == 2 && Is(args[0], "-Link")) what = args[1];
        if (args.Length == 2 && Is(args[0], "-Window"))
            for (int i = 0; i < Pages.GetLength(0); i++) if (Is(args[1], Pages[i, 0])) what = Pages[i, 1];
        if (what == null) return null;
        try { return new Request(what); } catch (Exception) { return null; }   // without it: a start like any other
    }

    static bool Is(string a, string b) { return string.Equals(a, b, StringComparison.OrdinalIgnoreCase); }

    Request(string what)
    {
        this.what = what;
        string root = AppDomain.CurrentDomain.BaseDirectory, version = "";
        string data = File.Exists(Path.Combine(root, "installed.txt")) ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Update Windows") : root;
        string logs = Path.Combine(data, "update-logs");
        if (File.Exists(Path.Combine(root, "VERSION"))) using (var r = new StreamReader(Path.Combine(root, "VERSION"))) version = (r.ReadLine() ?? "").Trim();
        using (var sha = SHA256.Create())
            id = BitConverter.ToString(sha.ComputeHash(Encoding.UTF8.GetBytes(Path.GetFullPath(logs).TrimEnd('\\').ToLowerInvariant() + "|" + version)), 0, 8).Replace("-", "");
        file = Path.Combine(logs, @"state\open-" + Process.GetCurrentProcess().Id + ".txt");
    }

    EventWaitHandle Signal()
    {
        EventWaitHandle signal;
        try { return EventWaitHandle.TryOpenExisting(@"Local\UpdateWindows-Open-" + id, EventWaitHandleRights.Modify | EventWaitHandleRights.Synchronize, out signal) ? signal : null; }
        catch (UnauthorizedAccessException) { return null; }
    }

    // Whether there is one, maybe not on the screen yet.
    public bool Expected
    {
        get
        {
            Mutex main;
            try { if (!Mutex.TryOpenExisting(@"Local\UpdateWindows-Main-" + id, MutexRights.Synchronize, out main)) return false; }
            catch (UnauthorizedAccessException) { return false; }
            main.Dispose();
            return true;
        }
    }

    // True: it has taken the request. limit: milliseconds.
    public bool Give(int limit)
    {
        Stopwatch clock = Stopwatch.StartNew();
        bool given = false;
        try
        {
            do
            {
                using (EventWaitHandle signal = Signal())
                {
                    if (signal != null && !given)
                    {
                        Directory.CreateDirectory(Path.GetDirectoryName(file));
                        File.WriteAllText(file, what);
                        AllowSetForegroundWindow(-1);   // Windows lets only the program in use bring a window to the front
                        signal.Set();
                        given = true;
                    }
                    if (signal == null) given = false;   // it closed meanwhile: a next one is asked anew
                }
                if (given && !File.Exists(file)) return true;
                if (!Expected) return false;   // there is none (any more)
                Thread.Sleep(15);
            } while (clock.ElapsedMilliseconds < limit);
            return given && !File.Exists(file);
        }
        catch (Exception) { return false; }
        finally { try { File.Delete(file); } catch (Exception) { } }
    }
}

class Splash : Form
{
    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int size);

    readonly System.Windows.Forms.Timer timer = new System.Windows.Forms.Timer();
    readonly ManualResetEvent shown = new ManualResetEvent(false);
    readonly Stopwatch clock = Stopwatch.StartNew();
    readonly bool dark;
    readonly Color text, soft, accent, track;
    string line;
    bool over;

    const string Asking = "Windows asks if Update Windows may make changes: choose Yes.";

    public Splash(Size size, bool asks)
    {
        dark = !SystemInformation.HighContrast && IsDark();
        // The colours of lib\Ui.ps1.
        if (SystemInformation.HighContrast) { BackColor = SystemColors.Window; text = soft = SystemColors.WindowText; accent = SystemColors.Highlight; track = SystemColors.Window; }
        else if (dark) { BackColor = ColorTranslator.FromHtml("#202020"); text = Color.White; soft = ColorTranslator.FromHtml("#C8C8C8"); accent = ColorTranslator.FromHtml("#60CDFF"); track = ColorTranslator.FromHtml("#4A4A4A"); }
        else { BackColor = ColorTranslator.FromHtml("#F3F3F3"); text = ColorTranslator.FromHtml("#1A1A1A"); soft = ColorTranslator.FromHtml("#5D5D5D"); accent = ColorTranslator.FromHtml("#005FB8"); track = ColorTranslator.FromHtml("#DCDCDC"); }
        line = asks ? Asking : "Opening...";

        Text = "Update Windows";
        AccessibleName = "Update Windows is opening";
        Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath);
        float scale; using (Graphics g = CreateGraphics()) scale = g.DpiX / 96f;
        Rectangle area = Screen.PrimaryScreen.WorkingArea;
        Size = new Size(Math.Min((int)(size.Width * scale), area.Width), Math.Min((int)(size.Height * scale), area.Height));
        StartPosition = FormStartPosition.Manual;
        Location = new Point(area.Left + (area.Width - Width) / 2, area.Top + (area.Height - Height) / 2);
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.UserPaint | ControlStyles.ResizeRedraw, true);
        timer.Interval = 15;
        timer.Tick += delegate { Invalidate(); };
    }

    static bool IsDark()
    {
        try { return 0.Equals(Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", "AppsUseLightTheme", 1)); }
        catch { return false; }
    }

    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        if (SystemInformation.HighContrast) return;
        try
        {
            int on = dark ? 1 : 0, color = BackColor.R + 256 * BackColor.G + 65536 * BackColor.B;
            DwmSetWindowAttribute(Handle, 20, ref on, 4);
            DwmSetWindowAttribute(Handle, 35, ref color, 4);
        }
        catch { }
    }

    protected override void OnShown(EventArgs e) { base.OnShown(e); Refresh(); timer.Start(); shown.Set(); if (over) Close(); }
    public void WaitUntilShown() { shown.WaitOne(3000); }

    void Later(MethodInvoker what) { try { if (IsHandleCreated && !IsDisposed) BeginInvoke(what); } catch (InvalidOperationException) { } }
    public void Say(string words) { Later(delegate { line = words; Invalidate(); }); }
    public void Ask() { Say(Asking); }
    public void Finish() { over = true; Later(Close); }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        float s = g.DpiX / 96f, size = 48 * s, x = (ClientSize.Width - size) / 2, y = ClientSize.Height / 2f - 70 * s;
        using (var ring = new Pen(track, 4 * s)) g.DrawEllipse(ring, x, y, size, size);
        using (var arc = new Pen(accent, 4 * s))
        {
            arc.StartCap = arc.EndCap = LineCap.Round;
            g.DrawArc(arc, x, y, size, size, clock.ElapsedMilliseconds * 0.36f % 360, 90);
        }
        using (var big = new Font("Segoe UI Semibold", 15f)) using (var small = new Font("Segoe UI", 10f))
        {
            const TextFormatFlags middle = TextFormatFlags.HorizontalCenter | TextFormatFlags.WordBreak | TextFormatFlags.NoPrefix;
            int edge = (int)(24 * s), top = (int)(y + size + 22 * s);
            TextRenderer.DrawText(g, "Update Windows", big, new Rectangle(edge, top, ClientSize.Width - 2 * edge, (int)(34 * s)), text, middle);
            TextRenderer.DrawText(g, line, small, new Rectangle(edge, top + (int)(38 * s), ClientSize.Width - 2 * edge, (int)(60 * s)), soft, middle);
        }
    }
}
