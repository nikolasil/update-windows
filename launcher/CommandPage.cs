// Runs one command without a terminal and shows what it prints: a page, or a window by itself.

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading.Tasks;
using System.Windows.Threading;

namespace UpdateWindowsApp
{
    // Well: it went well. GoesOn: it was closed before the end, and the command goes on without it.
    public class CommandResult { public bool Well, GoesOn; }

    public class CommandPage : OutputPage
    {
        // lead: a line about it. done: what to say when it went well. Nobody can answer a question it asks, so it gets none: the
        // command must not need any. onlyLooks: it changes nothing, so closing the page ends it, without asking. host null: a window.
        public static async Task<CommandResult> Show(IHost host, string title, string command, string lead, string done, bool onlyLooks)
        {
            var page = new CommandPage(title, lead, done, onlyLooks);
            // Shown first: in a window that is closing it isn't, and then nothing is started that nobody would see.
            Task shown = host == null ? PageWindow.Show(page) : host.Show(page);
            if (page.Host == null || page.IsGone) return new CommandResult();
            try { page.Start(command); }
            catch (Exception) { page.HasEnded = true; page.Forget(); page.Close(); throw; }
            await shown;
            page.Forget();
            return new CommandResult { Well = page.Well, GoesOn = !page.HasEnded };
        }

        public readonly string Log = Path.Combine(Path.GetTempPath(), "update-windows-" + Guid.NewGuid().ToString("N") + ".log");
        public Process Worker { get; private set; }
        public bool Well { get; private set; }
        readonly string done;
        readonly bool onlyLooks;
        DispatcherTimer timer;

        CommandPage(string title, string lead, string done, bool onlyLooks) : base(title, true, 2)
        {
            this.done = done; this.onlyLooks = onlyLooks;
            Head.Text = title; Lead.Text = lead ?? "";
        }

        void Start(string command)
        {
            File.WriteAllText(Log, "");
            // The script goes in as its input: a command line can't be longer than 32,767 characters.
            var worker = new Process
            {
                StartInfo = new ProcessStartInfo(PowerShellPath, "-NoProfile -NonInteractive -InputFormat None -ExecutionPolicy Bypass -Command \"& ([scriptblock]::Create([Text.Encoding]::Unicode.GetString([Convert]::FromBase64String([Console]::In.ReadToEnd()))))\"")
                { UseShellExecute = false, CreateNoWindow = true, RedirectStandardInput = true }
            };
            worker.Start();
            Worker = worker;
            worker.StandardInput.Write(Convert.ToBase64String(Encoding.Unicode.GetBytes(Script(command, Log))));
            worker.StandardInput.Close();   // a question it asks gets no answer, instead of waiting for one for ever
        }

