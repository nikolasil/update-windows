// The panel that a click on the icon by the clock opens: how the PC is, and what you do most.

using System;
using System.Collections.Generic;
using System.Globalization;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using Forms = System.Windows.Forms;
using Rectangle = System.Drawing.Rectangle;

namespace UpdateWindowsApp
{
    // A row to click: Key is what Tray.Do gets. Its line of text is Help, or depends on the status (Fill).
    public class PanelRow
    {
        public readonly string Key, Title, Help;
        public readonly char Icon;
        public PanelRow(string key, char icon, string title, string help) { Key = key; Icon = icon; Title = title; Help = help; }
    }

    // One window, made at the first click (that loads WPF) and hidden and shown again after that.
    public class Panel
    {
        // The same names and icons as the main window's (Get-MenuItems in lib\Menu.ps1; a test compares them).
        public static readonly PanelRow[] Rows =
        {
            new PanelRow("home", '\uE80F', "Open Update Windows", ""),
            new PanelRow("report", '\uE9F9', "The last report", ""),
            new PanelRow("history", '\uE81C', "History", ""),
            new PanelRow("AllReports", '\uE8FD', "All reports", ""),
            new PanelRow("settings", '\uE713', "Settings", "When it runs, what it updates, and alerts"),
            new PanelRow("tools", '\uE90F', "Tools", "")
        };
        // The keys are the actions of the main window (update.ps1 -Window).
        public static readonly PanelRow[] Tools =
        {
            new PanelRow("Biggest", '\uEDA2', "Biggest files", "A drive's 200 biggest files"),
            new PanelRow("Duplicates", '\uE8C8', "Duplicate files", "Files stored more than once, to clear out"),
            new PanelRow("UnusedApps", '\uE71D', "Unused apps", "Apps you haven't opened in a while"),
            new PanelRow("Startup", '\uE7E8', "What starts with Windows", "A switch for everything that starts by itself"),
            new PanelRow("OldDrivers", '\uE772', "Old driver versions", "Left behind by newer ones, to remove"),
            new PanelRow("Logs", '\uE8A5', "Step logs", "What each step of a run wrote"),
            new PanelRow("RestorePoints", '\uE777', "Restore points", "Moments Windows can be taken back to")
        };
        const double PanelWidth = 360;

        // For the tests too.
        public Window Window { get; private set; }
        public readonly Dictionary<string, Button> Buttons = new Dictionary<string, Button>();
        public readonly Dictionary<string, TextBlock> Helps = new Dictionary<string, TextBlock>();
        public Grid Root { get; private set; }
        public TextBlock Mark, Headline, Health, LastRun, NextRun, StartNote, StopNote, Step, Arrow;
        public StackPanel StartPart, GoingPart, ToolsPart;
        public ProgressBar Progress;
        public ScrollViewer Scroll;

        readonly Action<string> pressed;
        readonly List<Button> order = new List<Button>();   // as the arrow keys go
        Forms.Screen screen;                                // where it's shown; null before that
        bool done;

        // (Not inlined, here and below: the icon's own code would load WPF with it.)
        public bool IsOpen { [MethodImpl(MethodImplOptions.NoInlining)] get { return Window.IsVisible; } }
        public DateTime HiddenAt { get; private set; }   // UTC; when a click elsewhere closed it

