// The pages about the PC's drives, drivers and restore points.

using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Management.Automation;
using System.Threading.Tasks;
using System.Windows.Controls;

namespace UpdateWindowsApp
{
    // ----- Old driver versions -----

    public class OldDriversPage : ToolPage
    {
        public readonly Button RemoveButton;
        List<PSObject> drivers = new List<PSObject>();   // Get-OldDrivers

        public static Task<Page> Make(MenuPick pick) { return Task.FromResult<Page>(new OldDriversPage()); }

        public OldDriversPage() : base("Old driver versions", 1060, 600)
        {
            TickBoxes = true;
            AddColumn("Driver file", 130); AddColumn("Version", 115); AddColumn("Date", 140); AddColumn("For", 100); AddColumn("Size", 90, right: true); AddColumn("Maker", 0, 110);
            Empty.Text = "Looking at the drivers Windows has. This takes a few seconds...";
            Note.Text = "Removing can't be undone from here. Windows refuses to remove one that a device still uses, and your driver backups stay.";
            RemoveButton = AddButton("Remove...", needsTicks: true);
            Ui.Tip(RemoveButton, "Removes the ticked versions, after asking");
            CountText = delegate(List<Row> ticked) { return TickedText(ticked, delegate(Row r) { return Engine.Number(r.Data, "Bytes"); }, "driver"); };
            Ui.On(RemoveButton, Title, async delegate { await Remove(); });
        }

        public override async Task Opened()
        {
            try { Fill(await Busy(Engine.Apart("Get-OldDrivers", Gone))); }
            catch (OperationCanceledException) { throw; }
            catch (Exception e) { Empty.Text = "Couldn't read the list of drivers: " + e.Message; }
        }

        // The kind of device in words (Format-DriverClass); others as they are.
        public static string Kind(string kind)
        {
            switch (kind.ToLowerInvariant())
            {
                case "display": return "Graphics";
                case "net": return "Network";
                case "media": return "Sound";
                case "hidclass": return "Input";
                case "usb": return "USB";
                case "system": return "Motherboard";
                default: return kind;
            }
        }

        public void Fill(List<PSObject> all)
        {
            drivers = all;
            Empty.Text = "No old driver versions.\nWindows leaves them behind when it installs newer ones.";
            Summary.Text = all.Count == 0 ? "" : Ui.Count(all.Count, "old version") + " of drivers that have a newer one installed, " + Ui.Size(PageTools.Bytes(all)) + " in all. They only take up space: the two newest versions of each driver aren't listed and stay. Tick the ones to remove, or the box at the top for all.";
            SetRows(all.Select(delegate(PSObject d)
            {
                string name = Engine.Text(d, "Name"), number = Engine.Text(d, "Version"), maker = Engine.Text(d, "Provider");
                object date = Engine.Get(d, "Date");
                double bytes = Engine.Number(d, "Bytes");
                Version version;
                if (!Version.TryParse(number, out version)) version = new Version(0, 0);
                return new Row(name, number, PageTools.Date(date), Kind(Engine.Text(d, "Class")), Ui.Size(bytes), maker) { Data = d, Tip = name + " " + number + ", " + maker, Sort = new object[] { null, version, PageTools.Order(date), null, bytes, null } };
            }));
        }

        async Task Remove()
        {
            List<PSObject> picked = Ticked.ConvertAll(delegate(Row r) { return (PSObject)r.Data; });
            if (picked.Count == 0) { await Say("Tick the drivers to remove first."); return; }
            if (await Ask("Remove " + Ui.Count(picked.Count, "old driver version") + " (" + Ui.Size(PageTools.Bytes(picked)) + ")?\n\nThis can't be undone from here. The two newest versions of each stay, so a device can still go back one version.", "Remove", icon: "Warning") != "Yes") return;
            var removed = new List<PSObject>(); var kept = new List<string>();
            await Act(async delegate
            {
                await PageTools.RestorePoint("removing old driver versions");
                foreach (PSObject d in picked)
                {
                    if (IsGone) break;
                    string why = Engine.Text(PageTools.One(await Engine.Call("Remove-DriverPackage", "Published", Engine.Text(d, "Published"))));
                    if (why != "") kept.Add(Engine.Text(d, "Name") + " " + Engine.Text(d, "Version") + ": " + why); else removed.Add(d);
                }
                Fill(drivers.FindAll(delegate(PSObject d) { return !removed.Contains(d); }));
            });
            await Say("Removed " + removed.Count + ", freeing " + Ui.Size(PageTools.Bytes(removed)) + "." + (kept.Count > 0 ? "\n\nKept (still in use, or refused):\n" + string.Join("\n", kept) : ""));
        }
    }

