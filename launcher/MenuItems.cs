// The entries of the main window, its pages, and what may be asked for from outside. (Nothing of WPF: the program looks here
// before it loads that.)

using System;
using System.Collections.Generic;
using System.Text.RegularExpressions;

namespace UpdateWindowsApp
{
    // An entry: Label and Help, and what it does: Args for update.ps1's run, or an Action (MenuActions). The labels of switches say
    // what a click will do. Where the window shows it: Page, and as a card there: Group (the heading above it), Icon, Title and at
    // its right Button (that text; Accent: the page's main one), Switch, or else an arrow. The ones without an icon have places of
    // their own. Yes: the button that says yes to its question.
    public class MenuItem
    {
        public string Key, Page, Group, Title, Label, Help, Button, Yes, Action;
        public string[] Args;
        public char Icon;
        public bool Accent, Switch;
        // Whether a click on a search result opens the entry itself, instead of the page it's on.
        public bool Opens { get { return Key == "settings" || (Icon != '\0' && Button == null && !Switch); } }
    }

    // A page: Lead is the line under its title. Home has none: it says how the PC is.
    public class MenuPage { public string Name, Lead; public char Icon; }

    public static class Menu
    {
        // A step's name as -Only and -Skip take it.
        public static string Pattern(string step) { return step.Replace(',', '?').Replace('[', '?').Replace(']', '?'); }

        // Whether this can be a winget id, as -Apps takes them (Test-AppId in lib\StepHelpers.ps1).
        public static bool AppId(string id) { return Regex.IsMatch(id ?? "", @"\A[^\s\\/:*?""<>|,'\x00-\x1f-][^\s\\/:*?""<>|,'\x00-\x1f]{0,254}\z"); }

        public const string Measuring = "Measuring how much space they take up...";

        public static readonly List<MenuItem> Items = Make(false, false, false);

