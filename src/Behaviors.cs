using System;
using System.Collections.Generic;
using System.Drawing;

namespace DesktopCat
{
    internal struct Vec
    {
        public double X, Y;
        public Vec(double x, double y) { X = x; Y = y; }
    }

    // =========================================================================
    // Steps
    // =========================================================================

    /// <summary>Sitting, facing the viewer, with little blinks, breaths and ear twitches.</summary>
    internal sealed class SitStep : Step
    {
        double dur, nextMicro;
        bool inMicro;
        readonly string say;

        public SitStep(double seconds, string say = null)
        {
            dur = seconds; this.say = say;
            Need = Posture.Sitting; Result = Posture.Sitting;
        }

        public void Extend(double s) { dur = Math.Max(dur, T + s); }

        public override void Begin(Cat c)
        {
            c.Hold(Anim.Idle, 0);
            nextMicro = 0.8 + Cat.Rnd.NextDouble() * 2.5;
            if (say != null) c.Say(say);
        }

        protected override bool Update(Cat c, double dt)
        {
            if (inMicro)
            {
                if (c.AnimDone) { c.Hold(Anim.Idle, 0, false); inMicro = false; nextMicro = T + 1.2 + Cat.Rnd.NextDouble() * 3.5; }
            }
            else if (T >= nextMicro)
            {
                // the idle row: blinks, breaths, ear twitches, as drawn
                int n = c.N(Anim.Idle);
                if (n > 1) { c.Once(Anim.Idle, Seq.All(n), n / 10.0 * (0.8 + Cat.Rnd.NextDouble() * 0.5), false); inMicro = true; }
                else nextMicro = double.MaxValue;
            }
            return T >= dur;
        }
    }

    internal sealed class SitDownStep : Step
    {
        public SitDownStep() { Need = Posture.Standing; Result = Posture.Sitting; }
        public override void Begin(Cat c) { c.Once(Anim.SitDown, Seq.All(c.N(Anim.SitDown)), 0.7); }
        protected override bool Update(Cat c, double dt) { return c.AnimDone; }
    }

    internal sealed class StandUpStep : Step
    {
        public StandUpStep() { Need = Posture.Sitting; Result = Posture.Standing; }
        public override void Begin(Cat c) { c.Once(Anim.SitDown, Seq.Rev(c.N(Anim.SitDown)), 0.55); }
        protected override bool Update(Cat c, double dt) { return c.AnimDone; }
    }

    /// <summary>Walk or run to an x position on the current surface.</summary>
    internal sealed class MoveStep : Step
    {
        readonly Func<Cat, double> target;
        readonly bool run;
        readonly double timeout;

        public MoveStep(double x, bool run, double timeout = 20) : this(c => x, run, timeout) { }

        public MoveStep(Func<Cat, double> target, bool run, double timeout = 20)
        {
            this.target = target; this.run = run; this.timeout = timeout;
            Need = Posture.Standing; Result = Posture.Standing;
        }

        protected override bool Update(Cat c, double dt)
        {
            double speed = run ? c.RunSpeed : c.WalkSpeed;
            bool arrived = c.MoveToward(target(c), speed, dt);
            if (run) c.Loop(Anim.Run, Cat.RunCycle);
            else c.Loop(Anim.Walk, Cat.WalkCycle);
            c.AnimRate = Math.Max(0.3, c.CurSpeed / speed);
            return arrived || T > timeout;
        }

        public override void End(Cat c) { c.CurSpeed = 0; }
    }

    /// <summary>Curled up asleep, breathing slowly, little Zzz floating up.</summary>
    internal sealed class SleepStep : Step
    {
        double dur, zT = 1.2;
        public SleepStep(double seconds)
        {
            dur = seconds;
            Need = Posture.Lying; Result = Posture.Lying; Interruptible = false;
        }
        public void Extend(double s) { dur = Math.Max(dur, T + s); }
        public override void Begin(Cat c)
        {
            int n = c.N(Anim.Sleep);
            int[] s = Seq.PingPong(n);
            c.Play(Anim.Sleep, s, s.Length / 5.5, true);  // slow breathing
        }
        protected override bool Update(Cat c, double dt)
        {
            zT -= dt;
            if (zT <= 0 && T > 1.5) { c.SpawnZ(); zT = 1.4 + Cat.Rnd.NextDouble() * 1.2; }
            return T >= dur;
        }
    }

    internal sealed class StretchStep : Step
    {
        public StretchStep() { Result = Posture.Standing; }
        public override void Begin(Cat c)
        {
            int n = c.N(Anim.Stretch);
            // hold the deepest part of the stretch for a moment
            var s = Seq.Spans(n, 0, 0.56, 0.5, 0.56, 0.5, 0.56, 0.5, 0.56, 0.5, 1);
            c.Once(Anim.Stretch, s, 1.9);
        }
        protected override bool Update(Cat c, double dt) { return c.AnimDone; }
    }

    /// <summary>Rolling on its back, batting the air.</summary>
    internal sealed class PlayStep : Step
    {
        double dur;
        public PlayStep(double seconds) { dur = seconds; Result = Posture.Back; }
        public void Extend(double s) { dur = Math.Max(dur, T + s); }
        public override void Begin(Cat c) { c.Loop(Anim.Play, 1.9); }
        protected override bool Update(Cat c, double dt) { return T >= dur; }
    }

    /// <summary>Crouch, leap with a computed velocity, fly, land.</summary>
    internal class JumpStep : Step
    {
        readonly Func<Cat, Vec?> velocity;
        readonly double crouch;
        readonly bool wiggle;
        readonly IntPtr exclude;
        protected int phase; // 0 crouch, 1 air, 2 landing

        public JumpStep(Func<Cat, Vec?> velocity, double crouch = 0.16, bool wiggle = false, IntPtr exclude = default(IntPtr))
        {
            this.velocity = velocity; this.crouch = crouch; this.wiggle = wiggle; this.exclude = exclude;
            Result = Posture.Standing; Interruptible = false;
        }

