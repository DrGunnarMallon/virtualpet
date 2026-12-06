using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using Microsoft.Win32;

namespace DesktopCat
{
    internal sealed class Settings
    {
        public static readonly string[] SizeNames = { "Tiny", "Small", "Medium", "Large", "Huge" };
        public static readonly double[] SizeScales = { 0.42, 0.55, 0.70, 0.90, 1.15 };
        public static readonly string[] ActivityNames = { "Lazy", "Normal", "Playful", "Hyper" };
        public static readonly double[] ActivityValues = { 0.55, 1.0, 1.5, 2.2 };

        public int SizeIndex = 2;
        public int ActivityIndex = 1;
        public bool ChaseMouse = true;
        public bool ClimbWindows = true;
        public bool ShowBubbles = true;
        public bool HideInFullscreen = true;
        public List<string> Cats = new List<string>();  // names of the cats on screen (empty = pick some)

        /// <summary>One cat's mix: how often it picks each activity / interaction, in percent (each adds up to 100).</summary>
        internal sealed class CatMix
        {
            public double[] Solo, Duo;
            public CatMix Clone() { return new CatMix { Solo = (double[])Solo.Clone(), Duo = (double[])Duo.Clone() }; }
        }

        /// <summary>The mix a cat starts with when it has none of its own yet.</summary>
        public CatMix NewCatMix = new CatMix { Solo = Mix.Defaults(Mix.Solo), Duo = Mix.Defaults(Mix.Duo) };
        /// <summary>Each cat's own mix, by cat name (lower case).</summary>
        public readonly Dictionary<string, CatMix> Mixes = new Dictionary<string, CatMix>(StringComparer.OrdinalIgnoreCase);

        /// <summary>A cat's mix (created from <see cref="NewCatMix"/> the first time). The arrays are live: edit them in place.</summary>
        public CatMix MixFor(string cat)
        {
            CatMix m;
            if (!Mixes.TryGetValue(cat, out m)) { m = NewCatMix.Clone(); Mixes[cat] = m; }
            return m;
        }

        /// <summary>
        /// How much more (or less) often than normal a cat picks an activity: 1 at the default mix.
        /// The cats' moods (tiredness, energy level...) still shape the choice on top of this.
        /// </summary>
        public double SoloFactor(string cat, int act)
        {
            double def = Mix.Defaults(Mix.Solo)[act];
            return def > 0 ? MixFor(cat).Solo[act] / def : 0;
        }

        public double Scale { get { return SizeScales[Clamp(SizeIndex, 0, SizeScales.Length - 1)]; } }
        public double Activity { get { return ActivityValues[Clamp(ActivityIndex, 0, ActivityValues.Length - 1)]; } }

        static int Clamp(int v, int lo, int hi) { return v < lo ? lo : v > hi ? hi : v; }

