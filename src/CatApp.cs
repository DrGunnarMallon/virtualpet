using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Windows.Forms;

namespace DesktopCat
{
    /// <summary>
    /// Owns the shared pieces: settings, the cat library (cats folder), tray icon, menu, the "hide for a
    /// while" timer and one window per cat that is currently on screen.
    /// </summary>
    internal sealed class CatApp : ApplicationContext
    {
        public readonly Settings S;
        public readonly double Dpi;
        public static bool MenuOpen;
        /// <summary>Developer aid (--settings-shot DIR): pictures of the settings window, then exit.</summary>
        public static string SettingsShotDir;
        /// <summary>Developer aid (--climbtest): idle cats keep climbing (monitor edges, windows).</summary>
        public static bool ClimbTest;

        readonly Stopwatch clock = Stopwatch.StartNew();
        readonly Dictionary<string, CatForm> cats = new Dictionary<string, CatForm>();
        readonly NotifyIcon tray;
        readonly ContextMenuStrip trayMenu;
        readonly CatLibrary lib;
        readonly FileSystemWatcher watcher;
        readonly Timer reloadTimer;
        volatile int changedAt;
        volatile bool changed;
        readonly HashSet<string> reported = new HashSet<string>();
        Icon trayIcon;
        double hideUntil;
        SettingsForm settingsForm;

        /// <summary>Raised after any setting or the set of cats on screen changed (keeps the settings window in sync).</summary>
        public event Action Changed;
        void NotifyChanged() { var h = Changed; if (h != null) h(); }

        public double Unit { get { return S.Scale * Dpi; } }
        public CatLibrary Library { get { return lib; } }
        public Icon AppIcon { get { return trayIcon; } }