        public override void Begin(Cat c)
        {
            c.CurSpeed = 0;
            c.Hold(Anim.Jump, 0);
        }

        protected override bool Update(Cat c, double dt)
        {
            switch (phase)
            {
                case 0:
                    if (wiggle) c.Wiggle = Math.Sin(T * 38) * c.W * 0.014;
                    if (T < crouch) return false;
                    c.Wiggle = 0;
                    Vec? v = velocity(c);
                    if (v == null) return true;
                    if (Math.Abs(v.Value.X) > 1) c.Face(v.Value.X < 0);
                    c.Launch(v.Value.X, v.Value.Y, exclude);
                    phase = 1;
                    return false;
                case 1:
                    c.SetAirFrame();
                    if (c.Landed)
                    {
                        c.Once(Anim.Jump, c.LandSeq, c.LandSpeed > c.H * 18 ? 0.42 : 0.28, false);
                        phase = 2;
                    }
                    return false;
                default:
                    return c.AnimDone;
            }
        }

        public override void End(Cat c) { c.Wiggle = 0; }
    }

    /// <summary>Already airborne (dropped, pushed off a ledge): fall and land.</summary>
    internal sealed class FallStep : JumpStep
    {
        public FallStep() : base(c => null) { }
        public override void Begin(Cat c) { phase = 1; c.SetAirFrame(); }
    }

    /// <summary>Turn to look toward a point (instant, with a cross-fade).</summary>
    internal sealed class FaceStep : Step
    {
        readonly double x;
        public FaceStep(double x) { this.x = x; }
        public override void Begin(Cat c) { c.FaceToward(x); }
        protected override bool Update(Cat c, double dt) { return true; }
    }

    /// <summary>Held by the mouse.</summary>
    internal sealed class DraggedStep : Step
    {
        public DraggedStep() { Result = Posture.Standing; Interruptible = false; }
        public override void Begin(Cat c) { c.Hold(Anim.Jump, c.JumpFrame(0.25)); }
        protected override bool Update(Cat c, double dt) { return !c.Dragging; }
    }

    /// <summary>Hunt the mouse cursor: run up to it, stalk with a butt-wiggle, pounce.</summary>
    internal sealed class ChaseStep : Step
    {
        enum P { Approach, Stalk, Air, Land }
        P p;
        double pt, stalkDur, stuck;
        int pounces, maxPounces;
        bool hit;

        public ChaseStep() { Need = Posture.Standing; Result = Posture.Standing; Interruptible = false; }

        public override void Begin(Cat c) { maxPounces = 2 + Cat.Rnd.Next(3); Go(P.Approach); }

        void Go(P np)
        {
            p = np; pt = 0;
            if (np == P.Stalk) stalkDur = 0.45 + Cat.Rnd.NextDouble() * 0.9;
        }

        protected override bool Update(Cat c, double dt)
        {
            pt += dt;
            double dx = c.Cursor.X - c.X, dy = c.Y - c.Cursor.Y;
            bool reachableY = dy > -c.H * 0.8 && dy < c.H * 5;
            switch (p)
            {
                case P.Approach:
                {
                    if (T > 16 || !c.S.ChaseMouse) return true;
                    double adx = Math.Abs(dx);
                    bool run = adx > c.W * 2.2;
                    double speed = run ? c.RunSpeed : c.WalkSpeed * 1.5;
                    bool arrived = c.MoveToward(c.Cursor.X - Math.Sign(dx) * c.W * 0.95, speed, dt);
                    if (run || c.CurSpeed > c.WalkSpeed * 1.6) c.Loop(Anim.Run, Cat.RunCycle);
                    else c.Loop(Anim.Walk, Cat.WalkCycle * 0.75);
                    c.AnimRate = Math.Max(0.35, c.CurSpeed / speed);
                    if (adx < c.W * 1.9 && reachableY)
                    {
                        stuck = 0;
                        if (c.CursorStill > 0.25 || pt > 1.0) Go(P.Stalk);
                    }
                    else if (arrived)
                    {
                        // can't get there (too high, or past a wall): stand and stare a bit, then lose interest
                        c.Hold(Anim.Walk, 0);
                        stuck += dt;
                        if (stuck > 2.5) return true;
                    }
                    break;
                }
                case P.Stalk:
                    c.CurSpeed = 0;
                    c.Hold(Anim.Jump, 0);
                    c.FaceToward(c.Cursor.X);
                    c.Wiggle = Math.Sin(pt * 40) * c.W * 0.016;
                    if (Math.Abs(dx) > c.W * 3.2 || !reachableY) { c.Wiggle = 0; Go(P.Approach); break; }
                    if (pt > stalkDur)
                    {
                        c.Wiggle = 0;
                        double g = c.Gravity;
                        double h = Math.Max(c.H * 0.35, Math.Min(c.H * 5, dy - c.H * 0.3));
                        double vy = -Math.Sqrt(2 * g * h);
                        double ta = -vy / g;
                        double vx = Math.Max(-c.RunSpeed * 1.6, Math.Min(c.RunSpeed * 1.6, dx / (ta * 1.05)));
                        c.Face(vx < 0);
                        c.Launch(vx, vy, IntPtr.Zero);
                        Go(P.Air);
                    }
                    break;
                case P.Air:
                    c.SetAirFrame();
                    if (c.CursorInPaws) hit = true;
                    if (c.Landed) { c.Once(Anim.Jump, c.LandSeq, 0.28, false); Go(P.Land); }
                    break;
                case P.Land:
                    if (!c.AnimDone) break;
                    pounces++;
                    if (pounces >= maxPounces || !c.S.ChaseMouse)
                    {
                        if (hit || Cat.Rnd.NextDouble() < 0.4) { c.Say("Got it!", 1.4); c.Then(new PlayStep(2 + Cat.Rnd.NextDouble() * 2), new SitStep(3)); }
                        else c.Then(new SitStep(3 + Cat.Rnd.NextDouble() * 3));
                        return true;
                    }
                    Go(P.Approach);
                    break;
            }
            return false;
        }

