// The morning summary: after a scheduled run nobody saw, it waits until someone is back at the PC and shows how that went
// (Request-MorningSummary in lib\Presence.ps1 writes it down and starts this). It may wait for days, so nothing of the windows
// loads before it shows.

using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Threading;
using Microsoft.Win32;

namespace UpdateWindowsApp
{
    public static class MorningSummary
    {
        // What it asks Windows; others for the tests.
        public static Func<DateTime> Now = delegate { return DateTime.Now; };
        public static Action<int> Sleep = delegate(int seconds) { Thread.Sleep(seconds * 1000); };
        public static Func<double?> Idle = delegate   // minutes since the keyboard or mouse was used
        {
            var last = new LastInput { Size = 8 };
            if (!GetLastInputInfo(ref last)) return null;
            return unchecked((uint)Environment.TickCount - last.Time) / 60000.0;   // (right also when the counter starts again, every 49.7 days)
        };
        // A full-screen app, a game or a presentation is in front (Get-UserNotificationState: 2, 3 and 4).
        public static Func<bool> FullScreen = delegate { int state; return SHQueryUserNotificationState(out state) == 0 && state >= 2 && state <= 4; };
        public static Func<bool> InCall = MicOrCamera;
        public static Action<string, string[], string> ShowIt = ShowAndWait;

        [StructLayout(LayoutKind.Sequential)] struct LastInput { public int Size; public uint Time; }
        [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref LastInput info);
        [DllImport("shell32.dll")] static extern int SHQueryUserNotificationState(out int state);

