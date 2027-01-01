// The pages about apps: the ones you don't use, what starts with Windows, more tools for runs to update, and programs they can't.

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Management.Automation;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;

namespace UpdateWindowsApp
{
    // ----- Unused apps -----

    public class UnusedAppsPage : ToolPage
    {
        public readonly Button Uninstall, Ignore;
        PSObject state;   // Read-UnusedAppsState

        public static async Task<Page> Make(MenuPick pick)
        {
            PSObject state = PageTools.One(await PageTools.Script("param($Logs) $list = Read-UnusedAppsState $Logs; if ($list) { Select-StillInstalledApps $list }", App.LogRoot));
            if (state != null) return new UnusedAppsPage(state, pick);
            pick.Message = "No list yet: the next run looks for apps you no longer use.";
            return null;
        }

        public UnusedAppsPage(PSObject state, MenuPick pick = null) : base("Unused apps", 900, 640)
        {
            TickBoxes = true;
            AddColumn("App"); AddColumn("Size", 110, right: true); AddColumn("Last used", 210);
            Ignore = AddButton("Leave out of the list", needsTicks: true);
            Uninstall = AddButton("Uninstall...", needsTicks: true);
            Ui.Tip(Ignore, "Keeps the ticked apps, and doesn't list them here again");
            Ui.Tip(Uninstall, "Opens the ticked apps' uninstallers, one by one");
            Ui.Shield(Uninstall);
            CountText = delegate(List<Row> ticked) { return TickedText(ticked, delegate(Row r) { return Engine.Number(r.Data, "Bytes"); }, "app"); };
            Ui.On(Ignore, Title, async delegate { await LeaveOut(); });
            Ui.On(Uninstall, Title, async delegate { await Remove(); });
            Sort(1, true);
            Fill(state);
            if (pick != null && pick.Again) { TickAll(delegate(Row r) { return pick.Has(Mark((PSObject)r.Data)); }); SayAgain(pick, Uninstall); }
        }

        // An app in this list, also when another has the same name.
        static string Mark(PSObject app) { return Name(app) + "|" + Engine.Text(app, "Bytes"); }

        List<PSObject> Apps { get { return Engine.List(state, "Apps"); } }
        static string Name(PSObject app) { return Engine.Text(app, "Name"); }
        List<PSObject> Picked { get { return Ticked.ConvertAll(delegate(Row r) { return (PSObject)r.Data; }); } }

        void Fill(PSObject now)
        {
            state = now;
            List<PSObject> apps = Apps;
            string run = PageTools.RunDate(Engine.Get(state, "Run"));
            Summary.Text = apps.Count == 0 ? "" : Ui.Count(apps.Count, "app") + " not opened in " + Engine.Text(state, "Days") + " days or more, " + Ui.Size(PageTools.Bytes(apps)) + " in all. Found by the run " + run + ". Tick the ones you don't need.";
            Empty.Text = "No unused apps, as of the run " + run + ".\nThe next run looks again.";
            Note.Text = apps.Count == 0 ? "" : "Last used: when Windows last started one of its programs (its records go back to " + PageTools.Date(Engine.Get(state, "Since")) + "). An app that only works in the background can be listed while you still need it.";
            CountNote.Text = apps.Count == 0 ? "" : "Uninstall asks for each app. Leave out keeps it and hides it here.";
            SetRows(apps.Select(delegate(PSObject a)
            {
                string used = Engine.Text(a, "LastUsed");
                double bytes = Engine.Number(a, "Bytes");
                return new Row(Name(a), Ui.Size(bytes), used == "" ? "not since the records began" : PageTools.Date(Engine.Get(a, "LastUsed"))) { Data = a, Tip = Name(a), Sort = new object[] { null, bytes, used } };
            }));
        }

        // "" when that worked, else a sentence that says it didn't. (The page shows the new list first, so it's right all the same.)
        async Task<string> Save()
        {
            return Engine.Text(PageTools.One(await PageTools.Script("param($Logs, $List) Save-WindowList { Save-UnusedAppsState $Logs $List }", App.LogRoot, state)));
        }

