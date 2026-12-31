// A page with a table: a title, a line of text, the rows, and buttons at the bottom.
//
//   class UnusedPage : ListPage {
//     public UnusedPage() : base("Unused apps", 900, 640) {
//       TickBoxes = true; Noun = "app"; Empty.Text = "No unused apps.";
//       AddColumn("App");                              // as wide as is left
//       AddColumn("Size", 110, right: true);
//       Button b = AddButton("Uninstall...", needsTicks: true);     // off until a row is ticked
//       Ui.On(b, "Unused apps", async delegate { foreach (Row r in Ticked) ... });
//       Sort(1, true);                                 // the biggest first, also what SetRows gets later
//     }
//     ... SetRows(apps.Select(a => new Row(a.Name, Ui.Size(a.Bytes)) { Data = a, Sort = new object[] { null, a.Bytes } }));
//   }

using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Globalization;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Data;
using System.Windows.Input;
using System.Windows.Threading;

namespace UpdateWindowsApp
{
    // A table's row. Data: what it's about (buttons act on that, never on a row's place, which sorting changes). Tone: "Dim",
    // "Good", "Warning" or "Bad". Group: the heading it's under. NoTick: its box can't be ticked. Sort: values to sort the
    // columns by (null, or none: the text).
    public class Row : INotifyPropertyChanged
    {
        string[] cells;
        bool ticked, noTick;
        internal string[] Words;    // how a tick is said: "Ticked", "Not ticked"
        internal ListPage Page;

        public event PropertyChangedEventHandler PropertyChanged;
        void Say(string name) { if (PropertyChanged != null) PropertyChanged(this, new PropertyChangedEventArgs(name)); }

        public Row(params string[] cells) { this.cells = cells; }

        // Another text: set a new array, or call it again with the same one.
        public string[] Cells { get { return cells; } set { cells = value; Say("Cells"); Say("Said"); } }
        // Also set in code: the count and the buttons follow. (Many at once: ListPage.TickAll.)
        public bool Ticked { get { return ticked; } set { if (ticked == value) return; ticked = value; Say("Ticked"); Say("Said"); if (Page != null) Page.RowTicked(); } }
        public bool NoTick { get { return noTick; } set { noTick = value; Say("CanTick"); Say("Said"); } }
        public bool CanTick { get { return !noTick; } }
        public object Data { get; set; }
        public object[] Sort { get; set; }
        public string Tone { get; set; }
        public string Group { get; set; }
        public string Tip { get; set; }
        // For screen readers: whether it's ticked, and what it is.
        public string Said { get { return (Words == null || noTick ? "" : Words[ticked ? 0 : 1] + ", ") + ToString(); } }
        public override string ToString() { return cells == null ? "" : string.Join(", ", cells); }
    }

    public class ListPage : BarPage
    {
        // A column of the table; Header has its title, View its width.
        public class Column
        {
            public string Title;
            public GridViewColumn View;
            public GridViewColumnHeader Header;
            internal double Width, Min, Full, Now;   // Full: as given, with the room after it; Now: what it was given last
            internal bool Right;
        }

        public ListView List;
        public TextBlock Empty, Note, CountNote;
        public string Noun = "item";                        // for "2 items ticked"
        public Func<List<Row>, string> CountText;           // gets the ticked rows, for other words in Count
        public readonly List<Column> Columns = new List<Column>();
        public CheckBox AllBox { get; private set; }        // ticks all, or none
        public event Action<Row> DoubleClicked;             // on a row, not on a header or the scroll bar
        public event Action<Row> Selected;                  // another one is picked, or none (null)

        Grid table;
        List<Row> rows = new List<Row>();
        readonly List<Button> tickButtons = new List<Button>();
        GridViewColumn tickColumn;
        bool switches, still;

