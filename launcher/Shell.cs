// The main window, with everything in one place. Its pages are at the left; Home says how the PC is. It opens without administrator
// rights: what needs them has a shield, and Windows asks then (AsAdmin.cs). What opens is a page over the one it's on (Page.cs). Home is drawn from C# alone; what
// needs PowerShell comes a moment later (Engine).
//
// Its parts: MenuItems.cs (the entries), HomeData.cs and HomeView.cs (Home), MenuActions.cs (what the entries do), ShellMain.cs
// (only one main window, and how the program opens it).

using System;
using System.Collections.Generic;
using System.Management.Automation;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Threading;

namespace UpdateWindowsApp
{
    // How far a run is, with the button to stop it. (Hidden while there is none.)
    public class RunCard { public Border Root; public TextBlock Text, Note; public ProgressBar Progress; public Button Stop; }
    // A step to tick on the Update page.
    public class StepBox { public string Name, Help; public CheckBox Box; }

    public class Shell : HostWindow
    {
        public readonly TextBox Search;
        public readonly Dictionary<string, StackPanel> Places = new Dictionary<string, StackPanel>();       // the pages, by name
        public readonly Dictionary<string, RadioButton> Nav = new Dictionary<string, RadioButton>();        // their buttons at the left
        public readonly Dictionary<string, ButtonBase> Buttons = new Dictionary<string, ButtonBase>();      // an entry's key -> what to click
        public readonly Dictionary<string, TextBlock> Helps = new Dictionary<string, TextBlock>(), Facts = new Dictionary<string, TextBlock>();   // on its card
        public readonly List<StepBox> Steps = new List<StepBox>();
        public readonly List<RunCard> RunCards = new List<RunCard>();
        public readonly List<ButtonBase> Runners = new List<ButtonBase>();   // what can't be clicked during a run
        public readonly StackPanel Found, NavPlace;
        public readonly DockPanel ViewPlace;
        public readonly Grid Wait;
        public readonly ScrollViewer Scroll;
        public readonly Border TickBar;
        public readonly TextBlock Ticked;
        public readonly Button Back;
        public readonly HomeView Home;
        public readonly HomeReader Reader;
        public readonly MenuActions Actions;
        public HomeData Data { get; private set; }
        public string At = "Home";           // the page shown
        public bool Compact { get; private set; }
        TextBlock backText, backups;
        readonly StackPanel navTop, navBottom;
        readonly DockPanel navPanel;
        readonly ColumnDefinition navColumn;
        readonly Grid searchPlace, searchTop, searchBox, pageHost;
        class NavWord { public StackPanel Row; public TextBlock Word; public RadioButton Button; }
        readonly List<NavWord> navWords = new List<NavWord>();
        readonly RadioButton settings;
        bool marking, showing, laidOut;
        int moves, movesThen;   // how often you went elsewhere, and what that was when the entry being done began