        // cleanupTotal: how much space what the cleanup cleans takes up.
        public static List<MenuItem> Make(bool scheduled, bool desktop, bool tray, string cleanupTotal = Measuring)
        {
            var schedule = new MenuItem { Key = "schedule", Page = "This tool", Group = "Update Windows", Icon = '\uE787', Title = "Scheduled runs", Switch = true };
            if (scheduled) { schedule.Label = "Turn the scheduled runs off"; schedule.Action = "Unschedule"; schedule.Help = "Stop updating by itself (the settings keep the schedule for later)."; }
            else { schedule.Label = "Turn the scheduled runs on"; schedule.Action = "Schedule"; schedule.Help = "Update by itself on the days and time in the settings (Schedule)."; }
            var icon = new MenuItem { Key = "desktop", Page = "This tool", Group = "Update Windows", Icon = '\uE8FC', Title = "Desktop shortcut", Switch = true };
            if (desktop) { icon.Label = "Remove the desktop shortcut"; icon.Action = "NoDesktop"; icon.Help = "Takes 'Update Windows' off the desktop."; }
            else { icon.Label = "Add a desktop shortcut"; icon.Action = "Desktop"; icon.Help = "Puts 'Update Windows' on the desktop; it opens this window."; }
            var clock = new MenuItem { Key = "tray", Page = "This tool", Group = "Update Windows", Icon = '\uEA8F', Title = "Tray icon at sign-in", Switch = true };
            if (tray) { clock.Label = "Stop the tray icon at sign-in"; clock.Action = "NoTray"; clock.Help = "The tray icon no longer starts when you sign in (close the running one with \"Close the tray icon\" in its panel)."; }
            else { clock.Label = "Show the tray icon"; clock.Action = "Tray"; clock.Help = "A mark by the clock that shows how the last run went, now and whenever you sign in. Click it for a small panel."; }

            return new List<MenuItem> {
                new MenuItem { Key = "update", Page = "Update", Icon = '\uE895', Title = "Update everything", Button = "Update everything", Accent = true, Label = "Update everything", Args = new string[0],
                    Help = "Runs every step below: updates Windows and your apps, checks the PC and cleans up. Usually takes 5-30 minutes." },
                new MenuItem { Key = "check", Page = "Update", Icon = '\uE721', Title = "Check what would update", Button = "Check", Label = "Check what would update", Args = new[] { "-Check" },
                    Help = "Lists the updates that are waiting. Installs nothing." },
                new MenuItem { Key = "stop", Page = "Update", Yes = "Stop the run", Label = "Stop the run", Action = "Stop",
                    Help = "While a run is going on: stops what it is doing now, and the rest is not run. The report says what was done." },
                new MenuItem { Key = "progress", Page = "Update", Label = "Show the run", Action = "Progress",
                    Help = "While a run is going on: opens its window, with each step and what it says." },
                new MenuItem { Key = "only", Page = "Update", Label = "Run only the ticked steps", Action = "Only",
                    Help = "Runs the steps ticked on the Update page, and nothing else." },
                new MenuItem { Key = "skip", Page = "Update", Label = "Run all but the ticked steps", Action = "Skip",
                    Help = "Runs every step except the ones ticked on the Update page." },
                new MenuItem { Key = "list", Page = "Update", Label = "Show the steps", Action = "List",
                    Help = "Lists every step, whether it would run on this PC, and its time limit; and tools found that aren't updated yet." },
                new MenuItem { Key = "pick", Page = "Update", Group = "Update more", Icon = '\uE762', Title = "Pick apps to update", Label = "Pick which apps to update", Action = "PickApps",
                    Help = "Lists the apps that have an update, with the version you have and the new one. Tick some to update only those, now." },
                new MenuItem { Key = "extra", Page = "Update", Group = "Update more", Icon = '\uE710', Title = "Extra steps", Label = "Switch on extra steps", Action = "ExtraSteps",
                    Help = "Developer tools, Office, and Dell, Lenovo or HP drivers: what runs can update too, if this PC has it. Each has a switch." },
                new MenuItem { Key = "unmanaged", Page = "Update", Group = "Update more", Icon = '\uE774', Title = "Programs to update yourself", Label = "Show the programs to update yourself", Action = "Unmanaged",
                    Help = "Programs on this PC that runs can't update, with a link to the maker's page when there is one." },
                new MenuItem { Key = "ownsteps", Page = "Update", Group = "Update more", Icon = '\uE70F', Title = "Steps of your own", Button = "Open the folder", Label = "Add steps of your own", Action = "OwnSteps",
                    Help = "For people who write PowerShell: files in this folder run with every full run, and updates of this tool leave them alone." },

                new MenuItem { Key = "cleanup", Page = "Clean up", Icon = '\uEA99', Title = "Clean up now", Button = "Clean up now...", Accent = true, Yes = "Clean up", Label = "Clean up now", Args = new[] { "-Only", "Disk cleanup" },
                    Help = "Deletes files that Windows and apps no longer need, for good. The settings, under Cleanup, say which and how old. " + cleanupTotal },
                new MenuItem { Key = "unused", Page = "Clean up", Group = "Find things you don't need", Icon = '\uE71D', Title = "Unused apps", Label = "Show the unused apps", Action = "UnusedApps",
                    Help = "Apps you haven't opened in a while and the space they take (as of the last run). Tick some to uninstall them, or to leave them out of the list." },
                new MenuItem { Key = "duplicates", Page = "Clean up", Group = "Find things you don't need", Icon = '\uE8C8', Title = "Duplicate files", Label = "Remove duplicate files", Action = "Duplicates",
                    Help = "Big files stored more than once, as the last search found them. Tick the copies to send to the Recycle Bin." },
                new MenuItem { Key = "biggest", Page = "Clean up", Group = "Find things you don't need", Icon = '\uEDA2', Title = "Biggest files", Label = "Show the biggest files", Action = "Biggest",
                    Help = "A drive's 200 biggest files, with a button to show one in File Explorer." },
                new MenuItem { Key = "olddrivers", Page = "Clean up", Group = "Find things you don't need", Icon = '\uE772', Title = "Old driver versions", Label = "Remove old driver versions", Action = "OldDrivers",
                    Help = "Drivers make devices work. Windows keeps the old ones after installing newer ones, a gigabyte or more for graphics. Tick the ones to remove." },
                new MenuItem { Key = "startup", Page = "Clean up", Group = "Make the PC start faster", Icon = '\uE7E8', Title = "What starts with Windows", Label = "Choose what starts with Windows", Action = "Startup",
                    Help = "Everything that starts by itself when you sign in, each with a switch. Fewer of them make the PC start faster." },
                new MenuItem { Key = "quiet", Page = "Clean up", Group = "Make Windows quieter", Icon = '\uE7ED', Title = "Tips, suggestions and ads", Label = "Switch off Windows' tips and ads", Action = "Quiet",
                    Help = "What Windows shows by itself in Start, on the lock screen, in Settings and as notifications, each with a switch. Only for you." },
                new MenuItem { Key = "cleanups", Page = "Clean up", Group = "Afterwards", Icon = '\uE8FD', Title = "What cleanup removed", Label = "Show what cleanup removed", Action = "CleanupRecords",
                    Help = "Opens a list in Notepad: each file, Recycle Bin item and cache the last cleanup removed, with its size." },

                new MenuItem { Key = "dashboard", Page = "Home", Title = "Home", Label = "Show the dashboard", Action = "Dashboard",
                    Help = "The PC at a glance: its health score (security, drives, crashes, backups, space), the free space, the last run and the checks that need a look, with buttons for what you do most." },
                new MenuItem { Key = "report", Page = "Reports", Icon = '\uE9F9', Title = "The last report", Label = "Open the last report", Action = "Report",
                    Help = "The last run's results, what changed, warnings, and how long each step took." },
                new MenuItem { Key = "history", Page = "Reports", Icon = '\uE81C', Title = "History", Label = "Open the history", Action = "History",
                    Help = "Every run in one table, with charts of free space, crashes, startup time and drive health." },
                new MenuItem { Key = "month", Page = "Reports", Icon = '\uE787', Title = "This month", Label = "Open the month's summary", Action = "Month",
                    Help = "The month's runs, steps that warned or failed, the apps updated, added or removed, free space, crashes and drive wear. Earlier months are in the history." },
                new MenuItem { Key = "reports", Page = "Reports", Icon = '\uE8FD', Title = "All reports", Label = "Show all reports", Action = "AllReports",
                    Help = "Every page the runs wrote, to open any of them: the report of each run, the months, the history and the last comparison." },
                new MenuItem { Key = "compare", Page = "Reports", Group = "Look closer", Icon = '\uE9D5', Title = "Compare two runs", Label = "Compare two runs", Action = "Compare",
                    Help = "Pick two runs to see side by side how each step went, what was measured, and which apps differ." },
                new MenuItem { Key = "logs", Page = "Reports", Group = "Look closer", Icon = '\uE8A5', Title = "Step logs", Label = "Open a step's log", Action = "Logs",
                    Help = "Everything each step wrote while it ran, day by day: where to look for why something failed." },
                new MenuItem { Key = "support", Page = "Reports", Group = "Get help", Icon = '\uE897', Title = "Support bundle", Button = "Make a bundle", Label = "Make a support bundle", Action = "Support",
                    Help = "Makes one file to send to someone who helps you, and shows it in File Explorer: the last run's report, the logs of what went wrong and this PC's details. Private settings are left out." },
                new MenuItem { Key = "clear", Page = "Reports", Group = "Clear", Icon = '\uE74D', Title = "Clear all runs and history", Button = "Clear...", Yes = "Move to the Recycle Bin", Label = "Clear all runs and history", Action = "ClearHistory",
                    Help = "Moves every run's report and logs, the history and its charts to the Recycle Bin (asks first). The driver backups are kept." },

                new MenuItem { Key = "undo", Page = "Fix and go back", Icon = '\uE7A7', Title = "Go back to an older version", Label = "Go back to an older version", Action = "Undo",
                    Help = "When an updated app gives trouble: puts back the version it had before a run, and keeps it there if you like. Not for Windows updates or Store apps." },
                new MenuItem { Key = "restore", Page = "Fix and go back", Icon = '\uE777', Title = "Restore points", Label = "Show the restore points", Action = "RestorePoints",
                    Help = "Take Windows itself back to an earlier day; your own files stay as they are. Runs make a point first, at most one a day." },
                new MenuItem { Key = "reinstall", Page = "Fix and go back", Icon = '\uE896', Title = "Install apps from a run's lists", Label = "Install apps from a run's lists", Action = "Reinstall",
                    Help = "Each run saves a list of your apps. Pick a run and install what was there: for a new PC, or to get back what went missing." },
                new MenuItem { Key = "fixupdate", Page = "Fix and go back", Group = "Repair", Icon = '\uE895', Title = "Windows Update", Button = "Repair...", Yes = "Repair", Label = "Repair Windows Update", Action = "RepairUpdate",
                    Help = "When Windows' own updates stay stuck or keep failing: throws away what it had downloaded, so it starts afresh. Asks first." },
                new MenuItem { Key = "fixstore", Page = "Fix and go back", Group = "Repair", Icon = '\uE719', Title = "Microsoft Store", Button = "Repair...", Yes = "Repair", Label = "Repair the Microsoft Store", Action = "RepairStore",
                    Help = "When the Store won't open, or its downloads don't start: sets it up again and empties its cache. Asks first." },
                new MenuItem { Key = "fixprint", Page = "Fix and go back", Group = "Repair", Icon = '\uE749', Title = "Printing", Button = "Repair...", Yes = "Repair", Label = "Repair printing", Action = "RepairPrint",
                    Help = "When nothing comes out of the printer: throws away what is waiting to be printed, and starts printing again. Asks first." },
                new MenuItem { Key = "gaming", Page = "Fix and go back", Group = "Repair", Icon = '\uE7FC', Title = "Gaming Services", Button = "Repair...", Yes = "Reinstall", Label = "Repair Gaming Services", Action = "RepairGaming",
                    Help = "Reinstalls the part of Windows that runs Xbox app and Game Pass games: the usual fix when those won't install or start. Asks first." },

                schedule, icon, clock,
                new MenuItem { Key = "newversion", Page = "This tool", Group = "Update Windows", Icon = '\uE896', Title = "Check for a new version", Button = "Check", Yes = "Install", Label = "Check for a new version", Action = "NewVersion",
                    Help = "Looks for a newer Update Windows, and asks before installing it. This is version " + App.Version() + ". Full runs look for one too." },
                new MenuItem { Key = "whatsnew", Page = "This tool", Group = "Update Windows", Icon = '\uE781', Title = "What's new", Label = "What's new", Action = "WhatsNew",
                    Help = "What changed in each version. Opens the page on GitHub in your browser." },
                new MenuItem { Key = "doctor", Page = "This tool", Group = "Update Windows", Icon = '\uE95E', Title = "Check this setup", Button = "Check", Label = "Check this setup", Action = "Doctor",
                    Help = "When runs don't work: looks at the internet, the schedule, the settings, the free space and more, and says what to do. Changes nothing." },
                new MenuItem { Key = "uninstall", Page = "This tool", Group = "Remove", Icon = '\uE74D', Title = "Remove Update Windows from this PC", Button = "Remove...", Yes = "Remove", Label = "Remove Update Windows from this PC", Action = "Uninstall",
                    Help = "Lists what this tool set up (the schedule, shortcuts, tray icon and such), and asks before removing it. Your settings and reports go only if you want." },
                new MenuItem { Key = "settings", Page = "Settings", Label = "Settings", Action = "Settings",
                    Help = "Change the settings: schedule, restarting, checks, what gets updated, alerts." } };
        }

