using System;
using System.Collections.Generic;
using System.Drawing;

namespace DesktopCat
{
    internal enum Posture { Any, Standing, Sitting, Lying, Back }

    internal enum ParticleKind { Heart, Z, Spark }

    internal sealed class Particle
    {
        public ParticleKind Kind;
        public double X, Y, VX, VY, Life, MaxLife, Size, Phase;
    }

    /// <summary>
    /// The cat: position, physics, animation state and behaviour planning.
    /// Coordinates are physical screen pixels; (X, Y) is the point between the cat's feet.
    /// </summary>
    internal sealed partial class Cat : IDisposable
    {
        public readonly Settings S;
        public Sprites Sp { get; private set; }
        public static readonly Random Rnd = new Random();

        // ---------- physical state ----------
        public double X, Y, VX, VY;
        public bool FaceLeft;
        public bool Airborne;
        public bool Dragging;
        public bool OnLedge;
        public Ledge Ledge;
        public Posture Posture = Posture.Standing;
        public bool Landed;          // set for one step when touching ground
        public double LandSpeed;     // vertical speed at touchdown
        double curSpeed;
        List<Ledge> airLedges = new List<Ledge>();
        IntPtr airExclude;
        double ledgeCheckT;

        // ---------- animation ----------
        public int Row { get; private set; }
        public int Col { get; private set; }
        int[] frames = { 0 };
        double fps = 8, animT;
        bool loop = true;
        public bool AnimDone { get; private set; }
        double animRate = 1;
        /// <summary>Playback speed multiplier (ignored while turning around, which always plays at full speed).</summary>
        public double AnimRate { get { return animRate; } set { if (!Turning) animRate = value; } }
        /// <summary>Playing the turn-around animation; FaceLeft flips when it ends.</summary>
        public bool Turning { get; private set; }
        /// <summary>Hanging on a window's side (no ground, no gravity).</summary>
        public bool Climbing;
        /// <summary>Food bowl: opacity (0 = none) and horizontal offset from X.</summary>
        public double Bowl, BowlDX;
        public double Wiggle;        // horizontal render offset (pre-pounce butt wiggle)

        // cross-fade between poses
        public int PrevRow, PrevCol;
        public bool PrevFaceLeft;
        public double Fade = 1;      // 0..1, 1 = no fade in progress
        const double FadeTime = 0.16;

        // ---------- effects ----------
        public readonly List<Particle> Particles = new List<Particle>();
        public string Bubble;
        public double BubbleT, BubbleDur;

        // ---------- planning ----------
        readonly LinkedList<Step> plan = new LinkedList<Step>();
        public Step Current { get; private set; }

        // ---------- moods & senses ----------
        public double Energy = 0.8;
        public Point Cursor;
        public double CursorSpeed, CursorStill, UserIdle;
        Point lastCursor;
        double chaseInterest, chaseCooldown = 8;
        double petMeter, petTime, heartT;
        public bool Petting { get; private set; }
        readonly List<double> clickTimes = new List<double>();
        public double Time;
        double chatterT = 60;

        public CatKind Kind { get; private set; }
        /// <summary>All cats currently on screen (so they can find each other).</summary>
        public static readonly List<Cat> All = new List<Cat>();

        public Cat(Settings s, Sprites sp, CatKind kind)
        {
            S = s; Sp = sp; Kind = kind;
            Time = Rnd.NextDouble() * 10;            // so two cats don't act in lockstep
            chatterT = 40 + Rnd.NextDouble() * 120;
            All.Add(this);
        }

        /// <summary>The cat's sheet was replaced (or reloaded): keep everything else.</summary>
        public void SetKind(CatKind kind, Sprites sp)
        {
            Kind = kind; Sp = sp;
            Turning = false; Fade = 1;
            if (!Sp.Has(Row) || Col >= Sp.Frames(Row)) SetFrameDirect(Anim.Idle, 0);
        }

        public void Dispose()
        {
            if (Duo != null) Duo.Cancel(this);
            All.Remove(this);
        }

