// Runs the steps of a run (lib\Runner.ps1, Invoke-RunPlan): each in a PowerShell of its own, several at a time, in the
// order the plan allows (lib\Plan.ps1). StepRunner is in update.ps1's process, StepWorker in each of the others
// (lib\StepHost.ps1); they talk over a pipe. It uses nothing else of launcher\: a git copy without "Update Windows.exe"
// compiles this file by itself.
//
// Stopping a step ends only what that step started: its process is in a Windows job of its own. At a normal end nothing
// is ended: the apps that installers start live on.

using System;
using System.Collections;
using System.Collections.Generic;
using System.Collections.Specialized;
using System.ComponentModel;
using System.IO;
using System.IO.Pipes;
using System.Linq;
using System.Management.Automation;
using System.Management.Automation.Runspaces;
using System.Net;
using System.Runtime.InteropServices;
using System.Runtime.Serialization.Formatters.Binary;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Win32.SafeHandles;

namespace UpdateWindowsApp
{
    // What Next gives. Kind: "start" (may this step start? answer with Start or Skip), "lines" (new output of a step that
    // is shown live), "end" (Run says how it went), "done" (nothing left), "broken" (no process can be started: Text).
    public class StepEvent { public string Kind, Name, Text; public string[] Lines; public StepRun Run; }

    // One try of a step: its output, sorted as Read-StepOutput in lib\Runner.ps1 does.
    public class StepRun
    {
        const int KeepFirst = 1000, KeepLast = 4000, LongLine = 5000;
        public string Name, Note, Error;                // Error: why it failed
        public bool Warned, TimedOut, Stopped, Held;    // Held: the steps after it wait until Settle or Again
        public double Minutes;                          // its time limit
        public double Seconds;                          // how long it worked: without sleep, and without waiting at a gate
        public List<string[]> Trends = new List<string[]>();
        public List<string> Lines = new List<string>(); // once it has ended

        internal bool Echo;
        internal string Log;
        internal double Started, Paused, PausedSince = -1;
        internal Regex Warning, Ignored, Progress;
        readonly List<string> first = new List<string>();
        readonly Queue<string> last = new Queue<string>();
        long left;
        StreamWriter writer;
        bool noLog;

        static readonly Regex NoteLine = new Regex("^##note: (.*)$", RegexOptions.IgnoreCase), TrendLine = new Regex(@"^##trend: ([^|]*)\|([^|]*)\|(.*)$", RegexOptions.IgnoreCase);

        internal double Worked(double now) { return now - Started - Paused - (PausedSince >= 0 ? now - PausedSince : 0); }

        // Takes in new lines, and gives the ones to show.
        internal List<string> Take(string[] lines)
        {
            var shown = new List<string>();
            foreach (var line in lines)
            {
                if (line.StartsWith("##", StringComparison.Ordinal))
                {
                    var m = NoteLine.Match(line);
                    if (m.Success) { Note = m.Groups[1].Value; continue; }
                    if (string.Equals(line, "##error", StringComparison.OrdinalIgnoreCase)) { Warned = true; continue; }
                    m = TrendLine.Match(line);
                    if (m.Success) { Trends.Add(new[] { m.Groups[1].Value, m.Groups[2].Value, m.Groups[3].Value }); continue; }
                }
                shown.Add(line);
                Keep(line);
                if (!Progress.IsMatch(line)) Write(line);
                if (!Warned && Warning.IsMatch(line) && !Ignored.IsMatch(line)) Warned = true;
            }
            try { if (writer != null) writer.Flush(); } catch (IOException) { noLog = true; }
            return shown;
        }

        // The log has everything; here the first and the last lines are enough, and the warnings between them.
        void Keep(string line)
        {
            if (line.Length > LongLine) line = line.Substring(0, LongLine) + "...";
            if (first.Count < KeepFirst) { first.Add(line); return; }
            last.Enqueue(line);
            if (last.Count <= KeepLast) return;
            var old = last.Dequeue();
            if (old.StartsWith("WARNING:", StringComparison.OrdinalIgnoreCase) && first.Count < 2 * KeepFirst) first.Add(old); else left++;
        }

        // A line that can't be written never ends a run.
        void Write(string line)
        {
            if (noLog || Log == null) return;
            try
            {
                if (writer == null) writer = new StreamWriter(new FileStream(Log, FileMode.Append, FileAccess.Write, FileShare.ReadWrite | FileShare.Delete), new UTF8Encoding(true));
                writer.WriteLine(line);
            }
            catch (IOException) { noLog = true; }
            catch (UnauthorizedAccessException) { noLog = true; }
        }

        internal void End(double now)
        {
            Seconds = Math.Max(0, Worked(now));
            try { if (writer != null) writer.Dispose(); } catch (IOException) { }
            writer = null; noLog = true;
            Lines.AddRange(first);
            if (left > 0) Lines.Add("... (" + left + " more lines: its log has them)");
            Lines.AddRange(last);
            if (Error != null && !TimedOut && !Stopped) Lines.Add(Error);
        }
    }

    // The messages: a length, a kind and the rest.
    static class Frames
    {
        // To the worker: Setup, Start, Gate (the answer). From it: Ready, Lines, Gate (the question), End.
        public const byte Setup = 1, Start = 2, Gate = 3, Ready = 4, Lines = 5, End = 6;
        const int Largest = 256 << 20;

        public static byte[] Make(byte kind, Action<BinaryWriter> write)
        {
            var memory = new MemoryStream();
            var w = new BinaryWriter(memory, new UTF8Encoding(false));
            w.Write(0); w.Write(kind);
            if (write != null) write(w);
            w.Flush();
            memory.Position = 0; w.Write((int)memory.Length - 4); w.Flush();
            return memory.ToArray();
        }
        public static BinaryReader Read(byte[] frame) { var r = new BinaryReader(new MemoryStream(frame), new UTF8Encoding(false)); r.ReadByte(); return r; }
        // (What a program printed can have half of a letter's pair in it: that comes out as another sign.)
        public static void WriteText(BinaryWriter w, string text) { w.Write(text != null); if (text != null) w.Write(text); }
        public static string ReadText(BinaryReader r) { return r.ReadBoolean() ? r.ReadString() : null; }

