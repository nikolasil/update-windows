// "Update Windows.exe": the windows (ShellStart.cs) and with -Tray the icon by the clock (Tray.cs). Its options are update.ps1's;
// none opens the main window. Built by installer\Build-Launcher.ps1 with the compiler that comes with Windows (C# 5).
//
// Runs need an administrator, and so do a few entries of the main window (Wish.NeedsAdmin): then a window with a spinner says why
// Windows asks, while the program starts itself once more as one. It goes away when the first window of that one is on the screen (which sets the event it gets with
// -Splash), or when it ends without a window. What has no window of ours goes on to update.ps1 beside it.

using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Reflection;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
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
    [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
    [DllImport("kernel32.dll")] static extern bool TerminateProcess(IntPtr process, int code);
    [DllImport("shell32.dll")] internal static extern int SetCurrentProcessExplicitAppUserModelID([MarshalAs(UnmanagedType.LPWStr)] string id);

    // For what update.ps1 does.
    static readonly string[] NoAdmin = { "-List", "-Tray", "-Doctor" };
    static readonly string[] NoWindow = { "-Unattended", "-Tray", "-Quiet", "-AfterInstall" };

    static bool Has(string[] args, string[] names)
    {
        foreach (string a in args) foreach (string n in names) if (string.Equals(a, n, StringComparison.OrdinalIgnoreCase)) return true;
        return false;
    }

    // Whether this program is older than the files it's built from, in a git copy: update.ps1 builds it then. (The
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
        // Paths longer than 260 characters, as in PowerShell (Biggest files may find some). First: Path looks at this once.
        // (Not with a TargetFramework: that changes how WPF draws, too.)
        AppContext.SetSwitch("Switch.System.IO.UseLegacyPathHandling", false);
        AppContext.SetSwitch("Switch.System.IO.BlockLongPaths", false);
        // Apart from the rest, so that the icon loads nothing of it.
        string root = UpdateWindowsApp.App.Root;
        // update.ps1 starts it with one of these set: it has looked already whether the program is old, so never back to it.
        bool looked = Environment.GetEnvironmentVariable("UPDATE_WINDOWS_TRAY") != null || Environment.GetEnvironmentVariable("UPDATE_WINDOWS_STARTED") != null;
        Environment.SetEnvironmentVariable("UPDATE_WINDOWS_TRAY", null);   // not for what this starts
        Environment.SetEnvironmentVariable("UPDATE_WINDOWS_STARTED", null);
        bool current = File.Exists(Path.Combine(root, "update.ps1")) && (looked || FromItself(args) || !Stale(root, Path.Combine(root, UpdateWindowsApp.App.Name + ".exe")));
        if (Has(args, new[] { "-Tray" }) && current) return UpdateWindowsApp.Tray.Run(@"Local\UpdateWindowsTray");
        return Open(args, current);
    }

    // Whether this program started it, as administrator.
    static bool FromItself(string[] args) { return args.Length > 1 && string.Equals(args[args.Length - 2], "-Splash", StringComparison.OrdinalIgnoreCase); }

    static int Open(string[] args, bool current)
    {
        string script = Path.Combine(UpdateWindowsApp.App.Root, "update.ps1");
        if (!File.Exists(script))
        {
            MessageBox.Show("update.ps1 is missing beside this program. Install Update Windows again.", "Update Windows", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
        // Started by itself as administrator: the event that ends the other one's spinner.
        string ready = null, place = null;
        if (FromItself(args)) { ready = args[args.Length - 1]; Array.Resize(ref args, args.Length - 2); }
        // And where the window it takes over from was.
        if (ready != null && args.Length > 2 && args[args.Length - 2] == "-Place") { place = args[args.Length - 1]; Array.Resize(ref args, args.Length - 2); }
        if (args.Length == 0) args = new[] { "-Window", "Dashboard" };
        foreach (string a in args) if (a.IndexOf('"') >= 0) return 1;
        UpdateWindowsApp.Wish wish = UpdateWindowsApp.Wish.Of(args);
        if (wish != null && wish.Kind == "Nothing") return 0;
        if (wish != null) wish.Place = place;

        // A main window that is open already shows it at once: no question from Windows, and nothing to load.
        Request request = Request.For(args);
        if (request != null && ready == null && request.Give(700)) return 0;

        bool admin = UpdateWindowsApp.App.IsAdmin(), windows = wish != null && current;
        // (Never asked for a second time.)
        if (windows && (admin || !wish.NeedsAdmin || ready != null)) return Windows(wish, request, ready);

        // (An old program in a git copy, for one of its windows: update.ps1 only builds the new one and starts that.)
        bool elevate = !admin && (wish != null ? windows : !Has(args, NoAdmin));
        bool splash = !Has(args, NoWindow) && (wish == null || wish.Kind != "Summary");
        string signal = "UpdateWindows-" + Guid.NewGuid().ToString("N");

        var line = new List<string>();
        if (!windows) line.AddRange(new[] { "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", Quote(script) });
        foreach (string a in args) line.Add(a.StartsWith("-") ? a : Quote(a));
        if (splash && (windows || wish == null)) { line.Add("-Splash"); line.Add(signal); }
        var start = new ProcessStartInfo
        {
            FileName = windows ? Application.ExecutablePath : Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe"),
            Arguments = string.Join(" ", line.ToArray()),
            WorkingDirectory = UpdateWindowsApp.App.Root,
            UseShellExecute = true,
            // PowerShell is hidden from its first moment, also as administrator.
            WindowStyle = windows ? ProcessWindowStyle.Normal : ProcessWindowStyle.Hidden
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

        SetCurrentProcessExplicitAppUserModelID("nikolasil.UpdateWindows");   // one taskbar button with its windows (Ui.cs)
        Application.EnableVisualStyles();
        using (EventWaitHandle shown = UpdateWindowsApp.OneWindow.NewSignal(@"Local\" + signal, EventResetMode.ManualReset))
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
                            for (int i = 0; i < 1200 && !p.HasExited; i++) if (shown.WaitOne(100)) break;
                            // These always show a window.
                            if (p.HasExited && !shown.WaitOne(0) && p.ExitCode != 0 && Has(args, new[] { "-Window", "-Menu", "-Settings", "-EditSettings" }))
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

    [MethodImpl(MethodImplOptions.NoInlining)]
    static int Windows(UpdateWindowsApp.Wish wish, Request request, string ready)
    {
        SetCurrentProcessExplicitAppUserModelID("nikolasil.UpdateWindows");
        EventWaitHandle signal = null;
        if (ready != null) try { signal = EventWaitHandle.OpenExisting(@"Local\" + ready, EventWaitHandleRights.Modify); } catch (Exception) { }   // the other one is gone
        int code = 1;
        // (One that's just starting gets some time. One that doesn't answer hangs: then this opens beside it.)
        try { code = UpdateWindowsApp.WindowStart.Run(wish, delegate { return request != null && request.Give(15000, 4000); }, signal); }
        catch (Exception e) { UpdateWindowsApp.App.WriteError("Start", e); MessageBox.Show("Update Windows could not start: " + e.Message, "Update Windows", MessageBoxButtons.OK, MessageBoxIcon.Error); }
        // PowerShell's thread would keep it going, and Environment.Exit waits two seconds for that. Nothing is left to write.
        TerminateProcess(GetCurrentProcess(), code);
        Environment.Exit(code);
        return code;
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

// What a main window that is there already is asked for, see OneWindow in
// ShellMain.cs, and Menu.FromOutside for what may be asked for.
class Request
{
    // -Window's names for the pages, and what the window calls them ("": only come to the front).
    static readonly string[,] Pages = {
        { "Dashboard", "" }, { "PickApps", "pick" }, { "Quiet", "quiet" }, { "ExtraSteps", "extra" }, { "Unmanaged", "unmanaged" }, { "UnusedApps", "unused" }, { "Duplicates", "duplicates" },
        { "Biggest", "biggest" }, { "OldDrivers", "olddrivers" }, { "Startup", "startup" }, { "AllReports", "reports" }, { "Compare", "compare" },
        { "Logs", "logs" }, { "Undo", "undo" }, { "RestorePoints", "restore" }, { "Reinstall", "reinstall" } };

    [DllImport("user32.dll")] static extern bool AllowSetForegroundWindow(int processId);

    readonly string what, file;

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
        file = Path.Combine(UpdateWindowsApp.App.LogRoot, @"state\open-" + Process.GetCurrentProcess().Id + ".txt");
    }

    EventWaitHandle Signal()
    {
        EventWaitHandle signal;
        try { return EventWaitHandle.TryOpenExisting(UpdateWindowsApp.OneWindow.Name("Open"), EventWaitHandleRights.Modify | EventWaitHandleRights.Synchronize, out signal) ? signal : null; }
        catch (UnauthorizedAccessException) { return null; }
    }

    // Whether there is one, maybe not on the screen yet.
    public bool Expected
    {
        get
        {
            Mutex main;
            try { if (!Mutex.TryOpenExisting(UpdateWindowsApp.OneWindow.Name("Main"), MutexRights.Synchronize, out main)) return false; }
            catch (UnauthorizedAccessException) { return false; }
            main.Dispose();
            return true;
        }
    }

    // True: it has taken the request. In milliseconds: start, to wait for one that is just starting, and answer, for it to take this.
    public bool Give(int limit) { return Give(limit, limit); }
    public bool Give(int start, int answer)
    {
        long limit = start;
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
                        if (start != answer) limit = clock.ElapsedMilliseconds + answer;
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
        // The colours of lib\Colors.csv.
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