        public override void End(Cat c) { c.Wiggle = 0; }
    }

    /// <summary>
    /// Something a cat can climb: a window's left or right side (from outside the window, or in front of it
    /// along its inner border), or the edge up to a neighbouring monitor whose floor is higher.
    /// </summary>
    internal sealed class ClimbTarget
    {
        public bool IsWindow;
        public Ledge Window;
        public bool LeftEdge;     // window: its left side (otherwise its right side)
        public bool Inside;       // window: climbing in front of the window, along the inside of its border
        public MonitorEdge Monitor;
        /// <summary>Just a wall (screen edge, window side): climb up to <see cref="StopY"/>, cling a moment, come back down.</summary>
        public bool Excursion;
        public double StopY;      // excursion: where the feet stop going up

        public static ClimbTarget OnWindow(Ledge l, bool leftEdge, bool inside)
        {
            return new ClimbTarget { IsWindow = true, Window = l, LeftEdge = leftEdge, Inside = inside };
        }
        public static ClimbTarget OnMonitor(MonitorEdge m) { return new ClimbTarget { Monitor = m }; }
        public static ClimbTarget OnWall(Wall w, double stopY)
        {
            return new ClimbTarget { Excursion = true, StopY = stopY, Monitor = new MonitorEdge { X = w.X, WallOnRight = w.OnRight } };
        }

        /// <summary>Is the surface on the cat's right while it climbs?</summary>
        public bool WallOnRight { get { return IsWindow ? LeftEdge ^ Inside : Monitor.WallOnRight; } }
        public double EdgeX { get { return IsWindow ? (LeftEdge ? Window.RawLeft : Window.RawRight) : Monitor.X; } }
        public double TopY { get { return IsWindow ? Window.Top : Excursion ? double.MinValue : Monitor.TopY; } }

        /// <summary>The cat's X while climbing (so its paws touch the edge).</summary>
        public double ClimbX(Cat c) { return EdgeX + ClimbStep.OffsetFromEdge(c, WallOnRight); }

        /// <summary>Re-reads a window's position; false if it is gone, minimized, maximized...</summary>
        public bool Refresh(Cat c) { return !IsWindow || World.Refresh(ref Window, (int)(c.H * 0.6)); }
    }

    /// <summary>
    /// Climbs up a window side or a monitor edge, then pulls itself up on top. Starts on the ground next to the
    /// edge, or (with a cling height) leaps at the edge first and grabs on part-way up.
    /// </summary>
    internal sealed class ClimbStep : Step
    {
        readonly ClimbTarget t;
        readonly double clingY;   // NaN: climb from where the cat stands
        enum P { Crouch, Leap, Climb, Cling, Down, Land, Fall }
        P p;
        double pt, x0, y0, vx, vy, flight, speed, floorY, clingFor;

        public ClimbStep(ClimbTarget target, double clingY = double.NaN)
        {
            t = target; this.clingY = clingY;
            Need = Posture.Standing; Result = Posture.Standing; Interruptible = false;
        }

        /// <summary>Where X has to be, relative to the edge, for the climbing paws to touch it.</summary>
        public static double OffsetFromEdge(Cat c, bool wallOnRight)
        {
            bool faceLeft = !wallOnRight;   // the climb frames have the surface on the cat's right
            Rectangle b = c.Sp.Bounds(Anim.Climb, 0, faceLeft);
            return c.Sp.FrameW / 2.0 - (faceLeft ? b.Left : b.Right);
        }

        public override void Begin(Cat c)
        {
            c.CurSpeed = 0;
            floorY = c.Y;
            c.Climbing = true;    // no gravity or floor from here on: this step moves the cat
            if (double.IsNaN(clingY)) StartClimbing(c);
            else
            {
                c.Face(!t.WallOnRight);
                c.Hold(Anim.Jump, 0);
                p = P.Crouch;
            }
        }

        void StartClimbing(Cat c)
        {
            c.Face(!t.WallOnRight);
            // long climbs (up to another monitor) go a bit faster
            double dist = Math.Max(c.H, c.Y - (t.Excursion ? t.StopY : t.TopY));
            speed = Math.Max(c.H * 1.0, dist / 7.0);
            c.Loop(Anim.Climb, 0.9 * c.H / speed);
            p = P.Climb; pt = 0;
        }

