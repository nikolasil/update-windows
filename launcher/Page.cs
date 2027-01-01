// What a window shows: a Page, over the page of the main window it was opened from or alone in a window of its own.
//
//   class LogsPage : TextPage {
//     public LogsPage() : base("Step logs") { ... Ui.On(again, "Step logs", async delegate { ... }); }
//     public override async Task Opened() { Fill(await Busy(Engine.Call("Get-StepLogs", ...))); }    // drawn first, then filled
//   }
//   await Host.Show(new LogsPage());      // from a page: ends when that one has closed
//   await PageWindow.Show(new LogsPage()); // alone
//
// The main window is a HostWindow too: it gives the PageStack a panel, and gets the keys, the closing and all of the rest from here.

using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Globalization;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;

namespace UpdateWindowsApp
{
    // The window a page is in.
    public interface IHost
    {
        Window Window { get; }
        Task Show(Page page);             // ends when the page has closed
        Task<bool> CloseViews();          // goes back from every page; false: one stays
        void Invoke(string key);          // does an entry of the main window
        void ChangedSomething();          // what the main window says may be different now
        // Has Windows ask for administrator rights, and opens the window again with them, at this entry. False: the answer was No,
        // and this window stays; true: this one has closed.
        Task<bool> AsAdmin(string key, MenuPick pick);
    }

    public abstract class Page
    {
        public string Title;                                                    // "Unused apps"
        public double Width = 860, Height = 560, MinWidth = 560, MinHeight = 360;   // alone in a window
        public FrameworkElement Root;                                           // what's in it: set it before it's shown
        public string Entry;                                                    // the main window's entry (its key) that opened it
        public bool Stays;                                                      // can't be closed now
        // The buttons at the bottom right, and the one that only closes: in the main window, where there's a way back at the top,
        // that one goes, and a bar with nothing else in it too.
        public System.Windows.Controls.Panel Bar;
        public Button CloseButton;

        protected Page(string title) { Theme.Prepare(); Title = title; gone = goneSource.Token; }
        protected Page() : this("") { }

        // Null before it's shown. Alone: in a window of its own.
        public IHost Host { get; internal set; }
        public bool Alone { get; internal set; }
        public Window Window { get { return Host == null ? null : Host.Window; } }   // for a file dialog

        // ----- What a page may have of its own -----

        // It's drawn: fill it here. An error is written down and said.
        public virtual Task Opened() { return Done; }
        // False: it stays (it has asked about unsaved changes, say).
        public virtual Task<bool> MayClose() { return Task.FromResult(true); }
        // It's gone, whatever closed it: let go of what it holds. (Every's timers stop by themselves.)
        public virtual void Closed() { }
        // A key anywhere in it, before the control gets it. True: used.
        public virtual bool Key(KeyEventArgs e) { return false; }
        // Esc that no control had a use for. True: used (it ended a search); false: the page closes.
        public virtual bool Escape() { return false; }
        // How wide it is now.
        public virtual void Resized(double width) { }
        // Where the keyboard starts; null: at the first thing in it.
        public virtual UIElement FirstFocus { get; set; }
        public virtual string WindowTitle { get { return string.IsNullOrEmpty(Title) ? App.Name : App.Name + " - " + char.ToLowerInvariant(Title[0]) + Title.Substring(1); } }

        // ----- Closing -----

        protected static readonly Task Done = Task.FromResult(0);
        readonly CancellationTokenSource goneSource = new CancellationTokenSource();
        readonly CancellationToken gone;
        readonly TaskCompletionSource<bool> left = new TaskCompletionSource<bool>();
        readonly TaskCompletionSource<bool> ended = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        readonly List<DispatcherTimer> timers = new List<DispatcherTimer>();
        internal PageStack Stack;
        internal Border Place;
        internal IInputElement Before;   // what had the keyboard when it opened

        public CancellationToken Gone { get { return gone; } }
        public bool IsGone { get; private set; }
        internal Task Ended { get { return ended.Task; } }
        // Opened's work, once it was drawn.
        public Task Filled { get; internal set; }

