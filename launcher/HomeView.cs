// Home of the main window: how the PC is, the last run and what needs a look, from HomeData.

using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;

namespace UpdateWindowsApp
{
    public class HomeView
    {
        readonly Shell shell;
        public readonly TextBlock Headline, HeadMark, LastRun, Note;
        public readonly WrapPanel Actions;
        public readonly StackPanel Body, NoticePlace;
        public TextBlock Score, HealthWhy;
        bool allProblems;
        string shown, noticeShown = "";

        static readonly string SystemDrive = Environment.GetEnvironmentVariable("SystemDrive") ?? "C:";
        static readonly CultureInfo En = CultureInfo.InvariantCulture;

        // Fills page: a headline, the last run, the two buttons (or the run going on), and below them what Fill makes.
        public HomeView(Shell shell, StackPanel page)
        {
            this.shell = shell;
            Headline = Ui.Text("", "Title");
            AutomationProperties.SetLiveSetting(Headline, AutomationLiveSetting.Polite);
            // Good, or not: its colour and icon, before the words.
            HeadMark = Ui.Text("", "Icon");
            HeadMark.FontSize = 24; HeadMark.Margin = new Thickness(0, 4, 12, 0);
            LastRun = Ui.Text("", "Lead");
            LastRun.HorizontalAlignment = HorizontalAlignment.Left;
            Actions = new WrapPanel { Margin = new Thickness(0, 14, 0, 0) };
            Button all = App.IsAdmin() ? Ui.Button("Update everything", "AccentButton", '\uE895') : Ui.Button("Update everything", "AccentButton");
            Button check = Ui.Button("Check what would update");
            Ui.Shield(all); Ui.Shield(check);
            AddAction(all, "update");
            AddAction(check, "check");
            Note = Ui.Text("Updates Windows and your apps, checks the PC and cleans up; usually takes 5-30 minutes. The check installs nothing.", "Caption");
            Note.Margin = new Thickness(0, 0, 0, 16);
            RunCard run = shell.AddRunCard();
            run.Root.Margin = new Thickness(0, 14, 0, 16);
            Body = new StackPanel(); NoticePlace = new StackPanel();
            foreach (UIElement e in new UIElement[] { NoticePlace, new DockPanel { Children = { HeadMark, Headline } }, LastRun, Actions, Note, run.Root, Body }) page.Children.Add(e);
        }

        void AddAction(Button b, string key)
        {
            b.Margin = new Thickness(0, 0, 8, 8);
            shell.Connect(b, key);
            Actions.Children.Add(b);
        }

        public void Show(HomeData d)
        {
            Actions.Visibility = Note.Visibility = d.Running ? Visibility.Collapsed : Visibility.Visible;
            Headline.Text = d.Progress != null ? "Running: " + Words.Step(d.Progress) : d.Running ? "A run is going on" : Words.Headline(d.LastRun, d.Problems, d.NotChecked.Contains("Security"));
            char icon; string tone = d.Running ? HeadTone(null, out icon) : HeadTone(d, out icon);
            HeadMark.Visibility = tone != null ? Visibility.Visible : Visibility.Collapsed;
            if (tone != null) { HeadMark.Text = icon.ToString(); Theme.Set(HeadMark, TextBlock.ForegroundProperty, tone); }
            LastRun.Text = string.IsNullOrEmpty(d.LastRun) ? "Press Update everything: the first run also checks the PC, and what it finds shows here."
                : "Last run " + Menu.RunWhen(d.LastRun) + ". " + Ui.Count(d.LastSteps, "step") + (d.LastUpdates != null ? ", " + Ui.Count(d.LastUpdates.Value, "app") + " updated" : "") + ".";
            LastRun.ToolTip = string.IsNullOrEmpty(d.LastRun) ? null : d.LastRunText;
            Show(d.Notice);
            // The rest is made again only when it changed, so the keyboard's place in it isn't lost.
            string now = Key(d);
            if (now == shown) return;
            shown = now;
            Fill(d);
        }

