using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Reflection;

namespace DesktopCat
{
    /// <summary>A cat found in the cats folder: its name (from the file name), its sheet and a bit of personality.</summary>
    internal sealed class CatKind
    {
        public string Key, Name, Path;
        public SheetData Sheet;
        public Color Color;           // average colour of the sitting cat, to recognise it in two-cat sheets
        public double Norm;           // the sheet's normalising scale (see Sprites.Norm)
        /// <summary>Multiplies the energy-level setting: above 1 is more playful, below 1 is lazier.</summary>
        public double Pep;
        public string Stamp;

        /// <summary>Height of a pose's first frame after normalising (unit scale).</summary>
        public double PoseHeight(int row) { return Sheet.Bbox[row, 0].Height * Norm; }
    }

    internal enum DuoType { Chase, Play, Fight, Greet, Groom, Stare }

    /// <summary>One row of a two-cat sheet, analysed: who is where, poses, timing.</summary>
    internal sealed class DuoClip
    {
        public PairSheet Pair;
        public int Row, N;
        public DuoType Type;
        /// <summary>Keys of the cats drawn on the left and right (unmirrored).</summary>
        public string LeftKey, RightKey;
        /// <summary>Poses of the left / right cat at the start and end of the clip (unmirrored).</summary>
        public Posture StartL, StartR, EndL, EndR;
        public int[] Seq;
        public double Fps;
        /// <summary>Chase only: direction of travel when unmirrored (-1 left, +1 right).</summary>
        public int Dir;
    }

    /// <summary>
    /// A two-cat interaction sheet ("Maple + Snow.png"). Rows are, in order: chase, chase, play, fight, greet,
    /// groom, groom, stare. Which cat is on which side, their poses and the chase direction are worked out from
    /// the pixels, so any frame count works.
    /// </summary>
    internal sealed class PairSheet : IDisposable
    {
        public static readonly DuoType[] RowTypes =
            { DuoType.Chase, DuoType.Chase, DuoType.Play, DuoType.Fight, DuoType.Greet, DuoType.Groom, DuoType.Groom, DuoType.Stare };
        const int PadSrc = 2;

        public string Path, Stamp, KeyA, KeyB;
        public SheetData D;
        public readonly List<DuoClip> Clips = new List<DuoClip>();
        float[,] leftC, rightC;      // cat centres relative to the cell centre, source pixels
        double norm = 1;
        int srcH;
        readonly Dictionary<int, Bitmap> cache = new Dictionary<int, Bitmap>();

        public double Scale { get; private set; }
        public int W { get; private set; }
        public int H { get; private set; }
        public int PadBottomScaled { get { return (int)Math.Round(PadSrc * Scale); } }

        public void Analyze(CatKind a, CatKind b)
        {
            Clips.Clear();
            ClearCache();
            int rows = Math.Min(D.Rows, RowTypes.Length);
            leftC = new float[D.Rows, D.Cols];
            rightC = new float[D.Rows, D.Cols];
            srcH = D.MaxRowHeight + PadSrc * 2;
            var normSamples = new List<double>();

            for (int r = 0; r < D.Rows; r++)
                for (int c = 0; c < D.Frames[r]; c++)
                {
                    Rectangle l, rr;
                    D.SplitPair(r, c, out l, out rr);
                    float mid = D.CellX(c) + D.CellWi(c) / 2f;
                    leftC[r, c] = l.Left + l.Width / 2f - mid;
                    rightC[r, c] = rr.Left + rr.Width / 2f - mid;
                }

            for (int r = 0; r < rows; r++)
            {
                int n = D.Frames[r];
                if (n < 2) continue;
                DuoType type = RowTypes[r];
                Rectangle l0, r0, lm, rm, le, re;
                D.SplitPair(r, 0, out l0, out r0);
                D.SplitPair(r, n / 2, out lm, out rm);
                D.SplitPair(r, n - 1, out le, out re);

                // who is on the left: compare colours with each cat's own sheet
                Color cl = Avg(D.MeanColor(l0), D.MeanColor(lm)), cr = Avg(D.MeanColor(r0), D.MeanColor(rm));
                bool aLeft = Dist(cl, a.Color) + Dist(cr, b.Color) <= Dist(cl, b.Color) + Dist(cr, a.Color);
                CatKind L = aLeft ? a : b, R = aLeft ? b : a;

                var clip = new DuoClip { Pair = this, Row = r, N = n, Type = type, LeftKey = L.Key, RightKey = R.Key };
                if (type == DuoType.Chase)
                {
                    clip.StartL = clip.StartR = clip.EndL = clip.EndR = Posture.Standing;
                    double right = FacingScore(lm, L, false) + FacingScore(rm, R, false);
                    double left = FacingScore(lm, L, true) + FacingScore(rm, R, true);
                    clip.Dir = right >= left ? +1 : -1;
                }
                else
                {
                    clip.StartL = Classify(l0); clip.StartR = Classify(r0);
                    clip.EndL = EndPose(l0, le, clip.StartL); clip.EndR = EndPose(r0, re, clip.StartR);
                }
                Timing(clip);
                Clips.Add(clip);

                if (type == DuoType.Stare || type == DuoType.Greet)
                {
                    normSamples.Add(Target(L, clip.StartL) / Math.Max(8, l0.Height));
                    normSamples.Add(Target(R, clip.StartR) / Math.Max(8, r0.Height));
                }
            }
            if (normSamples.Count == 0)
            {
                Rectangle l, rr;
                D.SplitPair(0, 0, out l, out rr);
                normSamples.Add(a.PoseHeight(Anim.Walk) / Math.Max(8, l.Height));
            }
            norm = normSamples.Average();
        }

