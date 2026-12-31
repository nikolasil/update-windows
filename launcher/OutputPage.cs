// What the window of a run and the one of a single command have in common: how it stands at the top, and what it prints.

using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace UpdateWindowsApp
{
    public abstract class OutputPage : Page
    {
        public readonly TextBlock Mark, Head, Lead, Note;
        public readonly ProgressBar Progress;
        public readonly ScrollViewer Scroll;
        public readonly StackPanel Steps;
        public readonly TextBox Text;           // what was printed
        public readonly Viewbox Spinner;
        public bool HasEnded { get; protected set; }

        // stars: how many of a transcript's lines of stars have been (its head has two; what isn't a transcript starts after them).
        protected OutputPage(string title, bool only, int stars) : base(title)
        {
            this.stars = stars;
            Root = (FrameworkElement)Ui.Load(@"
<Grid><Grid.RowDefinitions><RowDefinition Height='Auto'/><RowDefinition Height='*'/><RowDefinition Height='Auto'/></Grid.RowDefinitions>
  <DockPanel Margin='24,16,24,16'>
    <Grid x:Name='MarkPlace' DockPanel.Dock='Left' Width='32' Height='32' Margin='0,2,16,0' VerticalAlignment='Top'>
      <TextBlock x:Name='Mark' Style='{StaticResource Icon}' FontSize='28' HorizontalAlignment='Center' VerticalAlignment='Center' Visibility='Collapsed'/></Grid>
    <StackPanel>
      <TextBlock x:Name='Head' Style='{StaticResource Title}' FontSize='22' TextWrapping='Wrap' AutomationProperties.LiveSetting='Polite'/>
      <TextBlock x:Name='Lead' Style='{StaticResource Lead}' TextWrapping='Wrap'/>
      <ProgressBar x:Name='Progress' Margin='0,12,0,0' AutomationProperties.Name='Steps done'/>
      <TextBlock x:Name='Note' Style='{StaticResource Caption}' Margin='0,10,0,0' TextWrapping='Wrap'/>
    </StackPanel>
  </DockPanel>
  <Border Grid.Row='1' Style='{StaticResource CardBorder}' Margin='24,0,24,16'><Grid>
    <ScrollViewer x:Name='Scroll' Style='{StaticResource PageScroll}' Focusable='True' FocusVisualStyle='{StaticResource FocusInside}' AutomationProperties.Name='The steps'><StackPanel x:Name='Steps' Margin='16,8'/></ScrollViewer>
    <TextBox x:Name='Text' IsReadOnly='True' AcceptsReturn='True' FontFamily='Consolas' FontSize='12' Padding='12,10' TextWrapping='Wrap' BorderThickness='0' Background='Transparent'
             VerticalContentAlignment='Top' VerticalScrollBarVisibility='Auto' HorizontalScrollBarVisibility='Disabled' Visibility='Collapsed' AutomationProperties.Name='What it printed'>
      <TextBox.Template><ControlTemplate TargetType='TextBox'><ScrollViewer x:Name='PART_ContentHost' Padding='{TemplateBinding Padding}' Focusable='False'/></ControlTemplate></TextBox.Template>
    </TextBox>
  </Grid></Border>
  <Border Grid.Row='2' Style='{StaticResource BarBorder}'><StackPanel x:Name='Bar' Orientation='Horizontal' HorizontalAlignment='Right' VerticalAlignment='Center' Margin='24,12'/></Border>
</Grid>");
            Mark = Ui.Find<TextBlock>(Root, "Mark"); Head = Ui.Find<TextBlock>(Root, "Head"); Lead = Ui.Find<TextBlock>(Root, "Lead"); Note = Ui.Find<TextBlock>(Root, "Note");
            Progress = Ui.Find<ProgressBar>(Root, "Progress"); Scroll = Ui.Find<ScrollViewer>(Root, "Scroll"); Steps = Ui.Find<StackPanel>(Root, "Steps"); Text = Ui.Find<TextBox>(Root, "Text");
            Bar = Ui.Find<StackPanel>(Root, "Bar");
            Ui.Level(Head, 1);
            var place = Ui.Find<Grid>(Root, "MarkPlace");
            place.Children.Add(Spinner = Ui.Spinner(32));
            AddClose();
            if (!only) return;
            Progress.Visibility = Visibility.Collapsed; Head.FontSize = 28; place.Margin = new Thickness(0, 4, 16, 0);
            ShowText(true);
        }

        // The printed text instead of the list of steps, or back.
        protected void ShowText(bool on)
        {
            Text.Visibility = on ? Visibility.Visible : Visibility.Collapsed;
            Scroll.Visibility = on ? Visibility.Collapsed : Visibility.Visible;
            if (on) Text.ScrollToEnd();
        }

        // The end: an icon instead of the spinner.
        protected void SetMark(char icon, string tone)
        {
            Spinner.Visibility = Visibility.Collapsed;
            Mark.Visibility = Visibility.Visible;
            Mark.Text = icon.ToString();
            Theme.Set(Mark, TextBlock.ForegroundProperty, tone);
        }

        // ----- What was printed -----

        string logPath = "", rest = "";
        long read;
        int stars;
        Decoder decoder = Encoding.UTF8.GetDecoder();

        // A line that a program draws its progress with (Test-ProgressLine in lib\Runner.ps1).
        static bool IsProgress(string line) { return Regex.IsMatch(line, @"^\s*[-\\|/]?\s*$") || line.IndexOf('\u2588') >= 0 || line.IndexOf('\u2592') >= 0; }

        // Adds what was printed since the last time (of a transcript: without its head and foot).
        public void Follow(string path)
        {
            if (string.IsNullOrEmpty(path)) return;
            if (path != logPath) { logPath = path; read = 0; rest = ""; Text.Text = ""; }
            byte[] bytes;
            int n;
            try
            {
                using (var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                {
                    if (file.Length <= read) return;
                    file.Position = read;
                    bytes = new byte[(int)Math.Min(file.Length - read, 1 << 20)];
                    n = file.Read(bytes, 0, bytes.Length);
                }
            }
            catch (IOException) { return; }   // not there yet, or in use: the next look
            catch (UnauthorizedAccessException) { return; }
            read += n;
            var chars = new char[n + 4];
            string[] parts = Regex.Split(rest + new string(chars, 0, decoder.GetChars(bytes, 0, n, chars, 0)), "\r?\n");
            rest = parts[parts.Length - 1];
            var lines = new StringBuilder();
            for (int i = 0; i < parts.Length - 1; i++)
            {
                string line = parts[i].TrimStart('\uFEFF');
                if (Regex.IsMatch(line, @"^\*{20,}$")) { stars++; continue; }
                if (stars != 2 || (line.Trim() != "" && IsProgress(line))) continue;
                lines.Append(line).Append("\r\n");
            }
            if (lines.Length == 0) return;
            // Who scrolled up to read something isn't taken away from it.
            bool atEnd = Text.VerticalOffset + Text.ViewportHeight >= Text.ExtentHeight - 20;
            Text.AppendText(lines.ToString());
            if (atEnd) Text.ScrollToEnd();
        }
    }
}
