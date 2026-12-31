// What a run writes about itself while it goes on: update-logs\state\run-view.json (Start-RunView and the others in lib\Logging.ps1).

using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;

namespace UpdateWindowsApp
{
    // State: "waiting", "running", "skipped" or its result. Internal: the run's own work (the lists of apps).
    public class RunStep { public string Name = "", State = "", Note = ""; public double Usual = -1, Rest = -1; public bool Internal; }

    public class RunView
    {
        public int Process;             // its id
        public string Kind = "run";     // or "check"
        public string Phase = "", Log = "", Outcome = "", Messages = "", Report = "", Health = "";
        public bool Done, Restart;
        public List<RunStep> Steps = new List<RunStep>();

        public static string FilePath { get { return Path.Combine(App.LogRoot, @"state\run-view.json"); } }

        // What the run going on (or the last one) wrote, or null.
        public static RunView Read()
        {
            string text;
            try { using (StreamReader r = Files.Open(FilePath, Encoding.UTF8)) text = r.ReadToEnd(); }
            catch (IOException) { return null; }
            catch (UnauthorizedAccessException) { return null; }
            var all = JsonTree.Read(text) as Dictionary<string, object>;
            if (all == null) return null;
            var v = new RunView
            {
                Kind = Word(all, "Kind"), Phase = Word(all, "Phase"), Log = Word(all, "Log"), Outcome = Word(all, "Outcome"), Report = Word(all, "Report"), Health = Word(all, "Health"),
                Done = Word(all, "Done") == "true", Restart = Word(all, "Restart") == "true"
            };
            int.TryParse(Word(all, "Process"), NumberStyles.Integer, CultureInfo.InvariantCulture, out v.Process);
            var messages = new List<string>();
            foreach (object m in JsonTree.List(all, "Messages")) if (m is string && (string)m != "") messages.Add((string)m);
            v.Messages = string.Join(" ", messages);
            foreach (object s in JsonTree.List(all, "Steps"))
            {
                var step = s as Dictionary<string, object>;
                if (step == null) continue;
                var one = new RunStep { Name = Word(step, "Name"), State = Word(step, "State"), Note = Word(step, "Note"), Internal = Word(step, "Internal") == "true" };
                double usual;   // the minutes it usually takes
                if (double.TryParse(Word(step, "Usual"), NumberStyles.Float, CultureInfo.InvariantCulture, out usual)) one.Usual = usual;
                double rest;    // and those the run still takes after it (Get-PlanView in lib\Plan.ps1)
                if (double.TryParse(Word(step, "Rest"), NumberStyles.Float, CultureInfo.InvariantCulture, out rest)) one.Rest = rest;
                v.Steps.Add(one);
            }
            return v;
        }
        static string Word(Dictionary<string, object> from, string name) { return JsonTree.Word(from, name); }
    }

    // Reads a json text with objects and lists in it: a Dictionary<string, object>, a List<object>, or a text (numbers, true and
    // false too), or null. (Json in Status.cs is for the flat files, which the icon reads all day. The library for it takes megabytes.)
    public class JsonTree
    {
        class Broken : Exception { }

        string text;
        int at;

        // Null when it isn't whole.
        public static object Read(string text)
        {
            var j = new JsonTree { text = text ?? "" };
            try
            {
                object all = j.Value(0);
                return j.Next() == '\0' && j.at >= j.text.Length ? all : null;
            }
            catch (Broken) { return null; }
        }

        public static string Word(Dictionary<string, object> from, string name) { object v; return from.TryGetValue(name, out v) ? v as string ?? "" : ""; }
        // (PowerShell writes a list of one as that one, sometimes.)
        public static List<object> List(Dictionary<string, object> from, string name)
        {
            object v;
            return !from.TryGetValue(name, out v) || v == null ? new List<object>() : v as List<object> ?? new List<object> { v };
        }

        char Next() { while (at < text.Length && (char.IsWhiteSpace(text[at]) || text[at] == '\uFEFF')) at++; return at < text.Length ? text[at] : '\0'; }
        void Take(char c) { if (Next() != c) throw new Broken(); at++; }

        object Value(int depth)
        {
            if (depth > 50) throw new Broken();
            char c = Next();
            if (c == '"') return Quoted();
            if (c == '{')
            {
                var o = new Dictionary<string, object>(StringComparer.OrdinalIgnoreCase);
                at++;
                if (Next() == '}') { at++; return o; }
                while (true)
                {
                    if (Next() != '"') throw new Broken();
                    string name = Quoted();
                    Take(':');
                    o[name] = Value(depth + 1);
                    if (Next() == ',') { at++; continue; }
                    Take('}');
                    return o;
                }
            }
            if (c == '[')
            {
                var list = new List<object>();
                at++;
                if (Next() == ']') { at++; return list; }
                while (true)
                {
                    list.Add(Value(depth + 1));
                    if (Next() == ',') { at++; continue; }
                    Take(']');
                    return list;
                }
            }
            int from = at;
            double n;
            while (at < text.Length && (char.IsLetterOrDigit(text[at]) || "+-.".IndexOf(text[at]) >= 0)) at++;
            string word = text.Substring(from, at - from);
            if (word == "null") return null;
            if (word != "true" && word != "false" && !double.TryParse(word, NumberStyles.Float, CultureInfo.InvariantCulture, out n)) throw new Broken();
            return word;
        }

        string Quoted()
        {
            var s = new StringBuilder();
            for (at++; at < text.Length; at++)
            {
                char c = text[at];
                if (c == '"') { at++; return s.ToString(); }
                if (c == '\\')
                {
                    if (++at == text.Length) break;
                    c = text[at];
                    int i = "bfnrt".IndexOf(c), code;
                    if (i >= 0) c = "\b\f\n\r\t"[i];
                    else if (c == 'u')
                    {
                        if (at + 4 >= text.Length || !int.TryParse(text.Substring(at + 1, 4), NumberStyles.AllowHexSpecifier, CultureInfo.InvariantCulture, out code)) break;
                        c = (char)code; at += 4;
                    }
                }
                s.Append(c);
            }
            throw new Broken();
        }
    }
}