        async Task LeaveOut()
        {
            string[] names = Picked.ConvertAll(Name).ToArray();
            if (names.Length == 0) { await Say("Tick the apps to leave out first."); return; }
            string wrong = null, unsaved = "", title = "";
            await Act(async delegate
            {
                try { await Engine.Call("Add-LocalSettingItems", "Root", App.Root, "Name", "UnusedAppsIgnore", "Items", names); }
                catch (Exception e) { wrong = e.Message; return; }
                Fill(PageTools.One(await Engine.Call("Remove-AppsFromUnusedState", "State", state, "Names", names)));
                // (If this fails, the settings leave them out at the next run all the same.)
                unsaved = await Save();
                title = await PageTools.Setting("UnusedAppsIgnore");
            });
            if (wrong != null) { await Say("Couldn't save the settings: " + wrong, "Error"); return; }
            await Say("Left out of the list from now on: " + string.Join(", ", names) + ".\n\nTo list them again, take them out of \"" + title + "\" in the settings (Health checks)." + (unsaved != "" ? "\n\n" + unsaved : ""));
        }

        async Task Remove()
        {
            List<PSObject> picked = Picked;
            if (picked.Count == 0) { await Say("Tick the apps to uninstall first."); return; }
            // For the restore point, and so that the uninstallers don't each ask.
            if (!await MayChange(new MenuPick { Ticks = picked.ConvertAll(Mark).ToArray() })) return;
            var lines = new List<string>();
            await Act(async delegate
            {
                var started = new List<string>(); var skipped = new List<string>();
                foreach (PSObject app in picked)
                {
                    if (IsGone) break;
                    string name = Name(app);
                    // What the registry says now, not what the list has.
                    PSObject now = PageTools.One(await Engine.Call("Get-CurrentUninstall", "App", app));
                    if (now == null) { skipped.Add(name + " (it isn't as the list has it any more: the next run looks again)"); continue; }
                    PSObject command = PageTools.One(await Engine.Call("ConvertTo-UninstallCommand", "Text", Engine.Text(now, "Text")));
                    if (command == null) { skipped.Add(name + " (it has no uninstaller of its own: try Windows Settings > Apps > Installed apps)"); continue; }
                    string url = Engine.Text(command, "Url");
                    bool several = picked.Count > 1, forUser = Engine.Flag(now, "User");
                    string how = forUser ? "It is installed for you only: Windows' list of installed apps opens. Uninstall it there."
                        : "Its own uninstaller opens: follow it there. It starts " + (url != "" ? url : Engine.Text(command, "File")) + ".";
                    string question = "Uninstall " + name + " (" + Ui.Size(Engine.Number(app, "Bytes")) + ")?\n\n" + how + " To get the app back you'd install it again.";
                    if (IsGone) break;
                    // (Several: No goes on with the next one, Cancel stops.)
                    string answer = several ? await Ask(question, "Uninstall", "Skip this one", "Cancel", "Warning") : await Ask(question, "Uninstall", icon: "Warning");
                    if (answer == "Cancel" || IsGone) break;
                    if (answer != "Yes") continue;
                    if (forUser) { App.Open("ms-settings:appsfeatures"); started.Add(name); continue; }
                    if (started.Count == 0) await PageTools.RestorePoint("uninstalling " + name);
                    if (IsGone) break;
                    try { await Start(command, app); started.Add(name); }
                    catch (Exception e) { skipped.Add(name + " (" + e.Message + ")"); }
                }
                List<string> before = Apps.ConvertAll(Name);
                Fill(PageTools.One(await Engine.Call("Select-StillInstalledApps", "State", state)));
                List<string> left = Apps.ConvertAll(Name);
                List<string> gone = before.FindAll(delegate(string n) { return !PageTools.Has(left, n); });
                string unsaved = await Save();
                List<string> waiting = started.FindAll(delegate(string n) { return !PageTools.Has(gone, n); });
                if (gone.Count > 0) lines.Add("Uninstalled: " + string.Join(", ", gone) + ".");
                if (waiting.Count > 0) lines.Add("Still installed: " + string.Join(", ", waiting) + ". Its uninstaller may still be open (or was cancelled); Steam and other launchers finish it there. The list drops it once it's gone.");
                if (skipped.Count > 0) lines.Add("Not uninstalled: " + string.Join("; ", skipped) + ".");
                if (unsaved != "") lines.Add(unsaved);
            });
            if (lines.Count > 0) await Say(string.Join("\n\n", lines));
        }