        static double Target(CatKind k, Posture p)
        {
            int row; int col; PoseFrame(p, out row, out col);
            return k.PoseHeight(row);
        }

        /// <summary>The single sprite that matches a pose.</summary>
        public static void PoseFrame(Posture p, out int row, out int col)
        {
            col = 0;
            if (p == Posture.Sitting) row = Anim.Idle;
            else if (p == Posture.Lying) row = Anim.Sleep;
            else row = Anim.Walk;
        }

        /// <summary>Standing if legs show, otherwise lying (long and low) or sitting.</summary>
        Posture Classify(Rectangle blob)
        {
            if (D.Legs(blob) >= 1.35) return Posture.Standing;
            return blob.Width >= blob.Height * 1.25 ? Posture.Lying : Posture.Sitting;
        }

        /// <summary>The pose at the end of a clip; the same as at the start unless the outline clearly changed.</summary>
        Posture EndPose(Rectangle start, Rectangle end, Posture startPose)
        {
            Posture p = Classify(end);
            double a0 = start.Width / (double)Math.Max(1, start.Height), a1 = end.Width / (double)Math.Max(1, end.Height);
            return p != startPose && Math.Abs(Math.Log(a1 / a0)) < 0.25 ? startPose : p;
        }

        /// <summary>How much a running cat in this sheet looks like the cat's own run frames, as drawn or mirrored.</summary>
        double FacingScore(Rectangle blob, CatKind k, bool mirrored)
        {
            float[] sig = D.Silhouette(blob, false);
            int row = k.Sheet.Has(Anim.Run) ? Anim.Run : Anim.Walk;
            double best = 0;
            for (int c = 0; c < k.Sheet.Frames[row]; c++)
                best = Math.Max(best, SheetData.Similarity(sig, k.Sheet.Silhouette(k.Sheet.FrameRect(row, c), mirrored)));
            return best;
        }

        /// <summary>Frame order and speed for each kind of clip, for any number of frames.</summary>
        static void Timing(DuoClip c)
        {
            int n = c.N;
            double k = n / 8.0;
            switch (c.Type)
            {
                case DuoType.Chase: c.Seq = Seq.All(n); c.Fps = 11 * k; break;
                case DuoType.Play: c.Seq = Seq.Spans(n, 0, 0.25, 0.25, 0.75, 0.25, 0.75, 0.75, 1); c.Fps = 6 * k; break;
                case DuoType.Fight: c.Seq = Seq.Spans(n, 0, 0.625, 0.375, 0.625, 0.625, 1); c.Fps = 7 * k; break;
                case DuoType.Greet: c.Seq = Seq.Spans(n, 0, 0.56, 0.5, 0.56, 0.5, 0.56, 0.44, 1); c.Fps = 5 * k; break;
                case DuoType.Groom: c.Seq = Seq.Spans(n, 0, 0.75, 0.25, 0.75, 0.25, 0.75, 0.75, 1); c.Fps = 5 * k; break;
                default: c.Seq = Seq.Spans(n, 0, 1, 0, 1); c.Fps = 2.5 * k; break;
            }
        }

