// The windows' look: the colours of lib\Colors.csv and the styles of lib\Styles.xaml, which are both in this program.

using System;
using System.Collections.Generic;
using System.IO;
using System.Reflection;
using System.Windows;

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
    }
}