        // The next message, or null at the end.
        public static async Task<byte[]> Next(Stream pipe)
        {
            var size = await Exactly(pipe, 4).ConfigureAwait(false);
            if (size == null) return null;
            int length = BitConverter.ToInt32(size, 0);
            if (length < 1 || length > Largest) throw new IOException("A message that makes no sense.");
            return await Exactly(pipe, length).ConfigureAwait(false);
        }
        static async Task<byte[]> Exactly(Stream pipe, int count)
        {
            var data = new byte[count];
            for (int at = 0; at < count; )
            {
                int n = await pipe.ReadAsync(data, at, count - at).ConfigureAwait(false);
                if (n == 0) return null;
                at += n;
            }
            return data;
        }

        // A variable of a step, as it is: hashtables, [ordered], arrays, versions, dates, script blocks. (Both ends are this
        // program, and the worker runs whatever code it is sent, so BinaryFormatter opens no door here.) What can't be
        // copied like that goes as PowerShell's own copy, with its properties.
        public static byte[] Pack(object value)
        {
            if (value == null) return new byte[0];
            // (Whatever goes wrong with an odd one costs no run: at worst the step it is for fails.)
            try
            {
                var plain = Plain(value, 0);
                if (plain == null) return new byte[0];
                var memory = new MemoryStream();
                memory.WriteByte(1);
                new BinaryFormatter().Serialize(memory, plain);
                return memory.ToArray();
            }
            catch (Exception) { }
            return new byte[] { 2 }.Concat(Encoding.UTF8.GetBytes(PSSerializer.Serialize(value, 4))).ToArray();
        }
        public static object Unpack(byte[] data)
        {
            if (data.Length == 0) return null;
            if (data[0] == 2) return PSSerializer.Deserialize(Encoding.UTF8.GetString(data, 1, data.Length - 1));
            return new BinaryFormatter().Deserialize(new MemoryStream(data, 1, data.Length - 1));
        }
        // Without PowerShell's wrapping around values, which would change what is in it on the way.
        static object Plain(object value, int depth)
        {
            var wrapped = value as PSObject;
            if (wrapped != null) { if (wrapped.BaseObject is PSCustomObject) return value; value = wrapped.BaseObject; }
            if (depth > 20 || value == null) return value;
            if (value.GetType() == typeof(Hashtable))
            {
                var copy = new Hashtable(StringComparer.CurrentCultureIgnoreCase);
                foreach (DictionaryEntry e in (Hashtable)value) copy[Plain(e.Key, depth + 1)] = Plain(e.Value, depth + 1);
                return copy;
            }
            if (value.GetType() == typeof(OrderedDictionary))
            {
                var copy = new OrderedDictionary(StringComparer.CurrentCultureIgnoreCase);
                foreach (DictionaryEntry e in (OrderedDictionary)value) copy.Add(Plain(e.Key, depth + 1), Plain(e.Value, depth + 1));
                return copy;
            }
            var list = value as object[];
            return list != null && list.GetType() == typeof(object[]) ? list.Select(v => Plain(v, depth + 1)).ToArray() : value;
        }
    }

    // In update.ps1's process. Its thread asks (Next) and answers; everything else happens on other threads.
    public sealed class StepRunner : IDisposable
    {
        // Held: failed, and others wait for it: update.ps1 says whether it is tried again (Again) or that was it (Settle).
        enum State { Waiting, Asked, Queued, Running, AtGate, Held, Done }
        class Step
        {
            public int Index; public string Name; public string[] WaitsFor, Gate; public bool Alone; public double Usual, Path = -1;
            public Dictionary<string, bool> Locks, GateLocks;   // name -> alone (false: shared)
            public State State; public StepRun Run; public Worker Worker; public byte[] Message;
            public double KillAt = -1, GiveUpAt = -1, NotBefore;
        }
        class Worker
        {
            public NamedPipeServerStream Pipe; public IntPtr Job, Process; public int Id;
            public bool Connected, Idle; public Step Step; public double ReadyBy;   // ReadyBy: when it has to be ready for the next step
            public Task Exited; public readonly SemaphoreSlim Sending = new SemaphoreSlim(1);
        }

        // How long a worker may take to start (an antivirus looks at it first), and how often that may fail.
        public double StartSeconds = 90;
        public int StartTries = 3;
        public double StillSeconds = 60;    // a longer time without a Tick was sleep
        public bool Gentle;                 // the steps give way to other programs
        public string Warning = "", Ignored = "", Progress = "";   // the patterns of lib\Runner.ps1
        public int WorkersStarted;

        readonly object sync = new object();
        readonly byte[] code;
        readonly string powershell, host, helpers, script;
        readonly int slots;
        readonly List<Step> steps = new List<Step>();
        readonly Dictionary<string, Step> byName = new Dictionary<string, Step>(StringComparer.OrdinalIgnoreCase);
        readonly List<Worker> workers = new List<Worker>();
        readonly Queue<StepEvent> events = new Queue<StepEvent>();
        readonly HashSet<string> changedVariables = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { "PSModulePath" };
        Regex warning, ignored, progress;
        Timer timer;
        int failures, echoing;
        bool stopping, broken, closed, saidDone;
        double ticked;
        string why;

        // $code: this assembly's bytes, for the workers. $script: what runs a step ($StepScript in lib\Runner.ps1).
        public StepRunner(byte[] code, string powershell, string host, string helpers, string script, int slots)
        {
            this.code = code; this.powershell = powershell; this.host = host; this.helpers = helpers; this.script = script; this.slots = Math.Max(1, slots);
        }

