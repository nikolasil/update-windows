// The pieces every window is made of (WPF): texts, buttons, cards and boxes in the look of lib\Styles.xaml, handlers whose
// errors are never lost, and showing a window. Pages are in Page.cs, a table in ListPage.cs, messages in Message.cs.
//
//   Ui.On(button, "Unused apps", async delegate { ... });     // the only way to hook up a click
//   Card c = Ui.Card(new CardOptions { Icon = '\uE713', Title = "Settings", Help = "What it is", Chevron = true });
//   panel.Children.Add(c.Root); Ui.On(c.Button, ...);

using System;
using System.Collections;
using System.Collections.Generic;
using System.Globalization;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Automation.Peers;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Shapes;
using System.Windows.Threading;

namespace UpdateWindowsApp
{
    // What a card shows. Below: a control under the help, as wide as the card; Control: one at the right.
    public class CardOptions
    {
        public char Icon;
        public string Title = "", Help = "", Fact = "", ButtonText;
        public bool Chevron, Accent, Switch, Shield;   // Shield: it needs an administrator
        public FrameworkElement Control, Below;
    }
    // Button: what to click (the whole card with a Chevron), or null.
    public class Card
    {
        public FrameworkElement Root;
        public TextBlock Title, Help, Fact;
        public ButtonBase Button;
        public ToggleButton Switch { get { return Button as ToggleButton; } }
    }
    // An entry of a RowCard. Static: not a button.
    public class CardRow { public char Icon; public string Tone, Title = "", Help = ""; public object Tag; public bool Static; }
    public class RowCard { public Border Root; public readonly List<Button> Buttons = new List<Button>(); }
    public class DayPicker
    {
        public StackPanel Root;
        public readonly Dictionary<string, ToggleButton> Buttons = new Dictionary<string, ToggleButton>();   // by the English name
        // Monday first.
        public List<string> Selected { get { var all = new List<string>(); foreach (string d in Ui.DayNames) if (Buttons[d].IsChecked == true) all.Add(d); return all; } }
    }

    // A box for a whole number, with buttons for one less and one more, and its unit after it.
    public class NumberBox
    {
        public readonly StackPanel Root = new StackPanel { Orientation = Orientation.Horizontal };
        public readonly TextBox Box = new TextBox { Width = 72 };
        readonly int min, max;

        public NumberBox(int value, int min, int max, string unit, string name)
        {
            this.min = min; this.max = max;
            Box.Text = value.ToString(CultureInfo.InvariantCulture);
            if (!string.IsNullOrEmpty(name)) AutomationProperties.SetName(Box, name);
            Root.Children.Add(Box);
            Step(-1, '\uE738', "One less"); Step(1, '\uE710', "One more");
            // Up and down on the keyboard, as in any number box.
            Box.PreviewKeyDown += delegate(object sender, KeyEventArgs e) { if (e.Key == Key.Up || e.Key == Key.Down) { Add(e.Key == Key.Up ? 1 : -1); e.Handled = true; } };
            if (string.IsNullOrEmpty(unit)) return;
            TextBlock u = Ui.Text(unit, null, "Text2");
            u.VerticalAlignment = VerticalAlignment.Center; u.Margin = new Thickness(10, 0, 0, 0);
            Root.Children.Add(u);
        }

        // Null: what's in the box isn't a whole number.
        public int? Value { get { int n; return int.TryParse(Box.Text.Trim(), NumberStyles.Integer, CultureInfo.InvariantCulture, out n) ? n : (int?)null; } }

        void Step(int by, char icon, string name)
        {
            Button b = Ui.Button(icon.ToString(), "IconButton");
            Theme.Set(b, Control.BackgroundProperty, "Control"); Theme.Set(b, Control.BorderBrushProperty, "ControlStroke");
            b.Margin = new Thickness(4, 0, 0, 0); b.ToolTip = name;
            AutomationProperties.SetName(b, name);
            b.Click += delegate { Add(by); };
            Root.Children.Add(b);
        }

        public void Add(int by)
        {
            long n;
            if (!long.TryParse(Box.Text.Trim(), NumberStyles.Integer, CultureInfo.InvariantCulture, out n)) n = min;
            Box.Text = Math.Max(min, Math.Min(max, Math.Max(int.MinValue, Math.Min(int.MaxValue, n)) + by)).ToString(CultureInfo.InvariantCulture);
        }
    }

