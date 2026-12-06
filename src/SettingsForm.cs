using System;
using System.Collections.Generic;
using System.Drawing;
using System.Windows.Forms;

namespace DesktopCat
{
    /// <summary>
    /// The settings window (tray menu → Settings…): how often the cats do each activity and interaction,
    /// plus everything from the right-click menu. Changes apply right away.
    /// </summary>
    internal sealed class SettingsForm : Form
    {
        static readonly Color Back = Color.FromArgb(250, 246, 252);
        static readonly Color Accent = Color.FromArgb(120, 90, 150);
        static readonly Color Muted = Color.FromArgb(130, 120, 140);

        readonly CatApp app;
        readonly Settings S;
        readonly float k;              // DPI scale for fixed sizes
        readonly ToolTip tips = new ToolTip { AutoPopDelay = 15000, InitialDelay = 300 };
        readonly Timer saveTimer = new Timer { Interval = 600 };
        bool updating;
        Icon ownIcon;

        TabControl tabs;
        MixPanel solo, duo;
        ComboBox soloCat, duoCat;
        string mixCat;                 // the cat whose mix the sliders show
        FlowLayoutPanel catList;
        Label problems;
        ComboBox size, energy;
        CheckBox chase, climb, bubbles, fullscreen, startup;
        Button hide;

        public SettingsForm(CatApp app)
        {
            this.app = app;
            S = app.S;
            k = (float)app.Dpi;

            Text = "Desktop Cats - Settings";
            Font = new Font("Segoe UI", 9f);
            BackColor = Back;
            FormBorderStyle = FormBorderStyle.FixedSingle;
            MaximizeBox = false;
            StartPosition = FormStartPosition.CenterScreen;
            ShowInTaskbar = true;
            ClientSize = new Size(Px(600), Px(740));
            Padding = new Padding(S10);
            if (app.AppIcon != null) { ownIcon = (Icon)app.AppIcon.Clone(); Icon = ownIcon; }

            tabs = new TabControl { Dock = DockStyle.Fill };
            tabs.TabPages.Add(ActivitiesPage());
            tabs.TabPages.Add(InteractionsPage());
            tabs.TabPages.Add(GeneralPage());

            var bottom = new Panel { Dock = DockStyle.Bottom, Height = Px(42) };
            var close = new Button { Text = "Close", AutoSize = true, MinimumSize = new Size(Px(80), 0) };
            close.Click += (s, e) => Close();
            CancelButton = close;
            var note = new Label { Text = "Changes apply right away.", AutoSize = true, ForeColor = Muted };
            bottom.Controls.Add(note);
            bottom.Controls.Add(close);
            bottom.Layout += (s, e) =>
            {
                close.Location = new Point(bottom.ClientSize.Width - close.Width, bottom.ClientSize.Height - close.Height);
                note.Location = new Point(0, close.Top + (close.Height - note.Height) / 2);
            };
            Controls.Add(tabs);    // fills what the bottom bar leaves
            Controls.Add(bottom);

            saveTimer.Tick += (s, e) => { saveTimer.Stop(); app.SettingsEdited(); };
            app.Changed += OnAppChanged;
            RefreshAll();
        }

        int S10 { get { return Px(10); } }
        int Px(double v) { return (int)Math.Round(v * k); }

        void OnAppChanged() { if (!updating && !IsDisposed) RefreshAll(); }

        /// <summary>Saves a moment after the last change (sliders send many changes while dragging).</summary>
        void Edited()
        {
            saveTimer.Stop();
            saveTimer.Start();
        }

        protected override void OnFormClosed(FormClosedEventArgs e)
        {
            app.Changed -= OnAppChanged;
            if (saveTimer.Enabled) { saveTimer.Stop(); app.SettingsEdited(); }
            saveTimer.Dispose();
            tips.Dispose();
            base.OnFormClosed(e);
            if (ownIcon != null) ownIcon.Dispose();
        }

