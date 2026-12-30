# The windows' look (WPF): colours, control styles and helpers to build a window with. Everything
# follows Windows' light or dark theme (and high contrast), also when it changes while a window is
# open. Tests build windows without showing them.
#
# HOW TO USE IT
#
# Every window is a hashtable, $ui, with at least Window (the Windows.Window); $ui.Window.Tag is the
# hashtable itself, so a handler finds its window's $ui with Get-UiRoot $control.
#
# A list window (a title, a line of text, a table, buttons at the bottom):
#   $ui = New-UiListWindow -Title 'Unused apps' -TickBoxes -Noun 'app' -Empty 'No unused apps.' -Columns @(
#       @{ Title = 'App'; Width = '*' }                          # '*': the width that is left (one column); Min: before the
#                                                                # others get narrower (200)
#       @{ Title = 'Size'; Width = 110; Align = 'Right' }
#       @{ Title = 'Last used'; Width = 200 })
#   $ui.Summary.Text = '7 apps not opened in 90 days or more.'   # under the title
#   $ui.Note.Text = 'Records go back to 3 June.'                 # small text under the table
#   $ui.UninstallButton = Add-UiBarButton $ui 'Uninstall...' -NeedsTicks   # off until a row is ticked
#   Set-UiRows $ui @(foreach ($a in $apps) { New-UiRow @($a.Name, (Format-Size $a.Bytes), $a.LastUsed) -Data $a -Sort @($null, $a.Bytes) })
#   Add-UiHandler $ui.UninstallButton 'Click' { $names = Get-UiTicked $ui | ForEach-Object { $_.Data.Name } } 'Unused apps'
#   [void](Show-UiWindow $ui)
#   $ui also has: List (the ListView; $ui.List.SelectedItem is a row), Rows, Filters (a panel above the
#   table, for New-UiComboBox and such), Bar, Count (the "2 apps ticked" text), CountNote (small text
#   under that), CloseButton. Set-UiSort $ui 1 -Down: sorted by the second column, the biggest first.
#   $ui.CountText = { param($Rows) "$($Rows.Count) apps ticked, 70 GB" }  says it in other words.
#   -Switches instead of -TickBoxes shows an on/off switch in each row (New-UiRow -Ticked: on).
#   Rows: New-UiRow @(texts) -Data $x -Ticked -Tone Dim|Good|Warning|Bad -Group 'a heading' -Tip 'tooltip'
#   -NoTick (its box can't be ticked) -Sort @(values to sort the columns by; $null: the text).
#   After setting $row.Ticked in code: Update-UiCount $ui. Changed $row.Cells: Set-UiRows again.
#
# A window of your own: give it the content as XAML (only the content; names with x:Name):
#   $ui = New-UiWindow -Title 'Compare two runs' -Width 480 -Height 260 -Xaml '<StackPanel Margin="24"><TextBlock x:Name="Head"/></StackPanel>'
#   $ui.Window.FindName('Head').Text = 'Text from data'          # never paste data into XAML: & < " break it
#   In XAML, colours are {DynamicResource Text}, and styles {StaticResource ...}:
#     colours  Window Card CardHover Stroke Divider Control ControlStroke StrongStroke Selected Track
#              Text Text2 Accent OnAccent Link Good Warning Bad WarningFill GoodFill BadFill
#     TextBlock  Title Lead Heading Caption Icon Mono     Button  AccentButton LinkButton IconButton BackButton
#              CardButton RowButton (default: the standard button)
#     Border  CardBorder BarBorder        ToggleButton  Switch DayButton        ScrollViewer  PageScroll
#   CheckBox, ComboBox, TextBox (Tag: its placeholder), ListView, ListBox, ScrollBar, ProgressBar and
#   ToolTip look right by themselves. Icons are characters: Text="&#xE713;" with Style Icon.
#   ConvertFrom-UiXaml '<Border/>' makes one element from XAML.
#
# Showing it: Show-UiWindow $ui [-Owner $window]. Without -Owner it's over the window shown last. It
#   returns when the window closes. Close it with $ui.Window.Close(); a button with IsCancel closes it on Esc.
# Timers: give a DispatcherTimer $ui in its Tag and use $Source.Tag in its 'Tick' handler: a window opened over
#   this one has a $ui of its own, which the handler would see instead.
# Handlers: Add-UiHandler $control 'Click' { param($Source, $E) ... } 'Where (for the error log)'.
#   An error in a handler would end the program: this writes it to window-errors.log instead. Inside a
#   Show-* function the block sees that function's variables. Don't use GetNewClosure() with it.
# Slow to find out what's in it: Set-UiFill $ui { ... } 'Where' fills it once it's drawn.
# Slow work in a handler: Set-UiBusy $ui $true; ...; Set-UiBusy $ui $false (Update-UiNow redraws).
#
# Pieces, each to add to a panel ($panel.Children.Add($card.Root)):
#   $card = New-UiCard -Icon 0xE713 -Title 'Settings' -Help 'What it is' -Chevron    # the whole card is a button
#   $card = New-UiCard ... -ButtonText 'Repair...' [-Accent]                         # a button at the right
#   $card = New-UiCard ... -Switch                                                   # an on/off switch
#   $card = New-UiCard ... -Control (New-UiNumberBox 120 0 600 'minutes').Root        # any control
#   $card = New-UiCard ... -Below $wideControl                                       # full width, under the help
#       $card: Root, Title, Help and Fact (TextBlocks; Fact is grey text at the right), Button (what to click)
#   $rows = New-UiRowCard @(@{ Icon = 0xE7BA; Tone = 'Warning'; Title = 'No backups'; Help = 'Backups'; Tag = 1 })
#       one card with a row per entry; $rows: Root, Buttons (in the same order)
#   New-UiHeading 'Text'       a group heading above cards
#   New-UiComboBox @('a', 'b') -Selected 'a' [-Name 'for screen readers']
#   New-UiNumberBox 120 0 600 'minutes'   @{ Root; Box (its Text is the number) }
#   New-UiDays @('Sunday')     @{ Root; Buttons (English day name -> ToggleButton, IsChecked) }
#   New-UiMeter 40 100 -Tone Accent       a bar 40% full
#   New-UiSpinner 16           a ring that turns while something goes on
#   New-UiText 'Text' 'Caption' ['Text2']      a TextBlock in a style (and colour)
#   Set-UiColor $textBlock 'Foreground' 'Good'     a colour that follows the theme

# Loads WPF (once).
function Initialize-Ui {
    if ($script:UiReady) { return }
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing
    $script:UiReady = $true
}
$script:UiReady = $false
$script:UiStyles = $null                       # the styles, read from the XAML below once
$script:UiColorSets = @{}                      # 'light', 'dark' -> their ResourceDictionary
$script:UiOpen = New-Object 'System.Collections.Generic.List[object]'   # the windows open now, newest last

# ----- Colours -----

# The colours of the light and the dark theme: name -> '#RRGGBB'.
$script:UiPalette = @{
    light = @{
        Window = '#F3F3F3'; Card = '#FBFBFB'; CardHover = '#F6F6F6'; Stroke = '#E5E5E5'; Divider = '#EBEBEB'
        Control = '#FFFFFF'; ControlStroke = '#D1D1D1'; StrongStroke = '#8A8A8A'; Selected = '#EAEAEA'; Track = '#DCDCDC'
        Text = '#1A1A1A'; Text2 = '#5D5D5D'; Accent = '#005FB8'; OnAccent = '#FFFFFF'; Link = '#003E92'
        Good = '#0F7B0F'; Warning = '#9D5D00'; Bad = '#C42B1C'; WarningFill = '#FFF4CE'; GoodFill = '#DFF6DD'; BadFill = '#FDE7E9'
    }
    dark  = @{
        Window = '#202020'; Card = '#2B2B2B'; CardHover = '#323232'; Stroke = '#3A3A3A'; Divider = '#383838'
        Control = '#373737'; ControlStroke = '#4A4A4A'; StrongStroke = '#9A9A9A'; Selected = '#2F2F2F'; Track = '#4A4A4A'
        Text = '#FFFFFF'; Text2 = '#C8C8C8'; Accent = '#60CDFF'; OnAccent = '#000000'; Link = '#99EBFF'
        Good = '#6CCB5F'; Warning = '#FCE100'; Bad = '#FF99A4'; WarningFill = '#433519'; GoodFill = '#393D1B'; BadFill = '#442726'
    }
}

# In a high contrast theme: the name in Windows.SystemColors for each colour.
$script:UiContrast = @{
    Window = 'Window'; Card = 'Window'; CardHover = 'Window'; Stroke = 'WindowText'; Divider = 'WindowText'
    Control = 'Window'; ControlStroke = 'WindowText'; StrongStroke = 'WindowText'; Selected = 'Window'; Track = 'Window'
    Text = 'WindowText'; Text2 = 'WindowText'; Accent = 'Highlight'; OnAccent = 'HighlightText'; Link = 'HotTrack'
    Good = 'WindowText'; Warning = 'WindowText'; Bad = 'WindowText'; WarningFill = 'Window'; GoodFill = 'Window'; BadFill = 'Window'
}

# A colour of the theme as '#RRGGBB', for what isn't WPF (the tray icon).
function Get-UiColor([string]$Name, [switch]$Dark = (Test-DarkMode)) { $script:UiPalette[$(if ($Dark) { 'dark' } else { 'light' })][$Name] }

# The theme's colours as brushes, to look up by name in XAML.
function Get-UiColorSet([switch]$Dark) {
    Initialize-Ui
    $contrast = [Windows.SystemParameters]::HighContrast
    $name = if ($Dark) { 'dark' } else { 'light' }
    # High contrast has a set per choice of Windows colours.
    if ($contrast) { $name = "contrast $([Windows.SystemColors]::WindowColor) $([Windows.SystemColors]::WindowTextColor) $([Windows.SystemColors]::HighlightColor) $([Windows.SystemColors]::HotTrackColor)" }
    if ($script:UiColorSets[$name]) { return $script:UiColorSets[$name] }
    $set = New-Object Windows.ResourceDictionary
    $palette = $script:UiPalette[$(if ($Dark) { 'dark' } else { 'light' })]
    foreach ($k in $palette.Keys) {
        $system = "$($script:UiContrast[$k])Color"
        $color = if ($contrast) { [Windows.SystemColors]::$system }
                 else { [Windows.Media.ColorConverter]::ConvertFromString($palette[$k]) }
        $brush = New-Object Windows.Media.SolidColorBrush $color
        $brush.Freeze()
        $set.Add($k, $brush)
    }
    $script:UiColorSets[$name] = $set
    $set
}

# Gives a control's property a colour by name; it follows the theme.
function Set-UiColor($Control, [string]$Property, [string]$Name) {
    $Control.SetResourceReference($Control.GetType()::("${Property}Property"), $Name)
}

# ----- Styles -----