        public Shell(HomeReader reader = null, bool? dark = null) : base(App.Name, dark, 1116, 720, 860, 560)
        {
            Reader = reader ?? new HomeReader();
            Actions = new MenuActions(this) { Passed = delegate { return next != null || moves != movesThen; } };
            var root = (Grid)Ui.Load(@"<Grid>
  <Grid.ColumnDefinitions><ColumnDefinition x:Name=""NavColumn"" Width=""248""/><ColumnDefinition Width=""*""/></Grid.ColumnDefinitions>
  <DockPanel x:Name=""NavPanel"" Margin=""8,8,8,4"" LastChildFill=""False"">
    <Grid x:Name=""SearchPlace"" DockPanel.Dock=""Top"" Margin=""4,0,4,12"">
      <Grid x:Name=""SearchBox""><TextBox x:Name=""Search"" Tag=""Find a task"" Padding=""8,0,28,0"" AutomationProperties.Name=""Find a task""/>
        <TextBlock Style=""{StaticResource Icon}"" Text=""&#xE721;"" FontSize=""12"" Foreground=""{DynamicResource Text2}"" HorizontalAlignment=""Right"" Margin=""0,0,11,0"" IsHitTestVisible=""False""/></Grid>
    </Grid>
    <StackPanel x:Name=""NavTop"" DockPanel.Dock=""Top""/>
    <StackPanel x:Name=""NavBottom"" DockPanel.Dock=""Bottom""/>
  </DockPanel>
  <Grid Grid.Column=""1"">
    <Grid.RowDefinitions><RowDefinition Height=""Auto""/><RowDefinition Height=""*""/><RowDefinition Height=""Auto""/></Grid.RowDefinitions>
    <Grid x:Name=""SearchTop"" Margin=""24,8,32,4""/>
    <ScrollViewer x:Name=""Scroll"" Grid.Row=""1"" Style=""{StaticResource PageScroll}"">
      <Grid Margin=""24,8,32,24""><Grid.ColumnDefinitions><ColumnDefinition Width=""*"" MaxWidth=""1000""/></Grid.ColumnDefinitions><Grid x:Name=""PageHost""/></Grid>
    </ScrollViewer>
    <DockPanel x:Name=""ViewPlace"" Grid.Row=""1"" Grid.RowSpan=""2"" Visibility=""Collapsed"">
      <Button x:Name=""ViewBack"" DockPanel.Dock=""Top"" Style=""{StaticResource BackButton}"" HorizontalAlignment=""Left"" Margin=""16,8,24,0""><StackPanel Orientation=""Horizontal"">
        <TextBlock Style=""{StaticResource Icon}"" Text=""&#xE72B;"" FontSize=""12"" Margin=""0,0,10,0""/><TextBlock x:Name=""ViewBackText""/></StackPanel></Button>
      <Grid x:Name=""ViewArea""/>
    </DockPanel>
    <Grid x:Name=""Wait"" Grid.Row=""1"" Grid.RowSpan=""2"" Visibility=""Collapsed""/>
    <Border x:Name=""Bar"" Grid.Row=""2"" Style=""{StaticResource BarBorder}"" Visibility=""Collapsed""><DockPanel Margin=""24,0,32,0"">
      <StackPanel x:Name=""BarButtons"" DockPanel.Dock=""Right"" Orientation=""Horizontal"" VerticalAlignment=""Center""/>
      <TextBlock x:Name=""Ticked"" VerticalAlignment=""Center"" AutomationProperties.LiveSetting=""Polite""/>
      <Button x:Name=""ClearTicks"" Style=""{StaticResource LinkButton}"" Content=""Clear"" Margin=""16,0,0,0"" HorizontalAlignment=""Left""/>
    </DockPanel></Border>
  </Grid>
</Grid>");
            navColumn = Ui.Find<ColumnDefinition>(root, "NavColumn"); navPanel = Ui.Find<DockPanel>(root, "NavPanel"); navTop = Ui.Find<StackPanel>(root, "NavTop"); navBottom = NavPlace = Ui.Find<StackPanel>(root, "NavBottom");
            searchPlace = Ui.Find<Grid>(root, "SearchPlace"); searchTop = Ui.Find<Grid>(root, "SearchTop"); searchBox = Ui.Find<Grid>(root, "SearchBox"); Search = Ui.Find<TextBox>(root, "Search");
            Scroll = Ui.Find<ScrollViewer>(root, "Scroll"); pageHost = Ui.Find<Grid>(root, "PageHost"); ViewPlace = Ui.Find<DockPanel>(root, "ViewPlace"); Wait = Ui.Find<Grid>(root, "Wait");
            Back = Ui.Find<Button>(root, "ViewBack"); backText = Ui.Find<TextBlock>(root, "ViewBackText"); TickBar = Ui.Find<Border>(root, "Bar"); Ticked = Ui.Find<TextBlock>(root, "Ticked");
            Window.Content = root;
            Pages = new PageStack(this, Ui.Find<Grid>(root, "ViewArea")) { WaitAt = Back, Rest = Scroll, BackTo = delegate(Page p) { ButtonBase b; return p.Entry != null && Buttons.TryGetValue(p.Entry, out b) ? b : null; } };
            Pages.Changed += ShowPlace;
            Ui.On(Back, "Menu (back)", delegate { GoBack(); });

            // Left: the pages, and at the bottom this tool's own things.
            foreach (MenuPage p in Menu.Pages())
            {
                string name = p.Name;
                RadioButton b = NavButton(name, p.Icon, name == "This tool" ? navBottom : navTop);
                Nav[name] = b;
                Ui.On(b, "Menu", delegate { if (Pages.Top != null && b.IsChecked != true) return Nothing; moves++; Search.Text = ""; return GoTo(name); });
                // Screen readers and voice control pick it without a click.
                b.Checked += delegate { if (!marking && (At != name || Pages.Top != null)) Start(delegate { moves++; Search.Text = ""; return GoTo(name); }); };
                Places[name] = new StackPanel { Visibility = Visibility.Collapsed };
                pageHost.Children.Add(Places[name]);
                if (name != "Home") toMake.Add(p);
            }
            Buttons["dashboard"] = Nav["Home"];
            // The settings: a page too, but one that is made when it's opened and asks before it goes.
            Buttons["settings"] = settings = NavButton("Settings", '\uE713', navBottom);
            settings.Checked += delegate
            {
                if (marking || InSettings) return;
                Window.Dispatcher.BeginInvoke(DispatcherPriority.Background, new Action(delegate { if (Leaving) return; Search.Text = ""; Start(async delegate { Task t = Do("settings"); await Task.Yield(); Mark(); await t; Mark(); }); }));
            };
            // What the search finds, instead of a page.
            Found = new StackPanel { Visibility = Visibility.Collapsed };
            pageHost.Children.Add(Found);
            Home = new HomeView(this, Places["Home"]);

            // At the bottom, once steps are ticked.
            foreach (string key in new[] { "skip", "only" })
            {
                Button b = Ui.Button(key == "skip" ? "Run all but these" : "Run only these");
                b.Margin = new Thickness(8, 0, 0, 0);
                Ui.Shield(b);
                Connect(b, key);
                Ui.Find<StackPanel>(root, "BarButtons").Children.Add(b);
            }
            Ui.On(Ui.Find<Button>(root, "ClearTicks"), "Menu", delegate { foreach (StepBox s in Steps) s.Box.IsChecked = false; ShowTicks(); });

            Search.TextChanged += delegate { if (Search.Text.Trim() != "") moves++; Start(delegate { return Find(Search.Text); }); };
            Window.SizeChanged += delegate { Lay(Window.ActualWidth); };
            // Back from the settings, or from the folder of your own steps.
            Window.Activated += delegate { if (drawn && !Leaving) Start(delegate { return Refresh(false); }); };
            Window.ContentRendered += delegate { if (!drawn) { drawn = true; Ui.Try("Menu", Drawn); } };
            Window.Closed += delegate { foreach (DispatcherTimer t in timers) t.Stop(); };
            Lay(Window.Width);
            Places["Home"].Visibility = Visibility.Visible;
            Mark();
        }

        static readonly Task Nothing = Task.FromResult(0);
        // For what isn't a click: its errors are written down.
        void Start(Func<Task> what) { Task t = Ui.Run("Menu", what); }
        bool InSettings { get { return Pages.Top != null && Pages.Top.Entry == "settings"; } }

        RadioButton NavButton(string name, char icon, StackPanel place)
        {
            TextBlock word = Ui.Text(name);
            word.TextAlignment = TextAlignment.Center;
            var row = new StackPanel { Children = { Ui.Text(icon.ToString(), "Icon"), word } };
            var b = new RadioButton { Style = Theme.Style("NavItem"), GroupName = "Pages", Tag = name, Content = row };
            AutomationProperties.SetName(b, name);
            navWords.Add(new NavWord { Row = row, Word = word, Button = b });
            place.Children.Add(b);
            return b;
        }

        // Makes a control do what the entry does when it's clicked. The first one is Buttons[key] (not when it doesn't stay: keep).
        public void Connect(ButtonBase button, string key, bool keep = true)
        {
            button.Tag = key;
            var t = button as ToggleButton;
            // Not its click: screen readers and voice control switch it without one. (While the window shows how it is, or has gone,
            // nobody switched it.)
            if (t != null) t.Checked += delegate { Switched(t, key); };
            if (t != null) t.Unchecked += delegate { Switched(t, key); };
            if (t == null) Ui.On(button, "Menu", delegate { return Do(key); });
            if (keep && !Buttons.ContainsKey(key)) Buttons[key] = button;
            if (Array.IndexOf(Starting, key) >= 0) Runners.Add(button);
        }
        static readonly string[] Starting = { "update", "check", "cleanup", "only", "skip" };
        void Switched(ToggleButton t, string key) { if (!showing && System.Windows.Window.GetWindow(t) != null) Start(delegate { return Do(key); }); }

        // ----- Making the pages -----

        // Only Home is made at once. The others are made one at a time once the window is drawn, or when one is needed before.
        readonly List<MenuPage> toMake = new List<MenuPage>();

        public void Make(string page)
        {
            MenuPage p = toMake.Find(delegate(MenuPage x) { return x.Name == page; });
            if (p == null) return;
            toMake.Remove(p);
            StackPanel place = Places[page];
            place.Children.Add(Ui.Text(p.Name, "Title")); place.Children.Add(Ui.Text(p.Lead, "Lead")); place.Children.Add(new Border { Height = 14 });
            if (page == "Update") place.Children.Add(AddRunCard().Root);
            string group = "";
            bool any = false;
            foreach (MenuItem i in Menu.Items)
            {
                if (i.Page != page || i.Icon == '\0') continue;
                if (i.Group != null && i.Group != group)
                {
                    TextBlock head = Ui.Heading(group = i.Group);
                    place.Children.Add(head);
                    if (!any) head.Margin = new Thickness(0, 4, 0, 8);
                }
                Card card = Ui.Card(new CardOptions { Icon = i.Icon, Title = i.Title, Help = i.Help, ButtonText = i.Button, Accent = i.Accent, Switch = i.Switch, Chevron = i.Button == null && !i.Switch, Shield = Menu.Asks(i) });
                Helps[i.Key] = card.Help; Facts[i.Key] = card.Fact;
                Connect(card.Button, i.Key);
                place.Children.Add(card.Root);
                any = true;
            }
            if (page == "Fix and go back") { backups = Ui.Text("", "Caption"); backups.Margin = new Thickness(0, 12, 0, 0); place.Children.Add(backups); }
            if (page == "Update") ShowSteps();
            if (Data != null) ShowPages(Data);
            ShowCleanup();
        }

        public RunCard AddRunCard()
        {
            var root = (Border)Ui.Load(@"<Border Visibility=""Collapsed"" Style=""{StaticResource CardBorder}"" Margin=""0,0,0,4""><DockPanel Margin=""16,14"">
  <StackPanel DockPanel.Dock=""Right"" Orientation=""Horizontal"" Margin=""16,0,0,0"" VerticalAlignment=""Center""><Button x:Name=""Show"" Content=""Show the run""/><Button x:Name=""Stop"" Margin=""8,0,0,0"" Content=""Stop the run""/></StackPanel>
  <StackPanel VerticalAlignment=""Center""><TextBlock x:Name=""Text"" Margin=""0,0,0,8"" TextWrapping=""Wrap""/><ProgressBar x:Name=""Progress"" AutomationProperties.Name=""Steps done""/><TextBlock x:Name=""Note"" Margin=""0,8,0,0"" Style=""{StaticResource Caption}""/></StackPanel>
</DockPanel></Border>");
            var card = new RunCard { Root = root, Text = Ui.Find<TextBlock>(root, "Text"), Note = Ui.Find<TextBlock>(root, "Note"), Progress = Ui.Find<ProgressBar>(root, "Progress"), Stop = Ui.Find<Button>(root, "Stop") };
            Connect(card.Stop, "stop"); Connect(Ui.Find<Button>(root, "Show"), "progress");
            RunCards.Add(card);
            return card;
        }

        // ----- The steps -----

        List<PSObject> stepGroups;          // what Get-MenuSteps gave; null: not looked up yet
        readonly List<string> stepProblems = new List<string>();
        readonly List<UIElement> stepParts = new List<UIElement>();
        string stepStamp;                   // Data.StepStamp when they were looked up
        IDictionary<string, string> tips = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);

        // Lists the steps to tick on the Update page, again when they changed; what was ticked stays ticked.
        void ShowSteps()
        {
            StackPanel place = Places["Update"];
            var ticked = new HashSet<string>(Ticks(), StringComparer.OrdinalIgnoreCase);
            foreach (UIElement e in stepParts) place.Children.Remove(e);
            stepParts.Clear(); Steps.Clear();
            var top = new DockPanel { Margin = new Thickness(0, 20, 0, 0) };
            Button link = Ui.Button("See which ones run on this PC", "LinkButton");
            DockPanel.SetDock(link, Dock.Right);
            Buttons.Remove("list");
            Connect(link, "list");
            TextBlock head = Ui.Heading("Choose steps"), lead = Ui.Text("A run does all of these, several at a time where it can, and passes over tools this PC does not have. Tick some to run only those, or all but those. Point at one for how it went last time.", "Caption");
            head.Margin = new Thickness(0); lead.Margin = new Thickness(0, 2, 0, 8);
            top.Children.Add(link); top.Children.Add(head);
            stepParts.Add(top); stepParts.Add(lead);
            // What is wrong with the files of your own steps.
            foreach (string p in stepProblems) { TextBlock t = Ui.Text(p, "Caption", "Warning"); t.Margin = new Thickness(0, 0, 0, 8); stepParts.Add(t); }
            var all = new StackPanel();
            stepParts.Add(new Border { Style = Theme.Style("CardBorder"), Padding = new Thickness(16, 4, 16, 8), Child = all });
            if (stepGroups == null) { TextBlock t = Ui.Text(stepsProblem ?? "Looking up the steps...", null, "Text2"); t.TextWrapping = TextWrapping.Wrap; t.Margin = new Thickness(0, 10, 0, 10); all.Children.Add(t); }
            else foreach (PSObject g in stepGroups)
            {
                TextBlock name = Ui.Text(Engine.Text(g, "Name")), about = Ui.Text(Engine.Text(g, "About"), "Caption");
                name.FontWeight = FontWeights.SemiBold; name.Margin = new Thickness(0, 10, 0, 0); about.Margin = new Thickness(0, 0, 0, 10);
                var grid = new UniformGrid { Columns = 2 };
                foreach (PSObject s in Engine.List(g, "Steps"))
                {
                    var step = new StepBox { Name = Engine.Text(s, "Name"), Help = Engine.Text(s, "Help"), Box = (CheckBox)Ui.Part("StepBox") };
                    UIElementCollection words = ((System.Windows.Controls.Panel)step.Box.Content).Children;
                    ((TextBlock)words[0]).Text = step.Name; ((TextBlock)words[1]).Text = step.Help;
                    AutomationProperties.SetName(step.Box, step.Name); AutomationProperties.SetHelpText(step.Box, step.Help);
                    step.Box.Tag = step.Name;
                    step.Box.IsChecked = ticked.Contains(step.Name);
                    step.Box.Checked += delegate { ShowTicks(); };
                    step.Box.Unchecked += delegate { ShowTicks(); };
                    Steps.Add(step);
                    grid.Children.Add(step.Box);
                }
                all.Children.Add(name); all.Children.Add(about); all.Children.Add(grid);
            }
            foreach (UIElement e in stepParts) place.Children.Add(e);
            ShowTips();
            ShowTicks();
        }

        void ShowTips() { foreach (StepBox s in Steps) { string tip; s.Box.ToolTip = tips.TryGetValue(s.Name, out tip) ? tip : "Not run yet."; } }

        // The names of the steps ticked.
        public List<string> Ticks() { return Steps.FindAll(delegate(StepBox s) { return s.Box.IsChecked == true; }).ConvertAll(delegate(StepBox s) { return s.Name; }); }

        // The bar at the bottom: there on the Update page while steps are ticked.
        void ShowTicks()
        {
            int n = Ticks().Count;
            TickBar.Visibility = n > 0 && At == "Update" && Pages.Top == null && Search.Text.Trim() == "" ? Visibility.Visible : Visibility.Collapsed;
            Ui.Live(Ticked, Ui.Count(n, "step") + " ticked");
        }

        // ----- Going from page to page -----

        // Shows a page, once what is open over the one before has closed.
        public async Task GoTo(string page)
        {
            if (!await CloseViews()) { Mark(); return; }
            if (Leaving) return;
            Make(page);
            At = page;
            foreach (KeyValuePair<string, StackPanel> p in Places) p.Value.Visibility = p.Key == page ? Visibility.Visible : Visibility.Collapsed;
            Found.Visibility = Visibility.Collapsed;
            Mark();
            Scroll.ScrollToTop();
            ShowTicks();
        }

        // The page, or what opened over it with its way back at the top.
        void ShowPlace()
        {
            StopWaiting();
            Page top = Pages.Top;
            ViewPlace.Visibility = top != null ? Visibility.Visible : Visibility.Collapsed;
            Scroll.Visibility = top != null ? Visibility.Collapsed : Visibility.Visible;
            Mark();
            if (top == null) { ShowTicks(); return; }
            Back.Visibility = InSettings ? Visibility.Collapsed : Visibility.Visible;   // the marks at the left say it
            // Where it goes: the page, or the one this was opened from.
            Page under = Pages.Under(top);
            string to = under != null ? Menu.Capital(under.Title) : At;
            backText.Text = to;
            AutomationProperties.SetName(Back, "Back to " + to);
            Back.ToolTip = "Back to " + to + " (Alt+Left)";
            TickBar.Visibility = Visibility.Collapsed;
        }

        // Marks at the left what is shown: the page, or the settings (which have a search of their own: in a narrow window it would
        // be right under this one).
        void Mark()
        {
            RadioButton mark = InSettings ? settings : Found.Visibility != Visibility.Visible ? Nav[At] : null;
            marking = true;
            try { if (mark != null) mark.IsChecked = true; else foreach (NavWord n in navWords) n.Button.IsChecked = false; } finally { marking = false; }
            searchTop.Visibility = Compact && !InSettings ? Visibility.Visible : Visibility.Collapsed;
        }

        // Until what the window was opened for is there: a quiet spinner in the page's place.
        public void ShowWait()
        {
            if (Wait.Children.Count == 0) Wait.Children.Add(Ui.Waiting("Opening..."));
            Wait.Visibility = Visibility.Visible; Scroll.Visibility = Visibility.Collapsed;
        }
        void StopWaiting() { Wait.Visibility = Visibility.Collapsed; Wait.Children.Clear(); }

        // Narrow windows: the pages' names small under their icons, and the search above the page.
        void Lay(double width)
        {
            bool compact = width < 960;
            if (laidOut && Compact == compact) return;
            laidOut = true;
            Compact = compact;
            navColumn.Width = new GridLength(compact ? 88 : 248);
            navPanel.Margin = compact ? new Thickness(4, 8, 4, 4) : new Thickness(8, 8, 8, 4);
            foreach (NavWord w in navWords)
            {
                w.Row.Orientation = compact ? Orientation.Vertical : Orientation.Horizontal;
                w.Row.Width = compact ? 56 : double.NaN;
                ((TextBlock)w.Row.Children[0]).HorizontalAlignment = compact ? HorizontalAlignment.Center : HorizontalAlignment.Left;
                w.Word.Margin = compact ? new Thickness(0, 4, 0, 0) : new Thickness(14, 0, 0, 0);
                w.Word.FontSize = compact ? 11 : 14;
                w.Word.TextWrapping = compact ? TextWrapping.Wrap : TextWrapping.NoWrap;
                w.Button.Height = compact ? double.NaN : 36;
                w.Button.MinHeight = compact ? 52 : 0;
            }
            Grid from = compact ? searchPlace : searchTop, to = compact ? searchTop : searchPlace;
            if (from.Children.Contains(searchBox)) { from.Children.Remove(searchBox); to.Children.Add(searchBox); }
            searchPlace.Visibility = compact ? Visibility.Collapsed : Visibility.Visible;
            searchTop.Visibility = compact && !InSettings ? Visibility.Visible : Visibility.Collapsed;
        }

        // ----- The search -----

        // Shows the entries found instead of the page, or with nothing to look for, the page again.
        async Task Find(string text)
        {
            if (text.Trim() == "") { if (Found.Visibility == Visibility.Visible) await GoTo(At); return; }
            if (!await CloseViews()) { Search.Text = ""; return; }
            if (Leaving || Search.Text != text) return;
            foreach (StackPanel p in Places.Values) p.Visibility = Visibility.Collapsed;
            List<MenuItem> found = Menu.Find(text);
            // The steps with it too, to tick on the Update page.
            Make("Update");
            List<StepBox> steps = Steps.FindAll(delegate(StepBox s) { return Menu.Has(s.Name + " " + s.Help, text) && !found.Exists(delegate(MenuItem i) { return s.Name.Equals(i.Title, StringComparison.OrdinalIgnoreCase); }); });
            if (steps.Count > 6) steps.RemoveRange(6, steps.Count - 6);
            int count = found.Count + steps.Count;
            Found.Children.Clear();
            TextBlock title = Ui.Text(count > 0 ? count + " found" : "Nothing found", "Title");
            title.Margin = new Thickness(0, 0, 0, 14);
            Found.Children.Add(title);
            if (count == 0) Found.Children.Add(Ui.Text("Try another word, or look in the settings.", "Lead"));
            foreach (MenuItem i in found)
            {
                string key = i.Key;
                AddFound(i.Icon != '\0' ? i.Icon : key == "settings" ? '\uE713' : key == "dashboard" ? '\uE80F' : '\uE895', i.Title ?? i.Label, i.Help, i.Opens ? "Opens now" : "On " + i.Page, key, delegate { return OpenFound(key); });
            }
            foreach (StepBox s in steps)
            {
                string name = s.Name;
                AddFound('\uE73E', name, s.Help + ". A step of every run; tick it on the Update page to run it alone.", "On Update", name, async delegate
                {
                    Search.Text = "";
                    await GoTo("Update");
                    StepBox now = Steps.Find(delegate(StepBox x) { return x.Name == name; });
                    if (now != null) await ShowAt(now.Box);
                });
            }
            if (!found.Exists(delegate(MenuItem i) { return i.Key == "settings"; }))
                AddFound('\uE713', "Look for \"" + text.Trim() + "\" in the settings", "Opens the settings, which have a search of their own.", "", "settings", delegate { return OpenFound("settings"); });
            Found.Visibility = Visibility.Visible;
            Mark();
            Scroll.ScrollToTop();
            ShowTicks();
        }

        void AddFound(char icon, string title, string help, string fact, string tag, Func<Task> open)
        {
            Card card = Ui.Card(new CardOptions { Icon = icon, Title = title, Help = help, Fact = fact, Chevron = true });
            card.Root.Tag = tag;
            Ui.On(card.Button, "Menu search", open);
            Found.Children.Add(card.Root);
        }

        // Opens a search result: its page, or for what a click would start or switch, the page it's on.
        async Task OpenFound(string key)
        {
            MenuItem item = Menu.Item(key);
            Search.Text = "";
            if (item.Opens) { await Do(key); return; }
            await GoTo(item.Page);
            ButtonBase to = null;
            if (key == "only" || key == "skip" || key == "stop" || key == "progress") { if (Steps.Count > 0) to = Steps[0].Box; }
            else if (key == "update" || key == "check") to = Runners.FindLast(delegate(ButtonBase b) { return key.Equals(b.Tag); });
            else Buttons.TryGetValue(key, out to);
            if (to != null) await ShowAt(to);
        }
        async Task ShowAt(FrameworkElement what)
        {
            await Window.Dispatcher.InvokeAsync(delegate { }, DispatcherPriority.Loaded);
            what.BringIntoView();
            what.Focus();
        }

        // ----- Keys -----

        protected override bool PageHasKeys { get { return !Search.IsKeyboardFocused; } }

        // Ctrl+F searches; Enter there opens the first result, Esc ends the search, or else closes the window.
        protected override bool Key(KeyEventArgs e)
        {
            if (e.Key == System.Windows.Input.Key.F && Keyboard.Modifiers == ModifierKeys.Control) { Search.Focus(); return true; }
            if (e.Key == System.Windows.Input.Key.Escape)
            {
                if (Search.Text != "") { Search.Text = ""; return true; }
                if (Pages.Top != null) return false;
                Window.Close();
                return true;
            }
            if (e.Key != System.Windows.Input.Key.Return || !Search.IsKeyboardFocused) return false;
            // (Used in any case, or else it would press the button that Enter is for in what is open over the page.)
            if (Search.Text.Trim() != "") foreach (UIElement c in Found.Children) { var b = c as Button; if (b != null) { b.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent, b)); break; } }
            return true;
        }

