// "Update Windows.exe" -Tray: the icon by the clock. It runs for days, so it's small: WPF is loaded at the first click.

using System;

namespace UpdateWindowsApp
{
    public static class Tray
    {
        // Runs until it's closed. lockName: one icon at a time.
        public static int Run(string lockName) { throw new NotImplementedException(); }
    }
}
