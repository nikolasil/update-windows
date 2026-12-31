// "Update Windows.exe" -Tray: the icon by the clock. It runs for days, so it's small: WPF is loaded at the first click.
// (Everything that touches the panel is in methods of its own, NoInlining: .NET loads what a method uses before it runs.)

using System;
using System.Drawing;
using System.IO;
using System.Reflection;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Threading;
using System.Windows.Forms;

namespace UpdateWindowsApp
{
    public static class Tray
    {
        const int Slow = 20000, Fast = 2000;   // milliseconds between looks; the fast one while the panel is open

        // What the buttons need, for the tests to replace.
        public static Func<bool, Status> Read = delegate(bool all) { return reader.Read(all); };
        public static Func<bool> Going = delegate { return Runs.Going(); };
        public static Action AskToStop = delegate { Runs.AskToStop(); };
        public static Func<string, string, bool> Ask = delegate(string text, string yes) { return Question.Ask(text, yes); };
        public static Action<string> Tip = delegate(string text) { if (icon != null) icon.ShowBalloonTip(3000, App.Name, text, ToolTipIcon.Info); };

        static readonly StatusReader reader = new StatusReader();
        static NotifyIcon icon;
        static System.Windows.Forms.Timer timer;
        static Panel panel;
        static ContextMenuStrip menu;      // instead of the panel, once that has failed
        static string version, look = "", lastError;
        static bool wasOpen, asking, again;

        // ----- What clicks do -----

        // Does what the panel's button says; the panel goes away first.
        public static void Do(string key)
        {
            try
            {
                if (panel != null) HidePanel();
                switch (key)
                {
                    case "home": App.Start(new[] { "-Window", "Dashboard" }); break;
                    case "report": OpenPage(Read(true).Report, "No reports yet."); break;
                    case "history": OpenPage(Read(true).HistoryPage, "No runs recorded yet."); break;
                    case "settings": App.Start(new[] { "-Settings" }); break;
                    case "update": App.Start(new[] { "-Window", "Run" }); break;
                    case "check": App.Start(new[] { "-Window", "Run", "-Check" }); break;
                    case "progress": App.Start(new[] { "-Window", "Progress" }); break;
                    case "stop": StopRun(); break;
                    case "close": Application.ExitThread(); break;
                    default: App.Start(new[] { "-Window", key }); break;   // a tool of the main window
                }
            }
            catch (Exception e)
            {
                App.WriteError("Tray icon", e);
                Tip("That didn't work: " + e.Message);
            }
        }

        static void OpenPage(string path, string missing) { if (path != null && File.Exists(path)) App.Open(path); else Tip(missing); }

        // The words of Stop in MenuActions.cs.
        static void StopRun()
        {
            if (!Going()) { Tip("No run is going on."); return; }
            RunProgress p = Read(false).Progress;
            string now = p == null ? "" : "It's on " + Words.Progress(p, DateTime.Now) + ". ";
            bool was = asking;   // asked a second time while the first question is open
            asking = true;
            try
            {
                if (!Ask("Stop the run?\n\n" + now + "That step is stopped where it is, so what it was installing may be half done, and the steps after it are not run. What is already updated stays. Run it again later for the rest.", "Stop the run")) return;
            }
            finally { asking = was; }
            if (!Going()) { Tip("No run is going on."); return; }   // it ended meanwhile
            AskToStop();
            Tip("Stopping the run. Its window says when it's done; the report lists what was stopped.");
        }

        // ----- The panel -----

        [MethodImpl(MethodImplOptions.NoInlining)]
        static void HidePanel() { panel.Hide(); }
        [MethodImpl(MethodImplOptions.NoInlining)]
        static bool PanelShows() { return panel.IsOpen; }
        [MethodImpl(MethodImplOptions.NoInlining)]
        static void ClosePanel() { panel.Close(); }
        [MethodImpl(MethodImplOptions.NoInlining)]
        static void FillPanel(Status s) { panel.Fill(s); panel.Refresh(); panel.HideIfBehind(); }

        // Pressing the button on the icon while the panel is open already closes it (it's a click elsewhere).
        [MethodImpl(MethodImplOptions.NoInlining)]
        static bool JustHidden() { double ms = (DateTime.UtcNow - panel.HiddenAt).TotalMilliseconds; return ms >= 0 && ms < 300; }   // (below 0: the clock was put back)