        protected override bool Update(Cat c, double dt)
        {
            pt += dt;
            switch (p)
            {
                case P.Crouch:
                {
                    c.Wiggle = Math.Sin(pt * 38) * c.W * 0.012;
                    if (pt < 0.4) return false;
                    c.Wiggle = 0;
                    if (!t.Refresh(c)) { c.Climbing = false; return true; }
                    // a leap that peaks a little above the grab point and meets the edge on the way down
                    double g = c.Gravity;
                    double rise = Math.Max(0, c.Y - clingY);
                    double apex = rise + c.H * 0.35;
                    x0 = c.X; y0 = c.Y;
                    vy = -Math.Sqrt(2 * g * apex);
                    flight = (-vy + Math.Sqrt(Math.Max(0, vy * vy - 2 * g * rise))) / g;
                    vx = (t.ClimbX(c) - x0) / Math.Max(0.1, flight);
                    if (Math.Abs(vx) > c.RunSpeed * 2.2) { c.Climbing = false; return true; } // too far after all
                    if (Math.Abs(vx) > 1) c.Face(vx < 0);
                    p = P.Leap; pt = 0;
                    return false;
                }
                case P.Leap:
                {
                    double tt = Math.Min(pt, flight);
                    c.X = x0 + vx * tt;
                    c.Y = y0 + vy * tt + c.Gravity * tt * tt / 2;
                    c.VY = vy + c.Gravity * tt;
                    c.SetAirFrame();
                    if (pt >= flight)
                    {
                        StartClimbing(c);   // grab on
                        if (CatForm.SnapshotDir != null) c.DevLog("grabbed on");
                    }
                    return false;
                }
                case P.Climb:
                {
                    if (!t.Refresh(c) || T > 30) { FallOff(c); return false; }
                    double tx = t.ClimbX(c);
                    c.X += (tx - c.X) * Math.Min(1, dt * 12);
                    c.Y -= speed * dt * Math.Min(1, pt / 0.3);
                    Rectangle b = c.Sp.Bounds(c.Row, c.Col, c.FaceLeft);
                    double head = c.Y - (c.Sp.FrameH - c.Sp.PadBottomScaled) + b.Top;
                    if (head <= t.TopY) PullUp(c);
                    else if (t.Excursion && c.Y <= t.StopY)
                    {
                        if (CatForm.SnapshotDir != null) c.DevLog("clinging to a wall");
                        // high enough: hang on and look around for a moment
                        c.Hold(c.Row, c.Col, false);
                        clingFor = 0.8 + Cat.Rnd.NextDouble() * 1.8;
                        p = P.Cling; pt = 0;
                    }
                    return false;
                }
                case P.Cling:
                    if (pt < clingFor) return false;
                    if (Cat.Rnd.NextDouble() < 0.45 || c.Y > floorY - c.H * 1.2)
                    {
                        // climb back down, tail first
                        int n = c.N(Anim.Climb);
                        c.Play(Anim.Climb, Seq.Rev(n), n / (0.9 * c.H / speed), true, false);
                        p = P.Down; pt = 0;
                    }
                    else
                    {
                        // or kick off the wall and drop down
                        c.Climbing = false;
                        c.Face(t.WallOnRight);
                        c.Launch((t.WallOnRight ? -1 : 1) * c.W * 1.6, -Math.Sqrt(2 * c.Gravity * c.H * 0.3), IntPtr.Zero);
                        p = P.Fall;
                    }
                    return false;
                case P.Down:
                    c.Y = Math.Min(floorY, c.Y + speed * 1.2 * dt);
                    if (c.Y >= floorY)
                    {
                        c.Climbing = false;
                        c.Face(t.WallOnRight);   // turn away from the wall
                        c.Once(Anim.Jump, c.LandSeq, 0.3);
                        p = P.Land;
                    }
                    return false;
                case P.Land:
                    return c.AnimDone;
                default:
                    c.SetAirFrame();
                    if (c.Landed) { c.Once(Anim.Jump, c.LandSeq, 0.3, false); p = P.Land; }
                    return false;
            }
        }

        /// <summary>Over the top: onto the window's top edge, or onto the higher monitor's floor.</summary>
        void PullUp(Cat c)
        {
            c.Climbing = false;
            if (t.IsWindow)
                c.PlaceOnLedge(t.Window, t.EdgeX + (t.LeftEdge ? 1 : -1) * c.BodyHalf);
            else
            {
                c.OnLedge = false; c.Airborne = false; c.VX = c.VY = 0;
                c.Y = t.Monitor.TopY;
                c.X = t.Monitor.LandX;
            }
            c.Face(!t.WallOnRight);
            c.Once(Anim.Jump, c.LandSeq, 0.35);
            p = P.Land;
            if (CatForm.SnapshotDir != null) c.DevLog("climbed up " + (t.IsWindow ? (t.Inside ? "inside " : "outside ") + (t.LeftEdge ? "left" : "right") + " of a window" : "to a higher monitor"));
        }

        void FallOff(Cat c)
        {
            c.Climbing = false;
            c.Launch(0, 0, t.IsWindow ? t.Window.Hwnd : IntPtr.Zero);
            p = P.Fall;
            if (CatForm.SnapshotDir != null) c.DevLog("fell off while climbing");
        }

        public override void End(Cat c) { c.Climbing = false; c.Wiggle = 0; }
    }

    /// <summary>Sharpening claws on a screen edge or a window's side.</summary>
    internal sealed class ScratchStep : Step
    {
        readonly Wall w;
        readonly double dur;
        double tx;

        public ScratchStep(Wall wall, double seconds)
        {
            w = wall; dur = seconds;
            Need = Posture.Standing; Result = Posture.Standing;
        }

        public override void Begin(Cat c)
        {
            bool faceLeft = !w.OnRight;   // the scratch frames have the surface on the cat's right
            c.Face(faceLeft);
            Rectangle b = c.Sp.Bounds(Anim.Scratch, 0, faceLeft);
            tx = w.X + c.Sp.FrameW / 2.0 - (faceLeft ? b.Left : b.Right);
            c.Loop(Anim.Scratch, 1.1);
            if (Cat.Rnd.NextDouble() < 0.4) c.Say("*scritch scratch*", 1.8);
        }

        protected override bool Update(Cat c, double dt)
        {
            c.X += (tx - c.X) * Math.Min(1, dt * 10);
            return T >= dur;
        }
    }

    /// <summary>Eating from a little bowl.</summary>
    internal sealed class EatStep : Step
    {
        readonly double dur;
        double nomT = 1.2;

        public EatStep(double seconds) { dur = seconds; Need = Posture.Standing; Result = Posture.Standing; }

        public override void Begin(Cat c)
        {
            c.CurSpeed = 0;
            c.Loop(Anim.Eat, 1.5);
            Rectangle b = c.Sp.Bounds(Anim.Eat, 0, false);
            double mouth = b.Right - c.Sp.FrameW / 2.0 - c.W * 0.05;
            c.BowlDX = (c.FaceLeft ? -1 : 1) * mouth;
            c.Bowl = 0.001;
        }

        protected override bool Update(Cat c, double dt)
        {
            c.Bowl = Math.Max(0.001, Math.Min(1, Math.Min(T / 0.3, (dur - T) / 0.4)));
            nomT -= dt;
            if (nomT <= 0) { c.Say(Cat.Rnd.NextDouble() < 0.5 ? "nom nom" : "*munch*", 1.0); nomT = 2.5 + Cat.Rnd.NextDouble() * 2; }
            return T >= dur;
        }

        public override void End(Cat c) { c.Bowl = 0; }
    }