        // ---------- two-cat interactions ----------
        /// <summary>The interaction this cat is part of, if any.</summary>
        public Interaction Duo;
        /// <summary>Set on the cat whose window currently shows the shared two-cat animation.</summary>
        public DuoView DuoView;
        /// <summary>Opacity of this cat's own sprite (lowered while it is part of a two-cat animation).</summary>
        public double SoloAlpha = 1;

        /// <summary>Energy-level setting combined with this cat's own temperament.</summary>
        public double Act { get { return S.Activity * Kind.Pep; } }

        // ---------- size-relative constants ----------
        public double W { get { return Sp.W; } }
        public const double WalkCycle = 0.8, RunCycle = 0.5;
        public double H { get { return Sp.H; } }
        public double BodyHalf { get { return W * 0.36; } }
        public double Gravity { get { return H * 24; } }
        public double WalkSpeed { get { return W * 0.72; } }
        public double RunSpeed { get { return W * 2.6; } }

        // =====================================================================
        // Animation
        // =====================================================================
        public void Play(int row, int[] seq, double framesPerSec, bool looping, bool fade = true)
        {
            if (Turning)
            {
                if (row == Anim.Walk || row == Anim.Run) return; // finish turning around first
                Turning = false;
            }
            if (row == Row && seq == frames && looping && loop) { fps = framesPerSec; return; }
            if (fade) BeginFade();
            Row = row; frames = seq; fps = framesPerSec; loop = looping;
            animT = 0; AnimDone = false; animRate = 1;
            Col = frames[0];
        }

        public void Hold(int row, int col, bool fade = true)
        {
            Turning = false;
            if (Row == row && Col == col && frames.Length == 1) return;
            if (fade) BeginFade();
            Row = row; Col = col; frames = new[] { col }; loop = false; AnimDone = true; animT = 0;
        }

        public void SetFrameDirect(int row, int col) { Turning = false; Row = row; Col = col; frames = new[] { col }; loop = false; AnimDone = true; }

        void BeginFade()
        {
            if (Fade < 1) return;  // keep the original source of an ongoing fade
            PrevRow = Row; PrevCol = Col; PrevFaceLeft = FaceLeft; Fade = 0;
        }

        public void Face(bool left)
        {
            if (left == FaceLeft) return;
            BeginFade();
            FaceLeft = left;
        }

        public void FaceToward(double x) { if (Math.Abs(x - X) > 4) Face(x < X); }

        void TickAnim(double dt)
        {
            if (Fade < 1) Fade = Math.Min(1, Fade + dt / FadeTime);
            if (Turning && AnimDone)
            {
                // the last turn frame faces the other way: flip without a cross-fade and stand there
                Turning = false;
                FaceLeft = !FaceLeft;
                Hold(Anim.Walk, 0, false);
                return;
            }
            if (frames.Length <= 1) return;
            animT += dt * fps * animRate;
            int i = (int)animT;
            if (loop) i %= frames.Length;
            else if (i >= frames.Length) { i = frames.Length - 1; AnimDone = true; }
            Col = frames[i];
        }

        /// <summary>Frames in a row of this cat's sheet (0 if the sheet doesn't have it).</summary>
        public int N(int row) { return Sp.Frames(row); }

        /// <summary>Loops a whole row, one cycle every <paramref name="cycle"/> seconds.</summary>
        public void Loop(int row, double cycle, bool fade = true)
        {
            int n = Math.Max(1, N(row));
            Play(row, Seq.All(n), n / cycle, true, fade);
        }

        /// <summary>Plays a sequence once, taking <paramref name="seconds"/>.</summary>
        public void Once(int row, int[] seq, double seconds, bool fade = true)
        {
            Play(row, seq, seq.Length / Math.Max(0.05, seconds), false, fade);
        }

        /// <summary>Jump row frame at a fraction of the row (0 = crouch, ~0.5 = falling, 1 = landed).</summary>
        public int JumpFrame(double f) { return Seq.At(N(Anim.Jump), f); }
        public int[] LandSeq { get { return Seq.Spans(N(Anim.Jump), 0.625, 1); } }