        // Enter at the left doesn't press the button that Enter is for in what is open over the page (Save, say).
        protected override bool KeyAfter(KeyEventArgs e) { return e.Key == System.Windows.Input.Key.Return && Pages.Top != null && navPanel.IsKeyboardFocusWithin; }

        // ----- What the window shows -----

        class Wanted { public bool On; public DateTime Until; }
        readonly Dictionary<string, Wanted> pending = new Dictionary<string, Wanted>();   // switches just clicked

        static bool IsOn(HomeData d, string key) { return key == "schedule" ? d.Scheduled : key == "desktop" ? d.Desktop : d.Tray; }

        public void Show(HomeData d)
        {
            bool waited = Data == null && Wait.Visibility == Visibility.Visible && first == null && opening == null && Pages.Top == null;
            Data = d;
            Home.Show(d);
            if (waited) ShowPlace();
            ShowPages(d);
        }

        // What it says on the pages, as far as they are made: the switches, the run going on, the driver backups.
        void ShowPages(HomeData d)
        {
            // The switches: on or off, and as tooltip what a click will do. One just clicked waits for its work to be done, instead
            // of jumping back meanwhile.
            if (Facts.ContainsKey("schedule"))
            {
                foreach (MenuItem i in Menu.Make(d.Scheduled, d.Desktop, d.Tray))
                {
                    if (!i.Switch) continue;
                    Wanted w;
                    if (pending.TryGetValue(i.Key, out w) && DateTime.Now >= w.Until) { pending.Remove(i.Key); w = null; }
                    showing = true;
                    try { ((ToggleButton)Buttons[i.Key]).IsChecked = w != null ? w.On : IsOn(d, i.Key); } finally { showing = false; }
                    Buttons[i.Key].ToolTip = i.Label + ". " + i.Help;
                }
                Helps["schedule"].Text = Menu.ScheduleText(d.Task, DateTime.Now);
            }
            if (backups != null) backups.Text = d.Backups == null ? "" : d.Backups + " They are copies of the drivers from before an update, in case a new one is bad. If a device stopped working after an update, try Restore points above first; the copies, in " + System.IO.Path.Combine(App.LogRoot, "Driver backups") + ", are for someone who helps you.";
            // A run going on: how far it is instead of the buttons, and nothing that would start another.
            foreach (RunCard card in RunCards)
            {
                card.Root.Visibility = d.Running ? Visibility.Visible : Visibility.Collapsed;
                card.Text.Text = d.Progress != null ? Menu.Capital(Words.Progress(d.Progress, DateTime.Now)) : "It is getting ready.";
                card.Progress.Visibility = d.Progress != null ? Visibility.Visible : Visibility.Collapsed;
                string about = "";
                if (d.Progress != null)
                {
                    card.Progress.Maximum = Math.Max(1, d.Progress.Total); card.Progress.Value = d.Progress.Number;
                    StepBox s = Steps.Find(delegate(StepBox x) { return x.Name == d.Progress.Step; });
                    if (s != null && s.Help != "") about = (d.Progress.Others > 0 ? s.Name : "This step") + ": " + char.ToLowerInvariant(s.Help[0]) + s.Help.Substring(1) + ". ";
                }
                card.Note.Text = about + "You can use the PC meanwhile. Show the run says more.";
                card.Stop.IsEnabled = d.Running;
            }
            bool starting = DateTime.UtcNow < Actions.RunStarts;   // one that was just asked for: a second click starts no second one
            foreach (ButtonBase b in Runners) { b.IsEnabled = !d.Running && !starting; b.ToolTip = d.Running || starting ? "A run is going on. This works again once it has finished." : App.IsAdmin() ? null : Ui.ShieldHelp; }
        }