        public static MenuItem Item(string key) { return Items.Find(delegate(MenuItem i) { return i.Key == key; }); }

        // In this order; "This tool" is at the bottom of the window's left.
        public static List<MenuPage> Pages()
        {
            return new List<MenuPage> {
                new MenuPage { Name = "Home", Icon = '\uE80F' },
                new MenuPage { Name = "Update", Icon = '\uE895', Lead = "A run opens a window that shows each step. You can close that window and use the PC meanwhile, but an app may close while it's updated. The PC isn't restarted unless the settings say so." },
                new MenuPage { Name = "Clean up", Icon = '\uEA99', Lead = "Free some space on this PC, and choose what starts with it and what Windows shows you." },
                new MenuPage { Name = "Reports", Icon = '\uE9F9', Lead = "What the runs did, and what they found. The first three open in your browser." },
                new MenuPage { Name = "Fix and go back", Icon = '\uE90F', Lead = "When something stopped working, or an update did harm." },
                new MenuPage { Name = "This tool", Icon = '\uE7F8', Lead = "When it runs and where it shows. This is version " + App.Version() + "." } };
        }

        // ----- Finding -----

        // Other words people use for what an entry does.
        static readonly Dictionary<string, string> Others = new Dictionary<string, string> {
            { "update", "upgrade patch install software drivers" }, { "pick", "choose select single one some winget software programs" }, { "check", "available new versions" }, { "stop", "cancel abort" },
            { "cleanup", "disk full storage delete junk cache recycle bin free up" }, { "unused", "uninstall remove programs software" },
            { "duplicates", "copies double disk full" }, { "biggest", "large disk full storage games" }, { "startup", "slow boot autostart speed launch" },
            { "olddrivers", "graphics nvidia amd" }, { "report", "results log" }, { "logs", "error failed why" }, { "support", "help problem bug" },
            { "undo", "undo downgrade broke broken previous crash" }, { "restore", "undo rollback broke broken system" },
            { "reinstall", "new pc move backup apps list" }, { "gaming", "xbox game pass" }, { "fixupdate", "stuck broken error reset not working" }, { "fixstore", "stuck broken reset not working wsreset" }, { "fixprint", "printer spooler queue stuck paper not working" },
            { "quiet", "advertising notifications annoying privacy suggested recommendations" }, { "tray", "clock notification area" },
            { "schedule", "automatic weekly time wake" }, { "doctor", "problem not working diagnose" }, { "newversion", "upgrade update this tool" },
            { "extra", "add more tools scoop rust office dell lenovo hp developer" }, { "unmanaged", "missing not updated manual website software apps" },
            { "ownsteps", "custom script add more" }, { "uninstall", "delete" }, { "settings", "options preferences phone notifications quiet hours restart battery exclude skip" } };

