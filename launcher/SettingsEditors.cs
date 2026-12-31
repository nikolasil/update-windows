// The settings page's settings: the value each has there, and the card it's changed on.
//
// A setting's card is made when it's first shown; from then on its value is what its control holds. Get and Set work either way.

using System;
using System.Collections;
using System.Collections.Generic;
using System.Globalization;
using System.Management.Automation;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;

namespace UpdateWindowsApp
{
    public class SettingEditor
    {
        public string Name = "", Section, Kind, Title, Label, Unit, Help, FileHelp;   // Name: "" for "Clean up now", which has no value
        public char Icon;
        public int Min, Max;
        public string[] Choices, ChoiceTexts;
        public Border Slot;             // its place on the page
        public Card Card;               // null: not made yet
        public Button Reset, Add;       // back to the default; one more limit
        public ToggleButton Switch;     // of the quiet hours
        public FrameworkElement Control;   // what holds the value: a switch, a box, a list, or a panel of them
        public TextBox Until;
        public bool Changed, Unsaved, Hit = true;   // another value than the default, or than what's saved; found by the search
        public object Base, Saved;
        public string BaseText, SavedText;
        object value;
        string words;
        internal string[] Steps;        // the names of the steps, for the settings that have some; null: not read yet
        Func<object> read;
        Action<object> write;

        // The values are bool, int, string, string[] and Hashtable, as PowerShell's functions take them.
        public object Get() { return read == null ? value : Normal(read()); }
        public void Set(object to) { value = Normal(to); if (write != null) write(value); }

        internal void Start(object standard, object current)
        {
            Base = Normal(standard); BaseText = Text(Base);
            value = Normal(current);
            Save(value);
            Changed = SavedText != BaseText;
        }
        public void Save(object to) { Saved = Normal(to); SavedText = Text(Saved); }

        public bool NeedsSteps { get { return Name == "DisabledSteps" || Name == "StepTimeouts"; } }

        // The names of the steps are known now: they're the ones to pick from, and the order of the ones switched off.
        internal void Know(string[] steps)
        {
            object now = Get();
            Steps = steps;
            if (Name == "DisabledSteps") { Base = Normal(Base); BaseText = Text(Base); Save(Saved); Set(now); }
            else if (Control != null) foreach (UIElement row in ((StackPanel)Control).Children) ((StepLimit)((FrameworkElement)row).Tag).Fill(steps);
        }

        // ----- Values -----

        // A value the way its control gives it back: days from Monday on, times as HH:mm, lists without empty lines. What isn't a
        // number or a time stays the text it is, so that the check (Get-SettingsPageProblems) says so.
        public object Normal(object v)
        {
            v = Bare(v);
            switch (Kind)
            {
                case "bool": return LanguagePrimitives.IsTrue(v);
                case "int": return Number(v);
                case "choice": return Array.Find(Choices, delegate(string c) { return Same(c, Word(v)); }) ?? Word(v);
                case "days":
                    List<string> days = Words(v);
                    return Array.FindAll(Ui.DayNames, delegate(string d) { return Has(days, d); });
                case "time":
                    Match m = Regex.Match(Word(v).Trim(), @"^([0-9]{1,2}):([0-9]{2})$");
                    return m.Success ? int.Parse(m.Groups[1].Value, CultureInfo.InvariantCulture).ToString("00", CultureInfo.InvariantCulture) + ":" + m.Groups[2].Value : Word(v).Trim();
                case "list":
                    List<string> list = Words(v);
                    if (Name != "DisabledSteps" || Steps == null) return list.ToArray();
                    // In the order they run, and then names that aren't a step's whole name (a part of one, or a step since
                    // removed), so that saving doesn't drop them.
                    var all = new List<string>(Array.FindAll(Steps, delegate(string s) { return Has(list, s); }));
                    foreach (string s in list) if (!Has(Steps, s)) all.Add(s);
                    return all.ToArray();
                case "map":
                    var map = new Hashtable(StringComparer.CurrentCultureIgnoreCase);   // as PowerShell's @{ }
                    if (v is IDictionary) foreach (DictionaryEntry e in (IDictionary)v) map[Word(e.Key).Trim()] = Number(e.Value);
                    return map;
                default: return Word(v).Trim();
            }
        }

