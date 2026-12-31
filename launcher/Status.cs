// How the last run went, how the PC is, and how far a run going on is: read from the logs that update.ps1 writes.

using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

namespace UpdateWindowsApp
{
    // A line of history.csv (only what is used here).
    public class RunRow { public string Run, Step, Status, Note; }

    // update-logs\state\progress.json.
    public class RunProgress { public string Step; public int Number, Total, Others; public DateTime StepStarted; }   // Others: how many more go on beside it

    // Everything the icon and its panel show.
    public class Status
    {
        public bool Running;            // an update run is going on
        public bool Stopping;           // and was asked to stop
        public RunProgress Progress;    // of that run, or null
        public int? Health;             // the last saved score, 0-100
        public List<RunRow> Last = new List<RunRow>();   // the newest run's steps

        // Only when asked for with the panel:
        public string LastRun;          // "2026-12-28 17:27", or null
        public string LastResult;       // "all OK", "1 failed, 2 with warnings", "no runs yet"
        public List<RunRow> Problems = new List<RunRow>();   // each step's newest result of the last 30 days that wasn't OK
        public bool SecurityUnchecked;  // Get-UncheckedAreas has 'Security'
        public bool? ScheduleOn;        // null: Windows doesn't say
        public DateTime? NextRun;
        public string Report;           // the newest report's file, or null
        public string HistoryPage;      // History.html's file, or null
        public bool Admin, SignIn;      // this program is administrator; the icon starts at sign-in
    }