$script:UiStylesXaml = @'
<ResourceDictionary xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
  <FontFamily x:Key="IconFont">Segoe Fluent Icons, Segoe MDL2 Assets</FontFamily>
  <FontFamily x:Key="TextFont">Segoe UI Variable Text, Segoe UI</FontFamily>
  <FontFamily x:Key="TitleFont">Segoe UI Variable Display, Segoe UI</FontFamily>

  <!-- Keyboard focus: a line around the control; inside it for rows, which would be cut off. -->
  <Style x:Key="Focus"><Setter Property="Control.Template"><Setter.Value><ControlTemplate>
    <Rectangle Margin="-4" RadiusX="7" RadiusY="7" StrokeThickness="2" Stroke="{DynamicResource Text}"/>
  </ControlTemplate></Setter.Value></Setter></Style>
  <Style x:Key="FocusInside"><Setter Property="Control.Template"><Setter.Value><ControlTemplate>
    <Rectangle Margin="2" RadiusX="4" RadiusY="4" StrokeThickness="2" Stroke="{DynamicResource Text}"/>
  </ControlTemplate></Setter.Value></Setter></Style>

  <!-- Text -->
  <Style x:Key="Title" TargetType="TextBlock">
    <Setter Property="FontFamily" Value="{StaticResource TitleFont}"/><Setter Property="FontSize" Value="28"/><Setter Property="FontWeight" Value="SemiBold"/>
    <Setter Property="LineHeight" Value="36"/><Setter Property="TextWrapping" Value="Wrap"/><Setter Property="TextOptions.TextFormattingMode" Value="Ideal"/>
  </Style>
  <Style x:Key="Lead" TargetType="TextBlock">
    <Setter Property="Foreground" Value="{DynamicResource Text2}"/><Setter Property="LineHeight" Value="20"/><Setter Property="TextWrapping" Value="Wrap"/><Setter Property="Margin" Value="0,4,0,0"/>
    <Style.Triggers><Trigger Property="Text" Value=""><Setter Property="Visibility" Value="Collapsed"/></Trigger></Style.Triggers>
  </Style>
  <Style x:Key="Heading" TargetType="TextBlock">
    <Setter Property="FontWeight" Value="SemiBold"/><Setter Property="LineHeight" Value="20"/><Setter Property="Margin" Value="0,20,0,8"/>
  </Style>
  <Style x:Key="Caption" TargetType="TextBlock">
    <Setter Property="FontSize" Value="12"/><Setter Property="LineHeight" Value="16"/><Setter Property="Foreground" Value="{DynamicResource Text2}"/><Setter Property="TextWrapping" Value="Wrap"/>
    <Style.Triggers><Trigger Property="Text" Value=""><Setter Property="Visibility" Value="Collapsed"/></Trigger></Style.Triggers>
  </Style>
  <Style x:Key="Icon" TargetType="TextBlock">
    <Setter Property="FontFamily" Value="{StaticResource IconFont}"/><Setter Property="FontSize" Value="16"/><Setter Property="FontWeight" Value="Normal"/><Setter Property="VerticalAlignment" Value="Center"/>
  </Style>
  <Style x:Key="Mono" TargetType="TextBlock"><Setter Property="FontFamily" Value="Consolas"/><Setter Property="FontSize" Value="12"/></Style>

  <!-- Parts there are many of (New-UiPart makes one): a card's or a row's inside, and a step to tick. -->
  <DataTemplate x:Key="CardBody"><Grid>
    <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
    <TextBlock Style="{StaticResource Icon}" Width="20" TextAlignment="Center" Margin="0,0,16,0"/>
    <StackPanel Grid.Column="1" VerticalAlignment="Center"><TextBlock TextWrapping="Wrap" LineHeight="20"/><TextBlock Style="{StaticResource Caption}"/></StackPanel>
    <TextBlock Grid.Column="2" Foreground="{DynamicResource Text2}" VerticalAlignment="Center" Margin="16,0,0,0"/>
  </Grid></DataTemplate>
  <DataTemplate x:Key="StepBox">
    <CheckBox VerticalAlignment="Top" Margin="0,0,16,10" ToolTip="Not run yet." ToolTipService.InitialShowDelay="300" ToolTipService.ShowDuration="20000"><StackPanel><TextBlock/><TextBlock Style="{StaticResource Caption}"/></StackPanel></CheckBox>
  </DataTemplate>

  <!-- Borders -->
  <Style x:Key="CardBorder" TargetType="Border">
    <Setter Property="Background" Value="{DynamicResource Card}"/><Setter Property="BorderBrush" Value="{DynamicResource Stroke}"/>
    <Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="6"/>
  </Style>
  <Style x:Key="BarBorder" TargetType="Border">
    <Setter Property="Background" Value="{DynamicResource Window}"/><Setter Property="BorderBrush" Value="{DynamicResource Stroke}"/>
    <Setter Property="BorderThickness" Value="0,1,0,0"/><Setter Property="MinHeight" Value="64"/>
  </Style>

  <!-- Buttons -->
  <Style TargetType="Button" x:Key="{x:Type Button}">
    <Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/>
    <Setter Property="Background" Value="{DynamicResource Control}"/><Setter Property="BorderBrush" Value="{DynamicResource ControlStroke}"/><Setter Property="Foreground" Value="{DynamicResource Text}"/>
    <Setter Property="BorderThickness" Value="1"/><Setter Property="Padding" Value="16,0"/><Setter Property="MinHeight" Value="32"/>
    <Setter Property="ToolTipService.ShowOnDisabled" Value="True"/>
    <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
      <Grid>
        <Border x:Name="Back" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="4"/>
        <ContentPresenter x:Name="Body" Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
      </Grid>
      <ControlTemplate.Triggers>
        <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Back" Property="Background" Value="{DynamicResource CardHover}"/></Trigger>
        <Trigger Property="IsPressed" Value="True"><Setter TargetName="Back" Property="Background" Value="{DynamicResource Card}"/><Setter Property="Foreground" Value="{DynamicResource Text2}"/></Trigger>
        <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Body" Property="Opacity" Value="0.4"/></Trigger>
      </ControlTemplate.Triggers>
    </ControlTemplate></Setter.Value></Setter>
  </Style>
  <Style x:Key="AccentButton" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
    <Setter Property="Background" Value="{DynamicResource Accent}"/><Setter Property="BorderBrush" Value="{DynamicResource Accent}"/><Setter Property="Foreground" Value="{DynamicResource OnAccent}"/>
    <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
      <Grid>
        <Border x:Name="Back" Background="{TemplateBinding Background}" CornerRadius="4"/>
        <ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
      </Grid>
      <ControlTemplate.Triggers>
        <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Back" Property="Opacity" Value="0.9"/></Trigger>
        <Trigger Property="IsPressed" Value="True"><Setter TargetName="Back" Property="Opacity" Value="0.8"/></Trigger>
        <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Back" Property="Background" Value="{DynamicResource Track}"/><Setter Property="Foreground" Value="{DynamicResource Text2}"/></Trigger>
      </ControlTemplate.Triggers>
    </ControlTemplate></Setter.Value></Setter>
  </Style>
  <Style x:Key="LinkButton" TargetType="Button">
    <Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/><Setter Property="Foreground" Value="{DynamicResource Link}"/><Setter Property="Cursor" Value="Hand"/><Setter Property="VerticalAlignment" Value="Center"/>
    <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
      <Border Background="Transparent"><ContentPresenter x:Name="Body"/></Border>
      <ControlTemplate.Triggers>
        <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Body" Property="Opacity" Value="0.8"/></Trigger>
        <Trigger Property="IsPressed" Value="True"><Setter TargetName="Body" Property="Opacity" Value="0.6"/></Trigger>
        <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Body" Property="Opacity" Value="0.4"/></Trigger>
      </ControlTemplate.Triggers>
    </ControlTemplate></Setter.Value></Setter>
  </Style>
  <Style x:Key="BackButton" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
    <Setter Property="Background" Value="Transparent"/><Setter Property="BorderBrush" Value="Transparent"/><Setter Property="Padding" Value="8,0,10,0"/><Setter Property="MinHeight" Value="30"/><Setter Property="Foreground" Value="{DynamicResource Text2}"/>
  </Style>
  <Style x:Key="IconButton" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
    <Setter Property="Background" Value="Transparent"/><Setter Property="BorderBrush" Value="Transparent"/><Setter Property="Padding" Value="0"/><Setter Property="Width" Value="32"/>
    <Setter Property="FontFamily" Value="{StaticResource IconFont}"/><Setter Property="FontSize" Value="12"/>
  </Style>
  <Style x:Key="CardButton" TargetType="Button">
    <Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/><Setter Property="Foreground" Value="{DynamicResource Text}"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/>
    <Setter Property="ToolTipService.ShowOnDisabled" Value="True"/>
    <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
      <Border x:Name="Back" Background="{DynamicResource Card}" BorderBrush="{DynamicResource Stroke}" BorderThickness="1" CornerRadius="6"><ContentPresenter x:Name="Body"/></Border>
      <ControlTemplate.Triggers>
        <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Back" Property="Background" Value="{DynamicResource CardHover}"/></Trigger>
        <Trigger Property="IsPressed" Value="True"><Setter TargetName="Back" Property="Background" Value="{DynamicResource Card}"/><Setter Property="Foreground" Value="{DynamicResource Text2}"/></Trigger>
        <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Body" Property="Opacity" Value="0.4"/></Trigger>
      </ControlTemplate.Triggers>
    </ControlTemplate></Setter.Value></Setter>
  </Style>
  <Style x:Key="RowButton" TargetType="Button">
    <Setter Property="FocusVisualStyle" Value="{StaticResource FocusInside}"/><Setter Property="Foreground" Value="{DynamicResource Text}"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/>
    <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
      <Grid Background="Transparent"><Border x:Name="Back" CornerRadius="4" Margin="3"/><ContentPresenter/></Grid>
      <ControlTemplate.Triggers>
        <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Back" Property="Background" Value="{DynamicResource CardHover}"/></Trigger>
        <Trigger Property="IsPressed" Value="True"><Setter Property="Foreground" Value="{DynamicResource Text2}"/></Trigger>
      </ControlTemplate.Triggers>
    </ControlTemplate></Setter.Value></Setter>
  </Style>

  <!-- Navigation: NavItem for pages, NavButton for what opens a window. -->
  <Style x:Key="NavItem" TargetType="RadioButton">
    <Setter Property="FocusVisualStyle" Value="{StaticResource FocusInside}"/><Setter Property="Foreground" Value="{DynamicResource Text}"/><Setter Property="Height" Value="36"/><Setter Property="Margin" Value="0,0,0,4"/>
    <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
      <Grid Background="Transparent">
        <Border x:Name="Back" CornerRadius="4"/>
        <Border x:Name="Mark" Width="3" Height="16" CornerRadius="1.5" HorizontalAlignment="Left" Background="{DynamicResource Accent}" Visibility="Hidden"/>
        <ContentPresenter Margin="12,0" VerticalAlignment="Center"/>
      </Grid>
      <ControlTemplate.Triggers>
        <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Back" Property="Background" Value="{DynamicResource Selected}"/></Trigger>
        <Trigger Property="IsPressed" Value="True"><Setter TargetName="Back" Property="Opacity" Value="0.7"/></Trigger>
        <Trigger Property="IsChecked" Value="True"><Setter TargetName="Back" Property="Background" Value="{DynamicResource Selected}"/><Setter TargetName="Mark" Property="Visibility" Value="Visible"/><Setter Property="FontWeight" Value="SemiBold"/></Trigger>
      </ControlTemplate.Triggers>
    </ControlTemplate></Setter.Value></Setter>
  </Style>
  <Style x:Key="NavButton" TargetType="Button">
    <Setter Property="FocusVisualStyle" Value="{StaticResource FocusInside}"/><Setter Property="Foreground" Value="{DynamicResource Text}"/><Setter Property="Height" Value="36"/><Setter Property="Margin" Value="0,0,0,4"/>
    <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
      <Grid Background="Transparent"><Border x:Name="Back" CornerRadius="4"/><ContentPresenter Margin="12,0" HorizontalAlignment="Left" VerticalAlignment="Center"/></Grid>
      <ControlTemplate.Triggers>
        <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Back" Property="Background" Value="{DynamicResource Selected}"/></Trigger>
        <Trigger Property="IsPressed" Value="True"><Setter TargetName="Back" Property="Opacity" Value="0.7"/></Trigger>
      </ControlTemplate.Triggers>
    </ControlTemplate></Setter.Value></Setter>
  </Style>

  <!-- Check box, switch, day button -->
  <Style TargetType="CheckBox" x:Key="{x:Type CheckBox}">
    <Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/><Setter Property="Foreground" Value="{DynamicResource Text}"/><Setter Property="MinHeight" Value="20"/><Setter Property="VerticalContentAlignment" Value="Center"/>
    <Setter Property="HorizontalAlignment" Value="Left"/>
    <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
      <Grid x:Name="All" Background="Transparent"><Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
        <Border x:Name="Box" Width="18" Height="18" CornerRadius="3" BorderThickness="1" BorderBrush="{DynamicResource StrongStroke}" Background="{DynamicResource Control}" VerticalAlignment="Center">
          <TextBlock x:Name="Tick" FontFamily="{StaticResource IconFont}" FontSize="12" Text="&#xE73E;" Foreground="{DynamicResource OnAccent}" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Hidden"/>
        </Border>
        <ContentPresenter x:Name="Body" Grid.Column="1" Margin="10,0,0,0" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/>
      </Grid>
      <ControlTemplate.Triggers>
        <Trigger Property="HasContent" Value="False"><Setter TargetName="Body" Property="Visibility" Value="Collapsed"/></Trigger>
        <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="{DynamicResource Text2}"/></Trigger>
        <Trigger Property="IsChecked" Value="True"><Setter TargetName="Box" Property="Background" Value="{DynamicResource Accent}"/><Setter TargetName="Box" Property="BorderBrush" Value="{DynamicResource Accent}"/><Setter TargetName="Tick" Property="Visibility" Value="Visible"/></Trigger>
        <Trigger Property="IsChecked" Value="{x:Null}"><Setter TargetName="Box" Property="Background" Value="{DynamicResource Accent}"/><Setter TargetName="Box" Property="BorderBrush" Value="{DynamicResource Accent}"/><Setter TargetName="Tick" Property="Text" Value="&#xE738;"/><Setter TargetName="Tick" Property="Visibility" Value="Visible"/></Trigger>
        <Trigger Property="IsPressed" Value="True"><Setter TargetName="Box" Property="Opacity" Value="0.8"/></Trigger>
        <Trigger Property="IsEnabled" Value="False"><Setter TargetName="All" Property="Opacity" Value="0.4"/></Trigger>
      </ControlTemplate.Triggers>
    </ControlTemplate></Setter.Value></Setter>
  </Style>
  <Style x:Key="Switch" TargetType="ToggleButton">
    <Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/><Setter Property="Foreground" Value="{DynamicResource Text2}"/><Setter Property="VerticalAlignment" Value="Center"/><Setter Property="ToolTipService.ShowOnDisabled" Value="True"/>
    <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToggleButton">
      <StackPanel x:Name="All" Orientation="Horizontal" Background="Transparent">
        <TextBlock x:Name="Word" Text="Off" MinWidth="24" TextAlignment="Right" VerticalAlignment="Center" Margin="0,0,12,0"/>
        <Border x:Name="Back" Width="40" Height="20" CornerRadius="10" BorderThickness="1" BorderBrush="{DynamicResource StrongStroke}" Background="{DynamicResource Control}">
          <Ellipse x:Name="Knob" Width="12" Height="12" Margin="3,0" HorizontalAlignment="Left" Fill="{DynamicResource Text2}"/>
        </Border>
      </StackPanel>
      <ControlTemplate.Triggers>
        <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Back" Property="BorderBrush" Value="{DynamicResource Text2}"/></Trigger>
        <Trigger Property="IsChecked" Value="True">
          <Setter TargetName="Word" Property="Text" Value="On"/><Setter TargetName="Back" Property="Background" Value="{DynamicResource Accent}"/><Setter TargetName="Back" Property="BorderBrush" Value="{DynamicResource Accent}"/>
          <Setter TargetName="Knob" Property="HorizontalAlignment" Value="Right"/><Setter TargetName="Knob" Property="Fill" Value="{DynamicResource OnAccent}"/>
        </Trigger>
        <Trigger Property="IsPressed" Value="True"><Setter TargetName="Back" Property="Opacity" Value="0.8"/></Trigger>
        <Trigger Property="IsEnabled" Value="False"><Setter TargetName="All" Property="Opacity" Value="0.4"/></Trigger>
      </ControlTemplate.Triggers>
    </ControlTemplate></Setter.Value></Setter>
  </Style>
  <Style x:Key="DayButton" TargetType="ToggleButton">
    <Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/><Setter Property="Foreground" Value="{DynamicResource Text}"/><Setter Property="Width" Value="42"/><Setter Property="Height" Value="32"/>
    <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToggleButton">
      <Grid x:Name="All">
        <Border x:Name="Back" Background="{DynamicResource Control}" BorderBrush="{DynamicResource ControlStroke}" BorderThickness="1" CornerRadius="4"/>
        <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
      </Grid>
      <ControlTemplate.Triggers>
        <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Back" Property="Background" Value="{DynamicResource CardHover}"/></Trigger>
        <Trigger Property="IsChecked" Value="True"><Setter TargetName="Back" Property="Background" Value="{DynamicResource Accent}"/><Setter TargetName="Back" Property="BorderBrush" Value="{DynamicResource Accent}"/><Setter Property="Foreground" Value="{DynamicResource OnAccent}"/></Trigger>
        <Trigger Property="IsPressed" Value="True"><Setter TargetName="Back" Property="Opacity" Value="0.8"/></Trigger>
        <Trigger Property="IsEnabled" Value="False"><Setter TargetName="All" Property="Opacity" Value="0.4"/></Trigger>
      </ControlTemplate.Triggers>
    </ControlTemplate></Setter.Value></Setter>
  </Style>

  <!-- Text box: Tag is the text shown while it's empty. -->
  <Style TargetType="TextBox" x:Key="{x:Type TextBox}">
    <Setter Property="Foreground" Value="{DynamicResource Text}"/><Setter Property="CaretBrush" Value="{DynamicResource Text}"/><Setter Property="SelectionBrush" Value="{DynamicResource Accent}"/>
    <Setter Property="Background" Value="{DynamicResource Control}"/><Setter Property="MinHeight" Value="32"/><Setter Property="Padding" Value="8,0"/><Setter Property="VerticalContentAlignment" Value="Center"/><Setter Property="FocusVisualStyle" Value="{x:Null}"/>
    <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
      <Grid x:Name="All">
        <Border x:Name="Back" Background="{TemplateBinding Background}" BorderBrush="{DynamicResource ControlStroke}" BorderThickness="1" CornerRadius="4"/>
        <Border x:Name="Line" BorderBrush="{DynamicResource StrongStroke}" BorderThickness="0,0,0,1" CornerRadius="4"/>
        <TextBlock x:Name="Hint" Text="{Binding Tag, RelativeSource={RelativeSource TemplatedParent}}" Foreground="{DynamicResource Text2}" Margin="{TemplateBinding Padding}" Padding="3,0,0,0" VerticalAlignment="{TemplateBinding VerticalContentAlignment}" TextTrimming="CharacterEllipsis" IsHitTestVisible="False" Visibility="Collapsed"/>
        <ScrollViewer x:Name="PART_ContentHost" VerticalAlignment="{TemplateBinding VerticalContentAlignment}" Focusable="False"/>
      </Grid>
      <ControlTemplate.Triggers>
        <Trigger Property="Text" Value=""><Setter TargetName="Hint" Property="Visibility" Value="Visible"/></Trigger>
        <Trigger Property="AcceptsReturn" Value="True"><Setter TargetName="PART_ContentHost" Property="VerticalAlignment" Value="Stretch"/></Trigger>
        <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Back" Property="Background" Value="{DynamicResource CardHover}"/></Trigger>
        <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Line" Property="BorderBrush" Value="{DynamicResource Accent}"/><Setter TargetName="Line" Property="BorderThickness" Value="0,0,0,2"/><Setter TargetName="Back" Property="Background" Value="{DynamicResource Control}"/></Trigger>
        <Trigger Property="IsEnabled" Value="False"><Setter TargetName="All" Property="Opacity" Value="0.4"/></Trigger>
      </ControlTemplate.Triggers>
    </ControlTemplate></Setter.Value></Setter>
    <Style.Triggers><Trigger Property="AcceptsReturn" Value="True"><Setter Property="VerticalContentAlignment" Value="Top"/><Setter Property="Padding" Value="8,6"/></Trigger></Style.Triggers>
  </Style>

  <!-- Combo box (picking from a list, not typing) -->
  <Style TargetType="ComboBoxItem" x:Key="{x:Type ComboBoxItem}">
    <Setter Property="FocusVisualStyle" Value="{x:Null}"/><Setter Property="Foreground" Value="{DynamicResource Text}"/>
    <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBoxItem">
      <Grid Background="Transparent" MinHeight="36">
        <Border x:Name="Back" CornerRadius="4" Margin="4,2"/>
        <Border x:Name="Mark" Width="3" Height="16" CornerRadius="1.5" Margin="4,0" HorizontalAlignment="Left" Background="{DynamicResource Accent}" Visibility="Hidden"/>
        <ContentPresenter Margin="15,0,12,0" VerticalAlignment="Center"/>
      </Grid>
      <ControlTemplate.Triggers>
        <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="Back" Property="Background" Value="{DynamicResource Accent}"/><Setter Property="Foreground" Value="{DynamicResource OnAccent}"/></Trigger>
        <Trigger Property="IsSelected" Value="True"><Setter TargetName="Mark" Property="Visibility" Value="Visible"/></Trigger>
        <MultiTrigger><MultiTrigger.Conditions><Condition Property="IsHighlighted" Value="True"/><Condition Property="IsSelected" Value="True"/></MultiTrigger.Conditions><Setter TargetName="Mark" Property="Background" Value="{DynamicResource OnAccent}"/></MultiTrigger>
      </ControlTemplate.Triggers>
    </ControlTemplate></Setter.Value></Setter>
  </Style>
  <Style TargetType="ComboBox" x:Key="{x:Type ComboBox}">
    <Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/><Setter Property="Foreground" Value="{DynamicResource Text}"/><Setter Property="MinHeight" Value="32"/><Setter Property="MinWidth" Value="120"/>
    <Setter Property="MaxDropDownHeight" Value="380"/><Setter Property="ScrollViewer.HorizontalScrollBarVisibility" Value="Disabled"/>
    <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox">
      <Grid x:Name="All">
        <ToggleButton Focusable="False" ClickMode="Press" IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}">
          <ToggleButton.Template><ControlTemplate TargetType="ToggleButton">
            <Border x:Name="Back" Background="{DynamicResource Control}" BorderBrush="{DynamicResource ControlStroke}" BorderThickness="1" CornerRadius="4">
              <TextBlock FontFamily="{StaticResource IconFont}" FontSize="12" Text="&#xE70D;" Foreground="{DynamicResource Text2}" Margin="0,0,11,0" HorizontalAlignment="Right" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Back" Property="Background" Value="{DynamicResource CardHover}"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></ToggleButton.Template>
        </ToggleButton>
        <ContentPresenter Content="{TemplateBinding SelectionBoxItem}" ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}" Margin="11,0,34,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
        <Popup x:Name="PART_Popup" IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" VerticalOffset="2" HorizontalOffset="-8" AllowsTransparency="True" Focusable="False">
          <Border Margin="8,0,8,10" MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}" MaxHeight="{TemplateBinding MaxDropDownHeight}" Background="{DynamicResource Card}" BorderBrush="{DynamicResource ControlStroke}" BorderThickness="1" CornerRadius="8" Padding="0,2">
            <Border.Effect><DropShadowEffect BlurRadius="8" ShadowDepth="2" Opacity="0.2"/></Border.Effect>
            <ScrollViewer VerticalScrollBarVisibility="Auto"><ItemsPresenter KeyboardNavigation.DirectionalNavigation="Contained"/></ScrollViewer>
          </Border>
        </Popup>
      </Grid>
      <ControlTemplate.Triggers><Trigger Property="IsEnabled" Value="False"><Setter TargetName="All" Property="Opacity" Value="0.4"/></Trigger></ControlTemplate.Triggers>
    </ControlTemplate></Setter.Value></Setter>
  </Style>

  <!-- Scroll bars -->
  <Style x:Key="ScrollPage" TargetType="RepeatButton">
    <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
    <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter>
  </Style>
  <Style x:Key="ScrollThumb" TargetType="Thumb">
    <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
      <Border Background="Transparent"><Border x:Name="Bar" Background="{DynamicResource StrongStroke}" CornerRadius="2" Margin="{TemplateBinding Padding}"/></Border>
      <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bar" Property="Margin" Value="3"/><Setter TargetName="Bar" Property="CornerRadius" Value="3"/></Trigger></ControlTemplate.Triggers>
    </ControlTemplate></Setter.Value></Setter>
  </Style>
  <Style TargetType="ScrollBar" x:Key="{x:Type ScrollBar}">
    <Setter Property="Width" Value="12"/><Setter Property="MinWidth" Value="12"/>
    <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
      <Grid Background="Transparent"><Track x:Name="PART_Track" IsDirectionReversed="True">
        <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource ScrollPage}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
        <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource ScrollPage}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
        <Track.Thumb><Thumb Style="{StaticResource ScrollThumb}" Padding="5,2,4,2" MinHeight="32"/></Track.Thumb>
      </Track></Grid>
    </ControlTemplate></Setter.Value></Setter>
    <Style.Triggers><Trigger Property="Orientation" Value="Horizontal">
      <Setter Property="Width" Value="Auto"/><Setter Property="MinWidth" Value="0"/><Setter Property="Height" Value="12"/><Setter Property="MinHeight" Value="12"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
        <Grid Background="Transparent"><Track x:Name="PART_Track">
          <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource ScrollPage}" Command="ScrollBar.PageLeftCommand"/></Track.DecreaseRepeatButton>
          <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource ScrollPage}" Command="ScrollBar.PageRightCommand"/></Track.IncreaseRepeatButton>
          <Track.Thumb><Thumb Style="{StaticResource ScrollThumb}" Padding="2,5,2,4" MinWidth="32"/></Track.Thumb>
        </Track></Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Trigger></Style.Triggers>
  </Style>

  <!-- For a page that scrolls: the bar lies over its right margin, so nothing moves when it appears. -->
  <Style x:Key="PageScroll" TargetType="ScrollViewer">
    <Setter Property="Focusable" Value="False"/><Setter Property="VerticalScrollBarVisibility" Value="Auto"/>
    <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollViewer"><Grid>
      <ScrollContentPresenter x:Name="PART_ScrollContentPresenter" CanContentScroll="{TemplateBinding CanContentScroll}"/>
      <ScrollBar x:Name="PART_VerticalScrollBar" HorizontalAlignment="Right" Minimum="0" Maximum="{TemplateBinding ScrollableHeight}" ViewportSize="{TemplateBinding ViewportHeight}" Value="{Binding Path=VerticalOffset, RelativeSource={RelativeSource TemplatedParent}, Mode=OneWay}" Visibility="{TemplateBinding ComputedVerticalScrollBarVisibility}"/>
    </Grid></ControlTemplate></Setter.Value></Setter>
  </Style>

  <!-- Bars (a drive's space, a run's progress) -->
  <Style TargetType="ProgressBar" x:Key="{x:Type ProgressBar}">
    <Setter Property="Height" Value="4"/><Setter Property="Foreground" Value="{DynamicResource Accent}"/><Setter Property="Background" Value="{DynamicResource Track}"/>
    <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ProgressBar">
      <Grid><Border x:Name="PART_Track" Background="{TemplateBinding Background}" CornerRadius="2"/><Border x:Name="PART_Indicator" Background="{TemplateBinding Foreground}" CornerRadius="2" HorizontalAlignment="Left"/></Grid>
    </ControlTemplate></Setter.Value></Setter>
  </Style>

  <Style TargetType="ToolTip" x:Key="{x:Type ToolTip}">
    <Setter Property="Foreground" Value="{DynamicResource Text}"/><Setter Property="FontSize" Value="12"/><Setter Property="MaxWidth" Value="380"/><Setter Property="HasDropShadow" Value="False"/>
    <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToolTip">
      <Border Background="{DynamicResource Card}" BorderBrush="{DynamicResource ControlStroke}" BorderThickness="1" CornerRadius="4" Padding="9,6,9,7">
        <ContentPresenter><ContentPresenter.Resources><Style TargetType="TextBlock"><Setter Property="TextWrapping" Value="Wrap"/></Style></ContentPresenter.Resources></ContentPresenter>
      </Border>
    </ControlTemplate></Setter.Value></Setter>
  </Style>

  <!-- Lists: a plain one to pick from (ListBox), and tables (ListView with a GridView). -->
  <Style TargetType="ListBoxItem" x:Key="{x:Type ListBoxItem}">
    <Setter Property="FocusVisualStyle" Value="{StaticResource FocusInside}"/><Setter Property="Foreground" Value="{DynamicResource Text}"/>
    <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
      <Grid Background="Transparent" MinHeight="36">
        <Border x:Name="Back" CornerRadius="4" Margin="4,2"/>
        <Border x:Name="Mark" Width="3" Height="16" CornerRadius="1.5" Margin="4,0" HorizontalAlignment="Left" Background="{DynamicResource Accent}" Visibility="Hidden"/>
        <ContentPresenter Margin="16,0,12,0" VerticalAlignment="Center"/>
      </Grid>
      <ControlTemplate.Triggers>
        <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Back" Property="Background" Value="{DynamicResource CardHover}"/></Trigger>
        <Trigger Property="IsSelected" Value="True"><Setter TargetName="Back" Property="Background" Value="{DynamicResource Selected}"/><Setter TargetName="Mark" Property="Visibility" Value="Visible"/></Trigger>
      </ControlTemplate.Triggers>
    </ControlTemplate></Setter.Value></Setter>
  </Style>
  <Style TargetType="ListBox" x:Key="{x:Type ListBox}">
    <Setter Property="Foreground" Value="{DynamicResource Text}"/><Setter Property="ScrollViewer.HorizontalScrollBarVisibility" Value="Disabled"/><Setter Property="VirtualizingPanel.IsVirtualizing" Value="True"/>
    <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBox">
      <Border Background="{DynamicResource Card}" BorderBrush="{DynamicResource Stroke}" BorderThickness="1" CornerRadius="6" Padding="0,2"><ScrollViewer Focusable="False"><ItemsPresenter/></ScrollViewer></Border>
    </ControlTemplate></Setter.Value></Setter>
  </Style>
  <Style TargetType="GridViewColumnHeader" x:Key="{x:Type GridViewColumnHeader}">
    <Setter Property="Foreground" Value="{DynamicResource Text2}"/><Setter Property="FontSize" Value="12"/><Setter Property="Height" Value="36"/><Setter Property="Padding" Value="6,0"/><Setter Property="HorizontalContentAlignment" Value="Left"/>
    <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="GridViewColumnHeader">
      <Grid Background="Transparent">
        <ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="Center"/>
        <Thumb x:Name="PART_HeaderGripper" HorizontalAlignment="Right" Width="8" Cursor="SizeWE"><Thumb.Template><ControlTemplate TargetType="Thumb"><Border Background="Transparent"/></ControlTemplate></Thumb.Template></Thumb>
      </Grid>
      <ControlTemplate.Triggers>
        <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="{DynamicResource Text}"/></Trigger>
        <Trigger Property="Role" Value="Padding"><Setter TargetName="PART_HeaderGripper" Property="Visibility" Value="Collapsed"/></Trigger>
      </ControlTemplate.Triggers>
    </ControlTemplate></Setter.Value></Setter>
  </Style>
  <Style x:Key="{x:Static GridView.GridViewScrollViewerStyleKey}" TargetType="ScrollViewer">
    <Setter Property="Focusable" Value="False"/>
    <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollViewer">
      <Grid><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
        <Border Grid.ColumnSpan="2" BorderBrush="{DynamicResource Stroke}" BorderThickness="0,0,0,1">
          <ScrollViewer DockPanel.Dock="Top" HorizontalScrollBarVisibility="Hidden" VerticalScrollBarVisibility="Hidden" Focusable="False">
            <GridViewHeaderRowPresenter Margin="10,0" AllowsColumnReorder="False"
              Columns="{Binding Path=TemplatedParent.View.Columns, RelativeSource={RelativeSource TemplatedParent}}"
              ColumnHeaderContainerStyle="{Binding Path=TemplatedParent.View.ColumnHeaderContainerStyle, RelativeSource={RelativeSource TemplatedParent}}"/>
          </ScrollViewer>
        </Border>
        <ScrollContentPresenter x:Name="PART_ScrollContentPresenter" Grid.Row="1" KeyboardNavigation.DirectionalNavigation="Local" CanContentScroll="{TemplateBinding CanContentScroll}"/>
        <ScrollBar x:Name="PART_VerticalScrollBar" Grid.Row="1" Grid.Column="1" Minimum="0" Maximum="{TemplateBinding ScrollableHeight}" ViewportSize="{TemplateBinding ViewportHeight}" Value="{Binding Path=VerticalOffset, RelativeSource={RelativeSource TemplatedParent}, Mode=OneWay}" Visibility="{TemplateBinding ComputedVerticalScrollBarVisibility}"/>
        <ScrollBar x:Name="PART_HorizontalScrollBar" Grid.Row="2" Orientation="Horizontal" Minimum="0" Maximum="{TemplateBinding ScrollableWidth}" ViewportSize="{TemplateBinding ViewportWidth}" Value="{Binding Path=HorizontalOffset, RelativeSource={RelativeSource TemplatedParent}, Mode=OneWay}" Visibility="{TemplateBinding ComputedHorizontalScrollBarVisibility}"/>
      </Grid>
    </ControlTemplate></Setter.Value></Setter>
  </Style>
  <Style TargetType="ListViewItem" x:Key="{x:Type ListViewItem}">
    <Setter Property="FocusVisualStyle" Value="{StaticResource FocusInside}"/><Setter Property="Foreground" Value="{DynamicResource Text}"/><Setter Property="Background" Value="Transparent"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/>
    <Setter Property="ToolTip" Value="{Binding Tip}"/><Setter Property="AutomationProperties.Name" Value="{Binding Said}"/>
    <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListViewItem">
      <Border x:Name="Back" Background="{TemplateBinding Background}" BorderBrush="{DynamicResource Divider}" BorderThickness="0,0,0,1" MinHeight="40">
        <Grid><Border x:Name="Mark" Width="3" Height="16" CornerRadius="1.5" HorizontalAlignment="Left" Background="{DynamicResource Accent}" Visibility="Hidden"/>
          <GridViewRowPresenter Margin="10,0" VerticalAlignment="Center" Content="{TemplateBinding Content}" Columns="{TemplateBinding GridView.ColumnCollection}"/></Grid>
      </Border>
      <ControlTemplate.Triggers>
        <MultiDataTrigger><MultiDataTrigger.Conditions><Condition Binding="{Binding Ticked}" Value="True"/><Condition Binding="{Binding Tag, RelativeSource={RelativeSource AncestorType=ListView}}" Value="Marks"/></MultiDataTrigger.Conditions>
          <Setter TargetName="Back" Property="Background" Value="{DynamicResource Selected}"/></MultiDataTrigger>
        <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Back" Property="Background" Value="{DynamicResource CardHover}"/></Trigger>
        <Trigger Property="IsSelected" Value="True"><Setter TargetName="Back" Property="Background" Value="{DynamicResource Selected}"/><Setter TargetName="Mark" Property="Visibility" Value="Visible"/></Trigger>
      </ControlTemplate.Triggers>
    </ControlTemplate></Setter.Value></Setter>
    <Style.Triggers>
      <DataTrigger Binding="{Binding Tone}" Value="Dim"><Setter Property="Foreground" Value="{DynamicResource Text2}"/></DataTrigger>
      <DataTrigger Binding="{Binding Tone}" Value="Good"><Setter Property="Foreground" Value="{DynamicResource Good}"/></DataTrigger>
      <DataTrigger Binding="{Binding Tone}" Value="Warning"><Setter Property="Foreground" Value="{DynamicResource Warning}"/></DataTrigger>
      <DataTrigger Binding="{Binding Tone}" Value="Bad"><Setter Property="Foreground" Value="{DynamicResource Bad}"/></DataTrigger>
    </Style.Triggers>
  </Style>
  <Style TargetType="ListView" x:Key="{x:Type ListView}">
    <Setter Property="Foreground" Value="{DynamicResource Text}"/><Setter Property="SelectionMode" Value="Single"/>
    <Setter Property="ScrollViewer.HorizontalScrollBarVisibility" Value="Auto"/><Setter Property="ScrollViewer.VerticalScrollBarVisibility" Value="Auto"/><Setter Property="ScrollViewer.CanContentScroll" Value="True"/>
    <Setter Property="VirtualizingPanel.IsVirtualizing" Value="True"/><Setter Property="VirtualizingPanel.VirtualizationMode" Value="Recycling"/><Setter Property="VirtualizingPanel.IsVirtualizingWhenGrouping" Value="True"/><Setter Property="VirtualizingPanel.ScrollUnit" Value="Pixel"/>
    <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListView">
      <Border Background="{DynamicResource Card}" BorderBrush="{DynamicResource Stroke}" BorderThickness="1" CornerRadius="6" Padding="0,0,0,3">
        <ScrollViewer Style="{DynamicResource {x:Static GridView.GridViewScrollViewerStyleKey}}"><ItemsPresenter/></ScrollViewer>
      </Border>
    </ControlTemplate></Setter.Value></Setter>
  </Style>
