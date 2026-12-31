// The icon by the clock: a shape of its own for each status, drawn at its real size.

using System;
using System.Drawing;

namespace UpdateWindowsApp
{
    public static class StatusIcon
    {
        // color: Words.Color. dark: for a dark taskbar.
        public static Bitmap Draw(string color, int size, bool dark) { throw new NotImplementedException(); }
        // An icon that frees its handle when it's disposed.
        public static Icon Make(string color, int size, bool dark) { throw new NotImplementedException(); }
    }
}