        string Key(HomeData d)
        {
            var s = new StringBuilder(d.LastRun).Append('|').Append(allProblems).Append('|').Append(DateTime.Today.Ticks).Append('|').Append(string.Join(",", d.NotChecked.ToArray()))
                .Append('|').Append(d.Task.There).Append(d.Task.On).Append(d.Task.Next);
            foreach (Health h in new[] { d.Health, d.Fresh })
            {
                s.Append('|');
                if (h == null) continue;
                s.Append(h.Score).Append(h.When);
                foreach (HealthPart p in h.Parts) s.Append(';').Append(p.Name).Append(p.Points).Append('/').Append(p.Of).Append(p.Why);
            }
            foreach (RunRow r in d.Problems) { string advice; d.Advice.TryGetValue(r.Step, out advice); s.Append('|').Append(r.Step).Append(';').Append(r.Status).Append(';').Append(r.Note).Append(';').Append(advice); }
            foreach (Drive v in d.Drives) s.Append('|').Append(v.Name).Append(v.Label).Append(';').Append(v.FreeGB).Append('/').Append(v.SizeGB);
            return s.ToString();
        }

        // The colour and icon that go with the headline; null: none yet.
        static string HeadTone(HomeData d, out char icon)
        {
            icon = '\0';
            if (d == null || string.IsNullOrEmpty(d.LastRun)) return null;
            if (d.Problems.Exists(Words.Failed)) { icon = '\uEA39'; return "Bad"; }
            if (d.Problems.Count > 0 || Words.LongAgo(d.LastRun)) { icon = '\uE7BA'; return "Warning"; }
            if (d.NotChecked.Contains("Security")) { icon = '\uE946'; return "Text2"; }
            icon = '\uEC61';
            return "Good";
        }

        // At the top: that this version is new, that a new one wasn't installed, or that a restart is waiting.
        public void Show(Notice n)
        {
            string now = n == null ? "" : n.Kind + " " + n.Title;
            if (now == noticeShown) return;
            noticeShown = now;
            NoticePlace.Children.Clear();
            if (n == null) return;
            bool waits = n.Kind == "waiting", restart = n.Kind == "restart";
            var row = new StackPanel { Orientation = Orientation.Horizontal };
            Button go = Ui.Button(restart ? "Restart now..." : waits ? "Try again" : "See what's new");
            if (restart) Ui.On(go, "Menu", (Func<Task>)Restart); else Ui.On(go, "Menu", delegate { return shell.Do(waits ? "newversion" : "whatsnew"); });
            row.Children.Add(go);
            if (!waits && !restart)
            {
                Button hide = Ui.Button("Hide");
                hide.Margin = new Thickness(8, 0, 0, 0);
                Ui.On(hide, "Menu", delegate { HomeReader.VersionSeen(); Show((Notice)null); });
                row.Children.Add(hide);
            }
            Card card = Ui.Card(new CardOptions { Icon = restart ? '\uE777' : waits ? '\uE7BA' : '\uE781', Title = n.Title, Help = n.Help, Control = row });
            card.Root.Margin = new Thickness(0, 0, 0, 16);
            NoticePlace.Children.Add(card.Root);
        }

        async Task Restart()
        {
            if (Runs.Going()) { await Message.Show(shell.Window, "A run is going on. Restart once it's done.", App.Name, "OK", "Information"); return; }
            if (await Message.Show(shell.Window, RunWindow.RestartQuestion, App.Name, "YesNo", "Warning", new Dictionary<string, string> { { "Yes", "Restart" }, { "No", "Cancel" } }) != "Yes") return;
            if (!await RunWindow.RestartPc()) await Message.Show(shell.Window, RunWindow.NoRestart, App.Name, "OK", "Warning");
        }