        /// <summary>Turns around on the spot using the turn animation (if the sheet has one).</summary>
        bool StartTurn()
        {
            if (!Sp.Has(Anim.Turn) || Airborne || Climbing || Posture != Posture.Standing || Fade < 1) return false;
            int n = N(Anim.Turn);
            // the row turns from right to left; mirrored it turns from left to right
            Play(Anim.Turn, Sp.TurnStartsRight ? Seq.All(n) : Seq.Rev(n), n / 0.42, false, false);
            Turning = true;
            return true;
        }

        // =====================================================================
        // Effects
        // =====================================================================
        public void Say(string text, double seconds = 2.2)
        {
            if (!S.ShowBubbles) return;
            Bubble = text; BubbleT = 0; BubbleDur = seconds;
        }

        /// <summary>Head position relative to the feet point, from the current frame's opaque bounds.</summary>
        public PointF Head()
        {
            if (DuoView != null) return new PointF((float)(DuoView.HeartX - X), (float)(-H * 0.62));
            Rectangle b = Sp.Bounds(Row, Col, FaceLeft);
            double fx = -Sp.FrameW / 2.0, fy = -(Sp.FrameH - Sp.PadBottomScaled);
            double hx;
            if (Row == Anim.Idle || Row == Anim.Play || Row == Anim.Sleep || Row == Anim.Climb || Row == Anim.Turn) hx = b.Left + b.Width * 0.5;
            else if (Row == Anim.Stretch) hx = FaceLeft ? b.Left + b.Width * 0.22 : b.Right - b.Width * 0.22;
            else hx = FaceLeft ? b.Left + b.Width * 0.2 : b.Right - b.Width * 0.2;
            return new PointF((float)(fx + hx), (float)(fy + b.Top));
        }

        public void SpawnHeart()
        {
            if (!S.ShowBubbles) return;
            PointF h = Head();
            Particles.Add(new Particle
            {
                Kind = ParticleKind.Heart, X = h.X + (Rnd.NextDouble() - 0.5) * W * 0.3, Y = h.Y + H * 0.05,
                VX = (Rnd.NextDouble() - 0.5) * W * 0.25, VY = -H * (0.45 + Rnd.NextDouble() * 0.25),
                MaxLife = 1.5, Size = W * (0.09 + Rnd.NextDouble() * 0.05), Phase = Rnd.NextDouble() * 6,
            });
        }

        public void SpawnZ()
        {
            if (!S.ShowBubbles) return;
            PointF h = Head();
            double dir = FaceLeft ? -1 : 1;
            Particles.Add(new Particle
            {
                Kind = ParticleKind.Z, X = h.X + dir * W * 0.04, Y = h.Y + H * 0.02,
                VX = dir * W * 0.12, VY = -H * 0.22, MaxLife = 2.6, Size = W * 0.11, Phase = Rnd.NextDouble() * 6,
            });
        }

        public void SpawnSparks(int n)
        {
            if (!S.ShowBubbles) return;
            PointF h = Head();
            for (int i = 0; i < n; i++)
            {
                double a = -Math.PI / 2 + (Rnd.NextDouble() - 0.5) * 2.2;
                double v = H * (0.6 + Rnd.NextDouble() * 0.5);
                Particles.Add(new Particle
                {
                    Kind = ParticleKind.Spark, X = h.X, Y = h.Y, VX = Math.Cos(a) * v, VY = Math.Sin(a) * v,
                    MaxLife = 0.6, Size = W * 0.05,
                });
            }
        }

        void TickEffects(double dt)
        {
            for (int i = Particles.Count - 1; i >= 0; i--)
            {
                var p = Particles[i];
                p.Life += dt;
                if (p.Life >= p.MaxLife) { Particles.RemoveAt(i); continue; }
                p.X += (p.VX + (p.Kind == ParticleKind.Z ? Math.Sin(p.Life * 3 + p.Phase) * W * 0.08 : 0)) * dt;
                p.Y += p.VY * dt;
                if (p.Kind == ParticleKind.Heart) p.VX *= Math.Pow(0.3, dt);
                if (p.Kind == ParticleKind.Spark) p.VY += H * 2 * dt;
            }
            if (Bubble != null)
            {
                BubbleT += dt;
                if (BubbleT >= BubbleDur) Bubble = null;
            }
        }

