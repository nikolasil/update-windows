// What Home shows, read from the runs' files without PowerShell, so that it's there with the window. The same as Get-MenuData
// and Get-DashboardData give (lib\Menu.ps1, lib\WindowData.ps1).

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;

namespace UpdateWindowsApp
{
    public class HealthPart { public string Name, Why; public double Points, Of; }
    public class Health { public double Score; public string When; public List<HealthPart> Parts = new List<HealthPart>(); }
    public class Drive { public string Name, Label; public double FreeGB, SizeGB; }
    // Kind: "waiting" (a new version wasn't installed) or "updated" (this one is new).
    public class Notice { public string Kind, Title, Help; }

    public class HomeData
    {
        public string Stamp;            // changes when a run was recorded
        public string StepStamp;        // and when the steps may have changed (Get-StepStamp)
        public string LastRun;          // "2026-12-28 17:27", or null
        public int LastSteps;
        public int? LastUpdates;        // null: not known
        public string LastRunText;
        public Health Health, Fresh;    // the one saved by a run; one worked out now
        public List<RunRow> Problems = new List<RunRow>();
        public Dictionary<string, string> Advice = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);   // by step
        public List<string> NotChecked = new List<string>();
        public List<Drive> Drives = new List<Drive>();
        public Notice Notice;
        public bool Running;
        public RunProgress Progress;
        public UpdateTask Task = new UpdateTask();
        public bool Desktop, Tray;
        public string Backups;          // of the drivers

