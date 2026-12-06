using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Drawing.Text;
using System.Windows.Forms;

namespace DesktopCat
{
    /// <summary>
    /// Invisible host window: a borderless, per-pixel-alpha layered window that is always on top,
    /// never takes focus, has no taskbar button and lets clicks fall through transparent pixels.
    /// </summary>
    internal sealed class CatForm : Form
    {
        readonly CatApp app;
        readonly Settings S;
        Sprites sprites;
        readonly Cat cat;
        readonly Timer timer;
        readonly ContextMenuStrip menu;

        public CatKind Kind { get; private set; }

        /// <summary>Developer aid (--snapshot DIR): periodically saves this window's own pixels (never the screen).</summary>
        public static string SnapshotDir;
        double lastSnap;
        int snapNo;
        public Cat Cat { get { return cat; } }
        public Sprites Sprites { get { return sprites; } }

        // layered-window back buffer (a DIB that GDI+ draws into directly)
        IntPtr memDC, dib, oldBmp, bits;
        Bitmap canvas;
        int cw, ch;

        double last, checkT, topmostT, alpha;
        bool fullscreenHidden, presentedHidden;
        int lastSig = int.MinValue, lastLeft = int.MinValue, lastTop = int.MinValue;
        byte lastAlpha;

        // mouse
        bool pressed, dragging;
        Point downPt, lastHover;
        double grabDX, grabDY, lastHoverT;
        readonly List<KeyValuePair<double, Point>> dragSamples = new List<KeyValuePair<double, Point>>();

        public CatForm(CatApp app, CatKind kind)
        {
            FormBorderStyle = FormBorderStyle.None;
            ShowInTaskbar = false;
            StartPosition = FormStartPosition.Manual;
            Location = new Point(-32000, -32000);
            Size = new Size(1, 1);
            Text = "Desktop Cat - " + kind.Name;

            this.app = app;
            Kind = kind;
            S = app.S;
            sprites = new Sprites(kind.Sheet, app.Unit);
            cat = new Cat(S, sprites, kind);

            menu = new ContextMenuStrip { ShowCheckMargin = true, ShowImageMargin = false };
            menu.Opening += (s, e) => { app.PopulateMenu(menu, this); e.Cancel = false; };
            menu.Closed += (s, e) => CatApp.MenuOpen = false;

            timer = new Timer { Interval = 15 };
            timer.Tick += (s, e) => OnTick();
        }

        public static double GetDpiScale()
        {
            IntPtr dc = Native.GetDC(IntPtr.Zero);
            try { return Math.Max(1.0, Native.GetDeviceCaps(dc, 88 /* LOGPIXELSX */) / 96.0); }
            finally { Native.ReleaseDC(IntPtr.Zero, dc); }
        }

        protected override CreateParams CreateParams
        {
            get
            {
                var cp = base.CreateParams;
                cp.ExStyle |= Native.WS_EX_LAYERED | Native.WS_EX_TOOLWINDOW | Native.WS_EX_TOPMOST | Native.WS_EX_NOACTIVATE;
                cp.ExStyle &= ~Native.WS_EX_APPWINDOW;
                return cp;
            }
        }

        protected override bool ShowWithoutActivation { get { return true; } }

        protected override void WndProc(ref Message m)
        {
            if (m.Msg == Native.WM_MOUSEACTIVATE) { m.Result = (IntPtr)Native.MA_NOACTIVATE; return; }
            base.WndProc(ref m);
        }

        protected override void OnPaintBackground(PaintEventArgs e) { }
        protected override void OnPaint(PaintEventArgs e) { }

        protected override void OnHandleCreated(EventArgs e)
        {
            base.OnHandleCreated(e);
            World.OwnHandles.Add(Handle);
        }

        protected override void OnLoad(EventArgs e)
        {
            base.OnLoad(e);
            CreateCanvas();
            cat.Spawn(Screen.FromPoint(Cursor.Position).WorkingArea);
            alpha = 0;
            last = app.Now;
            timer.Start();
        }

