// The pages about what runs did: going back to an older version, comparing two runs, all reports, installing from a run's lists,
// and the steps' logs.

using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Management.Automation;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;

namespace UpdateWindowsApp
{
    // ----- Going back to an older version -----

    public class UndoPage : ToolPage
    {
        class Change { public PSObject It; public string Command; }   // Command: what goes back, or ""

        public readonly ComboBox RunBox;
        public readonly CheckBox Keep;
        public readonly Button Go;
        readonly List<PSObject> runs;   // Get-AppListRuns
        string pick;
        MenuPick again;
        int fills;

        // pick.Run and pick.Name (from the report's Go back link): a run and an app in it.
        public static async Task<Page> Make(MenuPick pick)
        {
            List<PSObject> runs = await PageTools.Script("param($Logs) Get-AppListRuns $Logs | Where-Object { $_.Before -and $_.After }", App.LogRoot);
            if (runs.Count > 0) return new UndoPage(runs, pick.Run, pick.Name) { again = pick };
            pick.Message = "No run has saved its lists of installed apps yet, so there's nothing to go back to. Runs save them when \"" + await PageTools.Setting("SaveAppLists") + "\" is on in the settings.";
            return null;
        }

        public UndoPage(List<PSObject> runs, string run, string name) : base("Go back to an older version", 1040, 620)
        {
            this.runs = runs; pick = name;
            AddColumn("Name", 0, 140); AddColumn("Installed with", 110); AddColumn("Before the run", 130); AddColumn("After the run", 130); AddColumn("Can it go back?", 170);
            List<string> names = runs.ConvertAll(delegate(PSObject r) { return Engine.Text(r, "Run"); });
            RunBox = Ui.Combo(names, null, "Run");
            RunBox.MinWidth = 170;
            RunBox.SelectedIndex = Math.Max(0, string.IsNullOrEmpty(run) ? -1 : names.IndexOf(run));
            RunBox.SelectionChanged += delegate { if (RunBox.SelectedIndex >= 0) { Task t = Ui.Run("Go back", async delegate { await Fill(); }, Root); } };
            AddFilter("Run", RunBox);
            Go = AddButton("Go back...");
            Ui.Shield(Go);
            Keep = Ui.CheckBox("and keep it at that version", true);
            Keep.VerticalAlignment = VerticalAlignment.Center; Keep.Margin = new Thickness(16, 0, 8, 0);
            Bar.Children.Insert(0, Keep);
            Empty.Text = "Looking...";
            Note.Text = "Go back installs the version from before the run. Unless you keep it at that version, the next run updates it again. Grey ones can't go back: they're new, or weren't installed with a tool that has their older versions.";
            Selected += delegate { Picked(); };
            Ui.On(Go, "Go back", async delegate { await Back(); });
            Picked();
        }

        public override async Task Opened()
        {
            await Fill();
            Row row = string.IsNullOrEmpty(pick) ? null : Rows.Find(delegate(Row r) { return pick.Equals(Name(r), StringComparison.OrdinalIgnoreCase); });
            pick = null;
            if (row == null) return;
            // At the row picked, with the keyboard there too.
            SelectedRow = row;
            List.UpdateLayout();
            var item = List.ItemContainerGenerator.ContainerFromItem(row) as ListViewItem;
            if (item != null) item.Focus();
            if (again == null || !again.Again) return;
            if (again.Has("no keep")) Keep.IsChecked = false;
            SayAgain(again, Go);
        }

        static string Name(Row r) { return Engine.Text(((Change)r.Data).It, "Name"); }

        // Says beside the button what is picked, and has the button on when that can go back.
        void Picked()
        {
            Row row = SelectedRow;
            Change c = row == null ? null : (Change)row.Data;
            bool can = c != null && c.Command != "";
            Go.IsEnabled = can;
            Ui.Tip(Go, can ? "Puts the older version back, after asking" : "Pick one that can go back first");
            Ui.Live(Count, can ? Name(row) + ", back to " + Engine.Text(c.It, "Before") : c != null ? Name(row) + " can't go back from here" : "");
        }