        // How long it looks whether an uninstaller is still there, for the tests too.
        public static TimeSpan Longest = TimeSpan.FromMinutes(15), Between = TimeSpan.FromSeconds(1);

        // Runs an uninstaller and waits until it has closed, and what it started: many go on in a copy of themselves, for as long as
        // the app is still there. A link (steam://...) goes to the app that owns it, and isn't waited for.
        static async Task Start(PSObject command, PSObject app)
        {
            string url = Engine.Text(command, "Url");
            if (url != "") { App.Open(url); return; }   // not as administrator
            using (Process p = PageTools.Run(Engine.Text(command, "File"), Engine.Text(command, "Arguments").Trim()))
            {
                if (p == null) return;
                while (!p.HasExited) await Task.Delay(200);
                DateTime until = DateTime.UtcNow + Longest;
                while (DateTime.UtcNow < until && Engine.List(await Engine.Call("Test-UninstallGoesOn", "App", app, "Id", p.Id)).Exists(LanguagePrimitives.IsTrue)) await Task.Delay(Between);
            }
        }
    }

    // ----- What starts with Windows -----

    public class StartupAppsPage : ToolPage
    {
        public readonly Button Store, ApplyButton;

        public static Task<Page> Make(MenuPick pick) { return Task.FromResult<Page>(new StartupAppsPage(pick)); }

        MenuPick pick;
        public StartupAppsPage(MenuPick pick = null) : base("What starts with Windows", 1000, 640)
        {
            this.pick = pick;
            Switches = true;
            AddColumn("Name", 240); AddColumn("Starts for", 190); AddColumn("What it runs");
            Empty.Text = "Looking at what starts with Windows...";
            Note.Text = "Apps from the Microsoft Store aren't in this list: Store apps opens their switches in Windows Settings. You can switch anything back on here. A scheduled task that's off doesn't run at its other times either.";
            Store = AddButton("Store apps...");
            Ui.On(Store, Title, delegate { App.Open("ms-settings:startupapps"); });
            AddSeeAll();
            ApplyButton = AddButton("Apply", true);
            Ui.Tip(ApplyButton, "Switches what you changed, from the next sign-in");
            Ui.On(ApplyButton, Title, async delegate { await Apply(); });
            CountText = delegate
            {
                int n = Changes.Count;
                ApplyButton.IsEnabled = n > 0;
                CountNote.Text = n > 0 ? "Nothing changes before you press Apply." : "";
                return n > 0 ? Ui.Count(n, "change") + " to apply" : "";
            };
            Update();
        }

        public override async Task Opened()
        {
            Fill(await Busy(Engine.Call("Get-StartupApps")));
            if (pick == null || !pick.Again) return;
            // What was switched before the window opened again.
            foreach (Row r in Rows) if (pick.Has("+" + Mark(r))) r.Ticked = true; else if (pick.Has("-" + Mark(r))) r.Ticked = false;
            SayAgain(pick, ApplyButton);
            pick = null;
        }

        static string Mark(Row r) { return Engine.Text(r.Data, "Key"); }
        protected override MenuPick SeeAll() { return new MenuPick { Ticks = Changes.ConvertAll(delegate(Row r) { return (r.Ticked ? "+" : "-") + Mark(r); }).ToArray() }; }
        // Your own ones don't need an administrator; what starts for everyone and scheduled tasks do.
        static bool Yours(Row r) { return "HKCU".Equals(Engine.Text(Engine.Get(r.Data, "Switch"), "Hive"), StringComparison.OrdinalIgnoreCase); }
        public override Task<bool> MayClose() { return ConfirmClose(Changes.Count, Apply); }

        // Where it's set, in words (Format-StartupWhere).
        public static string Where(string where)
        {
            string w = where.ToLowerInvariant(), who = w.Contains("all users") ? "Everyone" : w.Contains("(you)") ? "Only you" : null;
            return who == null ? where : w.StartsWith("startup folder", StringComparison.Ordinal) ? who + " (Startup folder)" : who;
        }