</ResourceDictionary>
'@

# One element from XAML. The WPF and x: namespaces are added when missing.
function ConvertFrom-UiXaml([string]$Xaml) {
    Initialize-Ui
    if ($Xaml -notmatch 'schemas\.microsoft\.com/winfx/2006/xaml/presentation') {
        $Xaml = ([regex]'^\s*<([\w.]+)').Replace($Xaml, '<$1 xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"', 1)
    }
    [Windows.Markup.XamlReader]::Parse($Xaml)
}

# The styles above; Get-UiStyle gives one by name, for elements made in code.
function Get-UiStyleSet {
    if (-not $script:UiStyles) { $script:UiStyles = ConvertFrom-UiXaml $script:UiStylesXaml }
    $script:UiStyles
}
function Get-UiStyle([string]$Name) { (Get-UiStyleSet)[$Name] }

# A new copy of one of the styles' DataTemplates: much quicker than making its elements one by one here.
function New-UiPart([string]$Name) { (Get-UiStyleSet)[$Name].LoadContent() }

# ----- Windows -----

# A window: @{ Window; Dark; Follow }. $Xaml: what's in it. $Dark: given, the window stays that way;
# otherwise it follows Windows. $Fixed: a dialog as tall as what's in it.
function New-UiWindow([string]$Title = 'Update Windows', [double]$Width = 860, [double]$Height = 560, [double]$MinWidth = 560, [double]$MinHeight = 360,
                      [string]$Xaml, [switch]$Fixed, [switch]$Dark = (Test-DarkMode)) {
    Initialize-Ui
    $ui = @{ Dark = [bool]$Dark; Follow = -not $PSBoundParameters.ContainsKey('Dark'); Fixed = [bool]$Fixed; On = @() }
    $window = New-Object Windows.Window
    $ui.Window = $window
    $window.Tag = $ui
    $window.Title = $Title
    # A small screen, or a big one at 150%: not bigger than fits.
    $area = [Windows.SystemParameters]::WorkArea
    $window.Width = [math]::Min($Width, $area.Width)
    if ($Fixed) { $window.SizeToContent = 'Height'; $window.ResizeMode = 'NoResize'; $window.MaxHeight = $area.Height }
    else {
        $window.Height = [math]::Min($Height, $area.Height)
        $window.MinWidth = [math]::Min($MinWidth, $area.Width); $window.MinHeight = [math]::Min($MinHeight, $area.Height)
    }
    $window.Resources.MergedDictionaries.Add((Get-UiColorSet -Dark:$Dark))
    $window.Resources.MergedDictionaries.Add((Get-UiStyleSet))
    Set-UiColor $window 'Background' 'Window'
    Set-UiColor $window 'Foreground' 'Text'
    $window.FontFamily = (Get-UiStyleSet)['TextFont']; $window.FontSize = 14
    $window.UseLayoutRounding = $true; $window.SnapsToDevicePixels = $true
    [Windows.Media.TextOptions]::SetTextFormattingMode($window, 'Display')
    $window.Icon = Get-UiAppIcon
    if ($Xaml) {
        # The styles are in the window, which this isn't part of yet: they're looked up once it is.
        $root = ConvertFrom-UiXaml "<Grid>$($Xaml -replace '\{StaticResource ', '{DynamicResource ')</Grid>"
        $window.Content = $root
        [Windows.NameScope]::SetNameScope($window, [Windows.NameScope]::GetNameScope($root))
    }
    $window.add_SourceInitialized({ param($w) try { Set-UiTitleBar $w $w.Tag.Dark } catch { } })
    # The wheel over a closed list scrolls the page, instead of picking another entry.
    $window.add_PreviewMouseWheel({
        try {
            $e = $args[1]
            $box = $e.OriginalSource
            while ($box -and $box -isnot [Windows.Controls.ComboBox]) { $box = [Windows.Media.VisualTreeHelper]::GetParent($box) }
            if (-not $box -or $box.IsDropDownOpen) { return }
            $e.Handled = $true
            $again = New-Object Windows.Input.MouseWheelEventArgs $e.MouseDevice, $e.Timestamp, $e.Delta
            $again.RoutedEvent = [Windows.UIElement]::MouseWheelEvent
            [Windows.Media.VisualTreeHelper]::GetParent($box).RaiseEvent($again)
        } catch { }
    })
    # Windows' theme may have changed while another window was in front.
    $window.add_Activated({ param($w) try { Update-UiTheme $w.Tag } catch { } })
    $ui
}