    public static class Ui
    {
        // ----- From XAML -----

        static readonly Regex First = new Regex(@"^\s*<([\w.]+)");

        // One element from XAML (never paste data into it). Styles are {StaticResource Title}, colours {DynamicResource Text}: both
        // are looked up once it's in a window. Find gives what has an x:Name in it.
        public static object Load(string xaml)
        {
            if (xaml.IndexOf("winfx/2006/xaml/presentation", StringComparison.Ordinal) < 0)
                xaml = First.Replace(xaml, "<$1 xmlns=\"http://schemas.microsoft.com/winfx/2006/xaml/presentation\" xmlns:x=\"http://schemas.microsoft.com/winfx/2006/xaml\"", 1);
            return XamlReader.Parse(xaml.Replace("{StaticResource ", "{DynamicResource "));
        }
        public static T Find<T>(FrameworkElement root, string name) where T : class { return (T)root.FindName(name); }

        // A new copy of one of the DataTemplates in lib\Styles.xaml.
        public static FrameworkElement Part(string name) { return (FrameworkElement)((DataTemplate)Theme.Styles[name]).LoadContent(); }

        // ----- Texts -----

        // style: Title Lead Heading Caption Icon Mono, or null. color: a name of lib\Colors.csv.
        public static TextBlock Text(string text, string style = null, string color = null)
        {
            var t = new TextBlock { Text = text ?? "" };
            // ("" too: that's what null becomes when PowerShell passes it.)
            if (!string.IsNullOrEmpty(style)) t.Style = Theme.Style(style);
            if (!string.IsNullOrEmpty(color)) Theme.Set(t, TextBlock.ForegroundProperty, color);
            if (style == "Title" || style == "Heading") Level(t, style == "Title" ? 1 : 2);
            return t;
        }
        public static TextBlock Heading(string text) { return Text(text, "Heading"); }
        // A character of the icon font.
        public static TextBlock Icon(char icon, double size = 16, string color = null) { TextBlock t = Text(icon.ToString(), "Icon", color); t.FontSize = size; return t; }

        // Screen readers jump from heading to heading (.NET 4.8; not there on an older Windows 10).
        public static void Level(TextBlock t, int level) { try { SetLevel(t, level); } catch (MissingMemberException) { } catch (TypeLoadException) { } }
        [MethodImpl(MethodImplOptions.NoInlining)]
        static void SetLevel(TextBlock t, int level) { AutomationProperties.SetHeadingLevel(t, level == 1 ? AutomationHeadingLevel.Level1 : AutomationHeadingLevel.Level2); }

        // A text that a screen reader says when it changes.
        public static void Live(TextBlock text, string words)
        {
            words = words ?? "";
            if (text.Text == words) return;
            text.Text = words;
            AutomationProperties.SetLiveSetting(text, AutomationLiveSetting.Polite);
            try { Changed(text); } catch (MissingMemberException) { }
        }
        [MethodImpl(MethodImplOptions.NoInlining)]
        static void Changed(TextBlock text)
        {
            AutomationPeer peer = UIElementAutomationPeer.FromElement(text);
            if (peer != null) peer.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
        }

        // "1 app", "2 apps"; many when it isn't just an s more (Format-Count).
        public static string Count(int n, string one, string many = null) { return n.ToString(CultureInfo.InvariantCulture) + " " + (n == 1 ? one : string.IsNullOrEmpty(many) ? one + "s" : many); }

        // "1.5 GB" or "340 MB" (Format-Size).
        public static string Size(double bytes) { return bytes >= 1L << 30 ? (bytes / (1L << 30)).ToString("N1") + " GB" : (bytes / (1L << 20)).ToString("N0") + " MB"; }

        // ----- Buttons and boxes -----

        // style: AccentButton LinkButton IconButton BackButton, or null for the standard one.
        public static Button Button(string text, string style = null, char icon = '\0')
        {
            var b = new Button { Content = text };
            if (!string.IsNullOrEmpty(style)) b.Style = Theme.Style(style);
            if (icon == '\0') return b;
            TextBlock mark = Icon(icon);
            mark.Margin = new Thickness(0, 0, 8, 0);
            b.Content = new StackPanel { Orientation = Orientation.Horizontal, Children = { mark, Text(text) } };
            AutomationProperties.SetName(b, text);
            return b;
        }