        public void Fill(List<PSObject> all)
        {
            List<PSObject> apps = all.OrderBy(delegate(PSObject a) { return !Engine.Flag(a, "Enabled"); })
                .ThenBy(delegate(PSObject a) { return Engine.Text(a, "Where"); }, StringComparer.CurrentCultureIgnoreCase)
                .ThenBy(delegate(PSObject a) { return Engine.Text(a, "Name"); }, StringComparer.CurrentCultureIgnoreCase).ToList();
            Empty.Text = "Nothing starts with Windows.";
            Summary.Text = apps.Count == 0 ? "" : apps.Count(delegate(PSObject a) { return Engine.Flag(a, "Enabled"); }) + " of the " + apps.Count + " listed here start with Windows. Switch off what you don't need: it stays installed and works when you open it. Not sure? Leave it on.";
            SetRows(apps.Select(delegate(PSObject a)
            {
                string command = Engine.Text(a, "Command");
                return new Row(Engine.Text(a, "Name"), Where(Engine.Text(a, "Where")), command) { Data = a, Ticked = Engine.Flag(a, "Enabled"), Tip = command };
            }));
        }

        // The rows whose switch differs from whether they're on.
        public List<Row> Changes { get { return Rows.FindAll(delegate(Row r) { return r.Ticked != Engine.Flag(r.Data, "Enabled"); }); } }

        async Task<bool> Apply()
        {
            List<Row> changes = Changes;
            if (!changes.TrueForAll(Yours) && !await MayChange(SeeAll())) return false;
            var failed = new List<string>();
            int tried = 0;
            bool looked = true;
            await Act(async delegate
            {
                foreach (Row r in changes)
                {
                    if (IsGone) break;
                    tried++;
                    try { await Engine.Call("Set-StartupAppEnabled", "App", r.Data, "Enabled", r.Ticked); }
                    catch (Exception e) { failed.Add(Engine.Text(r.Data, "Name") + ": " + e.Message); }
                }
                try { Fill(await Engine.Call("Get-StartupApps")); }
                catch (OperationCanceledException) { throw; }
                catch (Exception e) { failed.Add("(looking again) " + e.Message); looked = false; }
            });
            int done = tried - failed.Count + (looked ? 0 : 1);
            await Say((done > 0 ? "Switched " + Ui.Count(done, "app") + ". It counts from the next sign-in." : "Nothing was switched.") + (failed.Count > 0 ? "\n\nCouldn't switch:\n" + string.Join("\n", failed) : ""));
            return failed.Count == 0;
        }
    }

    // ----- Tips, suggestions and ads -----

    public class QuietPage : ToolPage
    {
        public readonly Button AllOff, ApplyButton;

        public static async Task<Page> Make(MenuPick pick)
        {
            // They belong to the account this runs with.
            if (App.IsAdmin() && Engine.Text(PageTools.One(await PageTools.Script("[bool](Test-OtherAccount)"))) == "True")
            {
                pick.Message = "You opened this with another account's password, so these switches would be that account's, not yours. Windows' own are in Settings, under Personalization, System > Notifications, and Privacy.";
                return null;
            }
            return new QuietPage();
        }

        public QuietPage() : base("Tips, suggestions and ads", 1000, 640)
        {
            Switches = true;
            AddColumn("What", 250); AddColumn("Where", 150); AddColumn("What it is");
            Empty.Text = "Looking at the switches...";
            Note.Text = "Only for you: other people on this PC have their own. Nothing is removed, and you can switch anything back on here. A big Windows update may switch some on again.";
            AllOff = AddButton("Switch all off");
            Ui.Tip(AllOff, "Puts every switch here to off. Nothing changes before you press Apply");
            Ui.On(AllOff, Title, delegate { TickAll(false); });
            ApplyButton = AddButton("Apply", true);
            Ui.Tip(ApplyButton, "Switches what you changed");
            Ui.On(ApplyButton, Title, async delegate { await Apply(); });
            CountText = delegate(List<Row> on)
            {
                int n = Changes.Count;
                ApplyButton.IsEnabled = n > 0;
                AllOff.IsEnabled = on.Count > 0;
                CountNote.Text = n > 0 ? "Nothing changes before you press Apply." : "";
                return n > 0 ? Ui.Count(n, "change") + " to apply" : "";
            };
            Update();
        }

