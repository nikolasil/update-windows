// Which window the program was started for, and showing it: until the last one closes, or for the morning summary until someone is
// back. (Launcher.cs has made this process administrator by then, when what it was started for needs it.)

using System;
using System.Collections.Generic;
using System.Runtime.CompilerServices;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Threading;

namespace UpdateWindowsApp
{
    // What it was started for. (No WPF in here: looked at first.)
    public class Wish
    {
        // "Main" (Key, Pick: what to open there, or null), "Run" (Options), "Progress", "Settings", "Summary", "Do" (Key: an entry
        // without a window of ours), or "Nothing" (a link that isn't one of ours).
        public string Kind, Key;
        public MenuPick Pick;
        public string[] Options = new string[0];
        public string Place;   // "Main": where its window comes, or null (HostWindow.Place)
        public bool Off;   // "Do" with a switch: off instead of on
        // Runs do. The main window doesn't by itself: only for an entry that can't do without, the first time (its choices
        // set up the schedule), and for an account that can't become administrator itself (AsAdmin.SameAccount).
        public bool NeedsAdmin
        {
            get
            {
                if (Kind == "Run") return true;
                if (Kind != "Main" && Kind != "Do") return false;
                return Menu.NeedsAdmin(Key) || !AsAdmin.SameAccount() || (Kind == "Main" && Key == null && HomeReader.FirstStart());
            }
        }

        static bool Is(string a, string b) { return string.Equals(a, b, StringComparison.OrdinalIgnoreCase); }

        // null: something that update.ps1 does. (It sends all of the windows' options here: with one of those it's never null.)
        public static Wish Of(string[] args)
        {
            Wish w = Read(args);
            return w == null && args.Length > 0 && Array.Exists(Windowed, delegate(string o) { return Is(o, args[0]); }) ? new Wish { Kind = "Nothing" } : w;
        }
        static readonly string[] Windowed = { "-Window", "-Menu", "-Settings", "-EditSettings", "-Link", "-MorningSummary" };

        static Wish Read(string[] args)
        {
            if (args.Length == 0) return new Wish { Kind = "Main" };
            if (args.Length == 1)
            {
                if (Is(args[0], "-Menu")) return new Wish { Kind = "Main" };
                if (Is(args[0], "-Settings") || Is(args[0], "-EditSettings")) return new Wish { Kind = "Settings" };
                return Is(args[0], "-MorningSummary") ? new Wish { Kind = "Summary" } : null;
            }
            if (Is(args[0], "-Link"))
            {
                // It comes from outside (a web page can open one): one value, looked at strictly, never more options.
                MenuPick pick;
                string key = args.Length == 2 ? Menu.Link(args[1], out pick) : (pick = null) == null ? null : "";
                return key == null ? new Wish { Kind = "Nothing" } : new Wish { Kind = "Main", Key = key == "dashboard" ? null : key, Pick = pick };
            }
            if (!Is(args[0], "-Window")) return null;
            if (Is(args[1], "Run"))
            {
                var options = new List<string>();
                for (int i = 2; i < args.Length; i++)
                {
                    if (Is(args[i], "-Check")) options.Add("-Check");
                    else if ((Is(args[i], "-Only") || Is(args[i], "-Skip")) && i + 1 < args.Length && !args[i + 1].StartsWith("-")) { options.Add(Is(args[i], "-Only") ? "-Only" : "-Skip"); options.Add(args[++i]); }
                    // (Each has to be one that can be: update.ps1 would pass over the others.)
                    else if (Is(args[i], "-Apps") && i + 1 < args.Length && Array.TrueForAll(args[i + 1].Split(','), Menu.AppId)) { options.Add("-Apps"); options.Add(args[++i]); }
                    else return null;
                }
                return new Wish { Kind = "Run", Options = options.ToArray() };
            }
            if (args.Length == 4 && Is(args[2], "-Pick"))
            {
                // From this program itself, opening again as administrator.
                MenuItem at = Menu.Items.Find(delegate(MenuItem x) { return Is(x.Action, args[1]); });
                MenuPick picked = MenuPick.Unpack(args[3]);
                return at == null || picked == null || !InWindow(at.Key) ? null : new Wish { Kind = "Main", Key = at.Key, Pick = picked };
            }
            if (args.Length > 2) return null;
            if (Is(args[1], "Progress")) return new Wish { Kind = "Progress" };
            if (Is(args[1], "Dashboard")) return new Wish { Kind = "Main" };
            MenuItem item = Menu.Items.Find(delegate(MenuItem x) { return Is(x.Action, args[1]); });
            if (Is(args[1], "Unschedule")) return new Wish { Kind = "Do", Key = "schedule", Off = true };
            if (item == null) return new Wish { Kind = "Do", Key = args[1] };
            return new Wish { Kind = InWindow(item.Key) ? "Main" : "Do", Key = item.Key };
        }