        static string Dir
        {
            get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "DesktopCat"); }
        }
        static string FilePath { get { return Path.Combine(Dir, "settings.ini"); } }

        public static Settings Load()
        {
            var s = new Settings();
            try
            {
                if (!File.Exists(FilePath)) return s;
                var d = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
                foreach (var line in File.ReadAllLines(FilePath))
                {
                    int i = line.IndexOf('=');
                    if (i > 0) d[line.Substring(0, i).Trim()] = line.Substring(i + 1).Trim();
                }
                s.SizeIndex = Int(d, "size", s.SizeIndex);
                s.ActivityIndex = Int(d, "activity", s.ActivityIndex);
                s.ChaseMouse = Bool(d, "chaseMouse", s.ChaseMouse);
                s.ClimbWindows = Bool(d, "climbWindows", s.ClimbWindows);
                s.ShowBubbles = Bool(d, "showBubbles", s.ShowBubbles);
                s.HideInFullscreen = Bool(d, "hideInFullscreen", s.HideInFullscreen);
                string cats;
                if (d.TryGetValue("cats", out cats))
                {
                    var list = new List<string>();
                    foreach (var c in cats.Split(',')) if (c.Trim().Length > 0) list.Add(c.Trim());
                    if (list.Count > 0) s.Cats = list;
                }
                // "mix.walk=…" is the mix new cats start with (and the old, shared one);
                // "mix[Maple].walk=…" is Maple's own
                s.NewCatMix = new CatMix { Solo = ReadMix(d, "mix.", Mix.Solo), Duo = ReadMix(d, "duo.", Mix.Duo) };
                foreach (string key in d.Keys)
                {
                    if (!key.StartsWith("mix[", StringComparison.OrdinalIgnoreCase) && !key.StartsWith("duo[", StringComparison.OrdinalIgnoreCase)) continue;
                    int close = key.IndexOf("].", StringComparison.Ordinal);
                    if (close < 4) continue;
                    string cat = key.Substring(4, close - 4);
                    if (s.Mixes.ContainsKey(cat)) continue;
                    s.Mixes[cat] = new CatMix
                    {
                        Solo = ReadMix(d, "mix[" + cat + "].", Mix.Solo, s.NewCatMix.Solo),
                        Duo = ReadMix(d, "duo[" + cat + "].", Mix.Duo, s.NewCatMix.Duo),
                    };
                }
                s.SizeIndex = Clamp(s.SizeIndex, 0, SizeScales.Length - 1);
                s.ActivityIndex = Clamp(s.ActivityIndex, 0, ActivityValues.Length - 1);
            }
            catch { }
            return s;
        }

        public void Save()
        {
            try
            {
                Directory.CreateDirectory(Dir);
                var lines = new List<string>
                {
                    "size=" + SizeIndex.ToString(CultureInfo.InvariantCulture),
                    "activity=" + ActivityIndex.ToString(CultureInfo.InvariantCulture),
                    "chaseMouse=" + ChaseMouse,
                    "climbWindows=" + ClimbWindows,
                    "showBubbles=" + ShowBubbles,
                    "hideInFullscreen=" + HideInFullscreen,
                    "cats=" + string.Join(",", Cats),
                };
                WriteMix(lines, "", NewCatMix);
                foreach (var kv in Mixes) WriteMix(lines, "[" + kv.Key + "]", kv.Value);
                File.WriteAllLines(FilePath, lines);
            }
            catch { }
        }

        static int Int(Dictionary<string, string> d, string k, int def)
        {
            string v; int r;
            return d.TryGetValue(k, out v) && int.TryParse(v, NumberStyles.Integer, CultureInfo.InvariantCulture, out r) ? r : def;
        }

        static void WriteMix(List<string> lines, string cat, CatMix m)
        {
            for (int i = 0; i < Mix.Solo.Length; i++) lines.Add("mix" + cat + "." + Mix.Solo[i].Key + "=" + m.Solo[i].ToString("0.###", CultureInfo.InvariantCulture));
            for (int i = 0; i < Mix.Duo.Length; i++) lines.Add("duo" + cat + "." + Mix.Duo[i].Key + "=" + m.Duo[i].ToString("0.###", CultureInfo.InvariantCulture));
        }

        /// <summary>Reads a mix (missing entries get their fallback value), scaled to add up to 100.</summary>
        static double[] ReadMix(Dictionary<string, string> d, string prefix, Mix.Item[] items, double[] fallback = null)
        {
            double[] m = fallback != null ? (double[])fallback.Clone() : Mix.Defaults(items);
            for (int i = 0; i < items.Length; i++)
            {
                string v; double r;
                if (d.TryGetValue(prefix + items[i].Key, out v) && double.TryParse(v, NumberStyles.Float, CultureInfo.InvariantCulture, out r))
                    m[i] = Math.Max(0, Math.Min(100, r));
            }
            return Mix.Normalize(m) ? m : Mix.Defaults(items);
        }

        static bool Bool(Dictionary<string, string> d, string k, bool def)
        {
            string v; bool r;
            return d.TryGetValue(k, out v) && bool.TryParse(v, out r) ? r : def;
        }

        // ---- Start with Windows (per-user Run key) ----
        const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
        const string RunName = "DesktopCat";

        public static bool StartWithWindows
        {
            get
            {
                try
                {
                    using (var k = Registry.CurrentUser.OpenSubKey(RunKey))
                        return k != null && k.GetValue(RunName) != null;
                }
                catch { return false; }
            }
            set
            {
                try
                {
                    using (var k = Registry.CurrentUser.CreateSubKey(RunKey))
                    {
                        if (value) k.SetValue(RunName, "\"" + System.Windows.Forms.Application.ExecutablePath + "\"");
                        else k.DeleteValue(RunName, false);
                    }
                }
                catch { }
            }
        }
    }
}