        // Pressed: the keys that Tray.Do knows ("tools" stays in here).
        [MethodImpl(MethodImplOptions.NoInlining)]
        public Panel(bool? dark, Action<string> pressed)
        {
            this.pressed = pressed;
            // Drawn without the graphics card: its driver takes 40 MB, and longer to load than all of this.
            RenderOptions.ProcessRenderMode = RenderMode.SoftwareOnly;
            Window w = Window = Theme.NewWindow(App.Name, dark);
            w.Width = PanelWidth; w.Height = 600;
            w.WindowStyle = WindowStyle.None; w.ResizeMode = ResizeMode.NoResize; w.ShowInTaskbar = false; w.Topmost = true;
            w.WindowStartupLocation = WindowStartupLocation.Manual;

            Root = new Grid { Focusable = true, FocusVisualStyle = null };
            Theme.Set(Root, System.Windows.Controls.Panel.BackgroundProperty, "Card");
            KeyboardNavigation.SetIsTabStop(Root, false);
            KeyboardNavigation.SetTabNavigation(Root, KeyboardNavigationMode.Cycle);
            foreach (GridLength height in new[] { GridLength.Auto, GridLength.Auto, new GridLength(1, GridUnitType.Star), GridLength.Auto }) Root.RowDefinitions.Add(new RowDefinition { Height = height });
            Add(Root, Top(), 0, 0);
            Add(Root, Middle(), 1, 0);

            var rows = new StackPanel { Margin = new Thickness(4) };
            foreach (PanelRow r in Rows) rows.Children.Add(Row(r));
            ToolsPart = new StackPanel();
            foreach (PanelRow r in Tools) ToolsPart.Children.Add(Row(r));
            rows.Children.Add(ToolsPart);
            Scroll = new ScrollViewer { VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Focusable = false, Content = rows };
            Add(Root, Lined(Scroll), 2, 0);
            Border bottom = Lined(new StackPanel { Margin = new Thickness(4, 2, 4, 2), Children = { Row(new PanelRow("close", '\uE711', "Close the tray icon", "")) } });
            Theme.Set(bottom, Border.BackgroundProperty, "Window");
            Add(Root, bottom, 3, 0);
            w.Content = Root;
            OpenTools(false);

            w.PreviewKeyDown += delegate(object sender, KeyEventArgs e) { if (Press(e.Key)) e.Handled = true; };
            // A click elsewhere.
            w.Deactivated += delegate { if (IsOpen) { Hide(); HiddenAt = DateTime.UtcNow; } };
            // Opened again, WPF puts the keyboard back on the last button used, which may be the one that closes the
            // tray icon: start on none (see Show).
            w.Activated += delegate { w.Dispatcher.BeginInvoke(DispatcherPriority.Input, new Action(delegate { Root.Focus(); })); };
            // Alt+F4 hides it too: a closed window can't be shown again.
            w.Closing += delegate(object sender, System.ComponentModel.CancelEventArgs e) { if (!done) { e.Cancel = true; Hide(); } };
        }

        // ----- What's in it -----

        static void Add(Grid grid, UIElement part, int row, int column) { Grid.SetRow(part, row); Grid.SetColumn(part, column); grid.Children.Add(part); }

        // With a line above it.
        static Border Lined(UIElement child)
        {
            var b = new Border { BorderThickness = new Thickness(0, 1, 0, 0), Child = child };
            Theme.Set(b, Border.BorderBrushProperty, "Divider");
            return b;
        }

        // How the PC is.
        Grid Top()
        {
            var top = new Grid { Margin = new Thickness(16, 16, 16, 14), ColumnDefinitions = { new ColumnDefinition { Width = new GridLength(36) }, new ColumnDefinition() } };
            Mark = Theme.Text("", "Icon");
            Mark.FontSize = 20; Mark.VerticalAlignment = VerticalAlignment.Top; Mark.Margin = new Thickness(0, 2, 0, 0);
            Add(top, Mark, 0, 0);
            Headline = new TextBlock { FontSize = 16, FontWeight = FontWeights.SemiBold, LineHeight = 22, TextWrapping = TextWrapping.Wrap };
            AutomationProperties.SetLiveSetting(Headline, AutomationLiveSetting.Polite);
            var facts = new Grid { Margin = new Thickness(0, 6, 0, 0), ColumnDefinitions = { new ColumnDefinition { Width = GridLength.Auto }, new ColumnDefinition() } };
            Health = Fact(facts, "PC health"); LastRun = Fact(facts, "Last run"); NextRun = Fact(facts, "Next run");
            Add(top, new StackPanel { Children = { Headline, facts } }, 0, 1);
            return top;
        }

        TextBlock Fact(Grid facts, string name)
        {
            int row = facts.RowDefinitions.Count;
            facts.RowDefinitions.Add(new RowDefinition());
            TextBlock label = Theme.Text(name, "Caption"), value = Theme.Text("", "Caption");
            label.Margin = new Thickness(0, 1, 14, 1); value.Margin = new Thickness(0, 1, 0, 1);
            Theme.Set(value, TextBlock.ForegroundProperty, "Text");
            Add(facts, label, row, 0); Add(facts, value, row, 1);
            return value;
        }

