// The settings: a page of the main window, or a window by itself (OpenAlone). PowerShell reads, checks and writes the files
// (Get-SettingsPageData and the ones after it in lib\WindowData.ps1); what is on the page is SettingEditor (SettingsEditors.cs).
//
// It opens with its frame; the settings come a moment later, with the cards of the first section. The other cards are made while
// it has nothing else to do, or once they are looked at.

using System;
using System.Collections.Generic;
using System.Collections.Specialized;
using System.IO;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Threading;

namespace UpdateWindowsApp
{
    public class SettingsPage : Page
    {
        public class Section
        {
            public string Name;
            public StackPanel Panel;
            public RadioButton Nav;
            public TextBlock Count;
            public List<SettingEditor> Editors = new List<SettingEditor>();
        }

        public static Task<Page> Make(MenuPick pick) { return Task.FromResult<Page>(new SettingsPage()); }

        // A window by itself. Once it's saved and closed, it asks about a changed schedule.
        public static async Task OpenAlone()
        {
            var page = new SettingsPage();
            await PageWindow.Show(page);
            if (page.WasSaved) await page.AskSchedule();
        }

        // For the tests: which file to export to or to import from (null: none), instead of Windows' dialog.
        public static Func<bool, string> PickFile;

        public readonly Dictionary<string, SettingEditor> Editors = new Dictionary<string, SettingEditor>(StringComparer.OrdinalIgnoreCase);
        public readonly List<SettingEditor> All = new List<SettingEditor>();   // in their order, with "Clean up now"
        public readonly List<Section> Sections = new List<Section>();
        public Section Current;
        public readonly TextBox Search;
        public readonly TextBlock Found, FoundHint, Unsaved, Note;
        public readonly Button SaveButton, UndoButton, CancelButton, ImportButton, ExportButton, DefaultsButton;
        public readonly ScrollViewer Scroll;
        public readonly Border SaveBar;
        public Card Cleanup;
        public TextBlock CleanupTotal;
        public int UnsavedCount { get; private set; }
        public bool WasSaved { get; private set; }
        // Everything that is made while there's nothing else to do.
        public Task Made { get { return made.Task; } }

        readonly TaskCompletionSource<bool> made = new TaskCompletionSource<bool>();
        readonly ColumnDefinition listColumn;
        readonly StackPanel list, pages;
        readonly FrameworkElement waiting;
        object baseValues;          // of settings.psd1
        object fileValues;          // what the file had when it was read or saved last
        string schedule, noteText = "";
        bool filling, searching, justSaved, sure;
        int columns = 3;
        string[] steps;
        Task<string[]> stepsAsked;