    // =========================================================================
    // Decisions & interactions
    // =========================================================================
    internal sealed partial class Cat
    {
        static T Pick<T>(params T[] items) { return items[Rnd.Next(items.Length)]; }
        static double R(double a, double b) { return a + Rnd.NextDouble() * (b - a); }

        public bool CursorInPaws
        {
            get { return Math.Abs(Cursor.X - X) < W * 0.45 && Cursor.Y > Y - H * 0.85 && Cursor.Y < Y + H * 0.1; }
        }

        public void SetAirFrame()
        {
            double v = VY / H; // body heights per second
            int col = JumpFrame(v < -7 ? 0.125 : v < -2 ? 0.25 : v < 3 ? 0.375 : 0.5);
            if (Row != Anim.Jump || Col != col) SetFrameDirect(Anim.Jump, col);
        }

        public Step Hop(double heightInBodies, double vxInBodies)
        {
            return new JumpStep(c =>
            {
                double vy = -Math.Sqrt(2 * c.Gravity * c.H * heightInBodies);
                return new Vec(c.W * vxInBodies * (c.FaceLeft ? -1 : 1), vy);
            });
        }

        Step JumpToLedge(Ledge target, double landX)
        {
            return new JumpStep(c =>
            {
                Ledge l = target;
                if (!World.Refresh(ref l, (int)(c.H * 0.6))) return null;
                double h = c.Y - l.Top;
                if (h < c.H * 0.3) return null;
                double g = c.Gravity;
                double apex = h + c.H * 0.28;
                double vy = -Math.Sqrt(2 * g * apex);
                double t = -vy / g + Math.Sqrt(2 * (apex - h) / g);
                double lx = Math.Max(l.Left + c.BodyHalf, Math.Min(l.Right - c.BodyHalf, landX));
                return new Vec((lx - c.X) / t, vy);
            }, 0.5, true);
        }

        Step[] JumpDownSteps()
        {
            if (!OnLedge) return new Step[0];
            double a, b; Range(out a, out b);
            bool right = (X - a) > (b - X) ? true : false;
            if (Rnd.NextDouble() < 0.3) right = !right;
            IntPtr from = Ledge.Hwnd;
            double edge = right ? b : a;
            return new Step[]
            {
                new MoveStep(edge, false),
                new JumpStep(c => new Vec((right ? 1 : -1) * c.W * 1.4, -Math.Sqrt(2 * c.Gravity * c.H * 0.35)), 0.2, false, from),
            };
        }

        void Decide()
        {
            double act = Act;
            var opts = new List<KeyValuePair<double, Action>>();
            Action<double, Action> add = (w, a) => { if (w > 0) opts.Add(new KeyValuePair<double, Action>(w, a)); };
            // the user's activity mix (Settings window) scales each choice; 1 = the default mix
            Func<int, double> f = i => S.SoloFactor(Kind.Key, i);

            add(28 * f(Mix.Walk), Wander);
            add((OnLedge ? 1.5 : 5 * act) * f(Mix.Zoomies), Zoomies);
            add(20 * f(Mix.Sit), () => Run(new SitStep(R(4, 12))));
            double sleepW = (2.5 + 30 * (1 - Energy) * (1 - Energy)) / act + (UserIdle > 180 ? 20 : 0);
            add(sleepW * f(Mix.Sleep), Sleep);
            add(5 * f(Mix.Stretch), () => Run(new StretchStep(), new SitStep(R(2, 5))));
            add(6 * act * f(Mix.Play), () => Run(new PlayStep(R(3, 7)), new SitStep(R(2, 4))));
            add(3 * act * f(Mix.Hop), () => { Face(Rnd.NextDouble() < 0.5); Run(Hop(R(0.35, 0.7), R(0.8, 1.6))); });
            if (S.ClimbWindows) add((OnLedge ? 4 : 10) * act * f(Mix.Climb), Climb);
            // stuck on a lower monitor? climb back up, especially if the other cats or you are up there
            MonitorEdge up;
            if (HigherMonitor(out up))
            {
                double w = 5;
                foreach (var o in All) if (o != this && up.Area.Contains((int)o.X, (int)o.Y - 4)) w += 20;
                if (up.Area.Contains(Cursor)) w += 8;
                add(w * act * Math.Max(0.4, f(Mix.Climb)), () => ClimbToMonitor(up));
            }
            if (Sp.Has(Anim.Scratch) && !OnLedge) add(3.5 * act * f(Mix.Scratch), Scratch);
            if (Sp.Has(Anim.Eat)) add(1.5 * f(Mix.Eat), Snack);
            if (OnLedge) add(12, () => { var s = new List<Step>(JumpDownSteps()); s.Add(new SitStep(R(2, 5))); Run(s.ToArray()); });
            if (S.ChaseMouse && UserIdle < 4 && chaseCooldown <= 0 && Math.Abs(Cursor.Y - Y) < H * 5)
                add(4 * act * f(Mix.Chase), () => { chaseCooldown = 15; Run(new ChaseStep()); });
            if (UserIdle < 15) add(4 * f(Mix.Visit), () => Visit(false));
            Cat friend = ReachableFriend();
            if (friend != null)
            {
                bool napping = friend.Current is SleepStep;
                add((napping ? 22 : 2) * f(Mix.Friends), () => VisitFriend(friend, napping));
                if (Interaction.Ready && Interaction.CanPair(this, friend) && Interaction.Wanted(this, friend))
                    add(14 * act * f(Mix.Friends), () => { if (!Interaction.TryStart(this, friend)) Wander(); });
            }

            double total = 0;
            foreach (var o in opts) total += o.Key;
            double pick = Rnd.NextDouble() * total;
            foreach (var o in opts)
            {
                pick -= o.Key;
                if (pick <= 0) { o.Value(); break; }
            }
            if (plan.Count == 0) Run(new SitStep(3)); // fallback
        }