        public override async Task Opened() { Fill(await Busy(Engine.Call("Get-QuietSwitches"))); }
        public override Task<bool> MayClose() { return ConfirmClose(Changes.Count, Apply); }

        void Fill(List<PSObject> all)
        {
            int on = all.Count(delegate(PSObject q) { return Engine.Flag(q, "Enabled"); });
            Summary.Text = on == 0 ? "All of these are off." : "Windows shows " + on + " of these " + all.Count + " to you. Switch off what you don't want to see.";
            SetRows(all.Select(delegate(PSObject q) { return new Row(Engine.Text(q, "Name"), Engine.Text(q, "Where"), Engine.Text(q, "What")) { Data = q, Ticked = Engine.Flag(q, "Enabled"), Tip = Engine.Text(q, "What") }; }));
        }

        // The rows whose switch differs from how it is.
        public List<Row> Changes { get { return Rows.FindAll(delegate(Row r) { return r.Ticked != Engine.Flag(r.Data, "Enabled"); }); } }

        async Task<bool> Apply()
        {
            List<Row> changes = Changes;
            var failed = new List<string>();
            int done = 0;
            await Act(async delegate
            {
                foreach (Row r in changes)
                {
                    if (IsGone) break;
                    try { await Engine.Call("Set-QuietSwitch", "Key", Engine.Text(r.Data, "Key"), "Enabled", r.Ticked); done++; }
                    catch (Exception e) { failed.Add(Engine.Text(r.Data, "Name") + ": " + e.Message); }
                }
                Fill(await Engine.Call("Get-QuietSwitches"));
            });
            await Say((done > 0 ? "Switched " + done + ". Some of it only shows after you sign in again." : "Nothing was switched.") + (failed.Count > 0 ? "\n\nCouldn't switch:\n" + string.Join("\n", failed) : ""));
            return failed.Count == 0;
        }
    }

    // ----- Picking apps to update -----

    public class PickAppsPage : ToolPage
    {
        public readonly Button Again, UpdateButton;

        public static Task<Page> Make(MenuPick pick) { return Task.FromResult<Page>(new PickAppsPage()); }

        public PickAppsPage() : base("Pick apps to update", 1000, 640)
        {
            TickBoxes = true; Noun = "app";
            AddColumn("App"); AddColumn("You have", 190); AddColumn("New", 190);
            Empty.Text = Looking;
            Again = AddButton("Look again");
            Ui.On(Again, Title, async delegate { await Look(); });
            UpdateButton = AddButton("Update the ticked ones", true, needsTicks: true);
            Ui.Tip(UpdateButton, "Updates only these, in a window of its own");
            Ui.Shield(UpdateButton);
            Ui.On(UpdateButton, Title, async delegate { await Start(); });
        }

        const string Looking = "Asking winget which apps have an update. This takes a few seconds...";

        public override Task Opened() { return Look(); }

        async Task Look()
        {
            Summary.Text = Note.Text = CountNote.Text = "";
            Empty.Text = Looking;
            SetRows(new Row[0]);
            List<PSObject> apps;
            try
            {
                apps = await Busy(async delegate
                {
                    List<PSObject> leave = await Engine.Script("param($Root) Update-RunSettings $Root; @($Run.Settings.WingetExclude) + @($Run.Settings.KeepPackages) | Where-Object { \"$_\".Trim() } | ForEach-Object { \"$_\".Trim() }", App.Root);
                    return await Engine.Apart("Get-AppUpdates", Gone, "LeaveOut", PageTools.Texts(leave).ToArray());
                });
            }
            catch (OperationCanceledException) { throw; }
            catch (Exception e) { Empty.Text = Menu.Capital(e.Message); return; }
            Empty.Text = "Every app that winget knows is up to date.";
            Summary.Text = apps.Count == 0 ? "" : Ui.Count(apps.Count, "app") + (apps.Count == 1 ? " has" : " have") + " an update. Tick the ones to update now; the others wait for the next run.";
            Note.Text = apps.Count == 0 ? "" : "Save your work in the apps you tick: one may close while it's updated. Windows itself, Store apps and the ones you leave alone in the settings aren't in this list.";
            SetRows(apps.Select(delegate(PSObject a)
            {
                string id = Engine.Text(a, "Id");
                return new Row(Engine.Text(a, "Name"), Engine.Text(a, "Version"), Engine.Text(a, "Available")) { Data = id, Tip = id, NoTick = !Menu.AppId(id) };
            }).OrderBy(delegate(Row r) { return r.Cells[0]; }, StringComparer.CurrentCultureIgnoreCase));
        }