        // $locks: name -> 'alone' or 'shared'.
        public void Add(string name, string[] waitsFor, string[] gate, IDictionary locks, bool alone, double usual)
        {
            var s = new Step { Index = steps.Count, Name = name, WaitsFor = waitsFor ?? new string[0], Gate = gate ?? new string[0], Alone = alone, Usual = usual, Locks = NewLocks(), GateLocks = NewLocks() };
            if (locks != null) foreach (DictionaryEntry e in locks) s.Locks["" + e.Key] = !string.Equals("" + e.Value, "shared", StringComparison.OrdinalIgnoreCase);
            byName.Add(name, s); steps.Add(s);   // (two of one name can't be told apart: an error, and they run one after another)
        }
        static Dictionary<string, bool> NewLocks() { return new Dictionary<string, bool>(StringComparer.OrdinalIgnoreCase); }

        public void Begin()
        {
            const RegexOptions o = RegexOptions.IgnoreCase | RegexOptions.CultureInvariant | RegexOptions.Compiled;
            warning = new Regex(Warning, o); ignored = new Regex(Ignored, o); progress = new Regex(Progress, o);
            foreach (var s in steps) Longest(s, new HashSet<Step>());
            lock (sync) { Schedule(); timer = new Timer(Tick, null, 250, 250); }
        }

        // The minutes from this step's start to the end of the longest row of steps that wait for each other.
        double Longest(Step s, HashSet<Step> above)
        {
            if (s.Path >= 0) return s.Path;
            if (!above.Add(s)) return 0;   // they wait for each other: Schedule copes
            double rest = 0;
            foreach (var t in steps) if (t != s && t.WaitsFor.Concat(t.Gate).Contains(s.Name, StringComparer.OrdinalIgnoreCase)) rest = Math.Max(rest, Longest(t, above));
            above.Remove(s);
            return s.Path = s.Usual + rest;
        }

        // ----- For update.ps1's thread -----

        // The next thing that happened, or null when nothing did for this long.
        public StepEvent Next(int milliseconds)
        {
            lock (sync)
            {
                if (events.Count == 0) Monitor.Wait(sync, milliseconds);
                if (events.Count == 0) return null;
                var e = events.Dequeue();
                if (e.Kind == "lines") echoing -= e.Lines.Length;
                return e;
            }
        }
        void Say(StepEvent e) { events.Enqueue(e); if (e.Kind == "lines") echoing += e.Lines.Length; Monitor.PulseAll(sync); }

        public void Skip(string name) { lock (sync) { byName[name].State = State.Done; Schedule(); } }

        public void Start(string name, string stepCode, double minutes, string log, bool echo, IDictionary variables)
        {
            var packed = new List<KeyValuePair<string, byte[]>>();
            foreach (DictionaryEntry e in variables) packed.Add(new KeyValuePair<string, byte[]>("" + e.Key, Frames.Pack(e.Value)));
            lock (sync)
            {
                var s = byName[name];
                if (s.State != State.Asked || stopping || broken) return;
                s.Run = new StepRun { Name = s.Name, Minutes = minutes, Log = log, Echo = echo, Warning = warning, Ignored = ignored, Progress = progress };
                s.Message = Frames.Make(Frames.Start, w =>
                {
                    w.Write(stepCode);
                    // What steps before it changed in the environment: they all shared one process once.
                    w.Write(changedVariables.Count);
                    foreach (var v in changedVariables) { w.Write(v); Frames.WriteText(w, Environment.GetEnvironmentVariable(v)); }
                    w.Write(packed.Count);
                    foreach (var p in packed) { w.Write(p.Key); w.Write(p.Value.Length); w.Write(p.Value); }
                });
                s.State = State.Queued;
                Staff();
            }
        }

        // A step that was held has failed for good: the ones after it may start.
        public void Settle(string name) { lock (sync) { if (byName[name].State == State.Held) byName[name].State = State.Done; Schedule(); } }

        // Runs a step that has ended once more, after this many seconds; $alone: next to nothing else.
        public void Again(string name, double seconds, bool alone)
        {
            lock (sync)
            {
                var s = byName[name];
                s.State = State.Waiting; s.Alone |= alone; s.GateLocks = NewLocks(); s.KillAt = s.GiveUpAt = -1;
                s.NotBefore = Native.Now() + seconds;
                saidDone = false;
                Schedule();
            }
        }

        // "Stop the run": ends what runs, and starts nothing more. A step waiting at its gate has done nothing yet: it gets
        // a moment to leave by itself.
        public void Stop()
        {
            lock (sync)
            {
                stopping = true;
                foreach (var s in steps)
                {
                    if (s.State == State.Asked || s.State == State.Queued) s.State = State.Waiting;
                    else if (s.State == State.Running) { s.Run.Stopped = true; Kill(s); }
                    else if (s.State == State.AtGate) { s.Run.Stopped = true; s.KillAt = Native.Now() + 2; Answer(s, false); }
                }
                Schedule();
            }
        }

        // At the end. What still runs then (Ctrl+C) is stopped; workers without a step see the pipe close and leave.
        public void Dispose()
        {
            lock (sync)
            {
                if (closed) return;
                closed = true;
                if (timer != null) timer.Dispose();
                foreach (var w in workers) { if (w.Step != null && w.Job != IntPtr.Zero) Native.TerminateJobObject(w.Job, 1); Close(w); }
                Monitor.PulseAll(sync);
            }
        }

        // ----- Which step is next -----

        static bool Active(Step s) { return s.State == State.Asked || s.State == State.Queued || s.State == State.Running; }
        bool AllDone(string[] names) { return names.All(n => !byName.ContainsKey(n) || byName[n].State == State.Done); }

        // Whether the step could go on now next to those active: all of its locks at once or none. One waiting at its gate takes up no
        // slot, but keeps the locks it started with ($atGates: unless nothing else can go on, see Schedule).
        bool Fits(Step s, bool atGates)
        {
            foreach (var other in steps)
            {
                bool active = Active(other);
                if (other == s || !active && !(atGates && other.State == State.AtGate)) continue;
                if (active && (s.Alone || other.Alone)) return false;
                foreach (var mine in s.Locks.Concat(s.GateLocks))
                    foreach (var theirs in active ? other.Locks.Concat(other.GateLocks) : other.Locks)
                        if ((mine.Value || theirs.Value) && string.Equals(mine.Key, theirs.Key, StringComparison.OrdinalIgnoreCase)) return false;
            }
            return true;
        }