        Task reading;
        bool readAll, readAgain;

        // Reads how things are now, beside the window, and shows it. all: also what doesn't seem to have changed.
        public Task Refresh(bool all)
        {
            if (Leaving) return Nothing;
            if (all) readAll = true;
            if (reading != null && !reading.IsCompleted) { if (all) readAgain = true; return reading; }
            return reading = ReadNow();
        }
        async Task ReadNow()
        {
            do
            {
                bool all = readAll;
                readAll = readAgain = false;
                HomeData d = await Task.Run(delegate { return Reader.Read(all); });
                if (Leaving) return;
                Show(d);
                if (all) moreStamp = null;
                if (loaded) Start(More);
            } while (readAgain);
        }

        // ----- What needs PowerShell -----

        bool loaded, looking;
        string moreStamp;       // Data.Stamp when the tips and facts were looked up; null: they have to be
        bool cleanupDue = true, measuring, cleanupFailed;   // failed: until the next run, or the next time this is opened
        string cleanupTotal, cleanupFree;

        // The steps, their tips, what Clean up's cards say, and how much the cleanup would free: what changed since the last time.
        async Task More()
        {
            if (Data.Running) cleanupDue = true;
            if (looking || DateTime.UtcNow < lookAgain) return;
            looking = true;
            bool well = false;
            try
            {
                while (!Leaving && (stepGroups == null || stepStamp != Data.StepStamp))
                {
                    string stamp = Data.StepStamp, settings = HomeReader.SettingsStamp();
                    PSObject r = One(await Engine.Call("Get-MenuSteps", "Root", App.Root));
                    if (Leaving) return;
                    stepStamp = stamp;
                    stepGroups = Engine.List(r, "Groups");
                    stepProblems.Clear();
                    foreach (PSObject p in Engine.List(r, "Problems")) stepProblems.Add(Engine.Text(p));
                    List<string> off = Engine.List(r, "Disabled").ConvertAll(delegate(PSObject o) { return Engine.Text(o); });
                    int free = (int)Engine.Number(r, "MinFree");
                    await Task.Run(delegate { Reader.Correct(settings, off, free); });   // it may be reading
                    if (Leaving) return;
                    bool made = !toMake.Exists(delegate(MenuPage p) { return p.Name == "Update"; });
                    if (made) { ShowSteps(); ShowPages(Data); }
                    if (Found.Visibility == Visibility.Visible) await Find(Search.Text);
                }
                while (!Leaving && moreStamp != Data.Stamp)
                {
                    string stamp = Data.Stamp;
                    PSObject r = One(await Engine.Script("@{ Tips = Get-StepTips @(Get-RunHistory); Facts = Get-MenuFacts $Run.LogRoot }"));
                    if (Leaving) return;
                    moreStamp = stamp;
                    tips = Texts(Engine.Get(r, "Tips"));
                    facts = Texts(Engine.Get(r, "Facts"));
                    ShowTips(); ShowFacts();
                }
                well = true;
            }
            catch (EngineException e) { NotNow(e); throw; }
            finally { looking = false; if (well) failures = 0; }
            if (cleanupDue && !measuring && !Data.Running && !Leaving) await Measure();
        }
        // PowerShell didn't give it: it's asked again later, less and less often.
        void NotNow(Exception e)
        {
            lookAgain = DateTime.UtcNow.AddSeconds(Math.Min(300, 30 * Math.Pow(2, failures++)));
            stepsProblem = "The steps can't be looked up: " + e.Message + " It is tried again in a while. If it stays, install Update Windows again.";
            if (stepGroups == null && !toMake.Exists(delegate(MenuPage p) { return p.Name == "Update"; })) ShowSteps();
        }
        DateTime lookAgain;
        int failures;
        string stepsProblem;
        static PSObject One(List<PSObject> found) { return found.Count > 0 ? found[found.Count - 1] : null; }
        static IDictionary<string, string> Texts(object table)
        {
            var all = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            var from = table as System.Collections.IDictionary;
            if (from != null) foreach (System.Collections.DictionaryEntry e in from) all[Engine.Text(e.Key)] = Engine.Text(e.Value);
            return all;
        }