        // =====================================================================
        // Main loop
        // =====================================================================
        void OnTick()
        {
            double now = app.Now;
            double dt = Math.Min(0.05, now - last);
            last = now;

            checkT += dt;
            if (checkT > 0.5)
            {
                checkT = 0;
                fullscreenHidden = S.HideInFullscreen && World.FullscreenAppOn(cat.X, cat.Y);
            }
            bool hidden = fullscreenHidden || app.Hidden;
            alpha = hidden ? Math.Max(0, alpha - dt * 4) : Math.Min(1, alpha + dt * 4);

            if (hidden && alpha <= 0)
            {
                if (!presentedHidden) { Present(); presentedHidden = true; }
                timer.Interval = 250;
                return;
            }
            presentedHidden = false;

            if (!hidden) cat.Update(dt, Cursor.Position);

            int sig = Signature();
            bool moved = WindowLeft != lastLeft || WindowTop != lastTop;
            byte a = (byte)Math.Round(alpha * 255);
            if (sig != lastSig || cat.HasEffects) { Render(); lastSig = sig; Present(); }
            else if (moved || a != lastAlpha) Present();

            if (SnapshotDir != null && now - lastSnap >= 0.25)
            {
                lastSnap = now;
                try
                {
                    System.IO.Directory.CreateDirectory(SnapshotDir);
                    using (var copy = new Bitmap(canvas))
                        copy.Save(System.IO.Path.Combine(SnapshotDir, string.Format("{0:D5}_{1}_{2}_{3}.png",
                            snapNo++, Kind.Key, WindowLeft, WindowTop)), ImageFormat.Png);
                }
                catch { }
            }

            topmostT += dt;
            if (topmostT > 1.5 && !CatApp.MenuOpen && !pressed)
            {
                topmostT = 0;
                // stay above other topmost windows, including the taskbar the cat sleeps on
                Native.SetWindowPos(Handle, Native.HWND_TOPMOST, 0, 0, 0, 0,
                    Native.SWP_NOMOVE | Native.SWP_NOSIZE | Native.SWP_NOACTIVATE | Native.SWP_NOOWNERZORDER);
            }

            bool calm = !cat.Busy && (cat.Current is SleepStep || cat.Current is SitStep) && cat.Particles.Count == 0;
            timer.Interval = calm ? 33 : 15;
        }

        int Signature()
        {
            unchecked
            {
                int h = cat.Row * 31 + cat.Col;
                h = h * 31 + (cat.FaceLeft ? 1 : 0);
                h = h * 31 + (int)Math.Round(cat.Wiggle);
                return h;
            }
        }

        /// <summary>The window is centred on the cat, or on the pair while it shows a two-cat animation.</summary>
        double AnchorX { get { return cat.DuoView != null ? cat.DuoView.AnchorX : cat.X; } }
        int WindowLeft { get { return (int)Math.Round(AnchorX - cw / 2.0); } }
        int WindowTop { get { return (int)Math.Round(cat.Y - (ch - sprites.PadBottomScaled)); } }

        // =====================================================================
        // Rendering
        // =====================================================================
        void CreateCanvas()
        {
            FreeCanvas();
            var lib = CatLibrary.Current;
            cw = (int)Math.Round(Math.Max(sprites.FrameW, sprites.W) * 1.8);
            ch = (int)Math.Round(Math.Max(sprites.FrameH, sprites.H) * 1.7);
            if (lib != null)
            {
                // room for a two-cat scene
                cw = Math.Max(cw, (int)Math.Round(lib.MaxDuoW * 1.08));
                ch = Math.Max(ch, (int)Math.Round(lib.MaxDuoH * 1.3));
            }
            var bi = new Native.BITMAPINFOHEADER
            {
                biSize = 40, biWidth = cw, biHeight = -ch, biPlanes = 1, biBitCount = 32,
            };
            IntPtr screen = Native.GetDC(IntPtr.Zero);
            memDC = Native.CreateCompatibleDC(screen);
            Native.ReleaseDC(IntPtr.Zero, screen);
            dib = Native.CreateDIBSection(memDC, ref bi, 0, out bits, IntPtr.Zero, 0);
            oldBmp = Native.SelectObject(memDC, dib);
            canvas = new Bitmap(cw, ch, cw * 4, PixelFormat.Format32bppPArgb, bits);
            lastSig = int.MinValue;
        }

        void FreeCanvas()
        {
            if (canvas != null) { canvas.Dispose(); canvas = null; }
            if (memDC != IntPtr.Zero)
            {
                Native.SelectObject(memDC, oldBmp);
                Native.DeleteObject(dib);
                Native.DeleteDC(memDC);
                memDC = IntPtr.Zero;
            }
        }