        // Whether every word of what was typed is in the text.
        public static bool Has(string text, string typed)
        {
            foreach (string w in Regex.Split(typed, @"\s+")) if (w != "" && text.IndexOf(w, StringComparison.OrdinalIgnoreCase) < 0) return false;
            return true;
        }

        // The entries with all the words in their title, label, help or page, or in the other words.
        public static List<MenuItem> Find(string typed)
        {
            if (typed.Trim() == "") return new List<MenuItem>();
            return Items.FindAll(delegate(MenuItem i)
            {
                string more;
                Others.TryGetValue(i.Key, out more);
                return Has(i.Title + " " + i.Label + " " + i.Help + " " + i.Page + " " + more, typed);
            });
        }

        // ----- Administrator rights -----

        // Entries that do nothing without them. (Runs ask for themselves. Pages where only the last button needs them ask there:
        // Page.MayChange. A new version: once there is one.)
        static readonly string[] Admins = { "olddrivers", "restore", "gaming", "fixupdate", "fixstore", "fixprint", "schedule", "ownsteps" };
        public static bool NeedsAdmin(string key)
        {
            // (Installed, Windows' own uninstaller asks.)
            return Array.IndexOf(Admins, key) >= 0 || (key == "uninstall" && !System.IO.File.Exists(System.IO.Path.Combine(App.Root, "installed.txt")));
        }