        // The buttons that start a run, or how far the one going on is.
        Grid Middle()
        {
            StartNote = Note(""); StopNote = Note("The step running now is stopped, and the rest are not run. Asks first.");
            StartPart = new StackPanel { Children = { BigButton("update", "Update everything", "AccentButton", '\uE895', 0), BigButton("check", "Check what would update", null, '\uE721', 8), StartNote } };
            Step = new TextBlock { TextWrapping = TextWrapping.Wrap, LineHeight = 20 };
            Progress = new ProgressBar { Margin = new Thickness(0, 8, 0, 12) };
            AutomationProperties.SetName(Progress, "Steps done");
            GoingPart = new StackPanel { Visibility = Visibility.Collapsed, Children = { Step, Progress, BigButton("progress", "Show the run", null, '\0', 0), BigButton("stop", "Stop the run", null, '\0', 8), StopNote } };
            return new Grid { Margin = new Thickness(16, 0, 16, 14), Children = { StartPart, GoingPart } };
        }

        TextBlock Note(string text) { TextBlock t = Theme.Text(text, "Caption"); t.Margin = new Thickness(0, 8, 0, 0); return t; }

        Button BigButton(string key, string text, string style, char icon, double above)
        {
            var b = new Button { Content = text, Margin = new Thickness(0, above, 0, 0) };
            if (style != null) b.Style = Theme.Style(style);
            if (icon != '\0')
            {
                TextBlock mark = Theme.Text(icon.ToString(), "Icon");
                mark.Margin = new Thickness(0, 0, 8, 0);
                b.Content = new StackPanel { Orientation = Orientation.Horizontal, Children = { mark, new TextBlock { Text = text } } };
                AutomationProperties.SetName(b, text);
            }
            return Connect(b, key);
        }

        // An icon, a name and what it does (the CardBody of lib\Styles.xaml).
        Button Row(PanelRow row)
        {
            var body = new Grid { Margin = new Thickness(12, 4, 12, 4), MinHeight = 36 };
            foreach (GridLength width in new[] { GridLength.Auto, new GridLength(1, GridUnitType.Star), GridLength.Auto }) body.ColumnDefinitions.Add(new ColumnDefinition { Width = width });
            TextBlock mark = Theme.Text(row.Icon.ToString(), "Icon");
            mark.Width = 20; mark.TextAlignment = TextAlignment.Center; mark.Margin = new Thickness(0, 0, 16, 0);
            Add(body, mark, 0, 0);
            TextBlock help = Helps[row.Key] = Theme.Text(row.Help, "Caption");
            Add(body, new StackPanel { VerticalAlignment = VerticalAlignment.Center, Children = { new TextBlock { Text = row.Title, TextWrapping = TextWrapping.Wrap, LineHeight = 20 }, help } }, 0, 1);
            if (row.Key == "tools")
            {
                Arrow = Theme.Text("", "Icon");
                Arrow.FontSize = 12; Arrow.VerticalAlignment = VerticalAlignment.Center; Arrow.Margin = new Thickness(16, 0, 0, 0);
                Theme.Set(Arrow, TextBlock.ForegroundProperty, "Text2");
                Add(body, Arrow, 0, 2);
            }
            var b = new Button { Style = Theme.Style("RowButton"), Content = body };
            AutomationProperties.SetName(b, row.Title);
            AutomationProperties.SetHelpText(b, row.Help);
            return Connect(b, row.Key);
        }

        Button Connect(Button b, string key)
        {
            b.Click += delegate
            {
                if (key == "tools") { OpenTools(ToolsPart.Visibility != Visibility.Visible); Place(); return; }
                Hide();   // first: what it opens may take a moment
                pressed(key);
            };
            Buttons[key] = b; order.Add(b);
            return b;
        }

        // A row's line of text, and whether it can be clicked (the text then says why not).
        void Help(string key, string text, bool enabled = true)
        {
            Button b = Buttons[key];
            Helps[key].Text = text;
            b.IsEnabled = enabled;
            // Its icon and name are greyed; the reason stays easy to read.
            var body = (Grid)b.Content;
            body.Children[0].Opacity = ((StackPanel)body.Children[1]).Children[0].Opacity = enabled ? 1 : 0.5;
            AutomationProperties.SetHelpText(b, text);
        }

        void OpenTools(bool open)
        {
            ToolsPart.Visibility = open ? Visibility.Visible : Visibility.Collapsed;
            Arrow.Text = open ? "\uE70E" : "\uE70D";
            AutomationProperties.SetItemStatus(Buttons["tools"], open ? "Open" : "Closed");
        }

        // ----- What it says -----

        static string When(DateTime when, DateTime now) { return Regex.Replace(Words.When(when, now), "^on ", ""); }