        void Render()
        {
            using (var g = Graphics.FromImage(canvas))
            {
                g.Clear(Color.Transparent);
                g.CompositingMode = CompositingMode.SourceOver;
                g.InterpolationMode = InterpolationMode.NearestNeighbor;
                g.PixelOffsetMode = PixelOffsetMode.Half;

                int offset = (int)Math.Round(cat.X - AnchorX);
                int sx = (cw - sprites.FrameW) / 2 + offset + (int)Math.Round(cat.Wiggle);
                int sy = ch - sprites.FrameH;
                int feet = ch - sprites.PadBottomScaled;
                // the cat's own sprite; it fades out while it is part of a two-cat scene
                double solo = cat.SoloAlpha;
                if (solo > 0.001)
                {
                    if (cat.Fade < 1)
                    {
                        double f = cat.Fade;
                        DrawSprite(g, sprites.Get(cat.PrevRow, cat.PrevCol, cat.PrevFaceLeft), sx, sy, solo * Math.Min(1, 2 * (1 - f)));
                        DrawSprite(g, sprites.Get(cat.Row, cat.Col, cat.FaceLeft), sx, sy, solo * Math.Min(1, 2 * f));
                    }
                    else DrawSprite(g, sprites.Get(cat.Row, cat.Col, cat.FaceLeft), sx, sy, solo);
                }
                if (cat.Bowl > 0) DrawBowl(g, cw / 2f + offset + (float)cat.BowlDX, feet, cat.Bowl);

                // the shared two-cat scene, drawn by the left cat's window
                DuoView v = cat.DuoView;
                if (v != null && v.Frame != null)
                {
                    double duo = Math.Min(1, 3 * v.Mix); // the scene is solid early, the singles fade evenly under it
                    int dx = (cw - v.Frame.Width) / 2, dy = feet - (v.Frame.Height - v.Pad);
                    if (v.Prev != null && v.PrevFade < 1)
                    {
                        DrawSprite(g, v.Prev, dx, dy, duo * Math.Min(1, 2 * (1 - v.PrevFade)));
                        DrawSprite(g, v.Frame, dx, dy, duo * Math.Min(1, 2 * v.PrevFade));
                    }
                    else DrawSprite(g, v.Frame, dx, dy, duo);
                }

                if (cat.Particles.Count > 0 || cat.Bubble != null)
                {
                    g.SmoothingMode = SmoothingMode.AntiAlias;
                    g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                    g.TextRenderingHint = TextRenderingHint.AntiAlias;
                    float fx = cw / 2f + offset, fy = ch - sprites.PadBottomScaled;
                    foreach (var p in cat.Particles) DrawParticle(g, p, fx, fy);
                    if (cat.Bubble != null) DrawBubble(g, fx, fy);
                }
            }
        }

        /// <summary>A little food bowl standing on the floor at x.</summary>
        void DrawBowl(Graphics g, float x, float floor, double alpha)
        {
            int a = (int)(255 * Math.Min(1, alpha));
            float w = (float)(sprites.W * 0.26), h = w * 0.36f;
            var smooth = g.SmoothingMode;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            using (var body = new GraphicsPath())
            {
                body.AddLine(x - w / 2, floor - h, x + w / 2, floor - h);
                body.AddLine(x + w / 2, floor - h, x + w * 0.36f, floor);
                body.AddLine(x + w * 0.36f, floor, x - w * 0.36f, floor);
                body.CloseFigure();
                using (var fill = new SolidBrush(Color.FromArgb(a, 236, 150, 186)))
                using (var pen = new Pen(Color.FromArgb(a, 176, 98, 140), Math.Max(1f, w * 0.03f)))
                {
                    g.FillPath(fill, body);
                    g.DrawPath(pen, body);
                }
            }
            using (var food = new SolidBrush(Color.FromArgb(a, 160, 104, 60)))
                g.FillEllipse(food, x - w * 0.42f, floor - h * 1.32f, w * 0.84f, h * 0.62f);
            using (var rim = new Pen(Color.FromArgb(a, 255, 214, 230), Math.Max(1f, w * 0.05f)))
                g.DrawLine(rim, x - w / 2, floor - h, x + w / 2, floor - h);
            g.SmoothingMode = smooth;
        }

        static void DrawSprite(Graphics g, Bitmap b, int x, int y, double a)
        {
            var dest = new Rectangle(x, y, b.Width, b.Height);
            if (a >= 0.999) { g.DrawImage(b, dest, 0, 0, b.Width, b.Height, GraphicsUnit.Pixel); return; }
            if (a <= 0.001) return;
            using (var ia = new ImageAttributes())
            {
                ia.SetColorMatrix(new ColorMatrix { Matrix33 = (float)a });
                g.DrawImage(b, dest, 0, 0, b.Width, b.Height, GraphicsUnit.Pixel, ia);
            }
        }

