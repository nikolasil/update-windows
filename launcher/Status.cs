// How the last run went, how the PC is, and how far a run going on is: read from the logs that update.ps1 writes.

using System;
using System.Collections.Generic;

namespace UpdateWindowsApp
{
    // A line of history.csv (only what is used here).
    public class RunRow { public string Run, Step, Status, Note; }

    // update-logs\state\progress.json.
    public class RunProgress { public string Step; public int Number, Total; public DateTime StepStarted; }

    // Everything the icon and its panel show.
    public class Status
    {
        public bool Running;            // an update run is going on
        public bool Stopping;           // and was asked to stop
        public RunProgress Progress;    // of that run, or null
        public int? Health;             // the last saved score, 0-100
        public List<RunRow> Last = new List<RunRow>();   // the newest run's steps

        // Only when asked for with the panel:
        public string LastRun;          // "2026-12-28 17:27", or null
        public string LastResult;       // "all OK", "1 failed, 2 with warnings", "no runs yet"
        public List<RunRow> Problems = new List<RunRow>();   // each step's newest result of the last 30 days that wasn't OK
        public bool SecurityUnchecked;  // Get-UncheckedAreas has 'Security'
        public bool? ScheduleOn;        // null: Windows doesn't say
        public DateTime? NextRun;
        public string Report;           // the newest report's file, or null
        public string HistoryPage;      // History.html's file, or null
        public bool Admin, SignIn;      // this program is administrator; the icon starts at sign-in
    }

    // Reads it. Keeps the history until history.csv changes: this is asked every few seconds.
    public class StatusReader
    {
        public Status Read(bool panel) { throw new NotImplementedException(); }
    }

    // The words, the same as the windows use (lib\Menu.ps1, lib\Logging.ps1).
    public static class Words
    {
        public static string When(DateTime when, DateTime now) { throw new NotImplementedException(); }         // Format-When
        public static string Progress(RunProgress p, DateTime now) { throw new NotImplementedException(); }     // Format-RunProgress
        public static string Headline(Status s) { throw new NotImplementedException(); }                        // Get-MenuHeadline
        public static string Tooltip(Status s) { throw new NotImplementedException(); }                         // Get-TrayStatus' Text: at most 63 characters
        public static string Color(Status s) { throw new NotImplementedException(); }                           // Get-TrayStatus' Color: green, yellow, red, blue or gray
    }

    public static class Runs
    {
        public static bool Going() { throw new NotImplementedException(); }        // Test-RunInProgress
        public static void AskToStop() { throw new NotImplementedException(); }    // Request-RunStop
    }
}