# The window's $ui, from any control in it; for one shown as a page of the main window (Show-UiView), its own.
function Get-UiRoot($Control) {
    $ui = [Windows.Window]::GetWindow($Control).Tag
    if ($ui -and -not $ui.View) { return $ui }
    # (Also once its page is closed: what still goes on in there finds it, as in a closed window.)
    for ($c = $Control; $c; $c = $up) {
        if ($c -is [Windows.Controls.Border] -and $c.Tag -is [hashtable] -and $c.Tag.Place -eq $c) { return $c.Tag }
        $up = [Windows.LogicalTreeHelper]::GetParent($c)
        if (-not $up -and $c -is [Windows.Media.Visual]) { $up = [Windows.Media.VisualTreeHelper]::GetParent($c) }
    }
    $ui
}

# The $ui whose window is on the screen: the main window's, for one shown as a page of it.
function Get-UiTop($Ui) { while ($Ui.Host) { $Ui = $Ui.Host }; $Ui }
# Whether it's on the screen, as a window or as a page.
function Test-UiShown($Ui) { if ($Ui.Host) { -not $Ui.Gone -and $Ui.Host.Window.IsVisible } else { $Ui.Window.IsVisible } }
# How wide what it shows is.
function Get-UiWidth($Ui) { if ($Ui.Host) { $Ui.Place.ActualWidth } else { $Ui.Window.ActualWidth } }
# Whether a message, a small window or a file dialog is open over the window, which waits for the answer. It comes to the front.
function Test-UiAsking($Ui) {
    if (-not $Ui.Window.IsVisible) { return $false }
    Add-ThemeType
    if ([UpdateWindows.DarkTheme]::IsWindowEnabled((New-Object Windows.Interop.WindowInteropHelper $Ui.Window).Handle)) { return $false }
    $last = @($script:UiOpen | Where-Object { $_.IsVisible }) | Select-Object -Last 1
    if ($last -and $last -ne $Ui.Window) { [void]$last.Activate() }
    $true
}