        // What changed in the run picked, the ones that can go back first.
        async Task Fill()
        {
            int fill = ++fills;
            PSObject run = runs[RunBox.SelectedIndex];
            string when = Engine.Text(run, "Run");
            List<PSObject> all;
            try { all = await Busy(PageTools.Script("param($Entry) foreach ($c in @(Get-RunAppChanges $Entry)) { @{ Change = $c; Command = \"$(Get-UndoCommand $c)\" } }", run)); }
            catch { if (fill == fills) { Summary.Text = ""; SetRows(null); Picked(); } throw; }   // not another run's
            if (fill != fills) return;
            List<Change> changes = all.ConvertAll(delegate(PSObject o) { return new Change { It = PSObject.AsPSObject(Engine.Get(o, "Change")), Command = Engine.Text(o, "Command") }; });
            int can = changes.Count(delegate(Change c) { return c.Command != ""; });
            Summary.Text = changes.Count == 0 ? "" : Ui.Count(changes.Count, "change") + " in the run on " + when + "; " + can + " can go back to the version from before. If an update broke something, pick it and press Go back.";
            Empty.Text = "Nothing changed version in the run on " + when + ".";
            SetRows(changes.OrderBy(delegate(Change c) { return c.Command == ""; }).Select(delegate(Change c)
            {
                string before = Engine.Text(c.It, "Before"), after = Engine.Text(c.It, "After");
                return new Row(Engine.Text(c.It, "Name"), Engine.Text(c.It, "List"), before != "" ? before : "new", after != "" ? after : "removed", c.Command != "" ? "Yes" : before == "" ? "No, it was new" : "No older version available")
                { Data = c, Tone = c.Command != "" ? "" : "Dim", Tip = c.Command };
            }));
            Picked();
        }

        async Task Back()
        {
            PSObject change = SelectedRow == null ? null : ((Change)SelectedRow.Data).It;
            string command = change == null ? "" : Engine.Text(PageTools.One(await Busy(Engine.Call("Get-UndoCommand", "Change", change))));
            if (command == "") { await Say("Pick a row that has a command to go back first."); return; }
            bool keep = Keep.IsChecked == true;
            if (!await MayChange(new MenuPick { Run = Engine.Text(runs[RunBox.SelectedIndex], "Run"), Name = Engine.Text(change, "Name"), Ticks = keep ? new string[0] : new[] { "no keep" } })) return;
            string name = Engine.Text(change, "Name"), what = name + " " + Engine.Text(change, "Before");
            if (await Ask("Put " + name + " back to " + Engine.Text(change, "Before") + "?\n\nThis runs:\n" + command + (keep ? "\n\nLater runs then keep it at that version." : ""), "Go back", icon: "Warning") != "Yes") return;
            await Act(async delegate { await PageTools.RestorePoint("going back to " + what); });
            // Nobody can answer winget there: its agreements were accepted when the app was installed.
            string run = command.StartsWith("winget install ", StringComparison.OrdinalIgnoreCase) ? command + " --accept-package-agreements --accept-source-agreements --disable-interactivity" : command;
            CommandResult r = await PageTools.Command(Host, "Going back to " + what, run, command, what + " is back." + (keep ? " Later runs keep it at that version." : ""));
            if (!r.Well && !r.GoesOn || !keep) return;   // (closed early, it still goes back)
            // (Not with Busy: it's kept at that version also when this page was left with the other one.)
            string wrong = null;
            try { await Engine.Call("Add-LocalSettingItems", "Root", App.Root, "Name", "KeepPackages", "Items", new[] { name }); }
            catch (Exception e) { wrong = e.Message; }
            if (wrong != null) { await Say("It went back, but the settings couldn't be saved: " + wrong, "Error"); return; }
            await Say("Later runs keep " + what + ". To let it update again, take it out of '" + await PageTools.Setting("KeepPackages") + "' in the settings (What gets updated).");
        }
    }

    // ----- Comparing two runs -----

    public class ComparePage : Page
    {
        public readonly ComboBox First, Second;
        public readonly Button CompareButton;

        public static async Task<Page> Make(MenuPick pick)
        {
            List<string> runs = PageTools.Texts(await PageTools.Script("Get-RunHistory | ForEach-Object Run | Sort-Object -Unique -Descending"));
            if (runs.Count >= 2) return new ComparePage(runs);
            pick.Message = "There need to be two runs to compare.";
            return null;
        }

