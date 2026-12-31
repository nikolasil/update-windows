// The panel that a click on the icon by the clock opens: how the PC is, and what you do most.

using System;

namespace UpdateWindowsApp
{
    public class Panel
    {
        // Pressed: the keys that Tray.Do knows ("tools" stays in here).
        public Panel(bool? dark, Action<string> pressed) { throw new NotImplementedException(); }

        public bool IsOpen { get { return false; } }
        public DateTime HiddenAt { get; private set; }   // UTC; when a click elsewhere closed it

        public void Fill(Status s) { throw new NotImplementedException(); }
        // By the clock, on the screen where the pointer is.
        public void Show() { throw new NotImplementedException(); }
        public void Hide() { throw new NotImplementedException(); }
        // After Fill, while it's open: the theme and the height may have changed.
        public void Refresh() { throw new NotImplementedException(); }
        public void Close() { throw new NotImplementedException(); }
    }

    // A question in the windows' look (Show-Message in lib\Ui.ps1): the first paragraph is its heading.
    public static class Question
    {
        // True: yes. A warning: Enter and Esc say no.
        public static bool Ask(string text, string yes) { throw new NotImplementedException(); }
    }
}