        // =====================================================================
        // Pages
        // =====================================================================
        TabPage Page(string title, out FlowLayoutPanel body)
        {
            var page = new TabPage(title) { BackColor = Back, Padding = new Padding(S10), AutoScroll = true };
            body = new FlowLayoutPanel { FlowDirection = FlowDirection.TopDown, WrapContents = false, AutoSize = true, Dock = DockStyle.Top };
            page.Controls.Add(body);
            return page;
        }

        Label Intro(string text)
        {
            return new Label { Text = text, AutoSize = true, MaximumSize = new Size(Px(510), 0), ForeColor = Muted, Margin = new Padding(0, 0, 0, S10) };
        }

        TabPage ActivitiesPage()
        {
            FlowLayoutPanel body;
            var page = Page("Activities", out body);
            body.Controls.Add(Intro("How often a cat chooses each activity when it decides what to do next. " +
                "Each cat has its own mix. The shares always add up to 100%: move one slider and the others make room in proportion. " +
                "Cats still follow their moods, so a tired cat naps a bit more and an idle mouse makes them sleepy."));
            body.Controls.Add(CatPicker(true, out soloCat));
            solo = new MixPanel(this, Mix.Solo);
            body.Controls.Add(solo);
            return page;
        }

        TabPage InteractionsPage()
        {
            FlowLayoutPanel body;
            var page = Page("Interactions", out body);
            body.Controls.Add(Intro("When this cat starts an interaction with another cat, which kind it picks. The shares always add up to 100%. " +
                "How often it meets up with others at all is \"Time with other cats\" on the Activities tab. " +
                "Only kinds the two cats have interaction sheets for are used."));
            body.Controls.Add(CatPicker(false, out duoCat));
            duo = new MixPanel(this, Mix.Duo);
            body.Controls.Add(duo);
            return page;
        }

        /// <summary>"Cat: [Maple v] [Use for all cats]" above a mix.</summary>
        Control CatPicker(bool isSolo, out ComboBox combo)
        {
            var row = new FlowLayoutPanel { FlowDirection = FlowDirection.LeftToRight, WrapContents = false, AutoSize = true, Margin = new Padding(0, 0, 0, Px(6)) };
            row.Controls.Add(new Label { Text = "Cat:", AutoSize = true, Anchor = AnchorStyles.Left, Margin = new Padding(0, Px(6), Px(4), 0) });
            var c = new ComboBox { DropDownStyle = ComboBoxStyle.DropDownList, Width = Px(170) };
            c.SelectedIndexChanged += (s, e) =>
            {
                if (updating || c.SelectedIndex < 0) return;
                mixCat = app.Kinds[c.SelectedIndex].Key;
                ShowMixes();
            };
            row.Controls.Add(c);
            var all = new Button { Text = "Use for all cats", AutoSize = true, Margin = new Padding(Px(8), 0, 0, 0) };
            tips.SetToolTip(all, isSolo ? "Give every cat (and cats you add later) this activity mix."
                                        : "Give every cat (and cats you add later) this interaction mix.");
            all.Click += (s, e) =>
            {
                if (mixCat == null) return;
                var from = S.MixFor(mixCat);
                double[] src = isSolo ? from.Solo : from.Duo;
                var targets = new List<Settings.CatMix> { S.NewCatMix };
                foreach (var kind in app.Kinds) targets.Add(S.MixFor(kind.Key));
                foreach (var m in targets)
                    if (m != from) Array.Copy(src, isSolo ? m.Solo : m.Duo, src.Length);
                Edited();
            };
            row.Controls.Add(all);
            combo = c;
            return row;
        }

        /// <summary>Points both slider tabs at the chosen cat's mix.</summary>
        void ShowMixes()
        {
            bool was = updating;
            updating = true;
            int idx = -1;
            for (int i = 0; i < app.Kinds.Count; i++) if (app.Kinds[i].Key == mixCat) idx = i;
            soloCat.SelectedIndex = duoCat.SelectedIndex = idx;
            updating = was;
            if (mixCat == null) return;
            var m = S.MixFor(mixCat);
            solo.Bind(m.Solo);
            duo.Bind(m.Duo);
        }