        // Closes it as the way back does: MayClose is asked.
        public void Close() { if (Stack != null && !IsGone) Stack.Leave(this); }

        internal void End()
        {
            if (IsGone) return;
            IsGone = true;
            foreach (DispatcherTimer t in timers) t.Stop();
            timers.Clear();
            Ui.Try(Title, goneSource.Cancel);   // (what was registered with it runs here)
            Ui.Try(Title, Closed);
            Before = null;
            left.TrySetResult(true);
            ended.TrySetResult(true);
        }

        // For a button whose work needs an administrator. True: go on. False: Windows was asked, and either the window has opened
        // again at this page, with pick ticked, or the answer was No.
        protected async Task<bool> MayChange(MenuPick pick)
        {
            if (App.IsAdmin() || Host == null || Entry == null) return true;
            pick.Again = true;
            await Host.AsAdmin(Entry, pick);
            return false;
        }

        // Asks once what to do with changes that aren't applied yet, for MayClose. apply: false when that didn't work.
        public async Task<bool> ConfirmClose(int changes, Func<Task<bool>> apply)
        {
            if (changes == 0) return true;
            string answer = await Ask("Apply your changes?\n\n" + Ui.Count(changes, "change") + " not applied yet.", "Apply", "Don't apply", "Cancel");
            return answer == "Yes" ? await apply() : answer == "No";
        }

        // ----- Work -----

        int busy;
        IInputElement busyFocus;

        // Waits for work with the page switched off and the wait pointer over it; the rest of the main window goes on working, and
        // the page can be closed meanwhile. Then what called this ends at once (an OperationCanceledException, which Ui.On and
        // Ui.Run know): nothing is done with half an answer. Have the work stop with Gone if it can.
        public async Task<T> Busy<T>(Task<T> work)
        {
            if (!IsGone && work.IsCompleted) return await work;
            if (!IsGone)
            {
                BusyOn();
                try { await Task.WhenAny(work, left.Task); } finally { BusyOff(); }
            }
            if (!IsGone) return await work;
            // Its error isn't lost, though nobody waits for it any more.
            string title = Title;
            Task forget = work.ContinueWith(delegate(Task<T> t) { if (!(t.Exception.GetBaseException() is OperationCanceledException)) App.WriteError(title + " (left)", t.Exception.GetBaseException()); }, TaskContinuationOptions.OnlyOnFaulted);
            throw new OperationCanceledException();
        }
        public Task Busy(Task work) { return Busy(Result(work)); }
        // Several things in a row, without coming back to life in between.
        public Task Busy(Func<Task> work) { return Busy(Result(work())); }
        public Task<T> Busy<T>(Func<Task<T>> work) { return Busy(work()); }
        static async Task<bool> Result(Task work) { await work; return true; }
        public bool IsBusy { get { return busy > 0; } }

        void BusyOn()
        {
            if (busy++ > 0 || Place == null) return;
            // The keyboard waits at the way back.
            busyFocus = null;
            if (Holds(Place, Focused))
            {
                busyFocus = Focused;
                if (Stack.WaitAt != null && !Alone) Stack.WaitAt.Focus();
            }
            Place.Cursor = Cursors.Wait;
            Root.IsEnabled = false;
        }

        void BusyOff()
        {
            if (--busy > 0 || Place == null) return;
            Place.Cursor = null;
            Root.IsEnabled = true;
            IInputElement was = busyFocus;
            busyFocus = null;
            if (was == null || IsGone) return;
            var now = Focused as UIElement;
            // It went elsewhere meanwhile.
            if (now != null && now != Stack.WaitAt && !(now is Window) && now != was && now.IsVisible && now.IsEnabled) return;
            if (Usable(was)) was.Focus(); else if (Usable(FirstFocus)) FirstFocus.Focus();
        }