        [MethodImpl(MethodImplOptions.NoInlining)]
        static void ShowPanel()
        {
            if (panel == null)
            {
                Launcher.SetCurrentProcessExplicitAppUserModelID("nikolasil.UpdateWindows");
                // An error in WPF itself would end the program too.
                System.Windows.Threading.Dispatcher.CurrentDispatcher.UnhandledException += delegate(object from, System.Windows.Threading.DispatcherUnhandledExceptionEventArgs e) { e.Handled = true; App.WriteError("Tray panel", e.Exception); };
                panel = new Panel(null, Do);
            }
            panel.Fill(Read(true));
            panel.Show();
        }

        // Opens the panel, or the plain menu once the panel has failed.
        static void Open()
        {
            if (menu == null)
            {
                try { ShowPanel(); timer.Interval = Fast; return; }
                catch (Exception e) { App.WriteError("Tray panel", e); menu = MakeMenu(); }
            }
            // As NotifyIcon shows a menu itself: with the right window in front, so a click elsewhere closes it.
            if (icon.ContextMenuStrip == null) icon.ContextMenuStrip = menu;
            typeof(NotifyIcon).GetMethod("ShowContextMenu", BindingFlags.Instance | BindingFlags.NonPublic).Invoke(icon, null);
        }

        // If the panel can't be made (WPF doesn't load): a plain menu with what matters most.
        public static ContextMenuStrip MakeMenu()
        {
            Application.EnableVisualStyles();
            var made = new ContextMenuStrip();
            foreach (string[] m in new[] { new[] { "home", "Open Update Windows" }, new[] { "report", "The last report" }, new[] { "update", "Update everything" }, new[] { "settings", "Settings" }, new[] { "close", "Close the tray icon" } })
                made.Items.Add(m[1], null, delegate(object from, EventArgs e) { Do((string)((ToolStripItem)from).Tag); }).Tag = m[0];
            return made;
        }

        // ----- The icon -----

        // Whether the VERSION file says another version than this one. One that is missing for a moment (an update is at
        // work) says nothing. Not compared with the program's own number: a git copy may have an older program.
        public static bool Updated(string from) { string now = App.Version(); return now != "" && now != from; }

        // The icon and its tooltip, and the panel while it's open. They only change when they look different.
        static void Update()
        {
            bool open = panel != null && PanelShows();
            Status s = Read(open);
            string color = Words.Color(s), text = Words.Tooltip(s);
            int size = SystemInformation.SmallIconSize.Width;
            bool dark = App.TaskbarDark();
            if (look != color + size + dark)
            {
                Icon old = icon.Icon;
                icon.Icon = StatusIcon.Make(color, size, dark);
                if (old != null) old.Dispose();
                look = color + size + dark;
            }
            if (icon.Text != text) icon.Text = text;
            if (open) FillPanel(s);
            int wait = open ? Fast : Slow;
            if (timer.Interval != wait) timer.Interval = wait;
            if (icon.Visible && !There()) { icon.Visible = false; icon.Visible = true; }
        }

        // Whether the taskbar has the icon. One that is busy, as at sign-in, may not take it, and NotifyIcon doesn't notice.
        // (Changes nothing: a change without anything to change fails when there is no such icon.)
        static bool There()
        {
            const BindingFlags own = BindingFlags.Instance | BindingFlags.NonPublic;
            var d = new IconData();
            d.Size = Marshal.SizeOf(typeof(IconData));
            d.Window = ((NativeWindow)typeof(NotifyIcon).GetField("window", own).GetValue(icon)).Handle;
            d.Id = (int)typeof(NotifyIcon).GetField("id", own).GetValue(icon);
            return Shell_NotifyIcon(1, ref d);
        }
        [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern bool Shell_NotifyIcon(int message, ref IconData data);
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct IconData
        {
            public int Size; public IntPtr Window; public int Id, Flags, Message; public IntPtr Icon;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Tip; public int State, Mask;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string Info; public int Version;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)] public string Title; public int InfoFlags; public Guid Guid; public IntPtr Balloon;
        }

        // told: by the installer, which waits for this program to end, also when it put the same version there again.
        // Otherwise not while its panel is being looked at.
        static void Look(bool told)
        {
            try
            {
                if (!asking && (told || ((panel == null || !PanelShows()) && Updated(version)))) { again = true; Application.ExitThread(); return; }
                Update();
                lastError = null;
            }
            catch (Exception e)
            {
                // Once, not every 20 seconds for days.
                if (e.Message != lastError) App.WriteError("Tray icon", e);
                lastError = e.Message;
            }
        }

        static void Safely(Action what) { try { what(); } catch (Exception e) { App.WriteError("Tray icon", e); } }