        // The health card, what needs a look, the drives and the next run.
        void Fill(HomeData d)
        {
            Body.Children.Clear();
            Body.Children.Add(HealthCard(d));
            TextBlock head = Ui.Heading("Needs a look");
            Body.Children.Add(head);
            if (d.Problems.Count > 0)
            {
                head.Margin = new Thickness(0, 20, 0, 0);
                TextBlock about = Ui.Text("What the last run found, and what you can do about it. Click one for its log and a way to try it again. It goes away once a run finds it fixed.", "Caption");
                about.Margin = new Thickness(0, 2, 0, 8);
                Body.Children.Add(about);
                bool few = !allProblems && d.Problems.Count > 6;
                RowCard rows = Ui.RowCard((few ? d.Problems.GetRange(0, 5) : d.Problems).ConvertAll<CardRow>(delegate(RunRow r) { return Row(r, d); }));
                foreach (Button b in rows.Buttons)
                {
                    var step = (string)b.Tag;
                    b.ToolTip = "Open its log";
                    Ui.On(b, "Menu", delegate { return shell.OpenLog(step); });
                }
                Body.Children.Add(rows.Root);
                if (few)
                {
                    Button all = Ui.Button("Show all " + d.Problems.Count, "LinkButton");
                    all.HorizontalAlignment = HorizontalAlignment.Left; all.Margin = new Thickness(0, 10, 0, 0);
                    Ui.On(all, "Menu", delegate { allProblems = true; Show(shell.Data); });
                    Body.Children.Add(all);
                }
            }
            else Body.Children.Add(Ui.RowCard(new[] { !string.IsNullOrEmpty(d.LastRun) ? new CardRow { Icon = '\uEC61', Tone = "Good", Title = "Nothing needs a look", Static = true }
                : new CardRow { Icon = '\uE946', Tone = "Text2", Title = "What the first run finds is listed here", Static = true } }).Root);

            // Two cards to a row, 8 between them.
            var grid = new UniformGrid { Columns = 2, Margin = new Thickness(-4, 8, -4, 0) };
            foreach (Drive v in d.Drives) grid.Children.Add(DriveCard(v));
            grid.Children.Add(NextCard(d));
            Body.Children.Add(grid);
        }

        static CardRow Row(RunRow r, HomeData d)
        {
            string note = Menu.Capital(r.Note), advice;
            d.Advice.TryGetValue(r.Step, out advice);
            // (Addresses that only a click could use: the log has a button for them.)
            if (advice != null) advice = Regex.Replace(advice, @"\s*\([a-z-]+://[^\s)]*\)", "");
            if (Words.Failed(r)) return new CardRow { Icon = '\uEA39', Tone = "Bad", Tag = r.Step,
                Title = r.Step + ": " + Regex.Replace(Regex.Replace(r.Status, @"^FAILED \(exit code -?\d+\)$", "didn't finish"), "^FAILED", "failed"),
                Help = (note != "" ? note + ". " : "") + "The next run tries it again. If it keeps failing, its log says why." };
            return new CardRow { Icon = '\uE7BA', Tone = "Warning", Tag = r.Step, Title = r.Step, Help = !string.IsNullOrEmpty(advice) ? advice : note != "" ? note : "Finished with warnings; they are in its log." };
        }

        FrameworkElement NextCard(HomeData d)
        {
            var o = new CardOptions { Icon = '\uE787', Chevron = true };
            bool settings = !d.SwitchedOff && d.Scheduled;
            if (d.SwitchedOff) { o.Icon = '\uE7BA'; o.Title = "Scheduled runs are switched off"; o.Help = "In Windows' Task Scheduler. Switch them off and on again under This tool"; }
            else if (d.Scheduled) { o.Title = d.Task.Next != null ? "Next run " + Regex.Replace(Words.When(d.Task.Next.Value, DateTime.Now), "^on ", "") : "Runs are scheduled"; o.Help = "Change when in the settings"; }
            else { o.Title = "No scheduled runs"; o.Help = "Switch them on to update by itself"; }
            Card card = Ui.Card(o);
            card.Root.Margin = new Thickness(4);
            Ui.On(card.Button, "Menu", delegate { return settings ? shell.Do("settings") : shell.GoTo("This tool"); });
            return card.Root;
        }

