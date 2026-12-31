// A page with something to pick at the left (Side, a panel) and a text at the right (Text).

using System.Windows;
using System.Windows.Controls;

namespace UpdateWindowsApp
{
    public class TextPage : BarPage
    {
        public Grid Side;
        public TextBox Text;

        public TextPage(string title, string summary = "", double width = 1000, double height = 640, double sideWidth = 240) : base(title, width, height)
        {
            MinWidth = 640; MinHeight = 400;
            Build(@"<Grid><Grid.RowDefinitions><RowDefinition Height=""*""/><RowDefinition Height=""Auto""/></Grid.RowDefinitions>
  <Grid Margin=""24,12,24,16""><Grid.RowDefinitions><RowDefinition Height=""Auto""/><RowDefinition Height=""Auto""/><RowDefinition Height=""Auto""/><RowDefinition Height=""*""/></Grid.RowDefinitions>
    <TextBlock x:Name=""Head"" Style=""{StaticResource Title}""/>
    <TextBlock x:Name=""Summary"" Grid.Row=""1"" Style=""{StaticResource Lead}""/>
    <WrapPanel x:Name=""Filters"" Grid.Row=""2""/>
    <Grid Grid.Row=""3"" Margin=""0,12,0,0""><Grid.ColumnDefinitions><ColumnDefinition x:Name=""SideColumn"" MinWidth=""120""/><ColumnDefinition Width=""8""/><ColumnDefinition Width=""*"" MinWidth=""200""/></Grid.ColumnDefinitions>
      <Grid x:Name=""Side""/>
      <GridSplitter Grid.Column=""1"" HorizontalAlignment=""Stretch"" Background=""Transparent"" Focusable=""False""/>
      <Border Grid.Column=""2"" Style=""{StaticResource CardBorder}"">
        <TextBox x:Name=""Text"" IsReadOnly=""True"" AcceptsReturn=""True"" FontFamily=""Consolas"" FontSize=""12"" Margin=""1"" Padding=""12,10"" TextWrapping=""NoWrap"" VerticalScrollBarVisibility=""Auto"" HorizontalScrollBarVisibility=""Auto"">
          <TextBox.Template><ControlTemplate TargetType=""TextBox"">
            <Grid Background=""Transparent""><ScrollViewer x:Name=""PART_ContentHost"" Padding=""{TemplateBinding Padding}"" Focusable=""False"">
              <ScrollViewer.Resources><SolidColorBrush x:Key=""{x:Static SystemColors.ControlBrushKey}"" Color=""Transparent""/></ScrollViewer.Resources></ScrollViewer>
              <Border x:Name=""Line"" BorderThickness=""0,0,0,2"" CornerRadius=""4"" BorderBrush=""{DynamicResource Accent}"" Visibility=""Hidden"" IsHitTestVisible=""False""/></Grid>
            <ControlTemplate.Triggers><Trigger Property=""IsKeyboardFocused"" Value=""True""><Setter TargetName=""Line"" Property=""Visibility"" Value=""Visible""/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></TextBox.Template>
        </TextBox>
      </Border>
    </Grid>
  </Grid>
  <Border Grid.Row=""1"" Style=""{StaticResource BarBorder}""><DockPanel Margin=""24,12"" LastChildFill=""True"">
    <StackPanel x:Name=""Bar"" DockPanel.Dock=""Right"" Orientation=""Horizontal"" VerticalAlignment=""Center""/>
    <TextBlock x:Name=""Count"" VerticalAlignment=""Center"" TextWrapping=""Wrap"" AutomationProperties.LiveSetting=""Polite""/>
  </DockPanel></Border>
</Grid>");
            Side = Part<Grid>("Side"); Text = Part<TextBox>("Text");
            Summary.Text = summary ?? "";
            Part<ColumnDefinition>("SideColumn").Width = new GridLength(sideWidth);
        }

        // Shows this line at the top of the text (from 0).
        public void ScrollTo(int line)
        {
            // (A long line may be drawn as several.)
            int at = 0;
            for (int i = 0; i < line && at >= 0; i++) { at = Text.Text.IndexOf('\n', at); if (at >= 0) at++; }
            line = at <= 0 ? 0 : Text.GetLineIndexFromCharacterIndex(at);
            if (line <= 0 || line >= Text.LineCount) { Text.ScrollToHome(); return; }
            // From the end: it then stops with that line at the top.
            Text.ScrollToEnd(); Text.UpdateLayout(); Text.ScrollToLine(line);
        }
    }
}