# The title bar in the window's colour, dark or light (Windows 10 2004 and later; the colour: Windows 11).
function Set-UiTitleBar($Window, [bool]$Dark) {
    try {
        Add-ThemeType
        $handle = (New-Object Windows.Interop.WindowInteropHelper $Window).Handle
        if ($handle -eq [IntPtr]::Zero) { return }
        $on = [int]$Dark
        [void][UpdateWindows.DarkTheme]::DwmSetWindowAttribute($handle, 20, [ref]$on, 4)
        $color = if ([Windows.SystemParameters]::HighContrast) { -1 }   # DWMWA_COLOR_DEFAULT
                 else { $c = $Window.Background.Color; $c.R + 256 * $c.G + 65536 * $c.B }
        [void][UpdateWindows.DarkTheme]::DwmSetWindowAttribute($handle, 35, [ref]$color, 4)
    } catch { }
}

# Changes an open window to Windows' theme of now, if it differs (or to $Dark).
function Update-UiTheme($Ui, [switch]$Dark = (Test-DarkMode)) {
    if (-not $PSBoundParameters.ContainsKey('Dark') -and -not $Ui.Follow) { return }
    $set = Get-UiColorSet -Dark:$Dark
    if ($Ui.Window.Resources.MergedDictionaries[0] -eq $set) { return }
    $Ui.Dark = [bool]$Dark
    $Ui.Window.Resources.MergedDictionaries[0] = $set
    Set-UiTitleBar $Ui.Window $Ui.Dark
}

# The windows' icon: the update arrows, in the accent colour.
function Get-UiAppIcon {
    if (-not $script:UiIcon) {
        # Read at once and let go: an update replaces the file while windows are open. (From memory, so that only the
        # sizes that are used get decoded.)
        $script:UiIcon = [Windows.Media.Imaging.BitmapFrame]::Create((New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes((Join-Path $PSScriptRoot 'app.ico')))), 'None', 'Default')
    }
    $script:UiIcon
}
$script:UiIcon = $null

# The windows run in Windows PowerShell, so the taskbar showed its icon. With a name of its own it shows this app's,
# as one button with the launcher's spinner. The same name is in launcher\Launcher.cs and installer\setup.iss.
$script:UiTaskbarName = 'nikolasil.UpdateWindows'
function Set-UiTaskbarName {
    try { Add-ThemeType; [void][UpdateWindows.DarkTheme]::SetCurrentProcessExplicitAppUserModelID($script:UiTaskbarName) } catch { }
}

# Shows a window until it's closed. $Owner: the window it belongs to (a $ui, a WPF window or a Windows
# Forms one); without it, the window shown last, or else it's in the middle of the screen.
# Over the main window it's a page in there instead (Show-UiView), except messages and small windows (-Fixed).
function Show-UiWindow($Ui, $Owner) {
    $window = $Ui.Window
    if (-not $Owner) { $Owner = @($script:UiOpen | Where-Object { $_.IsVisible }) | Select-Object -Last 1 }
    if ($Owner -is [hashtable]) { $Owner = $Owner.Window }
    if ($Owner -is [Windows.Window] -and $Owner.Tag -is [hashtable]) { $Owner = (Get-UiTop $Owner.Tag).Window }
    if ($Owner -is [Windows.Window] -and $Owner.IsVisible -and $Owner.Tag.ViewPlace -and -not $Ui.IsMessage -and -not $Ui.Fixed) { Show-UiView $Ui $Owner.Tag; return }
    if ($Owner -is [Windows.Window]) { if ($Owner.IsVisible) { $window.Owner = $Owner } else { $Owner = $null } }
    elseif ($Owner -is [Windows.Forms.IWin32Window]) { (New-Object Windows.Interop.WindowInteropHelper $window).Owner = $Owner.Handle }
    else { $Owner = $null }
    if ($Owner -is [Windows.Window] -and $Owner.Tag.Waits) { Show-UiViewPlace $Owner.Tag }   # it opened: no "Opening..." behind it
    $window.WindowStartupLocation = if ($Owner) { 'CenterOwner' } else { 'CenterScreen' }
    $window.ShowInTaskbar = -not $Owner
    if (-not $Owner) { Set-UiTaskbarName }   # before its first window: later ones don't change
    # A process started hidden has Windows hide its first window too (see Show-HiddenUiWindow).
    $show = ${function:Show-HiddenUiWindow}
    $later = [Action]{ & $show $window }.GetNewClosure()
    $window.add_Loaded({ param($w) [void]$w.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Background, $later) }.GetNewClosure())
    # Last, after the window's own: those may ask something and keep it open.
    if (-not $Ui.IsMessage) { Add-UiHandler $window 'Closing' { param($Source, $E) if (-not $E.Cancel) { $E.Cancel = [bool]$Source.Tag.Stays -or -not (Show-UiFarewell $Source.Tag) } } 'Window (closing)' }
    $script:UiOpen.Add($window)
    try { $window.ShowDialog() } finally { [void]$script:UiOpen.Remove($window) }
}

# Shows a window's content as a page of the main window ($Main: its $ui, with ViewPlace, ViewArea and ViewBack) until it's
# closed, like Show-UiWindow: the same $ui, handlers and $ui.Window.Close() work. $Main.View is the one shown now; one
# opened from there comes on top of it.
function Show-UiView($Ui, $Main) {
    $window = $Ui.Window
    if ($Main.Leaving) { $window.Close(); return }   # its last moment (Show-UiFarewell): nobody could close the page
    $Ui.Place = New-Object Windows.Controls.Border
    $Ui.Place.Tag = $Ui
    $content = $window.Content; $window.Content = $null
    $Ui.Place.Child = $content
    $Ui.Host = $Main; $Ui.Under = $Main.View; $Ui.Gone = $false; $Ui.Key = if (-not $Main.View) { $Main.Opening }
    # Esc and the button at the top go back.
    if ($Ui.CloseButton) { $Ui.CloseButton.IsCancel = $false; if ($Ui.CloseButton.Content -eq 'Close') { $Ui.CloseButton.Visibility = 'Collapsed' } }
    # The bar at the bottom had only Close: it goes too.
    if ($Ui.Bar -is [Windows.Controls.Panel] -and -not @($Ui.Bar.Children | Where-Object { "$($_.Visibility)" -ne 'Collapsed' }).Count) {
        for ($c = $Ui.Bar; $c -and $c -isnot [Windows.Controls.Border]; $c = $c.Parent) { }
        if ($c) { $c.Visibility = 'Collapsed' }
    }
    $Ui.Focus = [Windows.Input.Keyboard]::FocusedElement
    $Ui.Frame = New-Object Windows.Threading.DispatcherFrame
    Add-UiHandler $window 'Closing' { param($Source, $E) if ($Source.Tag.Stays) { $E.Cancel = $true } } 'Page (closing)'
    Add-UiHandler $window 'Closed' { param($Source) Hide-UiView $Source.Tag } 'Page (closing)'
    Add-UiHandler $Ui.Place 'SizeChanged' { param($Source) Send-UiEvent $Source.Tag 'SizeChanged' $null } 'Page'
    # The second click of a double click on what opened it isn't meant for what is there now: none counts for a moment.
    $Ui.Place.IsHitTestVisible = $false
    $soon = New-Object Windows.Threading.DispatcherTimer
    $soon.Interval = [timespan]::FromMilliseconds(300); $soon.Tag = $Ui.Place
    $soon.add_Tick({ param($Source) $Source.Stop(); $Source.Tag.IsHitTestVisible = $true })
    $soon.Start()
    # A click on a button with IsCancel closes the dialog it's in: here that would be the main window.
    $invoke = ${function:Invoke-UiHandler}
    $cancel = { param($Source, $E) if ("$($E.Command.Name)" -eq 'DialogCancel') { $E.Handled = $true; if (-not $Source.Tag.Gone) { $Source.Tag.Window.Close() } } }
    [Windows.Input.CommandManager]::AddPreviewExecutedHandler($Ui.Place, [Windows.Input.ExecutedRoutedEventHandler]{ param($a, $b) & $invoke $a $b $cancel 'Page (cancel)' }.GetNewClosure())
    if ($Ui.Under) { $Ui.Under.Place.Visibility = 'Collapsed' }
    $Main.View = $Ui
    [void]$Main.ViewArea.Children.Add($Ui.Place)
    Show-UiViewPlace $Main
    # Once it's drawn: what waits for that, and the keyboard into it.
    $shown = ${function:Send-UiShown}
    [void]$Ui.Place.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::ContextIdle, [Action]{ & $shown $Ui }.GetNewClosure())
    [Windows.Threading.Dispatcher]::PushFrame($Ui.Frame)
}
function Send-UiShown($Ui) {
    if ($Ui.Gone) { return }
    $first = [Windows.Input.FocusManager]::GetFocusedElement($Ui.Window)
    Set-UiFocus $Ui.Host $first $Ui.Place
    Send-UiEvent $Ui 'ContentRendered' $null
    Invoke-UiFill $Ui
}
# The keyboard to $Control, or to the first thing in $Place when it can't be there. Also while another program is in
# front: then it's there once the window is again.
function Set-UiFocus($Main, $Control, $Place) {
    $can = $Control -is [Windows.UIElement] -and $Control.IsEnabled -and $Control.IsVisible
    [Windows.Input.FocusManager]::SetFocusedElement($Main.Window, $(if ($can) { $Control }))
    if ($can) { [void]$Control.Focus() } else { [void]$Place.MoveFocus((New-Object Windows.Input.TraversalRequest ([Windows.Input.FocusNavigationDirection]::First))) }
}
# What Add-UiHandler was given for the window itself, for one shown as a page.
function Send-UiEvent($Ui, [string]$On, $E) {
    foreach ($h in @($Ui.On | Where-Object { $_.On -eq $On })) { if ($E.Handled) { return }; Invoke-UiHandler $Ui.Window $E $h.Do $h.Where }
}
function Hide-UiView($Ui) {
    $main = $Ui.Host
    $Ui.Gone = $true
    $Ui.Frame.Continue = $false   # Show-UiView returns once what is going on now has ended
    if ($main.View -eq $Ui) { $main.View = $Ui.Under } else { for ($v = $main.View; $v; $v = $v.Under) { if ($v.Under -eq $Ui) { $v.Under = $Ui.Under } } }
    $main.ViewArea.Children.Remove($Ui.Place)
    if ($main.View) { $main.View.Place.Visibility = 'Visible' }
    Show-UiViewPlace $main
    Set-UiBackFocus $Ui
}
# After a page: the keyboard back to what opened it, or if that isn't there any more, to the button that does the same.
function Set-UiBackFocus($Ui) {
    $main = $Ui.Host
    $was = $Ui.Focus
    $now = [Windows.Input.FocusManager]::GetFocusedElement($main.Window)
    # Somewhere else by now (the search, or another page's name): it stays there.
    if ($now -is [Windows.UIElement] -and $now -ne $was -and $now -isnot [Windows.Window] -and $now.IsVisible -and -not $main.ViewPlace.IsAncestorOf($now)) { return }
    if (-not ($was -is [Windows.UIElement] -and $was.IsVisible -and $was.IsEnabled) -and $Ui.Key) { $was = $main.Buttons[$Ui.Key] }
    Set-UiFocus $main $was $(if ($main.View) { $main.View.Place } else { $main.Scroll })
}
# Goes back from every page opened over the main window's own. False: one stays (its settings aren't saved, say).
function Close-UiViews($Main) {
    if ($Main.View -and (Test-UiAsking $Main)) { return $false }
    # (Close throws in one that's closing already.)
    while ($v = $Main.View) { try { $v.Window.Close() } catch { Write-WindowError 'Page (closing)' $_ }; if (-not $v.Gone) { return $false } }
    $true
}

# A closing window says so at once, for a moment, with a spinner. True: it can go. (Closing it once more meanwhile
# changes nothing.) Not when animations are off in Windows' settings.
function Show-UiFarewell($Ui) {
    if ($Ui.Leaving) { return $false }
    $Ui.Leaving = $true
    $w = $Ui.Window
    if (-not $w.IsVisible -or "$($w.WindowState)" -eq 'Minimized' -or -not [Windows.SystemParameters]::ClientAreaAnimation) { return $true }
    $box = New-Object Windows.Controls.StackPanel
    $box.HorizontalAlignment = 'Center'; $box.VerticalAlignment = 'Center'
    [void]$box.Children.Add((New-UiSpinner 48))
    $text = New-UiText 'Closing...'
    $text.HorizontalAlignment = 'Center'; $text.Margin = '0,18,0,0'
    [void]$box.Children.Add($text)
    $w.Content = $box
    $frame = New-Object Windows.Threading.DispatcherFrame
    $timer = New-Object Windows.Threading.DispatcherTimer
    $timer.Interval = [timespan]::FromMilliseconds(400); $timer.Tag = $frame
    $timer.add_Tick({ param($Source) $Source.Stop(); $Source.Tag.Continue = $false })
    $timer.Start()
    [Windows.Threading.Dispatcher]::PushFrame($frame)
    $true
}

# The busy mouse pointer, while something takes a moment.
function Set-UiWait([bool]$On) {
    Initialize-Ui
    [Windows.Input.Mouse]::OverrideCursor = if ($On) { [Windows.Input.Cursors]::Wait } else { $null }
}