        static Color Avg(Color a, Color b) { return Color.FromArgb((a.R + b.R) / 2, (a.G + b.G) / 2, (a.B + b.B) / 2); }
        static double Dist(Color a, Color b)
        {
            double dr = a.R - b.R, dg = a.G - b.G, db = a.B - b.B;
            return Math.Sqrt(dr * dr + dg * dg + db * db);
        }

        // ---------------------------------------------------------------------
        public void Build(double unit)
        {
            ClearCache();
            Scale = norm * unit;
            W = Math.Max(8, (int)Math.Round(D.CellW * Scale));
            H = Math.Max(8, (int)Math.Round(srcH * Scale));
        }

        /// <summary>Scaled frame, optionally mirrored. Cached.</summary>
        public Bitmap Frame(int row, int col, bool mirror)
        {
            col = Math.Max(0, Math.Min(D.Frames[row] - 1, col));
            int key = ((row * D.Cols) + col) * 2 + (mirror ? 1 : 0);
            Bitmap bmp;
            if (cache.TryGetValue(key, out bmp)) return bmp;
            if (cache.Count > 160) ClearCache();
            bmp = new Bitmap(W, H, PixelFormat.Format32bppPArgb);
            using (var g = Graphics.FromImage(bmp))
            {
                var src = new Rectangle(D.CellX(col), D.CellY(row), D.CellWi(col), D.CellHi(row));
                double oy = srcH - PadSrc - D.Baseline[row];
                Scaler.Draw(g, D.Image, src, new RectangleF(0, (float)(oy * Scale), (float)(src.Width * Scale), (float)(src.Height * Scale)), Scale);
            }
            if (mirror) bmp.RotateFlip(RotateFlipType.RotateNoneFlipX);
            cache[key] = bmp;
            return bmp;
        }

        /// <summary>Scaled horizontal offsets of the left and right cat from the pair's anchor (as displayed).</summary>
        public void Centers(int row, int col, bool mirror, out double left, out double right)
        {
            col = Math.Max(0, Math.Min(D.Frames[row] - 1, col));
            double l = leftC[row, col] * Scale, r = rightC[row, col] * Scale;
            if (mirror) { left = -r; right = -l; }
            else { left = l; right = r; }
        }

        void ClearCache()
        {
            foreach (var b in cache.Values) b.Dispose();
            cache.Clear();
        }

        public void Dispose() { ClearCache(); if (D != null) D.Dispose(); }
    }

    /// <summary>
    /// The cats folder: every image in it is a cat (named after the file), and "A + B.png" files are
    /// interaction sheets for cats A and B. Reloads when files change.
    /// </summary>
    internal sealed class CatLibrary : IDisposable
    {
        public static CatLibrary Current;
        static readonly string[] Extensions = { ".png", ".gif", ".bmp", ".jpg", ".jpeg", ".tif", ".tiff" };

        public readonly string Folder;
        public List<CatKind> Kinds = new List<CatKind>();
        public List<PairSheet> Pairs = new List<PairSheet>();
        /// <summary>Files that couldn't be used, with the reason.</summary>
        public List<string> Problems = new List<string>();
        readonly List<IDisposable> retired = new List<IDisposable>();

        public CatLibrary(string folder) { Folder = folder; }

        public CatKind ByKey(string key)
        {
            return Kinds.FirstOrDefault(k => string.Equals(k.Key, key, StringComparison.OrdinalIgnoreCase));
        }

        public static bool IsSheet(string path)
        {
            string ext = System.IO.Path.GetExtension(path) ?? "";
            return Extensions.Contains(ext.ToLowerInvariant());
        }

        /// <summary>All two-cat clips available for these two cats.</summary>
        public List<DuoClip> ClipsFor(CatKind a, CatKind b)
        {
            var list = new List<DuoClip>();
            if (a == null || b == null || a == b) return list;
            foreach (var p in Pairs)
                if ((p.KeyA == a.Key && p.KeyB == b.Key) || (p.KeyA == b.Key && p.KeyB == a.Key))
                    list.AddRange(p.Clips);
            return list;
        }

        public int MaxDuoW { get { return Pairs.Count == 0 ? 0 : Pairs.Max(p => p.W); } }
        public int MaxDuoH { get { return Pairs.Count == 0 ? 0 : Pairs.Max(p => p.H); } }

        public void Build(double unit) { foreach (var p in Pairs) p.Build(unit); }