        // The newest run in the second list, and the one before it in the first.
        public ComparePage(List<string> runs) : base("Compare two runs")
        {
            Width = 480; Height = 0;   // alone: a small window, as tall as what's in it
            Root = (FrameworkElement)Ui.Load(@"<Grid><Grid.RowDefinitions><RowDefinition Height=""*""/><RowDefinition Height=""Auto""/></Grid.RowDefinitions>
  <StackPanel Margin=""24,12,24,24"" VerticalAlignment=""Top"">
    <TextBlock x:Name=""Head"" Style=""{StaticResource Title}"" Text=""Compare two runs""/>
    <TextBlock Style=""{StaticResource Lead}"" Text=""Side by side: how each step went, the measurements, and the apps and packages that differ. It opens in your browser.""/>
    <Grid x:Name=""Fields"" Margin=""0,20,0,0"" HorizontalAlignment=""Left"">
      <Grid.ColumnDefinitions><ColumnDefinition Width=""Auto""/><ColumnDefinition Width=""260""/></Grid.ColumnDefinitions>
      <Grid.RowDefinitions><RowDefinition/><RowDefinition Height=""8""/><RowDefinition/><RowDefinition Height=""20""/><RowDefinition/></Grid.RowDefinitions>
      <TextBlock Text=""Compare the run on"" VerticalAlignment=""Center"" Margin=""0,0,16,0""/>
      <TextBlock Text=""with the run on"" Grid.Row=""2"" VerticalAlignment=""Center"" Margin=""0,0,16,0""/>
    </Grid>
  </StackPanel>
  <Border Grid.Row=""1"" Style=""{StaticResource BarBorder}""><StackPanel x:Name=""Bar"" Orientation=""Horizontal"" HorizontalAlignment=""Right"" VerticalAlignment=""Center"" Margin=""24,12""/></Border>
</Grid>");
            Ui.Level(Ui.Find<TextBlock>(Root, "Head"), 1);
            Bar = Ui.Find<StackPanel>(Root, "Bar");
            First = Ui.Combo(runs, null, "Compare the run on"); Second = Ui.Combo(runs, null, "with the run on");
            if (runs.Count >= 2) { First.SelectedIndex = 1; Second.SelectedIndex = 0; }
            CompareButton = Ui.Button("Compare", "AccentButton");
            CompareButton.IsDefault = true; CompareButton.MinWidth = 88; CompareButton.HorizontalAlignment = HorizontalAlignment.Left;
            var fields = Ui.Find<Grid>(Root, "Fields");
            int row = 0;
            foreach (FrameworkElement c in new FrameworkElement[] { First, Second, CompareButton }) { Grid.SetColumn(c, 1); Grid.SetRow(c, row); row += 2; fields.Children.Add(c); }
            AddClose();
            FirstFocus = First;
            Ui.On(CompareButton, Title, async delegate
            {
                string a = (string)First.SelectedItem, b = (string)Second.SelectedItem, wrong = null;
                if (a == b) { await Say("Pick two different runs."); return; }
                try { PageTools.OpenReport(Engine.Text(PageTools.One(await Busy(Engine.Call("Write-RunComparePage", "RunA", a, "RunB", b))))); }
                catch (OperationCanceledException) { throw; }
                catch (Exception e) { wrong = e.Message; }
                if (wrong != null) await Say("Couldn't compare them: " + wrong, "Error");
            });
        }
    }

    // ----- All reports -----

    public class AllReportsPage : ToolPage
    {
        public readonly Button OpenButton;

        public static Task<Page> Make(MenuPick pick) { return Task.FromResult<Page>(new AllReportsPage()); }

        public AllReportsPage() : base("All reports", 820, 640)
        {
            AddColumn("Report"); AddColumn("Result", 260);
            OpenButton = AddButton("Open", true);
            OpenButton.IsEnabled = false; OpenButton.IsDefault = true;
            Ui.Tip(OpenButton, "Opens the report picked in your browser");
            Summary.Text = "Every run writes a report of what it did and found. Pick one and press Open, or double-click it: it opens in your browser.";
            Empty.Text = "Looking for the reports...";
            Selected += delegate(Row r) { OpenButton.IsEnabled = r != null; };
            Ui.On(OpenButton, Title, async delegate { if (SelectedRow != null) await Open(SelectedRow); });
            DoubleClicked += delegate(Row r) { Task t = Ui.Run(Title, async delegate { await Open(r); }, Root); };
        }

        public override async Task Opened()
        {
            Fill(await Busy(PageTools.Script("param($Logs) Get-ReportPages $Logs (Get-RunHistory)", App.LogRoot)));
        }

        public void Fill(List<PSObject> pages)
        {
            Empty.Text = "No reports yet. The next run writes the first one.";
            SetRows(pages.Select(delegate(PSObject p)
            {
                string result = Engine.Text(p, "Result");
                return new Row(Engine.Text(p, "Title"), result) { Data = p, Group = Engine.Text(p, "Group"), Sort = new object[] { Engine.Text(p, "Sort"), null }, Tone = result.IndexOf("failed", StringComparison.OrdinalIgnoreCase) >= 0 ? "Bad" : null };
            }));
        }