        // The mark of what needs an administrator: Windows asks first. (As administrator already: nothing.)
        public const char ShieldIcon = '\uEA18';
        public static void Shield(ContentControl button)
        {
            var text = button.Content as string;
            if (App.IsAdmin() || string.IsNullOrEmpty(text)) return;
            TextBlock mark = Icon(ShieldIcon, 14);
            mark.Margin = new Thickness(0, 0, 8, 0);
            button.Content = new StackPanel { Orientation = Orientation.Horizontal, Children = { mark, Text(text) } };
            AutomationProperties.SetName(button, text);
            AutomationProperties.SetHelpText(button, ShieldHelp);
            if (button.ToolTip == null) Tip(button, ShieldHelp);
        }
        public const string ShieldHelp = "Windows asks for permission first";

        // What a button does, or why it's off: a tooltip that's there when the button is off, too.
        public static void Tip(FrameworkElement button, string text)
        {
            button.ToolTip = string.IsNullOrEmpty(text) ? null : text;
            ToolTipService.SetShowOnDisabled(button, true);
            AutomationProperties.SetHelpText(button, text ?? "");
        }

        public static CheckBox CheckBox(string text, bool on) { return new CheckBox { Content = text, IsChecked = on }; }

        // name: for screen readers.
        public static ComboBox Combo(IEnumerable items, object selected = null, string name = null)
        {
            var c = new ComboBox();
            if (items != null) foreach (object i in items) c.Items.Add(i);
            if (selected != null) c.SelectedItem = selected;
            if (!string.IsNullOrEmpty(name)) AutomationProperties.SetName(c, name);
            return c;
        }

        // A box to type in. hint: the grey text while it's empty.
        public static TextBox Box(string text = "", string hint = null, string name = null)
        {
            var b = new TextBox { Text = text ?? "", Tag = hint };
            if (!string.IsNullOrEmpty(name)) AutomationProperties.SetName(b, name);
            return b;
        }

        public static NumberBox Number(int value, int min = 0, int max = int.MaxValue, string unit = null, string name = null) { return new NumberBox(value, min, max, unit, name); }

        public static readonly string[] DayNames = { "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday" };
        // Seven buttons, a day each. selected: English day names, as the settings have them.
        public static DayPicker Days(IEnumerable<string> selected)
        {
            var on = new HashSet<string>(selected ?? new string[0], StringComparer.OrdinalIgnoreCase);
            var days = new DayPicker { Root = new StackPanel { Orientation = Orientation.Horizontal } };
            foreach (string day in DayNames)
            {
                var b = new ToggleButton { Style = Theme.Style("DayButton"), Content = day.Substring(0, 3), Tag = day, IsChecked = on.Contains(day), Margin = new Thickness(days.Buttons.Count > 0 ? 4 : 0, 0, 0, 0) };
                AutomationProperties.SetName(b, day);
                days.Buttons[day] = b;
                days.Root.Children.Add(b);
            }
            return days;
        }

        // A bar value of of full. tone: the colour's name.
        public static ProgressBar Meter(double value, double of, string tone = "Accent", double height = 4)
        {
            var m = new ProgressBar { Maximum = Math.Max(0.0001, of), Value = value, Height = height };
            Theme.Set(m, Control.ForegroundProperty, tone);
            return m;
        }

        // A ring that turns while something goes on. (Only while it can be seen: an animation goes on, and costs, without a window too.)
        public static Viewbox Spinner(double size = 16)
        {
            var turn = new RotateTransform();
            var ring = new Ellipse { StrokeThickness = 1.6, Margin = new Thickness(0.8) };
            Theme.Set(ring, Shape.StrokeProperty, "Track");
            var arc = new Path { StrokeThickness = 1.6, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round, Data = Geometry.Parse("M 8,1.6 A 6.4,6.4 0 0 1 14.4,8") };
            Theme.Set(arc, Shape.StrokeProperty, "Accent");
            var box = new Viewbox { Width = size, Height = size, VerticalAlignment = VerticalAlignment.Center, Child = new Grid { Width = 16, Height = 16, RenderTransformOrigin = new Point(0.5, 0.5), RenderTransform = turn, Children = { ring, arc } } };
            AutomationProperties.SetName(box, "Working");
            box.IsVisibleChanged += delegate { turn.BeginAnimation(RotateTransform.AngleProperty, box.IsVisible ? new DoubleAnimation(0, 360, TimeSpan.FromSeconds(1)) { RepeatBehavior = RepeatBehavior.Forever } : null); };
            return box;
        }

