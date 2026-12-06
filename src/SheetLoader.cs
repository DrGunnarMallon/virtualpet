using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;

namespace DesktopCat
{
    /// <summary>
    /// A sprite sheet read from disk and cleaned up: grid detected automatically, background removed,
    /// stray pixels dropped, and per-frame bounds / per-row baselines measured.
    /// Works for single-cat sheets (one cat per cell) and pair sheets (two cats per cell).
    /// </summary>
    internal sealed class SheetData : IDisposable
    {
        public string Path;
        public Bitmap Image;          // cleaned, 32bpp ARGB
        public int Rows, Cols;
        public double CellW, CellH;   // source pixels (may be fractional)
        public int[] Frames;          // frames in each row (trailing empty cells dropped)
        public Rectangle[,] Bbox;     // opaque bounds per cell, relative to the cell's top-left
        public int[] Top, Baseline;   // per row: highest / lowest opaque pixel (+1), relative to the cell top
        byte[] px;
        int stride;

        public int CellX(int c) { return (int)Math.Round(c * CellW); }
        public int CellY(int r) { return (int)Math.Round(r * CellH); }
        public int CellWi(int c) { return CellX(c + 1) - CellX(c); }
        public int CellHi(int r) { return CellY(r + 1) - CellY(r); }
        public bool Has(int row, int col = 0) { return row >= 0 && row < Rows && col < Frames[row]; }
        /// <summary>Tallest row content (baseline to top), source pixels.</summary>
        public int MaxRowHeight { get { int m = 1; for (int r = 0; r < Rows; r++) m = Math.Max(m, Baseline[r] - Top[r]); return m; } }

        public byte AlphaAt(int x, int y) { return px[y * stride + x * 4 + 3]; }

        // =====================================================================
        public static SheetData Load(string path, bool pair)
        {
            var s = new SheetData { Path = path };
            using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
            using (var raw = System.Drawing.Image.FromStream(fs))
            {
                s.Image = new Bitmap(raw.Width, raw.Height, PixelFormat.Format32bppArgb);
                using (var g = Graphics.FromImage(s.Image))
                {
                    g.Clear(Color.Transparent);
                    g.DrawImage(raw, new Rectangle(0, 0, raw.Width, raw.Height));
                }
            }
            if (s.Image.Width < 64 || s.Image.Height < 64) throw new InvalidDataException("the image is too small to be a sprite sheet");
            s.ReadPixels();
            s.KeyOutBackground();
            s.DetectGrid(pair);
            s.CleanCells(pair);
            s.Measure();
            s.WritePixels();
            return s;
        }