function Show-HiddenUiWindow($Window) {
    Close-Splash
    try {
        $handle = (New-Object Windows.Interop.WindowInteropHelper $Window).Handle
        if ([UpdateWindows.DarkTheme]::IsWindowVisible($handle)) { return }
        [void][UpdateWindows.DarkTheme]::ShowWindow($handle, 1)   # SW_SHOWNORMAL
        [void][UpdateWindows.DarkTheme]::SetForegroundWindow($handle)
        [void]$Window.Activate()
    } catch { }
}

# "Update Windows.exe" shows a window with a spinner while this loads: with the first window on the screen, that one
# goes ($SplashName: the event it waits for, from -Splash).
$SplashName = ''
function Close-Splash {
    if (-not $script:SplashName) { return }
    try { $ready = [Threading.EventWaitHandle]::OpenExisting("Local\$($script:SplashName)"); [void]$ready.Set(); $ready.Dispose() } catch { }
    $script:SplashName = ''
}

# Fills a window right after it's drawn, so that it opens at once: for what takes longer to find out than a moment. Until
# then the window has to say that it's looking (in $Ui.Empty, say). $Do is like the one of Add-UiHandler.
function Set-UiFill($Ui, [scriptblock]$Do, [string]$Where) {
    $Ui.Fill = @{ Do = $Do; Where = $Where }
    $fill = ${function:Invoke-UiFill}
    $window = $Ui.Window
    # (ContextIdle: after Show-HiddenUiWindow, which brings the first window of a hidden process on the screen.)
    $later = [Action]{ if ($window.IsVisible -and -not $Ui.Leaving) { & $fill $Ui } }.GetNewClosure()   # (as a page: Send-UiShown)
    $window.add_ContentRendered({ [void]$window.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::ContextIdle, $later) }.GetNewClosure())
}
function Invoke-UiFill($Ui) {
    $fill = $Ui.Fill
    if (-not $fill) { return }   # done: a window is drawn anew for "Closing...", too
    $Ui.Fill = $null
    Invoke-UiHandler $Ui $null $fill.Do $fill.Where
}

# Runs $Do on an event, as { param($Source, $E) ... }; an error is written to window-errors.log
# with $Where instead of ending the program, and after a click it's also shown. $Do isn't a closure: it sees the variables of the
# function that's showing the window, and the script's functions. $Control: one, or several that do the same.
function Add-UiHandler($Control, [string]$On, [scriptblock]$Do, [string]$Where = 'Window') {
    $invoke = ${function:Invoke-UiHandler}
    $handler = { param($UiSource, $UiEvent) & $invoke $UiSource $UiEvent $Do $Where }.GetNewClosure()
    foreach ($c in $Control) {
        $c."add_$On"($handler)
        # Shown as a page, the window itself gets none of these: see Send-UiEvent.
        if ($c -is [Windows.Window] -and $c.Tag -is [hashtable] -and $On -in 'ContentRendered', 'PreviewKeyDown', 'KeyDown', 'SizeChanged') { $c.Tag.On += @{ On = $On; Do = $Do; Where = $Where } }
    }
}
function Invoke-UiHandler($UiSource, $UiEvent, [scriptblock]$UiDo, [string]$UiWhere) {
    try { [void](& $UiDo $UiSource $UiEvent) }
    catch {
        if ($_.Exception -is [OperationCanceledException]) { return }   # left meanwhile (Invoke-UiJob)
        Write-WindowError $UiWhere $_
        if ("$($UiEvent.RoutedEvent.Name)" -ne 'Click') { return }
        try {
            $owner = if ($UiSource -is [Windows.DependencyObject]) { [Windows.Window]::GetWindow($UiSource) }
            [void](Show-Message @($owner, "That didn't finish: $($_.Exception.Message)`n`nSome of it may already be done, so look before you try again.", 'Update Windows', 'OK', 'Error'))
        } catch { Write-WindowError $UiWhere $_ }
    }
}

