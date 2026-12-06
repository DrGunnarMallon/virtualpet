using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;

namespace DesktopCat
{
    /// <summary>Rows of a single-cat sprite sheet.</summary>
    internal static class Anim
    {
        public const int Idle = 0, Walk = 1, Run = 2, SitDown = 3, Sleep = 4, Jump = 5, Play = 6, Stretch = 7,
                         Turn = 8, Climb = 9, Scratch = 10, Eat = 11;
    }

    /// <summary>Scales sheet cells crisply: pixel art is enlarged with hard pixels first, then smoothed to the exact size.</summary>
    internal static class Scaler
    {
        public static void Draw(Graphics g, Bitmap sheet, Rectangle src, RectangleF dst, double s)
        {
            using (var attrs = new ImageAttributes())
            {
                attrs.SetWrapMode(WrapMode.TileFlipXY);
                g.CompositingMode = CompositingMode.SourceCopy;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                if (s > 1.25)
                {
                    int k = (int)Math.Ceiling(s);
                    using (var big = new Bitmap(src.Width * k, src.Height * k, PixelFormat.Format32bppPArgb))
                    {
                        using (var bg = Graphics.FromImage(big))
                        {
                            bg.CompositingMode = CompositingMode.SourceCopy;
                            bg.InterpolationMode = InterpolationMode.NearestNeighbor;
                            bg.PixelOffsetMode = PixelOffsetMode.Half;
                            bg.DrawImage(sheet, new Rectangle(0, 0, big.Width, big.Height), src.X, src.Y, src.Width, src.Height, GraphicsUnit.Pixel);
                        }
                        g.DrawImage(big, Rect(dst), 0, 0, big.Width, big.Height, GraphicsUnit.Pixel, attrs);
                    }
                }
                else g.DrawImage(sheet, Rect(dst), src.X, src.Y, src.Width, src.Height, GraphicsUnit.Pixel, attrs);
            }
        }

        static Rectangle Rect(RectangleF r)
        {
            return Rectangle.FromLTRB((int)Math.Round(r.Left), (int)Math.Round(r.Top), (int)Math.Round(r.Right), (int)Math.Round(r.Bottom));
        }
    }

    /// <summary>
    /// One cat's frames, read from its sheet: every cat is normalised to the same body height, frames are
    /// scaled on demand (and cached), each row is aligned on its own baseline so the feet stay put.
    /// </summary>
    internal sealed class Sprites : IDisposable
    {
        /// <summary>Height of the sitting cat (idle frame 0) at unit scale.</summary>
        public const double TargetHeight = 138;
        /// <summary>Nominal cat size at unit scale (used for speeds, distances and physics).</summary>
        const double NominalW = 176, NominalH = 160;
        const int PadSrc = 2;

        readonly SheetData d;
        readonly Dictionary<int, Bitmap> cache = new Dictionary<int, Bitmap>();
        readonly int srcH;

        public readonly double Norm;
        /// <summary>Does the turn-around row start facing right (and end facing left)?</summary>
        public readonly bool TurnStartsRight = true;

        public double Scale { get; private set; }      // source pixels -> screen pixels
        public int W { get; private set; }             // nominal size, screen pixels
        public int H { get; private set; }
        public int FrameW { get; private set; }        // frame bitmap size, screen pixels
        public int FrameH { get; private set; }

        public Sprites(SheetData data, double unit)
        {
            d = data;
            Norm = TargetHeight / Math.Max(8, d.Bbox[Anim.Idle, 0].Height);
            srcH = d.MaxRowHeight + PadSrc * 2;
            if (Has(Anim.Turn) && Has(Anim.Walk))
            {
                float[] turn = d.Silhouette(d.FrameRect(Anim.Turn, 0), false);
                Rectangle w = d.FrameRect(Anim.Walk, 0);
                TurnStartsRight = SheetData.Similarity(turn, d.Silhouette(w, false)) >= SheetData.Similarity(turn, d.Silhouette(w, true));
            }
            Build(unit);
        }

        public void Build(double unit)
        {
            ClearCache();
            Scale = Norm * unit;
            W = Math.Max(16, (int)Math.Round(NominalW * unit));
            H = Math.Max(16, (int)Math.Round(NominalH * unit));
            FrameW = Math.Max(8, (int)Math.Round(d.CellW * Scale));
            FrameH = Math.Max(8, (int)Math.Round(srcH * Scale));
        }

        public bool Has(int row) { return d.Has(row, 0); }
        public int Frames(int row) { return row >= 0 && row < d.Rows ? d.Frames[row] : 0; }

        void Fix(ref int row, ref int col)
        {
            if (!Has(row)) { row = Anim.Idle; col = 0; }
            if (col >= d.Frames[row]) col = d.Frames[row] - 1;
            if (col < 0) col = 0;
        }

