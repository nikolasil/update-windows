// Stand-ins for the pages that come from other branches: the join deletes this file.

using System.Threading.Tasks;

namespace UpdateWindowsApp
{
    // Says which one it is, so that the tests see what opened.
    public abstract class StubPage : TextPage
    {
        protected StubPage(string title, MenuPick pick) : base(title) { if (pick != null) Text.Text = pick.Run + "|" + pick.Name + "|" + pick.Step; }
    }
    public class UnusedAppsPage : StubPage { UnusedAppsPage(MenuPick p) : base("Unused apps", p) { } public static Task<Page> Make(MenuPick p) { return Task.FromResult<Page>(new UnusedAppsPage(p)); } }
    public class UndoPage : StubPage { UndoPage(MenuPick p) : base("Go back to an older version", p) { } public static Task<Page> Make(MenuPick p) { return Task.FromResult<Page>(new UndoPage(p)); } }
    public class ComparePage : StubPage { ComparePage(MenuPick p) : base("Compare two runs", p) { } public static Task<Page> Make(MenuPick p) { return Task.FromResult<Page>(new ComparePage(p)); } }
    public class AllReportsPage : StubPage { AllReportsPage(MenuPick p) : base("All reports", p) { } public static Task<Page> Make(MenuPick p) { return Task.FromResult<Page>(new AllReportsPage(p)); } }
    public class StartupAppsPage : StubPage { StartupAppsPage(MenuPick p) : base("What starts with Windows", p) { } public static Task<Page> Make(MenuPick p) { return Task.FromResult<Page>(new StartupAppsPage(p)); } }
    public class ExtraStepsPage : StubPage { ExtraStepsPage(MenuPick p) : base("Extra steps", p) { } public static Task<Page> Make(MenuPick p) { return Task.FromResult<Page>(new ExtraStepsPage(p)); } }
    public class UnmanagedPage : StubPage { UnmanagedPage(MenuPick p) : base("Programs to update yourself", p) { } public static Task<Page> Make(MenuPick p) { return Task.FromResult<Page>(new UnmanagedPage(p)); } }
    public class ReinstallPage : StubPage { ReinstallPage(MenuPick p) : base("Install apps from a run's lists", p) { } public static Task<Page> Make(MenuPick p) { return Task.FromResult<Page>(new ReinstallPage(p)); } }
    public class LogPage : StubPage { LogPage(MenuPick p) : base("Step logs", p) { } public static Task<Page> Make(MenuPick p) { return Task.FromResult<Page>(new LogPage(p)); } }
    public class OldDriversPage : StubPage { OldDriversPage(MenuPick p) : base("Old driver versions", p) { } public static Task<Page> Make(MenuPick p) { return Task.FromResult<Page>(new OldDriversPage(p)); } }
    public class BiggestFilesPage : StubPage { BiggestFilesPage(MenuPick p) : base("Biggest files", p) { } public static Task<Page> Make(MenuPick p) { return Task.FromResult<Page>(new BiggestFilesPage(p)); } }
    public class DuplicatesPage : StubPage { DuplicatesPage(MenuPick p) : base("Duplicate files", p) { } public static Task<Page> Make(MenuPick p) { return Task.FromResult<Page>(new DuplicatesPage(p)); } }
    public class RestorePointsPage : StubPage { RestorePointsPage(MenuPick p) : base("Restore points", p) { } public static Task<Page> Make(MenuPick p) { return Task.FromResult<Page>(new RestorePointsPage(p)); } }

    public class SettingsPage : StubPage
    {
        SettingsPage(MenuPick p) : base("Settings", p) { }
        public static Task<Page> Make(MenuPick p) { return Task.FromResult<Page>(new SettingsPage(p)); }
        public static Task OpenAlone() { return PageWindow.Show(new SettingsPage(null)); }
    }
    public class RunPage : StubPage { public RunPage(string[] options) : base("Run", null) { Text.Text = options == null ? "the run going on" : string.Join(" ", options); } }
    public static class RunWindow { public static Task Open(string[] options) { return PageWindow.Show(new RunPage(options)); } }
    public class CommandResult { public bool Well, GoesOn; }
    public static class CommandPage
    {
        public static CommandResult Answer = new CommandResult { Well = true };
        public static string Last;
        public static Task<CommandResult> Show(IHost host, string title, string command, string lead, string done, bool onlyLooks) { Last = title + "|" + command + "|" + lead + "|" + done + "|" + onlyLooks; return Task.FromResult(Answer); }
    }
}