        async Task Start()
        {
            List<Row> picked = Ticked;
            if (picked.Count == 0) return;
            if (Runs.Going()) { await Say("A run is going on. Update these once it has finished."); return; }
            App.Start(new[] { "-Window", "Run", "-Apps", "\"" + string.Join(",", picked.ConvertAll(delegate(Row r) { return (string)r.Data; })) + "\"" });
            TickAll(false);   // a second click starts no second one
            CountNote.Text = "The update has a window of its own. Press Look again once it's done.";
        }
    }

    // ----- Extra steps -----

    public class ExtraStepsPage : ToolPage
    {
        class Step { public string Name; public bool On; }   // On: as it's saved

        public readonly Button ApplyButton;
        List<PSObject> tools = new List<PSObject>();
        List<string> found = new List<string>();

        public static Task<Page> Make(MenuPick pick) { return Task.FromResult<Page>(new ExtraStepsPage()); }

        public ExtraStepsPage() : base("Extra steps", 860, 560)
        {
            Switches = true;
            AddColumn("Step", 240); AddColumn("What it updates");
            Summary.Text = "Things this PC has that runs can update too. Switch on the ones you want: every full run then updates them.";
            Empty.Text = "Looking at what this PC has...";
            ApplyButton = AddButton("Apply", true);
            Ui.Tip(ApplyButton, "Saves what you switched, for the next run");
            Ui.On(ApplyButton, Title, async delegate { await Apply(); });
            CountText = delegate
            {
                int n = Changes;
                ApplyButton.IsEnabled = n > 0;
                CountNote.Text = n > 0 ? "Nothing changes before you press Apply." : "";
                return n > 0 ? Ui.Count(n, "change") + " to apply" : "";
            };
            Update();
        }

        public int Changes { get { return Rows.Count(delegate(Row r) { return r.Ticked != ((Step)r.Data).On; }); } }

