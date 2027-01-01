// What the main window's entries do, with their questions and messages. The work itself
// is lib\'s, through Engine.

using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Management.Automation;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Input;

namespace UpdateWindowsApp
{
    public class MenuActions
    {
        // The pages, by their entry's key: null, with pick.Message set, when there's nothing to open.
        public static readonly Dictionary<string, Func<MenuPick, Task<Page>>> Pages = new Dictionary<string, Func<MenuPick, Task<Page>>> {
            { "unused", UnusedAppsPage.Make }, { "undo", UndoPage.Make }, { "compare", ComparePage.Make }, { "reports", AllReportsPage.Make }, { "startup", StartupAppsPage.Make },
            { "pick", PickAppsPage.Make }, { "quiet", QuietPage.Make },
            { "extra", ExtraStepsPage.Make }, { "unmanaged", UnmanagedPage.Make }, { "reinstall", ReinstallPage.Make }, { "logs", LogPage.Make }, { "olddrivers", OldDriversPage.Make },
            { "biggest", BiggestFilesPage.Make }, { "duplicates", DuplicatesPage.Make }, { "restore", RestorePointsPage.Make }, { "settings", SettingsPage.Make } };

        // Starts one of Windows' own programs, or our uninstaller.
        public static Action<string, string> Run = delegate(string file, string arguments) { using (Process.Start(new ProcessStartInfo(App.Program(file), arguments) { UseShellExecute = true })) { } };
        // Runs a command in a page of its own, with its output.
        public static Func<IHost, string, string, string, string, bool, Task<CommandResult>> Commands = CommandPage.Show;
        const string ReleasePage = "https://github.com/nikolasil/update-windows/releases";   // $ReleasePage in lib\helpers\App.ps1

        readonly IHost host;   // null: no main window. Then nothing is done that asks first.
        public DateTime RunStarts { get; private set; }   // until then a run asked for here may still be starting
        public MenuActions(IHost host) { this.host = host; }

        // Set when a new version is being installed: the window has to go.
        public bool Closes { get; private set; }
        // Work that changes the PC and has to end before the program does; or null.
        public Task Must { get; private set; }
        // Whether something else was clicked while a page was being made: then it isn't shown.
        public Func<bool> Passed = delegate { return false; };

        static string Script { get { return Path.Combine(App.Root, "update.ps1"); } }
        static bool Installed { get { return File.Exists(Path.Combine(App.Root, "installed.txt")); } }