        IInputElement Focused { get { return FocusManager.GetFocusedElement(Window); } }
        internal static bool Usable(object control) { var u = control as UIElement; return u != null && u.IsVisible && u.IsEnabled; }
        internal static bool Holds(Visual place, object control) { var v = control as Visual; return v != null && (v == place || place.IsAncestorOf(v)); }

        // Does what every so many seconds while the page is there, not again before the last time has ended.
        public DispatcherTimer Every(double seconds, string where, Func<Task> what)
        {
            var timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(seconds) };
            bool going = false;
            timer.Tick += async delegate
            {
                if (going || IsGone) return;
                going = true;
                try { await Ui.Run(where, what); } finally { going = false; }
            };
            if (IsGone) return timer;
            timers.Add(timer);
            timer.Start();
            return timer;
        }

        // ----- Asking and saying -----

        // Gives "Yes", "No" or "Cancel", whatever the buttons say. Two buttons (the second, no, says Cancel) or with cancel three.
        // With the icon "Warning" Enter gives the safe answer.
        public Task<string> Ask(string text, string yes = "Yes", string no = null, string cancel = null, string icon = "Question")
        {
            bool three = !string.IsNullOrEmpty(cancel);
            var words = new Dictionary<string, string> { { "Yes", yes }, { "No", !string.IsNullOrEmpty(no) ? no : three ? "No" : "Cancel" }, { "Cancel", cancel } };
            return Message.Show(Window, text, App.Name, three ? "YesNoCancel" : "YesNo", icon, words);
        }
        public Task Say(string text, string icon = "Information") { return Message.Show(Window, text, App.Name, "OK", icon); }

        // ----- The bar at the bottom -----

        // A button there, before Close.
        public Button AddButton(string text, bool accent = false)
        {
            Button b = Ui.Button(text, accent ? "AccentButton" : null);
            b.Margin = new Thickness(8, 0, 0, 0); b.MinWidth = 88;
            Bar.Children.Insert(CloseButton != null && Bar.Children.Contains(CloseButton) ? Bar.Children.IndexOf(CloseButton) : Bar.Children.Count, b);
            ShowBar();
            return b;
        }
        protected void AddClose() { CloseButton = AddButton("Close"); CloseButton.IsCancel = true; }