        public bool HasEffects { get { return Particles.Count > 0 || Bubble != null || Fade < 1 || Wiggle != 0 || Duo != null || DuoView != null || SoloAlpha < 1 || Bowl > 0; } }

        // =====================================================================
        // Surfaces & movement
        // =====================================================================
        public double FloorAt(double x, double y)
        {
            Rectangle? a = World.AreaAt(x, y - 2);
            return (a ?? World.NearestArea(x, y - 2)).Bottom;
        }

        /// <summary>Horizontal range the cat can walk on its current surface.</summary>
        public void Range(out double min, out double max)
        {
            if (OnLedge)
            {
                double m = Math.Min(BodyHalf * 0.7, (Ledge.Right - Ledge.Left) / 2.0 - 1);
                min = Ledge.Left + m; max = Ledge.Right - m;
                return;
            }
            Rectangle a = World.AreaAt(X, Y - 2) ?? World.NearestArea(X, Y - 2);
            int L = a.Left, R = a.Right;
            // walk across neighbouring monitors whose floor is at the same height or lower
            for (int i = 0; i < 6; i++)
            {
                Rectangle? n = World.AreaAt(R + 1, Y - 2);
                if (n == null || n.Value.Bottom < Y - 1 || n.Value.Left > R + 1) break;
                R = n.Value.Right;
            }
            for (int i = 0; i < 6; i++)
            {
                Rectangle? n = World.AreaAt(L - 1, Y - 2);
                if (n == null || n.Value.Bottom < Y - 1 || n.Value.Right < L - 1) break;
                L = n.Value.Left;
            }
            min = L + BodyHalf; max = R - BodyHalf;
            if (min > max) min = max = (L + R) / 2.0;
        }

        public double ClampToRange(double x)
        {
            double a, b; Range(out a, out b);
            return Math.Max(a, Math.Min(b, x));
        }

        /// <summary>Walks/runs toward tx with smooth acceleration. Returns true on arrival (or at a wall).</summary>
        public bool MoveToward(double tx, double speed, double dt)
        {
            tx = ClampToRange(tx);
            double dx = tx - X;
            if (Math.Abs(dx) < 1.5) { curSpeed = 0; return true; }
            int dir = Math.Sign(dx);
            bool wantLeft = dir < 0;
            if (Turning) return false;
            if (wantLeft != FaceLeft)
            {
                // a proper turn when starting off or going slowly; a quick flip mid-run
                if (curSpeed < speed * 0.5 && Math.Abs(dx) > W * 0.4 && StartTurn()) { curSpeed = 0; return false; }
                Face(wantLeft); curSpeed *= 0.25;
            }

            double accel = speed * 3.2;
            double stopDist = curSpeed * curSpeed / (2 * accel);
            double target = Math.Abs(dx) <= stopDist ? Math.Max(speed * 0.22, Math.Sqrt(2 * accel * Math.Abs(dx))) : speed;
            if (curSpeed < target) curSpeed = Math.Min(target, curSpeed + accel * dt);
            else curSpeed = Math.Max(target, curSpeed - accel * 1.5 * dt);

            double step = Math.Min(Math.Abs(dx), curSpeed * dt);
            X += dir * step;
            return Math.Abs(tx - X) < 1.5;
        }

        public double CurSpeed { get { return curSpeed; } set { curSpeed = value; } }

        /// <summary>Leaves the ground with the given velocity.</summary>
        public void Launch(double vx, double vy, IntPtr exclude)
        {
            Airborne = true; Landed = false;
            VX = vx; VY = vy;
            airExclude = exclude;
            OnLedge = false;
            airLedges = S.ClimbWindows ? World.FindLedges((int)(H * 0.7)) : new List<Ledge>();
            curSpeed = 0;
        }