        void Wander()
        {
            double a, b; Range(out a, out b);
            double tx = X;
            for (int i = 0; i < 8 && Math.Abs(tx - X) < W * 1.5; i++) tx = R(a, b);
            if (Rnd.NextDouble() < 0.55) Run(new MoveStep(tx, false, 30), new SitStep(R(2, 7)));
            else Run(new MoveStep(tx, false, 30));
        }

        void Zoomies()
        {
            double a, b; Range(out a, out b);
            double far = (X - a) > (b - X) ? a + R(0, W) : b - R(0, W);
            if (Rnd.NextDouble() < 0.4)
            {
                double back = R(a, b);
                Run(new MoveStep(far, true, 15), Hop(0.5, 1.8), new MoveStep(back, true, 15), new SitStep(R(2, 5)));
            }
            else Run(new MoveStep(far, true, 15), new SitStep(R(2, 5)));
        }

        void Sleep()
        {
            var steps = new List<Step>();
            if (OnLedge && Rnd.NextDouble() < 0.5) steps.AddRange(JumpDownSteps());
            steps.Add(new SleepStep(R(25, 80) + (1 - Energy) * 40));
            steps.Add(new StretchStep());
            steps.Add(new SitStep(R(2, 4)));
            Run(steps.ToArray());
        }

        /// <summary>
        /// Up onto a window: jump straight onto its top edge, climb one of its sides from the floor (outside the
        /// window or in front of it), or leap at a side that ends higher up, grab on and climb the rest.
        /// Works from the taskbar and from the top of another window.
        /// </summary>
        void Climb()
        {
            double a, b; Range(out a, out b);
            var ledges = World.FindLedges((int)(H * 0.95));
            IntPtr fg = Native.GetForegroundWindow();
            bool canClimb = Sp.Has(Anim.Climb);
            var options = new List<KeyValuePair<double, Step[]>>();
            Action<double, Step[]> add = (w, st) => options.Add(new KeyValuePair<double, Step[]>(w, st));

            foreach (var l in ledges)
            {
                if (OnLedge && l.Hwnd == Ledge.Hwnd) continue;
                double h = Y - l.Top;
                if (h < H * 1.0) continue;
                double fav = l.Hwnd == fg ? 3 : 1;   // favour the window you're using

                // 1. jump straight up onto the top edge
                if (h <= H * 7.5 && l.Right - W * 0.7 >= a && l.Left + W * 0.7 <= b)
                {
                    double landX = R(l.Left + W * 0.6, Math.Max(l.Left + W * 0.6, l.Right - W * 0.6));
                    double takeoff = ClampToRange(landX + (landX > X ? -1 : 1) * W * 0.4);
                    takeoff = Math.Max(l.Left - W * 0.5, Math.Min(l.Right + W * 0.5, takeoff));
                    add(fav, new[] { new MoveStep(takeoff, Math.Abs(takeoff - X) > W * 5, 20), JumpToLedge(l, landX) });
                }
                if (!canClimb) continue;

                // 2. climb a side, outside or in front of the window
                foreach (bool leftEdge in new[] { true, false })
                    foreach (bool inside in new[] { false, true })
                    {
                        var target = ClimbTarget.OnWindow(l, leftEdge, inside);
                        double edge = target.EdgeX;
                        if (World.AreaAt(edge + (leftEdge ? 2 : -2), l.Top + 2) == null) continue;   // that side is off-screen
                        double cx = target.ClimbX(this);
                        // where the side starts: our floor if the window comes down that far, otherwise its bottom
                        double cling = Math.Min(Y, l.Bottom - H * 0.1);
                        if (cling - l.Top < H * 0.9) continue;
                        if (!World.SideVisible(l.Hwnd, (int)edge, leftEdge, (int)(l.Top + H * 0.3), (int)(cling - H * 0.2))) continue;

                        if (cling >= Y - H * 0.25)
                        {
                            // from the floor: walk over and start climbing
                            if (cx < a - BodyHalf || cx > b + BodyHalf) continue;
                            add(1.6 * fav, new Step[] { new MoveStep(cx, Math.Abs(cx - X) > W * 5, 20), new ClimbStep(target) });
                        }
                        else
                        {
                            // the side ends higher up: leap at it and grab on
                            if (Y - cling > H * 4.5) continue;
                            double dir = target.WallOnRight ? 1 : -1;     // the leap goes toward the wall
                            double takeoff = Math.Max(a, Math.Min(b, cx - dir * W * R(0.9, 1.8)));
                            if (dir * (cx - takeoff) < W * 0.3) continue;
                            add(1.3 * fav, new Step[] { new MoveStep(takeoff, Math.Abs(takeoff - X) > W * 5, 20), new ClimbStep(target, cling) });
                        }
                    }
            }
            // 3. no windows to get onto (e.g. everything maximized): climb partway up a wall and back
            if (canClimb && !OnLedge)
            {
                Step[] wall = WallClimb();
                if (wall != null) add(options.Count == 0 ? 1 : 0.8, wall);
            }
            if (options.Count == 0) { Wander(); return; }

            double total = 0;
            foreach (var o in options) total += o.Key;
            double pick = Rnd.NextDouble() * total;
            foreach (var o in options)
            {
                pick -= o.Key;
                if (pick > 0) continue;
                var steps = new List<Step>(o.Value) { new SitStep(R(3, 8)) };
                Run(steps.ToArray());
                return;
            }
        }

        /// <summary>
        /// Walk to a screen edge or the side of a window that reaches the floor, then climb partway up it.
        /// Returns the steps to walk there and climb (null if there is no wall with room to climb).
        /// </summary>
        Step[] WallClimb()
        {
            double a, b; Range(out a, out b);
            double L = a - BodyHalf, Rt = b + BodyHalf;
            var walls = World.FindWalls(Y, L, Rt, H);
            walls.Add(new Wall { X = (int)Math.Round(L), OnRight = false });
            walls.Add(new Wall { X = (int)Math.Round(Rt), OnRight = true });
            Wall w = walls[Rnd.Next(walls.Count)];
            Rectangle area = World.NearestArea(w.X + (w.OnRight ? -2 : 2), Y - 2);
            double maxUp = Y - area.Top - H * 1.6;
            if (maxUp < H * 1.2) return null;
            double stop = Y - Math.Min(maxUp, H * R(1.5, 4.5));
            var target = ClimbTarget.OnWall(w, stop);
            return new Step[] { new MoveStep(c => target.ClimbX(c), false, 25), new ClimbStep(target) };
        }