        IDictionary<string, string> facts = new Dictionary<string, string>();
        void ShowFacts() { foreach (string key in new[] { "unused", "duplicates", "cleanups" }) if (Facts.ContainsKey(key)) { string f; Facts[key].Text = facts.TryGetValue(key, out f) ? f : ""; } }

        // How much space the cleanup would free: measured beside everything else, for it takes seconds. When the window opens, and
        // again after each run.
        async Task Measure()
        {
            measuring = true; cleanupDue = false; cleanupFailed = true;
            try
            {
                PSObject ends = One(await Engine.Call("Start-MenuCleanup", "Root", App.Root));
                var handle = ends == null ? null : ends.BaseObject as WaitHandle;
                if (handle != null)
                {
                    var done = new TaskCompletionSource<bool>();
                    RegisteredWaitHandle wait = ThreadPool.RegisterWaitForSingleObject(handle, delegate { done.TrySetResult(true); }, null, -1, true);
                    await done.Task;
                    wait.Unregister(null);
                }
                PSObject r = One(await Engine.Call("Receive-MenuCleanup"));
                if (Leaving || r == null) return;
                cleanupTotal = Engine.Text(r, "Total"); cleanupFree = Engine.Text(r, "Free");
                cleanupFailed = false;
            }
            finally { measuring = false; if (!Leaving) ShowCleanup(); }
        }

