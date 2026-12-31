// What the pages with lists and tools share. Each page is a class with
//
//   public static async Task<Page> Make(MenuPick pick)     // null, with pick.Message set, when there is nothing to open
//
// What they list and change is done by the functions in lib\ (Engine); here are the words, the questions and the order. A row's
// Data is what the row is about, as PowerShell gave it: buttons act on that, never on a row's place, which sorting changes.

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Management.Automation;
using System.Threading.Tasks;
using System.Windows.Controls;

namespace UpdateWindowsApp
{
    public static class PageTools
    {
        public static readonly CultureInfo En = CultureInfo.InvariantCulture;

        // Other ones for the tests: starting a program, and the window that shows what a command prints.
        public static Func<string, string, Process> Run = delegate(string file, string arguments) { return Process.Start(new ProcessStartInfo(App.Program(file), arguments) { UseShellExecute = true }); };
        public static Func<IHost, string, string, string, string, Task<CommandResult>> Command = delegate(IHost host, string title, string command, string lead, string done) { return CommandPage.Show(host, title, command, lead, done, false); };

        // The one thing a command gave, or null.
        public static PSObject One(List<PSObject> all) { return all.Count == 0 ? null : all[0]; }
        public static List<string> Texts(List<PSObject> all) { return all.ConvertAll(delegate(PSObject o) { return Engine.Text(o); }); }
        public static double Bytes(IEnumerable<PSObject> all) { return all.Sum(delegate(PSObject o) { return Engine.Number(o, "Bytes"); }); }
        // As PowerShell's -contains has it: whatever its case.
        public static bool Has(IEnumerable<string> all, string text) { return all.Contains(text, StringComparer.OrdinalIgnoreCase); }

        static DateTime? Time(object value)
        {
            var o = value as PSObject;
            if (o != null) value = o.BaseObject;
            if (value is DateTime) return (DateTime)value;
            DateTime time;
            return DateTime.TryParse(Engine.Text(value), En, DateTimeStyles.None, out time) ? time : (DateTime?)null;
        }
        // To sort by; what isn't a date comes first.
        public static DateTime Order(object value) { return Time(value) ?? DateTime.MinValue; }
        // '14 August 2026'; what isn't a date stays as it is (Format-ListDate).
        public static string Date(object value) { DateTime? time = Time(value); return time == null ? Engine.Text(value) : time.Value.ToString("d MMMM yyyy", En); }
        // When a run was, in words: 'on 4 December at 03:00' (Format-RunDate).
        public static string RunDate(object value) { DateTime? time = Time(value); return time == null ? "on " + Engine.Text(value) : Words.When(time.Value, DateTime.Now); }

        // A few calls in one trip. (Prepare: a page is made after the await, on this thread.)
        public static Task<List<PSObject>> Script(string script, params object[] args) { Theme.Prepare(); return Engine.Script(script, args); }

        // What a setting is called in the settings.
        public static async Task<string> Setting(string name) { Theme.Prepare(); return Engine.Text(One(await Engine.Call("Get-SettingTitle", "Name", name))); }

        // Before something that's hard to undo: a restore point, when the settings (as they are now) want one.
        public static Task RestorePoint(string before)
        {
            return Script("param($From, $Before) Update-RunSettings $From; New-SafetyRestorePoint $Before", App.Root, before);
        }

        // Shows a file in File Explorer, picked.
        public static void ShowFile(string path) { using (Run(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "explorer.exe"), "/select,\"" + path + "\"")) { } }

        // Opens a page this tool wrote. Only a page: where it is comes from files that any program of yours can change (Open-Report).
        public static void OpenReport(string path)
        {
            string kind = Path.GetExtension(path).ToLowerInvariant();
            if ((kind == ".html" || kind == ".htm") && File.Exists(path)) App.Open(path);
        }
    }

    public abstract class ToolPage : ListPage
    {
        protected ToolPage(string title, double width = 860, double height = 560) : base(title, width, height) { }

        // After it opened again as administrator from here, with what was ticked: what to press now.
        protected void SayAgain(MenuPick pick, Button next)
        {
            if (pick != null && pick.Again && next.IsEnabled) CountNote.Text = "Windows gave permission. Press " + AutomationText(next) + " to go on.";
        }
        static string AutomationText(Button b) { return (b.Content as string ?? "it").TrimEnd('.'); }

        // For a list that has less in it for who isn't an administrator.
        protected Button AddSeeAll()
        {
            if (App.IsAdmin()) return null;
            Button b = AddButton("List everything");
            Ui.Tip(b, "Some of it only shows for an administrator: Windows asks for permission first");
            Ui.Shield(b);
            Ui.On(b, Title, async delegate { await MayChange(SeeAll()); });
            return b;
        }
        protected virtual MenuPick SeeAll() { return new MenuPick(); }

        // Changes something on the PC: the page is off and can't be closed until it's done. (When its window goes all the same, by
        // Windows, say, work has to look at IsGone before the next thing it changes.)
        protected async Task Act(Func<Task> work)
        {
            Stays = true;
            try { await Busy(work); } finally { Stays = false; if (!IsGone) Host.ChangedSomething(); }
        }
    }
}
