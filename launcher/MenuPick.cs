// What a page of the main window is opened with: the run and the name to go back to, the step whose log to show, or what was
// ticked there before the window opened again as administrator. Message: what to say instead when there is nothing to open.

using System;
using System.Collections.Generic;
using System.Text;

namespace UpdateWindowsApp
{
    public class MenuPick
    {
        public string Run, Name, Step, Message;
        public string[] Ticks = new string[0];   // in the page's own words
        // Opened again as administrator from this page: it says how to go on.
        public bool Again;

        public bool Has(string tick) { return Array.IndexOf(Ticks, tick) >= 0; }

        // As one word for a command line (-Pick), or null when nothing is picked. It only says what to tick: the page asks as ever.
        public string Pack()
        {
            if (!Again) return null;
            var all = new List<string> { Run, Name };
            all.AddRange(Ticks);
            return Convert.ToBase64String(Encoding.UTF8.GetBytes(string.Join("\n", all.ConvertAll(delegate(string s) { return (s ?? "").Replace("\n", " "); }).ToArray())));
        }

        // null: it isn't one.
        public static MenuPick Unpack(string text)
        {
            string[] all;
            try { all = Encoding.UTF8.GetString(Convert.FromBase64String(text)).Split('\n'); } catch (FormatException) { return null; }
            if (all.Length < 2) return null;
            var pick = new MenuPick { Run = all[0] == "" ? null : all[0], Name = all[1] == "" ? null : all[1], Again = true, Ticks = new string[all.Length - 2] };
            Array.Copy(all, 2, pick.Ticks, 0, pick.Ticks.Length);
            return pick;
        }
    }
}