        static void Click(MouseButtons button)
        {
            if (menu != null && button == MouseButtons.Right) return;   // Windows Forms shows that one itself
            if (button != MouseButtons.Left && button != MouseButtons.Right) return;
            if (wasOpen) HidePanel(); else Open();
            wasOpen = false;
        }

        // Runs until it's closed. lockName: one icon at a time.
        public static int Run(string lockName)
        {
            Mutex single;
            try { single = new Mutex(false, lockName); } catch (UnauthorizedAccessException) { return 0; }   // one that is administrator has it
            try { if (!single.WaitOne(0)) return 0; } catch (AbandonedMutexException) { }   // the last one was ended: it's ours now
            version = App.Version();
            // An error nothing caught is written down, and the icon stays.
            Application.SetUnhandledExceptionMode(UnhandledExceptionMode.CatchException);
            Application.ThreadException += delegate(object from, ThreadExceptionEventArgs e) { App.WriteError("Tray icon", e.Exception); };

            var ears = new Ears();
            icon = new NotifyIcon();
            timer = new System.Windows.Forms.Timer { Interval = Slow };
            icon.MouseDown += delegate { Safely(delegate { wasOpen = panel != null && (PanelShows() || JustHidden()); }); };
            icon.MouseClick += delegate(object from, MouseEventArgs e) { Safely(delegate { Click(e.Button); }); };
            // The first click of the two opened the panel: it makes way for the report.
            icon.MouseDoubleClick += delegate(object from, MouseEventArgs e) { if (e.Button == MouseButtons.Left) Do("report"); };
            timer.Tick += delegate { Look(false); };
            try
            {
                Look(false);
                if (icon.Icon == null) { icon.Icon = StatusIcon.Make("gray", SystemInformation.SmallIconSize.Width, App.TaskbarDark()); icon.Text = App.Name; }
                icon.Visible = true;   // (NotifyIcon puts it back by itself when Explorer starts again.)
                timer.Start();
                if (MorningSummary.Left) Safely(delegate { App.Start(new[] { "-MorningSummary" }); });
                Application.Run();
            }
            finally
            {
                timer.Dispose();
                icon.Visible = false; icon.Dispose();
                if (panel != null) Safely(ClosePanel);
                ears.DestroyHandle();
                single.ReleaseMutex(); single.Dispose();
            }
            if (again) Safely(StartAgain);
            return 0;
        }

        // As the new version, from where the program was started (an update has moved this one's file). Not as administrator
        // if there is a way around it.
        static void StartAgain()
        {
            string atSignIn = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Startup), "Update Windows tray.lnk");
            if (App.IsAdmin() && File.Exists(atSignIn)) App.Open(atSignIn); else App.Start(new[] { "-Tray" });
        }

        // The event by which the installer (Send-TrayLook in lib\Session.ps1) says that the version changed, so that this
        // program's old file is free at once. Global: the installer may be in another session, as another account.
        public static string SignalName(int process) { return @"Global\UpdateWindowsTray-" + process; }

        // A window nobody sees, for what comes from outside: that event, and Windows signing out.
        class Ears : NativeWindow
        {
            [DllImport("user32.dll")] static extern bool PostMessage(IntPtr window, int message, IntPtr a, IntPtr b);
            const int EndSession = 0x16, Told = 0x8001;

            public Ears()
            {
                CreateHandle(new CreateParams());
                IntPtr window = Handle;
                EventWaitHandle signal;
                try
                {
                    var who = new EventWaitHandleSecurity();
                    who.AddAccessRule(new EventWaitHandleAccessRule(WindowsIdentity.GetCurrent().User, EventWaitHandleRights.FullControl, AccessControlType.Allow));
                    who.AddAccessRule(new EventWaitHandleAccessRule(new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid, null), EventWaitHandleRights.Modify | EventWaitHandleRights.Synchronize, AccessControlType.Allow));
                    bool made;
                    signal = new EventWaitHandle(false, EventResetMode.AutoReset, SignalName(System.Diagnostics.Process.GetCurrentProcess().Id), out made, who);
                    if (!made) { signal.Dispose(); return; }   // somebody else's: it could say anything
                }
                catch (Exception e) { App.WriteError("Tray icon", e); return; }   // then it notices within 20 seconds
                new Thread(delegate() { while (signal.WaitOne()) PostMessage(window, Told, IntPtr.Zero, IntPtr.Zero); }, 65536) { IsBackground = true }.Start();
            }

            protected override void WndProc(ref System.Windows.Forms.Message m)
            {
                if (m.Msg == Told) { Look(true); return; }
                if (m.Msg == EndSession && m.WParam != IntPtr.Zero) Application.ExitThread();
                base.WndProc(ref m);
            }
        }
    }
}