        TabPage GeneralPage()
        {
            FlowLayoutPanel body;
            var page = Page("Cats & app", out body);

            // cats on screen
            var catsBox = Group("Cats on screen");
            var cb = (FlowLayoutPanel)catsBox.Controls[0];
            catList = new FlowLayoutPanel { FlowDirection = FlowDirection.LeftToRight, WrapContents = true, AutoSize = true, MaximumSize = new Size(Px(500), 0) };
            cb.Controls.Add(catList);
            var folder = new Button { Text = "Open cats folder…", AutoSize = true, Margin = new Padding(0, Px(6), 0, 0) };
            folder.Click += (s, e) => app.OpenFolder();
            cb.Controls.Add(folder);
            cb.Controls.Add(new Label { Text = "Drop sprite sheets into this folder to add cats. The file name becomes the cat's name.", AutoSize = true, MaximumSize = new Size(Px(500), 0), ForeColor = Muted });
            problems = new Label { AutoSize = true, MaximumSize = new Size(Px(500), 0), ForeColor = Color.FromArgb(180, 80, 80), Visible = false };
            cb.Controls.Add(problems);
            body.Controls.Add(catsBox);

            // size & energy
            var look = Group("Size and energy");
            var lb = (FlowLayoutPanel)look.Controls[0];
            size = Combo(Settings.SizeNames);
            size.SelectedIndexChanged += (s, e) => { if (!updating) { updating = true; app.SetSize(size.SelectedIndex); updating = false; } };
            energy = Combo(Settings.ActivityNames);
            energy.SelectedIndexChanged += (s, e) => { if (!updating) { updating = true; app.SetEnergy(energy.SelectedIndex); updating = false; } };
            var grid = new TableLayoutPanel { ColumnCount = 2, AutoSize = true };
            grid.Controls.Add(new Label { Text = "Size", AutoSize = true, Anchor = AnchorStyles.Left }, 0, 0);
            grid.Controls.Add(size, 1, 0);
            grid.Controls.Add(new Label { Text = "Energy level", AutoSize = true, Anchor = AnchorStyles.Left }, 0, 1);
            grid.Controls.Add(energy, 1, 1);
            lb.Controls.Add(grid);
            lb.Controls.Add(new Label { Text = "Energy speeds everything up or slows it down. Each cat also has its own temperament.", AutoSize = true, MaximumSize = new Size(Px(500), 0), ForeColor = Muted });
            body.Controls.Add(look);

            // behaviour toggles
            var opts = Group("Options");
            var ob = (FlowLayoutPanel)opts.Controls[0];
            chase = Check(ob, "Chase the mouse cursor", v => S.ChaseMouse = v);
            climb = Check(ob, "Climb on windows", v => S.ClimbWindows = v);
            bubbles = Check(ob, "Speech bubbles and hearts", v => S.ShowBubbles = v);
            fullscreen = Check(ob, "Hide during fullscreen apps (games, videos)", v => S.HideInFullscreen = v);
            startup = new CheckBox { Text = "Start with Windows", AutoSize = true };
            startup.CheckedChanged += (s, e) => { if (!updating) { Settings.StartWithWindows = startup.Checked; } };
            ob.Controls.Add(startup);
            hide = new Button { AutoSize = true, Margin = new Padding(0, Px(6), 0, 0) };
            hide.Click += (s, e) => { if (app.Hidden) app.ShowNow(); else app.HideForAWhile(); RefreshAll(); };
            ob.Controls.Add(hide);
            body.Controls.Add(opts);
            return page;
        }

        GroupBox Group(string title)
        {
            var g = new GroupBox { Text = title, AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink, Padding = new Padding(S10, Px(6), S10, Px(8)), Margin = new Padding(0, 0, 0, S10), MinimumSize = new Size(Px(520), 0) };
            g.Controls.Add(new FlowLayoutPanel { FlowDirection = FlowDirection.TopDown, WrapContents = false, AutoSize = true, Dock = DockStyle.Fill });
            return g;
        }