# Redraws the window during work on its own thread.
function Update-UiNow { [Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke([Action]{ }, [Windows.Threading.DispatcherPriority]::Background) }

# The wait cursor, and the window off meanwhile. Afterwards the keyboard is back where it was.
# -PageOnly: one shown as a page is off by itself, and the rest of the main window can be used, to go elsewhere too.
function Set-UiBusy($Ui, [bool]$Busy, [switch]$PageOnly) {
    $top = Get-UiTop $Ui
    if ($PageOnly -and $Ui.Host) { Set-UiPageBusy $Ui $Busy; return }
    if ($Busy -and -not $Ui.BusyFocus) { $Ui.BusyFocus = [Windows.Input.Keyboard]::FocusedElement }
    [Windows.Input.Mouse]::OverrideCursor = if ($Busy) { [Windows.Input.Cursors]::Wait } else { $null }
    $top.Window.Content.IsEnabled = -not $Busy
    Update-UiNow
    if ($Busy -or -not $Ui.BusyFocus) { return }
    $was = $Ui.BusyFocus; $Ui.BusyFocus = $null
    if ($Ui.Gone) { Set-UiBackFocus $Ui; return }   # closed meanwhile, when nothing could have the keyboard
    if (-not $top.Window.IsActive) { return }
    if ($was -is [Windows.UIElement] -and $was.IsEnabled -and $was.IsVisible) { [void]$was.Focus() } elseif ($Ui.List -is [Windows.UIElement]) { [void]$Ui.List.Focus() }
}

function Set-UiPageBusy($Ui, [bool]$Busy) {
    $back = $Ui.Host.ViewBack
    if ($Busy) {
        # The keyboard waits at the way back.
        if (-not $Ui.BusyFocus -and $Ui.Place.IsKeyboardFocusWithin) { $Ui.BusyFocus = [Windows.Input.Keyboard]::FocusedElement }
        if ($Ui.BusyFocus) { [void]$back.Focus() }
    }
    $Ui.Place.Cursor = if ($Busy) { [Windows.Input.Cursors]::Wait } else { $null }
    $Ui.Place.Child.IsEnabled = -not $Busy
    if ($Busy) { return }
    $was = $Ui.BusyFocus; $Ui.BusyFocus = $null
    if (-not $was -or $Ui.Gone -or -not $back.IsKeyboardFocused) { return }   # it went elsewhere meanwhile
    Update-UiNow
    if ($was -is [Windows.UIElement] -and $was.IsEnabled -and $was.IsVisible) { [void]$was.Focus() } elseif ($Ui.List -is [Windows.UIElement]) { [void]$Ui.List.Focus() }
}

# ----- Pieces -----

function New-UiText([string]$Text, [string]$Style, [string]$Color) {
    Initialize-Ui
    $t = New-Object Windows.Controls.TextBlock
    if ($Style) { $t.Style = Get-UiStyle $Style }
    if ($Color) { Set-UiColor $t 'Foreground' $Color }
    # Screen readers jump from heading to heading (.NET 4.8; not there on an older Windows 10).
    if ($Style -in 'Title', 'Heading') { try { [Windows.Automation.AutomationProperties]::SetHeadingLevel($t, $(if ($Style -eq 'Title') { 'Level1' } else { 'Level2' })) } catch { } }
    $t.Text = $Text
    $t
}

# A text that a screen reader says when it changes (its AutomationProperties.LiveSetting).
function Set-UiLiveText($Text, [string]$Words) {
    if ($Text.Text -eq $Words) { return }
    $Text.Text = $Words
    try {
        $peer = [Windows.Automation.Peers.UIElementAutomationPeer]::FromElement($Text)
        if ($peer) { $peer.RaiseAutomationEvent('LiveRegionChanged') }
    } catch { }   # not there on an older Windows 10
}

# A ring that turns while something goes on.
function New-UiSpinner([double]$Size = 16) {
    $box = ConvertFrom-UiXaml @'
<Viewbox VerticalAlignment="Center" AutomationProperties.Name="Working"><Grid Width="16" Height="16" RenderTransformOrigin="0.5,0.5">
  <Grid.RenderTransform><RotateTransform/></Grid.RenderTransform>
  <Grid.Triggers><EventTrigger RoutedEvent="FrameworkElement.Loaded"><BeginStoryboard><Storyboard>
    <DoubleAnimation Storyboard.TargetProperty="(UIElement.RenderTransform).(RotateTransform.Angle)" From="0" To="360" Duration="0:0:1" RepeatBehavior="Forever"/>
  </Storyboard></BeginStoryboard></EventTrigger></Grid.Triggers>
  <Ellipse StrokeThickness="1.6" Margin="0.8" Stroke="{DynamicResource Track}"/>
  <Path StrokeThickness="1.6" Stroke="{DynamicResource Accent}" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Data="M 8,1.6 A 6.4,6.4 0 0 1 14.4,8"/>
</Grid></Viewbox>
'@
    $box.Width = $Size; $box.Height = $Size
    $box
}
function New-UiHeading([string]$Text) { New-UiText $Text 'Heading' }

# A button: $Style 'AccentButton', 'LinkButton', ... or nothing for the standard one. $Icon: a character code.
function New-UiButton([string]$Text, [string]$Style, [int]$Icon) {
    Initialize-Ui
    $b = New-Object Windows.Controls.Button
    if ($Style) { $b.Style = Get-UiStyle $Style }
    if ($Icon) {
        $row = New-Object Windows.Controls.StackPanel
        $row.Orientation = 'Horizontal'
        $mark = New-UiText ([string][char]$Icon) 'Icon'
        $mark.Margin = '0,0,8,0'
        [void]$row.Children.Add($mark); [void]$row.Children.Add((New-UiText $Text))
        $b.Content = $row
        [Windows.Automation.AutomationProperties]::SetName($b, $Text)
    } else { $b.Content = $Text }
    $b
}

# A bar $Value of $Of full. $Tone: the colour's name.
function New-UiMeter([double]$Value, [double]$Of, [string]$Tone = 'Accent', [double]$Height = 4) {
    Initialize-Ui
    $m = New-Object Windows.Controls.ProgressBar
    $m.Maximum = [math]::Max(0.0001, $Of); $m.Value = $Value; $m.Height = $Height
    Set-UiColor $m 'Foreground' $Tone
    $m
}

# The inside of a card or a row: an icon, a title over a line of help, and what's at the right.
function New-UiCardBody([int]$Icon, [string]$Tone, [string]$Title, [string]$Help, [double]$IconSize = 20, [string]$Padding = '16,10', [double]$MinHeight = 62) {
    $grid = New-UiPart 'CardBody'
    $grid.Margin = $Padding; $grid.MinHeight = $MinHeight - 20
    $mark, $texts, $fact = $grid.Children
    $head, $line = $texts.Children
    if ($Icon) {
        $mark.Text = [string][char]$Icon; $mark.FontSize = $IconSize
        if ($Tone) { Set-UiColor $mark 'Foreground' $Tone }
    } else { $grid.Children.Remove($mark) }
    $head.Text = $Title; $line.Text = $Help
    @{ Grid = $grid; Title = $head; Help = $line; Fact = $fact; Texts = $texts }
}

# What's at the right end of a card.
function Add-UiCardEnd($Body, $Control) {
    $Control.VerticalAlignment = 'Center'; $Control.Margin = '16,0,0,0'
    [Windows.Controls.Grid]::SetColumn($Control, 3)
    [void]$Body.Grid.Children.Add($Control)
}

# A card (see the top of this file): @{ Root; Title; Help; Fact; Button }.
function New-UiCard([int]$Icon, [string]$Title, [string]$Help, [string]$Fact, [switch]$Chevron, [string]$ButtonText, [switch]$Accent, [switch]$Switch, $Control, $Below) {
    Initialize-Ui
    $body = New-UiCardBody $Icon '' $Title $Help
    $body.Fact.Text = $Fact
    $button = $Control
    if ($Chevron) {
        $mark = New-UiText ([string][char]0xE76C) 'Icon' 'Text2'
        $mark.FontSize = 12
        Add-UiCardEnd $body $mark
        $root = New-Object Windows.Controls.Button
        $root.Style = Get-UiStyle 'CardButton'
        $root.Content = $body.Grid
        $button = $root
    } else {
        if ($ButtonText) { $button = New-UiButton $ButtonText $(if ($Accent) { 'AccentButton' }) }
        elseif ($Switch) { $button = New-Object Windows.Controls.Primitives.ToggleButton; $button.Style = Get-UiStyle 'Switch' }
        if ($button) { Add-UiCardEnd $body $button }
        $root = New-Object Windows.Controls.Border
        $root.Style = Get-UiStyle 'CardBorder'
        if ($Below) {
            $stack = New-Object Windows.Controls.StackPanel
            [void]$stack.Children.Add($body.Grid)
            $Below.Margin = '16,0,16,14'
            [void]$stack.Children.Add($Below)
            $root.Child = $stack
        } else { $root.Child = $body.Grid }
    }
    $root.Margin = '0,0,0,4'
    # For screen readers: a switch or a button says what card it's on.
    if ($button) { [Windows.Automation.AutomationProperties]::SetName($button, $(if ($ButtonText -and $Title -and $ButtonText.TrimEnd('.') -ne $Title) { "${ButtonText}: $Title" } elseif ($ButtonText) { $ButtonText } else { $Title })) }
    if ($button) { [Windows.Automation.AutomationProperties]::SetHelpText($button, $(if ($ButtonText) { "$Title. $Help" } else { $Help })) }
    @{ Root = $root; Title = $body.Title; Help = $body.Help; Fact = $body.Fact; Button = $button }
}

# One card with a row to click per entry (Icon, Tone, Title, Help, Tag, Static: not a button):
# @{ Root; Buttons }.
function New-UiRowCard($Rows) {
    Initialize-Ui
    $root = New-Object Windows.Controls.Border
    $root.Style = Get-UiStyle 'CardBorder'
    $stack = New-Object Windows.Controls.StackPanel
    $root.Child = $stack
    $buttons = @(foreach ($r in @($Rows)) {
        if ($stack.Children.Count) {
            $line = New-Object Windows.Controls.Border
            $line.Height = 1
            Set-UiColor $line 'Background' 'Divider'
            [void]$stack.Children.Add($line)
        }
        $body = New-UiCardBody $r.Icon $r.Tone $r.Title $r.Help 16 '16,6' 56
        if ($r.Static) { [void]$stack.Children.Add($body.Grid); continue }
        $mark = New-UiText ([string][char]0xE76C) 'Icon' 'Text2'
        $mark.FontSize = 12
        Add-UiCardEnd $body $mark
        $b = New-Object Windows.Controls.Button
        $b.Style = Get-UiStyle 'RowButton'
        $b.Content = $body.Grid; $b.Tag = $r.Tag
        [Windows.Automation.AutomationProperties]::SetName($b, "$(if ($r.Tone -eq 'Warning') { 'Warning: ' } elseif ($r.Tone -eq 'Bad') { 'Problem: ' })$($r.Title)")
        [Windows.Automation.AutomationProperties]::SetHelpText($b, "$($r.Help)")
        [void]$stack.Children.Add($b)
        $b
    })
    @{ Root = $root; Buttons = $buttons }
}

function New-UiComboBox([object[]]$Items, $Selected, [string]$Name) {
    Initialize-Ui
    $c = New-Object Windows.Controls.ComboBox
    foreach ($i in $Items) { [void]$c.Items.Add($i) }
    if ($null -ne $Selected) { $c.SelectedItem = $Selected }
    if ($Name) { [Windows.Automation.AutomationProperties]::SetName($c, $Name) }
    $c
}

# A box for a whole number, with buttons for one less and one more, and its unit after it.
function New-UiNumberBox([int]$Value, [int]$Min = 0, [int]$Max = [int]::MaxValue, [string]$Unit, [string]$Name) {
    Initialize-Ui
    $row = New-Object Windows.Controls.StackPanel
    $row.Orientation = 'Horizontal'
    $box = New-Object Windows.Controls.TextBox
    $box.Text = "$Value"; $box.Width = 72
    if ($Name) { [Windows.Automation.AutomationProperties]::SetName($box, $Name) }
    [void]$row.Children.Add($box)
    $state = @{ Box = $box; Min = $Min; Max = $Max }
    foreach ($d in @(@(-1, 0xE738, 'One less'), @(1, 0xE710, 'One more'))) {
        $b = New-UiButton ([string][char]$d[1]) 'IconButton'
        Set-UiColor $b 'Background' 'Control'; Set-UiColor $b 'BorderBrush' 'ControlStroke'
        $b.Margin = '4,0,0,0'; $b.Tag = @{ State = $state; By = $d[0] }; $b.ToolTip = $d[2]
        [Windows.Automation.AutomationProperties]::SetName($b, $d[2])
        Add-UiHandler $b 'Click' { param($Source) Add-UiNumber $Source.Tag.State $Source.Tag.By } 'Number box'
        [void]$row.Children.Add($b)
    }
    $box.Tag = $null
    # Up and down on the keyboard, as in any number box.
    Add-UiHandler $box 'PreviewKeyDown' {
        param($Source, $E)
        if ("$($E.Key)" -notin 'Up', 'Down') { return }
        Add-UiNumber ($Source.Parent.Children[1].Tag.State) $(if ("$($E.Key)" -eq 'Up') { 1 } else { -1 })
        $E.Handled = $true
    } 'Number box'
    if ($Unit) { $u = New-UiText $Unit '' 'Text2'; $u.VerticalAlignment = 'Center'; $u.Margin = '10,0,0,0'; [void]$row.Children.Add($u) }
    @{ Root = $row; Box = $box }
}
function Add-UiNumber($State, [int]$By) {
    $n = 0L
    if (-not [long]::TryParse($State.Box.Text.Trim(), [ref]$n)) { $n = $State.Min }
    $State.Box.Text = "$([math]::Max($State.Min, [math]::Min($State.Max, $n + $By)))"
}

# Seven buttons, a day each, Monday first. $Selected: English day names (as the settings have them).
function New-UiDays([string[]]$Selected) {
    Initialize-Ui
    $row = New-Object Windows.Controls.StackPanel
    $row.Orientation = 'Horizontal'
    $buttons = [ordered]@{}
    foreach ($day in 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday') {
        $b = New-Object Windows.Controls.Primitives.ToggleButton
        $b.Style = Get-UiStyle 'DayButton'
        $b.Content = $day.Substring(0, 3); $b.Tag = $day; $b.IsChecked = $Selected -contains $day
        if ($buttons.Count) { $b.Margin = '4,0,0,0' }
        [Windows.Automation.AutomationProperties]::SetName($b, $day)
        $buttons[$day] = $b
        [void]$row.Children.Add($b)
    }
    @{ Root = $row; Buttons = $buttons }
}

# ----- List windows -----

# A table's row (UpdateWindows.UiRow is in lib\Theme.ps1).
function New-UiRow([string[]]$Cells, $Data, [switch]$Ticked, [ValidateSet('', 'Dim', 'Good', 'Warning', 'Bad')][string]$Tone, [string]$Group, [string]$Tip, [switch]$NoTick, [object[]]$Sort) {
    Add-ThemeType
    $r = New-Object UpdateWindows.UiRow
    $r.Cells = $Cells; $r.Data = $Data; $r.Ticked = [bool]$Ticked; $r.CanTick = -not $NoTick; $r.Tone = $Tone; $r.Group = $Group; $r.Sort = $Sort
    if ($Tip) { $r.Tip = $Tip }
    $r
}

# A window with a table (see the top of this file).
function New-UiListWindow([string]$Title, [string]$Summary, [object[]]$Columns, [double]$Width = 860, [double]$Height = 560, [switch]$TickBoxes, [switch]$Switches,
                          [string]$Noun = 'item', [string]$Empty = 'Nothing here.', [switch]$Dark = (Test-DarkMode)) {
    $theme = @{}; if ($PSBoundParameters.ContainsKey('Dark')) { $theme.Dark = $Dark }
    $ui = New-UiWindow -Title "Update Windows - $($Title.Substring(0, 1).ToLower())$($Title.Substring(1))" -Width $Width -Height $Height @theme -Xaml @'
<Grid><Grid.RowDefinitions><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
  <Grid Margin="24,12,24,16"><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
    <TextBlock x:Name="Head" Style="{StaticResource Title}"/>
    <TextBlock x:Name="Summary" Grid.Row="1" Style="{StaticResource Lead}"/>
    <WrapPanel x:Name="Filters" Grid.Row="2"/>
    <Grid x:Name="Table" Grid.Row="3"><Grid.RowDefinitions><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
    <ListView x:Name="List" Margin="0,16,0,0"><ListView.View><GridView/></ListView.View></ListView>
    <TextBlock x:Name="Empty" Margin="24,52,24,0" Foreground="{DynamicResource Text2}" HorizontalAlignment="Center" VerticalAlignment="Center" TextAlignment="Center" TextWrapping="Wrap" IsHitTestVisible="False"/>
    <TextBlock x:Name="Note" Grid.Row="1" Style="{StaticResource Caption}" Margin="0,12,0,0"/>
    </Grid>
  </Grid>
  <Border Grid.Row="1" Style="{StaticResource BarBorder}"><DockPanel Margin="24,12" LastChildFill="True">
    <StackPanel x:Name="Bar" DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center"/>
    <StackPanel VerticalAlignment="Center"><TextBlock x:Name="Count" TextWrapping="Wrap" AutomationProperties.LiveSetting="Polite"/><TextBlock x:Name="CountNote" Style="{StaticResource Caption}"/></StackPanel>
  </DockPanel></Border>
</Grid>
'@
    foreach ($n in 'Summary', 'Filters', 'List', 'Table', 'Empty', 'Note', 'Bar', 'Count', 'CountNote') { $ui[$n] = $ui.Window.FindName($n) }
    $ui.Title = $ui.Window.FindName('Head')
    $ui.Title.Text = $Title; $ui.Summary.Text = $Summary; $ui.Empty.Text = $Empty
    $ui.Rows = @(); $ui.Noun = $Noun; $ui.CountText = $null; $ui.TickButtons = @(); $ui.Columns = @($Columns); $ui.Sorted = @{ Column = -1; Down = $false }
    $ui.Ticks = [bool]($TickBoxes -or $Switches); $ui.AllBox = $null
    if ($TickBoxes) { $ui.List.Tag = 'Marks' }   # ticked rows are shaded; switched on is just how most are
    $ui.TickWords = if ($Switches) { 'On', 'Off' } elseif ($TickBoxes) { 'Ticked', 'Not ticked' }
    [Windows.Automation.AutomationProperties]::SetName($ui.List, $Title)

    $view = $ui.List.View
    if ($ui.Ticks) {
        $column = New-Object Windows.Controls.GridViewColumn
        $column.Width = if ($Switches) { 100 } else { 38 }
        $kind = if ($Switches) { '<ToggleButton Style="{DynamicResource Switch}"' } else { '<CheckBox' }
        $column.CellTemplate = ConvertFrom-UiXaml "<DataTemplate>$kind IsChecked=`"{Binding Ticked}`" IsEnabled=`"{Binding CanTick}`" Focusable=`"False`" AutomationProperties.Name=`"{Binding Cells[0]}`" HorizontalAlignment=`"Left`"/></DataTemplate>"
        if ($TickBoxes) {
            $ui.AllBox = New-Object Windows.Controls.CheckBox
            $ui.AllBox.ToolTip = 'Tick all, or none'
            [Windows.Automation.AutomationProperties]::SetName($ui.AllBox, 'Tick all, or none')
            $column.Header = $ui.AllBox
        }
        $view.Columns.Add($column)
    }
    for ($i = 0; $i -lt $ui.Columns.Count; $i++) {
        $c = $ui.Columns[$i]
        $right = "$($c.Align)" -eq 'Right'
        # Numbers at the right of their column: some room before the next one.
        $room = if ($right -and $i -lt $ui.Columns.Count - 1) { 24 } else { 0 }
        $column = New-Object Windows.Controls.GridViewColumn
        if ("$($c.Width)" -ne '*') { $column.Width = [double]$c.Width + $room; $c.Full = $column.Width; $c.Now = $column.Width }
        $align = if ($right) { "TextAlignment='Right' Margin='0,0,$room,0'" }
        $column.CellTemplate = ConvertFrom-UiXaml "<DataTemplate><TextBlock Text='{Binding Cells[$i]}' TextTrimming='CharacterEllipsis' VerticalAlignment='Center' $align/></DataTemplate>"
        $head = New-Object Windows.Controls.GridViewColumnHeader
        $head.Content = "$($c.Title)"; $head.Tag = $i
        if ($right) { $head.HorizontalContentAlignment = 'Right'; $head.Padding = "6,0,$(6 + $room),0" }
        $column.Header = $head
        $view.Columns.Add($column)
        $c.Column = $column; $c.Head = $head
    }

    # Clicks bubble up to the list: a tick, the box that ticks all, or a header to sort by.
    $click = ${function:Invoke-UiHandler}
    $do = {
        param($Source, $E)
        $ui = Get-UiRoot $Source
        $from = $E.OriginalSource
        if ($from -is [Windows.Controls.GridViewColumnHeader]) { if ($null -ne $from.Tag) { Set-UiSort $ui $from.Tag } }
        elseif ($ui.AllBox -and $from -eq $ui.AllBox) {
            foreach ($r in $ui.Rows) { if ($r.CanTick) { $r.Ticked = [bool]$ui.AllBox.IsChecked } }
            Update-UiCount $ui
        } elseif ($from -is [Windows.Controls.Primitives.ToggleButton]) { Update-UiCount $ui }
    }
    $ui.List.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler]{ param($a, $b) & $click $a $b $do 'List' }.GetNewClosure())
    # Screen readers and voice control tick without a click. Rows that scroll into view say so too, so it counts
    # once for all of them, a moment later.
    $tick = {
        param($Source, $E)
        $ui = Get-UiRoot $Source
        if ($ui.Counting) { return }
        if ($ui.AllBox -and $E.OriginalSource -eq $ui.AllBox) {
            foreach ($r in $ui.Rows) { if ($r.CanTick) { $r.Ticked = [bool]$ui.AllBox.IsChecked } }
        }
        if ($ui.CountSoon) { return }
        $ui.CountSoon = $true
        $count = ${function:Update-UiCount}
        [void]$Source.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Background, [Action]{ $ui.CountSoon = $false; try { & $count $ui } catch { } }.GetNewClosure())
    }
    foreach ($on in [Windows.Controls.Primitives.ToggleButton]::CheckedEvent, [Windows.Controls.Primitives.ToggleButton]::UncheckedEvent) {
        $ui.List.AddHandler($on, [Windows.RoutedEventHandler]{ param($a, $b) & $click $a $b $tick 'List' }.GetNewClosure())
    }
    Add-UiHandler $ui.List 'PreviewKeyDown' {
        param($Source, $E)
        $ui = Get-UiRoot $Source
        $row = $Source.SelectedItem
        if ("$($E.Key)" -ne 'Space' -or -not $ui.Ticks -or -not $row -or $E.OriginalSource -is [Windows.Controls.CheckBox]) { return }
        if ($row.CanTick) { $row.Ticked = -not $row.Ticked; Update-UiCount $ui }
        $E.Handled = $true
    } 'List'
    Add-UiHandler $ui.List 'SizeChanged' { param($Source) Update-UiColumns (Get-UiRoot $Source) } 'List'

    $ui.CloseButton = Add-UiBarButton $ui 'Close'
    $ui.CloseButton.IsCancel = $true
    Update-UiCount $ui
    $ui
}