        // The entries that open in the main window: the ones that show a page, and the ones that ask something there first.
        static bool InWindow(string key) { return Array.IndexOf(Menu.FromOutside, key) >= 0 || Array.IndexOf(Menu.AskFirst, key) >= 0; }
    }

    public static class WindowStart
    {
        // Shows it, and ends when it has closed. ready: set once a window is on the screen.
        public static int Run(Wish wish, Func<bool> elsewhere, EventWaitHandle ready)
        {
            // It may wait for days: nothing of the windows is loaded for that.
            return wish.Kind == "Summary" ? MorningSummary.Run() : RunWindows(wish, elsewhere, ready);
        }

        [MethodImpl(MethodImplOptions.NoInlining)]
        static int RunWindows(Wish wish, Func<bool> elsewhere, EventWaitHandle ready)
        {
            HomeReader reader = null;
            Task<HomeData> home = null;
            if (wish.Kind == "Main")
            {
                // Beside everything that has to load for the window.
                reader = new HomeReader();
                home = Task.Run(delegate { return reader.Read(false); });
                // (With few processors it would be in the window's way: then once that is there.)
                if (Environment.ProcessorCount >= 4) Engine.Load();
            }
            return Loop(delegate { return Show(wish, elsewhere, reader, home); }, ready);
        }

        [MethodImpl(MethodImplOptions.NoInlining)]
        static int Loop(Func<Task> what, EventWaitHandle ready)
        {
            Dispatcher d = Dispatcher.CurrentDispatcher;
            SynchronizationContext.SetSynchronizationContext(new DispatcherSynchronizationContext(d));
            // An error in WPF itself would end the program.
            d.UnhandledException += delegate(object from, DispatcherUnhandledExceptionEventArgs e) { if (e.Handled) return; e.Handled = true; App.WriteError("Window", e.Exception); };
            if (ready != null) EventManager.RegisterClassHandler(typeof(Window), FrameworkElement.LoadedEvent, new RoutedEventHandler(delegate(object w, RoutedEventArgs e)
            {
                if (w == e.OriginalSource) d.BeginInvoke(DispatcherPriority.ContextIdle, new Action(delegate { ready.Set(); }));
            }));
            PageWindow.Entry = delegate(string key) { MenuItem i = Menu.Item(key); if (i != null && i.Action != null) App.Start(new[] { "-Window", i.Action }); };
            int code = 0;
            d.BeginInvoke(new Action(async delegate
            {
                Exception wrong = null;
                try { await what(); } catch (OperationCanceledException) { } catch (Exception e) { wrong = e; }
                if (wrong != null)
                {
                    App.WriteError("Window", wrong);
                    code = 1;
                    try { await Message.Show(null, "That didn't work: " + wrong.Message + "\n\nTry it once more. If it keeps happening, install Update Windows again; your settings and reports stay.", App.Name, "OK", "Error"); } catch (Exception) { }
                }
                d.BeginInvokeShutdown(DispatcherPriority.Background);
            }));
            Dispatcher.Run();
            OneWindow.Exit();
            return code;
        }

        // elsewhere: has a main window that is open already show it; false when there is none.
        static async Task Show(Wish wish, Func<bool> elsewhere, HomeReader reader, Task<HomeData> home)
        {
            switch (wish.Kind)
            {
                case "Settings": await SettingsPage.OpenAlone(); return;
                case "Run": await RunWindow.Open(wish.Options); return;
                case "Progress": await RunWindow.Open(null); return;
                case "Do":
                    MenuItem item = Menu.Item(wish.Key);
                    string said = item == null ? "No menu entry '" + wish.Key + "'." : await new MenuActions(null).Do(item, new List<string>(), null, !wish.Off);
                    if (said != null) await Message.Show(null, said);
                    return;
            }
            // The first time: what it does, and a few choices. The window comes after.
            if (wish.Key == null && HomeReader.FirstStart())
            {
                Engine.Load();
                if (!await FirstStartPage.Ask()) return;
                home = Task.Run(delegate { return reader.Read(true); });
            }
            if (!OneWindow.Enter(0) && elsewhere()) return;
            var shell = new Shell(reader);
            shell.PutAt(wish.Place);
            await OpenMain(shell, wish.Key, wish.Pick, home);
        }

        // Its first picture has what Home says, when that is read in a moment.
        public static async Task OpenMain(Shell shell, string key, MenuPick pick, Task<HomeData> home)
        {
            HomeData data = null;
            try { if (home.Wait(400)) data = home.Result; } catch (AggregateException e) { App.WriteError("Menu", e.GetBaseException()); home = null; }
            shell.Prepare(data, key, pick);
            shell.Shown += delegate { OneWindow.Listen(shell); };
            Task closed = shell.Open();
            if (data == null) await Ui.Run("Menu", async delegate { if (home != null) shell.Came(await home); else await shell.Refresh(true); });
            await closed;
        }
    }
}