        // steps: the ones ticked. on: what a switch was switched to. Gives a message to show, or null.
        public async Task<string> Do(MenuItem item, List<string> steps, MenuPick pick, bool on)
        {
            NewSettings();
            // The window opens again as administrator, at this entry. (The schedule and the folder for your own steps: below, without that.)
            if (host != null && !App.IsAdmin() && Menu.NeedsAdmin(item.Key) && item.Key != "schedule" && item.Key != "ownsteps") { await host.AsAdmin(item.Key, pick); return null; }
            Func<MenuPick, Task<Page>> make;
            if (Pages.TryGetValue(item.Key, out make))
            {
                pick = pick ?? new MenuPick();
                pick.Message = null;
                Page page = await Waiting(make(pick));
                if (page == null) return pick.Message;
                if (Passed()) return null;
                page.Entry = item.Key;
                await (host != null ? host.Show(page) : PageWindow.Show(page));
                return null;
            }
            if (item.Key == "cleanup")
            {
                string question = First(await Waiting(Engine.Script("param($Root) Get-CleanupQuestion (Read-Settings (Join-Path $Root 'settings.psd1') (Get-LocalSettingsPath $Root))", App.Root)));
                if (!await Ask(item, question)) return null;
            }
            if (item.Args != null) { Start(item.Args); return null; }
            switch (item.Key)
            {
                case "only": case "skip":
                    if (steps.Count == 0) return item.Key == "only" ? "Tick the steps to run first. They are on the Update page, under Choose steps." : "Tick the steps to leave out first. They are on the Update page, under Choose steps.";
                    // (A comma in a name isn't one between names, and brackets would be a pattern.)
                    Start(item.Key == "only" ? "-Only" : "-Skip", string.Join(",", steps.ConvertAll(delegate(string s) { return Menu.Pattern(s); }).ToArray()));
                    return null;
                case "progress":
                    if (!Runs.Going()) return "No run is going on.";
                    App.Start(new[] { "-Window", "Progress" });
                    return null;
                case "stop": return await Stop(item);
                case "list": await Command("The steps", "-List", "Looking at which steps would run on this PC. This takes a few seconds.", "Every step, and whether it would run on this PC."); return null;
                case "doctor": await Command("Check this setup", "-Doctor", "Looking at what runs depend on. This takes a few seconds.", "What runs depend on. Lines with LOOK or FIX say what to do."); return null;
                case "newversion": return await NewVersion(item);
                case "whatsnew": App.Open(ReleasePage); HomeReader.VersionSeen(); return null;
                case "schedule":
                    if (!App.IsAdmin())
                    {
                        string other = on ? null : First(await Waiting(Engine.Call("Get-OtherTaskOwner")));
                        if (other != null && !await Ask(item, OthersSchedule(other))) return null;
                        await Change(AsAdmin.Start(new[] { "-Window", on ? "Schedule" : "Unschedule" }, false, null));   // (it says itself what went wrong)
                        return null;
                    }
                    if (on) return First(await Change(Engine.Script("param($Root) if (Test-OtherAccount) { return Get-OtherAccountText }; Update-RunSettings $Root; [void](Register-UpdateTask (Join-Path $Root 'update.ps1') $Run.Settings)", App.Root)));
                    string owner = First(await Waiting(Engine.Call("Get-OtherTaskOwner")));
                    // (Without a window: the one that started this has asked.)
                    if (owner != null && host != null && !await Ask(item, OthersSchedule(owner))) return null;
                    await Change(Engine.Call("Unregister-UpdateTask"));
                    return null;
                case "desktop": case "tray":
                    string which = item.Key == "desktop" ? "Desktop" : "Tray";
                    if (on) return First(await Change(Engine.Script("param($Which, $Root) if (Test-OtherAccount) { return Get-OtherAccountText }; [void](Set-Shortcut $Which $Root)", which, App.Root)));
                    await Change(Engine.Call("Set-Shortcut", "Which", which, "Root", App.Root, "Remove", true));
                    return null;
                case "uninstall": return await Uninstall(item);
                case "report":
                    string report = StatusReader.NewestReport(Path.Combine(App.LogRoot, "Report"));
                    return report != null ? OpenPage(report) : "No reports yet: each run writes one when it finishes. Update everything makes the first.";
                case "history":
                    string history = Path.Combine(App.LogRoot, "History.html");
                    return File.Exists(history) ? OpenPage(history) : "No runs recorded yet: the history starts with the first run that finishes.";
                case "month": return Month();
                case "gaming": return await Gaming(item);
                case "fixupdate": case "fixstore": case "fixprint": return await Repair(item);
                case "cleanups":
                    string record = First(await Waiting(Engine.Script("@(Get-CleanupRecords $Run.LogRoot)[0].Path")));
                    if (record == null) return "No cleanup has been recorded yet. The Disk cleanup step keeps a list of what it removes.";
                    Run("notepad.exe", "\"" + record + "\"");
                    return null;
                case "support":
                    string zip = First(await Waiting(Engine.Script("Export-SupportBundle $Run.LogRoot $Run.Settings")));
                    if (zip == null) return "There are no runs yet: a support bundle holds the last run's logs.";
                    Run("explorer.exe", "/select,\"" + zip + "\"");
                    return null;
                case "ownsteps":
                    if (!App.IsAdmin())
                    {
                        // The folder is the program's, so only an administrator can make it. Once it's there it only opens.
                        string folder = First(await Waiting(Engine.Script("param($Root) $folder = Join-Path $Root $OwnStepsName; if (Test-Path -LiteralPath $folder) { $folder }", App.Root)));
                        if (folder != null) App.Open(folder); else await Waiting(AsAdmin.Start(new[] { "-Window", item.Action }, false, null));
                        return null;
                    }
                    App.Open(First(await Waiting(Engine.Call("New-OwnStepsFolder", "Root", App.Root)))); return null;
                case "clear": return await Clear(item);
            }
            return null;
        }