        // A spinner with a line under it, for the middle of a window.
        public static StackPanel Waiting(string text)
        {
            TextBlock line = Text(text);
            line.HorizontalAlignment = HorizontalAlignment.Center; line.Margin = new Thickness(0, 18, 0, 0);
            return new StackPanel { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Children = { Spinner(48), line } };
        }

        // ----- Cards -----

        class Body
        {
            public readonly Grid Grid = (Grid)Part("CardBody");
            public readonly TextBlock Title, Help, Fact;

            // An icon, a title over a line of help, and what's at the right.
            public Body(char icon, string tone, string title, string help, double iconSize, Thickness padding, double minHeight)
            {
                Grid.Margin = padding; Grid.MinHeight = minHeight - 20;
                var mark = (TextBlock)Grid.Children[0];
                var texts = (StackPanel)Grid.Children[1];
                Title = (TextBlock)texts.Children[0]; Help = (TextBlock)texts.Children[1]; Fact = (TextBlock)Grid.Children[2];
                Title.Text = title ?? ""; Help.Text = help ?? "";
                if (icon == '\0') { Grid.Children.Remove(mark); return; }
                mark.Text = icon.ToString(); mark.FontSize = iconSize;
                if (!string.IsNullOrEmpty(tone)) Theme.Set(mark, TextBlock.ForegroundProperty, tone);
            }

            public void End(FrameworkElement control)
            {
                control.VerticalAlignment = VerticalAlignment.Center; control.Margin = new Thickness(16, 0, 0, 0);
                Grid.SetColumn(control, 3);
                Grid.Children.Add(control);
            }
        }

        // The shield before an arrow or a switch.
        static FrameworkElement Marked(CardOptions o, FrameworkElement end)
        {
            if (!o.Shield || App.IsAdmin()) return end;
            TextBlock mark = Icon(ShieldIcon, 14, "Text2");
            mark.ToolTip = ShieldHelp; mark.VerticalAlignment = VerticalAlignment.Center; mark.Margin = new Thickness(0, 0, 12, 0);
            end.VerticalAlignment = VerticalAlignment.Center;
            return new StackPanel { Orientation = Orientation.Horizontal, Children = { mark, end } };
        }

        public static Card Card(CardOptions o)
        {
            var body = new Body(o.Icon, null, o.Title, o.Help, 20, new Thickness(16, 10, 16, 10), 62);
            body.Fact.Text = o.Fact ?? "";
            var card = new Card { Title = body.Title, Help = body.Help, Fact = body.Fact };
            FrameworkElement end = o.Control;
            if (o.Chevron)
            {
                body.End(Marked(o, Icon('\uE76C', 12, "Text2")));
                end = card.Button = new Button { Style = Theme.Style("CardButton"), Content = body.Grid };
                card.Root = end;
            }
            else
            {
                if (!string.IsNullOrEmpty(o.ButtonText)) end = Button(o.ButtonText, o.Accent ? "AccentButton" : null);
                else if (o.Switch) end = new ToggleButton { Style = Theme.Style("Switch") };
                if (o.Shield && !string.IsNullOrEmpty(o.ButtonText)) Shield((ContentControl)end);
                if (end != null) body.End(o.Switch ? Marked(o, end) : end);
                card.Button = end as ButtonBase;
                var root = new Border { Style = Theme.Style("CardBorder"), Child = body.Grid };
                if (o.Below != null)
                {
                    root.Child = null;
                    o.Below.Margin = new Thickness(16, 0, 16, 14);
                    root.Child = new StackPanel { Children = { body.Grid, o.Below } };
                }
                card.Root = root;
            }
            card.Root.Margin = new Thickness(0, 0, 0, 4);
            if (end == null) return card;
            // For screen readers: a switch or a button says what card it's on.
            bool named = !string.IsNullOrEmpty(o.ButtonText);
            AutomationProperties.SetName(end, !named ? o.Title ?? "" : !string.IsNullOrEmpty(o.Title) && !o.ButtonText.TrimEnd('.').Equals(o.Title, StringComparison.OrdinalIgnoreCase) ? o.ButtonText + ": " + o.Title : o.ButtonText);
            AutomationProperties.SetHelpText(end, (named ? o.Title + ". " + o.Help : o.Help ?? "") + (o.Shield && !App.IsAdmin() ? " " + ShieldHelp + "." : ""));
            return card;
        }