        static object Bare(object v) { var o = v as PSObject; return o == null ? v : o.BaseObject; }
        static string Word(object v) { return Engine.Text(Bare(v)); }
        static bool Same(string a, string b) { return a.Equals(b, StringComparison.InvariantCultureIgnoreCase); }
        static bool Has(IEnumerable<string> list, string word) { foreach (string s in list) if (Same(s, word)) return true; return false; }

        static List<string> Words(object v)
        {
            var words = new List<string>();
            foreach (PSObject o in Engine.List(v)) { string s = Word(o).Trim(); if (s != "") words.Add(s); }
            return words;
        }

        static object Number(object v)
        {
            v = Bare(v);
            int n;
            return v is int ? v : int.TryParse(Word(v).Trim(), NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out n) ? (object)n : Word(v).Trim();
        }

        // A value as one text, to see whether two are the same (capitals count: an address may have some).
        public static string Text(object v)
        {
            var map = v as Hashtable;
            var list = v as string[];
            if (map == null && list == null) return v.GetType().Name + " " + Word(v);
            var s = new StringBuilder();
            if (list != null) foreach (string word in list) s.Append(word).Append('\n');
            else foreach (string key in Sorted(map)) s.Append(key).Append('=').Append(Text(map[key])).Append('\n');
            return s.ToString();
        }
        static List<string> Sorted(Hashtable map)
        {
            var keys = new List<string>();
            foreach (string k in map.Keys) keys.Add(k);
            keys.Sort(StringComparer.CurrentCultureIgnoreCase);
            return keys;
        }

        // The default in words, for the link's tooltip.
        public string BaseWords
        {
            get
            {
                switch (Kind)
                {
                    case "bool": return (bool)Base ? "On" : "Off";
                    case "choice": return ChoiceText;
                    case "days": case "list": return ((string[])Base).Length > 0 ? string.Join(", ", (string[])Base) : "none";
                    case "map":
                        var map = (Hashtable)Base;
                        return map.Count == 0 ? "none" : string.Join(", ", Sorted(map).ConvertAll(delegate(string k) { return k + " " + Word(map[k]); }));
                    default: return Word(Base) != "" ? Word(Base) : "none";
                }
            }
        }
        string ChoiceText { get { int i = Array.IndexOf(Choices, Base); return i < 0 ? Word(Base) : ChoiceTexts[i]; } }

        // "Reset to 120", or just "Reset" (the tooltip says the value) when that would be long.
        string ResetWords
        {
            get
            {
                string to = Kind == "bool" ? BaseWords.ToLowerInvariant() : Kind == "choice" || Kind == "int" || Kind == "time" || (Kind == "days" && ((string[])Base).Length == 1) ? BaseWords : "";
                return to != "" && to.Length <= 12 ? "Reset to " + to : "Reset";
            }
        }

        // Whether each of these words is in its name or its help.
        internal bool Matches(string[] wanted)
        {
            if (words == null) words = string.Join(" ", Name, Label, Title, Help, FileHelp, ChoiceTexts == null ? "" : string.Join(" ", ChoiceTexts));
            return Array.TrueForAll(wanted, delegate(string w) { return words.IndexOf(w, StringComparison.OrdinalIgnoreCase) >= 0; });
        }

        internal void Mark() { if (Reset != null) Reset.Visibility = Changed ? Visibility.Visible : Visibility.Collapsed; }

        // ----- Its card -----