        // Windows records each app's last use of them; one that started and hasn't stopped is using it now.
        static bool MicOrCamera()
        {
            foreach (string device in new[] { "microphone", "webcam" })
                foreach (string place in new[] { "", @"\NonPackaged" })
                    using (RegistryKey apps = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\" + device + place))
                    {
                        if (apps == null) continue;
                        foreach (string name in apps.GetSubKeyNames())
                            using (RegistryKey app = apps.OpenSubKey(name))
                                if (app != null && app.GetValue("LastUsedTimeStart") is long && (long)app.GetValue("LastUsedTimeStart") > 0 && 0L.Equals(app.GetValue("LastUsedTimeStop"))) return true;
                    }
            return false;
        }

        // Test-QuietHours in lib\Session.ps1: '22:00-07:00', which may run past midnight; '' for none.
        public static bool Quiet(string range, DateTime now)
        {
            Match m = Regex.Match(range, @"^([0-9]{1,2}):([0-9]{2})-([0-9]{1,2}):([0-9]{2})$");
            if (!m.Success) return false;
            Func<int, int> at = delegate(int i) { return int.Parse(m.Groups[i].Value, CultureInfo.InvariantCulture) * 60 + int.Parse(m.Groups[i + 1].Value, CultureInfo.InvariantCulture); };
            int from = at(1), to = at(3), minute = now.Hour * 60 + now.Minute;
            return from < to ? minute >= from && minute < to : from > to && (minute >= from || minute < to);
        }
        static string QuietHours
        {
            get
            {
                return OwnSettings.Text("QuietHours", "22:00-07:00", delegate(string v) { return Regex.IsMatch(v, @"^(([01]?[0-9]|2[0-3]):[0-5][0-9]-([01]?[0-9]|2[0-3]):[0-5][0-9])?$"); });
            }
        }

        static string FilePath { get { return Path.Combine(App.LogRoot, @"state\morning-summary.json"); } }
        static Dictionary<string, object> Read() { return JsonTree.Read(Files.Text(FilePath)) as Dictionary<string, object>; }

        // Waits up to 8 days (longer than from one weekly run to the next) until the keyboard or mouse is used, then shows the saved
        // summary, unless a newer run replaced it meanwhile (that one has its own waiting).
        public static int Run()
        {
            try { return Wait(); }
            catch (Exception e) { App.WriteError("Morning summary", e); return 1; }
        }

        // Whether one was left waiting when Windows ended: the icon by the clock starts that again, at the next sign-in.
        public static bool Left
        {
            get { var f = new FileInfo(FilePath); return f.Exists && DateTime.UtcNow - f.LastWriteTimeUtc < TimeSpan.FromDays(8); }
        }

        static int Wait()
        {
            Dictionary<string, object> saved = Read();
            if (saved == null) return 0;
            // One for each run.
            Mutex one;
            try { one = new Mutex(false, @"Local\UpdateWindowsSummary-" + Regex.Replace(JsonTree.Word(saved, "Run"), "[^0-9A-Za-z]", "")); }
            catch (UnauthorizedAccessException) { return 0; }   // one that is administrator has it
            using (one)
            {
                try { if (!one.WaitOne(0)) return 0; } catch (AbandonedMutexException) { }
                try { return Wait(saved, one); } finally { try { one.ReleaseMutex(); } catch (ApplicationException) { } }
            }
        }

        static int Wait(Dictionary<string, object> saved, Mutex one)
        {
            string id = JsonTree.Word(saved, "Run"), stamp = Files.Stamp(FilePath), version = App.Version();
            DateTime began = Now(), until = began.AddDays(8);
            int tries = 0;
            while (true)
            {
                TimeZoneInfo.ClearCachedData();   // it may have changed
                DateTime now = Now();
                if (now >= until) return 0;
                string changed = Files.Stamp(FilePath);
                if (changed != stamp)
                {
                    saved = Read();
                    if (saved == null || JsonTree.Word(saved, "Run") != id) return 0;
                    stamp = changed;
                }
                // Not in the quiet hours, even if the PC is used then. Nor on top of a game, a presentation or a call. (A microphone can
                // stay marked as used for good after a crash: that counts for two hours.)
                double? idle = Idle();
                if (idle != null && idle < 1 && !Quiet(QuietHours, now) && !FullScreen() && !((now - began).TotalHours < 2 && InCall()))
                {
                    // Gone before it's shown, so that it never comes twice. (Something may have it open for a moment.)
                    try { File.Delete(FilePath); break; }
                    catch (IOException) { if (++tries > 3) break; }
                    catch (UnauthorizedAccessException) { if (++tries > 3) break; }
                }
                // An update of this program moved its file aside: the new one goes on waiting, so that the old one can be deleted.
                if (Tray.Updated(version))
                {
                    one.ReleaseMutex();   // for that one
                    try { App.Start(new[] { "-MorningSummary" }); return 0; }
                    catch (System.ComponentModel.Win32Exception) { }   // it's still being put in its place
                    if (!one.WaitOne(0)) return 0;
                }
                Sleep(20);
            }
            ShowIt(JsonTree.Word(saved, "Title"), JsonTree.List(saved, "Lines").ConvertAll(delegate(object line) { return line as string ?? ""; }).ToArray(), JsonTree.Word(saved, "ReportPath"));
            return 0;
        }

        // ----- The window -----

        [MethodImpl(MethodImplOptions.NoInlining)]
        static void ShowAndWait(string title, string[] lines, string report)
        {
            Window w = new SummaryWindow(title, lines, report, null).Window;
            w.Topmost = true;
            w.Closed += delegate { w.Dispatcher.BeginInvokeShutdown(DispatcherPriority.Background); };
            Ui.Show(w);
            Dispatcher.Run();
        }
    }

    // lines: as New-MorningSummary makes them ('FAILED  step: why', 'Warning  ...', '' before 'Updated (3):', and '  name: 1.0 -> 1.1').
    public class SummaryWindow
    {
        public readonly Window Window;
        public readonly TextBlock Head, Lead;
        public readonly StackPanel Lines;
        public readonly Button OpenButton, CloseButton;   // OpenButton: null without a report
        public readonly string CopyText;