    // ----- Biggest files -----

    public class BiggestFilesPage : ToolPage
    {
        public readonly ComboBox Drive;
        public readonly CheckBox Skip;
        public readonly Button Look, OpenButton;

        public static Task<Page> Make(MenuPick pick) { return Task.FromResult<Page>(new BiggestFilesPage(Drives(), pick)); }

        // The drives in the PC, Windows' own first.
        static List<string> Drives()
        {
            string own = Environment.GetEnvironmentVariable("SystemDrive");
            return DriveInfo.GetDrives().Where(delegate(DriveInfo d) { try { return d.DriveType == DriveType.Fixed && d.IsReady && d.TotalSize > 0; } catch (IOException) { return false; } catch (UnauthorizedAccessException) { return false; } })
                .Select(delegate(DriveInfo d) { return d.Name.TrimEnd('\\'); }).OrderBy(delegate(string d) { return !d.Equals(own, StringComparison.OrdinalIgnoreCase); }).ThenBy(delegate(string d) { return d; }, StringComparer.Ordinal).ToList();
        }

        public BiggestFilesPage(List<string> drives, MenuPick pick = null) : base("Biggest files", 1000, 640)
        {
            AddColumn("File", 290); AddColumn("Folder"); AddColumn("Size", 90, right: true); AddColumn("Changed", 150);
            Drive = Ui.Combo(drives, null, "Drive");
            Drive.MinWidth = 80;
            if (drives.Count > 0) Drive.SelectedIndex = pick != null && pick.Name != null ? Math.Max(0, drives.IndexOf(pick.Name)) : 0;
            AddFilter("Drive", Drive);
            Skip = Ui.CheckBox("leave out programs and games", false);
            AddFilter("", Skip);
            Look = Ui.Button("Look", "AccentButton");
            Look.MinWidth = 88;
            AddFilter("", Look);
            OpenButton = AddButton("Open its folder");
            OpenButton.IsEnabled = false;
            Ui.Tip(OpenButton, "Shows the file picked in File Explorer");
            AddSeeAll();
            Summary.Text = "See what fills a drive: pick it and press Look to list its 200 biggest files (50 MB or more). It can take a minute, and nothing is deleted.";
            Empty.Text = "No drive looked at yet: press Look.";
            FirstFocus = Look;
            Selected += delegate(Row r) { OpenButton.IsEnabled = r != null; };
            Ui.On(OpenButton, Title, delegate { if (SelectedRow != null) PageTools.ShowFile((string)SelectedRow.Data); });
            DoubleClicked += delegate(Row r) { PageTools.ShowFile((string)r.Data); };
            Ui.On(Look, Title, async delegate
            {
                string drive = Drive.SelectedItem as string ?? "";
                Summary.Text = "Looking at " + drive + " ... This can take a minute. " + (Alone ? "Closing this window" : "Going back") + " stops it.";
                Empty.Text = "Looking...";
                Fill(await Busy(Engine.Apart("Get-BiggestFiles", Gone, "Root", drive + "\\", "SkipApps", Skip.IsChecked == true)), drive);
            });
            Sort(2, true);
        }

        protected override MenuPick SeeAll() { return new MenuPick { Name = Drive.SelectedItem as string }; }

        public void Fill(List<PSObject> files, string drive)
        {
            Summary.Text = files.Count == 0 ? "" : "The " + files.Count + " biggest files on " + drive + " (50 MB or more), " + Ui.Size(PageTools.Bytes(files)) + " in all.";
            Empty.Text = "No files of 50 MB or more on " + drive + ".";
            Note.Text = files.Count == 0 ? "" : "Double-click one to see it in File Explorer; nothing is deleted here. Windows' own folders, and OneDrive files that are only online, are left out. To clear a program's files, uninstall the program.";
            SetRows(files.Select(delegate(PSObject f)
            {
                string path = Engine.Text(f, "Path");
                double bytes = Engine.Number(f, "Bytes");
                object changed = Engine.Get(f, "Modified");
                return new Row(Path.GetFileName(path), Path.GetDirectoryName(path), Ui.Size(bytes), PageTools.Date(changed)) { Data = path, Tip = path, Sort = new object[] { null, null, bytes, PageTools.Order(changed) } };
            }));
            OpenButton.IsEnabled = SelectedRow != null;
        }
    }

    // ----- Duplicate files -----

    public class DuplicatesPage : ToolPage
    {
        class Copy { public string Path; public double Bytes; }