        // One card with a row to click per entry.
        public static RowCard RowCard(IEnumerable<CardRow> rows)
        {
            var all = new StackPanel();
            var card = new RowCard { Root = new Border { Style = Theme.Style("CardBorder"), Child = all } };
            foreach (CardRow r in rows)
            {
                if (all.Children.Count > 0)
                {
                    var line = new Border { Height = 1 };
                    Theme.Set(line, Border.BackgroundProperty, "Divider");
                    all.Children.Add(line);
                }
                var body = new Body(r.Icon, r.Tone, r.Title, r.Help, 16, new Thickness(16, 6, 16, 6), 56);
                if (r.Static) { all.Children.Add(body.Grid); continue; }
                body.End(Icon('\uE76C', 12, "Text2"));
                var b = new Button { Style = Theme.Style("RowButton"), Content = body.Grid, Tag = r.Tag };
                AutomationProperties.SetName(b, (r.Tone == "Warning" ? "Warning: " : r.Tone == "Bad" ? "Problem: " : "") + r.Title);
                AutomationProperties.SetHelpText(b, r.Help ?? "");
                all.Children.Add(b);
                card.Buttons.Add(b);
            }
            return card;
        }

        // ----- Handlers -----

        // Does what on a click. An error is written to window-errors.log (where: which window) and said in a message; an
        // OperationCanceledException (its page was closed: Page.Busy) ends it silently. While it goes on, another click does nothing.
        // (Give it a lambda or a delegate: for the name of a method that returns a Task, C# 5 can't tell which of the two is meant.)
        public static void On(ButtonBase button, string where, Func<Task> what)
        {
            bool going = false;
            button.Click += async delegate
            {
                if (going)
                {
                    var t = button as ToggleButton;   // its own click has switched it already
                    if (t != null && !(t is RadioButton)) t.IsChecked = t.IsChecked != true;
                    return;
                }
                going = true;
                try { await Run(where, what, button); } finally { going = false; }
            };
        }
        public static void On(ButtonBase button, string where, Action what) { On(button, where, Later(what)); }

        static readonly Task Nothing = Task.FromResult(0);
        static Func<Task> Later(Action what) { return delegate { what(); return Nothing; }; }

        // The same for what isn't a click. from: something in the window the message goes over; null writes the error down only.
        // The task it gives never fails.
        public static async Task Run(string where, Func<Task> what, DependencyObject from = null, string words = null)
        {
            Theme.Prepare();
            string wrong = null;
            try { Task t = what(); if (t != null) await t; }
            catch (OperationCanceledException) { }
            catch (Exception e) { App.WriteError(where, e); wrong = e.Message; }
            if (wrong == null || from == null || (open.Count == 0 && Message.Answer == null)) return;   // no window any more: it's in the log
            try { await Message.Show(Window.GetWindow(from), words != null ? string.Format(words, wrong) : "That didn't finish: " + wrong + "\n\nSome of it may already be done, so look before you try again.", App.Name, "OK", "Error"); }
            catch (Exception e) { App.WriteError(where, e); }
        }

        // For what happens at once in any other event (TextChanged, SelectionChanged, ...): an error is written down.
        public static void Try(string where, Action what)
        {
            try { what(); }
            catch (OperationCanceledException) { }
            catch (Exception e) { App.WriteError(where, e); }
        }

        // ----- Showing a window -----

