// PowerShell inside this program, for the work behind its windows: what lib\ has for a run is used here too. Loaded when it's
// first needed, or once a window is drawn (Load). Its functions run one after another, on a thread of their own.

using System;
using System.Collections;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Management.Automation;
using System.Management.Automation.Runspaces;
using System.Threading;
using System.Threading.Tasks;

namespace UpdateWindowsApp
{
    // An error from PowerShell.
    public class EngineException : Exception { public EngineException(string words, Exception from) : base(words, from) { } }

    public static class Engine
    {
        // For the tests: answers instead of PowerShell. Gets the command or script and its arguments, and gives an object, several
        // (object[]), or an Exception to throw.
        public static Func<string, object[], object> Fake;

        static readonly object gate = new object();
        static Task<Runspace> main;
        static Task last = Task.FromResult(0);

        // Has it loaded in the background.
        public static void Load() { if (Fake == null) Ready(); }

        static Task<Runspace> Ready()
        {
            lock (gate)
            {
                // (One that didn't load is tried again the next time.)
                if (main == null || main.IsFaulted) main = Task.Run(() => Open("param($Root) . \"$Root\\lib\\Engine.ps1\" $Root"));
                return main;
            }
        }

        static Runspace Open(string start)
        {
            // Our own files, whatever Windows says about scripts, as update.cmd does it.
            Environment.SetEnvironmentVariable("PSExecutionPolicyPreference", "Bypass");
            Runspace space = RunspaceFactory.CreateRunspace(InitialSessionState.CreateDefault2());
            space.ApartmentState = ApartmentState.STA;
            space.ThreadOptions = PSThreadOptions.ReuseThread;
            space.Open();
            try
            {
                // (Not Invoke: what this defines has to stay.)
                using (PowerShell shell = PowerShell.Create())
                {
                    shell.Runspace = space;
                    shell.AddScript(start, false).AddArgument(App.Root).Invoke();
                }
                return space;
            }
            catch { space.Dispose(); throw; }
        }

        // Runs one of the functions of lib\: its parameters as names and values, true for a switch.
        public static Task<List<PSObject>> Call(string command, params object[] nameValue) { return Queue(command, true, nameValue); }

        // Runs a script, which gets args in its param(). Never put a value in its text. (What it sets is gone afterwards.)
        public static Task<List<PSObject>> Script(string script, params object[] args) { return Queue(script, false, args); }

        static Task<List<PSObject>> Queue(string text, bool command, object[] args)
        {
            if (Fake != null) return Pretend(text, args);
            lock (gate)
            {
                Task before = last;
                Task<List<PSObject>> now = Task.Run(async delegate
                {
                    try { await before.ConfigureAwait(false); } catch (Exception) { }   // its caller got that
                    return Invoke(await Ready().ConfigureAwait(false), text, command, args, CancellationToken.None);
                });
                last = now;
                return now;
            }
        }

        // Runs a slow lookup of lib\StepHelpers.ps1 beside everything else. The command takes -Stop, and gets stop with it.
        public static Task<List<PSObject>> Apart(string command, CancellationToken stop, params object[] nameValue)
        {
            if (Fake != null) return Pretend(command, nameValue);
            var all = new List<object>(nameValue) { "Stop", stop };
            return Task.Run(delegate
            {
                using (Runspace space = Open("param($Root) $ErrorActionPreference = 'Stop'; . \"$Root\\lib\\Paths.ps1\"; . \"$Root\\lib\\StepHelpers.ps1\"; $ErrorActionPreference = 'Continue'"))
                    return Invoke(space, command, true, all.ToArray(), stop);
            });
        }

        static List<PSObject> Invoke(Runspace space, string text, bool command, object[] args, CancellationToken stop)
        {
            if (stop.IsCancellationRequested) throw new OperationCanceledException();
            using (PowerShell shell = PowerShell.Create())
            {
                shell.Runspace = space;
                // Inside a try: without one around it, an error that ends only its statement would go by, and what comes after
                // it run on as if all were well.
                if (command)
                {
                    var with = new Hashtable();
                    for (int i = 0; i + 1 < args.Length; i += 2) with[args[i]] = args[i + 1];
                    shell.AddScript("param($UwDo, $UwWith) try { & $UwDo @UwWith } catch { throw }", true).AddArgument(text).AddArgument(with);
                }
                else shell.AddScript("param($UwDo, $UwWith) $UwDo = [scriptblock]::Create($UwDo); try { & $UwDo @UwWith } catch { throw }", true).AddArgument(text).AddArgument(args);
                using (stop.Register(delegate { shell.BeginStop(null, null); }))
                {
                    try { return new List<PSObject>(shell.Invoke()); }
                    catch (PipelineStoppedException) { throw new OperationCanceledException(); }
                    // In the words that $_ has.
                    catch (RuntimeException e) { throw new EngineException(e.ErrorRecord == null ? e.Message : e.ErrorRecord.ToString(), e); }
                }
            }
        }

        static Task<List<PSObject>> Pretend(string text, object[] args)
        {
            var done = new TaskCompletionSource<List<PSObject>>();
            try
            {
                object answer = Fake(text, args);
                var asked = answer as PSObject;
                if (asked != null && !(asked.BaseObject is PSCustomObject)) answer = asked.BaseObject;
                if (answer is Exception) done.SetException((Exception)answer); else done.SetResult(List(answer));
            }
            catch (Exception e) { done.SetException(e); }
            return done.Task;
        }

        // Before the program ends: PowerShell's own thread would keep it going. Not waited for: the caller ends the process.
        public static bool Loaded { get { return main != null; } }

        // ----- Reading what comes back -----

        // A property of an object, or a key of a hashtable; null when there is none.
        public static object Get(object from, string name)
        {
            var o = from as PSObject;
            var table = (o == null ? from : o.BaseObject) as IDictionary;
            object value = null;
            if (table != null) { foreach (DictionaryEntry e in table) if (name.Equals(e.Key as string, StringComparison.OrdinalIgnoreCase)) value = e.Value; }
            else if (from != null) { PSPropertyInfo p = (o ?? PSObject.AsPSObject(from)).Properties[name]; if (p != null) value = p.Value; }
            o = value as PSObject;
            return o == null || o.BaseObject is PSCustomObject ? value : o.BaseObject;
        }

        public static string Text(object from, string name) { return Text(Get(from, name)); }
        public static string Text(object value) { return value == null ? "" : Convert.ToString(value is PSObject ? ((PSObject)value).BaseObject : value, CultureInfo.InvariantCulture); }

        // (0 for what isn't a number.)
        public static double Number(object from, string name)
        {
            object v = Get(from, name);
            double n;
            return v != null && double.TryParse(Convert.ToString(v, CultureInfo.InvariantCulture), NumberStyles.Float, CultureInfo.InvariantCulture, out n) ? n : 0;
        }

        public static bool Flag(object from, string name) { return LanguagePrimitives.IsTrue(Get(from, name)); }
        public static List<PSObject> List(object from, string name) { return List(Get(from, name)); }

        // One thing, several or none, as a list without the empty ones.
        public static List<PSObject> List(object value)
        {
            var all = new List<PSObject>();
            object bare = value is PSObject ? ((PSObject)value).BaseObject : value;
            if (bare == null) return all;
            if (bare is IEnumerable && !(bare is string) && !(bare is IDictionary)) { foreach (object v in (IEnumerable)bare) if (v != null) all.Add(PSObject.AsPSObject(v)); }
            else all.Add(PSObject.AsPSObject(value));
            return all;
        }
    }
}