        /// <summary>A neighbouring monitor with a higher floor this cat could climb up to (if any).</summary>
        bool HigherMonitor(out MonitorEdge edge)
        {
            edge = new MonitorEdge();
            if (OnLedge || !Sp.Has(Anim.Climb)) return false;
            double a, b; Range(out a, out b);
            var list = World.HigherNeighbours(Y, a - BodyHalf, b + BodyHalf, H, BodyHalf);
            if (list.Count == 0) return false;
            edge = list[Rnd.Next(list.Count)];
            return true;
        }

        /// <summary>Developer aid (--climbtest): climb back up to a higher monitor if possible, else climb a window or wander off to the right.</summary>
        public void DevClimb()
        {
            if (Busy) return;
            MonitorEdge up;
            if (HigherMonitor(out up)) { DevLog("test: monitor climb"); ClimbToMonitor(up); return; }
            if (Rnd.NextDouble() < 0.6) { DevLog("test: window climb"); Climb(); return; }
            double a, b; Range(out a, out b);
            DevLog("test: walk right");
            Run(new MoveStep(b, true, 30), new SitStep(2));
        }

        /// <summary>Climbs up the edge to a monitor whose floor is higher (e.g. back from a lower screen).</summary>
        void ClimbToMonitor(MonitorEdge m)
        {
            var target = ClimbTarget.OnMonitor(m);
            double cx = target.ClimbX(this);
            Run(new MoveStep(cx, Math.Abs(cx - X) > W * 5, 25), new ClimbStep(target), new SitStep(R(3, 6)));
        }

        void Scratch()
        {
            if (OnLedge || !Sp.Has(Anim.Scratch)) { Wander(); return; }
            double a, b; Range(out a, out b);
            double L = a - BodyHalf, Rt = b + BodyHalf;
            var walls = World.FindWalls(Y, L, Rt, H);
            walls.Add(new Wall { X = (int)Math.Round(L), OnRight = false });
            walls.Add(new Wall { X = (int)Math.Round(Rt), OnRight = true });
            Wall w = walls[Rnd.Next(walls.Count)];
            double approach = ClampToRange(w.X + (w.OnRight ? -1 : 1) * BodyHalf);
            Run(new MoveStep(approach, Math.Abs(approach - X) > W * 6, 25), new ScratchStep(w, R(2.5, 4.5)), new SitStep(R(2, 5)));
        }

        void Snack()
        {
            if (!Sp.Has(Anim.Eat)) { Wander(); return; }
            Run(new EatStep(R(4, 7)), new SitStep(R(3, 6), Pick("*lick*", "Mrrp ♥", null)));
        }

        public void PlaceOnLedge(Ledge l, double x)
        {
            Airborne = false; VX = VY = 0;
            OnLedge = true; Ledge = l;
            Y = l.Top;
            X = Math.Max(l.Left + BodyHalf * 0.5, Math.Min(l.Right - BodyHalf * 0.5, x));
        }

        /// <summary>Another cat standing on the same surface that we could walk over to.</summary>
        Cat ReachableFriend()
        {
            if (Busy || Duo != null) return null;
            double a, b; Range(out a, out b);
            Cat best = null;
            foreach (var o in All)
            {
                if (o == this || o.Busy || o.Duo != null) continue;
                bool sameSurface = OnLedge ? o.OnLedge && o.Ledge.Hwnd == Ledge.Hwnd : !o.OnLedge && Math.Abs(o.Y - Y) < 3;
                if (!sameSurface || o.X < a - W || o.X > b + W) continue;
                if (best == null || Math.Abs(o.X - X) < Math.Abs(best.X - X)) best = o;
            }
            return best;
        }

        /// <summary>Walk over to the other cat; say hello, or curl up next to it if it is napping.</summary>
        void VisitFriend(Cat friend, bool napping)
        {
            double side = X < friend.X ? -1 : 1;
            double gap = (W + friend.W) * 0.36;
            double tx = ClampToRange(friend.X + side * gap);
            if (Math.Abs(tx - friend.X) < gap * 0.8) tx = ClampToRange(friend.X - side * gap); // no room on our side
            var greet = new SitStep(R(4, 9), Pick("Mrrp!", "Mew~", "♥"));
            if (napping)
                Run(new MoveStep(tx, false, 25), new FaceStep(friend.X), new SleepStep(R(30, 80)), new StretchStep(), new SitStep(R(2, 4)));
            else
                Run(new MoveStep(tx, Math.Abs(tx - X) > W * 6, 25), new FaceStep(friend.X), greet);
        }

        void Visit(bool urgent)
        {
            double tx = ClampToRange(Cursor.X + (X < Cursor.X ? -1 : 1) * W * 0.55);
            bool run = urgent || Math.Abs(tx - X) > W * 6;
            Run(new MoveStep(tx, run, 25), new SitStep(R(4, 9), Pick("Mew?", "Mrrp?", "Meow~")));
        }

        // ----------------------------------------------------------------------
        // Reactions to the user
        // ----------------------------------------------------------------------
        void TickChaseTrigger(double dt)
        {
            if (!S.ChaseMouse || Busy || chaseCooldown > 0 || Current == null || !Current.Interruptible)
            {
                chaseInterest = Math.Max(0, chaseInterest - dt);
                return;
            }
            double dx = Cursor.X - X, dy = Y - Cursor.Y;
            bool near = Math.Abs(dx) < W * 7 && dy > -H * 0.6 && dy < H * 4.5;
            if (near && CursorSpeed > W * 8) chaseInterest += dt * (0.5 + 0.5 * Act);
            else chaseInterest = Math.Max(0, chaseInterest - dt * 0.4);
            if (chaseInterest > 0.7)
            {
                chaseInterest = 0;
                chaseCooldown = 16 / Act + R(0, 12);
                Say("!", 0.8);
                Run(new ChaseStep());
            }
        }