        public static string PowerShellPath { get { return Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe"); } }

        // The script a command runs in: what it prints goes to log as it comes, and errors count (exit code 1). The same as
        // New-CommandScript in lib\WindowData.ps1 (a test compares them).
        public static string Script(string command, string log)
        {
            return @"$ProgressPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
$log = New-Object IO.StreamWriter '{LOG}', $false, (New-Object Text.UTF8Encoding $false)
$log.AutoFlush = $true
$bad = $false; $part = ''; $global:LASTEXITCODE = 0
try {
    & {
{COMMAND}
    } *>&1 | ForEach-Object {
        if ($_ -is [Management.Automation.ErrorRecord]) {
            if (""$($_.FullyQualifiedErrorId)"" -notlike 'NativeCommandError*') { $bad = $true }
            ""$($_.Exception.Message)""
        } elseif ($_ -is [Management.Automation.InformationRecord] -and $_.MessageData -is [Management.Automation.HostInformationMessage]) {
            # Write-Host -NoNewline: what comes next is on the same line.
            $part += ""$($_.MessageData.Message)""
            if (-not $_.MessageData.NoNewLine) { $part; $part = '' }
        } else { $_ }
    } | Out-String -Stream -Width 220 | ForEach-Object { $log.WriteLine(""$_"".TrimEnd()) }
} catch { $bad = $true; $log.WriteLine(""$_"") }
if ($part) { $log.WriteLine($part) }
if ($LASTEXITCODE) { $bad = $true; $log.WriteLine(""(It ended with code $LASTEXITCODE.)"") }
$log.Dispose()
exit [int]$bad".Replace("{LOG}", Quoted(log)).Replace("{COMMAND}", command);
        }

        // A text for between single quotes. (Curly ones end it too in PowerShell.)
        public static string Quoted(string text) { return System.Text.RegularExpressions.Regex.Replace(text, "['\u2018-\u201B]", "$0$0"); }

        public override Task Opened()
        {
            timer = Every(0.3, "Command window", delegate { Look(); return Done; });
            return Done;
        }

        void Look()
        {
            if (HasEnded || Worker == null) return;
            bool gone = Worker.HasExited;   // before reading, so nothing written last is missed
            Follow(Log);
            if (!gone) return;
            while (Follow(Log)) { }
            HasEnded = true;
            timer.Stop();
            Well = Worker.ExitCode == 0;
            if (onlyLooks) Text.ScrollToHome();   // to read from the top
            if (Well) { SetMark('\uEC61', "Good"); Lead.Text = done; }
            else { SetMark('\uEA39', "Bad"); Lead.Text = "That didn't go well. What it said is below."; }
        }

        public override async Task<bool> MayClose()
        {
            if (HasEnded || onlyLooks) return true;
            string ask = (Alone ? "Close this window?" : "Leave this page?") + "\n\nIt isn't finished yet. It goes on by itself, but you won't see how it ends.";
            return await Ask(ask, Alone ? "Close" : "Leave") == "Yes";
        }

        public override void Closed()
        {
            if (HasEnded || !onlyLooks || Worker == null) return;
            // Ends the command, with what it started.
            HasEnded = true;
            Processes.EndTree(Worker);
        }

        // The file with what it printed goes, once the command doesn't write to it any more.
        void Forget()
        {
            Action clean = delegate { try { File.Delete(Log); } catch (IOException) { } catch (UnauthorizedAccessException) { } };
            if (HasEnded) { clean(); if (Worker != null) Worker.Dispose(); return; }
            Worker.Exited += delegate { clean(); };
            Worker.EnableRaisingEvents = true;   // (Also when it has ended meanwhile.)
        }
    }

    static class Processes
    {
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct Entry
        {
            public int Size, Usage, Id; public IntPtr Heap; public int Module, Threads, Parent, Priority, Flags;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string File;
        }
        [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr CreateToolhelp32Snapshot(int flags, int process);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool Process32FirstW(IntPtr snapshot, ref Entry entry);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool Process32NextW(IntPtr snapshot, ref Entry entry);
        [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);

        // Ends a program and everything it started (as Stop-ChildProcesses in lib\Runner.ps1), without its console.
        public static void EndTree(Process top)
        {
            try
            {
                if (top.HasExited) return;
                var tree = new List<KeyValuePair<int, DateTime>> { new KeyValuePair<int, DateTime>(top.Id, top.StartTime) };
                List<Entry> all = All();
                for (int i = 0; i < tree.Count; i++)
                    foreach (Entry e in all)
                    {
                        if (e.Parent != tree[i].Key || e.Id == 0 || tree.Exists(delegate(KeyValuePair<int, DateTime> t) { return t.Key == e.Id; })) continue;
                        try
                        {
                            using (Process p = Process.GetProcessById(e.Id))
                            {
                                // Windows gives ids out again: a process older than its "parent" was started by one long gone, and isn't ours.
                                DateTime started = p.StartTime;
                                if (started < tree[i].Value) continue;
                                tree.Add(new KeyValuePair<int, DateTime>(e.Id, started));
                                if (!e.File.Equals("conhost.exe", StringComparison.OrdinalIgnoreCase) && !e.File.Equals("OpenConsole.exe", StringComparison.OrdinalIgnoreCase)) p.Kill();
                            }
                        }
                        catch (Exception) { }   // it has just ended
                    }
                top.Kill();
                top.WaitForExit(2000);
            }
            catch (InvalidOperationException) { }
            catch (System.ComponentModel.Win32Exception) { }
        }

        static List<Entry> All()
        {
            var all = new List<Entry>();
            IntPtr snapshot = CreateToolhelp32Snapshot(2, 0);   // the processes
            if (snapshot == new IntPtr(-1)) return all;
            try
            {
                var e = new Entry { Size = Marshal.SizeOf(typeof(Entry)) };
                for (bool more = Process32FirstW(snapshot, ref e); more; more = Process32NextW(snapshot, ref e)) all.Add(e);
            }
            finally { CloseHandle(snapshot); }
            return all;
        }
    }
}