        async Task Open(Row row)
        {
            string path = Engine.Text(row.Data, "Path");
            if (File.Exists(path)) PageTools.OpenReport(path); else await Say("It's no longer there: " + path);
        }
    }

    // ----- Reinstalling apps from a run's lists -----

    public class ReinstallPage : TextPage
    {
        class Source { public string Name, Command; }

        public readonly ComboBox RunBox;
        public readonly CheckBox Same;
        public readonly StackPanel Sources;   // a check box per list
        public readonly Button Install;
        readonly List<PSObject> runs;   // Get-AppListRuns
        bool allowed;                   // opened again as administrator from here
        MenuPick again;                 // what was ticked before the window opened again as administrator
        int fills;

        public static async Task<Page> Make(MenuPick pick)
        {
            List<PSObject> runs = await PageTools.Script("param($Logs) Get-AppListRuns $Logs | Where-Object { $_.Before -or $_.After }", App.LogRoot);
            if (runs.Count > 0) return new ReinstallPage(runs, pick);
            pick.Message = "No run has saved its lists of installed apps yet. Runs save them when \"" + await PageTools.Setting("SaveAppLists") + "\" is on in the settings.";
            return null;
        }

        public ReinstallPage(List<PSObject> runs, MenuPick pick = null)
            : base("Install apps from a run's lists", "Installs the apps a run found on the PC: to get back what went missing, or to set up a new PC (install Update Windows there, and first copy this folder to the same place on it: " + Path.Combine(App.LogRoot, "App lists") + "). "
                + "Tick the lists you want. Install runs the commands at the right and shows what they say.", 940, 600, 270)
        {
            this.runs = runs;
            RunBox = Ui.Combo(runs.ConvertAll(delegate(PSObject r) { return Engine.Text(r, "Run"); }), null, "Run");
            if (pick != null && pick.Again) { again = pick; allowed = true; }
            RunBox.MinWidth = 170; RunBox.SelectedIndex = again == null ? 0 : Math.Max(0, runs.FindIndex(delegate(PSObject r) { return Engine.Text(r, "Run") == again.Run; }));
            AddFilter("Run", RunBox);
            Same = Ui.CheckBox("the same versions as then (without the tick: the newest)", again != null && again.Has("same versions"));
            AddFilter("", Same);
            var card = (Border)Ui.Load(@"<Border Style=""{StaticResource CardBorder}""><ScrollViewer VerticalScrollBarVisibility=""Auto"" Focusable=""False""><StackPanel Margin=""16,10,8,10""/></ScrollViewer></Border>");
            Side.Children.Add(card);
            Sources = (StackPanel)((ScrollViewer)card.Child).Content;
            AutomationProperties.SetName(Text, "The commands");
            Install = AddButton("Install...");
            Ui.Tip(Install, "Installs everything in the ticked lists");
            Ui.Shield(Install);
            FirstFocus = RunBox;
            RunBox.SelectionChanged += delegate { if (RunBox.SelectedIndex >= 0) { Task t = Ui.Run("Install from lists", async delegate { await Fill(); }, Root); } };
            Ui.On(Same, "Install from lists", async delegate { await Fill(); });
            Ui.On(Install, "Install from lists", async delegate
            {
                string script = Script;
                if (script.Trim() == "") { await Say("Tick the lists to install from first."); return; }
                var picked = TickedBoxes.ConvertAll(delegate(CheckBox b) { return "list " + ((Source)b.Tag).Name; });
                if (Same.IsChecked == true) picked.Add("same versions");
                if (!await MayChange(new MenuPick { Run = RunBox.SelectedItem as string, Ticks = picked.ToArray() })) return;
                if (await Ask("Install everything in the ticked lists?\n\nIt can take a while. What's installed already is skipped or updated. To undo it, uninstall what you don't want.", "Install") != "Yes") return;
                await PageTools.Command(Host, "Installing from the lists", script.Replace("\r\n", "\n"), "This can take a while. What it prints is below.", "The commands have finished. What they installed is below.");
            });
            Preview();
        }

        public override Task Opened() { return Fill(); }

        // A list's name with what's in it (Format-ListSource).
        public static string Called(string source)
        {
            switch (source.ToLowerInvariant())
            {
                case "winget": return "Apps (winget)";
                case "chocolatey": return "Apps (Chocolatey)";
                case "npm": return "Node.js tools (npm)";
            }
            Match pip = Regex.Match(source, @"^pip \((.+)\)$", RegexOptions.IgnoreCase);
            return pip.Success ? pip.Groups[1].Value + " packages (pip)" : source;
        }