        // =====================================================================
        // Folder
        // =====================================================================
        /// <summary>"Cats" next to the program, or in AppData if that isn't writable.</summary>
        public static string ChooseFolder()
        {
            string local = System.IO.Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "Cats");
            if (Directory.Exists(local) && Directory.GetFiles(local).Any(IsSheet)) return local;
            if (Writable(local)) return local;
            return System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "DesktopCat", "Cats");
        }

        static bool Writable(string dir)
        {
            try
            {
                Directory.CreateDirectory(dir);
                string probe = System.IO.Path.Combine(dir, ".write-test");
                File.WriteAllText(probe, "");
                File.Delete(probe);
                return true;
            }
            catch { return false; }
        }

        /// <summary>Puts the built-in cats into the folder if it has no cats at all (first run).</summary>
        public void EnsureDefaults()
        {
            Directory.CreateDirectory(Folder);
            var asm = Assembly.GetExecutingAssembly();
            const string prefix = "DesktopCat.defaults.";
            bool anyCat = Directory.GetFiles(Folder).Any(f => IsSheet(f) && !System.IO.Path.GetFileName(f).Contains("+"));
            foreach (string res in asm.GetManifestResourceNames())
            {
                if (!res.StartsWith(prefix)) continue;
                string name = res.Substring(prefix.Length).Replace('_', ' ');
                string target = System.IO.Path.Combine(Folder, name);
                bool isReadme = name.EndsWith(".txt", StringComparison.OrdinalIgnoreCase);
                if (File.Exists(target) || (anyCat && !isReadme)) continue;
                try
                {
                    using (Stream s = asm.GetManifestResourceStream(res))
                    using (var f = File.Create(target)) s.CopyTo(f);
                }
                catch { }
            }
        }

        // =====================================================================
        // Loading
        // =====================================================================
        static string StampOf(string f)
        {
            var i = new FileInfo(f);
            return i.LastWriteTimeUtc.Ticks + ":" + i.Length;
        }

        /// <summary>
        /// (Re)reads the folder. Unchanged files are kept as they are. Returns false (and changes nothing)
        /// if no usable cat is left. Replaced sheets are disposed by <see cref="DisposeRetired"/>.
        /// </summary>
        public bool Scan()
        {
            var problems = new List<string>();
            string[] files;
            try { files = Directory.GetFiles(Folder).Where(IsSheet).OrderBy(f => f, StringComparer.OrdinalIgnoreCase).ToArray(); }
            catch (Exception e) { Problems = new List<string> { "Can't read the cats folder: " + e.Message }; return false; }

            // single cats
            var kinds = new List<CatKind>();
            foreach (string f in files)
            {
                string name = System.IO.Path.GetFileNameWithoutExtension(f).Trim();
                if (name.Contains("+") || name.Length == 0) continue;
                string key = name.ToLowerInvariant();
                if (kinds.Any(k => k.Key == key)) { problems.Add(System.IO.Path.GetFileName(f) + ": there is already a cat called " + name); continue; }
                try
                {
                    string stamp = StampOf(f);
                    CatKind old = Kinds.FirstOrDefault(k => k.Path == f && k.Stamp == stamp);
                    kinds.Add(old ?? LoadCat(f, name, stamp));
                }
                catch (Exception e) { problems.Add(System.IO.Path.GetFileName(f) + ": " + Reason(e)); }
            }
            if (kinds.Count == 0) { Problems = problems; return false; }

            // interaction sheets
            var pairs = new List<PairSheet>();
            foreach (string f in files)
            {
                string name = System.IO.Path.GetFileNameWithoutExtension(f);
                int plus = name.IndexOf('+');
                if (plus < 0) continue;
                CatKind a = Match(kinds, name.Substring(0, plus), false), b = Match(kinds, name.Substring(plus + 1), true);
                if (a == null || b == null || a == b)
                {
                    problems.Add(System.IO.Path.GetFileName(f) + ": no cats with these names (interaction sheets are named \"Name + Name\")");
                    continue;
                }
                try
                {
                    string stamp = StampOf(f);
                    PairSheet p = Pairs.FirstOrDefault(x => x.Path == f && x.Stamp == stamp);
                    if (p == null)
                    {
                        p = new PairSheet { Path = f, Stamp = stamp, D = SheetData.Load(f, true) };
                        if (p.D.Rows < 2) { p.Dispose(); throw new InvalidDataException("expected 8 rows of two-cat animations"); }
                    }
                    p.KeyA = a.Key; p.KeyB = b.Key;
                    p.Analyze(a, b);
                    pairs.Add(p);
                }
                catch (Exception e) { problems.Add(System.IO.Path.GetFileName(f) + ": " + Reason(e)); }
            }

            foreach (var k in Kinds) if (!kinds.Contains(k)) retired.Add(k.Sheet);
            foreach (var p in Pairs) if (!pairs.Contains(p)) retired.Add(p);
            Kinds = kinds;
            Pairs = pairs;
            Problems = problems;
            return true;
        }

        static string Reason(Exception e)
        {
            if (e is OutOfMemoryException || e is ArgumentException) return "not an image this app can read";
            if (e is IOException && !(e is InvalidDataException)) return "the file is in use or unreadable (" + e.Message + ")";
            return e.Message;
        }

        static CatKind LoadCat(string path, string name, string stamp)
        {
            SheetData d = SheetData.Load(path, false);
            if (d.Rows < 2 || d.Frames[0] == 0 || d.Frames[1] == 0)
            {
                d.Dispose();
                throw new InvalidDataException("needs at least an idle row and a walking row");
            }
            var k = new CatKind
            {
                Key = name.ToLowerInvariant(), Name = name, Path = path, Sheet = d, Stamp = stamp,
                Color = d.MeanColor(d.FrameRect(Anim.Idle, 0)),
                Norm = Sprites.TargetHeight / Math.Max(8, d.Bbox[Anim.Idle, 0].Height),
            };
            // a stable personality from the name: 0.85 (lazy) .. 1.2 (playful)
            uint h = 2166136261;
            foreach (char ch in k.Key) { h ^= ch; h *= 16777619; }
            k.Pep = 0.85 + (h % 1000) / 1000.0 * 0.35;
            return k;
        }

        /// <summary>The cat a part of a pair-sheet name refers to; the second part may carry a suffix ("Snow 2", "Snow (fights)").</summary>
        static CatKind Match(List<CatKind> kinds, string part, bool allowSuffix)
        {
            string p = part.Trim().ToLowerInvariant();
            CatKind exact = kinds.FirstOrDefault(k => k.Key == p);
            if (exact != null || !allowSuffix) return exact;
            return kinds.Where(k => p.StartsWith(k.Key) && p.Length > k.Key.Length && !char.IsLetterOrDigit(p[k.Key.Length]))
                        .OrderByDescending(k => k.Key.Length).FirstOrDefault();
        }

        /// <summary>What was found in the folder and how each sheet was read (developer aid: --report).</summary>
        public string Report()
        {
            var sb = new System.Text.StringBuilder();
            sb.AppendLine("Folder: " + Folder);
            foreach (var k in Kinds)
            {
                var d = k.Sheet;
                sb.AppendFormat("Cat {0}: {1}x{2} grid, cell {3:0.#}x{4:0.#}, frames/row [{5}], norm {6:0.00}, pep {7:0.00}, colour {8}{9}",
                    k.Name, d.Cols, d.Rows, d.CellW, d.CellH, string.Join(",", d.Frames), k.Norm, k.Pep, k.Color, Environment.NewLine);
            }
            foreach (var p in Pairs)
            {
                var d = p.D;
                sb.AppendFormat("Pair {0}: {1}x{2} grid, cell {3:0.#}x{4:0.#}, frames/row [{5}]{6}",
                    System.IO.Path.GetFileName(p.Path), d.Cols, d.Rows, d.CellW, d.CellH, string.Join(",", d.Frames), Environment.NewLine);
                foreach (var c in p.Clips)
                    sb.AppendFormat("   row {0} {1,-5} left={2,-6} right={3,-6} start {4}/{5} end {6}/{7} dir {8} fps {9:0.#} seq {10}{11}",
                        c.Row, c.Type, c.LeftKey, c.RightKey, c.StartL, c.StartR, c.EndL, c.EndR, c.Dir, c.Fps, c.Seq.Length, Environment.NewLine);
            }
            foreach (var pr in Problems) sb.AppendLine("Problem: " + pr);
            return sb.ToString();
        }

        public void DisposeRetired()
        {
            foreach (var d in retired) d.Dispose();
            retired.Clear();
        }

        public void Dispose()
        {
            DisposeRetired();
            foreach (var k in Kinds) k.Sheet.Dispose();
            foreach (var p in Pairs) p.Dispose();
        }
    }
}
