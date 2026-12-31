// The window that shows a run while it goes on. The run itself is a hidden PowerShell with update.ps1, so no terminal opens, and
// closing the window doesn't stop it. It writes where it is to state\run-view.json (RunView.cs) and what it prints to its
// transcript; the window follows both. So it can also show a run started elsewhere, like a scheduled one. No PowerShell in here.

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Shell;
using System.Windows.Threading;

namespace UpdateWindowsApp
{
    public static class RunWindow
    {
        // Starts a run with options ("-Only", "Disk cleanup"...) and shows it. Null, or a run going on: shows that one. Ends when the
        // window is closed.
        public static Task Open(string[] options) { return PageWindow.Show(new RunPage(options)); }

        // ----- What it does outside (others for the tests) -----

        // Starts update.ps1 hidden, with these arguments for powershell.exe.
        public static Func<string, Process> StartRun = delegate(string arguments)
        {
            Process p = Process.Start(new ProcessStartInfo(CommandPage.PowerShellPath, arguments) { UseShellExecute = true, WindowStyle = ProcessWindowStyle.Hidden });
            IntPtr keep = p.Handle;   // keeps its exit code readable
            return p;
        };

        // Windows' shutdown command; gives its exit code (0: it worked).
        public static Func<string, int> Shutdown = delegate(string options)
        {
            using (Process p = Process.Start(new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, "shutdown.exe"), options) { UseShellExecute = false, CreateNoWindow = true })) { p.WaitForExit(); return p.ExitCode; }
        };

        public static string Arguments(string[] options)
        {
            string line = "-NoProfile -ExecutionPolicy Bypass -File \"" + Path.Combine(App.Root, "update.ps1") + "\" -Windowed";
            foreach (string o in options) if (!string.IsNullOrEmpty(o)) line += " " + (Regex.IsMatch(o, @"^-\w+$") ? o : "\"" + o.Replace("\"", "").TrimEnd('\\') + "\"");
            return line;
        }

        // Whether the run installs a new version of this program once it's done (Test-AppInstalling in lib\helpers\App.ps1).
        public static bool Installing(Process worker)
        {
            string folder = Path.Combine(App.Root, "updates");
            if (!File.Exists(Path.Combine(App.Root, "installed.txt")) || !Directory.Exists(folder)) return false;
            Version now, next = null;
            string[] files = Directory.GetFiles(folder, "UpdateWindows-Setup-*.exe");
            if (files.Length == 0) return false;
            Array.Sort(files, StringComparer.OrdinalIgnoreCase);
            Match m = Regex.Match(Path.GetFileNameWithoutExtension(files[files.Length - 1]), @"-(\d+\.\d+\.\d+)$");
            if (!m.Success || !Version.TryParse(m.Groups[1].Value, out next) || !Version.TryParse(App.Version().TrimStart('v'), out now) || next <= now) return false;
            if (worker != null && !worker.HasExited) return true;
            return Array.Exists(Process.GetProcesses(), delegate(Process p) { using (p) return p.ProcessName.StartsWith("UpdateWindows-Setup-", StringComparison.OrdinalIgnoreCase); });
        }

        public const string RestartQuestion = "Restart the PC now? Save your work in other apps first.", NoRestart = "Windows didn't restart. Restart it from the Start menu.";
        // Restarts it in a moment; false: Windows won't.
        public static async Task<bool> RestartPc()
        {
            // One planned already (RestartWhenNeeded = 'auto') would be in the way.
            return await Task.Run(delegate { Shutdown("/a"); return Shutdown("/r /t 5 /d p:2:17 /c \"Restarting to finish installing updates.\""); }) == 0;
        }

        // What each step does, in a few words: $StepHelp in lib\WindowData.ps1, the only place that has them.
        static Dictionary<string, string> help;
        public static string StepHelp(string step)
        {
            if (help == null)
            {
                help = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
                string all = Files.Text(Path.Combine(App.Root, @"lib\WindowData.ps1")) ?? "";
                int from = all.IndexOf("$StepHelp = @{", StringComparison.Ordinal), to = from < 0 ? -1 : all.IndexOf("\n}", from, StringComparison.Ordinal);
                if (to > 0) foreach (Match m in Regex.Matches(all.Substring(from, to - from), @"^ +'([^']+)' *= *(['""])(.*)\2\r?$", RegexOptions.Multiline)) help[m.Groups[1].Value] = m.Groups[3].Value;
            }
            string words;
            return help.TryGetValue(step.StartsWith("pip (", StringComparison.OrdinalIgnoreCase) ? "pip" : step, out words) ? words : "";
        }
    }

    public class RunPage : OutputPage
    {
        class StepRow { public Grid Root; public TextBlock Icon, Name, Note; public Viewbox Spinner; public string Look; }

        public readonly Button DetailsButton, StopButton, RestartButton, KeepButton, ReportButton;
        public Process Worker { get; private set; }
        readonly Dictionary<string, StepRow> rows = new Dictionary<string, StepRow>(StringComparer.OrdinalIgnoreCase);
        readonly Exception didntStart;
        RunView view;               // the last one of this run
        DateTime stamp;
        string report;
        DispatcherTimer timer;

        // options null: only shows the run going on.
        public RunPage(string[] options) : base("Run", false, 0)
        {
            Width = 860; Height = 680;
            Head.Text = "Getting ready";
            Lead.Text = "Starting the run...";
            Note.Text = "You can use the PC meanwhile, but an app may close while it's updated. You can also close this window: the run goes on without it.";
            DetailsButton = AddButton("Show details"); StopButton = AddButton("Stop the run"); RestartButton = AddButton("Restart now...");
            KeepButton = AddButton("Don't restart now"); ReportButton = AddButton("Open the report", true);
            RestartButton.Visibility = KeepButton.Visibility = ReportButton.Visibility = Visibility.Collapsed;
            Ui.On(DetailsButton, "Run window", delegate { bool on = Text.Visibility != Visibility.Visible; ShowText(on); DetailsButton.Content = on ? "Show the steps" : "Show details"; });
            Ui.On(StopButton, "Run window", (Func<Task>)Stop);
            Ui.On(RestartButton, "Run window", (Func<Task>)Restart);
            Ui.On(KeepButton, "Run window", (Func<Task>)Keep);
            // Only a page: where it is comes from files that any program of yours can change.
            Ui.On(ReportButton, "Run window", delegate { if (Regex.IsMatch(report ?? "", @"\.html?$", RegexOptions.IgnoreCase) && File.Exists(report)) App.Open(report); });
            if (options == null || Runs.Going()) return;
            // (Not waited for the window: loading PowerShell takes longer.)
            try { Worker = RunWindow.StartRun(RunWindow.Arguments(options)); } catch (Exception e) { didntStart = e; }
        }

        public override Task Opened()
        {
            if (didntStart != null)
            {
                Finish(new RunView { Outcome = "broken", Messages = "It couldn't be started: " + didntStart.Message });
                App.WriteError("Run window", didntStart);
                return Done;
            }
            if (Alone) Window.TaskbarItemInfo = new TaskbarItemInfo { ProgressState = TaskbarItemProgressState.Indeterminate };
            timer = Every(0.4, "Run window", delegate { Look(); return Done; });
            Look();
            return Done;
        }

        public override void Closed() { if (Worker != null) Worker.Dispose(); }

        // One look at the run: what it wrote since the last one, and whether it ended.
        public void Look()
        {
            if (HasEnded)
            {
                // What it still prints after it said how it went.
                bool over = Worker != null ? Worker.HasExited : !Runs.Going();
                if (!Follow(view != null ? view.Log : null) && over && timer != null) timer.Stop();
                return;
            }
            // Nobody sees it: less often.
            if (timer != null) timer.Interval = TimeSpan.FromSeconds(Window.WindowState == WindowState.Minimized ? 2 : 0.4);
            bool gone = Worker != null ? Worker.HasExited : !Runs.Going();   // before reading, so nothing written last is missed
            DateTime now = File.GetLastWriteTimeUtc(RunView.FilePath);
            // Nothing new said since the last look: only what it printed.
            if (!gone && view != null && now == stamp) { Follow(view.Log); return; }
            RunView read = RunView.Read();
            stamp = read != null ? now : DateTime.MinValue;   // one that couldn't be read is read again
            // Only the run this window started; one left by an earlier run doesn't count.
            if (read != null && Worker != null && read.Process != Worker.Id) read = null;
            // Nor does one that is over while another run is just starting.
            if (!gone && Worker == null && read != null && read.Done && (view == null || view.Process != read.Process) && !Runs.Alive(read.Process)) { stamp = DateTime.MinValue; return; }
            if (read != null) { view = read; Follow(read.Log); }
            if (gone && (read == null || !read.Done))
            {
                // Another run got in just before: show that one instead.
                if (Worker != null && view == null && Runs.Going()) { Worker.Dispose(); Worker = null; return; }
                read = view ?? new RunView();
                read.Outcome = Worker == null && view == null ? "none" : "broken"; read.Report = ""; read.Restart = false; read.Health = "";
                read.Messages = "It was ended from outside, or something went wrong before it could finish.";
                read.Done = true;
            }
            if (read != null) Fill(read);
        }

        // ----- What it shows -----

        void Finish(RunView v) { v.Done = true; Fill(v); }

        public void Fill(RunView v)
        {
            foreach (RunStep s in v.Steps) SetRow(s, v.Kind);
            ShowRunning(v);
            int ended = v.Steps.FindAll(delegate(RunStep s) { return s.State != "waiting" && s.State != "running"; }).Count;
            Progress.Maximum = Math.Max(1, v.Steps.Count); Progress.Value = ended;
            TaskbarItemInfo bar = Alone && Window != null ? Window.TaskbarItemInfo : null;
            if (v.Done)
            {
                Ending end = End(v);
                Head.Text = end.Head; Lead.Text = end.Lead;
                SetMark(end.Icon, end.Tone);
                PutFirst(v.Steps.FindAll(delegate(RunStep s) { return Failed(s) || Warned(s); }), v.Steps.Count);
                Progress.Visibility = Visibility.Collapsed;
                Note.Text = v.Report != "" ? "The report has all of it: what changed, what to look at, and how long each step took." : "";
                StopButton.Visibility = Visibility.Collapsed;
                report = v.Report;
                ReportButton.Visibility = v.Report != "" ? Visibility.Visible : Visibility.Collapsed;
                RestartButton.Visibility = v.Restart ? Visibility.Visible : Visibility.Collapsed;
                KeepButton.Visibility = v.Restart && OwnSettings.Word("RestartWhenNeeded", "never", "auto", "ask", "never").Equals("auto", StringComparison.OrdinalIgnoreCase) ? Visibility.Visible : Visibility.Collapsed;
                if (bar != null) { bar.ProgressState = end.Tone == "Bad" ? TaskbarItemProgressState.Error : TaskbarItemProgressState.None; bar.ProgressValue = 1; }
                HasEnded = true;
                return;
            }
            if (bar != null && v.Steps.Count > 0) { bar.ProgressState = TaskbarItemProgressState.Normal; bar.ProgressValue = (double)ended / v.Steps.Count; }
            List<RunStep> now = v.Steps.FindAll(delegate(RunStep s) { return s.State == "running"; });
            Ui.Live(Head, v.Kind == "check" ? "Checking for updates" : v.Steps.Count == 1 ? "Running: " + v.Steps[0].Name : "Updating this PC");
            string about = now.Count == 1 ? RunWindow.StepHelp(now[0].Name).TrimEnd('.') : "";
            Lead.Text = now.Count == 0 ? v.Phase : ended + " of " + v.Steps.Count + " steps done. Now: " + Some(now) + "." + (about != "" ? " " + about + "." : "");
            double left = v.Kind == "run" && v.Steps.Count > 1 && now.Count > 0 ? Left(v) : -1;
            if (left >= 0) Lead.Text = Lead.Text.Replace(" steps done. ", " steps done, about " + Ui.Count(Math.Max(1, (int)Math.Round(left)), "minute") + " left. ");
        }

        static string Names(List<RunStep> steps) { return string.Join(", ", steps.ConvertAll(delegate(RunStep s) { return s.Name; })); }
        // The first few: many steps can run at the same time.
        static string Some(List<RunStep> steps) { return steps.Count <= 4 ? Names(steps) : Names(steps.GetRange(0, 3)) + " and " + (steps.Count - 3) + " more"; }
        static bool Failed(RunStep s) { return s.State.StartsWith("FAILED", StringComparison.OrdinalIgnoreCase); }
        static bool Warned(RunStep s) { return s.State.IndexOf("warn", StringComparison.OrdinalIgnoreCase) >= 0; }
        static bool Available(RunStep s) { return s.Note.IndexOf("available", StringComparison.OrdinalIgnoreCase) >= 0; }

        public class Ending
        {
            public readonly string Head, Lead, Tone;
            public readonly char Icon;
            public Ending(string head, string lead, char icon, string tone) { Head = head; Lead = lead.Trim(); Icon = icon; Tone = tone; }
        }

        // The end of a run in words.
        public static Ending End(RunView v)
        {
            List<RunStep> failed = v.Steps.FindAll(Failed), warned = v.Steps.FindAll(Warned);
            switch (v.Outcome)
            {
                case "cancelled": return new Ending("The run didn't start", v.Messages + " Nothing was changed.", '\uE7BA', "Warning");
                case "none": return new Ending("No run is going on", "Update everything, in Home, starts one.", '\uE946', "Text2");
                case "broken": return new Ending("The run ended too early", v.Messages + " The details may say why.", '\uEA39', "Bad");
                case "stopped": return new Ending("Stopped", "The steps that were done stay done; the rest were not run. " + v.Messages, '\uE7BA', "Warning");
            }
            if (v.Kind == "check")
            {
                List<RunStep> have = v.Steps.FindAll(Available);
                if (have.Count > 0) return new Ending("There are updates", Names(have) + ". Nothing was installed: Update everything does that.", '\uE896', "Accent");
                if (failed.Count == 0 && warned.Count == 0) return new Ending("Everything checked is up to date", "Nothing was installed.", '\uEC61', "Good");
            }
            string more = " " + (v.Health != "" ? "PC health: " + v.Health + " out of 100. " : "") + v.Messages + (v.Restart ? " Restart the PC to finish installing updates." : "");
            Func<string, string> lead = delegate(string first) { return Regex.Replace(first + more, @"\s+", " "); };
            return failed.Count > 0 ? new Ending("Finished, but " + Ui.Count(failed.Count, "step") + " failed", lead("What failed: " + Names(failed) + "."), '\uEA39', "Bad")
                 : warned.Count > 0 ? new Ending("Finished", lead("Worth a look: " + Names(warned) + "."), '\uE7BA', "Warning")
                 : new Ending("Finished", lead("Everything went well."), '\uEC61', "Good");
        }

        // At the end, what needs a look goes on top, with all of its note to read.
        void PutFirst(List<RunStep> steps, int of)
        {
            steps.Sort(delegate(RunStep a, RunStep b) { return Failed(b).CompareTo(Failed(a)); });
            if (steps.Count == 0) return;
            for (int i = 0; i < steps.Count; i++)
            {
                StepRow row = rows[steps[i].Name];
                Steps.Children.Remove(row.Root); Steps.Children.Insert(i, row.Root);
                row.Note.TextWrapping = TextWrapping.Wrap; row.Note.TextTrimming = TextTrimming.None; row.Note.Margin = new Thickness(0, 4, 0, 4);
            }
            if (steps.Count < of) rows[steps[steps.Count - 1].Name].Root.Margin = new Thickness(0, 0, 0, 12);
            Scroll.ScrollToTop();
        }

        // The minutes left, from what each step usually takes; -1: not known. Steps run side by side: what counts is the one after
        // which the run takes longest (Rest). Without that (runs of before 1.11.0), all of them one after another.
        readonly Dictionary<string, DateTime> began = new Dictionary<string, DateTime>(StringComparer.OrdinalIgnoreCase);
        public static Func<DateTime> Now = delegate { return DateTime.UtcNow; };
        double Left(RunView v)
        {
            bool beside = v.Steps.Exists(delegate(RunStep s) { return s.Rest >= 0; });
            double left = 0, most = 0;
            int known = 0;
            foreach (RunStep s in v.Steps)
            {
                if (s.Usual >= 0) known++;
                DateTime at;
                double own = 0;
                if (s.State == "running")
                {
                    if (!began.TryGetValue(s.Name, out at)) began[s.Name] = at = Now();
                    own = Math.Max(0, s.Usual - (Now() - at).TotalMinutes);
                }
                else if (s.State == "waiting") own = Math.Max(0, s.Usual);
                else continue;
                left += own;
                most = Math.Max(most, own + s.Rest);
            }
            return known * 2 > v.Steps.Count ? (beside ? most + 0.2 : left + 1) : -1;   // (and then what changed, and the report)
        }

        // A step's row; made once, then only changed.
        void SetRow(RunStep s, string kind)
        {
            StepRow row;
            string look = s.State + "|" + s.Note;
            if (!rows.TryGetValue(s.Name, out row)) rows[s.Name] = row = NewRow(s.Name);
            if (row.Look == look) return;
            row.Look = look;
            bool running = s.State == "running", waiting = s.State == "waiting", skipped = s.State == "skipped";
            string icon, tone, said;
            if (waiting) { icon = "\uEA3A"; tone = "Text2"; said = "Waiting"; }
            else if (running) { icon = ""; tone = "Accent"; said = "Running"; }
            else if (skipped) { icon = "\uE738"; tone = "Text2"; said = "Skipped"; }
            else if (Failed(s)) { icon = "\uEA39"; tone = "Bad"; said = "Failed"; }
            else if (Warned(s)) { icon = "\uE7BA"; tone = "Warning"; said = "Done, with warnings"; }
            else if (kind == "check" && Available(s)) { icon = "\uE896"; tone = "Accent"; said = "Done"; }
            else { icon = "\uE73E"; tone = "Good"; said = "Done"; }
            row.Icon.Text = icon;
            Theme.Set(row.Icon, TextBlock.ForegroundProperty, tone);
            AutomationProperties.SetName(row.Icon, said);   // its icon in words, for a screen reader
            if (row.Spinner != null) { row.Root.Children.Remove(row.Spinner); row.Spinner = null; }
            if (running)
            {
                row.Spinner = Ui.Spinner(16);
                row.Spinner.HorizontalAlignment = HorizontalAlignment.Left;
                row.Root.Children.Add(row.Spinner);
            }
            row.Name.Opacity = waiting || skipped ? 0.65 : 1;
            string how = Failed(s) ? "Failed" + s.State.Substring(6) : running ? "Working on it..." : "";
            row.Note.Text = how != "" && s.Note != "" ? how + " - " + s.Note : how + s.Note;
            row.Note.ToolTip = row.Note.Text != "" ? row.Note.Text : null;
        }

        // Another step started: what runs now comes into view, the first of them for sure. Not while the mouse is on the list.
        string shown = "";
        void ShowRunning(RunView v)
        {
            List<RunStep> now = v.Steps.FindAll(delegate(RunStep s) { return s.State == "running"; });
            string names = Names(now);
            if (v.Done || names == shown) return;
            shown = names;
            if (now.Count == 0 || Steps.IsMouseOver || !rows[now[0].Name].Root.IsLoaded) return;
            rows[now[now.Count - 1].Name].Root.BringIntoView();
            rows[now[0].Name].Root.BringIntoView();
        }

        StepRow NewRow(string name)
        {
            var row = new StepRow { Root = new Grid { MinHeight = 30 }, Icon = Ui.Icon('\0', 14), Name = Ui.Text(name), Note = Ui.Text("", "Caption") };
            foreach (GridLength w in new[] { new GridLength(32), new GridLength(230), new GridLength(1, GridUnitType.Star) }) row.Root.ColumnDefinitions.Add(new ColumnDefinition { Width = w });
            row.Name.Margin = new Thickness(0, 0, 12, 0);
            int column = 0;
            foreach (TextBlock t in new[] { row.Icon, row.Name, row.Note })
            {
                t.VerticalAlignment = VerticalAlignment.Center;
                if (column > 0) { t.TextTrimming = TextTrimming.CharacterEllipsis; t.TextWrapping = TextWrapping.NoWrap; }
                Grid.SetColumn(t, column++);
                row.Root.Children.Add(t);
            }
            row.Note.ClearValue(TextBlock.TextWrappingProperty);
            string about = RunWindow.StepHelp(name);
            if (about != "") row.Name.ToolTip = about;
            Steps.Children.Add(row.Root);
            return row;
        }

        // ----- Its buttons -----

        // The words of Stop in MenuActions.cs, and for several steps at once.
        async Task Stop()
        {
            if (!Runs.Going()) return;
            RunProgress p = new StatusReader().Read(false).Progress;
            string now = p == null ? "" : "It's on " + Words.Progress(p, DateTime.Now) + ". ";
            int running = view == null ? 0 : view.Steps.FindAll(delegate(RunStep s) { return s.State == "running"; }).Count;
            string stops = running > 1 ? "The " + running + " steps going on now are stopped where they are, so what they were installing may be half done, and the others are not run."
                                       : "That step is stopped where it is, so what it was installing may be half done, and the steps after it are not run.";
            if (await Ask("Stop the run?\n\n" + now + stops + " What is already updated stays. Run it again later for the rest.", "Stop the run", null, null, "Warning") != "Yes") return;
            if (!Runs.Going()) return;   // it ended meanwhile
            Runs.AskToStop();
            StopButton.IsEnabled = false; StopButton.Content = "Stopping...";
        }

        async Task Restart()
        {
            if (RunWindow.Installing(Worker)) { await Say("Update Windows is installing its own new version. Press this again in a minute."); return; }
            if (await Ask(RunWindow.RestartQuestion, "Restart", null, null, "Warning") != "Yes") return;
            if (!await RunWindow.RestartPc()) await Say(RunWindow.NoRestart);
        }

        async Task Keep()
        {
            if (await Task.Run(delegate { return RunWindow.Shutdown("/a"); }) != 0) { await Say("No restart is planned right now. If Windows says it restarts in a moment, press this again."); return; }
            KeepButton.Visibility = Visibility.Collapsed;
            await Say("The PC stays on. Restart it yourself when it suits you: the updates finish then.");
        }
    }

    // One setting without PowerShell, from both files as Read-Settings (lib\Session.ps1) puts them together: yours counts, unless it
    // can't be read or isn't a value it can have.
    static class OwnSettings
    {
        public static string Text(string name, string otherwise, Func<string, bool> can)
        {
            foreach (string file in new[] { Path.Combine(Path.GetDirectoryName(App.LogRoot), "settings.local.psd1"), Path.Combine(App.Root, "settings.psd1") })
            {
                List<string> words = SettingsFile.Words(Files.Text(file), name);
                if (words != null && words.Count == 1 && can(words[0])) return words[0];
            }
            return otherwise;
        }
        public static string Word(string name, string otherwise, params string[] choices)
        {
            return Text(name, otherwise, delegate(string v) { return Array.Exists(choices, delegate(string c) { return c.Equals(v, StringComparison.OrdinalIgnoreCase); }); });
        }
    }
}