        // Whenever something ended: lets every step go on that can, the longest row of steps first.
        void Schedule()
        {
            if (closed || broken) return;
            if (!stopping)
            {
                double now = Native.Now();
                var ready = steps.OrderByDescending(s => s.Path).ThenBy(s => s.Index)
                    .Where(s => s.State == State.Waiting && now >= s.NotBefore && AllDone(s.WaitsFor) || s.State == State.AtGate && AllDone(s.Gate)).ToList();
                // One that comes back from its gate waits for a free slot: those that have one don't wait for anything.
                foreach (var s in ready) if (steps.Count(Active) < slots && Fits(s, true)) Go(s);
                // Only steps at their gates hold what the others need: they aren't doing anything, so one of the others goes.
                if (!steps.Any(Active)) { var next = ready.FirstOrDefault(s => Fits(s, false)); if (next != null) Go(next); }
                // Steps that wait for each other (a mistake in a plan): the first one goes, so that a run always ends.
                if (!steps.Any(s => Active(s) || s.State == State.Held || s.State == State.Waiting && now < s.NotBefore))
                {
                    var stuck = steps.FirstOrDefault(s => s.State == State.AtGate) ?? steps.FirstOrDefault(s => s.State == State.Waiting);
                    if (stuck != null) Go(stuck);
                }
            }
            Staff();
            if (!saidDone && steps.All(s => s.State == State.Done || stopping && s.State == State.Waiting)) { saidDone = true; Say(new StepEvent { Kind = "done" }); }
        }

        void Go(Step s)
        {
            if (s.State == State.AtGate) { s.State = State.Running; Answer(s, true); }
            else { s.State = State.Asked; Say(new StepEvent { Kind = "start", Name = s.Name }); }
        }

        void Answer(Step s, bool yes)
        {
            s.Run.Paused += Native.Now() - s.Run.PausedSince; s.Run.PausedSince = -1;
            Send(s.Worker, Frames.Make(Frames.Gate, w => w.Write(yes)));
        }

        // Gives the queued steps to idle workers, starts workers that are missing and lets those go that nothing needs any more.
        void Staff()
        {
            if (closed || broken) return;
            foreach (var s in steps.Where(s => s.State == State.Queued))
            {
                var w = workers.FirstOrDefault(x => x.Idle);
                if (w == null) break;
                w.Idle = false; w.Step = s; s.Worker = w; s.State = State.Running; s.Run.Started = Native.Now();
                Send(w, s.Message); s.Message = null;
            }
            int left = stopping ? 0 : steps.Count(s => s.State == State.Waiting || s.State == State.Asked || s.State == State.Queued);
            int wanted = Math.Min(slots - steps.Count(s => s.State == State.Running), left);
            var free = workers.Where(w => w.Step == null).ToList();
            foreach (var w in free.Where(w => w.Connected).Take(Math.Max(0, free.Count - wanted))) { workers.Remove(w); Close(w); }
            if (failures >= StartTries)
            {
                if (wanted == 0 || workers.Any(w => w.Step == null || w.Step.State == State.Running)) return;
                // Only steps at their gates are left, if any: they have changed nothing yet, and begin again in update.ps1's process.
                foreach (var w in workers) { Native.TerminateJobObject(w.Job, 1); w.Step.State = State.Waiting; w.Step = null; }
                workers.Clear();
                broken = true; Say(new StepEvent { Kind = "broken", Text = why });
                return;
            }
            for (int n = free.Count; n < wanted; n++)
            {
                var w = new Worker();
                workers.Add(w); WorkersStarted++;
                Task.Run(() => Serve(w));
            }
        }

        // Four times a second: the time limits.
        void Tick(object nothing)
        {
            lock (sync)
            {
                if (closed) return;
                double now = Native.Now(), gap = ticked > 0 ? now - ticked : 0;
                ticked = now;
                bool over = false;
                foreach (var s in steps)
                {
                    // This program itself stood still: a PC that sleeps with its clock going on (Modern Standby). That is no working time.
                    if (gap > StillSeconds && s.State == State.Running) s.Run.Paused += gap;
                    if (s.State == State.Waiting && s.NotBefore > 0 && now >= s.NotBefore) { s.NotBefore = 0; over = true; }
                    if (s.State != State.Running && s.State != State.AtGate) continue;
                    if (s.GiveUpAt >= 0) { if (now >= s.GiveUpAt) { workers.Remove(s.Worker); Finish(s, s.Worker); over = true; } }   // stuck inside Windows: left behind
                    else if (s.KillAt >= 0) { if (now >= s.KillAt) Kill(s); }
                    else if (s.State == State.Running && s.Run.Worked(now) >= s.Run.Minutes * 60) { s.Run.TimedOut = true; Kill(s); }
                }
                // One that doesn't get ready for another step: it goes, and a new one comes.
                foreach (var w in workers.Where(w => w.Connected && !w.Idle && w.Step == null && now >= w.ReadyBy).ToList()) { workers.Remove(w); Close(w); over = true; }
                if (over) Schedule();
            }
        }

        // Ends the step's worker and all it started. (Serve sees the pipe close, and has the last of its output by then.)
        void Kill(Step s)
        {
            Native.TerminateJobObject(s.Worker.Job, 1);
            s.GiveUpAt = Native.Now() + 15;
        }

        void Finish(Step s, Worker w)
        {
            if (s.State != State.Running && s.State != State.AtGate) return;
            s.Run.End(Native.Now());
            s.Run.Held = s.Run.Error != null && !s.Run.TimedOut && !s.Run.Stopped && !stopping && steps.Any(t => t.State != State.Done && t != s && t.WaitsFor.Concat(t.Gate).Contains(s.Name, StringComparer.OrdinalIgnoreCase));
            s.State = s.Run.Held ? State.Held : State.Done; s.Worker = null; w.Step = null; w.ReadyBy = Native.Now() + StartSeconds;
            Say(new StepEvent { Kind = "end", Name = s.Name, Run = s.Run });
        }

