// The morning summary ("Update Windows.exe" -MorningSummary): the results of a scheduled run, shown once someone is back at the PC.
// It may wait for days: nothing of WPF is loaded before it shows. (New-MorningSummary in lib\Presence.ps1 writes it.)

using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using Microsoft.Win32;

namespace UpdateWindowsApp
{
    public class Summary
    {
        public string Run, Title, ReportPath;
        public List<string> Lines;

        public static string File { get { return Path.Combine(App.LogRoot, @"state\morning-summary.json"); } }

        // The one saved, or null.
        public static Summary Read()
        {
            string text = Files.Text(File), run, title, report;
            Dictionary<string, string> all = text == null ? null : Json.Read(text);
            if (all == null || !all.TryGetValue("Run", out run) || run == null) return null;
            all.TryGetValue("Title", out title); all.TryGetValue("ReportPath", out report);
            List<string> lines = Json.Texts(text, "Lines");
            string only;
            if (lines.Count == 0 && all.TryGetValue("Lines", out only) && only != null) lines.Add(only);
            return new Summary { Run = run, Title = title ?? "", ReportPath = report, Lines = lines };
        }

        // Whether now is a good moment, for the tests to replace. since: when the waiting began.
        public static Func<DateTime, bool> Free = delegate(DateTime since)
        {
            double? idle = Presence.IdleMinutes();
            if (idle == null || idle >= 1) return false;
            // Not in the quiet hours, even if the PC is used then. Nor on top of a game, a presentation or a call. (A microphone can
            // stay marked as used for good after a crash: that counts for two hours.)
            return !HomeReader.Quiet(HomeReader.QuietHours(), DateTime.Now) && !Presence.FullScreen() && !((DateTime.UtcNow - since).TotalHours < 2 && Presence.MicOrCamera());
        };

        // Waits, for up to 8 days (longer than from one weekly run to the next), until the PC is used again, and gives the summary to
        // show. null: there is none, or a newer run replaced it meanwhile (its own waiter shows that one).
        public static Summary Wait(int everySeconds)
        {
            Summary first = Read();
            if (first == null) return null;
            DateTime began = DateTime.UtcNow;
            while (true)
            {
                Summary now = Read();
                if (now == null || now.Run != first.Run || DateTime.UtcNow > began.AddDays(8)) return null;
                if (Free(began)) { System.IO.File.Delete(File); return now; }
                Thread.Sleep(everySeconds * 1000);
            }
        }
    }

    // Whether someone is using the PC (lib\Presence.ps1 has the same for runs).
    static class Presence
    {
        [StructLayout(LayoutKind.Sequential)] struct LastInput { public uint Size, Time; }
        [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref LastInput info);
        [DllImport("kernel32.dll")] static extern uint GetTickCount();
        [DllImport("shell32.dll")] static extern int SHQueryUserNotificationState(out int state);

        // Since the keyboard or mouse was last used; null: Windows won't say. (The counter starts again every 49.7 days.)
        public static double? IdleMinutes()
        {
            var info = new LastInput { Size = 8 };
            return GetLastInputInfo(ref info) ? unchecked(GetTickCount() - info.Time) / 60000.0 : (double?)null;
        }

        // 2: a full-screen app, 3: a full-screen game, 4: a presentation.
        public static bool FullScreen() { int state; return SHQueryUserNotificationState(out state) == 0 && state >= 2 && state <= 4; }

        // Windows records each app's last use; one that started and hasn't stopped is using it now.
        public static bool MicOrCamera()
        {
            foreach (string device in new[] { "microphone", "webcam" })
                foreach (string part in new[] { "", @"\NonPackaged" })
                    try
                    {
                        using (RegistryKey all = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\" + device + part))
                            if (all != null) foreach (string name in all.GetSubKeyNames()) using (RegistryKey app = all.OpenSubKey(name))
                                if (app != null && Convert.ToInt64(app.GetValue("LastUsedTimeStart", 0L)) > 0 && Convert.ToInt64(app.GetValue("LastUsedTimeStop", 1L)) == 0) return true;
                    }
                    catch (Exception e) { if (!(e is System.Security.SecurityException || e is UnauthorizedAccessException || e is IOException || e is InvalidCastException || e is FormatException)) throw; }
            return false;
        }
    }

    // The window. Lines: 'FAILED  step: why', 'Warning  ...', '' before 'Updated (3):', and '  name: 1.0 -> 1.1'.
    public class SummaryWindow
    {
        public readonly Window Window;
        public readonly TextBlock Head, Lead;
        public readonly StackPanel Lines;
        public readonly Button OpenButton, CloseButton;   // OpenButton: null without a report
        public readonly string CopyText;

        public static Task Show(Summary s) { var w = new SummaryWindow(s, null); w.Window.Topmost = true; return Ui.Show(w.Window); }