        void DrawParticle(Graphics g, Particle p, float fx, float fy)
        {
            float x = fx + (float)p.X, y = fy + (float)p.Y, s = (float)p.Size;
            double t = p.Life / p.MaxLife;
            int a = (int)(255 * Math.Min(1, Math.Min(t * 6, (1 - t) * 2.5)));
            if (a <= 0) return;
            switch (p.Kind)
            {
                case ParticleKind.Heart:
                {
                    float pulse = 1 + 0.12f * (float)Math.Sin(p.Life * 9 + p.Phase);
                    using (var path = HeartPath(x, y, s * pulse))
                    using (var fill = new SolidBrush(Color.FromArgb(a, 255, 112, 160)))
                    using (var pen = new Pen(Color.FromArgb(a, 255, 255, 255), Math.Max(1f, s * 0.18f)))
                    {
                        g.DrawPath(pen, path);
                        g.FillPath(fill, path);
                    }
                    break;
                }
                case ParticleKind.Z:
                {
                    float size = s * (0.7f + 0.6f * (float)t);
                    using (var path = new GraphicsPath())
                    {
                        path.AddString("z", FontFamily.GenericSansSerif, (int)FontStyle.Bold, size * 1.6f, new PointF(x - size * 0.5f, y - size), StringFormat.GenericDefault);
                        using (var pen = new Pen(Color.FromArgb(a, 255, 255, 255), Math.Max(1.5f, size * 0.22f)) { LineJoin = LineJoin.Round })
                        using (var fill = new SolidBrush(Color.FromArgb(a, 140, 120, 200)))
                        {
                            g.DrawPath(pen, path);
                            g.FillPath(fill, path);
                        }
                    }
                    break;
                }
                default:
                    using (var fill = new SolidBrush(Color.FromArgb(a, 255, 214, 90)))
                        g.FillEllipse(fill, x - s / 2, y - s / 2, s, s);
                    break;
            }
        }

        static GraphicsPath HeartPath(float cx, float cy, float s)
        {
            var p = new GraphicsPath();
            p.AddBezier(cx, cy + s * 0.55f, cx - s * 1.1f, cy - s * 0.15f, cx - s * 0.55f, cy - s * 0.95f, cx, cy - s * 0.4f);
            p.AddBezier(cx, cy - s * 0.4f, cx + s * 0.55f, cy - s * 0.95f, cx + s * 1.1f, cy - s * 0.15f, cx, cy + s * 0.55f);
            p.CloseFigure();
            return p;
        }

        void DrawBubble(Graphics g, float fx, float fy)
        {
            double t = cat.BubbleT, d = cat.BubbleDur;
            double k = Math.Min(1, Math.Min(t / 0.12, (d - t) / 0.3));
            if (k <= 0) return;
            int a = (int)(255 * k);
            float pop = (float)(0.85 + 0.15 * Math.Min(1, t / 0.12));
            float fontPx = (float)Math.Max(10, sprites.W * 0.105) * pop;
            using (var font = new Font("Segoe UI Semibold", fontPx, FontStyle.Regular, GraphicsUnit.Pixel))
            {
                SizeF ts = g.MeasureString(cat.Bubble, font, PointF.Empty, StringFormat.GenericTypographic);
                float padX = fontPx * 0.55f, padY = fontPx * 0.32f;
                float bw = ts.Width + padX * 2, bh = ts.Height + padY * 2;
                PointF head = cat.Head();
                float hx = fx + head.X, hy = fy + head.Y;
                float tail = fontPx * 0.45f;
                float bx = Math.Max(2, Math.Min(cw - bw - 2, hx - bw / 2));
                float by = Math.Max(1, hy - bh - tail - 2);
                float r = Math.Min(bh / 2, fontPx * 0.6f);
                using (var path = new GraphicsPath())
                {
                    path.AddArc(bx, by, r * 2, r * 2, 180, 90);
                    path.AddArc(bx + bw - r * 2, by, r * 2, r * 2, 270, 90);
                    path.AddArc(bx + bw - r * 2, by + bh - r * 2, r * 2, r * 2, 0, 90);
                    float tx = Math.Max(bx + r, Math.Min(bx + bw - r, hx));
                    path.AddLine(tx + tail * 0.5f, by + bh, tx, by + bh + tail);
                    path.AddLine(tx, by + bh + tail, tx - tail * 0.5f, by + bh);
                    path.AddArc(bx, by + bh - r * 2, r * 2, r * 2, 90, 90);
                    path.CloseFigure();
                    using (var fill = new SolidBrush(Color.FromArgb((int)(a * 0.94), 255, 255, 255)))
                    using (var pen = new Pen(Color.FromArgb(a, 176, 150, 205), Math.Max(1f, fontPx * 0.09f)))
                    {
                        g.FillPath(fill, path);
                        g.DrawPath(pen, path);
                    }
                }
                using (var tb = new SolidBrush(Color.FromArgb(a, 92, 70, 120)))
                    g.DrawString(cat.Bubble, font, tb, bx + padX, by + padY, StringFormat.GenericTypographic);
            }
        }