        // ----- The workers -----

        // One worker from its start to its end.
        async Task Serve(Worker w)
        {
            string problem = null;
            try { await Launch(w).ConfigureAwait(false); }
            catch (Exception e) { problem = e.Message; }
            if (problem != null)
            {
                if (w.Job != IntPtr.Zero) Native.TerminateJobObject(w.Job, 1);
                await Gone(w).ConfigureAwait(false);
                lock (sync) { workers.Remove(w); failures++; why = problem; Staff(); }
                return;
            }
            lock (sync)
            {
                failures = 0;
                if (!closed && workers.Contains(w)) { w.Connected = w.Idle = true; Staff(); } else Close(w);   // (the run ended meanwhile)
            }
            try
            {
                for (byte[] frame; (frame = await Frames.Next(w.Pipe).ConfigureAwait(false)) != null; ) await Handle(w, frame).ConfigureAwait(false);
            }
            catch (IOException) { }
            catch (ObjectDisposedException) { }
            catch (OperationCanceledException) { }
            catch (Exception) { lock (sync) if (w.Step != null) Native.TerminateJobObject(w.Job, 1); }   // nobody hears its step any more: it fails, and nothing of it goes on beside the others
            uint exit = await Gone(w).ConfigureAwait(false);
            lock (sync)
            {
                bool there = workers.Remove(w);
                var s = w.Step;
                if (s != null)
                {
                    if (!s.Run.TimedOut && !s.Run.Stopped) s.Run.Error = "its PowerShell ended unexpectedly, exit code " + unchecked((int)exit);
                    Finish(s, w);
                }
                if (there) Schedule();
            }
        }

        // Lets go of a worker that ends, and gives its exit code.
        async Task<uint> Gone(Worker w)
        {
            uint exit = 0;
            Close(w);
            if (w.Exited != null)
            {
                await Task.WhenAny(w.Exited, Task.Delay(5000)).ConfigureAwait(false);
                if (!w.Exited.IsCompleted) return exit;   // stuck inside Windows: its handles stay
                Native.GetExitCodeProcess(w.Process, out exit);
                Native.CloseHandle(w.Process);
            }
            lock (sync) { if (w.Job != IntPtr.Zero) Native.CloseHandle(w.Job); w.Job = IntPtr.Zero; }
            return exit;
        }

        async Task Launch(Worker w)
        {
            var admin = new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid, null);
            var me = WindowsIdentity.GetCurrent();
            var who = new PipeSecurity();
            who.AddAccessRule(new PipeAccessRule(new SecurityIdentifier(WellKnownSidType.NetworkSid, null), PipeAccessRights.FullControl, AccessControlType.Deny));
            who.AddAccessRule(new PipeAccessRule(new SecurityIdentifier(WellKnownSidType.LocalSystemSid, null), PipeAccessRights.FullControl, AccessControlType.Allow));
            // As administrator: no program without those rights gets in, not even one of the same user. The worker looks at the owner.
            if (new WindowsPrincipal(me).IsInRole(WindowsBuiltInRole.Administrator)) { who.AddAccessRule(new PipeAccessRule(admin, PipeAccessRights.FullControl, AccessControlType.Allow)); who.SetOwner(admin); }
            else who.AddAccessRule(new PipeAccessRule(me.User, PipeAccessRights.FullControl, AccessControlType.Allow));
            string name = "UpdateWindows-" + Guid.NewGuid().ToString("N");
            w.Pipe = new NamedPipeServerStream(name, PipeDirection.InOut, 1, PipeTransmissionMode.Byte, PipeOptions.Asynchronous, 1 << 16, 1 << 16, who, HandleInheritability.None);
            Native.StartInJob(powershell, "\"" + powershell + "\" -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File \"" + host + "\" -Pipe " + name, Gentle, out w.Job, out w.Process, out w.Id);
            w.Exited = Native.WaitFor(w.Process);

            var late = Task.Delay(TimeSpan.FromSeconds(StartSeconds));
            await InTime(w, w.Pipe.WaitForConnectionAsync(), late).ConfigureAwait(false);
            uint client;
            if (!Native.GetNamedPipeClientProcessId(w.Pipe.SafePipeHandle, out client) || client != w.Id) throw new IOException("another program answered in its place");
            var hello = BitConverter.GetBytes(code.Length).Concat(code).Concat(Frames.Make(Frames.Setup, x => { x.Write(helpers); x.Write(script); })).ToArray();
            await InTime(w, w.Pipe.WriteAsync(hello, 0, hello.Length), late).ConfigureAwait(false);
            var ready = Frames.Next(w.Pipe);
            await InTime(w, ready, late).ConfigureAwait(false);
            if (ready.Result == null || ready.Result[0] != Frames.Ready) throw new IOException("PowerShell for the steps ended while it started");
        }
        async Task InTime(Worker w, Task work, Task late)
        {
            var one = await Task.WhenAny(work, w.Exited, late).ConfigureAwait(false);
            if (one == late) throw new TimeoutException("PowerShell for the steps didn't start in " + StartSeconds + " seconds");
            if (one == w.Exited) { uint exit; Native.GetExitCodeProcess(w.Process, out exit); throw new IOException("PowerShell for the steps ended while it started, exit code " + unchecked((int)exit)); }
            await work.ConfigureAwait(false);
        }