        public override async Task Opened()
        {
            // What a step file does already isn't offered.
            PSObject r = PageTools.One(await Busy(PageTools.Script(@"param($From) Update-RunSettings $From
$have = @(Get-AllSteps $From | Where-Object { -not $_.Extra } | ForEach-Object { $_.Name })
@{ Tools = @(& $KnownToolsPath | Where-Object { $have -notcontains $_.Name }); Path = $KnownToolsPath; On = @($Run.Settings.ExtraSteps) }", App.Root)));
            tools = Engine.List(r, "Tools");
            found = PageTools.Texts(await Busy(Engine.Apart("Find-KnownTools", Gone, "Path", Engine.Text(r, "Path"))));
            Fill(PageTools.Texts(Engine.List(r, "On")));
        }
        public override Task<bool> MayClose() { return ConfirmClose(Changes, Apply); }

        void Fill(List<string> on)
        {
            List<PSObject> shown = tools.FindAll(delegate(PSObject t) { string n = Engine.Text(t, "Name"); return PageTools.Has(found, n) || PageTools.Has(on, n); });
            if (shown.Count == 0) Summary.Text = "";
            Empty.Text = "Nothing more: runs already update all the tools they found on this PC.\nThey look for new ones at every run.";
            Note.Text = shown.Count == 0 ? "" : "Most of these couldn't be tested on a real PC yet: after switching one on, look at the first run's report. They run as administrator, like every step.";
            SetRows(shown.Select(delegate(PSObject t)
            {
                string name = Engine.Text(t, "Name"), note = Engine.Text(t, "Note"), text = Engine.Text(t, "Help") + (PageTools.Has(found, name) ? "" : " (not found on this PC now)");
                bool isOn = PageTools.Has(on, name);
                return new Row(name, text) { Data = new Step { Name = name, On = isOn }, Ticked = isOn, Tip = note != "" ? text + ". " + note : text };
            }));
        }

        async Task<bool> Apply()
        {
            int n = Changes;
            string[] listed = Rows.ConvertAll(delegate(Row r) { return ((Step)r.Data).Name; }).ToArray(), ticked = Ticked.ConvertAll(delegate(Row r) { return ((Step)r.Data).Name; }).ToArray();
            string wrong = null;
            await Act(async delegate
            {
                List<PSObject> on = null;
                // Names that aren't in the list (typed in the settings) stay.
                try
                {
                    on = await PageTools.Script(@"param($From, $Listed, $Ticked) Update-RunSettings $From
$now = @($Run.Settings.ExtraSteps | Where-Object { $_ -and $Listed -notcontains $_ }) + @($Ticked)
$Run.Settings.ExtraSteps = @(Add-LocalSettingItems $From 'ExtraSteps' $now -Replace)
$now", App.Root, listed, ticked);
                }
                catch (Exception e) { wrong = e.Message; return; }
                Fill(PageTools.Texts(on));
            });
            if (wrong != null) { await Say("Couldn't save the settings: " + wrong, "Error"); return false; }
            await Say("Saved " + Ui.Count(n, "change") + ". It counts from the next run.");
            return true;
        }
    }

    // ----- Programs to update yourself -----

    public class UnmanagedPage : ToolPage
    {
        public readonly Button Site;

        public static Task<Page> Make(MenuPick pick) { return Task.FromResult<Page>(new UnmanagedPage()); }

        public UnmanagedPage() : base("Programs to update yourself", 940, 640)
        {
            AddColumn("Program"); AddColumn("Version", 150); AddColumn("Made by", 220); AddColumn("Maker's page", 200);
            Empty.Text = "Asking winget what it knows. This takes a few seconds...";
            Site = AddButton("Open the maker's page");
            Site.IsEnabled = false;
            Ui.Tip(Site, "Opens the page the program itself names, in your browser");
            Selected += delegate(Row r) { Site.IsEnabled = r != null && Address(r) != ""; };
            Ui.On(Site, Title, async delegate { await Open(SelectedRow); });
            DoubleClicked += delegate(Row r) { Task t = Ui.Run(Title, async delegate { await Open(r); }, Root); };
        }

        static string Address(Row r) { return Engine.Text(r.Data, "Site"); }

        public override async Task Opened()
        {
            try { Fill(await Busy(Engine.Apart("Get-UnmanagedPrograms", Gone))); }
            catch (OperationCanceledException) { throw; }
            catch (Exception e) { Empty.Text = "Couldn't look: " + e.Message; }
        }

        public void Fill(List<PSObject> all)
        {
            Summary.Text = all.Count == 0 ? "" : "Runs can't update " + (all.Count == 1 ? "this program" : "these " + all.Count + " programs") + ": winget, the Store and Chocolatey don't know them. Some update themselves; look in the others now and then.";
            Empty.Text = "Nothing here: runs can update every program they found.";
            Note.Text = all.Count == 0 ? "" : "Left out: games (their launcher updates them), drivers, and Microsoft's own programs. Double-click one to open its maker's page.";
            SetRows(all.Select(delegate(PSObject p)
            {
                string site = Engine.Text(p, "Site"), name = Engine.Text(p, "Name"), page = "";
                Uri at;
                if (site != "" && Uri.TryCreate(site, UriKind.Absolute, out at)) page = at.Host.StartsWith("www.", StringComparison.OrdinalIgnoreCase) ? at.Host.Substring(4) : at.Host;
                return new Row(name, Engine.Text(p, "Version"), Engine.Text(p, "Publisher"), page) { Data = p, Tip = site != "" ? name + "\n" + site : name };
            }));
        }

        // Only a web page's address: any program can write these.
        async Task Open(Row row)
        {
            string site = row == null ? "" : Address(row);
            if (site != "" && (await Engine.Call("Test-WebAddress", "Text", site)).Exists(LanguagePrimitives.IsTrue)) App.Open(site);
        }
    }
}