        static string OthersSchedule(string owner) { return "Switch the scheduled runs off?\n\n" + owner + " set them up, for the whole PC. After this, nobody's do that any more."; }

        // ----- Asking and working -----

        async Task<bool> Ask(MenuItem item, string question)
        {
            if (host == null || question == null) return false;
            return await Message.Show(host.Window, question, App.Name, "YesNo", "Warning", new Dictionary<string, string> { { "Yes", item.Yes } }) == "Yes";
        }

        // Waits with the wait pointer. (The window goes on: what is clicked meanwhile comes after this.)
        static async Task<T> Waiting<T>(Task<T> work)
        {
            if (work.IsCompleted) return await work;
            Mouse.OverrideCursor = Cursors.Wait;
            try { return await work; } finally { Mouse.OverrideCursor = null; }
        }

        // The same for work that has to end before the program does.
        async Task<T> Change<T>(Task<T> work)
        {
            Must = work;
            try { return await Waiting(work); } finally { Must = null; }
        }

        static string First(List<PSObject> found) { string s = found.Count == 0 ? "" : Engine.Text(found[0]); return s == "" ? null : s; }

        // The settings as they are saved now, for what comes next: another window of this program may have saved some.
        static string settings;
        static void NewSettings()
        {
            string now = HomeReader.SettingsStamp();
            if (now == settings) return;
            settings = now;
            Engine.Call("Update-RunSettings", "Root", App.Root).ContinueWith(delegate(Task<List<PSObject>> t) { App.WriteError("Menu", t.Exception.GetBaseException()); }, TaskContinuationOptions.OnlyOnFaulted);
        }

        // A run, in a window of its own that goes on without this one. (Names with blanks: in quotes, as ConvertTo-OptionText does.)
        void Start(params string[] options)
        {
            RunStarts = DateTime.UtcNow.AddSeconds(8);
            var all = new List<string> { "-Window", "Run" };
            foreach (string o in options) all.Add(System.Text.RegularExpressions.Regex.IsMatch(o, @"\A-\w+\z") ? o : "\"" + o.Replace("\"", "").TrimEnd('\\') + "\"");
            App.Start(all.ToArray());
        }

        // One of update.ps1's own lists, in a window.
        Task<CommandResult> Command(string title, string option, string lead, string done) { return Commands(host, title, "& '" + CommandPage.Quoted(Script) + "' " + option, lead, done, true); }

        static string OpenPage(string path) { App.Open(path); return null; }

        // ----- The longer ones -----

        // This month's summary, or the newest there is.
        static string Month()
        {
            string page = null;
            var folder = new DirectoryInfo(Path.Combine(App.LogRoot, "Monthly"));
            if (folder.Exists) foreach (FileInfo f in folder.GetFiles("????-??.html")) if (page == null || string.CompareOrdinal(f.FullName, page) > 0) page = f.FullName;
            return page != null ? OpenPage(page) : "No monthly summary yet: a run writes it.";
        }

        async Task<string> Stop(MenuItem item)
        {
            if (!Runs.Going()) return "No run is going on.";
            RunProgress p = StatusReader.ReadProgress();
            if (!await Ask(item, Words.StopQuestion(p, 0, DateTime.Now))) return null;
            Runs.AskToStop();
            return "Stopping the run. Its window says when it's done; the report lists what was stopped.";
        }