        public SettingsPage() : base("Settings")
        {
            Width = 1116; Height = 720; MinWidth = 860; MinHeight = 560;
            Root = (FrameworkElement)Ui.Load(@"
<Grid>
  <Grid.RowDefinitions><RowDefinition Height='Auto'/><RowDefinition Height='*'/><RowDefinition Height='Auto'/></Grid.RowDefinitions>
  <Grid Margin='24,8,32,12'><Grid.ColumnDefinitions><ColumnDefinition Width='*'/><ColumnDefinition Width='Auto'/></Grid.ColumnDefinitions>
    <TextBlock x:Name='Head' Style='{StaticResource Title}' Text='Settings'/>
    <Grid Grid.Column='1' Width='260' VerticalAlignment='Center'><TextBox x:Name='Search' Tag='Find a setting' Padding='8,0,28,0' AutomationProperties.Name='Find a setting'/>
      <TextBlock Style='{StaticResource Icon}' Text='&#xE721;' FontSize='12' Foreground='{DynamicResource Text2}' HorizontalAlignment='Right' Margin='0,0,11,0' IsHitTestVisible='False'/></Grid>
  </Grid>
  <Grid Grid.Row='1'><Grid.ColumnDefinitions><ColumnDefinition x:Name='ListColumn' Width='208'/><ColumnDefinition Width='*'/></Grid.ColumnDefinitions>
    <DockPanel Margin='12,0,12,16'>
      <StackPanel x:Name='FileLinks' DockPanel.Dock='Bottom' Margin='12,10,0,0'/>
      <ScrollViewer Style='{StaticResource PageScroll}'><StackPanel x:Name='SectionList'/></ScrollViewer>
    </DockPanel>
    <ScrollViewer x:Name='Scroll' Grid.Column='1' Style='{StaticResource PageScroll}'>
      <Grid Margin='4,0,32,24'><Grid.ColumnDefinitions><ColumnDefinition Width='*' MaxWidth='1000'/></Grid.ColumnDefinitions>
        <StackPanel x:Name='PageHost'><TextBlock x:Name='Found' AutomationProperties.LiveSetting='Polite' Visibility='Collapsed'/>
          <TextBlock x:Name='FoundHint' Style='{StaticResource Lead}'/><Border Height='16' Visibility='Collapsed'/></StackPanel>
      </Grid>
    </ScrollViewer>
  </Grid>
  <Border x:Name='SaveBar' Grid.Row='2' Style='{StaticResource BarBorder}' Visibility='Collapsed'><DockPanel Margin='24,12,32,12'>
    <StackPanel DockPanel.Dock='Right' Orientation='Horizontal' VerticalAlignment='Center' Margin='16,0,0,0'>
      <Button x:Name='SaveButton' Style='{StaticResource AccentButton}' Content='Save' MinWidth='72' IsDefault='True'/>
      <Button x:Name='UndoButton' Content='Discard' MinWidth='72' Margin='8,0,0,0' ToolTip='Put back what is saved' Visibility='Collapsed'/>
      <Button x:Name='CancelButton' Content='Cancel' MinWidth='72' Margin='8,0,0,0' ToolTip='Close without saving'/>
    </StackPanel>
    <StackPanel VerticalAlignment='Center'><TextBlock x:Name='Unsaved' LineHeight='20' AutomationProperties.LiveSetting='Polite'/><TextBlock x:Name='Note' Style='{StaticResource Caption}'/></StackPanel>
  </DockPanel></Border>
</Grid>");
            Ui.Level(Ui.Find<TextBlock>(Root, "Head"), 1);
            listColumn = Ui.Find<ColumnDefinition>(Root, "ListColumn");
            list = Ui.Find<StackPanel>(Root, "SectionList"); pages = Ui.Find<StackPanel>(Root, "PageHost");
            Search = Ui.Find<TextBox>(Root, "Search"); Scroll = Ui.Find<ScrollViewer>(Root, "Scroll"); SaveBar = Ui.Find<Border>(Root, "SaveBar");
            Found = Ui.Find<TextBlock>(Root, "Found"); FoundHint = Ui.Find<TextBlock>(Root, "FoundHint");
            Unsaved = Ui.Find<TextBlock>(Root, "Unsaved"); Note = Ui.Find<TextBlock>(Root, "Note");
            SaveButton = Ui.Find<Button>(Root, "SaveButton"); UndoButton = Ui.Find<Button>(Root, "UndoButton"); CancelButton = Ui.Find<Button>(Root, "CancelButton");

            // Under the sections. Import: the values in a file like the exported ones (Save keeps them).
            var links = Ui.Find<StackPanel>(Root, "FileLinks");
            ImportButton = Link(links, "Import...", "Load settings from an exported file. Nothing changes until you save.");
            ExportButton = Link(links, "Export...", "Put the settings that differ from the defaults in a file, to use on another PC.");
            DefaultsButton = Link(links, "Restore all defaults", "Put every setting back to its default. Nothing changes until you save.");
            Ui.On(ImportButton, "Settings (import)", (Func<Task>)Import);
            Ui.On(ExportButton, "Settings (export)", (Func<Task>)Export);
            Ui.On(DefaultsButton, "Settings", delegate { SetAll(baseValues, "Defaults set"); });
            Ui.On(SaveButton, "Settings (save)", async delegate { if (await SavePage() && Alone) { sure = true; Close(); } });
            Ui.On(UndoButton, "Settings", (Action)Discard);
            Ui.On(CancelButton, "Settings", delegate { sure = true; Close(); });

            // Whatever changes in a card bubbles up to the page.
            RoutedEventHandler changed = delegate(object sender, RoutedEventArgs e) { Ui.Try("Settings", delegate { Changed(Of(e.OriginalSource)); }); };
            pages.AddHandler(TextBoxBase.TextChangedEvent, new TextChangedEventHandler(changed));
            pages.AddHandler(Selector.SelectionChangedEvent, new SelectionChangedEventHandler(changed));
            pages.AddHandler(ToggleButton.CheckedEvent, changed);
            pages.AddHandler(ToggleButton.UncheckedEvent, changed);
            Search.TextChanged += delegate { Ui.Try("Settings search", delegate { Filter(Search.Text); }); };

            // Until the settings are read.
            waiting = Ui.Waiting("Reading the settings...");
            waiting.Margin = new Thickness(0, 120, 0, 0);
            pages.Children.Add(waiting);
            links.IsEnabled = false;
        }

        static Button Link(System.Windows.Controls.Panel into, string text, string help)
        {
            Button b = Ui.Button(text, "LinkButton");
            b.HorizontalAlignment = HorizontalAlignment.Left; b.Margin = new Thickness(0, 5, 0, 5); b.ToolTip = help;
            AutomationProperties.SetName(b, text); AutomationProperties.SetHelpText(b, help);
            into.Children.Add(b);
            return b;
        }

        // ----- Filling it -----

        public override async Task Opened()
        {
            object data;
            try { data = (await Engine.Call("Get-SettingsPageData", "Root", App.Root))[0]; }
            catch
            {
                pages.Children.Remove(waiting);   // Ui.Run says why
                made.TrySetResult(false);
                throw;
            }
            if (IsGone) { made.TrySetResult(false); return; }
            Fill(data);
            // The other cards, and what's wrong with the files.
            Task rest = Ui.Run("Settings", MakeRest);
            string trouble = Engine.Text(data, "Trouble");
            if (trouble != "") await Tell(trouble, "OK", "Warning");
        }

        void Fill(object data)
        {
            baseValues = Engine.Get(data, "Base"); fileValues = Engine.Get(data, "Current");
            foreach (object s in Engine.List(data, "Settings"))
            {
                string name = Engine.Text(s, "Name");
                var e = new SettingEditor
                {
                    Name = name, Section = Engine.Text(s, "Section"), Kind = Engine.Text(s, "Kind"), Title = Engine.Text(s, "Title"), Label = Engine.Text(s, "Label"),
                    Unit = Engine.Text(s, "Unit"), Help = Engine.Text(s, "Help"), FileHelp = Engine.Text(s, "FileHelp"), Icon = (char)(int)Engine.Number(s, "Icon"),
                    Min = (int)Engine.Number(s, "Min"), Max = (int)Engine.Number(s, "Max"),
                    Choices = Engine.List(s, "Choices").ConvertAll(Engine.Text).ToArray(), ChoiceTexts = Engine.List(s, "ChoiceTexts").ConvertAll(Engine.Text).ToArray()
                };
                e.Edited = Changed;
                e.Start(Engine.Get(baseValues, name), Engine.Get(fileValues, name));
                Editors[name] = e;
                AddSlot(e);
            }
            if (Sections.Exists(delegate(Section s) { return s.Name == "Cleanup"; }))
                AddSlot(new SettingEditor
                {
                    Section = "Cleanup", Title = "Clean up now", FileHelp = "cleanup disk", Icon = '\uEA99', Kind = "",
                    Help = "Runs \"Disk cleanup\" now with the settings above, and clears old Windows components. What it deletes is gone for good. A window shows how it goes; Windows may ask for admin rights."
                });
            schedule = Schedule;
            pages.Children.Remove(waiting);
            ((UIElement)ImportButton.Parent).IsEnabled = true;
            UpdateBar();
            Current = Sections[0];
            // The keyboard starts at the sections, unless it's at work already.
            object now = FocusManager.GetFocusedElement(Window);
            if (Search.Text.Trim() != "") Filter(Search.Text); else ShowSection(Current);
            if (Search.Text == "" && (now == null || now == Search || now is Window))
            {
                FirstFocus = Current.Nav;
                Current.Nav.UpdateLayout();
                Current.Nav.Focus();
            }
        }

        // The place of a setting's card on its section's page.
        void AddSlot(SettingEditor e)
        {
            Section s = Sections.Find(delegate(Section o) { return o.Name == e.Section; }) ?? AddSection(e.Section);
            e.Slot = new Border { Tag = e };
            s.Panel.Children.Add(e.Slot);
            s.Editors.Add(e);
            All.Add(e);
        }

        // A section: its entry in the list, and its (still empty) page.
        Section AddSection(string name)
        {
            var s = new Section { Name = name, Panel = new StackPanel { Visibility = Visibility.Collapsed }, Count = Ui.Text("", "Caption") };
            TextBlock word = Ui.Text(name), head = Ui.Heading(name);
            word.TextWrapping = TextWrapping.Wrap;
            s.Count.FontWeight = FontWeights.Normal;   // the number of settings changed (or found)
            s.Nav = new RadioButton
            {
                Style = Theme.Style("NavItem"), GroupName = "Sections", Height = double.NaN, MinHeight = 34, Margin = new Thickness(0, 0, 0, 2),
                Content = new StackPanel { Margin = new Thickness(0, 5, 0, 5), Children = { word, s.Count } }
            };
            Ui.On(s.Nav, "Settings", delegate { Search.Text = ""; ShowSection(s); });
            list.Children.Add(s.Nav);
            head.Margin = new Thickness(0, 7, 0, 8);
            s.Panel.Children.Add(head);
            pages.Children.Add(s.Panel);
            Sections.Add(s);
            return s;
        }

        // Makes the cards that aren't there yet (without taking that for changes).
        void MakeCards(IEnumerable<SettingEditor> editors)
        {
            bool was = filling;
            filling = true;
            try
            {
                foreach (SettingEditor e in editors)
                {
                    if (e.Card != null) continue;
                    if (e.Name == "") { MakeCleanup(e); continue; }
                    if (e.NeedsSteps && steps == null) { Task t = Ui.Run("Settings (steps)", (Func<Task>)NeedSteps, Root); }
                    e.MakeCard(columns);
                    SettingEditor it = e;
                    Ui.On(e.Reset, "Settings", delegate { it.Set(it.Base); Changed(it); it.Control.Focus(); });
                }
            }
            finally { filling = was; }
        }

        // The names of the steps are only read once something needs them: that takes the longest.
        async Task NeedSteps()
        {
            if (steps != null) return;
            if (stepsAsked == null || stepsAsked.IsFaulted) stepsAsked = AskSteps();
            string[] names = await stepsAsked;
            if (steps != null || IsGone) return;
            steps = names;
            bool was = filling;
            filling = true;
            try { foreach (SettingEditor e in Editors.Values) if (e.NeedsSteps) e.Know(names); } finally { filling = was; }
        }
        static async Task<string[]> AskSteps() { return (await Engine.Call("Get-StepNames", "Root", App.Root)).ConvertAll(Engine.Text).ToArray(); }

        // The other sections' cards while there is nothing else to do, a few at a time, so that a section or the search shows at once
        // too. (Not "Clean up now": its card starts measuring.)
        async Task MakeRest()
        {
            try
            {
                var time = new System.Diagnostics.Stopwatch();
                foreach (SettingEditor e in All)
                {
                    if (e.Card != null || e.Name == "") continue;
                    // (Waiting for a quiet moment takes as long as making one or two.)
                    if (!time.IsRunning || time.ElapsedMilliseconds > 12)
                    {
                        await Root.Dispatcher.InvokeAsync(delegate { }, DispatcherPriority.ApplicationIdle);
                        time.Restart();
                    }
                    if (e.NeedsSteps && steps == null) { await NeedSteps(); time.Restart(); }
                    if (IsGone) return;
                    MakeCards(new[] { e });
                }
            }
            finally { made.TrySetResult(true); }
        }

        // ----- What it shows -----

        // Shows one section.
        public void ShowSection(Section s)
        {
            Current = s;
            MakeCards(s.Editors);
            foreach (SettingEditor e in s.Editors) e.Slot.Visibility = Visibility.Visible;
            foreach (Section o in Sections) o.Panel.Visibility = o == s ? Visibility.Visible : Visibility.Collapsed;
            for (int i = 0; i < 3; i++) pages.Children[i].Visibility = Visibility.Collapsed;
            s.Nav.IsChecked = true;
            Scroll.ScrollToTop();
            if (justSaved) { justSaved = false; UpdateBar(); }
        }

        // Shows only the settings whose name or help has every word, from all sections (with none: the section shown before), and
        // says how many in each section.
        void Filter(string text)
        {
            if (Current == null) return;   // not read yet
            string[] words = text.Split((char[])null, StringSplitOptions.RemoveEmptyEntries);
            foreach (SettingEditor e in All) e.Hit = e.Matches(words);
            searching = words.Length > 0;
            if (!searching) { ShowSection(Current); UpdateCounts(); return; }

            List<SettingEditor> hits = All.FindAll(delegate(SettingEditor e) { return e.Hit; });
            MakeCards(hits);
            foreach (SettingEditor e in All) e.Slot.Visibility = e.Hit ? Visibility.Visible : Visibility.Collapsed;
            foreach (Section s in Sections)
            {
                s.Panel.Visibility = s.Editors.Exists(delegate(SettingEditor e) { return e.Hit; }) ? Visibility.Visible : Visibility.Collapsed;
                s.Nav.IsChecked = false;
            }
            Found.Margin = new Thickness(0, 7, 0, 0);
            FoundHint.Text = hits.Count > 0 ? "" : "Try another word, or fewer of them.";
            FoundHint.ClearValue(UIElement.VisibilityProperty);
            pages.Children[0].Visibility = pages.Children[2].Visibility = Visibility.Visible;
            Ui.Live(Found, hits.Count > 0 ? hits.Count + " found" : "Nothing found");
            Scroll.ScrollToTop();
            UpdateCounts();
        }

        // Goes to a setting.
        public void ShowSetting(string name)
        {
            SettingEditor e = Editors[name];
            Search.Text = "";
            ShowSection(Sections.Find(delegate(Section s) { return s.Name == e.Section; }));
            Root.UpdateLayout();
            e.Slot.BringIntoView();
            Into(e);
        }
        static void Into(SettingEditor e) { e.Slot.MoveFocus(new TraversalRequest(FocusNavigationDirection.First)); }

        // In little room, a narrower list of sections and the steps in two columns.
        public override void Resized(double width)
        {
            if (width <= 0) return;
            listColumn.Width = new GridLength(width < 800 ? 168 : 208);
            columns = width < 1000 ? 2 : 3;
            foreach (SettingEditor e in Editors.Values) { var g = e.Control as UniformGrid; if (g != null && e.Kind == "list") g.Columns = columns; }
        }

        // Ctrl+F searches, and Enter there goes to the first one found. Esc ends the search, or else closes the page.
        public override bool Key(KeyEventArgs e)
        {
            if (e.Key == System.Windows.Input.Key.F && Keyboard.Modifiers == ModifierKeys.Control) { Search.Focus(); Search.SelectAll(); return true; }
            if (e.Key != System.Windows.Input.Key.Enter || !Search.IsKeyboardFocused) return false;
            SettingEditor first = searching ? All.Find(delegate(SettingEditor o) { return o.Hit; }) : null;
            if (first != null) Into(first);
            return true;
        }
        public override bool Escape()
        {
            if (Search.Text == "") return false;
            Search.Text = "";
            return true;
        }

        // The setting that a control is of.
        static SettingEditor Of(object control)
        {
            for (var o = control as DependencyObject; o != null; o = LogicalTreeHelper.GetParent(o) ?? (o is System.Windows.Media.Visual ? System.Windows.Media.VisualTreeHelper.GetParent(o) : null))
            {
                var f = o as FrameworkElement;
                if (f != null && f.Tag is SettingEditor) return (SettingEditor)f.Tag;
            }
            return null;
        }

        // ----- What's changed -----

        void Changed(SettingEditor e)
        {
            if (filling || e == null || e.Control == null) return;
            Look(e);
            if (!AnyUnsaved) noteText = "";
            UpdateBar();
        }
        void LookAll() { foreach (SettingEditor e in Editors.Values) Look(e); UpdateBar(); }
        static void Look(SettingEditor e)
        {
            string text = SettingEditor.Text(e.Get());
            e.Changed = text != e.BaseText;
            e.Unsaved = text != e.SavedText;
            e.Mark();
        }
        bool AnyUnsaved { get { foreach (SettingEditor e in Editors.Values) if (e.Unsaved) return true; return false; } }

        // The counts, and the bar with Save. After saving, the page's bar says so, until something else is changed or opened.
        void UpdateBar()
        {
            UpdateCounts();
            int n = 0;
            foreach (SettingEditor e in Editors.Values) if (e.Unsaved) n++;
            UnsavedCount = n;
            if (n > 0 || noteText != "") justSaved = false;
            Button undo = Alone ? CancelButton : UndoButton;
            Note.Text = justSaved ? "The next run uses it."
                      : noteText == "" ? "Nothing changes until you save. The next run uses it."
                      : n > 0 ? noteText + ", not saved yet: Save keeps them, " + undo.Content + " doesn't."
                      : noteText + ": the same as what's saved.";
            Theme.Set(Note, TextBlock.ForegroundProperty, noteText != "" ? "Warning" : "Text2");
            // The keyboard mustn't be left on a button that goes.
            if (n == 0 && Current != null && SaveBar.IsKeyboardFocusWithin) Current.Nav.Focus();
            SaveButton.IsEnabled = n > 0;
            foreach (Button b in new[] { SaveButton, UndoButton, CancelButton }) b.Visibility = !justSaved && (b == SaveButton || b == undo) ? Visibility.Visible : Visibility.Collapsed;
            SaveBar.Visibility = n > 0 || noteText != "" || justSaved ? Visibility.Visible : Visibility.Collapsed;
            Ui.Live(Unsaved, n > 0 ? Ui.Count(n, "unsaved change") : justSaved ? "Saved" : "Nothing to save");
        }

        // In the list: how many settings differ from the defaults, or during a search, how many it found.
        void UpdateCounts()
        {
            foreach (Section s in Sections)
            {
                int n = s.Editors.FindAll(delegate(SettingEditor e) { return searching ? e.Hit : e.Changed; }).Count;
                s.Count.Text = n > 0 ? n + (searching ? " found" : " changed") : "";
                s.Nav.ToolTip = n > 0 && !searching ? "Settings that differ from their default" : null;
                AutomationProperties.SetName(s.Nav, s.Name + (n > 0 ? ", " + s.Count.Text : ""));
            }
        }

        // Every setting to these values, here only: Save keeps them. The bar says note (what was done).
        void SetAll(object values, string note)
        {
            filling = true;
            try { foreach (SettingEditor e in Editors.Values) e.Set(Engine.Get(values, e.Name)); } finally { filling = false; }
            noteText = note;
            LookAll();
        }

        // The changed settings back to what's saved.
        void Discard()
        {
            filling = true;
            try { foreach (SettingEditor e in Editors.Values) if (e.Unsaved) e.Set(e.Saved); } finally { filling = false; }
            noteText = "";
            LookAll();
        }

        // ----- Saving -----

        Task<string> Tell(string text, string buttons, string icon, string yes = null, string no = null, string cancel = null)
        {
            var words = new Dictionary<string, string>();
            if (yes != null) words["Yes"] = yes;
            if (no != null) words["No"] = no;
            if (cancel != null) words["Cancel"] = cancel;
            return Message.Show(IsGone ? null : Window, text, "Settings", buttons, icon, words);
        }

        // The values on the page, or null when some don't fit: then it says which, and goes to the first.
        async Task<OrderedDictionary> Checked()
        {
            var values = new OrderedDictionary(StringComparer.OrdinalIgnoreCase);
            foreach (SettingEditor e in All) if (e.Name != "") values[e.Name] = e.Get();
            object problems = (await Busy(Engine.Call("Get-SettingsPageProblems", "Values", values)))[0];
            var lines = new List<string>();
            string first = null;
            foreach (SettingEditor e in All)
            {
                string why = e.Name == "" ? "" : Engine.Text(problems, e.Name);
                if (why == "") continue;
                first = first ?? e.Name;
                lines.Add("- " + e.Title + ": " + why);
            }
            if (first == null) return values;
            await Tell("Please fix these first:\n\n" + string.Join("\n", lines), "OK", "Warning");
            if (!IsGone) ShowSetting(first);
            return null;
        }

        // Writes settings.local.psd1. True when that worked.
        async Task<bool> SaveFile()
        {
            OrderedDictionary values = await Checked();
            if (values == null) return false;
            var unsaved = new List<string>();
            foreach (SettingEditor e in Editors.Values) if (e.Unsaved) unsaved.Add(e.Name);
            string wrong = null;
            try { fileValues = (await Busy(Engine.Call("Save-SettingsPageValues", "Root", App.Root, "Values", values, "Unsaved", unsaved.ToArray(), "Known", fileValues, "Base", baseValues)))[0]; }
            catch (OperationCanceledException) { throw; }
            catch (Exception e) { wrong = e.Message; }
            if (wrong != null) { await Tell("Couldn't save the settings: " + wrong, "OK", "Error"); return false; }
            WasSaved = true;
            // What the file has now is shown too: also what was added to it meanwhile, or the next Save would take that out.
            filling = true;
            try
            {
                foreach (SettingEditor e in Editors.Values)
                {
                    e.Save(Engine.Get(fileValues, e.Name));
                    if (SettingEditor.Text(e.Get()) != e.SavedText) e.Set(e.Saved);
                }
            }
            finally { filling = false; }
            noteText = "";
            LookAll();
            return true;
        }

        // Saves. A page of the main window stays, so there the rest comes with it: it says so, asks about a changed schedule, and the
        // main window shows what's new. True when it's saved.
        async Task<bool> SavePage()
        {
            if (!await SaveFile()) return false;
            if (Alone) return true;
            justSaved = true;
            UpdateBar();
            await AskSchedule();
            // Not waited for: Save would do nothing on another click meanwhile.
            Task rest = Ui.Run("Settings (saved)", async delegate { await Engine.Call("Update-RunSettings", "Root", App.Root); if (Host != null) Host.ChangedSomething(); });
            return true;
        }

        // Whether it may close: with unsaved changes it asks what to do with them.
        public override async Task<bool> MayClose()
        {
            if (sure || UnsavedCount == 0) return true;
            string answer = await Tell("Save your changes?\n\n" + Ui.Count(UnsavedCount, "setting") + " changed and not saved yet.", "YesNoCancel", "Question", "Save", "Don't save", "Stay");
            if (answer != "Yes") return answer == "No";
            string wrong;
            try { return await SavePage(); }
            catch (OperationCanceledException) { throw; }
            catch (Exception e) { App.WriteError("Settings (closing)", e); wrong = e.Message; }
            await Tell("Couldn't save the settings: " + wrong, "OK", "Error");   // and it stays open, with the changes
            return false;
        }

        // The schedule that's saved, to see whether it changed.
        string Schedule { get { return string.Join(" ", Array.ConvertAll(new[] { "ScheduleDays", "ScheduleTime", "ScheduleWakePC" }, delegate(string n) { return Editors.ContainsKey(n) ? Editors[n].SavedText : ""; })); } }

        // A new schedule only applies once the task is registered again (that needs admin rights): asks, once for each change saved.
        async Task AskSchedule()
        {
            if (Schedule == schedule) return;
            schedule = Schedule;
            bool on = (await Engine.Script("Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue")).Count > 0;
            string question = on ? "The schedule changed. Apply it now? (Windows asks for admin rights.)"
                                 : "Scheduled runs are off. Turn them on with this schedule now? (Windows asks for admin rights.)";
            if (await Tell(question, "YesNo", "Question") != "Yes") return;
            string wrong = null;
            try { await Engine.Call("Update-ScheduleFromSettings", "Root", App.Root); } catch (Exception e) { wrong = e.Message; }
            if (wrong != null) await Tell("Your settings are saved, but the schedule wasn't changed: " + wrong + "\n\nSwitch Scheduled runs off and on again (on the This tool page) to try again.", "OK", "Warning");
        }

        // ----- To and from a file -----

        string File(bool save)
        {
            if (PickFile != null) return PickFile(save);
            Microsoft.Win32.FileDialog d = save ? (Microsoft.Win32.FileDialog)new Microsoft.Win32.SaveFileDialog { FileName = "update-windows-settings-" + Environment.MachineName + ".psd1" } : new Microsoft.Win32.OpenFileDialog();
            d.Filter = "Settings (*.psd1)|*.psd1|All files (*.*)|*.*";
            return d.ShowDialog(Window) == true ? d.FileName : null;
        }

        async Task Export()
        {
            OrderedDictionary values = await Checked();
            if (values == null) return;
            string wrong = null;
            try
            {
                string file = File(true);
                if (file == null) return;
                List<string> names = (await Busy(Engine.Call("Export-SettingsPageValues", "Path", file, "Values", values, "Base", baseValues))).ConvertAll(Engine.Text);
                await Tell("Exported " + Ui.Count(names.Count, "setting that differs", "settings that differ") + " from the defaults to:\n" + file + "\n\nOn the other PC, open the settings and press Import..." +
                    (names.Contains("PushNotifyUrl") ? "\n\nThe address for your phone is in it: keep the file private." : ""), "OK", "Information");
            }
            catch (OperationCanceledException) { throw; }
            catch (Exception e) { wrong = e.Message; }
            if (wrong != null) await Tell("Couldn't export the settings: " + wrong, "OK", "Error");
        }

        async Task Import()
        {
            string wrong = null;
            try
            {
                string file = File(false);
                if (file == null) return;
                object read = (await Busy(Engine.Call("Import-SettingsFile", "Path", file, "MainPath", Path.Combine(App.Root, "settings.psd1"))))[0];
                SetAll(Engine.Get(read, "Values"), "Imported");
                List<string> problems = Engine.List(read, "Problems").ConvertAll(Engine.Text);
                if (problems.Count > 0) await Tell("Imported, except:\n\n- " + string.Join("\n- ", problems), "OK", "Warning");
            }
            catch (OperationCanceledException) { throw; }
            catch (Exception e) { wrong = e.Message; }
            if (wrong != null) await Tell("Couldn't import the settings: " + wrong, "OK", "Error");
        }

        // ----- Cleaning up -----

        // The card of "Clean up now": with how much space that would free, once measured.
        void MakeCleanup(SettingEditor e)
        {
            Cleanup = e.Card = Ui.Card(new CardOptions { Icon = e.Icon, Title = e.Title, Help = e.Help, ButtonText = "Clean up now..." });
            CleanupTotal = Ui.Text("Measuring how much space they take up...", "Caption", "Text");
            CleanupTotal.Margin = new Thickness(0, 6, 0, 0);
            ((StackPanel)Cleanup.Help.Parent).Children.Add(CleanupTotal);
            e.Slot.Child = Cleanup.Root;
            Ui.On(Cleanup.Button, "Settings (cleanup)", (Func<Task>)CleanUp);
            Cleanup.Fact.Text = "Measuring...";
            Task t = Ui.Run("Settings (cleanup size)", (Func<Task>)Measure);
        }

        // In the background: a few seconds.
        async Task Measure()
        {
            List<System.Management.Automation.PSObject> sizes;
            try { sizes = await Engine.Apart("Get-CleanupSizes", Gone, "Settings", fileValues); }
            catch (OperationCanceledException) { throw; }
            catch (Exception e) { App.WriteError("Settings (cleanup size)", e); Cleanup.Fact.Text = CleanupTotal.Text = ""; return; }   // (not known isn't 0)
            if (IsGone) return;
            double free = 0;
            foreach (object s in sizes) free += Engine.Number(s, "Freeable");
            string total = Engine.Text((await Engine.Call("Format-CleanupTotal", "Sizes", sizes.ToArray()))[0]);
            CleanupTotal.Text = total;
            Cleanup.Fact.Text = (App.IsAdmin() ? "Frees about " : "Frees at least ") + Ui.Size(free);   // (some folders are closed to who isn't)
        }

        // A run of the Disk cleanup step only. It reads the saved settings, so offer to save changes first.
        async Task CleanUp()
        {
            if (UnsavedCount > 0)
            {
                string answer = await Tell("Save your changes first? The cleanup uses the saved settings.", "YesNoCancel", "Question", "Save", "Don't save");
                if (answer == "Cancel" || (answer == "Yes" && !await SavePage())) return;
            }
            string question = Engine.Text((await Busy(Engine.Call("Get-SavedCleanupQuestion", "Root", App.Root)))[0]);
            if (await Tell(question, "YesNo", "Warning", "Clean up") == "Yes") App.Start(new[] { "-Window", "Run", "-Only", "\"Disk cleanup\"" });
        }
    }
}
