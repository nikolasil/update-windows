// The page shown the first time the main window opens on a PC: what a run does, and a few choices. Scheduled runs and the riskier
// parts stay off until they are chosen. A copy of the tool used before on this PC (made with git, say) is found, and its settings
// and reports can be brought over. (Get-FirstStartPage and Set-FirstStart in lib\WindowData.ps1 look and do.)

using System;
using System.Collections;
using System.Threading.Tasks;
using System.Management.Automation;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;

namespace UpdateWindowsApp
{
    public class FirstStartPage : Page
    {
        public ToggleButton Bring, Schedule, Tray, Desktop, Pip, Bin;   // Bring: null without another copy
        public readonly Button StartButton;
        // "Not now" leaves it false: the page comes again next time.
        public bool Answered { get; private set; }
        readonly StackPanel body;
        string other;

        // Shows it; true once it's answered.
        public static async Task<bool> Ask() { var p = new FirstStartPage(); await PageWindow.Show(p); return p.Answered; }

        public FirstStartPage()
        {
            Width = 700; Height = 660;
            Root = (FrameworkElement)Ui.Load(@"<Grid><Grid.RowDefinitions><RowDefinition Height=""*""/><RowDefinition Height=""Auto""/></Grid.RowDefinitions>
  <ScrollViewer Style=""{StaticResource PageScroll}""><StackPanel x:Name=""Body"" Margin=""24,12,24,24"">
    <TextBlock Style=""{StaticResource Title}"" Text=""Welcome to Update Windows""/>
    <TextBlock Style=""{StaticResource Lead}"" Text=""One run updates Windows and your apps, checks the PC's health and cleans up old temporary files. It makes a restore point first when Windows allows one, doesn't restart the PC unless you set it to, and writes a report of what it did. Nothing runs until you say so here or press Update everything.""/>
  </StackPanel></ScrollViewer>
  <Border Grid.Row=""1"" Style=""{StaticResource BarBorder}""><StackPanel x:Name=""Bar"" Orientation=""Horizontal"" HorizontalAlignment=""Right"" VerticalAlignment=""Center"" Margin=""24,12""/></Border>
</Grid>");
            body = Ui.Find<StackPanel>(Root, "Body"); Bar = Ui.Find<StackPanel>(Root, "Bar");
            StartButton = AddButton("Continue", true);
            StartButton.IsDefault = true; StartButton.IsEnabled = false;
            CloseButton = AddButton("Not now");
            CloseButton.IsCancel = true;
            Ui.On(StartButton, "First start", delegate { return Continue(); });
        }

        // What the choices start as takes a moment to look up.
        public override async Task Opened()
        {
            StackPanel wait = Ui.Waiting("Looking at this PC...");
            wait.Margin = new Thickness(0, 60, 0, 0);
            body.Children.Add(wait);
            var found = await Busy(Engine.Call("Get-FirstStartPage", "Root", App.Root));
            body.Children.Remove(wait);
            Fill(found[found.Count - 1]);
            StartButton.IsEnabled = true;
            StartButton.Focus();
        }

        void Fill(PSObject r)
        {
            object choices = Engine.Get(r, "Choices");
            other = Engine.Text(r, "Other");
            if (other != "")
            {
                body.Children.Add(Ui.Heading("You used this tool before"));
                Bring = Add('\uE8B7', "Bring over your settings and reports", "Copies them from " + other + ". The old folder stays as it is; delete it once you're happy with this one.", true);
            }
            body.Children.Add(Ui.Heading("Your choices"));
            bool wrong = Engine.Flag(choices, "WrongAccount");
            string owner = Engine.Text(choices, "Owner");
            Schedule = Add('\uE787', "Run by itself", wrong ? Engine.Text(r, "WrongText") : owner != "" ? owner + " already has this PC updated by itself. That is enough for the whole PC."
                : "Every " + Engine.Text(r, "Days") + " at " + Engine.Text(r, "Time") + ", while you're signed in" + (Engine.Flag(r, "Wakes") ? ", also when the PC sleeps (it wakes it)" : "") + ". A laptop has to be plugged in. It waits while you use the PC. Off: it only runs when you say so.", Engine.Flag(choices, "Schedule"));
            Schedule.IsEnabled = !wrong && owner == "";
            Tray = Add('\uEA8F', "Icon by the clock", "Shows how the last run went, from now on and at every sign-in. Click it for a small panel.", Engine.Flag(choices, "Tray"));
            Desktop = Add('\uE8FC', "Desktop shortcut", "Opens this program from the desktop. It is always in the Start menu.", Engine.Flag(choices, "Desktop"));
            if (wrong) Tray.IsEnabled = Desktop.IsEnabled = false;
            body.Children.Add(Ui.Heading("Only if you want"));
            Pip = Add('\uE7B8', "Update all Python packages", "For programmers: newer packages can break a project that needs older ones. Off: only pip, Python's installer.", Engine.Flag(choices, "Pip"));
            Bin = Add('\uE74D', "Empty old things from the Recycle Bin", "Deletes what you threw away more than 30 days ago, for good. Off: the Recycle Bin is left alone.", Engine.Flag(choices, "Bin"));
            TextBlock end = Ui.Text("You can change all of this later: the schedule, the icon and the shortcut under This tool, the rest in Settings. Each run also gets the newest version of Update Windows, unless you turn that off there.", "Caption");
            end.Margin = new Thickness(0, 8, 0, 0);
            body.Children.Add(end);
        }

        ToggleButton Add(char icon, string title, string help, bool on)
        {
            Card card = Ui.Card(new CardOptions { Icon = icon, Title = title, Help = help, Switch = true });
            card.Switch.IsChecked = on;
            body.Children.Add(card.Root);
            return card.Switch;
        }

        async Task Continue()
        {
            if (other != "" && Runs.Going()) { await Say("A run is going on. Continue once it has finished."); return; }
            var choices = new Hashtable { { "Bring", Bring != null && Bring.IsChecked == true }, { "Schedule", Schedule.IsChecked == true }, { "Tray", Tray.IsChecked == true }, { "Desktop", Desktop.IsChecked == true }, { "Pip", Pip.IsChecked == true }, { "Bin", Bin.IsChecked == true } };
            StartButton.Content = "One moment...";
            Stays = true;   // half of it done would be worse
            try
            {
                await Busy(Engine.Call("Set-FirstStart", "Root", App.Root, "Choices", choices, "Other", other));
                Answered = true;
            }
            finally { Stays = false; StartButton.Content = "Continue"; }
            Close();
        }
    }
}