        async Task<string> NewVersion(MenuItem item)
        {
            string now = App.Version();
            PSObject release = null;
            try { release = (await Waiting(Engine.Call("Get-LatestRelease")))[0]; }
            catch (OperationCanceledException) { throw; }
            catch (Exception) { }
            if (release == null) return "Couldn't reach GitHub to look for a new version. Check the internet connection and try again.";
            string version = Engine.Text(release, "Version");
            if (!HomeReader.Newer(version, now)) return "You have the newest version (" + now + ").";
            string news = "", outNow = "Version " + version + " is out; you have " + now + ".";
            if (!Installed) return outNow + " This copy wasn't made by the installer: get the new version with git pull, in " + App.Root;
            if (Engine.Text(release, "Url") == "") return outNow + " Its installer can't be downloaded yet: try again in a few minutes.";
            if (Runs.Going()) return outNow + " A run is going on: try again once it has finished.";
            // Installing it needs an administrator: that window asks whether to.
            if (host != null && !App.IsAdmin()) { await host.AsAdmin(item.Key, null); return null; }

            foreach (PSObject n in Engine.List(release, "News")) news += "\n- " + Engine.Text(n);
            if (news != "") news = "\n\nWhat's new:" + news;
            if (!await Ask(item, outNow + news + "\n\nInstall it now? This window closes, and opens again by itself in about a minute. Your settings and reports stay.")) return null;
            try { await Waiting(Engine.Script("param($Release, $Root) [void](Save-Release $Release $Root)", release, App.Root)); }
            catch (OperationCanceledException) { throw; }
            catch (Exception e) { return "Version " + version + " was not installed: " + e.Message; }
            await Change(Engine.Call("Install-WaitingUpdate", "Root", App.Root, "Open", true));
            Closes = true;
            return null;
        }

        async Task<string> Uninstall(MenuItem item)
        {
            // Installed: Windows' own way, which also removes the program.
            if (Installed) { Run(Path.Combine(App.Root, "unins000.exe"), ""); return null; }
            if (Runs.Going()) return "A run is going on. Remove it once the run has finished.";
            List<PSObject> items = await Waiting(Engine.Call("Get-UninstallItems", "Root", App.Root));
            string list = "Update Windows has nothing set up outside its folder.";
            if (items.Count > 0)
            {
                list = "This removes what Update Windows set up on this PC:\n";
                foreach (PSObject i in items) list += "\n- " + Engine.Text(i, "Label");
                if (!await Ask(item, list + "\n\nIts folder, your settings and the reports stay.")) return null;
                if (Runs.Going()) return "A run is going on. Remove it once the run has finished.";
            }
            string left = "", rest = "To finish, delete its folder: " + App.Root + "\nThe settings and reports are in there too.";
            if (items.Count > 0) foreach (PSObject p in await Change(Engine.Script("param($Items) foreach ($i in $Items) { $problem = Remove-UninstallItem $i; if ($problem) { \"- $($i.Label): $problem\" } }", new object[] { items.ToArray() }))) left += (left == "" ? "" : "\n") + Engine.Text(p);
            if (left != "") return "Removed, except:\n\n" + left + "\n\n" + rest;
            return items.Count > 0 ? "Removed. " + rest : list + " " + rest;
        }

        async Task<string> Gaming(MenuItem item)
        {
            bool there = First(await Waiting(Engine.Script("[bool]@(Get-AppxPackage -AllUsers Microsoft.GamingServices -ErrorAction SilentlyContinue).Count"))) == "True";
            if (!await Ask(item, there ? "Reinstall Gaming Services?\n\nIt's removed and installed again from the Microsoft Store. Xbox app games stay installed; close them first."
                : "Install Gaming Services?\n\nIt isn't installed. The Xbox app's games need it; it comes from the Microsoft Store.")) return null;
            if (!there)
            {
                await Commands(host, "Installing Gaming Services", First(await Engine.Call("Get-GamingServicesRepairCommand", "Install", true)), "Installing it from the Microsoft Store.", "Gaming Services is installed. Restart the PC now.", false);
                return null;
            }
            await Change(Engine.Call("New-SafetyRestorePoint", "What", "repairing Gaming Services"));
            CommandResult r = await Commands(host, "Repairing Gaming Services", First(await Engine.Call("Get-GamingServicesRepairCommand")), "Removing it and installing it again from the Microsoft Store.", "Gaming Services is installed again. Restart the PC now.", false);
            if (r.GoesOn) return "The repair goes on by itself. Give it a few minutes, then restart the PC.";
            return r.Well ? null : "That didn't finish. If Gaming Services is gone now, press Repair again to install it.";
        }