# A button in the bar at the bottom, before Close. -NeedsTicks: off while nothing is ticked.
function Add-UiBarButton($Ui, [string]$Text, [switch]$Accent, [switch]$NeedsTicks) {
    $b = New-UiButton $Text $(if ($Accent) { 'AccentButton' })
    $b.Margin = '8,0,0,0'; $b.MinWidth = 88
    $at = if ($Ui.CloseButton) { $Ui.Bar.Children.IndexOf($Ui.CloseButton) } else { $Ui.Bar.Children.Count }
    $Ui.Bar.Children.Insert($at, $b)
    if ($NeedsTicks) { $Ui.TickButtons += $b; $b.IsEnabled = $false }
    $b
}

# Fills the table, in the order given (or as it was sorted by a click before).
function Set-UiRows($Ui, [object[]]$Rows) {
    $Ui.Rows = @($Rows | Where-Object { $_ })
    if ($Ui.TickWords) { foreach ($r in $Ui.Rows) { $r.Words = $Ui.TickWords } }
    $Ui.Empty.Visibility = if ($Ui.Rows.Count) { 'Collapsed' } else { 'Visible' }
    # As tall as its rows, with the note right under it; the whole height when there are none.
    $Ui.Table.VerticalAlignment = if ($Ui.Rows.Count) { 'Top' } else { 'Stretch' }
    Show-UiRows $Ui
    Update-UiCount $Ui
}

# Shows $Ui.Rows, sorted, and under their groups' headings if they have any.
function Show-UiRows($Ui) {
    $rows = $Ui.Rows
    $by = $Ui.Sorted.Column
    if ($by -ge 0) {
        $value = { if ($_.Sort -and $by -lt $_.Sort.Count -and $null -ne $_.Sort[$by]) { $_.Sort[$by] } else { $_.Cells[$by] } }
        $rows = @($rows | Sort-Object $value -Descending:$Ui.Sorted.Down)
    }
    $grouped = @($rows | Where-Object { $_.Group }).Count -gt 0
    if ($grouped -and -not $Ui.List.GroupStyle.Count) {
        $style = ConvertFrom-UiXaml '<GroupStyle><GroupStyle.ContainerStyle><Style TargetType="GroupItem"><Setter Property="Focusable" Value="False"/><Setter Property="Template"><Setter.Value>
            <ControlTemplate TargetType="GroupItem"><StackPanel><TextBlock Text="{Binding Name}" FontWeight="SemiBold" Margin="16,14,16,6" TextTrimming="CharacterEllipsis"/><ItemsPresenter/></StackPanel></ControlTemplate>
            </Setter.Value></Setter></Style></GroupStyle.ContainerStyle></GroupStyle>'
        $Ui.List.GroupStyle.Add($style)
    }
    $list = New-Object 'System.Collections.Generic.List[object]'
    foreach ($r in $rows) { $list.Add($r) }
    $source = New-Object Windows.Data.ListCollectionView (, $list)
    if ($grouped) { $source.GroupDescriptions.Add((New-Object Windows.Data.PropertyGroupDescription 'Group')) }
    $selected = $Ui.List.SelectedItem
    $Ui.List.ItemsSource = $source
    # Nothing picked at first; a row picked before stays so.
    $Ui.List.SelectedItem = $selected
}

# Sorts by a column (its number); the same one again turns the order around. -Down: the biggest first.
function Set-UiSort($Ui, [int]$Column, [switch]$Down) {
    $s = $Ui.Sorted
    $s.Down = $Down -or ($s.Column -eq $Column -and -not $s.Down)
    $s.Column = $Column
    for ($i = 0; $i -lt $Ui.Columns.Count; $i++) {
        $c = $Ui.Columns[$i]
        $c.Head.Content = if ($i -eq $Column) {
            $row = New-Object Windows.Controls.StackPanel
            $row.Orientation = 'Horizontal'
            $arrow = New-UiText ([string][char]$(if ($s.Down) { 0xE70D } else { 0xE70E })) 'Icon'
            $arrow.FontSize = 8; $arrow.Margin = '6,0,0,0'
            [void]$row.Children.Add((New-UiText "$($c.Title)")); [void]$row.Children.Add($arrow)
            $row
        } else { "$($c.Title)" }
    }
    Show-UiRows $Ui
}

# The rows ticked.
function Get-UiTicked($Ui) { @($Ui.Rows | Where-Object { $_.Ticked }) }

# The "2 apps ticked" text, the buttons that need a tick, and the box that ticks all.
function Update-UiCount($Ui) {
    if (-not $Ui.Ticks) { return }
    $ticked = @(Get-UiTicked $Ui)
    Set-UiLiveText $Ui.Count $(if ($Ui.CountText) { "$(& $Ui.CountText $ticked)" }
                               elseif (-not $Ui.AllBox -or -not $Ui.Rows.Count) { '' }
                               else { "$($ticked.Count) $($Ui.Noun)$(if ($ticked.Count -ne 1) { 's' }) ticked" })
    foreach ($b in $Ui.TickButtons) { $b.IsEnabled = $ticked.Count -gt 0 }
    if ($Ui.AllBox) {
        $can = @($Ui.Rows | Where-Object { $_.CanTick }).Count
        $Ui.AllBox.IsEnabled = $can -gt 0
        $Ui.Counting = $true
        try { $Ui.AllBox.IsChecked = if (-not $ticked.Count) { $false } elseif ($ticked.Count -ge $can) { $true } else { $null } } finally { $Ui.Counting = $false }
    }
}

# Gives the '*' column the width the others leave. Where that isn't enough, the others get narrower (not below 60%, nor
# one whose width was changed with the mouse).
function Update-UiColumns($Ui) {
    $star = @($Ui.Columns | Where-Object { "$($_.Width)" -eq '*' })[0]
    if (-not $star -or $Ui.List.ActualWidth -le 0) { return }
    $room = $Ui.List.ActualWidth - 36
    $least = [double]$(if ($star.Min) { $star.Min } else { 200 })
    $own = @($Ui.Columns | Where-Object { $_ -ne $star -and $_.Column.Width -eq $_.Now })
    $fixed = 0
    foreach ($c in $Ui.List.View.Columns) { if ($c -ne $star.Column -and @($own | ForEach-Object { $_.Column }) -notcontains $c) { $fixed += $c.Width } }
    $wanted = [double]($own | ForEach-Object { $_.Full } | Measure-Object -Sum).Sum
    $part = if ($wanted) { [math]::Max(0.6, [math]::Min(1.0, ($room - $fixed - $least) / $wanted)) }
    foreach ($c in $own) { $c.Now = [math]::Floor($c.Full * $part); $c.Column.Width = $c.Now; $fixed += $c.Now }
    $star.Column.Width = [math]::Max([math]::Min(120.0, $least), $room - $fixed)
}

# ----- Messages -----

# The message window (Show-Message): @{ Window; Head; Text; Buttons (name -> button); Result }.
# A first line that stands by itself, as in "Stop the run?", becomes the headline. $Labels: other
# words on the buttons, e.g. @{ Yes = 'Uninstall' }.
function New-MessageWindow([string]$Text, [string]$Title = 'Update Windows', [string]$Buttons = 'OK', [string]$Icon = 'None', [hashtable]$Labels = @{}, [switch]$Dark = (Test-DarkMode)) {
    $ui = New-UiWindow -Title $Title -Width 456 -Fixed -Dark:$Dark -Xaml @'
<Grid><Grid.RowDefinitions><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
  <Border Background="{DynamicResource Card}"><DockPanel Margin="24,20,24,24">
    <TextBlock x:Name="Mark" DockPanel.Dock="Left" Style="{StaticResource Icon}" FontSize="20" VerticalAlignment="Top" Margin="0,1,14,0"/>
    <TextBlock x:Name="Head" DockPanel.Dock="Top" FontSize="20" FontWeight="SemiBold" LineHeight="26" TextWrapping="Wrap" Margin="0,-3,0,10"/>
    <ScrollViewer x:Name="Scroll" VerticalScrollBarVisibility="Auto" MaxHeight="420" Focusable="False"><TextBlock x:Name="Text" TextWrapping="Wrap" LineHeight="20"/></ScrollViewer>
  </DockPanel></Border>
  <Border Grid.Row="1" Style="{StaticResource BarBorder}"><StackPanel x:Name="Bar" Orientation="Horizontal" HorizontalAlignment="Right" Margin="24,16"/></Border>
</Grid>
'@
    foreach ($n in 'Mark', 'Head', 'Text', 'Scroll', 'Bar') { $ui[$n] = $ui.Window.FindName($n) }
    $head, $rest = $Text -split '\r?\n\r?\n', 2
    if ($rest -and $head.Length -le 90 -and $head -notmatch '\n') { $ui.Head.Text = $head; $ui.Text.Text = $rest }
    else { $ui.Head.Visibility = 'Collapsed'; $ui.Text.Text = $Text }
    $mark = switch ($Icon) {
        { $_ -in 'Information', 'Asterisk' } { 0xE946, 'Accent' }
        { $_ -in 'Warning', 'Exclamation' } { 0xE7BA, 'Warning' }
        { $_ -in 'Error', 'Hand', 'Stop' } { 0xEA39, 'Bad' }
        'Question' { 0xE9CE, 'Accent' }
    }
    if ($mark) {
        $ui.Mark.Text = [string][char]$mark[0]; Set-UiColor $ui.Mark 'Foreground' $mark[1]
        if ($ui.Head.Text) { $ui.Mark.Margin = '0,2,14,0' }
    } else { $ui.Mark.Visibility = 'Collapsed' }

    $names = @(switch ($Buttons) { 'YesNo' { 'Yes', 'No' } 'YesNoCancel' { 'Yes', 'No', 'Cancel' } 'OKCancel' { 'OK', 'Cancel' } default { 'OK' } })
    # What Esc, or closing the window, answers.
    $ui.Result = $names[-1]
    $ui.Buttons = [ordered]@{}
    # A warning asks about something hard to undo: Enter gives the safe answer, and no button stands out.
    $careful = $mark -and $mark[1] -eq 'Warning' -and $names.Count -gt 1
    foreach ($n in $names) {
        $b = New-UiButton $(if ($Labels[$n]) { $Labels[$n] } else { $n }) $(if ($n -eq $names[0] -and -not $careful) { 'AccentButton' })
        $b.Tag = $n; $b.MinWidth = 88
        if ($ui.Buttons.Count) { $b.Margin = '8,0,0,0' }
        Add-UiHandler $b 'Click' { param($Source) $ui = Get-UiRoot $Source; $ui.Result = $Source.Tag; $ui.Window.Close() } 'Message'
        $ui.Buttons[$n] = $b
        [void]$ui.Bar.Children.Add($b)
    }
    $ui.Buttons[$names[-1]].IsCancel = $true
    $ui.Default = $ui.Buttons[$(if ($careful) { $names[-1] } else { $names[0] })]
    $ui.Default.IsDefault = $true
    [Windows.Input.FocusManager]::SetFocusedElement($ui.Window, $ui.Default)
    $ui.CopyText = $Text
    # A screen reader starts at the button: that says the question too.
    [Windows.Automation.AutomationProperties]::SetHelpText($ui.Default, $Text)
    try { [Windows.Automation.AutomationProperties]::SetIsDialog($ui.Window, $true) } catch { }
    Add-UiHandler $ui.Window 'PreviewKeyDown' {
        param($Source, $E)
        $s = $Source.Tag.Scroll
        if ($s.ScrollableHeight -le 0) { return }
        switch ("$($E.Key)") {
            'Next' { $s.PageDown(); $E.Handled = $true }   # Page Down
            'PageUp' { $s.PageUp(); $E.Handled = $true }
            'Down' { $s.LineDown(); $E.Handled = $true }
            'Up' { $s.LineUp(); $E.Handled = $true }
        }
    } 'Message'
    Add-UiCopyKey $ui
    $ui
}

# Ctrl+C copies $Ui.CopyText, as in Windows' own message boxes.
function Add-UiCopyKey($Ui) {
    Add-UiHandler $Ui.Window 'PreviewKeyDown' {
        param($Source, $E)
        if ("$($E.Key)" -eq 'C' -and "$([Windows.Input.Keyboard]::Modifiers)" -eq 'Control') { [Windows.Clipboard]::SetText($Source.Tag.CopyText); $E.Handled = $true }
    } 'Copy'
}

# A message, like [Windows.Forms.MessageBox]::Show, in the windows' look. Takes the same values in one
# array: @([owner,] text, title, buttons ('OK', 'YesNo', 'YesNoCancel', 'OKCancel'), icon
# ('Information', 'Warning', 'Error', 'Question')). The owner: a WPF or a Windows Forms window, or a
# window's $ui. Returns the button pressed ([Windows.Forms.DialogResult]; it compares equal to 'Yes',
# 'No', ...). $Labels: other words on the buttons, e.g. @{ Yes = 'Uninstall' }.
function Show-Message([object[]]$Parts, [switch]$Dark = (Test-DarkMode), [hashtable]$Labels = @{}) {
    Initialize-Ui
    $p = @($Parts)
    $owner = $null
    # An owner first (or $null for none, from callers that may have one).
    if ($p.Count -ge 2 -and ($null -eq $p[0] -or $p[0] -is [Windows.Forms.IWin32Window] -or $p[0] -is [Windows.Window] -or $p[0] -is [hashtable])) { $owner = $p[0]; $p = @($p[1..($p.Count - 1)]) }
    $title = if ($p.Count -gt 1) { "$($p[1])" } else { 'Update Windows' }
    $buttons = if ($p.Count -gt 2) { "$($p[2])" } else { 'OK' }
    $icon = if ($p.Count -gt 3) { "$($p[3])" } else { 'None' }
    $ui = New-MessageWindow "$($p[0])" $title $buttons $icon $Labels -Dark:$Dark
    $ui.IsMessage = $true
    [void](Show-UiWindow $ui $owner)
    [Windows.Forms.DialogResult]$ui.Result
}