        // Whether a click has Windows ask, as long as the window isn't administrator: marked with a shield.
        public static bool Asks(MenuItem item)
        {
            if (item.Key == "ownsteps" && System.IO.Directory.Exists(System.IO.Path.Combine(App.Root, "my-steps"))) return false;   // it only opens
            return item.Args != null || item.Key == "only" || item.Key == "skip" || NeedsAdmin(item.Key);
        }

        // Entries without a page that ask something in the main window before they do anything.
        public static readonly string[] AskFirst = { "gaming", "fixupdate", "fixstore", "fixprint", "newversion", "uninstall" };

        // ----- From outside -----

        // What may be asked for from outside: only entries that show a page. Any program can write such a file, and the window
        // may be administrator: never add one that starts, stops, removes or switches something, or runs a command. (Request in
        // Launcher.cs uses the same words.)
        public static readonly string[] FromOutside = { "settings", "pick", "quiet", "extra", "unmanaged", "unused", "duplicates", "biggest", "olddrivers", "startup", "reports", "compare", "logs", "undo", "restore", "reinstall" };

        // The entry that a request asks for, or null (only come to the front). text: one of those, or an update-windows: link.
        public static string Asked(string text, out MenuPick pick)
        {
            pick = null;
            if (Array.IndexOf(FromOutside, text) >= 0) return text;
            return Link(text, out pick);
        }