        void ShowCleanup()
        {
            if (!Helps.ContainsKey("cleanup")) return;   // its page isn't made yet
            Helps["cleanup"].Text = string.IsNullOrEmpty(cleanupTotal) && !(cleanupFailed && !measuring) ? Menu.Item("cleanup").Help : Menu.Item("cleanup").Help.Replace(Menu.Measuring, cleanupTotal ?? "").Trim();
            Facts["cleanup"].Text = string.IsNullOrEmpty(cleanupFree) ? (cleanupFailed && !measuring ? "" : "Measuring...") : (App.IsAdmin() ? "Frees about " : "Frees at least ") + cleanupFree;   // (some folders are closed to who isn't)
            ShowFacts();
        }

        // ----- Doing what an entry says -----

        class Next { public string Key; public MenuPick Pick; public bool AtPage; }
        string opening;      // the entry that is being done
        Next next;           // and the one after it
        public string Opening { get { return opening; } }

        public override void Invoke(string key) { Start(delegate { return Do(key); }); }
        public override void ChangedSomething() { Start(delegate { return Refresh(true); }); }

        // Does what the entry says (a click on it), and shows what came of it. Nothing while a question is open: that needs its answer
        // first. atPage: on the entry's own page, so that Back goes there.
        public async Task Do(string key, MenuPick pick = null, bool atPage = false)
        {
            if (Leaving || Ui.Asking(Window)) return;
            // Something is open over the page: that goes first, and once its code has ended comes this.
            if (Pages.Top != null || opening != null)
            {
                if ((Pages.Top != null && Pages.Top.Entry == key && pick == null) || !await CloseViews()) return;
                DoNext(key, pick, atPage);
                return;
            }
            opening = key;
            try { await Entry(key, pick, atPage); } finally { opening = null; GoOn(); }
        }