        public SummaryWindow(string title, string[] lines, string report, bool? dark)
        {
            Window = Theme.NewWindow("Update Windows", dark, 600, 0);
            var root = (FrameworkElement)Ui.Load(@"
<Grid><Grid.RowDefinitions><RowDefinition Height='*'/><RowDefinition Height='Auto'/></Grid.RowDefinitions>
  <Border Background='{DynamicResource Card}'><DockPanel Margin='24,20,8,20'>
    <TextBlock x:Name='Head' DockPanel.Dock='Top' FontSize='20' FontWeight='SemiBold' LineHeight='26' TextWrapping='Wrap' Margin='0,-3,16,4'/>
    <TextBlock x:Name='Lead' DockPanel.Dock='Top' Style='{StaticResource Caption}' Margin='0,0,16,14'/>
    <ScrollViewer VerticalScrollBarVisibility='Auto' MaxHeight='420'><StackPanel x:Name='Lines' Margin='0,0,16,0'/></ScrollViewer>
  </DockPanel></Border>
  <Border Grid.Row='1' Style='{StaticResource BarBorder}'><StackPanel x:Name='Bar' Orientation='Horizontal' HorizontalAlignment='Right' Margin='24,16'/></Border>
</Grid>");
            Window.Content = root;
            Head = Ui.Find<TextBlock>(root, "Head"); Lead = Ui.Find<TextBlock>(root, "Lead"); Lines = Ui.Find<StackPanel>(root, "Lines");
            Head.Text = title;
            Lead.Text = (title.StartsWith("Updates didn't run", StringComparison.OrdinalIgnoreCase) ? "" : "This is what the scheduled run did. ")
                + (Array.Exists(lines, delegate(string l) { return l.StartsWith("FAILED ", StringComparison.OrdinalIgnoreCase); }) ? "The next run tries again what failed; the report says why it did. " : "")
                + "The settings (Morning summary) can turn this message off.";
            foreach (string line in lines) if (line != "") Lines.Children.Add(Row(line));

            var bar = Ui.Find<StackPanel>(root, "Bar");
            if (!string.IsNullOrEmpty(report) && File.Exists(report))
            {
                OpenButton = Ui.Button("Open the report", "AccentButton");
                // (Only a page: where it is comes from a file that any program of yours can change.)
                Ui.On(OpenButton, "Morning summary", delegate { if (Regex.IsMatch(report, @"\.html?$", RegexOptions.IgnoreCase)) App.Open(report); Window.Close(); });
                bar.Children.Add(OpenButton);
            }
            CloseButton = Ui.Button("Close");
            CloseButton.IsCancel = true; CloseButton.MinWidth = 88; CloseButton.Margin = new Thickness(8, 0, 0, 0);
            Ui.On(CloseButton, "Morning summary", delegate { Window.Close(); });
            bar.Children.Add(CloseButton);

            CopyText = title + "\r\n\r\n" + string.Join("\r\n", lines);
            Window.PreviewKeyDown += delegate(object sender, KeyEventArgs e)
            {
                if (e.Key != Key.C || Keyboard.Modifiers != ModifierKeys.Control) return;
                e.Handled = true;
                Ui.Try("Copy", delegate { Clipboard.SetText(CopyText); });
            };
        }

        static FrameworkElement Row(string line)
        {
            Match m;
            char icon = '\0';
            string tone = "", said = "";
            if ((m = Regex.Match(line, @"^FAILED\s+(.+)$", RegexOptions.IgnoreCase)).Success) { icon = '\uEA39'; tone = "Bad"; said = "Failed: "; }
            else if ((m = Regex.Match(line, @"^Warning\s+(.+)$", RegexOptions.IgnoreCase)).Success) { icon = '\uE7BA'; tone = "Warning"; said = "Warning: "; }
            else if ((m = Regex.Match(line, @"^(Restart the PC .+)$", RegexOptions.IgnoreCase)).Success) { icon = '\uE777'; tone = "Accent"; }
            bool app = icon == '\0' && Regex.IsMatch(line, @"^\s+\S");
            string words = icon != '\0' ? Regex.Replace(m.Groups[1].Value, @": FAILED\b", ": failed") : line.Trim();
            // '  Git: 1.0 -> 1.1', and 'new' or 'removed' for one of them.
            if (app) words = Regex.Replace(Regex.Replace(words, ": new -> (.+)$", " $1 (new)"), ": (.+) -> removed$", " $1 (removed)").Replace(" -> ", " \u2192 ");
            TextBlock text = Ui.Text(words);
            text.TextWrapping = TextWrapping.Wrap; text.LineHeight = 20;
            if (icon != '\0')
            {
                TextBlock mark = Ui.Icon(icon, 16, tone);
                mark.VerticalAlignment = VerticalAlignment.Top; mark.Margin = new Thickness(0, 2, 12, 0);
                AutomationProperties.SetName(text, said + words);   // the icon alone says nothing to a screen reader
                return new DockPanel { Margin = new Thickness(0, 0, 0, 6), Children = { mark, text } };
            }
            if (app) Theme.Set(text, TextBlock.ForegroundProperty, "Text2");
            else if (line.StartsWith("Updated (", StringComparison.OrdinalIgnoreCase)) { text.FontWeight = FontWeights.SemiBold; text.Margin = new Thickness(0, 6, 0, 4); }
            return text;
        }
    }
}