        void ReadPixels()
        {
            var d = Image.LockBits(new Rectangle(0, 0, Image.Width, Image.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
            stride = d.Stride;
            px = new byte[stride * Image.Height];
            Marshal.Copy(d.Scan0, px, 0, px.Length);
            Image.UnlockBits(d);
        }

        void WritePixels()
        {
            var d = Image.LockBits(new Rectangle(0, 0, Image.Width, Image.Height), ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
            Marshal.Copy(px, 0, d.Scan0, px.Length);
            Image.UnlockBits(d);
        }

        /// <summary>Sheets without transparency: treat the corner colour as background. Then drop near-invisible noise.</summary>
        void KeyOutBackground()
        {
            int w = Image.Width, h = Image.Height;
            long opaque = 0;
            for (int i = 3; i < px.Length; i += 4) if (px[i] == 255) opaque++;
            if (opaque > (long)w * h * 97 / 100)
            {
                int i0 = 0; // top-left corner colour
                byte b0 = px[i0], g0 = px[i0 + 1], r0 = px[i0 + 2];
                for (int y = 0; y < h; y++)
                    for (int x = 0; x < w; x++)
                    {
                        int i = y * stride + x * 4;
                        int diff = Math.Abs(px[i] - b0) + Math.Abs(px[i + 1] - g0) + Math.Abs(px[i + 2] - r0);
                        if (diff < 36) px[i + 3] = 0;
                    }
            }
            for (int y = 0; y < h; y++)
                for (int x = 0; x < w; x++)
                {
                    int i = y * stride + x * 4;
                    if (px[i + 3] < 24) { px[i] = px[i + 1] = px[i + 2] = px[i + 3] = 0; }
                }
        }

        // ---------------------------------------------------------------------
        // Grid detection: the largest number of equal lanes whose boundaries run through empty space.
        // ---------------------------------------------------------------------
        void DetectGrid(bool pair)
        {
            int w = Image.Width, h = Image.Height;
            var colInk = new int[w];
            var rowInk = new int[h];
            for (int y = 0; y < h; y++)
                for (int x = 0; x < w; x++)
                    if (px[y * stride + x * 4 + 3] > 0) { colInk[x]++; rowInk[y]++; }

            List<int> rowOptions = Lanes(rowInk, w);
            List<int> colOptions = Lanes(colInk, h);
            if (rowOptions.Count == 0 || colOptions.Count == 0) throw new InvalidDataException("couldn't find a grid of frames");

            Rows = rowOptions[0];
            CellH = (double)h / Rows;
            // pick the column count whose cell shape fits: about square for one cat, wider for two
            double lo = pair ? 1.15 : 0.6, hi = pair ? 2.4 : 1.7;
            Cols = -1;
            foreach (int c in colOptions)
            {
                double aspect = (double)w / c / CellH;
                if (aspect >= lo && aspect <= hi) { Cols = c; break; }
            }
            if (Cols < 0) Cols = colOptions[0];
            CellW = (double)w / Cols;
        }

        /// <summary>Candidate lane counts, largest first, whose boundaries cross (almost) no ink and whose lanes mostly hold something.</summary>
        static List<int> Lanes(int[] ink, int across)
        {
            var res = new List<int>();
            int len = ink.Length;
            int tol = Math.Max(1, across / 150);
            for (int n = len / 20; n >= 1; n--)
            {
                double size = (double)len / n;
                bool ok = true;
                for (int k = 1; k < n && ok; k++)
                {
                    int b = (int)Math.Round(k * size);
                    int m = int.MaxValue;
                    for (int x = Math.Max(0, b - 1); x <= Math.Min(len - 1, b + 1); x++) m = Math.Min(m, ink[x]);
                    if (m > tol) ok = false;
                }
                if (!ok) continue;
                int filled = 0;
                for (int k = 0; k < n; k++)
                {
                    int a = (int)Math.Round(k * size), z = (int)Math.Round((k + 1) * size);
                    int sum = 0;
                    for (int x = a; x < z; x++) sum += ink[x];
                    if (sum > across / 50) filled++;
                }
                if (filled * 10 >= n * 6) res.Add(n);
            }
            return res;
        }

        // ---------------------------------------------------------------------
        // Per cell: keep the cat (or two cats), drop specks.
        // ---------------------------------------------------------------------
        void CleanCells(bool pair)
        {
            for (int r = 0; r < Rows; r++)
                for (int c = 0; c < Cols; c++)
                {
                    int x0 = CellX(c), y0 = CellY(r), cw = CellWi(c), ch = CellHi(r);
                    var label = new int[cw * ch];
                    var sizes = new List<int> { 0 };
                    var stack = new Stack<int>();
                    for (int y = 0; y < ch; y++)
                        for (int x = 0; x < cw; x++)
                        {
                            int li = y * cw + x;
                            if (label[li] != 0 || AlphaAt(x0 + x, y0 + y) == 0) continue;
                            int id = sizes.Count, size = 0;
                            label[li] = id; stack.Push(li);
                            while (stack.Count > 0)
                            {
                                int p = stack.Pop(); size++;
                                int px0 = p % cw, py0 = p / cw;
                                for (int dy = -1; dy <= 1; dy++)
                                    for (int dx = -1; dx <= 1; dx++)
                                    {
                                        int nx = px0 + dx, ny = py0 + dy;
                                        if (nx < 0 || ny < 0 || nx >= cw || ny >= ch) continue;
                                        int ni = ny * cw + nx;
                                        if (label[ni] == 0 && AlphaAt(x0 + nx, y0 + ny) > 0) { label[ni] = id; stack.Push(ni); }
                                    }
                            }
                            sizes.Add(size);
                        }
                    int biggest = 0;
                    foreach (int sz in sizes) biggest = Math.Max(biggest, sz);
                    int keep = Math.Max(12, (int)(biggest * (pair ? 0.06 : 0.02)));
                    for (int y = 0; y < ch; y++)
                        for (int x = 0; x < cw; x++)
                        {
                            int id = label[y * cw + x];
                            if (id != 0 && sizes[id] < keep)
                            {
                                int i = (y0 + y) * stride + (x0 + x) * 4;
                                px[i] = px[i + 1] = px[i + 2] = px[i + 3] = 0;
                            }
                        }
                }
        }

        void Measure()
        {
            Bbox = new Rectangle[Rows, Cols];
            Frames = new int[Rows];
            Top = new int[Rows];
            Baseline = new int[Rows];
            for (int r = 0; r < Rows; r++)
            {
                int top = int.MaxValue, bottom = 0;
                for (int c = 0; c < Cols; c++)
                {
                    int x0 = CellX(c), y0 = CellY(r), cw = CellWi(c), ch = CellHi(r);
                    int bx0 = cw, by0 = ch, bx1 = -1, by1 = -1;
                    for (int y = 0; y < ch; y++)
                        for (int x = 0; x < cw; x++)
                            if (AlphaAt(x0 + x, y0 + y) > 40)
                            {
                                if (x < bx0) bx0 = x; if (x > bx1) bx1 = x;
                                if (y < by0) by0 = y; if (y > by1) by1 = y;
                            }
                    if (bx1 < 0) { Bbox[r, c] = Rectangle.Empty; continue; }
                    Bbox[r, c] = Rectangle.FromLTRB(bx0, by0, bx1 + 1, by1 + 1);
                    Frames[r] = c + 1;
                    top = Math.Min(top, by0);
                    bottom = Math.Max(bottom, by1 + 1);
                }
                Top[r] = top == int.MaxValue ? 0 : top;
                Baseline[r] = Math.Max(bottom, Top[r] + 1);
            }
            if (Frames[0] == 0) throw new InvalidDataException("the first row is empty");
        }

        // =====================================================================
        // Analysis helpers
        // =====================================================================
        /// <summary>Alpha-weighted mean colour of a region (absolute source coordinates).</summary>
        public Color MeanColor(Rectangle r)
        {
            double sr = 0, sg = 0, sb = 0, sa = 0;
            for (int y = r.Top; y < r.Bottom; y++)
                for (int x = r.Left; x < r.Right; x++)
                {
                    int i = y * stride + x * 4;
                    double a = px[i + 3] / 255.0;
                    sb += px[i] * a; sg += px[i + 1] * a; sr += px[i + 2] * a; sa += a;
                }
            if (sa < 1) return Color.Gray;
            return Color.FromArgb((int)(sr / sa), (int)(sg / sa), (int)(sb / sa));
        }

        /// <summary>A small, size-normalised silhouette of a region, for comparing poses and facing.</summary>
        public float[] Silhouette(Rectangle r, bool mirror)
        {
            const int N = 24;
            var sig = new float[N * N];
            if (r.Width <= 0 || r.Height <= 0) return sig;
            for (int y = r.Top; y < r.Bottom; y++)
                for (int x = r.Left; x < r.Right; x++)
                {
                    if (AlphaAt(x, y) < 40) continue;
                    int sx = (x - r.Left) * N / r.Width, sy = (y - r.Top) * N / r.Height;
                    if (mirror) sx = N - 1 - sx;
                    sig[sy * N + sx] += 1;
                }
            float max = 0;
            foreach (var v in sig) max = Math.Max(max, v);
            if (max > 0) for (int i = 0; i < sig.Length; i++) sig[i] /= max;
            return sig;
        }

        /// <summary>
        /// Average number of separate pieces in the rows just above the feet: about 1 for a sitting or lying
        /// cat (one solid shape), 2 or more for a standing one (legs with gaps between them).
        /// </summary>
        public double Legs(Rectangle r)
        {
            int y0 = r.Top + (int)(r.Height * 0.72), y1 = r.Top + (int)(r.Height * 0.94);
            if (y1 <= y0) return 1;
            double total = 0;
            for (int y = y0; y < y1; y++)
            {
                int runs = 0, lastEnd = r.Left - 10;
                for (int x = r.Left; x < r.Right; )
                {
                    if (AlphaAt(x, y) <= 40) { x++; continue; }
                    int s = x;
                    while (x < r.Right && AlphaAt(x, y) > 40) x++;
                    if (s - lastEnd >= 2) runs++;   // gaps of a single pixel don't count
                    lastEnd = x;
                }
                total += runs;
            }
            return total / (y1 - y0);
        }

        public static double Similarity(float[] a, float[] b)
        {
            double mn = 0, mx = 0;
            for (int i = 0; i < a.Length; i++) { mn += Math.Min(a[i], b[i]); mx += Math.Max(a[i], b[i]); }
            return mx > 0 ? mn / mx : 0;
        }

        /// <summary>Absolute source rectangle of a frame's opaque bounds.</summary>
        public Rectangle FrameRect(int row, int col)
        {
            Rectangle b = Bbox[row, col];
            b.Offset(CellX(col), CellY(row));
            return b;
        }

        /// <summary>
        /// Splits a two-cat frame into the left and right cat: at the widest empty gap, or the thinnest column
        /// if they touch. Returns absolute source rectangles.
        /// </summary>
        public void SplitPair(int row, int col, out Rectangle left, out Rectangle right)
        {
            int x0 = CellX(col), y0 = CellY(row), cw = CellWi(col), ch = CellHi(row);
            var ink = new int[cw];
            for (int y = 0; y < ch; y++)
                for (int x = 0; x < cw; x++)
                    if (AlphaAt(x0 + x, y0 + y) > 60) ink[x]++;
            int a = 0, z = cw - 1;
            while (a < cw - 1 && ink[a] == 0) a++;
            while (z > 0 && ink[z] == 0) z--;
            int split = -1, best = 0;
            for (int x = a; x <= z; )
            {
                if (ink[x] != 0) { x++; continue; }
                int s = x;
                while (x <= z && ink[x] == 0) x++;
                if (x - s > best) { best = x - s; split = (s + x) / 2; }
            }
            if (split < 0)
            {
                int lo = a + (z - a) * 3 / 10, hi = a + (z - a) * 7 / 10, min = int.MaxValue;
                for (int x = lo; x <= hi; x++) if (ink[x] < min) { min = ink[x]; split = x; }
            }
            left = Bounds(x0 + a, y0, x0 + split, y0 + ch);
            right = Bounds(x0 + split, y0, x0 + z + 1, y0 + ch);
        }

        Rectangle Bounds(int l, int t, int r, int b)
        {
            int bx0 = r, by0 = b, bx1 = l - 1, by1 = t - 1;
            for (int y = t; y < b; y++)
                for (int x = l; x < r; x++)
                    if (AlphaAt(x, y) > 40)
                    {
                        if (x < bx0) bx0 = x; if (x > bx1) bx1 = x;
                        if (y < by0) by0 = y; if (y > by1) by1 = y;
                    }
            return bx1 < bx0 ? Rectangle.FromLTRB(l, t, Math.Max(l + 1, r), b) : Rectangle.FromLTRB(bx0, by0, bx1 + 1, by1 + 1);
        }

        public void Dispose() { if (Image != null) Image.Dispose(); }
    }
}