        ComboBox Combo(string[] items)
        {
            var c = new ComboBox { DropDownStyle = ComboBoxStyle.DropDownList, Width = Px(140) };
            c.Items.AddRange(items);
            return c;
        }

        CheckBox Check(FlowLayoutPanel host, string text, Action<bool> set)
        {
            var c = new CheckBox { Text = text, AutoSize = true };
            c.CheckedChanged += (s, e) =>
            {
                if (updating) return;
                set(c.Checked);
                updating = true; app.SettingsEdited(); updating = false;
                solo.UpdateNotes();
            };
            host.Controls.Add(c);
            return c;
        }

        /// <summary>
        /// Developer aid (--settings-shot DIR): saves pictures of this window's own pixels (not the screen),
        /// before and after setting napping to 80%, then puts the mix back.
        /// </summary>
        public void SaveShots(string dir)
        {
            System.IO.Directory.CreateDirectory(dir);
            double[] live = S.MixFor(mixCat).Solo;
            double[] keep = (double[])live.Clone();
            Action<string> shot = name =>
            {
                Application.DoEvents();
                using (var b = new Bitmap(Width, Height))
                {
                    DrawToBitmap(b, new Rectangle(0, 0, Width, Height));
                    b.Save(System.IO.Path.Combine(dir, name + ".png"), System.Drawing.Imaging.ImageFormat.Png);
                }
            };
            for (int i = 0; i < tabs.TabCount; i++) { tabs.SelectedIndex = i; shot("tab" + i); }
            tabs.SelectedIndex = 0;
            solo.SetForTest(Mix.Sleep, 80);
            shot("sleep80");
            System.IO.File.WriteAllText(System.IO.Path.Combine(dir, "sleep80.txt"), string.Join(" ", Array.ConvertAll(live, v => v.ToString("0.00"))));
            Array.Copy(keep, live, keep.Length);
            app.SettingsEdited();
        }

        // =====================================================================
        void RefreshAll()
        {
            updating = true;
            try
            {
                // the cat picker: keep the chosen cat if it is still around, otherwise one that is on screen
                var names = new List<string>();
                foreach (var kind in app.Kinds) names.Add(kind.Name);
                foreach (var c in new[] { soloCat, duoCat })
                {
                    c.Items.Clear();
                    c.Items.AddRange(names.ToArray());
                }
                bool known = false;
                foreach (var kind in app.Kinds) if (kind.Key == mixCat) known = true;
                if (!known)
                {
                    mixCat = null;
                    foreach (var kind in app.Kinds) if (mixCat == null && app.IsOut(kind)) mixCat = kind.Key;
                    if (mixCat == null && app.Kinds.Count > 0) mixCat = app.Kinds[0].Key;
                }
                ShowMixes();

                catList.SuspendLayout();
                catList.Controls.Clear();
                foreach (var kind in app.Kinds)
                {
                    var kk = kind;
                    bool on = app.IsOut(kk);
                    var c = new CheckBox { Text = kk.Name.Replace("&", "&&"), Checked = on, AutoSize = true, Enabled = !(on && app.CatsOut == 1) };
                    c.CheckedChanged += (s, e) => { if (!updating) app.SetCatOut(kk, c.Checked); };
                    catList.Controls.Add(c);
                }
                catList.ResumeLayout();
                var bad = CatLibrary.Current != null ? CatLibrary.Current.Problems : new List<string>();
                problems.Visible = bad.Count > 0;
                problems.Text = bad.Count > 0 ? "Couldn't use: " + string.Join("; ", bad) : "";

                size.SelectedIndex = S.SizeIndex;
                energy.SelectedIndex = S.ActivityIndex;
                chase.Checked = S.ChaseMouse;
                climb.Checked = S.ClimbWindows;
                bubbles.Checked = S.ShowBubbles;
                fullscreen.Checked = S.HideInFullscreen;
                startup.Checked = Settings.StartWithWindows;
                hide.Text = app.Hidden ? "Show the cats now" : "Hide the cats for 15 minutes";
                solo.UpdateNotes();
            }
            finally { updating = false; }
        }