        /// <param name="demo">--demo: play every two-cat interaction in turn (for previewing).</param>
        public CatApp(bool demo = false)
        {
            Dpi = CatForm.GetDpiScale();
            S = Settings.Load();

            trayMenu = new ContextMenuStrip { ShowCheckMargin = true, ShowImageMargin = false };
            trayMenu.Opening += (s, e) => { PopulateMenu(trayMenu, null); e.Cancel = false; };
            trayMenu.Closed += (s, e) => MenuOpen = false;
            tray = new NotifyIcon { Text = "Desktop Cats - right-click for settings", ContextMenuStrip = trayMenu, Icon = SystemIcons.Application };
            tray.BalloonTipClicked += (s, e) => ShowSettings();
            tray.MouseDoubleClick += (s, e) =>
            {
                if (e.Button != MouseButtons.Left) return;
                ShowNow();
                foreach (var f in cats.Values) f.Cat.CmdComeHere();
            };
            tray.Visible = true;

            lib = new CatLibrary(CatLibrary.ChooseFolder());
            CatLibrary.Current = lib;
            try { lib.EnsureDefaults(); } catch { }
            if (!lib.Scan())
            {
                MessageBox.Show("No usable cat sprite sheets in\n" + lib.Folder + "\n\n" + string.Join("\n", lib.Problems),
                    "Desktop Cats", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                tray.Visible = false;
                Environment.Exit(1);
            }
            lib.Build(Unit);
            ReportProblems();

            foreach (var key in S.Cats.ToList())
                if (lib.ByKey(key) != null) AddCat(lib.ByKey(key), false);
            if (cats.Count == 0)
                foreach (var k in StartingPair()) AddCat(k, false);
            SaveCats();

            // watch the folder for new / changed / removed sheets
            try
            {
                watcher = new FileSystemWatcher(lib.Folder)
                {
                    NotifyFilter = NotifyFilters.FileName | NotifyFilters.LastWrite | NotifyFilters.Size,
                    IncludeSubdirectories = false,
                };
                FileSystemEventHandler h = (s, e) => Touch(e.FullPath);
                watcher.Created += h; watcher.Changed += h; watcher.Deleted += h;
                watcher.Renamed += (s, e) => { Touch(e.FullPath); Touch(e.OldFullPath); };
                watcher.EnableRaisingEvents = true;
            }
            catch { watcher = null; }
            reloadTimer = new Timer { Interval = 400 };
            reloadTimer.Tick += (s, e) =>
            {
                if (changed && unchecked(Environment.TickCount - changedAt) > 1500) { changed = false; Reload(); }
            };
            reloadTimer.Start();

            if (demo) StartDemo();
            if (ClimbTest)
            {
                var ct = new Timer { Interval = 1000 };
                ct.Tick += (s, e) =>
                {
                    foreach (var f in cats.Values)
                        if (f.Cat.Current is SitStep || f.Cat.Current is SleepStep) f.Cat.DevClimb();
                };
                ct.Start();
            }
            if (SettingsShotDir != null)
            {
                ShowSettings();
                var t = new Timer { Interval = 1500 };
                t.Tick += (s, e) => { t.Stop(); settingsForm.SaveShots(SettingsShotDir); Exit(); };
                t.Start();
            }
        }

        /// <summary>Two cats that can interact if there are any, otherwise the first one.</summary>
        IEnumerable<CatKind> StartingPair()
        {
            foreach (var a in lib.Kinds)
                foreach (var b in lib.Kinds)
                    if (a != b && lib.ClipsFor(a, b).Count > 0) return new[] { a, b };
            return lib.Kinds.Take(Math.Min(2, lib.Kinds.Count));
        }

        void Touch(string path)
        {
            if (!CatLibrary.IsSheet(path)) return;
            changedAt = Environment.TickCount;
            changed = true;
        }

        void StartDemo()
        {
            foreach (var k in StartingPair()) AddCat(k, false);
            var types = (DuoType[])Enum.GetValues(typeof(DuoType));
            int next = 0;
            double idleSince = Now;
            var t = new Timer { Interval = 500 };
            t.Tick += (s, e) =>
            {
                var list = cats.Values.Select(f => f.Cat).ToList();
                if (list.Count < 2) return;
                if (list.Any(c => c.Duo != null || c.Busy || !(c.Current is SitStep || c.Current is SleepStep))) { idleSince = Now; return; }
                if (Now - idleSince < 3) return;
                // between interactions, show the solo extras: eating and scratching
                int slot = next % (types.Length + 2);
                if (slot >= types.Length)
                {
                    if (!list.Any(c => c.Current is EatStep || c.Current is ScratchStep))
                    {
                        if (slot == types.Length) list[0].CmdFeed(); else foreach (var c in list) c.CmdScratch();
                        next++;
                    }
                }
                else if (Interaction.TryStart(list[0], list[1], types[slot])) next++;
                else if (Math.Abs(list[0].Y - list[1].Y) > 3 || list[0].OnLedge || list[1].OnLedge)
                    list[1].Spawn(World.NearestArea(list[0].X, list[0].Y - 2)); // on different floors: drop it next to the other
                else foreach (var c in list) c.CmdComeHere();
                idleSince = Now;
            };
            t.Start();
        }

        public double Now { get { return clock.Elapsed.TotalSeconds; } }
        public bool Hidden { get { return Now < hideUntil; } }

        // =====================================================================
        // Cats on screen
        // =====================================================================
        void AddCat(CatKind kind, bool save)
        {
            if (cats.ContainsKey(kind.Key)) return;
            var f = new CatForm(this, kind);
            cats[kind.Key] = f;
            f.Show();
            if (save) SaveCats();
        }

        void RemoveCat(string key, bool keepOne = true)
        {
            CatForm f;
            if ((keepOne && cats.Count <= 1) || !cats.TryGetValue(key, out f)) return; // always keep at least one cat
            cats.Remove(key);
            f.Close();
            f.Dispose();
            SaveCats();
        }

        void SaveCats()
        {
            S.Cats = lib.Kinds.Where(k => cats.ContainsKey(k.Key)).Select(k => k.Name).ToList();
            S.Save();
            UpdateTrayIcon();
            NotifyChanged();
        }

        // ---- used by the settings window ----
        public IList<CatKind> Kinds { get { return lib.Kinds; } }
        public int CatsOut { get { return cats.Count; } }
        public bool IsOut(CatKind k) { return cats.ContainsKey(k.Key); }

        /// <summary>Puts a cat on screen or takes it away (at least one always stays).</summary>
        public void SetCatOut(CatKind k, bool on)
        {
            if (on) AddCat(k, true); else RemoveCat(k.Key);
        }

        public void SetEnergy(int idx)
        {
            S.ActivityIndex = idx;
            S.Save();
            NotifyChanged();
        }

        /// <summary>Saves the settings after a toggle or mix changed in the settings window.</summary>
        public void SettingsEdited()
        {
            S.Save();
            NotifyChanged();
        }

        AboutForm aboutForm;

        public void ShowAbout()
        {
            if (aboutForm == null || aboutForm.IsDisposed)
            {
                aboutForm = new AboutForm(Dpi);
                aboutForm.FormClosed += (s, e) => aboutForm = null;
                aboutForm.Show();
            }
            else aboutForm.Activate();
        }

        public void ShowSettings()
        {
            if (settingsForm == null || settingsForm.IsDisposed)
            {
                settingsForm = new SettingsForm(this);
                settingsForm.FormClosed += (s, e) => settingsForm = null;
                settingsForm.Show();
            }
            else
            {
                if (settingsForm.WindowState == FormWindowState.Minimized) settingsForm.WindowState = FormWindowState.Normal;
                settingsForm.Activate();
            }
        }

        void UpdateTrayIcon()
        {
            if (tray == null) return;
            var first = lib.Kinds.Select(k => { CatForm f; return cats.TryGetValue(k.Key, out f) ? f : null; })
                                 .FirstOrDefault(f => f != null);
            if (first == null) return;
            Icon old = trayIcon;
            trayIcon = first.Sprites.MakeIcon(32);
            tray.Icon = trayIcon;
            if (old != null) { Native.DestroyIcon(old.Handle); old.Dispose(); }
        }

        // =====================================================================
        // Reloading the cats folder
        // =====================================================================
        void Reload()
        {
            foreach (var f in cats.Values) if (f.Cat.Duo != null) f.Cat.Duo.Cancel(null);
            var before = new HashSet<string>(lib.Kinds.Select(k => k.Key));
            if (!lib.Scan())
            {
                Balloon("No usable cats left in the cats folder, so the current ones stay.", ToolTipIcon.Warning);
                return;
            }
            lib.Build(Unit);

            // cats whose sheet is gone leave; changed sheets are swapped in place
            foreach (var key in cats.Keys.ToList())
            {
                CatKind k = lib.ByKey(key);
                if (k == null) RemoveCat(key, false);
                else if (k != cats[key].Kind) cats[key].SetKind(k);
            }
            // newly added cats come out to say hello
            foreach (var k in lib.Kinds)
                if (!before.Contains(k.Key) && !cats.ContainsKey(k.Key))
                {
                    AddCat(k, false);
                    cats[k.Key].Cat.Say("Hi! I'm " + k.Name, 3);
                }
            if (cats.Count == 0) foreach (var k in StartingPair()) AddCat(k, false);
            foreach (var f in cats.Values) f.Rebuild();
            lib.DisposeRetired();
            SaveCats();
            ReportProblems();
        }

        void ReportProblems()
        {
            var fresh = lib.Problems.Where(p => !reported.Contains(p)).ToList();
            reported.IntersectWith(lib.Problems);
            foreach (var p in fresh) reported.Add(p);
            if (fresh.Count > 0) Balloon("Couldn't use:\n" + string.Join("\n", fresh.Take(4)), ToolTipIcon.Warning);
        }

        void Balloon(string text, ToolTipIcon icon)
        {
            if (text.Length > 250) text = text.Substring(0, 247) + "...";
            tray.ShowBalloonTip(6000, "Desktop Cats", text, icon);
        }

        public void OpenFolder()
        {
            try { Directory.CreateDirectory(lib.Folder); Process.Start("explorer.exe", "\"" + lib.Folder + "\""); }
            catch (Exception e) { Balloon("Couldn't open the cats folder: " + e.Message, ToolTipIcon.Error); }
        }

        // =====================================================================
        // Menu (shared by the tray icon and every cat's right-click)
        // =====================================================================
        /// <summary>The nearest other cat on screen that this one has interaction sheets with.</summary>
        Cat Partner(Cat a)
        {
            return cats.Values.Select(f => f.Cat)
                       .Where(c => c != a && lib.ClipsFor(a.Kind, c.Kind).Count > 0)
                       .OrderBy(c => Math.Abs(c.X - a.X)).FirstOrDefault();
        }

        /// <summary>Fills a menu. target = the cat that was right-clicked, or null for the tray (all cats).</summary>
        public void PopulateMenu(ContextMenuStrip m, CatForm target)
        {
            MenuOpen = true;
            m.Items.Clear();
            var targets = target != null ? new List<CatForm> { target } : cats.Values.ToList();
            bool many = targets.Count > 1;

            string titleText = target != null ? target.Kind.Name : cats.Count > 1 ? "Desktop Cats" : "Desktop Cat";
            m.Items.Add(new ToolStripLabel(titleText) { Font = new Font(m.Font, FontStyle.Bold), ForeColor = Color.FromArgb(120, 90, 150) });
            m.Items.Add(new ToolStripSeparator());
            m.Items.Add(new ToolStripMenuItem("Settings…", null, (s, e) => Later(ShowSettings)) { Font = new Font(m.Font, FontStyle.Bold) });

            var acts = new ToolStripMenuItem(many ? "Ask the cats to…" : "Ask " + (target != null ? target.Kind.Name : "the cat") + " to…");
            Action<string, Action<Cat>> act = (text, a) =>
                acts.DropDownItems.Add(text, null, (s, e) => { foreach (var f in targets) a(f.Cat); });
            acts.DropDownItems.Add("Come here", null, (s, e) => { ShowNow(); foreach (var f in targets) f.Cat.CmdComeHere(); });
            act("Chase my cursor", c => c.CmdChase());
            act("Sit", c => c.CmdSit());
            act("Take a nap", c => c.CmdSleep());
            act("Play", c => c.CmdPlay());
            act("Stretch", c => c.CmdStretch());
            if (targets.Any(f => f.Sprites.Has(Anim.Scratch))) act("Scratch", c => c.CmdScratch());
            act("Zoomies!", c => c.CmdZoomies());

            // two-cat interactions, if this cat (or any two cats) have sheets for them
            Cat a0 = null, b0 = null;
            if (target != null) { a0 = target.Cat; b0 = Partner(a0); }
            else foreach (var f in cats.Values) { var p = Partner(f.Cat); if (p != null) { a0 = f.Cat; b0 = p; break; } }
            if (a0 != null && b0 != null)
            {
                acts.DropDownItems.Add(new ToolStripSeparator());
                Cat pa = a0, pb = b0;
                var have = new HashSet<DuoType>(lib.ClipsFor(pa.Kind, pb.Kind).Select(c => c.Type));
                string with = " with " + pb.Kind.Name;
                Action<string, DuoType> together = (text, type) =>
                {
                    if (!have.Contains(type)) return;
                    acts.DropDownItems.Add(text, null, (s, e) =>
                    {
                        ShowNow();
                        if (!Interaction.TryStart(pa, pb, type)) pa.Say("Mrrp?", 1.5); // e.g. on different screens or mid-air
                    });
                };
                together(target != null ? "Say hello to " + pb.Kind.Name : "Say hello to each other", DuoType.Greet);
                together(target != null ? "Groom " + pb.Kind.Name : "Groom each other", DuoType.Groom);
                together("Play" + (target != null ? with : " together"), DuoType.Play);
                together(target != null ? "Chase " + pb.Kind.Name : "Chase each other", DuoType.Chase);
                together("Have a stare-off" + (target != null ? with : ""), DuoType.Stare);
                together("Play-fight" + (target != null ? with : ""), DuoType.Fight);
            }
            m.Items.Add(acts);

            if (targets.Any(f => f.Sprites.Has(Anim.Eat)))
                m.Items.Add(many || target == null && cats.Count > 1 ? "Feed the cats" : "Feed " + targets[0].Kind.Name, null,
                    (s, e) => { ShowNow(); foreach (var f in targets) f.Cat.CmdFeed(); });

            var who = new ToolStripMenuItem("Cats on screen");
            foreach (var kind in lib.Kinds)
            {
                var k = kind;
                bool on = cats.ContainsKey(k.Key);
                var it = new ToolStripMenuItem(k.Name) { Checked = on, Enabled = !(on && cats.Count == 1) };
                it.Click += (s, e) => Later(() => { if (cats.ContainsKey(k.Key)) RemoveCat(k.Key); else AddCat(k, true); });
                who.DropDownItems.Add(it);
            }
            who.DropDownItems.Add(new ToolStripSeparator());
            who.DropDownItems.Add("Open cats folder…", null, (s, e) => OpenFolder());
            if (lib.Problems.Count > 0)
            {
                var bad = new ToolStripMenuItem("Couldn't use " + lib.Problems.Count + (lib.Problems.Count == 1 ? " file" : " files"));
                foreach (var p in lib.Problems) bad.DropDownItems.Add(new ToolStripMenuItem(p) { Enabled = false });
                who.DropDownItems.Add(bad);
            }
            m.Items.Add(who);

            var size = new ToolStripMenuItem("Size");
            for (int i = 0; i < Settings.SizeNames.Length; i++)
            {
                int idx = i;
                size.DropDownItems.Add(new ToolStripMenuItem(Settings.SizeNames[i], null, (s, e) => SetSize(idx)) { Checked = idx == S.SizeIndex });
            }
            m.Items.Add(size);

            var energy = new ToolStripMenuItem("Energy level");
            for (int i = 0; i < Settings.ActivityNames.Length; i++)
            {
                int idx = i;
                energy.DropDownItems.Add(new ToolStripMenuItem(Settings.ActivityNames[i], null, (s, e) => SetEnergy(idx)) { Checked = idx == S.ActivityIndex });
            }
            m.Items.Add(energy);
            m.Items.Add(new ToolStripSeparator());

            m.Items.Add(Toggle("Chase mouse cursor", S.ChaseMouse, v => S.ChaseMouse = v));
            m.Items.Add(Toggle("Climb on windows", S.ClimbWindows, v => S.ClimbWindows = v));
            m.Items.Add(Toggle("Speech bubbles && hearts", S.ShowBubbles, v => S.ShowBubbles = v));
            m.Items.Add(Toggle("Hide during fullscreen apps", S.HideInFullscreen, v => S.HideInFullscreen = v));
            var startup = new ToolStripMenuItem("Start with Windows") { Checked = Settings.StartWithWindows };
            startup.Click += (s, e) => { Settings.StartWithWindows = !Settings.StartWithWindows; NotifyChanged(); };
            m.Items.Add(startup);
            m.Items.Add(new ToolStripSeparator());

            string them = cats.Count > 1 ? "the cats" : "the cat";
            m.Items.Add(Hidden ? "Show " + them + " now" : "Hide " + them + " for 15 minutes", null, (s, e) =>
            {
                if (Hidden) ShowNow(); else hideUntil = Now + 15 * 60;
            });
            m.Items.Add("About Desktop Cats…", null, (s, e) => Later(ShowAbout));
            m.Items.Add("Exit", null, (s, e) => Later(Exit));
        }

        ToolStripMenuItem Toggle(string text, bool value, Action<bool> set)
        {
            var it = new ToolStripMenuItem(text) { Checked = value };
            it.Click += (s, e) => { set(!value); S.Save(); NotifyChanged(); };
            return it;
        }

        public void ShowNow() { hideUntil = 0; }
        public void HideForAWhile() { hideUntil = Now + 15 * 60; }

        /// <summary>Runs an action after the current menu click has finished (a cat's own menu may close its window).</summary>
        static void Later(Action a)
        {
            var t = new Timer { Interval = 1 };
            t.Tick += (s, e) => { t.Stop(); t.Dispose(); a(); };
            t.Start();
        }

        public void SetSize(int idx)
        {
            if (idx == S.SizeIndex) return;
            S.SizeIndex = idx;
            S.Save();
            NotifyChanged();
            foreach (var f in cats.Values) if (f.Cat.Duo != null) f.Cat.Duo.Cancel(null);
            lib.Build(Unit);
            foreach (var f in cats.Values) f.Rebuild();
        }

        void Exit()
        {
            tray.Visible = false;
            if (settingsForm != null && !settingsForm.IsDisposed) settingsForm.Close();
            if (watcher != null) watcher.EnableRaisingEvents = false;
            reloadTimer.Stop();
            foreach (var f in cats.Values.ToList()) { f.Close(); f.Dispose(); }
            cats.Clear();
            ExitThread();
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing)
            {
                tray.Visible = false;
                tray.Dispose();
                trayMenu.Dispose();
                if (watcher != null) watcher.Dispose();
                reloadTimer.Dispose();
            }
            base.Dispose(disposing);
        }
    }
}