        public void OnHover(double distance)
        {
            if (Busy) return;
            petMeter = Math.Min(petMeter + distance, W * 5);
        }

        void TickPetting(double dt)
        {
            petMeter = Math.Max(0, petMeter - dt * W * 1.1);
            bool was = Petting;
            if (!Petting && petMeter > W * 2.2) Petting = true;
            else if (Petting && petMeter < W * 0.6) Petting = false;
            if (!Petting || Busy) { petTime = Math.Max(0, petTime - dt); return; }

            if (!was)
            {
                if (Current is MoveStep && Current.Interruptible) Run(new SitStep(5));
                Say(Pick("purr~", "prrrr…", "♥"), 1.6);
            }
            petTime += dt;
            heartT -= dt;
            if (heartT <= 0) { SpawnHeart(); heartT = R(0.3, 0.55); }
            var sit = Current as SitStep;
            if (sit != null) sit.Extend(2.5);
            var sleep = Current as SleepStep;
            if (sleep != null) sleep.Extend(3);
            var play = Current as PlayStep;
            if (play != null) play.Extend(1);
            if (petTime > 6 && sit != null && Rnd.NextDouble() < dt * 0.3)
            {
                petTime = 0;
                Say("Mrrrp ♥");
                Run(new PlayStep(R(3, 5)), new SitStep(3));
            }
        }

        void TickChatter(double dt)
        {
            chatterT -= dt;
            if (chatterT > 0) return;
            chatterT = R(100, 300);
            if (Current is SitStep) Say(Pick("Mrrp.", "Mew", "*purr*", "Meow"));
        }

        public void OnClick()
        {
            clickTimes.Add(Time);
            clickTimes.RemoveAll(t => Time - t > 2.2);
            if (Busy) return;
            if (clickTimes.Count >= 4) { clickTimes.Clear(); Annoyed(); return; }

            if (Current is SleepStep)
            {
                Say("!?", 1.4);
                SpawnSparks(6);
                Run(Hop(0.55, 0), new SitStep(R(4, 7)));
                return;
            }
            FaceToward(Cursor.X);
            if (Current is PlayStep)
            {
                SpawnHeart(); SpawnHeart();
                Say(Pick("Mrrp!", "♥"));
                ((PlayStep)Current).Extend(1.5);
                return;
            }
            double r = Rnd.NextDouble();
            if (r < 0.45)
            {
                Say(Pick("Meow!", "Mew!", "Mrrp?", "Meow?"));
                SpawnHeart(); SpawnHeart();
                var sit = Current as SitStep;
                if (sit != null) sit.Extend(3); else Run(new SitStep(R(3, 6)));
            }
            else if (r < 0.65) { Say("Mrrrp~"); Run(new PlayStep(R(2.5, 4.5)), new SitStep(2.5)); }
            else if (r < 0.85) { Say("!"); SpawnSparks(5); Run(Hop(0.5, 0), new SitStep(3)); }
            else { Say("*yawn*"); Run(new StretchStep(), new SitStep(3)); }
        }

        void Annoyed()
        {
            Say("Hss!", 1.5);
            double a, b; Range(out a, out b);
            double target = Cursor.X < X ? b - R(0, W * 2) : a + R(0, W * 2);
            chaseCooldown = 40;
            Run(new MoveStep(target, true, 8), new SitStep(R(4, 7)));
        }

        public void BeginDrag()
        {
            Dragging = true; Airborne = false; OnLedge = false; VX = VY = 0;
            Run(new DraggedStep());
            Say(Pick("Mew?!", "!", "Mrow?"), 1.2);
        }

        public void DragTo(double x, double y) { X = x; Y = y; }

        public void EndDrag(double vx, double vy)
        {
            Dragging = false;
            double cap = H * 28;
            vx = Math.Max(-cap, Math.Min(cap, vx));
            vy = Math.Max(-cap, Math.Min(cap, vy));
            Launch(vx, vy, IntPtr.Zero);
            if (Math.Abs(vx) + Math.Abs(vy) > H * 14) Say("Wheee!", 1.2);
            Run(new FallStep(), new SitStep(R(2, 4)));
        }

        public void OnRightClick()
        {
            if (Busy || Current is SleepStep) return;
            Run(new SitStep(R(5, 8)));
        }

        // ---- menu commands ----
        public void CmdComeHere() { if (!Busy) Visit(true); }
        public void CmdSleep()
        {
            if (Busy) return;
            Run(new SleepStep(R(40, 90)), new StretchStep(), new SitStep(3));
        }
        public void CmdPlay() { if (!Busy) Run(new PlayStep(R(4, 7)), new SitStep(3)); }
        public void CmdStretch() { if (!Busy) Run(new StretchStep(), new SitStep(3)); }
        public void CmdZoomies() { if (!Busy) Zoomies(); }
        public void CmdSit() { if (!Busy) Run(new SitStep(R(8, 15))); }
        public void CmdChase() { if (!Busy) { chaseCooldown = 10; Run(new ChaseStep()); } }
        public void CmdFeed()
        {
            if (Busy || !Sp.Has(Anim.Eat)) return;
            Say(Pick("Food!", "Mrrp!!", "Meow!"), 1.4);
            Run(new EatStep(R(5, 8)), new SitStep(R(3, 6), Pick("*lick*", "♥")));
        }
        public void CmdScratch() { if (!Busy) Scratch(); }

        /// <summary>Entrance: drop in from the top of the screen.</summary>
        public void Spawn(System.Drawing.Rectangle area)
        {
            X = R(area.Left + W, area.Right - W);
            Y = area.Top + H * 0.9;
            FaceLeft = Rnd.NextDouble() < 0.5;
            Launch(0, 0, IntPtr.Zero);
            Run(new FallStep(), new SitStep(4, "Mew!"));
        }
    }
}
