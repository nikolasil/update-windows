// Only one main window: starting the program again shows what was asked for in the one that's open. That one holds a lock; another
// start finds it taken, writes what to open in update-logs\state\open-<process>.txt, sets an event, and ends once the window has
// taken that file away. (Per copy: the names hold its data folder. Request in Launcher.cs is the asking side.)

using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Threading;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Threading;

namespace UpdateWindowsApp
{
    public static class OneWindow
    {
        // (And per version: a window from before an update still runs the old one, and must not stand in for the new one. The
        // version is kept from the first look, as an update changes the file under an open window.)
        static string version;
        public static string Name(string what)
        {
            if (version == null) version = App.Version();
            using (var sha = SHA256.Create())
                return @"Local\UpdateWindows-" + what + "-" + BitConverter.ToString(sha.ComputeHash(Encoding.UTF8.GetBytes(Path.GetFullPath(App.LogRoot).TrimEnd('\\').ToLowerInvariant() + "|" + version)), 0, 8).Replace("-", "");
        }
        // For the tests: another copy, another version.
        public static void Forget() { version = null; }

        // Who may use what this makes as administrator: your other programs, for the one that asks isn't.
        static IdentityReference[] Who()
        {
            using (WindowsIdentity me = WindowsIdentity.GetCurrent()) return new IdentityReference[] { me.User, new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid, null) };
        }

        public static EventWaitHandle NewSignal(string name, EventResetMode mode)
        {
            var access = new EventWaitHandleSecurity();
            foreach (IdentityReference who in Who()) access.AddAccessRule(new EventWaitHandleAccessRule(who, EventWaitHandleRights.Modify | EventWaitHandleRights.Synchronize | EventWaitHandleRights.ReadPermissions, AccessControlType.Allow));
            // (Making one that is there already wants more rights to it than anybody has: a window that opens again as administrator
            // comes while the one before it still has its own.)
            for (int i = 0; ; i++)
            {
                bool made;
                try { return new EventWaitHandle(false, mode, name, out made, access); }
                catch (UnauthorizedAccessException)
                {
                    EventWaitHandle there;
                    if (EventWaitHandle.TryOpenExisting(name, EventWaitHandleRights.Modify | EventWaitHandleRights.Synchronize, out there)) return there;
                    if (i == 3) throw;   // gone again in between: made anew
                }
            }
        }

        static Mutex mutex;
        public static bool Mine { get { return mutex != null; } }

        // Makes this process the one with the main window, unless another is. (Always from the thread with the windows: a lock is its.)
        public static bool Enter(int wait)
        {
            if (mutex != null) return true;
            var access = new MutexSecurity();
            foreach (IdentityReference who in Who()) access.AddAccessRule(new MutexAccessRule(who, MutexRights.Modify | MutexRights.Synchronize | MutexRights.ReadPermissions, AccessControlType.Allow));
            bool made, mine;
            Mutex m;
            try { m = new Mutex(false, Name("Main"), out made, access); }
            catch (UnauthorizedAccessException) { return false; }
            try { mine = m.WaitOne(wait); } catch (AbandonedMutexException) { mine = true; }   // the one before crashed: ours now
            if (mine) mutex = m; else m.Dispose();
            return mine;
        }

        public static void Exit()
        {
            if (mutex == null) return;
            try { mutex.ReleaseMutex(); } catch (ApplicationException) { }
            mutex.Dispose();
            mutex = null;
        }

        // What the last request asks for (Menu.Asked), and takes them all away. null: only come to the front.
        public static string Read(out MenuPick pick)
        {
            string text = "";
            var folder = new DirectoryInfo(Path.Combine(App.LogRoot, "state"));
            var files = new List<FileInfo>();
            try { if (folder.Exists) files.AddRange(folder.GetFiles("open-*.txt")); } catch (IOException) { } catch (UnauthorizedAccessException) { }
            files.Sort(delegate(FileInfo a, FileInfo b) { return a.LastWriteTimeUtc.CompareTo(b.LastWriteTimeUtc); });
            foreach (FileInfo f in files)
            {
                try
                {
                    // (One left by a program that was stopped is only cleared.)
                    if (f.Length < 4000 && f.LastWriteTimeUtc > DateTime.UtcNow.AddMinutes(-1)) text = File.ReadAllText(f.FullName);
                }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
                try { f.Delete(); } catch (IOException) { } catch (UnauthorizedAccessException) { }
            }
            return Menu.Asked(text, out pick);
        }

        [DllImport("user32.dll")] static extern bool IsWindowEnabled(IntPtr window);
        [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr window, int how);
        [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr window);
        [DllImport("user32.dll")] static extern IntPtr GetLastActivePopup(IntPtr window);

        // From when the window is on the screen: does what other starts ask for, until it closes.
        public static void Listen(Shell shell)
        {
            Window window = shell.Window;
            EventWaitHandle signal;
            try { signal = NewSignal(Name("Open"), EventResetMode.AutoReset); }
            catch (Exception e) { App.WriteError("Menu (another start)", e); return; }
            RegisteredWaitHandle wait = ThreadPool.RegisterWaitForSingleObject(signal, delegate { window.Dispatcher.BeginInvoke(new Action(delegate { Ui.Try("Menu (another start)", delegate { Receive(shell); }); })); }, null, -1, false);
            // Opened beside one that hung: it's the main one once that is gone.
            var again = new DispatcherTimer { Interval = TimeSpan.FromSeconds(5) };
            again.Tick += delegate { if (shell.Leaving || Enter(0)) again.Stop(); };
            if (!Enter(0)) again.Start();
            window.Closed += delegate { again.Stop(); wait.Unregister(null); signal.Dispose(); };
        }

        public static void Receive(Shell shell)
        {
            if (shell.Leaving) return;   // the other one waits until this is gone
            MenuPick pick;
            string key = Read(out pick);
            // Not while a message is open, or it's at work on something: then it only comes to the front.
            IntPtr handle = new WindowInteropHelper(shell.Window).Handle;
            Page top = shell.Pages.Top;
            bool free = IsWindowEnabled(handle) && !(top != null ? top.IsBusy : shell.Opening != null);
            if (shell.Window.WindowState == WindowState.Minimized) ShowWindow(handle, 9);   // SW_RESTORE
            if (!Ui.OffScreen) SetForegroundWindow(GetLastActivePopup(handle));
            if (key != null && free) shell.DoNext(key, pick, true);
        }
    }
}