        // The other repairs (Get-RepairCommand in lib\WindowData.ps1).
        async Task<string> Repair(MenuItem item)
        {
            if (Runs.Going()) return "A run is going on. Repair this once it has finished.";
            string what = item.Key.Substring(3), question, lead, done;
            switch (what)
            {
                case "update":
                    if (First(await Waiting(Engine.Call("Test-RestartPending"))) == "True") return "Windows is waiting for a restart to finish what it's installing, so nothing was changed. Restart the PC first: that alone often helps. If updates are still stuck after that, come back here.";
                    question = "Repair Windows Update?\n\nThis throws away what it has downloaded and its own list of updates, and Windows looks for updates again. What is installed stays installed, but the update history in Windows' Settings starts empty. Don't do it while Windows is installing something.";
                    lead = "Emptying what Windows Update has downloaded. This takes a minute or two."; done = "Windows Update starts afresh. Open it in Windows' Settings in a few minutes to see how it goes.";
                    break;
                case "store":
                    if (First(await Waiting(Engine.Call("Test-OtherAccount"))) == "True") return "You opened this with another account's password, so it would repair the Store of that account. Sign in to Windows with an administrator's account to repair it there.";
                    question = "Repair the Microsoft Store?\n\nIt closes, is set up again and its cache is emptied. Your apps stay, and you stay signed in. The Store opens when it's done.";
                    lead = "Setting up the Microsoft Store again. This takes a minute or two."; done = "The Store is set up again.";
                    break;
                default:
                    question = "Repair printing?\n\nEverything that is waiting to be printed, on every printer, is thrown away: print it again afterwards. Your printers stay.";
                    lead = "Throwing away what is waiting to be printed."; done = "Printing has started again. Print something to see if it works; if not, switch the printer off and on.";
                    break;
            }
            if (!await Ask(item, question)) return null;
            if (Runs.Going()) return "A run is going on. Repair this once it has finished.";   // one that began meanwhile
            CommandResult r = await Commands(host, item.Label, First(await Engine.Call("Get-RepairCommand", "What", what)), lead, done, false);
            return r.GoesOn ? "The repair goes on by itself. Give it a few minutes." : null;   // (what went wrong is on its page)
        }

        async Task<string> Clear(MenuItem item)
        {
            if (Runs.Going()) return "A run is going on. Clear the runs once it has finished.";
            string size = First(await Waiting(Engine.Script("$items = @(Get-RunDataItems $Run.LogRoot); if ($items.Count) { Format-Size (Get-RunDataSize $items) }")));
            if (size == null) return "There are no runs to clear.";
            if (!await Ask(item, "Move every run's report and logs, the history and its charts (" + size + ") to the Recycle Bin?\n\nYou can restore them from there until it is emptied. The driver backups are kept, and so is what the checks compare with next time.")) return null;
            if (Runs.Going()) return "A run is going on. Clear the runs once it has finished.";   // one that began meanwhile
            // (The mark: not as on a new PC.)
            string failed = First(await Change(Engine.Script("param($Root) $failed = Clear-RunData @(Get-RunDataItems $Run.LogRoot); Save-FirstStartMark $Root; $failed", App.Root)));
            return failed != null && failed != "0" ? "Moved to the Recycle Bin, except " + failed + " item(s) in use." : "All runs and the history are in the Recycle Bin; restore them from there if you need them.";
        }
    }
}