        public ListPage(string title, double width = 860, double height = 560) : base(title, width, height)
        {
            Build(@"<Grid><Grid.RowDefinitions><RowDefinition Height=""*""/><RowDefinition Height=""Auto""/></Grid.RowDefinitions>
  <Grid Margin=""24,12,24,16""><Grid.RowDefinitions><RowDefinition Height=""Auto""/><RowDefinition Height=""Auto""/><RowDefinition Height=""Auto""/><RowDefinition Height=""*""/></Grid.RowDefinitions>
    <TextBlock x:Name=""Head"" Style=""{StaticResource Title}""/>
    <TextBlock x:Name=""Summary"" Grid.Row=""1"" Style=""{StaticResource Lead}""/>
    <WrapPanel x:Name=""Filters"" Grid.Row=""2""/>
    <Grid x:Name=""Table"" Grid.Row=""3""><Grid.RowDefinitions><RowDefinition Height=""*""/><RowDefinition Height=""Auto""/></Grid.RowDefinitions>
    <ListView x:Name=""List"" Margin=""0,16,0,0""><ListView.View><GridView/></ListView.View></ListView>
    <TextBlock x:Name=""Empty"" Text=""Nothing here."" Margin=""24,52,24,0"" Foreground=""{DynamicResource Text2}"" HorizontalAlignment=""Center"" VerticalAlignment=""Center"" TextAlignment=""Center"" TextWrapping=""Wrap"" IsHitTestVisible=""False""/>
    <TextBlock x:Name=""Note"" Grid.Row=""1"" Style=""{StaticResource Caption}"" Margin=""0,12,0,0""/>
    </Grid>
  </Grid>
  <Border Grid.Row=""1"" Style=""{StaticResource BarBorder}""><DockPanel Margin=""24,12"" LastChildFill=""True"">
    <StackPanel x:Name=""Bar"" DockPanel.Dock=""Right"" Orientation=""Horizontal"" VerticalAlignment=""Center""/>
    <StackPanel VerticalAlignment=""Center""><TextBlock x:Name=""Count"" TextWrapping=""Wrap"" AutomationProperties.LiveSetting=""Polite""/><TextBlock x:Name=""CountNote"" Style=""{StaticResource Caption}""/></StackPanel>
  </DockPanel></Border>
</Grid>");
            List = Part<ListView>("List"); Empty = Part<TextBlock>("Empty"); Note = Part<TextBlock>("Note"); CountNote = Part<TextBlock>("CountNote"); table = Part<Grid>("Table");
            AutomationProperties.SetName(List, title);
            // A click on a header, which bubbles up to here.
            List.AddHandler(ButtonBase.ClickEvent, new RoutedEventHandler(delegate(object sender, RoutedEventArgs e)
            {
                var head = e.OriginalSource as GridViewColumnHeader;
                if (head != null && head.Tag is int) Ui.Try(Title, delegate { Sort((int)head.Tag, SortedBy == (int)head.Tag && !SortedDown); });
            }));
            List.PreviewKeyDown += delegate(object sender, KeyEventArgs e)
            {
                Row row = SelectedRow;
                if (e.Key != System.Windows.Input.Key.Space || tickColumn == null || row == null || e.OriginalSource is CheckBox) return;
                if (row.CanTick) row.Ticked = !row.Ticked;
                e.Handled = true;
            };
            List.SizeChanged += delegate { Ui.Try(Title, FitColumns); };
            List.SelectionChanged += delegate { if (Selected != null) Ui.Try(Title, delegate { Selected(SelectedRow); }); };
            List.MouseDoubleClick += delegate(object sender, MouseButtonEventArgs e)
            {
                var item = ItemsControl.ContainerFromElement(List, e.OriginalSource as DependencyObject) as ListViewItem;
                if (item != null && item.Content is Row && DoubleClicked != null) Ui.Try(Title, delegate { DoubleClicked((Row)item.Content); });
            };
            FirstFocus = List;
            SortedBy = -1;
        }

        // ----- Columns -----

        // Its width, or 0: what the others leave (one column; min: before the others get narrower). right: for numbers.
        public Column AddColumn(string title, double width = 0, double min = 200, bool right = false)
        {
            // Numbers at the right of their column: some room before the next one.
            Column before = Columns.LastOrDefault();
            if (before != null && before.Right) Shape(before, Columns.Count - 1, 24);
            var c = new Column { Title = title ?? "", Width = width, Min = min, Right = right, View = new GridViewColumn(), Header = new GridViewColumnHeader { Content = title ?? "", Tag = Columns.Count } };
            c.View.Header = c.Header;
            Shape(c, Columns.Count, 0);
            Columns.Add(c);
            ((GridView)List.View).Columns.Add(c.View);
            return c;
        }

        static void Shape(Column c, int at, double room)
        {
            var text = new FrameworkElementFactory(typeof(TextBlock));
            text.SetBinding(TextBlock.TextProperty, new Binding("Cells[" + at.ToString(CultureInfo.InvariantCulture) + "]"));
            text.SetValue(TextBlock.TextTrimmingProperty, TextTrimming.CharacterEllipsis);
            text.SetValue(FrameworkElement.VerticalAlignmentProperty, VerticalAlignment.Center);
            if (c.Right)
            {
                text.SetValue(TextBlock.TextAlignmentProperty, TextAlignment.Right);
                text.SetValue(FrameworkElement.MarginProperty, new Thickness(0, 0, room, 0));
                c.Header.HorizontalContentAlignment = HorizontalAlignment.Right; c.Header.Padding = new Thickness(6, 0, 6 + room, 0);
            }
            c.View.CellTemplate = new DataTemplate { VisualTree = text };
            if (c.Width > 0) c.View.Width = c.Full = c.Now = c.Width + room;
        }

        // Gives the column without a width what the others leave. Where that isn't enough, the others get narrower (not below 60%, nor
        // one whose width was changed with the mouse).
        void FitColumns()
        {
            Column rest = Columns.Find(delegate(Column c) { return c.Width <= 0; });
            if (rest == null || List.ActualWidth <= 0) return;
            double room = List.ActualWidth - 36, taken = 0, wanted = 0;
            List<Column> own = Columns.FindAll(delegate(Column c) { return c != rest && c.View.Width == c.Now; });
            foreach (GridViewColumn v in ((GridView)List.View).Columns) if (v != rest.View && !own.Exists(delegate(Column c) { return c.View == v; })) taken += v.Width;
            foreach (Column c in own) wanted += c.Full;
            double part = wanted > 0 ? Math.Max(0.6, Math.Min(1, (room - taken - rest.Min) / wanted)) : 1;
            foreach (Column c in own) { c.View.Width = c.Now = Math.Floor(c.Full * part); taken += c.Now; }
            rest.View.Width = Math.Max(Math.Min(120, rest.Min), room - taken);
        }

        // ----- Ticks -----

        // A box to tick in every row, and one in the header for all of them (TickHeader = false: not that). Before SetRows.
        public bool TickBoxes { get { return tickColumn != null && !switches; } set { if (value) AddTicks(false); } }
        // The same with switches, which are on for most rows: nothing marks those.
        public bool Switches { get { return switches; } set { if (value) AddTicks(true); } }
        public bool TickHeader { get { return AllBox != null; } set { if (!value && AllBox != null) { tickColumn.Header = null; AllBox = null; Update(); } } }

        void AddTicks(bool asSwitches)
        {
            if (tickColumn != null) throw new InvalidOperationException("The table has ticks already.");
            switches = asSwitches;
            var box = new FrameworkElementFactory(switches ? typeof(ToggleButton) : typeof(CheckBox));
            if (switches) box.SetResourceReference(FrameworkElement.StyleProperty, "Switch");
            box.SetBinding(ToggleButton.IsCheckedProperty, new Binding("Ticked"));
            box.SetBinding(UIElement.IsEnabledProperty, new Binding("CanTick"));
            box.SetBinding(AutomationProperties.NameProperty, new Binding("Cells[0]"));
            box.SetValue(UIElement.FocusableProperty, false);
            box.SetValue(FrameworkElement.HorizontalAlignmentProperty, HorizontalAlignment.Left);
            tickColumn = new GridViewColumn { Width = switches ? 100 : 38, CellTemplate = new DataTemplate { VisualTree = box } };
            if (!switches)
            {
                List.Tag = "Marks";   // ticked rows are shaded
                AllBox = new CheckBox { ToolTip = "Tick all, or none" };
                AutomationProperties.SetName(AllBox, "Tick all, or none");
                AllBox.Checked += delegate { if (!still) TickAll(true); };
                AllBox.Unchecked += delegate { if (!still) TickAll(false); };
                tickColumn.Header = AllBox;
            }
            ((GridView)List.View).Columns.Insert(0, tickColumn);
            Update();
        }

        public void TickAll(bool on) { TickAll(delegate { return on; }); }
        // Ticks the rows that which says, and no others, at once.
        public void TickAll(Func<Row, bool> which)
        {
            still = true;
            try { foreach (Row r in rows) if (r.CanTick) r.Ticked = which(r); } finally { still = false; }
            Update();
        }

        // The rows ticked, or switched on.
        public List<Row> Ticked { get { return rows.FindAll(delegate(Row r) { return r.Ticked; }); } }

        internal void RowTicked() { if (!still) Ui.Try(Title, Update); }

        // The "2 apps ticked" text, the buttons that need a tick, and the box that ticks all. By itself after a tick and after
        // SetRows; call it when something else that CountText says has changed.
        public void Update()
        {
            List<Row> ticked = Ticked;
            if (CountText != null) Ui.Live(Count, CountText(ticked));
            else if (tickColumn != null) Ui.Live(Count, AllBox == null || rows.Count == 0 ? "" : Ui.Count(ticked.Count, Noun) + " ticked");
            foreach (Button b in tickButtons) b.IsEnabled = ticked.Count > 0;
            if (AllBox == null) return;
            int can = rows.Count(delegate(Row r) { return r.CanTick; });
            AllBox.IsEnabled = can > 0;
            still = true;
            try { AllBox.IsChecked = ticked.Count == 0 ? false : ticked.Count >= can ? true : (bool?)null; } finally { still = false; }
        }

        // For CountText: "2 apps ticked, 70.7 GB"; nothing for an empty table.
        public string TickedText(List<Row> ticked, Func<Row, double> bytes, string one, string many = null)
        {
            return rows.Count == 0 ? "" : Ui.Count(ticked.Count, one, many) + " ticked" + (ticked.Count > 0 ? ", " + Ui.Size(ticked.Sum(bytes)) : "");
        }

        // A button in the bar at the bottom, before Close. needsTicks: off while nothing is ticked.
        public Button AddButton(string text, bool accent = false, bool needsTicks = false)
        {
            Button b = base.AddButton(text, accent);
            if (needsTicks) { tickButtons.Add(b); b.IsEnabled = Ticked.Count > 0; }
            return b;
        }

        // ----- Rows -----

        // In the order they were given.
        public List<Row> Rows { get { return new List<Row>(rows); } }
        public Row SelectedRow { get { return List.SelectedItem as Row; } set { List.SelectedItem = value; if (value != null) List.ScrollIntoView(value); } }

        // Fills the table, in the order given (or as it's sorted). A row picked before stays so.
        public void SetRows(IEnumerable<Row> all)
        {
            Let(rows);
            rows = (all ?? new Row[0]).Where(delegate(Row r) { return r != null; }).ToList();
            string[] words = switches ? new[] { "On", "Off" } : tickColumn != null ? new[] { "Ticked", "Not ticked" } : null;
            foreach (Row r in rows) { r.Words = words; r.Page = this; if (r.Tip == "") r.Tip = null; }
            Empty.Visibility = rows.Count > 0 ? Visibility.Collapsed : Visibility.Visible;
            // As tall as its rows, with the note right under it; the whole height when there are none.
            table.VerticalAlignment = rows.Count > 0 ? VerticalAlignment.Top : VerticalAlignment.Stretch;
            Fill();
            Update();
        }

        // Rows that somebody keeps don't keep the page.
        void Let(List<Row> old) { foreach (Row r in old) if (r.Page == this) r.Page = null; }
        public override void Closed() { Let(rows); }

        public int SortedBy { get; private set; }     // the column's number; -1: none
        public bool SortedDown { get; private set; }

        // Sorts by a column (its number, from 0, without the ticks); down: the biggest first. -1: as given.
        public void Sort(int column, bool down = false)
        {
            SortedBy = column; SortedDown = down;
            for (int i = 0; i < Columns.Count; i++)
            {
                Column c = Columns[i];
                if (i != column) { c.Header.Content = c.Title; AutomationProperties.SetItemStatus(c.Header, ""); continue; }
                TextBlock arrow = Ui.Icon(down ? '\uE70D' : '\uE70E', 8);
                arrow.Margin = new Thickness(6, 0, 0, 0);
                c.Header.Content = new StackPanel { Orientation = Orientation.Horizontal, Children = { Ui.Text(c.Title), arrow } };
                AutomationProperties.SetName(c.Header, c.Title);
                AutomationProperties.SetItemStatus(c.Header, down ? "Sorted, the last first" : "Sorted");
            }
            Fill();
        }

        void Fill()
        {
            List<Row> shown = rows;
            int by = SortedBy;
            if (by >= 0)
            {
                Func<Row, object> value = delegate(Row r) { return r.Sort != null && by < r.Sort.Length && r.Sort[by] != null ? r.Sort[by] : r.Cells != null && by < r.Cells.Length ? r.Cells[by] : null; };
                shown = (SortedDown ? rows.OrderByDescending(value, ByValue) : rows.OrderBy(value, ByValue)).ToList();
            }
            var view = new ListCollectionView(new List<Row>(shown));
            if (rows.Exists(delegate(Row r) { return !string.IsNullOrEmpty(r.Group); }))
            {
                if (List.GroupStyle.Count == 0) List.GroupStyle.Add((GroupStyle)Ui.Load(@"<GroupStyle><GroupStyle.ContainerStyle><Style TargetType=""GroupItem""><Setter Property=""Focusable"" Value=""False""/><Setter Property=""Template""><Setter.Value>
            <ControlTemplate TargetType=""GroupItem""><StackPanel><TextBlock Text=""{Binding Name}"" FontWeight=""SemiBold"" Margin=""16,14,16,6"" TextTrimming=""CharacterEllipsis""/><ItemsPresenter/></StackPanel></ControlTemplate>
            </Setter.Value></Setter></Style></GroupStyle.ContainerStyle></GroupStyle>"));
                view.GroupDescriptions.Add(new PropertyGroupDescription("Group"));
            }
            object picked = List.SelectedItem;
            List.ItemsSource = view;
            // Nothing picked at first; a row picked before stays so.
            List.SelectedItem = picked;
        }

        // Numbers as numbers, dates as dates, and everything else as text, whatever its case; nothing comes first.
        class Values : IComparer<object>
        {
            public int Compare(object a, object b)
            {
                if (a == null || b == null) return a == null ? b == null ? 0 : -1 : 1;
                if (!(a is string) && a.GetType() == b.GetType() && a is IComparable) return ((IComparable)a).CompareTo(b);
                if (Number(a) && Number(b)) return Convert.ToDouble(a, CultureInfo.InvariantCulture).CompareTo(Convert.ToDouble(b, CultureInfo.InvariantCulture));
                return StringComparer.CurrentCultureIgnoreCase.Compare(Convert.ToString(a, CultureInfo.InvariantCulture), Convert.ToString(b, CultureInfo.InvariantCulture));
            }
            static bool Number(object v) { TypeCode t = Type.GetTypeCode(v.GetType()); return t >= TypeCode.SByte && t <= TypeCode.Decimal; }
        }
        static readonly Values ByValue = new Values();
    }
}