        public SummaryWindow(Summary s, bool? dark)
        {
            Window = Theme.NewWindow(App.Name, dark, 600, 0);
            var root = (Grid)Ui.Load(@"<Grid><Grid.RowDefinitions><RowDefinition Height=""*""/><RowDefinition Height=""Auto""/></Grid.RowDefinitions>
  <Border Background=""{DynamicResource Card}""><DockPanel Margin=""24,20,8,20"">
    <TextBlock x:Name=""Head"" DockPanel.Dock=""Top"" FontSize=""20"" FontWeight=""SemiBold"" LineHeight=""26"" TextWrapping=""Wrap"" Margin=""0,-3,16,4""/>
    <TextBlock x:Name=""Lead"" DockPanel.Dock=""Top"" Style=""{StaticResource Caption}"" Margin=""0,0,16,14""/>
    <ScrollViewer VerticalScrollBarVisibility=""Auto"" MaxHeight=""420""><StackPanel x:Name=""Lines"" Margin=""0,0,16,0""/></ScrollViewer>
  </DockPanel></Border>
  <Border Grid.Row=""1"" Style=""{StaticResource BarBorder}""><StackPanel x:Name=""Bar"" Orientation=""Horizontal"" HorizontalAlignment=""Right"" Margin=""24,16""/></Border>
</Grid>");
            Window.Content = root;
            Head = Ui.Find<TextBlock>(root, "Head"); Lead = Ui.Find<TextBlock>(root, "Lead"); Lines = Ui.Find<StackPanel>(root, "Lines");
            StackPanel bar = Ui.Find<StackPanel>(root, "Bar");
            Head.Text = s.Title;
            Lead.Text = (s.Title.StartsWith("Updates didn't run", StringComparison.OrdinalIgnoreCase) ? "" : "This is what the scheduled run did. ")
                + (s.Lines.Exists(delegate(string l) { return l.StartsWith("FAILED ", StringComparison.OrdinalIgnoreCase); }) ? "The next run tries again what failed; the report says why it did. " : "") + "The settings (Morning summary) can turn this message off.";
            foreach (string line in s.Lines) Add(line);
            if (!string.IsNullOrEmpty(s.ReportPath) && System.IO.File.Exists(s.ReportPath) && Regex.IsMatch(s.ReportPath, @"\.html?$", RegexOptions.IgnoreCase))
            {
                OpenButton = Ui.Button("Open the report", "AccentButton");
                Ui.On(OpenButton, "Morning summary", delegate { App.Open(s.ReportPath); Window.Close(); });
                bar.Children.Add(OpenButton);
            }
            CloseButton = Ui.Button("Close");
            CloseButton.IsCancel = true; CloseButton.MinWidth = 88; CloseButton.Margin = new Thickness(8, 0, 0, 0);
            Ui.On(CloseButton, "Morning summary", delegate { Window.Close(); });
            bar.Children.Add(CloseButton);
            CopyText = s.Title + "\r\n\r\n" + string.Join("\r\n", s.Lines.ToArray());
            Window.PreviewKeyDown += delegate(object sender, KeyEventArgs e)
            {
                if (e.Key == Key.Escape) { e.Handled = true; Window.Close(); }
                if (e.Key == Key.C && Keyboard.Modifiers == ModifierKeys.Control) { e.Handled = true; Ui.Try("Copy", delegate { Clipboard.SetText(CopyText); }); }
            };
        }

        void Add(string line)
        {
            Match m = Regex.Match(line, @"^(FAILED|Warning)\s+(.+)$", RegexOptions.IgnoreCase);
            bool failed = m.Success && m.Groups[1].Value.Equals("FAILED", StringComparison.OrdinalIgnoreCase), restart = line.StartsWith("Restart the PC ", StringComparison.OrdinalIgnoreCase), marked = m.Success || restart;
            string words = m.Success ? m.Groups[2].Value : line.Trim();
            if (marked) words = Regex.Replace(words, @": FAILED\b", ": failed");
            bool app = !marked && Regex.IsMatch(line, @"^\s+\S");
            // '  Git: 1.0 -> 1.1', and 'new' or 'removed' for one of them.
            if (app) words = Regex.Replace(Regex.Replace(words, ": new -> (.+)$", " $1 (new)"), ": (.+) -> removed$", " $1 (removed)").Replace(" -> ", " \u2192 ");
            TextBlock text = Ui.Text(words);
            text.TextWrapping = TextWrapping.Wrap; text.LineHeight = 20;
            if (marked)
            {
                TextBlock mark = Ui.Text((failed ? '\uEA39' : restart ? '\uE777' : '\uE7BA').ToString(), "Icon", failed ? "Bad" : restart ? "Accent" : "Warning");
                mark.VerticalAlignment = VerticalAlignment.Top; mark.Margin = new Thickness(0, 2, 12, 0);
                // The icon alone says nothing to a screen reader.
                AutomationProperties.SetName(text, (failed ? "Failed: " : restart ? "" : "Warning: ") + words);
                Lines.Children.Add(new DockPanel { Margin = new Thickness(0, 0, 0, 6), Children = { mark, text } });
                return;
            }
            if (line == "") return;
            if (app) Theme.Set(text, TextBlock.ForegroundProperty, "Text2");
            else if (line.StartsWith("Updated (", StringComparison.OrdinalIgnoreCase)) { text.FontWeight = FontWeights.SemiBold; text.Margin = new Thickness(0, 6, 0, 4); }
            Lines.Children.Add(text);
        }
    }
}