        // =====================================================================
        /// <summary>A column of linked sliders whose percentages always add up to 100.</summary>
        sealed class MixPanel : TableLayoutPanel
        {
            readonly SettingsForm f;
            readonly Mix.Item[] items;
            double[] mix;            // the live array in Settings (one cat's mix): the cat sees changes immediately
            readonly Label[] names, values;
            readonly TrackBar[] bars;
            bool busy;

            public MixPanel(SettingsForm form, Mix.Item[] items)
            {
                f = form; this.items = items; mix = Mix.Defaults(items);
                ColumnCount = 3;
                AutoSize = true;
                ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, f.Px(170)));
                ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, f.Px(280)));
                ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, f.Px(50)));
                names = new Label[items.Length];
                values = new Label[items.Length];
                bars = new TrackBar[items.Length];
                for (int i = 0; i < items.Length; i++)
                {
                    int idx = i;
                    names[i] = new Label { Text = items[i].Name, AutoSize = true, Anchor = AnchorStyles.Left };
                    bars[i] = new TrackBar
                    {
                        Minimum = 0, Maximum = 100, TickFrequency = 10, SmallChange = 1, LargeChange = 5,
                        AutoSize = false, Height = f.Px(30), Dock = DockStyle.Fill, TickStyle = TickStyle.None, BackColor = Back,
                    };
                    bars[i].ValueChanged += (s, e) => Moved(idx);
                    values[i] = new Label { AutoSize = true, Anchor = AnchorStyles.Right, Font = new Font(f.Font, FontStyle.Bold), ForeColor = Accent };
                    f.tips.SetToolTip(names[i], items[i].Hint);
                    f.tips.SetToolTip(bars[i], items[i].Hint);
                    Controls.Add(names[i], 0, i);
                    Controls.Add(bars[i], 1, i);
                    Controls.Add(values[i], 2, i);
                }
                var reset = new Button { Text = "Reset to defaults", AutoSize = true, Margin = new Padding(0, f.Px(8), 0, 0) };
                reset.Click += (s, e) =>
                {
                    double[] d = Mix.Defaults(items);
                    Array.Copy(d, mix, d.Length);
                    Load();
                    f.Edited();
                };
                Controls.Add(reset, 0, items.Length);
                SetColumnSpan(reset, 2);
            }

            /// <summary>Shows (and edits) another cat's mix.</summary>
            public void Bind(double[] m) { mix = m; Load(); }

            void Moved(int i)
            {
                if (busy || f.updating) return;
                // the slider sets this share; the others make room in proportion
                Mix.Set(mix, i, bars[i].Value);
                Load(i);
                f.Edited();
            }

            /// <summary>Shows the mix (except the slider being dragged, which already shows its value).</summary>
            public void Load(int skip = -1)
            {
                busy = true;
                int[] r = Mix.Rounded(mix);
                for (int i = 0; i < items.Length; i++)
                {
                    if (i != skip) bars[i].Value = Math.Max(0, Math.Min(100, r[i]));
                    values[i].Text = r[i] + "%";
                }
                busy = false;
            }

            public void SetForTest(int i, int value) { bars[i].Value = value; }

            /// <summary>Marks activities that are switched off elsewhere (climbing, cursor chasing).</summary>
            public void UpdateNotes()
            {
                if (items != Mix.Solo) return;
                Note(Mix.Climb, f.S.ClimbWindows, "Climbing on windows is switched off (Cats & app tab).");
                Note(Mix.Chase, f.S.ChaseMouse, "Chasing the cursor is switched off (Cats & app tab).");
            }

            void Note(int i, bool on, string offHint)
            {
                names[i].ForeColor = on ? SystemColors.ControlText : Muted;
                names[i].Text = items[i].Name + (on ? "" : " (off)");
                f.tips.SetToolTip(names[i], on ? items[i].Hint : offHint);
            }
        }
    }
}