        void Present()
        {
            if (memDC == IntPtr.Zero || !IsHandleCreated) return;
            int left = WindowLeft, top = WindowTop;
            byte a = (byte)Math.Round(alpha * 255);
            var pos = new Native.POINT(left, top);
            var size = new Native.SIZE(cw, ch);
            var src = new Native.POINT(0, 0);
            var blend = new Native.BLENDFUNCTION
            {
                BlendOp = Native.AC_SRC_OVER, SourceConstantAlpha = a, AlphaFormat = Native.AC_SRC_ALPHA,
            };
            Native.UpdateLayeredWindow(Handle, IntPtr.Zero, ref pos, ref size, memDC, ref src, 0, ref blend, Native.ULW_ALPHA);
            lastLeft = left; lastTop = top; lastAlpha = a;
        }

        // =====================================================================
        // Mouse
        // =====================================================================
        protected override void OnMouseDown(MouseEventArgs e)
        {
            base.OnMouseDown(e);
            if (e.Button != MouseButtons.Left) return;
            pressed = true;
            downPt = Cursor.Position;
            grabDX = cat.X - downPt.X;
            grabDY = cat.Y - downPt.Y;
            dragSamples.Clear();
        }

        protected override void OnMouseMove(MouseEventArgs e)
        {
            base.OnMouseMove(e);
            Point p = Cursor.Position;
            double now = app.Now;
            if (pressed)
            {
                if (!dragging && (Math.Abs(p.X - downPt.X) > 5 || Math.Abs(p.Y - downPt.Y) > 5))
                {
                    dragging = true;
                    cat.BeginDrag();
                }
                if (dragging)
                {
                    cat.DragTo(p.X + grabDX, p.Y + grabDY);
                    dragSamples.Add(new KeyValuePair<double, Point>(now, p));
                    dragSamples.RemoveAll(s => now - s.Key > 0.1);
                    Present();
                }
            }
            else
            {
                if (now - lastHoverT < 0.15)
                {
                    double dx = p.X - lastHover.X, dy = p.Y - lastHover.Y;
                    cat.OnHover(Math.Sqrt(dx * dx + dy * dy));
                }
                lastHover = p; lastHoverT = now;
            }
        }

        protected override void OnMouseUp(MouseEventArgs e)
        {
            base.OnMouseUp(e);
            if (e.Button == MouseButtons.Left)
            {
                if (dragging)
                {
                    double now = app.Now;
                    Point p = Cursor.Position;
                    double vx = 0, vy = 0;
                    if (dragSamples.Count > 0)
                    {
                        var first = dragSamples[0];
                        double span = now - first.Key;
                        if (span > 0.01) { vx = (p.X - first.Value.X) / span; vy = (p.Y - first.Value.Y) / span; }
                    }
                    cat.EndDrag(vx, vy);
                }
                else if (pressed) cat.OnClick();
                pressed = dragging = false;
            }
            else if (e.Button == MouseButtons.Right)
            {
                cat.OnRightClick();
                CatApp.MenuOpen = true;
                Native.SetForegroundWindow(Handle); // lets the menu close normally when you click elsewhere
                menu.Show(Cursor.Position);
            }
        }

        protected override void OnMouseCaptureChanged(EventArgs e)
        {
            base.OnMouseCaptureChanged(e);
            if (dragging && !Capture && (MouseButtons & MouseButtons.Left) == 0)
            {
                cat.EndDrag(0, 0);
                pressed = dragging = false;
            }
        }

        // =====================================================================
        // Control from the app (menu, settings)
        // =====================================================================
        /// <summary>Re-scales the sprites after the size setting changed.</summary>
        public void Rebuild()
        {
            sprites.Build(app.Unit);
            CreateCanvas();
        }

        /// <summary>This cat's sheet changed on disk: swap in the new frames, keep the cat where it is.</summary>
        public void SetKind(CatKind kind)
        {
            Kind = kind;
            Text = "Desktop Cat - " + kind.Name;
            Sprites old = sprites;
            sprites = new Sprites(kind.Sheet, app.Unit);
            cat.SetKind(kind, sprites);
            old.Dispose();
            CreateCanvas();
        }

        protected override void OnFormClosed(FormClosedEventArgs e)
        {
            timer.Stop();
            timer.Dispose();
            World.OwnHandles.Remove(Handle);
            cat.Dispose();
            FreeCanvas();
            menu.Dispose();
            sprites.Dispose();
            base.OnFormClosed(e);
        }
    }
}