        public void StartFall(bool exclude = false)
        {
            IntPtr ex = exclude && OnLedge ? Ledge.Hwnd : IntPtr.Zero;
            Launch(VX, Math.Max(VY, 0), ex);
            Run(new FallStep(), new SitStep(2 + Rnd.NextDouble() * 3));
        }

        void TickPhysics(double dt)
        {
            double prevY = Y;
            VY = Math.Min(VY + Gravity * dt, H * 40);
            X += VX * dt;
            Y += VY * dt;

            Rectangle a = World.NearestArea(X, Math.Min(Y, prevY) - 2);
            if (X < a.Left + BodyHalf && VX <= 0) { X = a.Left + BodyHalf; VX = Math.Abs(VX) * 0.35; }
            else if (X > a.Right - BodyHalf && VX >= 0) { X = a.Right - BodyHalf; VX = -Math.Abs(VX) * 0.35; }
            if (Y - H * 0.6 < a.Top && VY < 0) { Y = a.Top + H * 0.6; VY = 0; }

            if (VY <= 0) return;
            foreach (var l in airLedges)
            {
                if (l.Hwnd == airExclude) continue;
                if (prevY <= l.Top + 1 && Y >= l.Top && X >= l.Left + BodyHalf * 0.4 && X <= l.Right - BodyHalf * 0.4)
                {
                    Ledge fresh = l;
                    if (World.Refresh(ref fresh, (int)(H * 0.6)) && Math.Abs(fresh.Top - l.Top) < 4 && World.EdgeVisible(l.Hwnd, (int)X, fresh.Top))
                    {
                        Touchdown(fresh.Top);
                        OnLedge = true; Ledge = fresh;
                        return;
                    }
                }
            }
            double floor = FloorAt(X, Math.Min(prevY, Y));
            if (Y >= floor) Touchdown(floor);
        }

        void Touchdown(double y)
        {
            LandSpeed = VY;
            Y = y; VX = 0; VY = 0; Airborne = false; Landed = true; OnLedge = false;
        }

        void TickGround(double dt)
        {
            if (OnLedge)
            {
                int oldLeft = Ledge.RawLeft, oldTop = Ledge.Top;
                if (!World.Refresh(ref Ledge, (int)(H * 0.6))) { StartFall(true); return; }
                X += Ledge.RawLeft - oldLeft;           // ride along when the window is moved
                Y = Ledge.Top;
                if (X < Ledge.Left - BodyHalf * 0.3 || X > Ledge.Right + BodyHalf * 0.3) { StartFall(true); return; }
                X = Math.Max(Ledge.Left, Math.Min(Ledge.Right, X));
                ledgeCheckT += dt;
                if (ledgeCheckT > 0.35)
                {
                    ledgeCheckT = 0;
                    if (!World.EdgeVisible(Ledge.Hwnd, (int)X, Ledge.Top)) { StartFall(true); return; }
                }
                return;
            }
            double f = FloorAt(X, Y);
            if (f > Y + 3) { StartFall(); return; }    // floor dropped away (walked off a monitor, taskbar hid)
            if (f < Y) Y = f;                          // floor rose (taskbar appeared)
        }

        // =====================================================================
        // Main update
        // =====================================================================
        public void Update(double dt, Point cursor)
        {
            Time += dt;
            SenseCursor(dt, cursor);

            if (Dragging || Climbing) { /* position driven by the mouse / the climb */ }
            else if (Airborne) TickPhysics(dt);
            else TickGround(dt);

            // moods
            if (Current is SleepStep) Energy = Math.Min(1, Energy + dt / 70);
            else if (Posture == Posture.Standing) Energy = Math.Max(0, Energy - dt / 300 * Act);
            else Energy = Math.Max(0, Energy - dt / 1100);
            if (chaseCooldown > 0) chaseCooldown -= dt;

            TickPetting(dt);
            TickChaseTrigger(dt);
            TickChatter(dt);

            // behaviour
            if (Current == null)
            {
                if (plan.Count == 0) Decide();
                Current = plan.First.Value; plan.RemoveFirst();
                if (CatForm.SnapshotDir != null) DevLog(Current.GetType().Name);
                Current.Begin(this);
                if (Current.Result != Posture.Any) Posture = Current.Result;
            }
            if (Current.Tick(this, dt))
            {
                Current.End(this);
                Current = null;
            }
            Landed = false;

            TickAnim(dt);
            TickEffects(dt);
        }