        async Task Handle(Worker w, byte[] frame)
        {
            var r = Frames.Read(frame);
            Step s;
            lock (sync) s = w.Step;
            switch (frame[0])
            {
                case Frames.Lines:
                    var lines = new string[r.ReadInt32()];
                    for (int i = 0; i < lines.Length; i++) lines[i] = r.ReadString();
                    if (s == null) return;
                    var shown = s.Run.Take(lines);
                    if (!s.Run.Echo || shown.Count == 0) return;
                    // Not more than can be shown: the step waits then.
                    while (Volatile.Read(ref echoing) > 5000 && !Volatile.Read(ref closed)) await Task.Delay(20).ConfigureAwait(false);
                    lock (sync) Say(new StepEvent { Kind = "lines", Name = s.Name, Lines = shown.ToArray() });
                    return;
                case Frames.Gate:
                    lock (sync)
                    {
                        for (int n = r.ReadInt32(); n > 0; n--)
                        {
                            var parts = r.ReadString().Split(':');
                            bool alone = parts.Length < 2 || !parts[1].Trim().Equals("shared", StringComparison.OrdinalIgnoreCase), had;
                            s.GateLocks[parts[0].Trim()] = alone || s.GateLocks.TryGetValue(parts[0].Trim(), out had) && had;
                        }
                        s.State = State.AtGate; s.Run.PausedSince = Native.Now();
                        if (stopping) Answer(s, false); else Schedule();
                    }
                    return;
                case Frames.End:
                    lock (sync)
                    {
                        if (s == null) return;
                        s.Run.Error = Frames.ReadText(r);
                        for (int n = r.ReadInt32(); n > 0; n--)
                        {
                            string name = r.ReadString(), old = Frames.ReadText(r), value = Frames.ReadText(r);
                            try { TakeOver(name, old, value); } catch (ArgumentException) { }   // longer than Windows allows: it stays as it was
                        }
                        Finish(s, w);
                        Schedule();
                    }
                    return;
                case Frames.Ready:
                    lock (sync)
                    {
                        if (closed || !workers.Contains(w)) return;
                        // A program is still there (an app its installer started): stopping a later step here would end it too.
                        if (Native.Others(w.Job, w.Id)) { workers.Remove(w); Close(w); } else w.Idle = true;
                        Schedule();
                    }
                    return;
            }
        }

        // An environment variable that a step changed, here too: for the steps after it, and for whether they can run. Two steps at
        // the same time may both have added a folder to PATH.
        void TakeOver(string name, string old, string value)
        {
            var now = Environment.GetEnvironmentVariable(name);
            if (now != old && now != null && value != null && (name.Equals("PATH", StringComparison.OrdinalIgnoreCase) || name.Equals("PSModulePath", StringComparison.OrdinalIgnoreCase)))
            {
                var had = (now + ";" + old).Split(';');
                value = string.Join(";", new[] { now.TrimEnd(';') }.Concat(value.Split(';').Where(p => p != "" && !had.Contains(p, StringComparer.OrdinalIgnoreCase))));
            }
            Environment.SetEnvironmentVariable(name, value);
            changedVariables.Add(name);
        }

        async void Send(Worker w, byte[] data)
        {
            await w.Sending.WaitAsync().ConfigureAwait(false);
            try { await w.Pipe.WriteAsync(data, 0, data.Length).ConfigureAwait(false); }
            catch (Exception) { }   // it has ended: Serve sees that too
            finally { w.Sending.Release(); }
        }

