// Asking Windows for administrator rights, only when something needs them: the main window opens without. Then either this program
// does that one thing in a process of its own that is administrator, or the window makes way for one that is (HostWindow.AsAdmin).
//
// Never a helper that stays and does what a window without those rights tells it: any program of yours could tell it things, too.

using System;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Threading;
using System.Threading.Tasks;

namespace UpdateWindowsApp
{
    public static class AsAdmin
    {
        [DllImport("advapi32.dll", SetLastError = true)] static extern bool GetTokenInformation(IntPtr token, int what, out int value, int size, out int needed);
        [DllImport("user32.dll")] static extern bool AllowSetForegroundWindow(int processId);

        // Whether a Yes to Windows' question makes this same account administrator. Otherwise it asks for another account's
        // password, and that one has its own settings and reports: then the whole window opens as that one, from the start.
        public static Func<bool> SameAccount = delegate
        {
            int kind, needed;
            using (WindowsIdentity me = WindowsIdentity.GetCurrent())
                return App.IsAdmin() || (GetTokenInformation(me.Token, 18, out kind, 4, out needed) && kind == 3);   // TokenElevationType: limited
        };

        // Starts this program with these options as administrator; false when the answer to Windows' question was No. opens: true once
        // its window is on the screen; otherwise once it has ended. began: right after the Yes. Another one for the tests.
        public static Func<string[], bool, Action, Task<bool>> Start = Run;

        // For a try without the question: "open".
        public static string Verb = "runas";

        static async Task<bool> Run(string[] options, bool opens, Action began)
        {
            string signal = "UpdateWindows-" + Guid.NewGuid().ToString("N");
            var start = new ProcessStartInfo(Path.Combine(App.Root, App.Name + ".exe"), string.Join(" ", options) + (opens ? " -Splash " + signal : "")) { WorkingDirectory = App.Root, UseShellExecute = true, Verb = Verb };
            using (EventWaitHandle shown = OneWindow.NewSignal(@"Local\" + signal, EventResetMode.ManualReset))
            {
                Process p;
                try { p = await Task.Run(delegate { return Process.Start(start); }); }
                catch (Win32Exception e) { if (e.NativeErrorCode == 1223) return false; throw; }
                if (p == null) throw new InvalidOperationException("Windows didn't start it.");
                using (p)
                {
                    if (began != null) began();
                    if (opens) AllowSetForegroundWindow(p.Id);   // so its window comes in front
                    while (!p.HasExited)
                    {
                        if (opens && shown.WaitOne(0)) return true;
                        await Task.Delay(50);
                    }
                    if (opens && !shown.WaitOne(0)) throw new InvalidOperationException("It stopped before its window opened.");
                    return true;
                }
            }
        }

        // The options that open the main window at an entry, with what was picked there, where this one is (HostWindow.Place).
        public static string[] Options(MenuItem item, MenuPick pick, string place)
        {
            string packed = pick == null ? null : pick.Pack();
            string options = "-Window " + item.Action + (packed == null ? "" : " -Pick " + packed) + (place == null ? "" : " -Place " + place);
            return options.Split(' ');
        }
    }
}