        // The lists of the run picked (from after it, or else from before), all ticked, and the commands they'd run.
        async Task Fill()
        {
            int fill = ++fills;
            PSObject run = runs[RunBox.SelectedIndex];
            string after = Engine.Text(run, "After");
            List<PSObject> lists;
            try { lists = await Busy(Engine.Call("Get-ReinstallCommands", "Dir", after != "" ? after : Engine.Text(run, "Before"), "SameVersions", Same.IsChecked == true)); }
            catch { if (fill == fills) { Sources.Children.Clear(); Preview(); } throw; }   // not another run's
            if (fill != fills) return;
            Sources.Children.Clear();
            foreach (PSObject c in lists)
            {
                double left = Engine.Number(c, "LeftOut");
                string name = Engine.Text(c, "Source");
                string says = Called(name) + ": " + Engine.Text(c, "Count") + (left != 0 ? " (" + left + " left out: odd names)" : "");
                CheckBox box = Ui.CheckBox(null, again == null || again.Has("list " + name));
                box.Content = new TextBlock { Text = says, TextWrapping = TextWrapping.Wrap };   // (the column is narrow)
                AutomationProperties.SetName(box, says);
                box.Tag = new Source { Name = name, Command = Engine.Text(c, "Command") }; box.MinHeight = 32;
                Ui.On(box, "Install from lists", delegate { Preview(); });
                Sources.Children.Add(box);
            }
            again = null;
            Preview();
        }

        List<CheckBox> TickedBoxes { get { return Sources.Children.Cast<CheckBox>().Where(delegate(CheckBox b) { return b.IsChecked == true; }).ToList(); } }

        // The commands of the ticked lists, as one script.
        public string Script { get { return string.Join("\r\n", TickedBoxes.Select(delegate(CheckBox b) { var s = (Source)b.Tag; return "# " + s.Name + "\r\n" + Regex.Replace(s.Command, "\r?\n", "\r\n"); })); } }

        void Preview()
        {
            Text.Text = Script;
            int ticked = TickedBoxes.Count;
            Ui.Live(Count, ticked + " of " + Ui.Count(Sources.Children.Count, "list") + " ticked" + (allowed && ticked > 0 ? ". Windows gave permission: press Install to go on." : ""));
            Install.IsEnabled = ticked > 0;
        }
    }

    // ----- Step logs -----

    public class LogPage : TextPage
    {
        public readonly ListBox Steps = new ListBox();
        public readonly ComboBox Files;   // the days
        public readonly TextBox Filter;
        public readonly Button Fix, Again;
        readonly List<PSObject> logs;   // Get-StepLogs, in the order of Steps
        readonly PSObject fixes;        // $StepFixes
        List<string> runnable = new List<string>(), shown = new List<string>();   // the steps that can be run again; the lines shown

        // pick.Step: the step to show; without a log of it, the message says so instead.
        public static async Task<Page> Make(MenuPick pick)
        {
            PSObject r = PageTools.One(await PageTools.Script("param($Logs) @{ Logs = @(Get-StepLogs $Logs); Fixes = $StepFixes }", App.LogRoot));
            List<PSObject> logs = Engine.List(r, "Logs");
            if (logs.Count == 0) { pick.Message = "No logs yet. Each run writes one for every step."; return null; }
            int at = string.IsNullOrEmpty(pick.Step) ? 0 : logs.FindIndex(delegate(PSObject l) { return Engine.Text(l, "Step") == pick.Step; });
            if (at >= 0) return new LogPage(logs, at, PSObject.AsPSObject(Engine.Get(r, "Fixes") ?? new System.Collections.Hashtable()));
            pick.Message = "There is no log for " + pick.Step + " any more. Old ones are zipped or deleted after some months (settings, Reports and alerts).";
            return null;
        }