        [MethodImpl(MethodImplOptions.NoInlining)]
        public void Fill(Status s)
        {
            DateTime now = DateTime.Now, last = DateTime.MinValue;
            bool ran = s.LastRun != null && DateTime.TryParse(s.LastRun, CultureInfo.InvariantCulture, DateTimeStyles.None, out last);
            // The words and marks are Home's.
            Headline.Text = s.Running ? "A run is going on" : Words.Headline(s);
            char icon; string tone;
            if (s.Running) { icon = '\uE895'; tone = "Accent"; }
            else if (!ran) { icon = '\uE946'; tone = "Text2"; }
            else if (s.Problems.Exists(delegate(RunRow r) { return (r.Status ?? "").StartsWith("FAILED", StringComparison.OrdinalIgnoreCase); })) { icon = '\uEA39'; tone = "Bad"; }
            else if (s.Problems.Count > 0 || last < now.AddDays(-30)) { icon = '\uE7BA'; tone = "Warning"; }
            else if (s.SecurityUnchecked) { icon = '\uE946'; tone = "Text2"; }
            else { icon = '\uEC61'; tone = "Good"; }
            Mark.Text = icon.ToString();
            Theme.Set(Mark, TextBlock.ForegroundProperty, tone);

            Health.Text = s.Health.HasValue ? s.Health + " out of 100" : "known after the first full run";
            LastRun.Text = ran ? When(last, now) + ", " + s.LastResult : "none yet";
            NextRun.Text = s.NextRun.HasValue ? When(s.NextRun.Value, now) : s.ScheduleOn == true ? "on schedule"
                : s.ScheduleOn == null ? "not known: Windows didn't say" : "none, scheduled runs are off";

            StartPart.Visibility = s.Running ? Visibility.Collapsed : Visibility.Visible;
            GoingPart.Visibility = s.Running ? Visibility.Visible : Visibility.Collapsed;
            StartNote.Text = "Updating takes 5-30 minutes; checking only lists what is waiting." + (s.Admin ? "" : " Both ask for admin rights.");
            string step = s.Progress != null ? Words.Progress(s.Progress, now) : "It is getting ready.";
            Step.Text = char.ToUpperInvariant(step[0]) + step.Substring(1);
            Progress.Visibility = s.Progress != null ? Visibility.Visible : Visibility.Hidden;
            if (s.Progress != null) { Progress.Maximum = Math.Max(1, s.Progress.Total); Progress.Value = s.Progress.Number; }
            Buttons["stop"].IsEnabled = !s.Stopping;
            Buttons["stop"].Content = s.Stopping ? "Stopping the run..." : "Stop the run";

            string admin = s.Admin ? "" : ". Asks for admin rights";
            Help("home", "Everything in one window" + admin);
            Help("report", s.Report != null ? "What it did and found, in your browser" : "None yet: a run writes one", s.Report != null);
            Help("history", s.HistoryPage != null ? "Every run, with charts, in your browser" : "Nothing yet: a run writes it", s.HistoryPage != null);
            Help("AllReports", "Pick any page the runs wrote" + admin);
            Help("tools", "Space, startup, logs" + admin);
            Help("close", ((s.ScheduleOn == true ? "Updates still run on schedule. " : "") + (s.SignIn ? "Back at sign-in." : "")).TrimEnd());
        }

        // What a key does; true when it did something. (Tab and Enter work by themselves.)
        public bool Press(Key key)
        {
            if (key == Key.Escape) { Hide(); return true; }
            if (key != Key.Down && key != Key.Up && key != Key.Home && key != Key.End) return false;
            List<Button> all = order.FindAll(delegate(Button b) { return b.IsVisible && b.IsEnabled; });
            if (all.Count == 0) return false;
            int at = all.IndexOf(Keyboard.FocusedElement as Button);
            all[key == Key.Home ? 0 : key == Key.End ? all.Count - 1 : key == Key.Down ? (at + 1) % all.Count : at <= 0 ? all.Count - 1 : at - 1].Focus();
            return true;
        }

        // ----- Where it goes -----