        // What an update-windows: link asks for: "dashboard", or "undo" with a run and an app; anything else is null. (ConvertFrom-UpdateLink:
        // any web page can open one, so it's looked at strictly.)
        public static string Link(string url, out MenuPick pick)
        {
            pick = null;
            url = url ?? "";
            if (Regex.IsMatch(url, @"\Aupdate-windows:(//)?dashboard/?\z", RegexOptions.IgnoreCase)) return "dashboard";
            Match m = Regex.Match(url, @"\Aupdate-windows:(//)?undo/?\?(.+)\z", RegexOptions.IgnoreCase);
            if (!m.Success) return null;
            string run = "", name = "";
            foreach (string pair in m.Groups[2].Value.Split('&'))
            {
                int i = pair.IndexOf('=');
                if (i <= 0) continue;
                string value = Uri.UnescapeDataString(pair.Substring(i + 1).Replace('+', ' '));
                if (pair.Substring(0, i).Equals("run", StringComparison.OrdinalIgnoreCase)) run = value;
                if (pair.Substring(0, i).Equals("name", StringComparison.OrdinalIgnoreCase)) name = value;
            }
            if (!Regex.IsMatch(run, @"\A[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}\z") || name.Length == 0 || name.Length > 200 || Regex.IsMatch(name, @"[\x00-\x1f]")) return null;
            pick = new MenuPick { Run = run, Name = name };
            return "undo";
        }

        // ----- Words -----

        // The schedule in words, for its switch (Get-ScheduleText).
        public static string ScheduleText(UpdateTask task, DateTime now)
        {
            if (!task.There) return "Off: updates run only when you start them. On: they also run by themselves, on the days and time in the settings.";
            string text = task.Next != null ? "Runs by itself. Next: " + Regex.Replace(Words.When(task.Next.Value, now), "^on ", "") + "." : task.On == false ? "Switched off in Windows' Task Scheduler, so nothing runs by itself now." : "Runs by itself.";
            // 0: fine; 267009 and 267011: running now, not run yet.
            int code = task.Last == null ? 0 : task.Result;
            if (code != 0 && code != 267009 && code != 267011)
                text += code == -2147020576 ? " Windows didn't start the last one, for example because the PC was on battery."
                    : code < 0 ? " Windows couldn't start or finish the last one (code 0x" + code.ToString("X8") + "). Check this setup, below, may say why."
                    : " The last one ended with an error (code " + code + "); see its report.";
            return text + " The days and time are in the settings, under Schedule.";
        }

        // When a run was, in words; what can't be read as a time stays as it is (Format-RunWhen).
        public static string RunWhen(string run) { DateTime? t = Words.RunTime(run); return t == null ? run : Words.When(t.Value, DateTime.Now); }

        public static string Capital(string text) { return string.IsNullOrEmpty(text) ? "" : char.ToUpperInvariant(text[0]) + text.Substring(1); }
    }
}