        public bool Scheduled { get { return Task.There; } }
        public bool SwitchedOff { get { return Task.There && Task.On == false; } }
    }

    // Keeps what it read until the files change: it's asked every few seconds.
    public class HomeReader
    {
        // For the tests: another task and other places.
        public string TaskName = new StatusReader().TaskName;
        public string TrayShortcut = new StatusReader().Shortcut;
        public string[] DesktopShortcuts = { In(Environment.SpecialFolder.DesktopDirectory), In(Environment.SpecialFolder.CommonDesktopDirectory) };
        public Func<List<Drive>> FindDrives = Drives;
        static string In(Environment.SpecialFolder folder) { return Path.Combine(Environment.GetFolderPath(folder), "Update Windows.lnk"); }

        // $HealthAreas in lib\Trends.ps1: the points, the main check first where there is one, and the checks.
        class Area { public string Name; public int Of; public bool Key; public string[] Steps; }
        static readonly Area[] Areas = {
            new Area { Name = "Security", Of = 30, Key = true, Steps = new[] { "Security status", "Defender definitions", "Defender scan", "Certificates and passwords", "Windows Update" } },
            new Area { Name = "Drives", Of = 20, Key = true, Steps = new[] { "Disk and battery health", "System file check" } },
            new Area { Name = "Crashes", Of = 15, Steps = new[] { "Windows status" } },
            new Area { Name = "Backups", Of = 15, Steps = new[] { "Backups" } } };

        static readonly CultureInfo En = CultureInfo.InvariantCulture;
        static readonly string SystemDrive = Environment.GetEnvironmentVariable("SystemDrive") ?? "C:";

        string historyStamp, settingsStamp, correctedStamp;
        List<RunRow> last = new List<RunRow>();
        Dictionary<string, RunRow> newest = new Dictionary<string, RunRow>(StringComparer.OrdinalIgnoreCase);
        List<RunRow> problems = new List<RunRow>();
        Dictionary<string, string> advice = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        int? lastUpdates;
        List<Drive> drives = new List<Drive>();
        DateTime? drivesAt, taskAt;
        UpdateTask task = new UpdateTask();
        List<string> disabled = new List<string>();
        int minFree = 10;

        // all: everything anew, also what didn't seem to change.
        public HomeData Read(bool all)
        {
            lock (this)
            {
                TimeZoneInfo.ClearCachedData();
                ReadHistory(all);
                ReadSettings();
                if (all || Old(drivesAt, 60)) { drives = FindDrives(); drivesAt = DateTime.Now; }
                if (all || Old(taskAt, 30)) { task = UpdateTask.Read(TaskName); taskAt = DateTime.Now; }
                var d = new HomeData { Stamp = historyStamp, StepStamp = StepStamp(), LastSteps = last.Count, LastUpdates = lastUpdates, LastRunText = LastRunText(last), Problems = problems, Advice = advice, Drives = drives, Task = task };
                if (last.Count > 0) d.LastRun = last[0].Run;
                Dictionary<string, string> latest = Latest();
                d.Health = SavedHealth(); d.Fresh = Score(latest, drives, minFree); d.NotChecked = Unchecked(latest);
                d.Notice = FindNotice();
                d.Running = Runs.Going();
                if (d.Running) d.Progress = StatusReader.ReadProgress();
                d.Desktop = Array.Exists(DesktopShortcuts, File.Exists); d.Tray = File.Exists(TrayShortcut);
                d.Backups = BackupsText();
                return d;
            }
        }
        static bool Old(DateTime? at, int seconds) { return at == null || Math.Abs((DateTime.Now - at.Value).TotalSeconds) >= seconds; }

        // ----- The runs -----

        void ReadHistory(bool all)
        {
            string path = Path.Combine(App.LogRoot, "history.csv");
            // (The day too: what is of the last 30 days changes with it.)
            string stamp = Files.Stamp(path) + " " + DateTime.Today.Ticks;
            if (stamp == historyStamp && !all) return;
            var rows = new List<RunRow>();
            var steps = new Dictionary<string, RunRow>(StringComparer.OrdinalIgnoreCase);
            try
            {
                if (File.Exists(path)) StatusReader.Load(path, rows, steps);
                else if (File.Exists(path + ".tmp")) return;   // the run is putting the new one in its place
            }
            catch (IOException) { return; }   // what was known stays, and it's read again next time
            catch (UnauthorizedAccessException) { return; }
            last = rows; newest = steps; historyStamp = stamp;

            problems = new List<RunRow>();
            foreach (RunRow r in steps.Values) if (Lately(r) && !r.Status.Equals("OK", StringComparison.OrdinalIgnoreCase)) problems.Add(r);
            problems.Sort(delegate(RunRow a, RunRow b) { int c = Words.Failed(b).CompareTo(Words.Failed(a)); return c != 0 ? c : string.Compare(a.Step, b.Step, StringComparison.CurrentCultureIgnoreCase); });
            var says = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            foreach (RunRow r in problems) if (!Words.Failed(r)) says[r.Step] = StepAdvice(r.Step);
            advice = says;
            lastUpdates = last.Count == 0 ? null : Updates(last[0].Run);
        }

        static bool Lately(RunRow r) { return string.CompareOrdinal(r.Run, Words.RunTime(DateTime.Now.AddDays(-30)).Substring(0, 10)) >= 0; }

        // Get-LatestStatuses.
        Dictionary<string, string> Latest()
        {
            var all = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            foreach (RunRow r in newest.Values) if (Lately(r)) all[r.Step] = r.Status;
            return all;
        }

        // How many apps that run updated, from trends.csv.
        static int? Updates(string run)
        {
            string path = Path.Combine(App.LogRoot, "trends.csv"), found = null;
            try
            {
                if (!File.Exists(path)) return null;
                using (StreamReader file = Files.Open(path, Encoding.UTF8))
                {
                    var csv = new Csv(file);
                    var names = new List<string>();
                    if (!csv.Next(names)) return null;
                    int when = StatusReader.Find(names, "Run"), what = StatusReader.Find(names, "Measure"), value = StatusReader.Find(names, "Value");
                    if (when < 0 || what < 0) return null;
                    var f = new List<string>();
                    while (csv.Next(f))
                        if (StatusReader.At(f, what).Equals("Apps updated", StringComparison.OrdinalIgnoreCase) && Words.RepairRunTime(StatusReader.At(f, when)) == run) found = StatusReader.At(f, value);
                }
            }
            catch (IOException) { return null; }
            catch (UnauthorizedAccessException) { return null; }
            double n;
            return double.TryParse(found, NumberStyles.Float | NumberStyles.AllowThousands, En, out n) && Math.Abs(n) < int.MaxValue ? (int)Math.Round(n) : (int?)null;
        }

        // Get-LastRunText.
        static string LastRunText(List<RunRow> steps)
        {
            if (steps.Count == 0) return "Last run: none yet.";
            List<RunRow> failed = steps.FindAll(Words.Failed), warned = steps.FindAll(Words.Warned);
            return "Last run: " + steps[0].Run + " - " + (failed.Count > 0 ? failed.Count + " step(s) failed: " + Names(failed)
                : warned.Count > 0 ? "OK, with warnings in " + Names(warned) : "all " + steps.Count + " steps OK") + ".";
        }
        static string Names(List<RunRow> rows) { return string.Join(", ", rows.ConvertAll(delegate(RunRow r) { return r.Step; }).ToArray()); }

        // What a step's newest log says to do about its warnings: the first one, and how many more there are (Get-StepAdvice).
        static string StepAdvice(string step)
        {
            try
            {
                string newest = null, name = null;
                foreach (string f in Directory.EnumerateFiles(Path.Combine(App.LogRoot, step), "*.log", SearchOption.AllDirectories))
                {
                    string n = Path.GetFileName(f);
                    if (newest == null || string.Compare(n, name, StringComparison.CurrentCultureIgnoreCase) >= 0) { newest = f; name = n; }
                }
                if (newest == null) return "";
                // Its last 1000 lines.
                var lines = new Queue<string>();
                using (StreamReader r = Files.Open(newest, Encoding.UTF8)) for (string line; (line = r.ReadLine()) != null; ) { if (lines.Count == 1000) lines.Dequeue(); lines.Enqueue(line); }
                string first = null;
                int count = 0;
                foreach (string line in lines)
                {
                    if (line.StartsWith("===== Run started", StringComparison.OrdinalIgnoreCase)) { first = null; count = 0; }
                    else if (line.Length > 9 && line.StartsWith("WARNING: ", StringComparison.OrdinalIgnoreCase)) { if (count++ == 0) first = line.Substring(9).Trim(); }
                }
                if (count == 0) return "";
                if (first.Length > 220) first = Regex.Replace(first.Substring(0, 220), @"\s+\S*$", "...");
                return first + (count > 1 ? " (And " + (count - 1) + " more, in its log.)" : "");
            }
            catch (Exception e) { if (e is IOException || e is UnauthorizedAccessException || e is ArgumentException || e is NotSupportedException) return ""; throw; }
        }

        // ----- The health score -----

        static Health SavedHealth()
        {
            string text = Files.Text(Path.Combine(App.LogRoot, @"state\health.json"));
            Dictionary<string, string> all = text == null ? null : Json.Read(text);
            string score, when; double n;
            if (all == null || !all.TryGetValue("Score", out score) || !double.TryParse(score, NumberStyles.Float, En, out n)) return null;
            all.TryGetValue("When", out when);
            var h = new Health { Score = n, When = when };
            foreach (Dictionary<string, string> p in Json.Rows(text, "Parts"))
            {
                string name, why;
                p.TryGetValue("Name", out name); p.TryGetValue("Why", out why);
                h.Parts.Add(new HealthPart { Name = name ?? "", Why = why ?? "", Points = Value(p, "Points"), Of = Value(p, "Of") });
            }
            return h;
        }
        static double Value(Dictionary<string, string> from, string name) { string s; double n; return from.TryGetValue(name, out s) && double.TryParse(s, NumberStyles.Float, En, out n) ? n : 0; }

        // Get-HealthScore: from each step's newest result and today's free space.
        static Health Score(Dictionary<string, string> latest, List<Drive> drives, int minFree)
        {
            var h = new Health();
            foreach (Area a in Areas)
            {
                int known = 0;
                var warned = new List<string>();
                foreach (string s in a.Steps)
                {
                    string status;
                    if (!latest.TryGetValue(s, out status) || !status.StartsWith("OK", StringComparison.OrdinalIgnoreCase)) continue;
                    known++;
                    if (status.IndexOf("warnings", StringComparison.OrdinalIgnoreCase) >= 0) warned.Add(s);
                }
                if (known == 0) continue;
                double share = (known - warned.Count * 0.5) / known;
                // A failing drive, or protection that's off, isn't made up for by the other checks.
                if (a.Key && warned.Contains(a.Steps[0])) share = Math.Min(share, 0.5);
                h.Parts.Add(new HealthPart { Name = a.Name, Points = Math.Round(a.Of * share), Of = a.Of, Why = warned.Count > 0 ? "warnings from " + string.Join(", ", warned.ToArray()) : "" });
            }
            // Space: full marks from 20% free, none at MinFreeSpaceGB or 5% free.
            Drive d = drives.Find(delegate(Drive x) { return x.SizeGB > 0 && x.Name.Equals(SystemDrive, StringComparison.OrdinalIgnoreCase); });
            if (d != null)
            {
                double part = d.FreeGB / d.SizeGB, share = d.FreeGB < minFree ? 0 : Math.Max(0, Math.Min(1, (part - 0.05) / 0.15));
                h.Parts.Add(new HealthPart { Name = "Space", Points = Math.Round(20 * share), Of = 20, Why = share < 1 ? d.FreeGB.ToString(En) + " GB free on " + d.Name + " (" + Math.Round(part * 100).ToString(En) + "%)" : "" });
            }
            if (h.Parts.Count == 0) return null;
            double points = 0, of = 0;
            foreach (HealthPart p in h.Parts) { points += p.Points; of += p.Of; }
            h.Score = Math.Round(100 * points / of);
            return h;
        }

        // Get-UncheckedAreas: none of whose checks ran lately, except those left out in the settings.
        List<string> Unchecked(Dictionary<string, string> latest)
        {
            var all = new List<string>();
            foreach (Area a in Areas)
            {
                bool ran = Array.Exists(a.Steps, delegate(string s) { string status; return latest.TryGetValue(s, out status) && status.Length > 0; });
                if (!ran && Array.Exists(a.Steps, delegate(string s) { return !disabled.Exists(delegate(string pattern) { return SettingsFile.Like(s, pattern); }); })) all.Add(a.Name);
            }
            return all;
        }

        // ----- The settings -----

        static string SharedSettings { get { return Path.Combine(App.Root, "settings.psd1"); } }
        static string OwnSettings { get { return Path.Combine(Path.GetDirectoryName(App.LogRoot), "settings.local.psd1"); } }
        public static string SettingsStamp() { return Files.Stamp(SharedSettings) + " " + Files.Stamp(OwnSettings); }

        // The two that count here, from both files as Read-Settings (lib\Session.ps1) puts them together.
        void ReadSettings()
        {
            string stamp = SettingsStamp();
            if (stamp == settingsStamp || stamp == correctedStamp) return;
            string shared = Files.Text(SharedSettings), own = Files.Text(OwnSettings);
            disabled = SettingsFile.Words(own, "DisabledSteps") ?? SettingsFile.Words(shared, "DisabledSteps") ?? new List<string>();
            minFree = SettingsFile.Number(own, "MinFreeSpaceGB") ?? SettingsFile.Number(shared, "MinFreeSpaceGB") ?? 10;
            // One that is being written is read again next time.
            if ((shared != null || !File.Exists(SharedSettings)) && (own != null || !File.Exists(OwnSettings))) settingsStamp = stamp;
        }

        // What PowerShell read there (from the files with that stamp): it understands all of what can be in them.
        public void Correct(string stamp, List<string> disabledSteps, int minFreeSpaceGB)
        {
            lock (this) { disabled = disabledSteps; minFree = minFreeSpaceGB; correctedStamp = stamp; settingsStamp = null; }
        }

        // The hours without messages, "" for none.
        public static string QuietHours()
        {
            foreach (string file in new[] { OwnSettings, SharedSettings })
            {
                List<string> found = SettingsFile.Words(Files.Text(file), "QuietHours");
                if (found != null && found.Count == 1 && (found[0] == "" || Regex.IsMatch(found[0], @"\A([01]?\d|2[0-3]):[0-5]\d-([01]?\d|2[0-3]):[0-5]\d\z"))) return found[0];
            }
            return "22:00-07:00";
        }

        // Whether that is now, as "22:00-07:00" (Test-QuietHours).
        public static bool Quiet(string hours, DateTime now)
        {
            Match m = Regex.Match(hours, @"\A(\d{1,2}):(\d{2})-(\d{1,2}):(\d{2})\z");
            if (!m.Success) return false;
            Func<int, int> n = delegate(int i) { return int.Parse(m.Groups[i].Value, En); };
            int from = n(1) * 60 + n(2), to = n(3) * 60 + n(4), at = now.Hour * 60 + now.Minute;
            return from < to ? at >= from && at < to : from > to && (at >= from || at < to);
        }

        // Get-StepStamp: the settings (ExtraSteps) and the files in my-steps.
        static string StepStamp()
        {
            var all = new StringBuilder(Files.Stamp(OwnSettings));
            var folder = new DirectoryInfo(Path.Combine(App.Root, "my-steps"));
            try { if (folder.Exists) foreach (FileInfo f in folder.GetFiles("*.ps1")) all.Append('|').Append(f.Name).Append(' ').Append(f.LastWriteTimeUtc.Ticks); }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
            return all.ToString();
        }

        // ----- The PC -----

        // Get-DiskSpace: Windows' own drive first.
        static List<Drive> Drives()
        {
            var all = new List<Drive>();
            foreach (DriveInfo d in DriveInfo.GetDrives())
            {
                // One that's locked, not formatted or just taken out can't say.
                try
                {
                    if (d.DriveType != DriveType.Fixed || !d.IsReady || d.TotalSize <= 0) continue;
                    var drive = new Drive { Name = d.Name.TrimEnd('\\'), Label = d.VolumeLabel ?? "", FreeGB = Math.Round(d.TotalFreeSpace / (double)(1L << 30), 1), SizeGB = Math.Round(d.TotalSize / (double)(1L << 30), 1) };
                    if (drive.Name.Equals(SystemDrive, StringComparison.OrdinalIgnoreCase)) all.Insert(0, drive); else all.Add(drive);
                }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }
            return all;
        }

        // Get-DriverBackupsText; null without any.
        static string BackupsText()
        {
            Dictionary<string, string> s = Json.Read(Files.Text(Path.Combine(App.LogRoot, @"state\driver-backups.json")));
            if ((Json.Number(s, "Count") ?? 0) == 0) return null;
            string newest;
            if (!s.TryGetValue("Newest", out newest) || newest == null) newest = "";
            return "Driver backups: " + Json.Number(s, "Count") + ", " + Ui.Size(Value(s, "Bytes")) + " (the newest from " + newest.Substring(0, Math.Min(10, newest.Length)) + ").";
        }

        // ----- This program -----

        static string State(string name) { return Path.Combine(App.LogRoot, "state", name); }

        // True until the first page has been answered, or a run has been made (Test-FirstStart).
        public static bool FirstStart() { return !File.Exists(State("first-start.txt")) && !File.Exists(Path.Combine(App.LogRoot, "history.csv")); }

        // Get-VersionNotice.
        static Notice FindNotice()
        {
            string now = App.Version();
            if (now == "" || FirstStart()) return null;
            string file = WaitingUpdate(now);
            // Not while it's being installed, or a run that installs it at its end is going on.
            if (file != null && !Installing(file) && !Runs.Going())
                return new Notice { Kind = "waiting", Title = "Version " + file.Substring("UpdateWindows-Setup-".Length) + " of Update Windows was not installed", Help = "You still have version " + now + ", and it works. Try again now, or the next full run does." };
            // Written by the first page, which a PC used before 1.2.0 may only have.
            string seen = File.Exists(State("seen-version.txt")) ? FirstLine(State("seen-version.txt")) : FirstLine(State("first-start.txt"));
            return seen == now ? null : new Notice { Kind = "updated", Title = "This is version " + now + " of Update Windows", Help = "It changed since you last looked." };
        }

        static string FirstLine(string path)
        {
            string text = Files.Text(path);
            return text == null ? "" : new StringReader(text).ReadLine() == null ? "" : new StringReader(text).ReadLine().Trim();
        }

        // The name of an installer of a newer version that was downloaded, or null (Get-WaitingUpdate).
        static string WaitingUpdate(string now)
        {
            if (!File.Exists(Path.Combine(App.Root, "installed.txt"))) return null;
            string last = null;
            try { foreach (string f in Directory.EnumerateFiles(Path.Combine(App.Root, "updates"), "UpdateWindows-Setup-*.exe")) last = Path.GetFileNameWithoutExtension(f); }
            catch (IOException) { return null; }
            catch (UnauthorizedAccessException) { return null; }
            Match m = last == null ? Match.Empty : Regex.Match(last, @"-(\d+\.\d+\.\d+)$");
            return m.Success && Newer(m.Groups[1].Value, now) ? last : null;
        }

        static bool Installing(string name)
        {
            foreach (Process p in Process.GetProcesses()) using (p)
            {
                try { if (p.ProcessName.StartsWith(name, StringComparison.OrdinalIgnoreCase)) return true; }
                catch (InvalidOperationException) { }   // it just ended
            }
            return false;
        }

        // Test-NewerVersion.
        public static bool Newer(string version, string than)
        {
            Version a, b;
            return Version.TryParse(version.TrimStart('v'), out a) && Version.TryParse(than.TrimStart('v'), out b) && a > b;
        }

        // The notice that this version is new doesn't come again (Set-VersionSeen).
        public static void VersionSeen()
        {
            Directory.CreateDirectory(Path.Combine(App.LogRoot, "state"));
            File.WriteAllText(State("seen-version.txt"), App.Version() + "\r\n", Encoding.UTF8);
        }
    }
}