        internal void MakeCard(int columns)
        {
            FrameworkElement right = null, below = null;
            switch (Kind)
            {
                case "bool": right = MakeSwitch(); break;
                case "int": right = MakeNumber(); break;
                case "choice": right = MakeChoice(); break;
                case "days": right = MakeDays(); break;
                case "time": right = MakeTime(); break;
                case "map": below = MakeLimits(); break;
                case "list": below = Name == "DisabledSteps" ? MakeSteps(columns) : MakeLines(); break;
                default: if (Name == "QuietHours") right = MakeQuietHours(); else below = MakeText(); break;
            }
            if (AutomationProperties.GetName(Control) == "") AutomationProperties.SetName(Control, Title);
            AutomationProperties.SetHelpText(Control, Help);

            // At the right: back to settings.psd1's value (there when it's another one), and the control.
            string back = ResetWords;
            Reset = Ui.Button(back, "LinkButton");
            Reset.Visibility = Visibility.Collapsed;
            Reset.ToolTip = "Back to the default: " + BaseWords;
            AutomationProperties.SetName(Reset, Title + ": " + back);
            var end = new StackPanel { Orientation = Orientation.Horizontal, Children = { Reset } };
            if (right != null) { right.VerticalAlignment = VerticalAlignment.Center; Reset.Margin = new Thickness(0, 0, 16, 0); end.Children.Add(right); }
            // ("0 = never" stays on one line.)
            Card = Ui.Card(new CardOptions { Icon = Icon, Title = Title, Help = Regex.Replace(Help, @"\b([01]) = ", "$1\u00A0=\u00A0"), Control = end, Below = below });
            AutomationProperties.SetName(end, "");
            Card.Root.ToolTip = Name + " in settings.psd1";
            ToolTipService.SetInitialShowDelay(Card.Root, 800);
            write(value);
            Slot.Child = Card.Root;
            Mark();
        }

        ToggleButton MakeSwitch()
        {
            var t = new ToggleButton { Style = Theme.Style("Switch") };
            Control = t;
            read = delegate { return t.IsChecked == true; };
            write = delegate(object v) { t.IsChecked = (bool)v; };
            return t;
        }

        FrameworkElement MakeNumber()
        {
            NumberBox n = Ui.Number(Min, Min, Max, Unit, Title);
            Control = n.Box;
            read = delegate { return n.Box.Text; };
            write = delegate(object v) { n.Box.Text = Word(v); };
            return n.Root;
        }

        ComboBox MakeChoice()
        {
            ComboBox c = Ui.Combo(ChoiceTexts);
            Control = c;
            read = delegate { return c.SelectedIndex < 0 ? "" : Choices[c.SelectedIndex]; };
            write = delegate(object v) { c.SelectedIndex = Array.IndexOf(Choices, v); };
            return c;
        }

        FrameworkElement MakeDays()
        {
            DayPicker d = Ui.Days(null);
            Control = d.Root;
            read = delegate { return d.Selected; };
            write = delegate(object v) { foreach (string day in Ui.DayNames) d.Buttons[day].IsChecked = Has((string[])v, day); };
            return d.Root;
        }

        FrameworkElement MakeTime()
        {
            var t = new TimeBox(Title);
            Control = t.Box;
            read = delegate { return t.Box.Text; };
            write = delegate(object v) { t.Box.Text = Word(v); };
            return t.Root;
        }

        FrameworkElement MakeText()
        {
            TextBox b = Ui.Box("", Name == "PushNotifyUrl" ? "https://" : null);
            Control = b;
            read = delegate { return b.Text; };
            write = delegate(object v) { b.Text = Word(v); };
            return b;
        }