        static void Close(Worker w) { w.Idle = false; if (w.Pipe != null) w.Pipe.Dispose(); }
    }

    // In a worker's process: runs one step after another, each in a new runspace.
    public sealed class StepWorker
    {
        class Prepared { public Runspace Runspace; public bool Helpers; }

        readonly Stream pipe;
        readonly object sending = new object(), adding = new object();
        List<string> lines = new List<string>();
        int size;
        volatile bool gone, busy;
        string helpers, script;
        Prepared next;
        Encoding letters;
        readonly AutoResetEvent answered = new AutoResetEvent(false);
        bool answer;

        StepWorker(Stream pipe) { this.pipe = pipe; }

        // From lib\StepHost.ps1; comes back never.
        public static void Run(Stream pipe) { new StepWorker(pipe).Work(); }

        void Work()
        {
            Native.EmptyInput();
            letters = Console.OutputEncoding;
            // What the first step that asked for it did for all later ones, in the one process there was. (0: Windows decides.)
            if (ServicePointManager.SecurityProtocol != 0) ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
            try
            {
                for (byte[] frame; (frame = Frames.Next(pipe).GetAwaiter().GetResult()) != null; )
                {
                    var r = Frames.Read(frame);
                    if (frame[0] == Frames.Setup) { helpers = r.ReadString(); script = r.ReadString(); Task.Run(() => GetReady()); }
                    else if (frame[0] == Frames.Start) { busy = true; Task.Run(() => RunStep(r)); }
                    else if (frame[0] == Frames.Gate) { answer = r.ReadBoolean(); answered.Set(); }
                }
            }
            catch (IOException) { }
            gone = true;
            // The run is gone. A program that the step has started (an installer) isn't cut off from this PowerShell: it may
            // finish. The step itself doesn't go on after that: this thread comes before the step's as the program ends.
            Thread.CurrentThread.Priority = ThreadPriority.Highest;
            if (busy) Native.WaitForLastChild(TimeSpan.FromMinutes(30));
            Native.End();
        }

        // The runspace of the next step, with the helpers in it: made while nobody waits for it.
        void GetReady()
        {
            next = new Prepared();
            try
            {
                next.Runspace = Open();
                using (var ps = PowerShell.Create())
                {
                    ps.Runspace = next.Runspace;
                    ps.AddScript("param($Path) . $Path").AddArgument(helpers).Invoke();
                    next.Helpers = !ps.HadErrors;
                }
            }
            catch (RuntimeException) { }   // the step says it, as it loads them itself then
            Send(Frames.Make(Frames.Ready, null));
        }
        static Runspace Open()
        {
            var state = InitialSessionState.CreateDefault();
            state.ExecutionPolicy = Microsoft.PowerShell.ExecutionPolicy.Bypass;
            var runspace = RunspaceFactory.CreateRunspace(state);
            runspace.ApartmentState = ApartmentState.STA;
            runspace.Open();
            return runspace;
        }

        void RunStep(BinaryReader r)
        {
            string error = null;
            Runspace runspace = null; PowerShell ps = null;
            IDictionary before = null;
            Timer flush = new Timer(x => Flush(), null, 100, 100);
            try
            {
                var code = r.ReadString();
                for (int n = r.ReadInt32(); n > 0; n--) { var name = r.ReadString(); Environment.SetEnvironmentVariable(name, Frames.ReadText(r)); }
                before = Environment.GetEnvironmentVariables();
                bool loaded = next.Helpers;
                runspace = next.Runspace ?? Open();
                for (int n = r.ReadInt32(); n > 0; n--) { var name = r.ReadString(); runspace.SessionStateProxy.SetVariable(name, Frames.Unpack(r.ReadBytes(r.ReadInt32()))); }
                runspace.SessionStateProxy.SetVariable("StepWorker", this);
                ps = PowerShell.Create();
                ps.Runspace = runspace;
                ps.AddScript(script).AddArgument(code).AddArgument(loaded ? null : helpers);
                var none = new PSDataCollection<PSObject>(); none.Complete();
                var output = new PSDataCollection<PSObject>();
                output.DataAdded += (o, e) => { foreach (var line in output.ReadAll()) Add(line == null ? "" : line.ToString()); };
                ps.EndInvoke(ps.BeginInvoke(none, output));
                var last = runspace.SessionStateProxy.GetVariable("LASTEXITCODE");
                if (LanguagePrimitives.IsTrue(last) && !LanguagePrimitives.Equals(last, 0)) error = "exit code " + last;
            }
            catch (Exception e)
            {
                while (e is MethodInvocationException && e.InnerException != null) e = e.InnerException;
                error = e.Message;
            }
            flush.Dispose();
            Flush();
            Send(Frames.Make(Frames.End, w =>
            {
                Frames.WriteText(w, error);
                var after = Environment.GetEnvironmentVariables();
                var changed = before == null ? new List<string>() : before.Keys.Cast<string>().Union(after.Keys.Cast<string>()).Where(k => (string)before[k] != (string)after[k]).ToList();
                w.Write(changed.Count);
                foreach (var k in changed) { w.Write(k); Frames.WriteText(w, (string)before[k]); Frames.WriteText(w, (string)after[k]); }
            }));
            busy = false;
            // One that can't be put away (stuck inside Windows) isn't kept: this process ends, and what it started lives on.
            if (!Task.Run(() => { if (ps != null) ps.Dispose(); if (runspace != null) runspace.Dispose(); }).Wait(15000)) Native.End();
            try { if (Console.OutputEncoding.CodePage != letters.CodePage) Console.OutputEncoding = letters; } catch (IOException) { }
            ps = null; runspace = null; next = null; before = null;
            GC.Collect();   // what a step used can be a lot, and .NET would keep it until much later
            GetReady();
        }

        // A line of the step's output. When the run can't keep up, the step waits here.
        void Add(string line)
        {
            bool full;
            lock (adding) { lines.Add(line); size += line.Length + 8; full = size > 1 << 18; }
            if (full) Flush();
        }
        void Flush()
        {
            lock (sending)
            {
                List<string> now;
                lock (adding) { if (lines.Count == 0) return; now = lines; lines = new List<string>(); size = 0; }
                Send(Frames.Make(Frames.Lines, w => { w.Write(now.Count); foreach (var l in now) w.Write(l); }));
            }
        }
        void Send(byte[] data)
        {
            lock (sending)
            {
                if (gone) return;
                try { pipe.Write(data, 0, data.Length); pipe.Flush(); }
                catch (IOException) { gone = true; }
                catch (ObjectDisposedException) { gone = true; }
            }
        }

        // Wait-StepGate in lib\StepHelpers.ps1: until the step may change things. $locks: 'msi', 'network:shared'. False: the
        // run is being stopped.
        public bool WaitAtGate(string[] locks)
        {
            Flush();
            locks = (locks ?? new string[0]).Where(l => !string.IsNullOrWhiteSpace(l)).ToArray();
            Send(Frames.Make(Frames.Gate, w => { w.Write(locks.Length); foreach (var l in locks) w.Write(l); }));
            while (!answered.WaitOne(1000)) if (gone) return false;
            return answer;
        }
    }

    static class Native
    {
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct StartupInfo { public int Size; public string Reserved, Desktop, Title; public int X, Y, Width, Height, Columns, Rows, Fill, Flags; public short Show, Reserved2; public IntPtr Reserved3, Input, Output, Error; }
        [StructLayout(LayoutKind.Sequential)]
        struct ProcessInfo { public IntPtr Process, Thread; public int ProcessId, ThreadId; }
        [StructLayout(LayoutKind.Sequential)]
        struct BasicLimits { public long ProcessTime, JobTime; public uint Flags; public UIntPtr Smallest, Largest; public uint Processes; public UIntPtr Affinity; public uint Priority, Scheduling; }
        [StructLayout(LayoutKind.Sequential)]
        struct Limits { public BasicLimits Basic; public ulong Reads, Writes, Others, ReadBytes, WriteBytes, OtherBytes; public UIntPtr ProcessMemory, JobMemory, PeakProcess, PeakJob; }
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct ProcessEntry { public int Size, Usage, Id; public IntPtr Heap; public int Module, Threads, Parent, Priority, Flags; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string File; }

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern bool CreateProcess(string file, StringBuilder command, IntPtr security, IntPtr threadSecurity, bool inherit, uint flags, IntPtr environment, string folder, ref StartupInfo startup, out ProcessInfo process);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr CreateJobObject(IntPtr security, string name);
        [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetInformationJobObject(IntPtr job, int what, ref Limits limits, int size);
        [DllImport("kernel32.dll", SetLastError = true)] static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);
        [DllImport("kernel32.dll", SetLastError = true)] static extern bool QueryInformationJobObject(IntPtr job, int what, IntPtr data, int size, IntPtr used);
        [DllImport("kernel32.dll", SetLastError = true)] public static extern bool TerminateJobObject(IntPtr job, uint exit);
        [DllImport("kernel32.dll")] static extern uint ResumeThread(IntPtr thread);
        [DllImport("kernel32.dll")] static extern bool TerminateProcess(IntPtr process, uint exit);
        [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
        [DllImport("kernel32.dll")] public static extern bool GetExitCodeProcess(IntPtr process, out uint exit);
        [DllImport("kernel32.dll")] public static extern bool CloseHandle(IntPtr handle);
        [DllImport("kernel32.dll", SetLastError = true)] public static extern bool GetNamedPipeClientProcessId(SafePipeHandle pipe, out uint id);
        [DllImport("kernel32.dll")] static extern bool QueryUnbiasedInterruptTime(out ulong time);
        [DllImport("kernel32.dll")] static extern bool SetStdHandle(int which, IntPtr handle);
        [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr CreateToolhelp32Snapshot(uint what, int id);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool Process32First(IntPtr snapshot, ref ProcessEntry entry);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool Process32Next(IntPtr snapshot, ref ProcessEntry entry);

        // Seconds that neither sleep nor a change of the clock moves.
        public static double Now() { ulong t; QueryUnbiasedInterruptTime(out t); return t / 1e7; }

        // Starts a program without a window (but with a console of its own, for the programs it starts) in a new job. It gets none of
        // this process' handles. $gentle: with less right to the processor, as what it starts. Programs that ask to leave the job may: they would fail otherwise.
        public static void StartInJob(string file, string command, bool gentle, out IntPtr job, out IntPtr process, out int id)
        {
            const uint suspended = 4, noWindow = 0x08000000, breakawayOk = 0x800, belowNormal = 0x4000;
            process = IntPtr.Zero; id = 0;
            job = CreateJobObject(IntPtr.Zero, null);
            if (job == IntPtr.Zero) throw new Win32Exception();
            var limits = new Limits(); limits.Basic.Flags = breakawayOk;
            if (!SetInformationJobObject(job, 9, ref limits, Marshal.SizeOf(limits))) throw new Win32Exception();
            var startup = new StartupInfo(); startup.Size = Marshal.SizeOf(startup);
            ProcessInfo info;
            if (!CreateProcess(file, new StringBuilder(command), IntPtr.Zero, IntPtr.Zero, false, suspended | noWindow | (gentle ? belowNormal : 0), IntPtr.Zero, null, ref startup, out info)) throw new Win32Exception();
            process = info.Process; id = info.ProcessId;
            try
            {
                if (!AssignProcessToJobObject(job, process)) { var why = new Win32Exception(); TerminateProcess(process, 1); throw why; }
                ResumeThread(info.Thread);
            }
            finally { CloseHandle(info.Thread); }
        }

        // Done when the process has ended.
        public static Task WaitFor(IntPtr process)
        {
            var done = new TaskCompletionSource<bool>();
            var handle = new ManualResetEvent(false);
            handle.SafeWaitHandle.Dispose();
            handle.SafeWaitHandle = new SafeWaitHandle(process, false);
            ThreadPool.RegisterWaitForSingleObject(handle, (o, late) => done.TrySetResult(true), null, -1, true);
            return done.Task;
        }

        static List<ProcessEntry> Processes()
        {
            var all = new List<ProcessEntry>();
            var snapshot = CreateToolhelp32Snapshot(2, 0);
            if (snapshot == new IntPtr(-1)) return all;
            var e = new ProcessEntry(); e.Size = Marshal.SizeOf(e);
            for (bool more = Process32First(snapshot, ref e); more; more = Process32Next(snapshot, ref e)) all.Add(e);
            CloseHandle(snapshot);
            return all;
        }
        static bool IsConsole(string file) { return file.Equals("conhost.exe", StringComparison.OrdinalIgnoreCase) || file.Equals("OpenConsole.exe", StringComparison.OrdinalIgnoreCase); }

        // Whether anything but this process (and its console) is in the job.
        public static bool Others(IntPtr job, int id)
        {
            const int room = 1000;
            int size = 8 + room * IntPtr.Size;
            var data = Marshal.AllocHGlobal(size);
            try
            {
                if (!QueryInformationJobObject(job, 3, data, size, IntPtr.Zero)) return true;
                var there = new HashSet<int>();
                for (int i = Marshal.ReadInt32(data, 4) - 1; i >= 0; i--) there.Add((int)Marshal.ReadIntPtr(data, 8 + i * IntPtr.Size));
                there.Remove(id);
                return there.Count > 0 && Processes().Any(p => there.Contains(p.Id) && !IsConsole(p.File));
            }
            finally { Marshal.FreeHGlobal(data); }
        }

        // Until the program that this process waits for has ended: the last one it started. (Not the others: the apps that a
        // step started stay open, and the step would go on meanwhile.)
        public static void WaitForLastChild(TimeSpan most)
        {
            using (var own = System.Diagnostics.Process.GetCurrentProcess())
            {
                System.Diagnostics.Process last = null;
                var started = own.StartTime;   // (an older one has a parent that is long gone, and had this id)
                foreach (var child in Processes().Where(p => p.Parent == own.Id && !IsConsole(p.File)))
                {
                    try { var p = System.Diagnostics.Process.GetProcessById(child.Id); if (p.StartTime >= started) { last = p; started = p.StartTime; } }
                    catch (ArgumentException) { }            // ended already
                    catch (InvalidOperationException) { }
                    catch (Win32Exception) { }
                }
                try { if (last != null) last.WaitForExit((int)most.TotalMilliseconds); } catch (Win32Exception) { }
            }
        }

        // An input that is at its end, for the programs steps start: nobody can answer a question there. (Not NUL: some
        // programs take that for a terminal.)
        static AnonymousPipeServerStream input;   // (kept: it would close both ends)
        public static void EmptyInput()
        {
            input = new AnonymousPipeServerStream(PipeDirection.Out, HandleInheritability.Inheritable);
            SetStdHandle(-10, input.ClientSafePipeHandle.DangerousGetHandle());
            input.SafePipeHandle.Dispose();
        }

        public static void End() { TerminateProcess(GetCurrentProcess(), 0); }
    }
}
