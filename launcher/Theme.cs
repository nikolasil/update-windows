// The windows' look: the colours of lib\Colors.csv and the styles of lib\Styles.xaml, which are both in this program.
// (Table, Color and Resource load nothing of WPF: the icon by the clock uses them.)

using System;
using System.Collections.Generic;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

namespace UpdateWindowsApp
{
    public static class Theme
    {
        static Dictionary<string, string[]> table;

        // name -> light, dark (both "#RRGGBB"), and the name in SystemColors for high contrast.
        public static Dictionary<string, string[]> Table
        {
            get
            {
                if (table != null) return table;
                var all = new Dictionary<string, string[]>();
                using (var r = new StreamReader(Resource("Colors.csv")))
                {
                    r.ReadLine();
                    for (string line; (line = r.ReadLine()) != null; ) { string[] p = line.Split(','); if (p.Length == 4) all[p[0]] = new[] { p[1], p[2], p[3] }; }
                }
                return table = all;
            }
        }

        public static Stream Resource(string name) { return Assembly.GetExecutingAssembly().GetManifestResourceStream(name); }

        // "#RRGGBB", for what isn't WPF.
        public static string Color(string name, bool dark) { return Table[name][dark ? 1 : 0]; }

        // ----- WPF -----

        static readonly Dictionary<string, object> sets = new Dictionary<string, object>();   // made once: colours and styles

        // The theme's colours as brushes, by name. High contrast has a set per choice of Windows colours.
        public static ResourceDictionary Colors(bool dark)
        {
            string name = !SystemParameters.HighContrast ? (dark ? "dark" : "light")
                : "contrast " + SystemColors.WindowColor + SystemColors.WindowTextColor + SystemColors.HighlightColor + SystemColors.HotTrackColor;
            object made;
            if (sets.TryGetValue(name, out made)) return (ResourceDictionary)made;
            ResourceDictionary set = Colors(dark, SystemParameters.HighContrast);
            sets[name] = set;
            return set;
        }

        public static ResourceDictionary Colors(bool dark, bool contrast)
        {
            var set = new ResourceDictionary();
            foreach (KeyValuePair<string, string[]> c in Table)
            {
                var brush = new SolidColorBrush((Color)(contrast ? typeof(SystemColors).GetProperty(c.Value[2] + "Color").GetValue(null, null)
                    : ColorConverter.ConvertFromString(c.Value[dark ? 1 : 0])));
                brush.Freeze();
                set.Add(c.Key, brush);
            }
            return set;
        }

        // The styles, by their x:Key.
        public static ResourceDictionary Styles
        {
            get
            {
                object made;
                if (sets.TryGetValue("styles", out made)) return (ResourceDictionary)made;
                using (Stream s = Resource("Styles.xaml")) { var set = (ResourceDictionary)XamlReader.Load(s); sets["styles"] = set; return set; }
            }
        }

        public static Style Style(string name) { return (Style)Styles[name]; }

        // Gives a control's property a colour by name; it follows the theme.
        public static void Set(FrameworkElement control, DependencyProperty property, string color) { control.SetResourceReference(property, color); }

        static ImageSource icon;
        static bool watching;

        // A window with the look of all of them, still empty. dark: null follows Windows.
        public static Window NewWindow(string title, bool? dark)
        {
            if (!watching)
            {
                // An error in a handler would end the program.
                watching = true;
                Dispatcher.CurrentDispatcher.UnhandledException += delegate(object sender, DispatcherUnhandledExceptionEventArgs e) { e.Handled = true; App.WriteError("Window", e.Exception); };
            }
            if (icon == null) icon = BitmapFrame.Create(Resource("app.ico"), BitmapCreateOptions.None, BitmapCacheOption.Default);
            var w = new Window { Title = title, Tag = dark, Icon = icon, FontFamily = (FontFamily)Styles["TextFont"], FontSize = 14, UseLayoutRounding = true, SnapsToDevicePixels = true };
            w.Resources.MergedDictionaries.Add(Colors(dark ?? App.Dark()));
            w.Resources.MergedDictionaries.Add(Styles);
            Set(w, Control.BackgroundProperty, "Window");
            Set(w, Control.ForegroundProperty, "Text");
            TextOptions.SetTextFormattingMode(w, TextFormattingMode.Display);
            w.SourceInitialized += delegate { TitleBar(w); };
            // Windows' theme may have changed while another window was in front.
            w.Activated += delegate { Update(w); };
            return w;
        }

        // Changes an open window to Windows' theme of now, if it differs.
        public static void Update(Window w)
        {
            ResourceDictionary now = Colors((bool?)w.Tag ?? App.Dark());
            if (w.Resources.MergedDictionaries[0] == now) return;
            w.Resources.MergedDictionaries[0] = now;
            TitleBar(w);
        }

        // The title bar in the window's colour, dark or light (Windows 10 2004 and later; the colour: Windows 11).
        static void TitleBar(Window w)
        {
            IntPtr handle = new WindowInteropHelper(w).Handle;
            if (handle == IntPtr.Zero) return;
            int dark = (bool?)w.Tag ?? App.Dark() ? 1 : 0;
            DwmSetWindowAttribute(handle, 20, ref dark, 4);
            Color c = ((SolidColorBrush)w.Background).Color;
            int color = SystemParameters.HighContrast ? -1 : c.R | c.G << 8 | c.B << 16;   // -1: Windows' own
            DwmSetWindowAttribute(handle, 35, ref color, 4);
        }

        // Windows 11's round corners and shadow for a window without a title bar; false on Windows 10, which has neither.
        public static bool Round(IntPtr window) { int round = 2; return DwmSetWindowAttribute(window, 33, ref round, 4) == 0; }

        // In front of the others, with the keyboard.
        public static void ToFront(Window w) { SetForegroundWindow(new WindowInteropHelper(w).Handle); w.Activate(); }

        public static TextBlock Text(string text, string style) { return new TextBlock { Text = text, Style = Style(style) }; }

        [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int size);
        [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr window);
    }
}