        internal void ShowBar()
        {
            if (Bar == null || Host == null || Alone) return;
            if (CloseButton != null) { CloseButton.IsCancel = false; if ("Close".Equals(CloseButton.Content)) CloseButton.Visibility = Visibility.Collapsed; }
            bool any = false;
            foreach (UIElement c in Bar.Children) if (c.Visibility != Visibility.Collapsed) any = true;
            DependencyObject around = Bar;
            while (around != null && !(around is Border)) around = LogicalTreeHelper.GetParent(around);
            if (around != null) ((Border)around).Visibility = any ? Visibility.Visible : Visibility.Collapsed;
        }
    }

    // What list and text pages have in common: a title, a line under it, a row to filter with, and a bar with a text and buttons.
    public abstract class BarPage : Page
    {
        public TextBlock Head, Summary, Count;
        public WrapPanel Filters;

        protected BarPage(string title, double width, double height) : base(title) { Width = width; Height = height; }

        protected void Build(string xaml)
        {
            Root = (FrameworkElement)Ui.Load(xaml);
            Head = Part<TextBlock>("Head"); Summary = Part<TextBlock>("Summary"); Count = Part<TextBlock>("Count");
            Filters = Part<WrapPanel>("Filters"); Bar = Part<System.Windows.Controls.Panel>("Bar");
            Head.Text = Title;
            Ui.Level(Head, 1);
            AddClose();
        }
        protected T Part<T>(string name) where T : class { return Ui.Find<T>(Root, name); }

        // A control in the row above, after a word of what it is ("" for none).
        public void AddFilter(string label, FrameworkElement control)
        {
            var box = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 0, 16, 4) };
            if (!string.IsNullOrEmpty(label))
            {
                TextBlock word = Ui.Text(label);
                word.VerticalAlignment = VerticalAlignment.Center; word.Margin = new Thickness(0, 0, 8, 0);
                box.Children.Add(word);
            }
            control.VerticalAlignment = VerticalAlignment.Center;
            box.Children.Add(control);
            Filters.Margin = new Thickness(0, 12, 0, 0);
            Filters.Children.Add(box);
        }
    }

    // The pages open over one another in a panel of a window, the newest on top (HostWindow has one).
    public class PageStack
    {
        readonly IHost host;
        readonly System.Windows.Controls.Panel area;
        readonly List<Page> pages = new List<Page>();
        bool closing;

        // Another one is shown now, or none (Top is null): the way back, and what's under them, have to follow.
        public event Action Changed;
        // The way back: the keyboard waits there while a page is busy.
        public UIElement WaitAt;
        // After a page: where the keyboard goes when what opened it isn't there any more, or is off; and when that's nothing.
        public Func<Page, UIElement> BackTo;
        public UIElement Rest;
        // The window closes: no page opens any more.
        public bool Leaving { get; internal set; }
        internal bool Alone;
        internal Action<Page> Leave;

        public PageStack(IHost host, System.Windows.Controls.Panel area)
        {
            this.host = host; this.area = area;
            Leave = delegate(Page p) { Task t = Close(p); };
        }

        public Page Top { get { return pages.Count == 0 ? null : pages[pages.Count - 1]; } }
        // The one that p was opened from; null: the window's own page.
        public Page Under(Page p) { int i = pages.IndexOf(p); return i > 0 ? pages[i - 1] : null; }
        public int Count { get { return pages.Count; } }

        // Opens it on top; ends when it has closed.
        public Task Show(Page page)
        {
            if (page.Stack != null) throw new InvalidOperationException("A page is shown once: make a new one.");
            if (Leaving) { page.End(); return page.Ended; }   // nobody could close it
            Window window = host.Window;
            page.Stack = this; page.Host = host; page.Alone = Alone;
            page.Before = FocusManager.GetFocusedElement(window);
            var place = page.Place = new Border { Child = page.Root };
            page.ShowBar();
            place.SizeChanged += delegate { Ui.Try(page.Title, delegate { page.Resized(place.ActualWidth); }); };
            // A click on a button with IsCancel: it closes the page, never the window that it's in.
            // (WPF only does that in a window shown with ShowDialog: here it's said to be possible.)
            CommandManager.AddPreviewCanExecuteHandler(place, delegate(object sender, CanExecuteRoutedEventArgs e) { if (Cancels(e.Command)) e.CanExecute = e.Handled = true; });
            CommandManager.AddPreviewExecutedHandler(place, delegate(object sender, ExecutedRoutedEventArgs e) { if (Cancels(e.Command)) { e.Handled = true; page.Close(); } });
            if (!Alone)
            {
                // The second click of a double click on what opened it isn't meant for what is there now: none counts for a moment.
                place.IsHitTestVisible = false;
                var soon = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(300) };
                soon.Tick += delegate { soon.Stop(); place.IsHitTestVisible = true; };
                soon.Start();
            }
            if (Top != null) Top.Place.Visibility = Visibility.Collapsed;
            pages.Add(page);
            area.Children.Add(place);
            Tell();
            WhenDrawn(window, delegate { Drawn(page); });
            return page.Ended;
        }

        static bool Cancels(ICommand command) { var c = command as RoutedCommand; return c != null && c.Name == "DialogCancel" && c.OwnerType == typeof(Window); }

        // Once the window is on the screen with what's in it now.
        static void WhenDrawn(Window window, Action what)
        {
            Action soon = delegate { window.Dispatcher.BeginInvoke(DispatcherPriority.ContextIdle, what); };
            if (window.IsVisible) { soon(); return; }
            EventHandler once = null;
            once = delegate { window.ContentRendered -= once; soon(); };
            window.ContentRendered += once;
        }

        void Drawn(Page page)
        {
            if (page.IsGone) return;
            if (page == Top) Focus(page.FirstFocus, page.Place);
            page.Filled = Ui.Run(page.Title, page.Opened, page.Place, "That didn't work: {0}\n\nTry it once more. If it keeps happening, Check this setup (on the This tool page) may say why.");
        }

        void Tell() { if (Changed != null) Ui.Try("Page", Changed); }

        // The keyboard to control, or to the first thing in place when it can't be there. Also while another program is in
        // front: then it's there once the window is again.
        void Focus(object control, UIElement place)
        {
            var to = Page.Usable(control) ? (UIElement)control : null;
            FocusManager.SetFocusedElement(host.Window, to);
            if (to != null) to.Focus(); else if (place != null) place.MoveFocus(new TraversalRequest(FocusNavigationDirection.First));
        }

        // Closes one page, when it may; one at a time.
        public async Task<bool> Close(Page page) { return await Close(page, false); }

        async Task<bool> Close(Page page, bool last)
        {
            if (page.IsGone) return true;
            if (closing || page.Stays) return false;
            closing = true;
            bool may = true;
            // (An error in there is written down, and doesn't keep the window open for ever.)
            try { may = await page.MayClose(); }
            catch (OperationCanceledException) { may = false; }
            catch (Exception e) { App.WriteError(page.Title + " (closing)", e); }
            finally { closing = false; }
            if (page.IsGone) return true;
            if (!may || page.Stays) return false;
            End(page, last);
            return true;
        }

        void End(Page page, bool last)
        {
            bool top = page == Top;
            object was = page.Before;
            pages.Remove(page);
            if (last) { Leaving = true; page.End(); return; }   // it stays in sight until the window goes
            area.Children.Remove(page.Place);
            if (Top != null) Top.Place.Visibility = Visibility.Visible;
            page.End();
            Tell();
            if (!top) return;
            // The keyboard back to what opened it. Somewhere else by now (the search, or another page's name): it stays there.
            var now = FocusManager.GetFocusedElement(host.Window) as UIElement;
            if (now != null && now != was && !(now is Window) && now.IsVisible && now != WaitAt && !Page.Holds(area, now)) return;
            if (!Page.Usable(was) && BackTo != null) was = BackTo(page);
            Focus(was, Top != null ? Top.Place : Rest);
        }

        // Goes back from every page, the one on top first; false: one stays, or a question is open. leaving: the window closes then.
        public async Task<bool> CloseAll(bool leaving = false)
        {
            if (Ui.Asking(host.Window)) return false;
            while (Top != null) if (!await Close(Top, leaving && pages.Count == 1)) return false;
            if (leaving) Leaving = true;
            return true;
        }

        // The window is gone already.
        internal void EndAll()
        {
            Leaving = true;
            while (Top != null) { Page p = Top; pages.Remove(p); p.End(); }
        }
    }

    // A window with pages: the closing (asks, says "Closing...", goes) and the keys. The main window derives from it, fills Window,
    // and sets Pages to a new PageStack(this, a panel in there).
    public class HostWindow : IHost
    {
        public Window Window { get; private set; }
        public PageStack Pages { get; set; }
        // It closes: nothing opens any more.
        public bool Leaving { get { return Pages != null && Pages.Leaving; } }
        Task<bool> closing;
        bool sure, closed;

        public HostWindow(string title, bool? dark, double width, double height, double minWidth = 560, double minHeight = 360)
        {
            Window = Theme.NewWindow(title, dark, width, height, minWidth, minHeight);
            Window.Closing += delegate(object sender, CancelEventArgs e)
            {
                if (sure || !Window.IsVisible) return;
                e.Cancel = true;
                // (Not in here: a window can't be closed while it's closing.)
                if (closing == null) Window.Dispatcher.BeginInvoke(new Action(delegate { Task t = TryClose(); }));
            };
            Window.Closed += delegate { closed = true; if (Pages != null) Pages.EndAll(); };
            Window.PreviewKeyDown += delegate(object sender, KeyEventArgs e) { Ui.Try("Window (keys)", delegate { Before(e); }); };
            Window.KeyDown += delegate(object sender, KeyEventArgs e) { Ui.Try("Window (keys)", delegate { After(e); }); };
            Window.PreviewMouseDown += delegate(object sender, MouseButtonEventArgs e) { if (e.ChangedButton == MouseButton.XButton1 && CanGoBack) { e.Handled = true; GoBack(); } };
        }

        // Shows it; ends when it's closed.
        public Task Open(Window owner = null) { return Ui.Show(Window, owner); }

        public virtual Task Show(Page page) { return Pages.Show(page); }
        public virtual Task<bool> CloseViews() { return Pages.CloseAll(); }
        public virtual void Invoke(string key) { }
        public virtual void ChangedSomething() { }

        // ----- Keys -----

        bool CanGoBack { get { return Pages != null && Pages.Top != null && !Pages.Alone && !Leaving; } }
        public void GoBack() { if (Pages.Top != null) Pages.Top.Close(); }

        // For the window itself: a key that the page on top had no use for, before the control in it gets it. True: used.
        protected virtual bool Key(KeyEventArgs e) { return false; }
        // A key that no control had a use for.
        protected virtual bool KeyAfter(KeyEventArgs e) { return false; }
        // Whether the page gets the keys now (not while the main window's search has the keyboard).
        protected virtual bool PageHasKeys { get { return true; } }

        void Before(KeyEventArgs e)
        {
            if (Pages == null || Leaving) return;
            // Alt+Left (Alt makes it a system key), or a keyboard's own back key.
            if (CanGoBack && (e.Key == System.Windows.Input.Key.BrowserBack || (e.Key == System.Windows.Input.Key.System && e.SystemKey == System.Windows.Input.Key.Left))) { e.Handled = true; GoBack(); return; }
            if (Pages.Top != null && PageHasKeys && Pages.Top.Key(e)) e.Handled = true;
            if (!e.Handled && Key(e)) e.Handled = true;
        }

        void After(KeyEventArgs e)
        {
            if (Pages == null || Leaving) return;
            // Not before what's in it had the key: an open list closes on Esc.
            if (e.Key == System.Windows.Input.Key.Escape && Pages.Top != null) { e.Handled = true; if (!Pages.Top.Escape()) Pages.Top.Close(); return; }
            if (KeyAfter(e)) e.Handled = true;
        }

        // ----- As administrator -----

        public virtual async Task<bool> AsAdmin(string key, MenuPick pick)
        {
            object content = Window.Content;
            IInputElement at = FocusManager.GetFocusedElement(Window);
            // The other one is the main window from then on.
            bool main = OneWindow.Mine, opened = false;
            string wrong = null;
            OneWindow.Exit();
            Window.IsEnabled = false;
            try { opened = await UpdateWindowsApp.AsAdmin.Start(UpdateWindowsApp.AsAdmin.Options(Menu.Item(key), pick, Place()), true, delegate { if (!closed) Window.Content = Ui.Waiting("Opening again as administrator..."); }); }
            catch (Exception e) { App.WriteError("As administrator", e); wrong = e.Message; }
            if (opened || closed)
            {
                // (Nothing asks about changes here: the other window has them.)
                sure = true;
                if (!closed) Window.Close();
                return true;
            }
            if (main) OneWindow.Enter(0);
            Window.Content = content;
            Window.IsEnabled = true;
            if (at != null) at.Focus();
            if (wrong != null) await Message.Show(Window, "Update Windows couldn't open as administrator: " + wrong, App.Name, "OK", "Error");
            return false;
        }

        // ----- Closing -----

        // Where it is, as one word for a command line (-Place): left, top, width, height, and whether it's as big as the screen.
        public string Place()
        {
            Rect r = Window.RestoreBounds;
            if (r.IsEmpty) return null;
            return string.Join(",", Array.ConvertAll(new[] { r.Left, r.Top, r.Width, r.Height }, delegate(double n) { return Math.Round(n).ToString(CultureInfo.InvariantCulture); })) + (Window.WindowState == WindowState.Maximized ? ",max" : "");
        }

        // Opens it there, when that is still on a screen. Before it's shown.
        public void PutAt(string place)
        {
            Match m = Regex.Match(place ?? "", @"\A(-?\d{1,5}),(-?\d{1,5}),(\d{1,5}),(\d{1,5})(,max)?\z");
            if (!m.Success) return;
            double[] n = new double[4];
            for (int i = 0; i < 4; i++) n[i] = int.Parse(m.Groups[i + 1].Value, CultureInfo.InvariantCulture);
            // Enough of its title bar to take hold of.
            var screens = new Rect(SystemParameters.VirtualScreenLeft, SystemParameters.VirtualScreenTop, SystemParameters.VirtualScreenWidth, SystemParameters.VirtualScreenHeight);
            Rect seen = Rect.Intersect(screens, new Rect(n[0], n[1], n[2], 30));
            if (seen.IsEmpty || seen.Width < 100 || seen.Height < 20) return;
            Window.Left = n[0]; Window.Top = n[1]; Window.Width = Math.Max(Window.MinWidth, n[2]); Window.Height = Math.Max(Window.MinHeight, n[3]);
            if (m.Groups[5].Success) Window.WindowState = WindowState.Maximized;
        }

        // Closes it, when every page may; false: it stays.
        public Task<bool> TryClose()
        {
            if (closed) return Task.FromResult(true);
            if (closing != null) return closing;
            if (Ui.Asking(Window)) return Task.FromResult(false);
            Task<bool> now = closing = Go();
            if (now.IsCompleted) closing = null;
            return now;
        }

        // Asked before its pages are.
        protected virtual Task<bool> MayClose() { return Task.FromResult(true); }

        async Task<bool> Go()
        {
            try
            {
                if (Pages != null)
                {
                    if (!await MayCloseFirst() || !await Pages.CloseAll(true)) return false;
                }
                try { await Farewell(); } catch (Exception e) { App.WriteError("Window (closing)", e); }
                sure = true;
                if (!closed) Window.Close();
                return true;
            }
            finally { closing = null; }
        }

        async Task<bool> MayCloseFirst()
        {
            try { return await MayClose(); }
            catch (Exception e) { App.WriteError("Window (closing)", e); return true; }
        }

        // Says at once, for a moment, that it closes. Not when animations are off in Windows' settings.
        async Task Farewell()
        {
            if (closed || !Window.IsVisible || Window.WindowState == WindowState.Minimized || !SystemParameters.ClientAreaAnimation || Quick) return;
            Window.Content = Ui.Waiting("Closing...");
            await Task.Delay(400);
        }
        // For the tests: without that.
        public static bool Quick;
    }

    // One page alone in a window. What it opens gets a window over it.
    public class PageWindow : HostWindow
    {
        public Page Page { get; private set; }
        // What Invoke does without a main window: Shell or the program sets it.
        public static Action<string> Entry;

        public PageWindow(Page page, bool? dark = null) : base(page.WindowTitle, dark, page.Width, page.Height, page.MinWidth, page.MinHeight)
        {
            Page = page;
            var area = new Grid();
            Window.Content = area;
            Pages = new PageStack(this, area) { Alone = true };
            Pages.Leave = delegate { if (Window.IsVisible) { Task t = TryClose(); } else { Task t = Pages.Close(page); } };
            Pages.Show(page);
        }

        public static Task Show(Page page, Window owner = null, bool? dark = null) { return new PageWindow(page, dark).Open(owner); }

        public override Task Show(Page page) { return Leaving ? Task.FromResult(0) : Show(page, Window); }
        public override Task<bool> CloseViews() { return TryClose(); }
        public override void Invoke(string key) { if (Entry != null) Entry(key); }
    }
}