        FrameworkElement MakeLines()
        {
            var b = new TextBox { AcceptsReturn = true, MinHeight = 72, MaxHeight = 200, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
            Control = b;
            string between = Name == "WingetExclude" ? "\r?\n|," : "\r?\n";
            read = delegate { return Regex.Split(b.Text, between); };
            write = delegate(object v) { b.Text = string.Join("\r\n", (string[])v); };
            return b;
        }

        FrameworkElement MakeSteps(int columns)
        {
            var g = new UniformGrid { Columns = columns };
            Control = g;
            read = delegate
            {
                if (Steps == null) return value;   // they aren't there to tick yet
                var ticked = new List<string>();
                foreach (CheckBox c in g.Children) if (c.IsChecked == true) ticked.Add((string)c.Tag);
                return ticked;
            };
            write = delegate(object v)
            {
                g.Children.Clear();
                if (Steps == null) { g.Children.Add(Ui.Text("Looking up the steps...", "Caption")); return; }
                var on = (string[])v;
                var all = new List<string>(Steps);
                foreach (string s in on) if (!Has(Steps, s)) all.Add(s);
                foreach (string s in all)
                {
                    TextBlock word = Ui.Text(s);
                    word.TextTrimming = TextTrimming.CharacterEllipsis;
                    var c = new CheckBox { Content = word, Height = 28, Margin = new Thickness(0, 0, 12, 0), Tag = s, IsChecked = Has(on, s) };
                    AutomationProperties.SetName(c, s);
                    g.Children.Add(c);
                }
            };
            return g;
        }

        FrameworkElement MakeLimits()
        {
            var rows = new StackPanel();
            Control = rows;
            Add = Ui.Button("Add a limit", null, '\uE710');
            Add.HorizontalAlignment = HorizontalAlignment.Left;
            Ui.On(Add, "Step limits", delegate { StepLimit l = AddLimit("", ""); l.Step.Focus(); l.Step.BringIntoView(); });
            read = delegate
            {
                var map = new Hashtable(StringComparer.CurrentCultureIgnoreCase);
                foreach (FrameworkElement row in rows.Children)
                {
                    var l = (StepLimit)row.Tag;
                    string step = Word(l.Step.SelectedItem).Trim(), minutes = l.Minutes.Text.Trim();
                    if (step != "" || minutes != "") map[step] = minutes;
                }
                return map;
            };
            write = delegate(object v)
            {
                rows.Children.Clear();
                foreach (string k in Sorted((Hashtable)v)) AddLimit(k, Word(((Hashtable)v)[k]));
            };
            return new StackPanel { Children = { rows, Add } };
        }

        StepLimit AddLimit(string step, string minutes)
        {
            var rows = (StackPanel)Control;
            var l = new StepLimit(Steps ?? new string[0], step, minutes);
            Ui.On(l.Remove, "Step limits", delegate { rows.Children.Remove(l.Root); Add.Focus(); if (Edited != null) Edited(this); });
            rows.Children.Add(l.Root);
            return l;
        }
        internal Action<SettingEditor> Edited;   // for a change that no control tells

        FrameworkElement MakeQuietHours()
        {
            TimeBox from = new TimeBox(Title + ", from"), until = new TimeBox(Title + ", until");
            from.Box.Text = "22:00"; until.Box.Text = "07:00";
            TextBlock to = Ui.Text("to", null, "Text2");
            to.VerticalAlignment = VerticalAlignment.Center; to.Margin = new Thickness(10, 0, 10, 0);
            var times = new StackPanel { Orientation = Orientation.Horizontal, IsEnabled = false, Children = { from.Root, to, until.Root } };
            Control = from.Box; Until = until.Box;
            ToggleButton t = Switch = new ToggleButton { Style = Theme.Style("Switch"), Margin = new Thickness(16, 0, 0, 0) };
            AutomationProperties.SetName(t, Title);
            t.Checked += delegate { times.IsEnabled = true; };
            t.Unchecked += delegate { times.IsEnabled = false; };
            read = delegate { return t.IsChecked == true ? from.Box.Text.Trim() + "-" + until.Box.Text.Trim() : ""; };
            write = delegate(object v)
            {
                string[] parts = Word(v).Split(new[] { '-' }, 2);
                t.IsChecked = Word(v) != "";
                // Off, it keeps showing the times it would have (greyed out).
                if (parts.Length == 2) { from.Box.Text = parts[0]; until.Box.Text = parts[1]; }
            };
            return new StackPanel { Orientation = Orientation.Horizontal, Children = { times, t } };
        }
    }

    // A box for a time (HH:mm), with a list of half hours to pick from.
    public class TimeBox
    {
        public readonly Grid Root = new Grid { Width = 112 };
        public readonly TextBox Box = new TextBox { Padding = new Thickness(8, 0, 32, 0), MaxLength = 5 };
        public readonly ComboBox List = new ComboBox { MinWidth = 0, IsTabStop = false, MaxDropDownHeight = 300 };
        public readonly Button Open = Ui.Button("\uE70D", "IconButton");
        object before;   // what was picked in the list when it opened