        // Do in a moment: once the code that runs now has ended.
        public void DoNext(string key, MenuPick pick, bool atPage) { next = new Next { Key = key, Pick = pick, AtPage = atPage }; GoOn(); }
        void GoOn()
        {
            if (next == null) return;
            Window.Dispatcher.BeginInvoke(DispatcherPriority.ContextIdle, new Action(delegate
            {
                // While the entry before still asks or says something, this waits for its end (Do starts it again).
                if (next == null || Leaving || (opening != null && Pages.Top == null)) return;
                Next n = next;
                next = null;
                Start(delegate { return Do(n.Key, n.Pick, n.AtPage); });
            }));
        }

        async Task Entry(string key, MenuPick pick, bool atPage)
        {
            if (key == "dashboard") { StopWaiting(); Scroll.Visibility = Visibility.Visible; await GoTo("Home"); return; }
            MenuItem item = Menu.Item(key);
            if (atPage && key != "settings" && (At != item.Page || Found.Visibility == Visibility.Visible)) { Search.Text = ""; await GoTo(item.Page); }
            if (item.Switch && Data == null) return;   // not known yet whether it's on
            bool on = item.Switch && !IsOn(Data, key);
            if (item.Switch) pending[key] = new Wanted { On = on, Until = DateTime.Now.AddMinutes(2) };
            string message = null;
            movesThen = moves;
            try { message = await Actions.Do(item, Ticks(), pick, on); }
            catch (OperationCanceledException) { }
            catch (Exception e) { App.WriteError("Menu", e); message = "That didn't work: " + e.Message + "\n\nTry it once more. If it keeps happening, Check this setup (on the This tool page) may say why."; }
            pending.Remove(key);
            if (Leaving) return;
            if (Wait.Visibility == Visibility.Visible) ShowPlace();   // nothing opened
            if (Actions.Closes) { await TryClose(); return; }
            if (message != null) await Message.Show(Window, message, App.Name, "OK", "Information");
            await Refresh(true);   // it may have changed what the pages say
        }

