// The icon by the clock: a shape of its own for each status, drawn at its real size.

using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;

namespace UpdateWindowsApp
{
    public static class StatusIcon
    {
        // color: Words.Color. dark: for a dark taskbar. Each status has a shape of its own, so it doesn't take colours
        // to tell them apart. Not made smaller from a big one: that is blurry.
        public static Bitmap Draw(string color, int size, bool dark)
        {
            Color fill = Of(color == "green" ? "Good" : color == "yellow" ? "Warning" : color == "red" ? "Bad" : color == "blue" ? "Accent" : "Text2", dark), on = Of("OnAccent", dark);
            double k = size / 16.0;
            var bmp = new Bitmap(size, size);
            using (Graphics g = Graphics.FromImage(bmp))
            using (var brush = new SolidBrush(fill))
            using (var markBrush = new SolidBrush(on))
            using (var mark = new Pen(on, (float)(1.9 * k)))
            using (var line = new Pen(fill, (float)(2 * k)))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias; g.PixelOffsetMode = PixelOffsetMode.Half;
                foreach (Pen p in new[] { mark, line }) { p.StartCap = p.EndCap = LineCap.Round; p.LineJoin = LineJoin.Round; }
                double whole = 2 * (size / 16), middle = (size - whole) / 2;   // whole pixels, so the marks are sharp
                switch (color)
                {
                    case "green":
                        g.FillEllipse(brush, (float)(0.5 * k), (float)(0.5 * k), (float)(15 * k), (float)(15 * k));
                        g.DrawLines(mark, At(k, 4.6, 8.3, 7.1, 10.8, 11.5, 5.6));
                        break;
                    case "yellow":
                        // The pen rounds the corners. The lower edge is on a whole pixel, so it's sharp.
                        double low = Math.Round(15 * k) / k - 1, top = Math.Round(5 * k);
                        PointF[] points = At(k, 8, 2, 14.6, low, 1.4, low);
                        g.FillPolygon(brush, points); g.DrawPolygon(line, points);
                        g.FillRectangle(markBrush, (float)middle, (float)top, (float)whole, (float)(Math.Round(10.1 * k) - top));
                        g.FillRectangle(markBrush, (float)middle, (float)Math.Round(11.4 * k), (float)whole, (float)whole);
                        break;
                    case "red":
                        // Its sides are on whole pixels too.
                        float edge = (float)Math.Round(k), round = (float)(5 * k), far = (float)(size - Math.Round(k) - 5 * k);
                        using (var path = new GraphicsPath())
                        {
                            path.AddArc(edge, edge, round, round, 180, 90); path.AddArc(far, edge, round, round, 270, 90);
                            path.AddArc(far, far, round, round, 0, 90); path.AddArc(edge, far, round, round, 90, 90);
                            path.CloseFigure(); g.FillPath(brush, path);
                        }
                        g.DrawLines(mark, At(k, 5.2, 5.2, 10.8, 10.8)); g.DrawLines(mark, At(k, 10.8, 5.2, 5.2, 10.8));
                        break;
                    case "blue":
                        line.Width = (float)(2.2 * k); line.EndCap = LineCap.Flat;
                        g.DrawArc(line, (float)(2 * k), (float)(2 * k), (float)(12 * k), (float)(12 * k), 20, 285);
                        g.FillPolygon(brush, At(k, 8.6, 5.9, 15, 6.6, 14.4, 0.4));
                        break;
                    default:
                        line.Width = (float)(1.6 * k);
                        g.DrawEllipse(line, (float)(1.5 * k), (float)(1.5 * k), (float)(13 * k), (float)(13 * k));
                        g.FillRectangle(brush, (float)Math.Round(5 * k), (float)middle, (float)(size - 2 * Math.Round(5 * k)), (float)whole);
                        break;
                }
            }
            return bmp;
        }

        static Color Of(string name, bool dark) { return ColorTranslator.FromHtml(Theme.Color(name, dark)); }

        static PointF[] At(double k, params double[] numbers)
        {
            var points = new PointF[numbers.Length / 2];
            for (int i = 0; i < points.Length; i++) points[i] = new PointF((float)(numbers[2 * i] * k), (float)(numbers[2 * i + 1] * k));
            return points;
        }

        // An icon that frees its handle when it's disposed: made as an .ico in memory (one from GetHicon wouldn't, and
        // the icon by the clock gets new ones for days).
        public static Icon Make(string color, int size, bool dark)
        {
            using (Bitmap bmp = Draw(color, size, dark))
            using (var ico = new MemoryStream())
            using (var w = new BinaryWriter(ico))
            {
                int stride = size * 4, mask = (size + 31) / 32 * 4 * size;   // the see-through parts are in the pixels
                var pixels = new byte[stride * size];
                BitmapData all = bmp.LockBits(new Rectangle(0, 0, size, size), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
                try { Marshal.Copy(all.Scan0, pixels, 0, pixels.Length); } finally { bmp.UnlockBits(all); }
                foreach (short n in new short[] { 0, 1, 1 }) w.Write(n);                                   // an icon file with one picture:
                w.Write((byte)size); w.Write((byte)size); w.Write((short)0); w.Write((short)1); w.Write((short)32);   // its size and colours,
                w.Write(40 + pixels.Length + mask); w.Write(22);                                           // and where it is
                w.Write(40); w.Write(size); w.Write(2 * size); w.Write((short)1); w.Write((short)32);      // the picture, as a bitmap
                foreach (int n in new[] { 0, pixels.Length, 0, 0, 0, 0 }) w.Write(n);
                for (int y = size - 1; y >= 0; y--) w.Write(pixels, y * stride, stride);                   // from the bottom up
                w.Write(new byte[mask]); w.Flush();
                ico.Position = 0;
                return new Icon(ico, size, size);
            }
        }
    }
}