        // In the corner by the clock, next to the taskbar whatever edge that's on, and never outside the working area; in
        // pixels. bounds, area: the screen and its working area. taskbar: the main one (it may be on another screen, or
        // null). width, height: as WPF counts, scale times as many pixels.
        public static Rectangle PlaceOn(Rectangle bounds, Rectangle area, Rectangle? taskbar, double width, double height, double scale)
        {
            string edge = area.Top > bounds.Top ? "top" : area.Left > bounds.Left ? "left" : "bottom";
            int left = area.Left, top = area.Top, right = area.Right, bottom = area.Bottom;
            if (taskbar.HasValue && bounds.IntersectsWith(taskbar.Value))
            {
                Rectangle bar = taskbar.Value;
                edge = bar.Width >= bar.Height ? (bar.Top <= bounds.Top ? "top" : "bottom") : bar.Left <= bounds.Left ? "left" : "right";
                // One that hides automatically isn't left out of the working area: keep off it, or the icon is covered.
                if (edge == "top") top = Math.Max(top, bar.Bottom);
                else if (edge == "bottom") bottom = Math.Min(bottom, bar.Top);
                else if (edge == "left") left = Math.Max(left, bar.Right);
                else right = Math.Min(right, bar.Left);
            }
            int gap = (int)Math.Round(12 * scale);
            int w = (int)Math.Min(Math.Ceiling(width * scale), right - left - 2 * gap), h = (int)Math.Min(Math.Ceiling(height * scale), bottom - top - 2 * gap);
            return new Rectangle(edge == "left" ? left + gap : right - gap - w, edge == "top" ? top + gap : bottom - gap - h, w, h);
        }

        // As tall as what's in it (longer than fits: the rows scroll).
        void Place()
        {
            if (screen == null) return;
            IntPtr handle = new WindowInteropHelper(Window).Handle;
            double scale = HwndSource.FromHwnd(handle).CompositionTarget.TransformToDevice.M22;
            // What changed inside first, or the old height is taken; then how tall it would like to be.
            Window.UpdateLayout();
            Root.InvalidateMeasure();
            Root.Measure(new Size(PanelWidth, double.PositiveInfinity));
            Rectangle at = PlaceOn(screen.Bounds, screen.WorkingArea, Taskbar(), PanelWidth, Root.DesiredSize.Height, scale);
            SetWindowPos(handle, new IntPtr(-1), at.X, at.Y, at.Width, at.Height, 0x10);   // on top, without taking the keyboard
            Root.InvalidateMeasure();
        }

        // Windows may not have let it come to the front, and then a click elsewhere doesn't close it. Seen twice in a row, so
        // that it doesn't go away under the pointer.
        public void HideIfBehind()
        {
            if (GetForegroundWindow() == new WindowInteropHelper(Window).Handle) behind = 0;
            else if (++behind >= 2) { behind = 0; Hide(); }
        }
        int behind;
        [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();

        // By the clock, on the screen where the pointer is.
        [MethodImpl(MethodImplOptions.NoInlining)]
        public void Show()
        {
            behind = 0;
            if (screen == null)
            {
                // Without this, keys don't reach a WPF window in a Windows Forms program (the tray icon is one).
                Forms.Integration.ElementHost.EnableModelessKeyboardInterop(Window);
                if (!Theme.Round(new WindowInteropHelper(Window).EnsureHandle())) { Window.BorderThickness = new Thickness(1); Theme.Set(Window, Control.BorderBrushProperty, "ControlStroke"); }
            }
            screen = Forms.Screen.FromPoint(Forms.Cursor.Position);
            Theme.Update(Window);
            OpenTools(false);
            Scroll.ScrollToTop();
            Place();
            Window.Show();
            Place();
            Theme.ToFront(Window);
            // The keyboard is in the panel, on no button yet: an Enter too many doesn't start a run.
            Root.Focus();
        }

        [MethodImpl(MethodImplOptions.NoInlining)]
        public void Hide() { if (Window.IsVisible) Window.Hide(); }

        // After Fill, while it's open: the theme and the height may have changed.
        [MethodImpl(MethodImplOptions.NoInlining)]
        public void Refresh() { Theme.Update(Window); Place(); }

        [MethodImpl(MethodImplOptions.NoInlining)]
        public void Close() { done = true; Window.Close(); }

        // The main taskbar, also when it's hidden automatically.
        static Rectangle? Taskbar()
        {
            var bar = new AppBar(); bar.Size = Marshal.SizeOf(typeof(AppBar));
            if (SHAppBarMessage(5, ref bar) == IntPtr.Zero) return null;
            return Rectangle.FromLTRB(bar.Left, bar.Top, bar.Right, bar.Bottom);
        }

        [StructLayout(LayoutKind.Sequential)] struct AppBar { public int Size; public IntPtr Window; public uint Message, Edge; public int Left, Top, Right, Bottom; public IntPtr Param; }
        [DllImport("shell32.dll")] static extern IntPtr SHAppBarMessage(uint message, ref AppBar data);
        [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr window, IntPtr after, int x, int y, int width, int height, uint flags);
    }