        static readonly Dictionary<string, string> LooksAt = new Dictionary<string, string> { { "Security", "Virus protection and updates" }, { "Drives", "Drives, system files" }, { "Crashes", "How stable it runs" }, { "Backups", "Copies of your files" }, { "Space", "Free space on " + SystemDrive } };

        // The health score, and a bar per area: as wide as the points it's worth, and as full as the ones it got.
        FrameworkElement HealthCard(HomeData d)
        {
            var root = (Border)Ui.Load(@"<Border Style=""{StaticResource CardBorder}""><StackPanel Margin=""16,14"">
  <DockPanel>
    <ContentControl x:Name=""Link"" DockPanel.Dock=""Right"" Focusable=""False"" VerticalAlignment=""Center"" Margin=""16,0,0,0""/>
    <TextBlock x:Name=""Score"" FontSize=""28"" FontWeight=""SemiBold"" FontFamily=""{DynamicResource TitleFont}"" Margin=""0,0,14,0"" VerticalAlignment=""Center"" TextOptions.TextFormattingMode=""Ideal""/>
    <StackPanel VerticalAlignment=""Center""><TextBlock x:Name=""Head"" FontWeight=""SemiBold"" LineHeight=""20""/><TextBlock x:Name=""Why"" Style=""{StaticResource Caption}""/></StackPanel>
  </DockPanel>
  <Grid x:Name=""Areas"" Margin=""-2,12,-2,0""/>
  <TextBlock x:Name=""How"" Margin=""0,12,0,0"" Style=""{StaticResource Caption}""/>
</StackPanel></Border>");
            Score = Ui.Find<TextBlock>(root, "Score"); HealthWhy = Ui.Find<TextBlock>(root, "Why");
            TextBlock head = Ui.Find<TextBlock>(root, "Head"), how = Ui.Find<TextBlock>(root, "How");
            Grid areas = Ui.Find<Grid>(root, "Areas");
            if (!string.IsNullOrEmpty(d.LastRun))
            {
                Button link = Ui.Button("Last report, in the browser", "LinkButton");
                shell.Connect(link, "report", false);
                Ui.Find<ContentControl>(root, "Link").Content = link;
            }
            Health h = d.Health ?? d.Fresh;
            if (h == null)
            {
                Score.Text = "?"; head.Text = "PC health"; HealthWhy.Text = "Not known yet: it comes with the first run.";
                areas.Visibility = how.Visibility = Visibility.Collapsed;
                return root;
            }
            Score.Text = h.Score.ToString(En);
            head.Text = "PC health, out of 100";
            int lost = 100 - (int)Math.Round(h.Score);
            string reasons = string.Join("; ", h.Parts.FindAll(delegate(HealthPart p) { return p.Why != ""; }).ConvertAll(delegate(HealthPart p) { return p.Why; }).ToArray());
            HealthWhy.Text = (lost != 0 && reasons != "" ? Ui.Count(lost, "point") + " lost: " + reasons + "." : lost != 0 ? lost + " points lost." : "No points lost.")
                + (string.IsNullOrEmpty(d.LastRun) ? " The other areas come with the first run." : d.Health != null && !string.IsNullOrEmpty(h.When) ? " Worked out " + Menu.RunWhen(h.When) + "." : "");
            how.Text = (!string.IsNullOrEmpty(d.LastRun) && d.NotChecked.Count > 0 ? "Not checked yet: " + string.Join(", ", d.NotChecked.ToArray()) + ". Update everything checks them. " : "")
                + "How it's counted: an area loses points when its checks give warnings, and Space when " + SystemDrive + " fills up. 100 means none did.";
            foreach (HealthPart p in h.Parts)
            {
                areas.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(Math.Max(1, p.Of), GridUnitType.Star) });
                FrameworkElement area = AreaOf(p);
                area.VerticalAlignment = VerticalAlignment.Top; area.Margin = new Thickness(2, 0, 2, 0);
                Grid.SetColumn(area, areas.ColumnDefinitions.Count - 1);
                areas.Children.Add(area);
            }
            return root;
        }