        // The log of a step, over the page this is on.
        public Task OpenLog(string step) { return Do("logs", new MenuPick { Step = step }); }

        // Work that changes the PC ends first.
        protected override async Task<bool> MayClose()
        {
            Task must = Actions.Must;
            if (must != null) try { await must; } catch (Exception) { }   // (its error is said, or written down, by who asked for it)
            return true;
        }

        // ----- Opening -----

        readonly List<DispatcherTimer> timers = new List<DispatcherTimer>();
        bool drawn;
        // What it was opened for, and what to do once it's on the screen.
        Next first;
        public event Action Shown;

        // Before it's shown: with what Home says, and at the entry it was opened for, or on Home.
        public void Prepare(HomeData d, string open, MenuPick pick)
        {
            if (d != null) Show(d);
            if (string.IsNullOrEmpty(open) || open == "dashboard") { if (d == null) ShowWait(); return; }
            first = new Next { Key = open, Pick = pick, AtPage = true };
            if (open != "settings") Start(delegate { return GoTo(Menu.Item(open).Page); });
            ShowWait();
        }

        void Drawn()
        {
            // A run may start or finish meanwhile, from here or elsewhere: what it says stays current. The other pages are made while
            // nothing else goes on, and what they say is looked up.
            Every(5, DispatcherPriority.Background, delegate { Start(delegate { return Refresh(false); }); return true; });
            Every(0.01, DispatcherPriority.ApplicationIdle, delegate { if (toMake.Count > 0) Make(toMake[0].Name); return toMake.Count > 0; });
            Engine.Load();
            loaded = true;
            if (Data != null) Start(More);
            if (Shown != null) Ui.Try("Menu", Shown);
            if (first == null) return;
            Next f = first;
            first = null;
            DoNext(f.Key, f.Pick, f.AtPage);
        }

        void Every(double seconds, DispatcherPriority priority, Func<bool> what)
        {
            var t = new DispatcherTimer(priority) { Interval = TimeSpan.FromSeconds(seconds) };
            t.Tick += delegate { Ui.Try("Menu", delegate { if (Leaving || !what()) t.Stop(); }); };
            timers.Add(t);
            t.Start();
        }

        // Home's first data, when it came after the window.
        public void Came(HomeData d) { if (Leaving || Data != null) return; Show(d); if (loaded) Start(More); }
    }
}