        /// <summary>Scaled frame (facing left = mirrored). Cached.</summary>
        public Bitmap Get(int row, int col, bool faceLeft)
        {
            Fix(ref row, ref col);
            int key = ((row * d.Cols) + col) * 2 + (faceLeft ? 1 : 0);
            Bitmap b;
            if (cache.TryGetValue(key, out b)) return b;
            if (cache.Count > 520) ClearCache();
            b = new Bitmap(FrameW, FrameH, PixelFormat.Format32bppPArgb);
            using (var g = Graphics.FromImage(b))
            {
                var src = new Rectangle(d.CellX(col), d.CellY(row), d.CellWi(col), d.CellHi(row));
                double oy = srcH - PadSrc - d.Baseline[row];
                Scaler.Draw(g, d.Image, src, new RectangleF(0, (float)(oy * Scale), (float)(src.Width * Scale), (float)(src.Height * Scale)), Scale);
            }
            if (faceLeft) b.RotateFlip(RotateFlipType.RotateNoneFlipX);
            cache[key] = b;
            return b;
        }

        /// <summary>Opaque bounds of a frame in screen pixels, relative to the frame's top-left.</summary>
        public Rectangle Bounds(int row, int col, bool faceLeft)
        {
            Fix(ref row, ref col);
            Rectangle b = d.Bbox[row, col];
            double oy = srcH - PadSrc - d.Baseline[row];
            double l = b.Left * Scale, r = b.Right * Scale;
            if (faceLeft) { double t = FrameW - r; r = FrameW - l; l = t; }
            int top = (int)((oy + b.Top) * Scale), bottom = (int)Math.Ceiling((oy + b.Bottom) * Scale);
            return Rectangle.FromLTRB((int)l, top, (int)Math.Ceiling(r), bottom);
        }

        public int PadBottomScaled { get { return (int)Math.Round(PadSrc * Scale); } }

        /// <summary>Builds a tray/window icon from the first idle frame.</summary>
        public Icon MakeIcon(int size)
        {
            using (var b = new Bitmap(size, size, PixelFormat.Format32bppArgb))
            {
                using (var g = Graphics.FromImage(b))
                {
                    g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                    g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                    Rectangle bb = d.FrameRect(Anim.Idle, 0);
                    int side = Math.Max(bb.Width, bb.Height);
                    var src = new Rectangle(bb.Left + bb.Width / 2 - side / 2, bb.Top + bb.Height / 2 - side / 2, side, side);
                    g.DrawImage(d.Image, new Rectangle(0, 0, size, size), src.X, src.Y, src.Width, src.Height, GraphicsUnit.Pixel);
                }
                return Icon.FromHandle(b.GetHicon());
            }
        }

        void ClearCache()
        {
            foreach (var b in cache.Values) b.Dispose();
            cache.Clear();
        }

        /// <summary>Frees the scaled frames (the sheet itself belongs to the cat library).</summary>
        public void Dispose() { ClearCache(); }
    }

    /// <summary>Frame sequences for rows of any length (cached, so the same request gives the same array).</summary>
    internal static class Seq
    {
        static readonly Dictionary<string, int[]> cache = new Dictionary<string, int[]>();

        static int[] Get(string key, Func<int[]> make)
        {
            int[] s;
            if (!cache.TryGetValue(key, out s)) { s = make(); if (s.Length == 0) s = new[] { 0 }; cache[key] = s; }
            return s;
        }

        public static int[] All(int n) { return Get("all" + n, () => Spans(n, 0, 1)); }
        public static int[] Rev(int n) { return Get("rev" + n, () => { var a = (int[])All(n).Clone(); Array.Reverse(a); return a; }); }
        public static int[] PingPong(int n)
        {
            return Get("pp" + n, () =>
            {
                var l = new List<int>();
                for (int i = 0; i < n; i++) l.Add(i);
                for (int i = n - 2; i >= 1; i--) l.Add(i);
                return l.ToArray();
            });
        }

        /// <summary>Concatenated ranges [a, b) given as fractions of the row (pairs of numbers).</summary>
        public static int[] Spans(int n, params double[] f)
        {
            string key = "sp" + n + ":" + string.Join(",", f);
            int[] got;
            if (cache.TryGetValue(key, out got)) return got;
            var l = new List<int>();
            for (int i = 0; i + 1 < f.Length; i += 2)
            {
                int a = Math.Max(0, Math.Min(n - 1, (int)Math.Round(f[i] * n)));
                int b = Math.Max(a + 1, Math.Min(n, (int)Math.Round(f[i + 1] * n)));
                for (int k = a; k < b; k++) l.Add(k);
            }
            return Get(key, () => l.ToArray());
        }

        /// <summary>Frame index at a fraction of the row.</summary>
        public static int At(int n, double f) { return Math.Max(0, Math.Min(n - 1, (int)Math.Round(f * n))); }
    }
}