        public readonly Button RemoveButton;
        readonly object run;       // when they were found
        List<PSObject> groups;     // a file each: Bytes, Count, Wasted, Paths

        public static async Task<Page> Make(MenuPick pick)
        {
            string title = await PageTools.Setting("DuplicateFilesEveryDays");
            PSObject state = PageTools.One(await Engine.Call("Get-StepState", "Key", "duplicate-files"));
            if (state != null) return new DuplicatesPage(state, title);
            pick.Message = "No search for duplicate files yet: a run looks for them every few days (\"" + title + "\" in the settings).";
            return null;
        }

        // setting: what the one that says how often runs look is called.
        public DuplicatesPage(PSObject state, string setting) : base("Duplicate files", 1000, 640)
        {
            // No box that ticks all: one copy of each file has to stay.
            TickBoxes = true; TickHeader = false;
            AddColumn("Copy"); AddColumn("Size", 90, right: true);
            Empty.Text = "No duplicate files left from the last search.\nRuns look again every few days (\"" + setting + "\" in the settings).";
            Note.Text = "They look the same: the size, and the content at the start, middle and end. Before one goes, all of it is compared with the copy you keep. Program and game folders and OneDrive are left out.";
            RemoveButton = AddButton("To the Recycle Bin...", needsTicks: true);
            Ui.Tip(RemoveButton, "Sends the ticked copies to the Recycle Bin, after asking");
            CountText = delegate(List<Row> ticked) { return TickedText(ticked, delegate(Row r) { return ((Copy)r.Data).Bytes; }, "copy", "copies"); };
            Ui.On(RemoveButton, Title, async delegate { await Remove(); });
            run = Engine.Get(state, "Run"); groups = Engine.List(state, "Groups");
            Fill();
        }

        static List<string> Paths(PSObject group) { return PageTools.Texts(Engine.List(group, "Paths")); }

        void Fill()
        {
            Summary.Text = groups.Count == 0 ? "" : Ui.Count(groups.Count, "file") + " stored more than once, " + Ui.Size(groups.Sum(delegate(PSObject g) { return Engine.Number(g, "Wasted"); })) + " in extra copies. Found by the run " + PageTools.RunDate(run) + ". Tick the copies you don't need; one of each has to stay.";
            var seen = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
            var rows = new List<Row>();
            foreach (PSObject g in groups)
            {
                List<string> paths = Paths(g);
                double bytes = Engine.Number(g, "Bytes");
                // Two files can have the same name and size: a heading each, or they'd look like copies of one another.
                string heading = Engine.Text(g, "Count") + " copies of " + Path.GetFileName(paths.FirstOrDefault()) + ", " + Ui.Size(bytes) + " each";
                int times;
                seen.TryGetValue(heading, out times);
                seen[heading] = ++times;
                if (times > 1) heading += " (another file, " + times + ")";
                foreach (string p in paths) rows.Add(new Row(p, Ui.Size(bytes)) { Data = new Copy { Path = p, Bytes = bytes }, Group = heading, Tip = p, Sort = new object[] { null, bytes } });
            }
            SetRows(rows);
        }