        static readonly List<Window> open = new List<Window>();
        // The windows open now, the newest last.
        public static List<Window> Open { get { return new List<Window>(open); } }

        // For the tests and for pictures: windows open off the screen, and don't come to the front.
        public static bool OffScreen;

        // Shows a window; the task ends when it's closed. owner: the window it belongs to, which waits meanwhile (null: the one
        // shown last, or else it's in the middle of the screen, with a button of its own on the taskbar).
        public static Task Show(Window w, Window owner = null)
        {
            var closed = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            if (owner == null || !owner.IsVisible) owner = open.FindLast(delegate(Window o) { return o.IsVisible; });
            // One at a time: over what is open over it already.
            for (Window over = owner; over != null; over = open.Find(delegate(Window o) { return o.Owner == over && o.IsVisible; })) owner = over;
            if (owner != null) w.Owner = owner; else TaskbarName();
            w.ShowInTaskbar = owner == null;
            if (OffScreen) { w.WindowStartupLocation = WindowStartupLocation.Manual; w.Left = -4000; w.Top = 0; w.ShowActivated = w.ShowInTaskbar = false; }
            else if (owner == null && !double.IsNaN(w.Left)) w.WindowStartupLocation = WindowStartupLocation.Manual;   // it has its place
            else w.WindowStartupLocation = owner != null ? WindowStartupLocation.CenterOwner : WindowStartupLocation.CenterScreen;

            IntPtr waits = owner == null ? IntPtr.Zero : new WindowInteropHelper(owner).Handle;
            if (waits != IntPtr.Zero) EnableWindow(waits, false);
            open.Add(w);
            // Last of its handlers, once it really goes. Before it's gone, or Windows would bring another program to the front.
            w.Closing += delegate(object sender, System.ComponentModel.CancelEventArgs e) { if (!e.Cancel && waits != IntPtr.Zero) EnableWindow(waits, true); };
            w.Closed += delegate
            {
                if (waits != IntPtr.Zero) EnableWindow(waits, true);
                open.Remove(w);
                closed.TrySetResult(true);
            };
            // Windows hides the first window of a program that was started hidden.
            w.Loaded += delegate { w.Dispatcher.BeginInvoke(DispatcherPriority.Background, new Action(delegate { Unhide(w); })); };
            try { w.Show(); }
            catch { if (waits != IntPtr.Zero) EnableWindow(waits, true); open.Remove(w); throw; }
            return closed.Task;
        }

        static void Unhide(Window w)
        {
            IntPtr handle = new WindowInteropHelper(w).Handle;
            if (handle == IntPtr.Zero || !w.IsVisible || IsWindowVisible(handle)) return;
            ShowWindow(handle, 1);   // SW_SHOWNORMAL
            if (!OffScreen) Theme.ToFront(w);
        }

        // Whether a message, a small window or a file dialog is open over the window, which waits for the answer. It comes to the front.
        public static bool Asking(Window w)
        {
            if (!w.IsVisible || IsWindowEnabled(new WindowInteropHelper(w).Handle)) return false;
            Window last = open.FindLast(delegate(Window o) { return o.IsVisible; });
            if (last != null && last != w && !OffScreen) last.Activate();
            return true;
        }

        // The taskbar shows this app's windows as one button. The same name is in launcher\Launcher.cs and installer\setup.iss.
        public const string Taskbar = "nikolasil.UpdateWindows";
        static bool named;
        static void TaskbarName()
        {
            if (named) return;
            named = true;
            SetCurrentProcessExplicitAppUserModelID(Taskbar);
            // Windows' own menus (the title bar's) dark too: only in apps that ask for it, which has no documented way.
            try { SetPreferredAppMode(1); } catch (EntryPointNotFoundException) { }
        }

        [DllImport("user32.dll")] static extern bool EnableWindow(IntPtr window, bool enable);
        [DllImport("user32.dll")] static extern bool IsWindowEnabled(IntPtr window);
        [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr window);
        [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr window, int how);
        [DllImport("shell32.dll")] static extern int SetCurrentProcessExplicitAppUserModelID([MarshalAs(UnmanagedType.LPWStr)] string id);
        [DllImport("uxtheme.dll", EntryPoint = "#135")] static extern int SetPreferredAppMode(int mode);
    }
}
