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
                File.WriteAllLines(FilePath, new[]
                {
                    "size=" + SizeIndex.ToString(CultureInfo.InvariantCulture),
                    "activity=" + ActivityIndex.ToString(CultureInfo.InvariantCulture),
                    "chaseMouse=" + ChaseMouse,
                    "climbWindows=" + ClimbWindows,
                    "showBubbles=" + ShowBubbles,
                    "hideInFullscreen=" + HideInFullscreen,
                    "cats=" + string.Join(",", Cats),
                });
            }
            catch { }
        }

        static int Int(Dictionary<string, string> d, string k, int def)
        {
            string v; int r;
            return d.TryGetValue(k, out v) && int.TryParse(v, NumberStyles.Integer, CultureInfo.InvariantCulture, out r) ? r : def;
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