    // Reads it. Keeps the history until history.csv changes: this is asked every few seconds.
    public class StatusReader
    {
        // The scheduled runs' task ($TaskName in lib\Session.ps1), and the shortcut that starts the icon at sign-in.
        public string TaskName = "Update Windows (update-windows)";
        public string Shortcut = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Startup), "Update Windows tray.lnk");

        // The checks of the health score's Security area ($HealthAreas in lib\Trends.ps1).
        static readonly string[] SecuritySteps = { "Security status", "Defender definitions", "Defender scan", "Certificates and passwords", "Windows Update" };

        string historyStamp, settingsStamp;
        List<RunRow> last = new List<RunRow>(), problems = new List<RunRow>();
        bool securityKnown, securityOff;   // one of its checks ran lately; the settings leave them all out
        bool? scheduleOn;
        DateTime? nextRun, scheduleAt;

        public Status Read(bool panel)
        {
            TimeZoneInfo.ClearCachedData();   // this runs for weeks: a laptop may travel meanwhile
            ReadHistory();
            var s = new Status { Running = Runs.Going(), Last = last };
            if (s.Running) s.Progress = ReadProgress();
            Dictionary<string, string> health = Json.Read(Files.Text(Path.Combine(App.LogRoot, @"state\health.json")));
            s.Health = Json.Number(health, "Score");
            if (!panel) return s;

            int failed = 0, warned = 0;
            foreach (RunRow r in last) { if (Words.Failed(r)) failed++; if (Words.Warned(r)) warned++; }
            if (last.Count > 0) s.LastRun = last[0].Run;
            s.LastResult = last.Count == 0 ? "no runs yet" : failed > 0 ? failed + " failed" + (warned > 0 ? ", " + warned + " with warnings" : "") : warned > 0 ? warned + " with warnings" : "all OK";
            s.Problems = problems;
            if (!securityKnown) { ReadSettings(); s.SecurityUnchecked = !securityOff; }
            if (scheduleAt == null || Math.Abs((DateTime.Now - scheduleAt.Value).TotalSeconds) >= 30) { ReadSchedule(); scheduleAt = DateTime.Now; }
            s.ScheduleOn = scheduleOn; s.NextRun = nextRun;
            s.Stopping = s.Running && File.Exists(Runs.StopPath);
            s.Report = NewestReport(Path.Combine(App.LogRoot, "Report"));
            string page = Path.Combine(App.LogRoot, "History.html");
            if (File.Exists(page)) s.HistoryPage = page;
            s.Admin = App.IsAdmin(); s.SignIn = File.Exists(Shortcut);
            return s;
        }

        void ReadHistory()
        {
            string path = Path.Combine(App.LogRoot, "history.csv");
            // (The day too: what is of the last 30 days changes with it.)
            string stamp = Files.Stamp(path) + " " + DateTime.Today.Ticks;
            if (stamp == historyStamp) return;
            var rows = new List<RunRow>();
            var newest = new Dictionary<string, RunRow>(StringComparer.OrdinalIgnoreCase);
            try
            {
                if (File.Exists(path)) Load(path, rows, newest);
            }
            catch (IOException) { return; }   // what was known stays, and it's read again next time
            catch (UnauthorizedAccessException) { return; }

            string from = Words.RunTime(DateTime.Now.AddDays(-30)).Substring(0, 10);
            var wrong = new List<RunRow>();
            foreach (RunRow r in newest.Values)
                if (string.CompareOrdinal(r.Run, from) >= 0 && !r.Status.Equals("OK", StringComparison.OrdinalIgnoreCase)) wrong.Add(r);
            wrong.Sort(delegate(RunRow a, RunRow b) { return string.Compare(a.Step, b.Step, StringComparison.CurrentCultureIgnoreCase); });
            securityKnown = false;
            foreach (string step in SecuritySteps)
            {
                RunRow r;
                if (newest.TryGetValue(step, out r) && string.CompareOrdinal(r.Run, from) >= 0 && r.Status.Length > 0) securityKnown = true;
            }
            last = rows; problems = wrong; historyStamp = stamp;
        }

        // The newest run's rows and each step's newest row (of two with the same time, the later one); no more is kept.
        internal static void Load(string path, List<RunRow> rows, Dictionary<string, RunRow> newest)
        {
            using (StreamReader file = Files.Open(path, Encoding.UTF8))
            {
                var csv = new Csv(file);
                var names = new List<string>();
                if (!csv.Next(names)) return;
                int run = Find(names, "Run"), step = Find(names, "Step"), status = Find(names, "Status"), note = Find(names, "Note");
                if (run < 0) return;
                var f = new List<string>();
                while (csv.Next(f))
                {
                    string when = run < f.Count ? Words.RepairRunTime(f[run]) : null;
                    if (when == null) continue;
                    var r = new RunRow { Run = when, Step = At(f, step), Status = At(f, status), Note = At(f, note) };
                    int order = rows.Count == 0 ? 1 : string.CompareOrdinal(when, rows[0].Run);
                    if (order > 0) rows.Clear();
                    if (order >= 0) rows.Add(r);
                    RunRow was;
                    if (!newest.TryGetValue(r.Step, out was) || string.CompareOrdinal(when, was.Run) >= 0) newest[r.Step] = r;
                }
            }
        }
        internal static int Find(List<string> names, string name) { return names.FindIndex(delegate(string n) { return n.Equals(name, StringComparison.OrdinalIgnoreCase); }); }
        internal static string At(List<string> fields, int i) { return i >= 0 && i < fields.Count ? fields[i] : ""; }

        internal static RunProgress ReadProgress()
        {
            string path = Path.Combine(App.LogRoot, @"state\progress.json");
            Dictionary<string, string> p = Json.Read(Files.Text(path));
            string step, started; DateTime at;
            if (p == null || !p.TryGetValue("Step", out step) || step == null) return null;
            p.TryGetValue("StepStarted", out started);
            // The file is written when a step starts, so its own time does it too.
            if (!DateTime.TryParse(started, CultureInfo.InvariantCulture, DateTimeStyles.None, out at)) at = File.GetLastWriteTime(path);
            return new RunProgress { Step = step, Number = Json.Number(p, "Number") ?? 0, Total = Json.Number(p, "Total") ?? 0, Others = Json.Number(p, "Others") ?? 0, StepStarted = at };
        }

        // Whether DisabledSteps has all of the Security area's checks, from both settings files as Read-Settings
        // (lib\Session.ps1) puts them together: yours counts, unless it can't be read.
        void ReadSettings()
        {
            string shared = Path.Combine(App.Root, "settings.psd1"), own = Path.Combine(Path.GetDirectoryName(App.LogRoot), "settings.local.psd1");
            string stamp = Files.Stamp(shared) + " " + Files.Stamp(own);
            if (stamp == settingsStamp) return;
            string sharedText = Files.Text(shared), ownText = Files.Text(own);
            List<string> off = SettingsFile.Words(ownText, "DisabledSteps") ?? SettingsFile.Words(sharedText, "DisabledSteps") ?? new List<string>();
            securityOff = Array.TrueForAll(SecuritySteps, delegate(string step) { return off.Exists(delegate(string pattern) { return SettingsFile.Like(step, pattern); }); });
            // One that is being written is read again next time.
            if ((sharedText != null || !File.Exists(shared)) && (ownText != null || !File.Exists(own))) settingsStamp = stamp;
        }

        void ReadSchedule()
        {
            UpdateTask task = UpdateTask.Read(TaskName);
            scheduleOn = task.On; nextRun = task.On == true ? task.Next : null;
        }

        // Get-LastReportPath. A folder that can't be read is passed over.
        internal static string NewestReport(string root)
        {
            FileInfo newest = null;
            var folders = new Stack<DirectoryInfo>();
            folders.Push(new DirectoryInfo(root));
            while (folders.Count > 0)
            {
                DirectoryInfo folder = folders.Pop();
                try
                {
                    if (!folder.Exists) continue;
                    foreach (FileInfo f in folder.EnumerateFiles("*.html"))
                        if ((f.Attributes & FileAttributes.Hidden) == 0 && (newest == null || f.LastWriteTimeUtc >= newest.LastWriteTimeUtc)) newest = f;
                    foreach (DirectoryInfo d in folder.EnumerateDirectories())
                        if ((d.Attributes & (FileAttributes.Hidden | FileAttributes.ReparsePoint)) == 0) folders.Push(d);
                }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }
            return newest == null ? null : newest.FullName;
        }
    }

    // The scheduled runs' task in Windows (Get-UpdateTask), asked of Task Scheduler directly.
    public class UpdateTask
    {
        public bool There;          // there is one
        public bool? On;            // null: Windows doesn't say
        public DateTime? Next, Last;
        public int Result;          // how the last run ended: 0 is fine

        public static UpdateTask Read(string name)
        {
            var t = new UpdateTask();
            object service = null, folder = null, task = null;
            try
            {
                service = Activator.CreateInstance(Type.GetTypeFromProgID("Schedule.Service", true));
                Ask(service, "Connect", BindingFlags.InvokeMethod);
                folder = Ask(service, "GetFolder", BindingFlags.InvokeMethod, "\\");
                task = Ask(folder, "GetTask", BindingFlags.InvokeMethod, name);
                t.There = true;
                var on = (bool)Ask(task, "Enabled", BindingFlags.GetProperty);
                t.Next = Date(Ask(task, "NextRunTime", BindingFlags.GetProperty)); t.Last = Date(Ask(task, "LastRunTime", BindingFlags.GetProperty));
                t.Result = (int)Ask(task, "LastTaskResult", BindingFlags.GetProperty);
                t.On = on;
            }
            catch (Exception e) { if (e is FileNotFoundException || e.InnerException is FileNotFoundException) t.On = false; }   // there's no such task
            finally { foreach (object o in new[] { task, folder, service }) if (o != null) Marshal.ReleaseComObject(o); }
            return t;
        }
        // (Before 2000: never.)
        static DateTime? Date(object value) { var d = (DateTime)value; return d.Year > 2000 ? d : (DateTime?)null; }
        static object Ask(object of, string name, BindingFlags how, params object[] with) { return of.GetType().InvokeMember(name, how, null, of, with, CultureInfo.InvariantCulture); }
    }

    // The words, the same as the windows use (HomeData.cs, lib\Logging.ps1).
    public static class Words
    {
        static readonly CultureInfo En = CultureInfo.InvariantCulture;

        // Format-When: 'today at 17:27', 'on Sunday at 03:00' (within a week), 'on 28 December at 17:27'.
        public static string When(DateTime when, DateTime now)
        {
            int days = (when.Date - now.Date).Days;
            string day = days == 0 ? "today" : days == -1 ? "yesterday" : days == 1 ? "tomorrow"
                : "on " + when.ToString(Math.Abs(days) < 7 ? "dddd" : when.Year == now.Year ? "d MMMM" : "d MMMM yyyy", En);
            return day + " at " + when.ToString("HH:mm", En);
        }

        // Format-RunProgress: "step 5 of 26, winget apps (2 min so far)".
        public static string Progress(RunProgress p, DateTime now)
        {
            double mins = Math.Floor((now - p.StepStarted).TotalMinutes);
            return "step " + p.Number + " of " + p.Total + ", " + Step(p) + " (" + (mins < 1 ? "just started" : mins.ToString(En) + " min so far") + ")";
        }

        // "winget apps", or "winget apps and 3 more".
        public static string Step(RunProgress p) { return p.Step + (p.Others > 0 ? " and " + p.Others.ToString(En) + " more" : ""); }

        // What "Stop the run" asks, everywhere. running: how many steps go on; 0: as p says.
        public static string StopQuestion(RunProgress p, int running, DateTime now)
        {
            if (running == 0 && p != null) running = p.Others + 1;
            return "Stop the run?\n\n" + (p == null ? "" : "It's on " + Progress(p, now) + ". ")
                + (running > 1 ? "The " + running.ToString(En) + " steps going on now are stopped where they are, so what they were installing may be half done, and the others are not run."
                               : "That step is stopped where it is, so what it was installing may be half done, and the steps after it are not run.")
                + " What is already updated stays. Run it again later for the rest.";
        }

        // Get-MenuHeadline.
        public static string Headline(Status s) { return Headline(s.LastRun, s.Problems, s.SecurityUnchecked); }
        public static string Headline(string lastRun, List<RunRow> problems, bool securityUnchecked)
        {
            if (string.IsNullOrEmpty(lastRun)) return "No runs yet";
            int all = problems.Count, failed = problems.FindAll(Failed).Count;
            if (failed > 0) return failed + (failed == 1 ? " step failed" : " steps failed") + (all > failed ? ", " + Look(all - failed) : "");
            if (all > 0) return "Nothing failed, " + Look(all);
            if (LongAgo(lastRun)) return "No run in the last 30 days";
            return securityUnchecked ? "Not everything has been checked yet" : "Everything is fine";
        }
        static string Look(int count) { return count + (count == 1 ? " thing needs a look" : " things need a look"); }

        // Get-TrayStatus' Text: at most 63 characters, more would be an error.
        public static string Tooltip(Status s)
        {
            if (s.Running) return s.Progress == null ? "Update Windows: a run is going on..." : Limit("Update Windows: running\nStep " + s.Progress.Number + " of " + s.Progress.Total + "\n" + Step(s.Progress));
            if (s.Last.Count == 0) return "Update Windows: no runs yet";
            int failed = s.Last.FindAll(Failed).Count, warned = s.Last.FindAll(Warned).Count;
            // With the health score it's the first line (there's no room for both).
            return Limit((s.Health == null ? "Update Windows" : "PC health " + s.Health + "/100") + "\nLast run " + s.Last[0].Run + "\n"
                + (failed > 0 ? failed + " failed" : warned > 0 ? warned + " with warnings" : "all OK"));
        }
        static string Limit(string text) { return text.Length > 63 ? text.Substring(0, 60).TrimEnd() + "..." : text; }

        // Get-TrayStatus' Color: green, yellow, red, blue or gray.
        public static string Color(Status s) { return s.Running ? "blue" : s.Last.Count == 0 ? "gray" : s.Last.Exists(Failed) ? "red" : s.Last.Exists(Warned) ? "yellow" : "green"; }

        public static bool Failed(RunRow r) { return r.Status != null && r.Status.StartsWith("FAILED", StringComparison.OrdinalIgnoreCase); }
        public static bool Warned(RunRow r) { return r.Status != null && r.Status.IndexOf("warnings", StringComparison.OrdinalIgnoreCase) >= 0; }

        // A run's time as the logs hold it (Format-RunTime), and back (ConvertTo-RunTime): null when it isn't one.
        public static string RunTime(DateTime when) { return when.ToString("yyyy-MM-dd HH:mm", En); }
        public static DateTime? RunTime(string text)
        {
            DateTime time;
            return DateTime.TryParse(Regex.Replace(text ?? "", @"^(\d{4}-\d\d-\d\d \d\d)\D(\d\d)", "$1:$2"), En, DateTimeStyles.None, out time) ? time : (DateTime?)null;
        }

        // Whether that is more than 30 days ago (Test-LongSinceRun).
        public static bool LongAgo(string run) { return RunTime(run) < DateTime.Now.AddDays(-30); }

        // A run's time that an earlier version wrote the region's way ('2026-12-28 17.27'), or Excel ('27/12/2026 03:00'),
        // put right (Repair-RunRows); null when it isn't a time.
        public static string RepairRunTime(string run)
        {
            // (Looked at quickly first: thousands of rows, nearly all of them fine.)
            if (run.Length == 16 && run[4] == '-' && run[13] == ':') return run;
            Match m = Regex.Match(run, @"^(\d{4}-\d\d-\d\d \d\d)[^\d:](\d\d)$");
            if (m.Success) return m.Groups[1].Value + ":" + m.Groups[2].Value;
            DateTime time;
            return DateTime.TryParse(run, CultureInfo.CurrentCulture, DateTimeStyles.None, out time) || DateTime.TryParse(run, En, DateTimeStyles.None, out time) ? RunTime(time) : null;
        }
    }

    public static class Runs
    {
        // What a run holds while it goes on (Enter-SingleRun in lib\Session.ps1). Another one for the tests.
        public static string LockName = @"Global\UpdateWindowsScript";

        // Test-RunInProgress.
        public static bool Going()
        {
            Mutex m;
            try { if (!Mutex.TryOpenExisting(LockName, out m)) return false; m.Dispose(); return true; }
            catch (UnauthorizedAccessException) { return true; }   // it exists, made by the run as administrator
            catch (Exception) { return false; }
        }

        // Whether the program with this id is still there.
        public static bool Alive(int id)
        {
            try { using (System.Diagnostics.Process.GetProcessById(id)) return true; }
            catch (ArgumentException) { return false; }
            catch (InvalidOperationException) { return false; }
        }

        public static string StopPath { get { return Path.Combine(App.LogRoot, @"state\stop-requested"); } }

        // Request-RunStop.
        public static void AskToStop()
        {
            Directory.CreateDirectory(Path.GetDirectoryName(StopPath));
            File.WriteAllText(StopPath, DateTime.Now.ToString("s", CultureInfo.InvariantCulture) + "\r\n", Encoding.ASCII);
        }
    }

    // ----- The files -----

    static class Files
    {
        // Without being in the way of who writes it.
        public static StreamReader Open(string path, Encoding encoding) { return new StreamReader(new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete), encoding, true); }

        // All of a small file, or null. (Without a mark for UTF-8 it's in Windows' own encoding, as PowerShell reads it.)
        public static string Text(string path)
        {
            if (!File.Exists(path)) return null;
            try { using (StreamReader r = Open(path, Encoding.Default)) return r.ReadToEnd(); }
            catch (IOException) { return null; }
            catch (UnauthorizedAccessException) { return null; }
        }

        // Changes when the file does.
        public static string Stamp(string path)
        {
            var f = new FileInfo(path);
            try { return f.Exists ? f.LastWriteTimeUtc.Ticks + " " + f.Length : "none"; }
            catch (IOException) { return "none"; }   // gone in between
        }
    }

    // Reads csv records the way Import-Csv does: line breaks inside quotes, "" for a quote, odd quotes let through.
    class Csv
    {
        readonly TextReader from;
        char[] text = new char[256];
        int length;
        // Texts seen before, by a number made from their letters: the same few steps, results and times come back in
        // thousands of rows, and needn't be made each time.
        readonly string[] seen = new string[512];

        public Csv(TextReader from) { this.from = from; }

        // The next record that isn't an empty line; false at the end.
        public bool Next(List<string> fields)
        {
            do { fields.Clear(); Read(fields); } while (fields.Count == 1 && fields[0].Length == 0);
            return fields.Count > 0;
        }

        void Read(List<string> fields)
        {
            bool quoted = false;
            length = 0;
            for (int c; (c = from.Read()) >= 0; )
            {
                if (quoted)
                {
                    if (c != '"') Add(c);
                    else if (from.Peek() == '"') Add(from.Read());
                    else { quoted = false; if (Rest(fields, true)) return; }
                }
                else if (c == ',') End(fields);
                else if (c == '"' && length == 0) quoted = true;
                else if (c == '"') { Add(c); if (Rest(fields, false)) return; }
                else if (c == ' ' || c == '\t') { if (length > 0) { Add(c); if (Rest(fields, true)) return; } }
                else if (LineEnd(c)) { End(fields); return; }
                else Add(c);
            }
            if (length > 0) End(fields);
        }

        // The rest of a field, up to the comma (blanks: left out when there's nothing else); true at the end of the record.
        bool Rest(List<string> fields, bool blanks)
        {
            int before = length, c;
            while ((c = from.Read()) >= 0 && c != ',' && !LineEnd(c)) { Add(c); if (c != ' ' && c != '\t') blanks = false; }
            if (blanks) length = before;
            End(fields);
            return c != ',';
        }

        bool LineEnd(int c)
        {
            if (c == '\r' && from.Peek() == '\n') c = from.Read();
            return c == '\n';
        }

        void Add(int c)
        {
            if (length == text.Length) Array.Resize(ref text, length * 2);
            text[length++] = (char)c;
        }

        void End(List<string> fields)
        {
            int hash = 0, i = 0;
            for (; i < length; i++) hash = unchecked(hash * 31 + text[i]);
            string s = seen[hash & 511];
            i = 0;
            if (s != null && s.Length == length) while (i < length && s[i] == text[i]) i++;
            if (s == null || i < length || s.Length != length) seen[hash & 511] = s = new string(text, 0, length);
            fields.Add(s);
            length = 0;
        }
    }

    // Reads the two small .json files in state\ (the library for it takes megabytes).
    class Json
    {
        string text, list;
        int at;
        List<Dictionary<string, string>> rows;
        List<string> texts;
        bool wanted;   // in that list now

        // The objects in the list of that name, right in the file's object: none when it isn't there, null when the file isn't whole.
        public static List<Dictionary<string, string>> Rows(string text, string name)
        {
            var j = new Json { text = text ?? "", list = name };
            var found = j.rows = new List<Dictionary<string, string>>();
            return j.Next() == '{' && j.Group(null, 0) && j.Next() == '\0' ? found : null;
        }

        // The same for the texts in such a list.
        public static List<string> Texts(string text, string name)
        {
            var j = new Json { text = text ?? "", list = name };
            var found = j.texts = new List<string>();
            return j.Next() == '{' && j.Group(null, 0) && j.Next() == '\0' ? found : null;
        }

        // An object's texts and numbers by name (null for what's a list or an object itself), or null when it isn't a whole one.
        public static Dictionary<string, string> Read(string text)
        {
            var j = new Json { text = text ?? "" };
            var values = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            return j.Next() == '{' && j.Group(values, 0) && j.Next() == '\0' ? values : null;
        }

        // A whole number of it, or null.
        public static int? Number(Dictionary<string, string> values, string name)
        {
            string s; double n;
            if (values == null || !values.TryGetValue(name, out s) || !double.TryParse(s, NumberStyles.Float, CultureInfo.InvariantCulture, out n) || !(Math.Abs(n) < int.MaxValue)) return null;
            return (int)Math.Round(n);
        }

        char Next() { while (at < text.Length && char.IsWhiteSpace(text[at])) at++; return at < text.Length ? text[at] : '\0'; }

        // An object (its values go into the dictionary, if there's one) or a list. depth: a broken file can't use up the stack.
        bool Group(Dictionary<string, string> values, int depth)
        {
            bool named = text[at++] == '{';
            char end = named ? '}' : ']';
            if (depth > 50) return false;
            if (Next() == end) { at++; return true; }
            while (true)
            {
                string name = null, value = null;
                if (named) { if (Next() != '"' || !Quoted(out name) || Next() != ':') return false; at++; }
                char c = Next();
                if (c == '{' && !named && depth == 1 && rows != null && wanted)
                {
                    var row = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
                    if (!Group(row, depth + 1)) return false;
                    rows.Add(row);
                }
                else if (c == '{' || c == '[')
                {
                    if (depth == 0) wanted = c == '[' && list != null && list.Equals(name, StringComparison.OrdinalIgnoreCase);
                    if (!Group(null, depth + 1)) return false;
                }
                else if (c == '"') { if (!Quoted(out value)) return false; }
                else
                {
                    int from = at; double n;
                    while (at < text.Length && (char.IsLetterOrDigit(text[at]) || "+-.".IndexOf(text[at]) >= 0)) at++;
                    value = text.Substring(from, at - from);
                    if (value == "null") value = null;
                    else if (value != "true" && value != "false" && !double.TryParse(value, NumberStyles.Float, CultureInfo.InvariantCulture, out n)) return false;
                }
                if (values != null) values[name] = value;
                if (texts != null && wanted && !named && depth == 1 && c != '{' && c != '[') texts.Add(value ?? "");
                c = Next(); at++;
                if (c == end) return true;
                if (c != ',') return false;
            }
        }

        bool Quoted(out string value)
        {
            var s = new StringBuilder();
            value = null;
            for (at++; at < text.Length; at++)
            {
                char c = text[at];
                if (c == '"') { at++; value = s.ToString(); return true; }
                if (c == '\\')
                {
                    if (++at == text.Length) return false;
                    int i = "bfnrt".IndexOf(c = text[at]), code;
                    if (i >= 0) c = "\b\f\n\r\t"[i];
                    else if (c == 'u')
                    {
                        if (at + 4 >= text.Length || !int.TryParse(text.Substring(at + 1, 4), NumberStyles.AllowHexSpecifier, CultureInfo.InvariantCulture, out code)) return false;
                        c = (char)code; at += 4;
                    }
                }
                s.Append(c);
            }
            return false;
        }
    }

    // Reads one setting from a settings file (.psd1); nothing in it is run.
    static class SettingsFile
    {
        // The words of this setting, or null when the file or the setting can't be read or isn't there.
        public static List<string> Words(string text, string name)
        {
            List<string> all; int at = Find(text, name, out all);
            return at < 0 ? null : List(all, at);
        }

        // The same for a whole number that isn't negative.
        public static int? Number(string text, string name)
        {
            List<string> all; int at = Find(text, name, out all), n;
            if (at < 0) return null;
            while (at < all.Count && all[at] == "\n") at++;
            return at + 1 < all.Count && (all[at + 1] == "\n" || all[at + 1] == ";" || all[at + 1] == "}") && int.TryParse(all[at], NumberStyles.None, CultureInfo.InvariantCulture, out n) ? n : (int?)null;
        }

        // Where its value begins in the file's parts; -1 when the file can't be read, or doesn't have it.
        static int Find(string text, string name, out List<string> all)
        {
            all = text == null ? null : Parts(text);
            if (all == null) return -1;
            var open = new Stack<string>();
            int found = -1;
            int i = 0;
            while (i < all.Count && all[i] == "\n") i++;
            if (i == all.Count || all[i] != "@{") return -1;
            for (; i < all.Count; i++)
            {
                string p = all[i];
                bool key = i + 1 < all.Count && all[i + 1] == "=";
                if (p == "@{" || p == "@(" || p == "(") open.Push(p == "@{" ? "}" : ")");
                else if (p == "}" || p == ")")
                {
                    if (open.Count == 0 || open.Pop() != p) return -1;
                    if (open.Count == 0) { while (++i < all.Count) if (all[i] != "\n") return -1; return found; }
                }
                else if (key && open.Count == 1 && p.TrimStart('\'').Equals(name, StringComparison.OrdinalIgnoreCase))
                {
                    if (found >= 0) return -1;   // twice: PowerShell doesn't take that either
                    found = i + 2;
                }
                // Outside quotes there are only names, numbers and these three; anything else is a mistake, or code.
                else if (!key && !Mark(p) && p[0] != '\'' && !Regex.IsMatch(p, @"^(\$(true|false|null)|[-+]?\d+(\.\d+)?)$", RegexOptions.IgnoreCase)) return -1;
            }
            return -1;   // it isn't closed
        }

        static bool Mark(string part) { return part == "\n" || part == ";" || part == "," || part == "="; }

        // 'a' or 'a', 'b' or @('a', 'b') (there also with line ends between), from that part on; null when it's something else.
        static List<string> List(List<string> all, int i)
        {
            var words = new List<string>();
            while (i < all.Count && all[i] == "\n") i++;
            bool group = i < all.Count && (all[i] == "@(" || all[i] == "(");
            if (group) i++;
            bool wanted = !group, ready = true;   // after a comma there has to be one; there can be one here
            for (; i < all.Count; i++)
            {
                string p = all[i];
                if (p[0] == '\'') { if (!ready) return null; words.Add(p.Substring(1)); ready = wanted = false; }
                else if (p == ",") { if (ready) return null; ready = wanted = true; }
                else if (wanted) { if (p != "\n") return null; }
                else if (group && p == ")") return i + 1 < all.Count && (all[i + 1] == "\n" || all[i + 1] == ";" || all[i + 1] == "}") ? words : null;
                else if (p != "\n" && p != ";" && p != "}") return null;
                else if (!group) return words;
                else ready = true;
            }
            return null;
        }

        // The file in parts: marks, line ends, names and numbers as they are, and texts with a ' before them.
        static List<string> Parts(string text)
        {
            var parts = new List<string>();
            for (int i = 0; i < text.Length; )
            {
                char c = text[i];
                if (c == '\n') { parts.Add("\n"); i++; }
                else if (char.IsWhiteSpace(c) || c == '\uFEFF') i++;
                else if (c == '#') while (i < text.Length && text[i] != '\n') i++;
                else if (string.CompareOrdinal(text, i, "<#", 0, 2) == 0) { i = text.IndexOf("#>", i + 2, StringComparison.Ordinal) + 2; if (i < 2) return null; }
                else if (Single(c) || Double(c))
                {
                    var s = new StringBuilder("'");
                    bool twice = Double(c);
                    for (i++; ; i++)
                    {
                        if (i >= text.Length) return null;
                        c = text[i];
                        if (twice ? Double(c) : Single(c)) { if (++i < text.Length && (twice ? Double(text[i]) : Single(text[i]))) c = text[i]; else break; }
                        else if (twice && c == '`') { if (++i == text.Length) return null; int k = "0abfnrtv".IndexOf(c = text[i]); if (k >= 0) c = "\0\a\b\f\n\r\t\v"[k]; }
                        else if (twice && c == '$' && i + 1 < text.Length && (char.IsLetterOrDigit(text[i + 1]) || "({_:$?^".IndexOf(text[i + 1]) >= 0)) return null;   // a variable: that would be code
                        s.Append(c);
                    }
                    parts.Add(s.ToString());
                }
                else if (c == '@' && i + 1 < text.Length && (text[i + 1] == '(' || text[i + 1] == '{')) { parts.Add(text.Substring(i, 2)); i += 2; }
                else if ("{}(),;=".IndexOf(c) >= 0) { parts.Add(c.ToString()); i++; }
                else
                {
                    int from = i;
                    while (i < text.Length && !char.IsWhiteSpace(text[i]) && "{}(),;=".IndexOf(text[i]) < 0 && !Single(text[i]) && !Double(text[i])) i++;
                    parts.Add(text.Substring(from, i - from));
                }
            }
            return parts;
        }
        // PowerShell takes the curly ones too.
        static bool Single(char c) { return c == '\'' || c >= '\u2018' && c <= '\u201B'; }
        static bool Double(char c) { return c == '"' || c >= '\u201C' && c <= '\u201E'; }

        // PowerShell's -like: * ? [a-z], and ` before one of those that is meant as it is.
        public static bool Like(string text, string pattern)
        {
            if (pattern.Length == 0) return false;
            var r = new StringBuilder(@"\A");
            for (int i = 0; i < pattern.Length; i++)
            {
                char c = pattern[i];
                if (c == '*') r.Append(".*");
                else if (c == '?') r.Append('.');
                else if (c == '[')
                {
                    int end = pattern.IndexOf(']', i + 1);
                    if (end <= i + 1) return false;
                    r.Append('[').Append(Regex.Replace(pattern.Substring(i + 1, end - i - 1), @"[\\^\[]", @"\$0")).Append(']');
                    i = end;
                }
                else { if (c == '`' && i + 1 < pattern.Length) c = pattern[++i]; r.Append(Regex.Escape(c.ToString())); }
            }
            try { return Regex.IsMatch(text, r.Append(@"\z").ToString(), RegexOptions.IgnoreCase | RegexOptions.Singleline | RegexOptions.CultureInvariant); }
            catch (ArgumentException) { return false; }   // [z-a]
        }
    }
}
