// What every part of "Update Windows.exe" needs: where its files are, starting things, and writing errors down.
// (C# 5, like all of launcher\: the compiler that comes with Windows builds it.)

using System;
using System.Diagnostics;
using System.IO;
using System.Security.Principal;
using System.Text;
using Microsoft.Win32;

namespace UpdateWindowsApp
{
    public static class App
    {
        public const string Name = "Update Windows";

        // The program's folder, and the one with the logs (as Get-DataFolder in lib\helpers\App.ps1 says). Kept from the
        // start: an update moves the running program's file.
        public static string Root { get; private set; }
        public static string LogRoot { get; private set; }

        static App()
        {
            string root = AppDomain.CurrentDomain.BaseDirectory.TrimEnd('\\');
            Use(root, Path.Combine(File.Exists(Path.Combine(root, "installed.txt"))
                ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Update Windows") : root, "update-logs"));
        }

        // Other folders, for the tests.
        public static void Use(string root, string logRoot) { Root = root; LogRoot = logRoot; }

        // The version in the VERSION file now, or "".
        public static string Version()
        {
            try { using (var r = new StreamReader(Path.Combine(Root, "VERSION"))) return (r.ReadLine() ?? "").Trim(); }
            catch (IOException) { return ""; }
            catch (UnauthorizedAccessException) { return ""; }
        }

        // Another answer for the tests.
        public static Func<bool> Admin = delegate
        {
            using (WindowsIdentity me = WindowsIdentity.GetCurrent()) return new WindowsPrincipal(me).IsInRole(WindowsBuiltInRole.Administrator);
        };
        public static bool IsAdmin() { return Admin(); }

        const string Personalize = @"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize";
        // Whether apps are dark, and whether the taskbar is: two settings.
        public static bool Dark() { return 0.Equals(Registry.GetValue(Personalize, "AppsUseLightTheme", null)); }
        public static bool TaskbarDark() { return !1.Equals(Registry.GetValue(Personalize, "SystemUsesLightTheme", null)); }

        // Starts this program with these options (update.ps1's); each without spaces or quotes.
        public static Action<string[]> Start = delegate(string[] options)
        {
            using (Process.Start(new ProcessStartInfo(Path.Combine(Root, Name + ".exe"), string.Join(" ", options)) { WorkingDirectory = Root, UseShellExecute = false })) { }
        };

        // The full path of one of Windows' own programs. (Given a name alone, Windows looks first where any program of yours can
        // write what to start instead, and this window may be administrator.)
        public static string Program(string file)
        {
            // (Not Path.IsPathRooted: that takes "\\x" and "C:x" too.)
            if (System.Text.RegularExpressions.Regex.IsMatch(file, @"\A([A-Za-z]:\\|\\\\)")) return file;
            if (file.IndexOfAny(new[] { '\\', '/', ':' }) < 0)
                foreach (string folder in new[] { Environment.SystemDirectory, Environment.GetFolderPath(Environment.SpecialFolder.Windows) })
                    foreach (string end in new[] { "", ".exe" })
                        if (File.Exists(Path.Combine(folder, file + end))) return Path.Combine(folder, file + end);
            throw new FileNotFoundException("Windows has no program " + file + ".");
        }

        // Opens a page, a folder or a shortcut as you, also when this program is administrator.
        public static Action<string> Open = delegate(string path)
        {
            // (Its full path: a name alone is looked up where any program can write.)
            if (IsAdmin()) using (Process.Start(new ProcessStartInfo(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "explorer.exe"), "\"" + path + "\"") { UseShellExecute = false })) { }
            else using (Process.Start(new ProcessStartInfo(path) { UseShellExecute = true })) { }
        };

        // An error nobody sees otherwise, in the same file as the windows' (Write-WindowError in lib\Session.ps1).
        public static void WriteError(string where, Exception e)
        {
            try
            {
                Directory.CreateDirectory(LogRoot);
                File.AppendAllText(Path.Combine(LogRoot, "window-errors.log"), DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss", System.Globalization.CultureInfo.InvariantCulture) + " " + where + ": " + e + "\r\n\r\n", Encoding.UTF8);
            }
            catch (Exception) { }
        }
    }
}