        public TimeBox(string name)
        {
            Open.Width = 30; Open.MinHeight = 0; Open.Margin = new Thickness(0, 2, 2, 2); Open.HorizontalAlignment = HorizontalAlignment.Right; Open.IsTabStop = false; Open.ToolTip = "Pick a time";
            Theme.Set(Open, System.Windows.Controls.Control.ForegroundProperty, "Text2");
            AutomationProperties.SetName(Open, "Pick a time"); AutomationProperties.SetName(Box, name); AutomationProperties.SetName(List, name);
            Root.Children.Add(List); Root.Children.Add(Box); Root.Children.Add(Open);
            Ui.On(Open, "Time box", delegate
            {
                if (List.Items.Count == 0) for (int m = 0; m < 24 * 60; m += 30) List.Items.Add((m / 60).ToString("00", CultureInfo.InvariantCulture) + (m % 60 == 0 ? ":00" : ":30"));
                // (Nothing picked when the time in the box isn't one of the list's.)
                List.SelectedIndex = List.Items.IndexOf(Box.Text);
                before = List.SelectedItem;
                List.IsDropDownOpen = true;
            });
            List.DropDownClosed += delegate { Ui.Try("Time box", delegate { Pick(); Box.Focus(); }); };
            // Up and down on the keyboard: half an hour.
            Box.PreviewKeyDown += delegate(object sender, KeyEventArgs e)
            {
                if (e.Key != Key.Up && e.Key != Key.Down) return;
                e.Handled = true;
                TimeSpan at;
                if (TimeSpan.TryParse(Box.Text, CultureInfo.InvariantCulture, out at) && at.Days == 0) Box.Text = (DateTime.Today + at).AddMinutes(e.Key == Key.Up ? 30 : -30).ToString("HH:mm", CultureInfo.InvariantCulture);
            };
        }

        // Only one picked since the list opened: closing it without picking keeps what was typed.
        public void Pick() { if (List.SelectedItem != null && !List.SelectedItem.Equals(before)) Box.Text = (string)List.SelectedItem; }
    }

    // A row of the step limits: the step, its minutes, and a button to take it out.
    public class StepLimit
    {
        public readonly DockPanel Root = new DockPanel { Margin = new Thickness(0, 0, 0, 8), Width = 560, HorizontalAlignment = HorizontalAlignment.Left };
        public readonly ComboBox Step = new ComboBox();
        public readonly TextBox Minutes;
        public readonly Button Remove = Ui.Button("\uE74D", "IconButton");

        public StepLimit(string[] steps, string step, string minutes)
        {
            Remove.FontSize = 14; Remove.Margin = new Thickness(8, 0, 0, 0); Remove.ToolTip = "Take this limit out";
            AutomationProperties.SetName(Remove, "Take this limit out"); AutomationProperties.SetName(Step, "Step");
            TextBlock hint = Ui.Text("Pick a step", null, "Text2");
            hint.Margin = new Thickness(11, 0, 34, 0); hint.VerticalAlignment = VerticalAlignment.Center; hint.IsHitTestVisible = false;
            Step.SelectionChanged += delegate { hint.Visibility = Step.SelectedItem != null ? Visibility.Collapsed : Visibility.Visible; };
            // A name that isn't a step's (yet) still has to be one of the choices.
            if (step != "") { Step.Items.Add(step); Step.SelectedIndex = 0; }
            Fill(steps);
            NumberBox n = Ui.Number(1, 1, int.MaxValue, "minutes", "Minutes");
            Minutes = n.Box; Minutes.Text = minutes; n.Root.Margin = new Thickness(8, 0, 0, 0);
            DockPanel.SetDock(Remove, Dock.Right); DockPanel.SetDock(n.Root, Dock.Right);
            Root.Children.Add(Remove); Root.Children.Add(n.Root); Root.Children.Add(new Grid { Children = { Step, hint } });
            Root.Tag = this;
        }

        // Has these to pick from, before what is there; the one picked stays.
        internal void Fill(string[] steps)
        {
            int at = 0;
            foreach (string s in steps)
            {
                int i = 0;
                while (i < Step.Items.Count && !s.Equals((string)Step.Items[i], StringComparison.InvariantCultureIgnoreCase)) i++;
                if (i == Step.Items.Count) { Step.Items.Insert(at++, s); continue; }
                // The one that was there alone, now in its place: by adding the others around it.
                at = i + 1;
            }
        }
    }
}