        public LogPage(List<PSObject> logs, int at, PSObject fixes) : base("Step logs", "What each step of a run wrote while it worked. Pick a step and a day to see why it failed or warned. Months that were zipped to save space aren't listed.", 1060, 680)
        {
            this.logs = logs; this.fixes = fixes;
            AutomationProperties.SetName(Steps, "Steps");
            foreach (PSObject l in logs) Steps.Items.Add(Engine.Text(l, "Step"));
            Side.Children.Add(Steps);
            Files = Ui.Combo(null, null, "Day");
            Files.MinWidth = 150;
            AddFilter("Day", Files);
            Filter = Ui.Box("", "Only lines with...", "Only lines with");
            Filter.Width = 280;
            AddFilter("", Filter);
            AutomationProperties.SetName(Text, "The log");
            Text.TextWrapping = TextWrapping.Wrap; Text.HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled;
            // What can be done about the step picked: where to fix it, and running it again.
            Fix = AddButton("Fix");
            Ui.On(Fix, Title, delegate { App.Open((string)Fix.Tag); });
            Again = AddButton("Run this step again");
            Ui.Tip(Again, "Starts a run of this step only, in its own window");
            Ui.On(Again, Title, async delegate { await Engine.Call("Start-App", "Root", App.Root, "Options", new[] { "-Window", "Run", "-Only", Menu.Pattern(Step) }); });
            FirstFocus = Steps;
            // Listing the days picks the newest one, which shows its log.
            Steps.SelectionChanged += delegate { Ui.Try(Title, ListDays); };
            Files.SelectionChanged += delegate { Ui.Try(Title, ShowLog); };
            Filter.TextChanged += delegate { Ui.Try(Title, ShowLog); };
            Steps.SelectedIndex = at;
        }

        public override async Task Opened()
        {
            Steps.ScrollIntoView(Steps.SelectedItem);
            FirstWarning();
            List<PSObject> names = await Engine.Call("Get-StepNames", "Root", App.Root);
            if (IsGone) return;
            runnable = PageTools.Texts(names);
            Buttons();
        }

        string Step { get { return Steps.SelectedItem as string ?? ""; } }
        List<string> Days { get { return PageTools.Texts(Engine.List(logs[Steps.SelectedIndex], "Files")); } }

        // The buttons for the step picked. (Disk cleanup deletes: it starts from its own page, which asks.)
        void Buttons()
        {
            List<string> fix = PageTools.Texts(Engine.List(fixes, Step));
            Fix.Visibility = fix.Count == 2 ? Visibility.Visible : Visibility.Collapsed;
            if (fix.Count == 2) { Fix.Content = fix[0]; Fix.Tag = fix[1]; }
            Again.Visibility = PageTools.Has(runnable, Step) && Step != "Disk cleanup" ? Visibility.Visible : Visibility.Collapsed;
        }

        void ListDays()
        {
            Files.Items.Clear();
            Buttons();
            if (Steps.SelectedIndex < 0) return;
            foreach (string f in Days) Files.Items.Add(Path.GetFileNameWithoutExtension(f));
            if (Files.Items.Count > 0) Files.SelectedIndex = 0;
        }

        // The log of the day picked, filtered.
        void ShowLog()
        {
            if (Steps.SelectedIndex < 0 || Files.SelectedIndex < 0) { shown.Clear(); Text.Text = ""; Ui.Live(Count, ""); return; }
            List<string> all = Read(Days[Files.SelectedIndex]);
            string filter = Filter.Text.Trim();
            shown = filter == "" ? all : all.FindAll(delegate(string l) { return l.IndexOf(filter, StringComparison.OrdinalIgnoreCase) >= 0; });
            Text.Text = string.Join("\r\n", shown);
            Text.ScrollToHome();
            FirstWarning();
            Ui.Live(Count, filter == "" ? all.Count + " lines" : shown.Count == 0 ? "None of the " + all.Count + " lines has that" : shown.Count + " of " + all.Count + " lines");
        }

        // As Get-Content reads it, also while a run writes it; what can't be read is empty.
        static List<string> Read(string path)
        {
            var lines = new List<string>();
            try { using (StreamReader r = UpdateWindowsApp.Files.Open(path, Encoding.Default)) { string l; while ((l = r.ReadLine()) != null) lines.Add(l); } }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
            return lines;
        }

        // Shows the first warning or error of the log's last run, or where that run starts, instead of the top. (Again once it's
        // drawn: before that a text has no lines to go to.)
        void FirstWarning()
        {
            if (Filter.Text.Trim() != "") return;
            int start = Math.Max(0, shown.FindLastIndex(delegate(string l) { return l.StartsWith("===== Run started", StringComparison.OrdinalIgnoreCase); }));
            int at = shown.FindIndex(start, delegate(string l) { return l.StartsWith("WARNING: ", StringComparison.OrdinalIgnoreCase) || l.StartsWith("ERROR: ", StringComparison.OrdinalIgnoreCase); });
            ScrollTo(at >= 0 ? at : start);
        }
    }
}