        FrameworkElement AreaOf(HealthPart p)
        {
            string looks; LooksAt.TryGetValue(p.Name, out looks);
            string points = p.Points.ToString(En) + " of " + p.Of.ToString(En);
            string tone = p.Points >= p.Of ? "Good" : p.Points >= p.Of / 2 ? "Warning" : "Bad";
            TextBlock mark = Ui.Icon(tone == "Good" ? '\uEC61' : tone == "Warning" ? '\uE7BA' : '\uEA39', 12, tone);
            mark.Width = 18;
            var area = new StackPanel { Children = { Ui.Meter(p.Points, p.Of, tone, 8), new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 8, 0, 0), Children = { mark, Ui.Text(p.Name, "Caption", "Text") } } } };
            foreach (string line in new[] { looks, points }) { TextBlock t = Ui.Text(line, "Caption"); t.Margin = new Thickness(0, 0, 4, 0); area.Children.Add(t); }
            FrameworkElement all = area;
            // An area that lost points opens the log of the step that took them (the space: Clean up).
            Match m = Regex.Match(p.Why, "^warnings from (.+)$", RegexOptions.IgnoreCase);
            string step = m.Success ? Regex.Split(m.Groups[1].Value, ", ")[0] : null;
            if (step != null || (p.Name == "Space" && p.Why != ""))
            {
                area.Children.Add(Ui.Text(step != null ? "See why" : "Clean up", "Caption", "Link"));
                var b = new Button { Style = Theme.Style("LinkButton"), HorizontalContentAlignment = HorizontalAlignment.Stretch, Content = area, ToolTip = Menu.Capital(p.Why) + ". " + (step != null ? "Open the log" : "Clean up") };
                Ui.On(b, "Menu", delegate { return step != null ? shell.OpenLog(step) : shell.GoTo("Clean up"); });
                all = b;
            }
            AutomationProperties.SetName(all, p.Name + ": " + points + " points");
            AutomationProperties.SetHelpText(all, looks ?? "");
            return all;
        }

        // A drive's free space, with a mark when it's running out.
        static FrameworkElement DriveCard(Drive v)
        {
            double free = v.FreeGB / Math.Max(1, v.SizeGB);
            string tone = free < 0.1 ? "Bad" : free < 0.2 ? "Warning" : "Accent";
            TextBlock space = Ui.Text(Math.Round(v.FreeGB).ToString(En) + " GB free of " + Math.Round(v.SizeGB).ToString(En) + " GB", null, "Text2");
            DockPanel.SetDock(space, Dock.Right);
            var line = new DockPanel { Children = { space } };
            if (tone != "Accent")
            {
                TextBlock mark = Ui.Icon(tone == "Bad" ? '\uEA39' : '\uE7BA', 14, tone);
                mark.Margin = new Thickness(0, 0, 8, 0);
                line.Children.Add(mark);
            }
            TextBlock name = Ui.Text((v.Name + " " + v.Label).Trim());
            name.TextTrimming = TextTrimming.CharacterEllipsis; name.Margin = new Thickness(0, 0, 12, 0);
            line.Children.Add(name);
            // Only when it's running out: the bar and the numbers say the rest.
            TextBlock share = Ui.Text(tone == "Accent" ? "" : Math.Round(100 * free).ToString(En) + "% free, " + (tone == "Bad" ? "almost full" : "running low") + ". "
                + (v.Name.StartsWith(SystemDrive, StringComparison.OrdinalIgnoreCase) ? "Clean up can help." : "Biggest files, on Clean up, shows what fills it."), "Caption");
            share.Margin = new Thickness(0, 6, 0, 0);
            ProgressBar bar = Ui.Meter(v.SizeGB - v.FreeGB, v.SizeGB, tone);
            bar.Margin = new Thickness(0, 10, 0, 0);
            AutomationProperties.SetName(bar, v.Name + " used");
            return new Border { Style = Theme.Style("CardBorder"), Margin = new Thickness(4), MinHeight = 64, Child = new StackPanel { Margin = new Thickness(16, 12, 16, 12), VerticalAlignment = VerticalAlignment.Center, Children = { line, bar, share } } };
        }
    }
}