        /// <summary>Developer aid (--snapshot): records what each cat does next to the snapshots.</summary>
        public void DevLog(string what)
        {
            try
            {
                System.IO.File.AppendAllText(System.IO.Path.Combine(CatForm.SnapshotDir, "steps.log"),
                    string.Format("{0:HH:mm:ss.f} {1} {2} x={3:0} y={4:0} {5}", DateTime.Now, Kind.Key, what, X, Y, Environment.NewLine));
            }
            catch { }
        }

        void SenseCursor(double dt, Point c)
        {
            Cursor = c;
            double d = Math.Sqrt((double)(c.X - lastCursor.X) * (c.X - lastCursor.X) + (double)(c.Y - lastCursor.Y) * (c.Y - lastCursor.Y));
            double inst = dt > 0 ? d / dt : 0;
            CursorSpeed += (inst - CursorSpeed) * Math.Min(1, dt * 8);
            if (d > 2) { CursorStill = 0; UserIdle = 0; } else { CursorStill += dt; UserIdle += dt; }
            lastCursor = c;
        }

        // =====================================================================
        // Plan management
        // =====================================================================
        /// <summary>Replaces the current plan with these steps (adding posture transitions).</summary>
        public void Run(params Step[] steps)
        {
            if (Duo != null) Duo.Cancel(this);   // anything else we're told to do ends an interaction
            RunDuo(steps);
        }

        /// <summary>Replaces the plan without cancelling the current interaction (used by the interaction itself).</summary>
        public void RunDuo(params Step[] steps)
        {
            if (Current != null) { Current.End(this); Current = null; }
            plan.Clear();
            Enqueue(Posture, steps);
        }

        /// <summary>Appends steps after the current one.</summary>
        public void Then(params Step[] steps)
        {
            Posture p = Posture;
            if (Current != null && Current.Result != Posture.Any) p = Current.Result;
            foreach (var s in plan) if (s.Result != Posture.Any) p = s.Result;
            Enqueue(p, steps);
        }

        void Enqueue(Posture p, Step[] steps)
        {
            foreach (var s in steps)
            {
                if (s.Need != Posture.Any && s.Need != p)
                    foreach (var t in Transition(p, s.Need)) { plan.AddLast(t); if (t.Result != Posture.Any) p = t.Result; }
                plan.AddLast(s);
                if (s.Result != Posture.Any) p = s.Result;
            }
        }

        static IEnumerable<Step> Transition(Posture from, Posture to)
        {
            switch (to)
            {
                case Posture.Standing:
                    if (from == Posture.Sitting) yield return new StandUpStep();
                    else if (from == Posture.Lying) yield return new StretchStep();
                    else if (from == Posture.Back) { yield return new SitStep(0.5); yield return new StandUpStep(); }
                    break;
                case Posture.Sitting:
                    if (from == Posture.Standing) yield return new SitDownStep();
                    break;
                case Posture.Lying:
                    if (from == Posture.Standing) yield return new SitDownStep();
                    break;
            }
        }

        public bool Busy { get { return Airborne || Dragging || Climbing; } }
    }

    /// <summary>One unit of behaviour. Tick returns true when finished.</summary>
    internal abstract class Step
    {
        public Posture Need = Posture.Any;
        public Posture Result = Posture.Any;
        /// <summary>May autonomous triggers (cursor chasing, petting) interrupt this step?</summary>
        public bool Interruptible = true;
        protected double T;
        public virtual void Begin(Cat c) { }
        public bool Tick(Cat c, double dt) { T += dt; return Update(c, dt); }
        protected abstract bool Update(Cat c, double dt);
        public virtual void End(Cat c) { }
    }
}