        async Task Remove()
        {
            string[] ticked = Ticked.ConvertAll(delegate(Row r) { return ((Copy)r.Data).Path; }).ToArray();
            if (ticked.Length == 0) { await Say("Tick the copies to remove first."); return; }
            string say = null, icon = "Information";
            // (One wait for all of it: nothing on the page changes between the checks, the question and the removing.)
            await Busy(async delegate
            {
                var known = new HashSet<string>(groups.SelectMany(Paths), StringComparer.OrdinalIgnoreCase);
                if (!ticked.All(known.Contains)) { Fill(); say = "The list was out of date, and is right again now. Tick the copies once more."; return; }
                List<string> all = PageTools.Texts(await Engine.Call("Select-FullyTickedGroups", "Groups", groups.ToArray(), "Ticked", ticked));
                if (all.Count > 0) { say = "Leave at least one copy of each file unticked:\n" + string.Join("\n", all); return; }
                List<string> last = PageTools.Texts(await Engine.Call("Select-GroupsWithoutCopy", "Groups", groups.ToArray(), "Ticked", ticked));
                if (last.Count > 0) { say = "Nothing was removed. The copies you'd keep of these aren't there any more, so the ticked ones may be the last:\n" + string.Join("\n", last); icon = "Warning"; return; }
                if (IsGone || await Ask("Send " + Ui.Count(ticked.Length, "copy", "copies") + " to the Recycle Bin?\n\nYou can get them back from there until it's emptied.", "To the Recycle Bin", icon: "Warning") != "Yes") return;

                Summary.Text = "Comparing the files...";
                var odd = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
                // (This may take long, and leaving the page ends it: nothing is removed then.)
                try { foreach (PSObject o in await Busy(Engine.Apart("Compare-WithKeptCopy", Gone, "Groups", groups.ToArray(), "Ticked", ticked))) odd[Engine.Text(o, "Path")] = Engine.Text(o, "Why"); }
                catch { Fill(); throw; }
                var gone = new List<string>(); var failed = new List<string>();
                string unsaved;
                Stays = true;
                try
                {
                    foreach (string p in ticked)
                    {
                        if (IsGone) break;
                        string why;
                        if (odd.TryGetValue(p, out why)) { failed.Add(p + ": " + why); continue; }
                        try { await Engine.Call("Remove-FileToRecycleBin", "Path", p); gone.Add(p); }
                        catch (Exception e) { failed.Add(p + ": " + e.Message); }
                    }
                    groups = await Engine.Call("Remove-PathsFromGroups", "Groups", groups.ToArray(), "Removed", gone.ToArray());
                    Fill();
                    unsaved = Engine.Text(PageTools.One(await PageTools.Script("param($When, $Left) Save-WindowList { Save-StepState 'duplicate-files' ([pscustomobject]@{ Run = $When; Groups = @($Left) }) }", run, groups.ToArray())));
                }
                finally { Stays = false; if (!IsGone) Host.ChangedSomething(); }
                say = "Sent " + Ui.Count(gone.Count, "copy", "copies") + " to the Recycle Bin." + (failed.Count > 0 ? "\n\nCouldn't move:\n" + string.Join("\n", failed) : "") + (unsaved != "" ? "\n\n" + unsaved : "");
            });
            if (say != null) await Say(say, icon);
        }
    }

    // ----- Restore points -----

    public class RestorePointsPage : ToolPage
    {
        public readonly Button Create, OpenButton;

        public static Task<Page> Make(MenuPick pick) { return Task.FromResult<Page>(new RestorePointsPage()); }

        public RestorePointsPage() : base("Restore points")
        {
            AddColumn("Created", 210); AddColumn("Made when", 170); AddColumn("Description");
            Create = AddButton("Create one now");
            OpenButton = AddButton("Open System Restore");
            Empty.Text = "Looking for the restore points...";
            Ui.On(OpenButton, Title, delegate { using (PageTools.Run("rstrui.exe", "")) { } });
            Ui.On(Create, Title, async delegate
            {
                string said = "";
                await Act(async delegate
                {
                    said = Engine.Text(PageTools.One(await Engine.Call("New-RestorePointNow")));
                    try { Fill(PageTools.One(await Look())); } catch (Exception) { }   // what's listed stays
                });
                await Say(said);
            });
        }

        static Task<List<PSObject>> Look() { return PageTools.Script("@{ Points = @(Get-RestorePoints); Space = Get-RestorePointSpace }"); }

        public override async Task Opened()
        {
            try { Fill(PageTools.One(await Busy(Look()))); }
            catch (OperationCanceledException) { throw; }
            catch (Exception e) { Empty.Text = "Couldn't read the restore points: " + e.Message; }
        }

        // found: Points (Get-RestorePoints, newest first) and Space (Get-RestorePointSpace).
        public void Fill(PSObject found)
        {
            List<PSObject> points = Engine.List(found, "Points");
            string space = Engine.Text(found, "Space");
            Empty.Text = "No restore points.\nCreate one now makes the first, and turns System Restore on if it is off. Runs make one too.";
            Summary.Text = points.Count == 0 ? "" : Ui.Count(points.Count, "restore point") + "; the newest is from " + ((DateTime)Engine.Get(points[0], "Created")).ToString("dddd d MMMM yyyy, HH:mm", PageTools.En) + ".";
            Note.Text = "To go back to one, press Open System Restore and follow Windows' steps. The PC restarts; your own files stay, but apps and drivers installed since then are removed. Windows makes at most one point a day."
                + (space != "" ? " They use " + space + " on " + Environment.GetEnvironmentVariable("SystemDrive") + " (the limit is in the settings, under Cleanup)." : "");
            SetRows(points.Select(delegate(PSObject p)
            {
                var made = (DateTime)Engine.Get(p, "Created");
                string text = Engine.Text(p, "Description");
                return new Row(made.ToString("d MMMM yyyy, HH:mm", PageTools.En), Engine.Text(p, "Type"), text) { Data = p, Tip = text, Sort = new object[] { made } };
            }));
        }
    }
}