    // A question in the windows' look (Show-Message in lib\Ui.ps1): the first paragraph is its heading.
    public static class Question
    {
        static Window open;

        // True: yes. A warning: Enter and Esc say no.
        [MethodImpl(MethodImplOptions.NoInlining)]
        public static bool Ask(string text, string yes)
        {
            if (open != null) { Theme.ToFront(open); return false; }   // the icon can be clicked while it waits
            bool said = false;
            Window w = open = Make(text, yes, null, delegate { said = true; });
            try { w.ShowDialog(); } finally { open = null; }
            return said;
        }

        // The window, for the tests too. agreed: when yes is pressed.
        public static Window Make(string text, string yes, bool? dark, Action agreed)
        {
            Window w = Theme.NewWindow(App.Name, dark);
            Rect area = SystemParameters.WorkArea;
            w.Width = Math.Min(456, area.Width); w.MaxHeight = area.Height; w.SizeToContent = SizeToContent.Height;
            w.ResizeMode = ResizeMode.NoResize; w.Topmost = true;
            w.WindowStartupLocation = WindowStartupLocation.CenterScreen;   // the screen with the pointer

            string[] parts = Regex.Split(text, @"\r?\n\r?\n");
            string head = parts[0], rest = text.Substring(head.Length).TrimStart('\r', '\n');
            bool heading = rest.Length > 0 && head.Length <= 90 && head.IndexOf('\n') < 0;

            TextBlock mark = Theme.Text("\uE7BA", "Icon");
            mark.FontSize = 20; mark.VerticalAlignment = VerticalAlignment.Top; mark.Margin = new Thickness(0, heading ? 2 : 1, 14, 0);
            Theme.Set(mark, TextBlock.ForegroundProperty, "Warning");
            DockPanel.SetDock(mark, Dock.Left);
            var body = new DockPanel { Margin = new Thickness(24, 20, 24, 24), Children = { mark } };
            if (heading)
            {
                var title = new TextBlock { Text = head, FontSize = 20, FontWeight = FontWeights.SemiBold, LineHeight = 26, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, -3, 0, 10) };
                DockPanel.SetDock(title, Dock.Top);
                body.Children.Add(title);
            }
            var scroll = new ScrollViewer
            {
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto, MaxHeight = 420, Focusable = false,
                Content = new TextBlock { Text = heading ? rest : text, TextWrapping = TextWrapping.Wrap, LineHeight = 20 }
            };
            body.Children.Add(scroll);
            var card = new Border { Child = body };
            Theme.Set(card, Border.BackgroundProperty, "Card");

            var ok = new Button { Content = yes, MinWidth = 88 };
            var no = new Button { Content = "No", MinWidth = 88, Margin = new Thickness(8, 0, 0, 0), IsCancel = true, IsDefault = true };
            ok.Click += delegate { agreed(); w.Close(); };
            no.Click += delegate { w.Close(); };
            var bar = new Border { Style = Theme.Style("BarBorder"), Child = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(24, 16, 24, 16), Children = { ok, no } } };
            Grid.SetRow(bar, 1);
            w.Content = new Grid { RowDefinitions = { new RowDefinition(), new RowDefinition { Height = GridLength.Auto } }, Children = { card, bar } };

            FocusManager.SetFocusedElement(w, no);
            // A screen reader starts at the button: that says the question too.
            AutomationProperties.SetHelpText(no, text);
            try { SetDialog(w); } catch (MissingMethodException) { }   // not there on an older Windows 10
            w.PreviewKeyDown += delegate(object sender, KeyEventArgs e)
            {
                if (e.Key == Key.C && Keyboard.Modifiers == ModifierKeys.Control) { Clipboard.SetText(text); e.Handled = true; return; }   // as in Windows' own message boxes
                if (scroll.ScrollableHeight <= 0) return;
                if (e.Key == Key.PageDown) scroll.PageDown();
                else if (e.Key == Key.PageUp) scroll.PageUp();
                else if (e.Key == Key.Down) scroll.LineDown();
                else if (e.Key == Key.Up) scroll.LineUp();
                else return;
                e.Handled = true;
            };
            w.ContentRendered += delegate { Theme.ToFront(w); };
            return w;
        }

        [MethodImpl(MethodImplOptions.NoInlining)]
        static void SetDialog(Window w) { AutomationProperties.SetIsDialog(w, true); }
    }
}
