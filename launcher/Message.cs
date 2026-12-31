// A message or a question in the windows' look, over the window that it belongs to. A first line that stands by itself, as in
// "Stop the run?", becomes the headline. (On a page: Ask and Say.)

using System;
using System.Collections.Generic;
using System.Runtime.CompilerServices;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;

namespace UpdateWindowsApp
{
    public class Message
    {
        // For the tests: gets the text and the buttons ("OK", "YesNo", "YesNoCancel", "OKCancel") and gives the one pressed (null:
        // what Esc answers), and no window opens.
        public static Func<string, string, string> Answer;

        // buttons: as above. icon: "Information", "Question", "Warning", "Error" or "None". labels: other words on the buttons, by
        // their names, as in { "Yes", "Uninstall" }. Gives the name of the one pressed. owner: null for the window shown last.
        public static async Task<string> Show(Window owner, string text, string title = App.Name, string buttons = "OK", string icon = "None", IDictionary<string, string> labels = null)
        {
            if (Answer != null) { string[] names = Names(buttons); return Answer(text, buttons) ?? names[names.Length - 1]; }
            var m = new Message(text, title, buttons, icon, labels, null);
            await Ui.Show(m.Window, owner);
            return m.Result;
        }

        static string[] Names(string buttons)
        {
            switch (buttons)
            {
                case "YesNo": return new[] { "Yes", "No" };
                case "YesNoCancel": return new[] { "Yes", "No", "Cancel" };
                case "OKCancel": return new[] { "OK", "Cancel" };
                default: return new[] { "OK" };
            }
        }

        public readonly Window Window;
        public readonly TextBlock Mark, Head, Text;
        public readonly ScrollViewer Scroll;
        public readonly Dictionary<string, Button> Buttons = new Dictionary<string, Button>();
        public readonly Button Default;
        public string Result { get; private set; }

        // The window, for the tests and pictures too. dark: null follows Windows.
        public Message(string text, string title, string buttons, string icon, IDictionary<string, string> labels, bool? dark)
        {
            text = text ?? "";
            Window = Theme.NewWindow(title ?? App.Name, dark, 456, 0);
            var root = (Grid)Ui.Load(@"<Grid><Grid.RowDefinitions><RowDefinition Height=""*""/><RowDefinition Height=""Auto""/></Grid.RowDefinitions>
  <Border Background=""{DynamicResource Card}""><DockPanel Margin=""24,20,24,24"">
    <TextBlock x:Name=""Mark"" DockPanel.Dock=""Left"" Style=""{StaticResource Icon}"" FontSize=""20"" VerticalAlignment=""Top"" Margin=""0,1,14,0""/>
    <TextBlock x:Name=""Head"" DockPanel.Dock=""Top"" FontSize=""20"" FontWeight=""SemiBold"" LineHeight=""26"" TextWrapping=""Wrap"" Margin=""0,-3,0,10""/>
    <ScrollViewer x:Name=""Scroll"" VerticalScrollBarVisibility=""Auto"" MaxHeight=""420"" Focusable=""False""><TextBlock x:Name=""Text"" TextWrapping=""Wrap"" LineHeight=""20""/></ScrollViewer>
  </DockPanel></Border>
  <Border Grid.Row=""1"" Style=""{StaticResource BarBorder}""><StackPanel x:Name=""Bar"" Orientation=""Horizontal"" HorizontalAlignment=""Right"" Margin=""24,16""/></Border>
</Grid>");
            Mark = Ui.Find<TextBlock>(root, "Mark"); Head = Ui.Find<TextBlock>(root, "Head"); Text = Ui.Find<TextBlock>(root, "Text"); Scroll = Ui.Find<ScrollViewer>(root, "Scroll");
            Window.Content = root;

            Match two = Regex.Match(text, @"\A(.*?)\r?\n\r?\n(.+)\z", RegexOptions.Singleline);
            if (two.Success && two.Groups[1].Length <= 90 && two.Groups[1].Value.IndexOf('\n') < 0) { Head.Text = two.Groups[1].Value; Text.Text = two.Groups[2].Value; }
            else { Head.Visibility = Visibility.Collapsed; Text.Text = text; }

            string tone = null;
            switch (icon)
            {
                case "Information": case "Asterisk": Mark.Text = "\uE946"; tone = "Accent"; break;
                case "Warning": case "Exclamation": Mark.Text = "\uE7BA"; tone = "Warning"; break;
                case "Error": case "Hand": case "Stop": Mark.Text = "\uEA39"; tone = "Bad"; break;
                case "Question": Mark.Text = "\uE9CE"; tone = "Accent"; break;
            }
            if (tone == null) Mark.Visibility = Visibility.Collapsed; else Theme.Set(Mark, TextBlock.ForegroundProperty, tone);
            if (Head.Text != "") Mark.Margin = new Thickness(0, 2, 14, 0);

            string[] names = Names(buttons);
            string last = names[names.Length - 1];
            // What Esc, or closing the window, answers.
            Result = last;
            // A warning asks about something hard to undo: Enter gives the safe answer, and no button stands out.
            bool careful = tone == "Warning" && names.Length > 1;
            var bar = Ui.Find<StackPanel>(root, "Bar");
            foreach (string each in names)
            {
                string name = each, label;
                if (labels == null || !labels.TryGetValue(name, out label) || string.IsNullOrEmpty(label)) label = name;
                Button b = Ui.Button(label, name == names[0] && !careful ? "AccentButton" : null);
                b.Tag = name; b.MinWidth = 88; b.Margin = new Thickness(Buttons.Count > 0 ? 8 : 0, 0, 0, 0);
                b.Click += delegate { Result = name; Window.Close(); };
                Buttons[name] = b;
                bar.Children.Add(b);
            }
            Buttons[last].IsCancel = true;
            Default = Buttons[careful ? last : names[0]];
            Default.IsDefault = true;
            FocusManager.SetFocusedElement(Window, Default);
            // A screen reader starts at the button: that says the question too.
            AutomationProperties.SetHelpText(Default, text);
            try { SetDialog(Window); } catch (MissingMemberException) { }   // not there on an older Windows 10
            Window.PreviewKeyDown += delegate(object sender, KeyEventArgs e)
            {
                // As in Windows' own message boxes.
                if (e.Key == Key.C && Keyboard.Modifiers == ModifierKeys.Control) { e.Handled = true; Ui.Try("Message (copy)", delegate { Clipboard.SetText(text); }); return; }
                if (Scroll.ScrollableHeight <= 0) return;
                if (e.Key == Key.PageDown) Scroll.PageDown();
                else if (e.Key == Key.PageUp) Scroll.PageUp();
                else if (e.Key == Key.Down) Scroll.LineDown();
                else if (e.Key == Key.Up) Scroll.LineUp();
                else return;
                e.Handled = true;
            };
        }

        [MethodImpl(MethodImplOptions.NoInlining)]
        static void SetDialog(Window w) { AutomationProperties.SetIsDialog(w, true); }
    }
}
