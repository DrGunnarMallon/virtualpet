using System;
using System.Collections.Generic;
using System.Drawing;
using System.Linq;

namespace DesktopCat
{
    /// <summary>What a cat's window draws while it hosts a two-cat animation.</summary>
    internal sealed class DuoView
    {
        public Bitmap Frame, Prev;
        public int Pad;              // empty pixels below the feet in the frame
        public double Mix;           // 0 = single sprites only, 1 = duo frame only
        public double PrevFade = 1;  // cross-fade between consecutive duo clips
        public double AnchorX;       // screen x of the pair's anchor (cell centre)
        public double HeartX;        // screen x between the two cats' heads
    }

    /// <summary>
    /// A shared moment between the two cats: they gather, cross-fade into a two-cat animation
    /// (played in the left cat's window while the right cat's window goes blank), possibly chain a
    /// few clips, then cross-fade back to their own sprites exactly where the animation left them.
    /// </summary>
    internal sealed class Interaction
    {
        sealed class Item { public DuoClip Clip; public bool Mirror; public double ChaseDist; public int Dir; }

        public enum Phase { Gathering, FadeIn, Playing, FadeOut, Done, Cancelled }

        public readonly Cat L, R;
        readonly List<Item> items = new List<Item>();
        readonly DuoView view = new DuoView();
        public Phase State { get; private set; }
        public double PairX;
        public bool Over { get { return State == Phase.Done || State == Phase.Cancelled; } }

        bool readyL, readyR;
        double phaseT, gatherT, clipT, traveled;
        int item, lastCol = -1, chaseStage;
        double heartT, frameL, frameR;
        static double nextAllowed;   // wall-clock seconds (shared cooldown)
        const double FadeTime = 0.25;

        static double Clock { get { return Environment.TickCount / 1000.0; } }

        readonly List<DuoClip> Clips;

        Interaction(Cat left, Cat right) { L = left; R = right; Clips = CatLibrary.Current.ClipsFor(L.Kind, R.Kind); }

        // =====================================================================
        // Starting
        // =====================================================================
        public static bool Ready
        {
            get { return Clock >= nextAllowed; }
        }

        public static bool CanPair(Cat a, Cat b, bool forced = false)
        {
            if (a == null || b == null || a == b) return false;
            if (forced) { if (a.Duo != null) a.Duo.Cancel(a); if (b.Duo != null) b.Duo.Cancel(b); }
            if (a.Duo != null || b.Duo != null) return false;
            if (CatLibrary.Current == null || CatLibrary.Current.ClipsFor(a.Kind, b.Kind).Count == 0) return false;
            if (a.Busy || b.Busy || a.OnLedge || b.OnLedge || Math.Abs(a.Y - b.Y) > 3) return false;
            if (!forced && b.Current != null && (!b.Current.Interruptible || b.Current is SleepStep)) return false;
            return true;
        }

        /// <summary>Does the interaction mix leave anything these two cats have sheets for?</summary>
        public static bool Wanted(Cat a, Cat b)
        {
            if (CatLibrary.Current == null) return false;
            double[] mix = a.S.MixFor(a.Kind.Key).Duo;
            return CatLibrary.Current.ClipsFor(a.Kind, b.Kind).Any(c => mix[(int)c.Type] > 0);
        }

        public static void Cooldown(double activity)
        {
            nextAllowed = Clock + (35 + Cat.Rnd.NextDouble() * 50) / Math.Max(0.4, activity);
        }

        /// <summary>Plans an interaction between two cats and puts both on it. Returns false if it can't happen here.</summary>
        /// <param name="force">Asked for from the menu: ignore the cooldown and play this kind of interaction.</param>
        public static bool TryStart(Cat a, Cat b, DuoType? force = null)
        {
            bool forced = force != null;
            if ((!forced && !Ready) || !CanPair(a, b, forced)) return false;
            Cat left = a.X <= b.X ? a : b, right = left == a ? b : a;
            var I = new Interaction(left, right);
            if (!I.Plan(a, force)) return false;

            left.Duo = right.Duo = I;
            Cooldown(a.Act);
            I.Launch(left, true);
            I.Launch(right, false);
            return true;
        }

        bool Plan(Cat initiator, DuoType? force)
        {
            var script = new List<DuoType>();
            if (force != null) script.Add(force.Value);
            else
            {
                // pick by the user's interaction mix (Settings window), among the kinds this pair has sheets for
                double[] mix = initiator.S.MixFor(initiator.Kind.Key).Duo;
                Func<DuoType, double> w = t => Clips.Any(c => c.Type == t) ? mix[(int)t] : 0;
                Func<DuoType, double, bool> maybe = (t, p) => w(t) > 0 && Cat.Rnd.NextDouble() < p;
                var types = (DuoType[])Enum.GetValues(typeof(DuoType));
                double total = types.Sum(t => w(t));
                if (total <= 0) return false;
                double r = Cat.Rnd.NextDouble() * total;
                DuoType first = types.First(t => w(t) > 0);
                foreach (var t in types) { if (w(t) <= 0) continue; first = t; r -= w(t); if (r <= 0) break; }

                // and sometimes one thing leads to another
                script.Add(first);
                switch (first)
                {
                    case DuoType.Greet: if (maybe(DuoType.Groom, 0.55)) script.Add(DuoType.Groom); break;
                    case DuoType.Play: if (maybe(DuoType.Chase, 0.35)) script.Add(DuoType.Chase); break;
                    case DuoType.Stare:
                        if (maybe(DuoType.Fight, 0.45)) { script.Add(DuoType.Fight); if (maybe(DuoType.Chase, 0.9)) script.Add(DuoType.Chase); }
                        break;
                    case DuoType.Fight: if (maybe(DuoType.Chase, 0.7)) script.Add(DuoType.Chase); break;
                }
            }

            // where will the pair be? midway between the cats, kept on the floor
            double min, max;
            L.Range(out min, out max);
            PairX = (L.X + R.X) / 2;

            foreach (var t in script)
            {
                Item it = t == DuoType.Chase ? PickChase() : PickClip(t);
                if (it != null) items.Add(it);
            }
            if (items.Count == 0) return false;

            double l0, r0;
            Offsets(items[0], 0, out l0, out r0);
            PairX = Math.Max(min - l0, Math.Min(max - r0, PairX));
            if (R.X - L.X > (max - min) * 0.9) return false; // too far apart, e.g. different monitors

            // chases need room to run: resolve direction and distance now
            for (int i = 0; i < items.Count; i++)
            {
                if (items[i].Clip.Type != DuoType.Chase) continue;
                if (!FitChase(items[i], min, max))
                {
                    var other = PickChase(items[i].Dir > 0 ? R : L); // swap roles = other direction
                    if (other == null || !FitChase(other, min, max)) { items.RemoveAt(i); i--; continue; }
                    items[i] = other;
                }
            }
            return items.Count > 0;
        }

        Item PickClip(DuoType t)
        {
            var options = Clips.Where(c => c.Type == t).ToList();
            if (options.Count == 0) return null;
            DuoClip clip = options[Cat.Rnd.Next(options.Count)];
            return new Item { Clip = clip, Mirror = clip.LeftKey != L.Kind.Key };
        }

        /// <summary>A chase with the given (or a random) chaser. The fleeing cat runs ahead, so the direction follows from who is where.</summary>
        Item PickChase(Cat chaser = null)
        {
            if (chaser == null) chaser = Cat.Rnd.NextDouble() < 0.5 ? L : R;
            int dir = chaser == L ? +1 : -1;
            // a mirrored chase runs the other way with the cats swapped
            var options = new List<Item>();
            foreach (var c in Clips.Where(c => c.Type == DuoType.Chase))
                foreach (bool m in new[] { false, true })
                    if ((m ? c.RightKey : c.LeftKey) == L.Kind.Key && (m ? -c.Dir : c.Dir) == dir)
                        options.Add(new Item { Clip = c, Mirror = m, Dir = dir });
            if (options.Count == 0) return null;
            int unmirrored = options.Count(o => !o.Mirror);
            if (unmirrored > 0) options.RemoveAll(o => o.Mirror); // prefer the frames as drawn
            return options[Cat.Rnd.Next(options.Count)];
        }

        bool FitChase(Item it, double min, double max)
        {
            double l, r;
            Offsets(it, 0, out l, out r);
            double room = it.Dir > 0 ? max - (PairX + r) : (PairX + l) - min;
            if (room < L.W * 3) return false;
            it.ChaseDist = Math.Min(room - L.W * 0.3, L.W * (5 + Cat.Rnd.NextDouble() * 6));
            return true;
        }

        void Offsets(Item it, int col, out double l, out double r)
        {
            it.Clip.Pair.Centers(it.Clip.Row, col, it.Mirror, out l, out r);
        }

        /// <summary>Which way a cat faces at the start of a clip: along the run for chases, otherwise at its partner.</summary>
        static bool StartFacing(Item it, bool left)
        {
            return it.Clip.Type == DuoType.Chase ? it.Dir < 0 : !left;
        }

        static void PoseFrame(Posture p, out int row, out int col) { PairSheet.PoseFrame(p, out row, out col); }

        /// <summary>How far the visible body of a cat's single sprite sits from its X (the sprites aren't perfectly centred).</summary>
        static double BodyOffset(Cat c, Posture p, bool faceLeft)
        {
            int row, col; PoseFrame(p, out row, out col);
            Rectangle b = c.Sp.Bounds(row, col, faceLeft);
            return b.Left + b.Width / 2.0 - c.W / 2.0;
        }

        Posture StartPosture(Item it, bool left) { return (left ^ it.Mirror) ? it.Clip.StartL : it.Clip.StartR; }
        Posture EndPosture(Item it, bool left) { return (left ^ it.Mirror) ? it.Clip.EndL : it.Clip.EndR; }

        /// <summary>Gives one cat its part: walk to the spot, take the pose, play, then carry on.</summary>
        void Launch(Cat c, bool left)
        {
            Item first = items[0], last = items[items.Count - 1];
            double l0, r0;
            Offsets(first, 0, out l0, out r0);
            Posture start = StartPosture(first, left), end = EndPosture(last, left);
            bool faceLeft = StartFacing(first, left);
            double spot = PairX + (left ? l0 : r0) - BodyOffset(c, start, faceLeft);

            var steps = new List<Step>
            {
                new GatherStep(this, spot),
                new PoseStep(this, start, faceLeft),
                new DuoStep(this, end),
            };
            steps.AddRange(Afterwards(c, left, last, end));
            c.RunDuo(steps.ToArray());
        }

        IEnumerable<Step> Afterwards(Cat c, bool left, Item last, Posture end)
        {
            switch (last.Clip.Type)
            {
                case DuoType.Fight:
                {
                    // part ways, a bit huffy
                    double away = left ? -1 : 1;
                    yield return new MoveStep(cc => cc.ClampToRange(PairX + away * cc.W * (2.5 + Cat.Rnd.NextDouble() * 2)), false, 10);
                    yield return new SitStep(3 + Cat.Rnd.NextDouble() * 4);
                    break;
                }
                case DuoType.Groom:
                    if (end == Posture.Lying) { yield return new SleepStep(20 + Cat.Rnd.NextDouble() * 40); yield return new StretchStep(); }
                    else if (Cat.Rnd.NextDouble() < 0.35) { yield return new SleepStep(20 + Cat.Rnd.NextDouble() * 30); yield return new StretchStep(); }
                    yield return new SitStep(2 + Cat.Rnd.NextDouble() * 4);
                    break;
                default:
                    yield return new SitStep(3 + Cat.Rnd.NextDouble() * 5);
                    break;
            }
        }

        // =====================================================================
        // Running (driven by both cats' steps; the left cat does the work)
        // =====================================================================
        public void MarkReady(Cat c)
        {
            if (c == L) readyL = true; else readyR = true;
        }

        public void Tick(Cat c, double dt)
        {
            if (Over) return;
            if (State == Phase.Gathering)
            {
                gatherT += dt / 2; // ticked by both cats
                if (gatherT > 20) { Cancel(null); return; }
                if (!(readyL && readyR) || c != L) return;
                // both in place: cross-fade into the shared animation
                State = Phase.FadeIn; phaseT = 0;
                item = 0; clipT = 0; lastCol = -1; chaseStage = 0; traveled = 0;
                ShowFrame(items[0], 0, false);
                view.Mix = 0; view.Prev = null; view.PrevFade = 1;
                L.DuoView = view;
                return;
            }
            if (c != L) return;

            if (view.PrevFade < 1) view.PrevFade = Math.Min(1, view.PrevFade + dt / 0.25);
            switch (State)
            {
                case Phase.FadeIn:
                    phaseT += dt;
                    SetMix(Math.Min(1, phaseT / FadeTime));
                    if (phaseT >= FadeTime) { State = Phase.Playing; OnClipStart(items[0]); }
                    break;
                case Phase.Playing:
                    Advance(dt);
                    break;
                case Phase.FadeOut:
                    phaseT += dt;
                    SetMix(Math.Max(0, 1 - phaseT / FadeTime));
                    if (phaseT >= FadeTime) Finish(Phase.Done);
                    break;
            }
        }

        void SetMix(double m)
        {
            view.Mix = m;
            L.SoloAlpha = R.SoloAlpha = 1 - m;
        }

        void Advance(double dt)
        {
            Item it = items[item];
            DuoClip clip = it.Clip;
            int col;

            if (clip.Type == DuoType.Chase)
            {
                clipT += dt;
                if (chaseStage == 0) { col = 0; if (clipT > 0.12) { chaseStage = 1; clipT = 0; } }
                else if (chaseStage == 1)
                {
                    col = clip.Seq[(int)(clipT * clip.Fps) % clip.Seq.Length];
                    double ramp = Math.Min(1, clipT / 0.3);
                    double step = L.RunSpeed * 0.95 * ramp * dt;
                    PairX += it.Dir * step;
                    traveled += step;
                    if (traveled >= it.ChaseDist) { chaseStage = 2; clipT = 0; }
                }
                else { col = 0; if (clipT > 0.25) { NextClip(); return; } }
            }
            else
            {
                clipT += dt * clip.Fps;
                int i = (int)clipT;
                if (i >= clip.Seq.Length) { NextClip(); return; }
                col = clip.Seq[i];
            }
            ShowFrame(it, col, true);
            Effects(it, col, dt);
        }

        void ShowFrame(Item it, int col, bool movePair)
        {
            view.Frame = it.Clip.Pair.Frame(it.Clip.Row, col, it.Mirror);
            view.Pad = it.Clip.Pair.PadBottomScaled;
            double l, r;
            Offsets(it, col, out l, out r);
            view.AnchorX = PairX;
            view.HeartX = PairX + (l + r) / 2;
            frameL = l; frameR = r;
            if (movePair) { L.X = PairX + l; R.X = PairX + r; }
        }

        void NextClip()
        {
            if (item + 1 < items.Count)
            {
                view.Prev = view.Frame; view.PrevFade = 0;
                item++; clipT = 0; lastCol = -1; chaseStage = 0; traveled = 0;
                ShowFrame(items[item], 0, true);
                OnClipStart(items[item]);
                return;
            }
            // done: put the single cats in their end poses and fade back to them
            Item last = items[item];
            PoseSingles(last, true);
            State = Phase.FadeOut; phaseT = 0;
        }

        void PoseSingles(Item it, bool atEnd)
        {
            foreach (var c in new[] { L, R })
            {
                bool left = c == L;
                Posture p = atEnd ? EndPosture(it, left) : StartPosture(it, left);
                bool faceLeft = StartFacing(it, left);
                c.Face(faceLeft);
                int row, col; PoseFrame(p, out row, out col);
                c.Hold(row, col, false);
                c.Fade = 1;
                c.Posture = p;
                c.X = c.ClampToRange(PairX + (left ? frameL : frameR) - BodyOffset(c, p, faceLeft));
            }
        }

        void OnClipStart(Item it)
        {
            switch (it.Clip.Type)
            {
                case DuoType.Chase: L.Say("!", 0.9); break;
                case DuoType.Play: L.Say(Pick("Mrrp!", "Mew!", "Mrrrow~"), 1.6); break;
                case DuoType.Greet: L.Say(Pick("Mrrp?", "Mew~", "Prrt!"), 1.6); break;
                case DuoType.Groom: L.Say(Pick("purr~", "prrrr…", "♥"), 1.8); break;
                case DuoType.Stare: L.Say("…", 2.0); break;
                case DuoType.Fight: break;
            }
        }

        void Effects(Item it, int col, double dt)
        {
            bool newCol = col != lastCol;
            lastCol = col;
            double f = col / (double)it.Clip.N;
            int n = it.Clip.N;
            switch (it.Clip.Type)
            {
                case DuoType.Greet:
                    if (newCol && col == n / 2) { L.SpawnHeart(); L.SpawnHeart(); }
                    break;
                case DuoType.Groom:
                    heartT -= dt;
                    if (f >= 0.25 && f < 0.75 && heartT <= 0) { L.SpawnHeart(); heartT = 0.55 + Cat.Rnd.NextDouble() * 0.4; }
                    break;
                case DuoType.Fight:
                    if (newCol && col == n * 3 / 8) L.Say(Pick("Hss!", "Rrrow!", "Hiss!"), 1.4);
                    if (newCol && f >= 0.5 && f < 0.625 && col % 2 == 0) L.SpawnSparks(4);
                    break;
                case DuoType.Play:
                    if (newCol && col == n / 2 && Cat.Rnd.NextDouble() < 0.5) L.SpawnHeart();
                    break;
            }
        }

        static string Pick(params string[] s) { return s[Cat.Rnd.Next(s.Length)]; }

        /// <summary>Stops early (a cat was clicked, dragged, fell, or was sent away). Safe to call twice.</summary>
        public void Cancel(Cat by)
        {
            if (Over) return;
            bool showing = L.DuoView != null;
            if (showing)
            {
                // leave both cats where the animation had them
                Item it = items[Math.Min(item, items.Count - 1)];
                PoseSingles(it, State == Phase.FadeOut);
            }
            Finish(Phase.Cancelled);
        }

        void Finish(Phase how)
        {
            State = how;
            L.DuoView = null;
            L.SoloAlpha = R.SoloAlpha = 1;
            if (L.Duo == this) L.Duo = null;
            if (R.Duo == this) R.Duo = null;
            if (how == Phase.Cancelled) Cooldown(1);
        }
    }

    // =========================================================================
    // The cats' parts
    // =========================================================================

    /// <summary>Walk to this cat's spot for the interaction.</summary>
    internal sealed class GatherStep : Step
    {
        readonly Interaction I;
        readonly double spot;
        public GatherStep(Interaction i, double spot)
        {
            I = i; this.spot = spot;
            Need = Posture.Standing; Result = Posture.Standing; Interruptible = false;
        }
        protected override bool Update(Cat c, double dt)
        {
            if (I.Over) return true;
            I.Tick(c, dt);
            bool far = Math.Abs(spot - c.X) > c.W * 5;
            double speed = far ? c.RunSpeed : c.WalkSpeed * 1.15;
            bool arrived = c.MoveToward(spot, speed, dt);
            if (far) c.Loop(Anim.Run, Cat.RunCycle); else c.Loop(Anim.Walk, Cat.WalkCycle * 0.9);
            c.AnimRate = Math.Max(0.3, c.CurSpeed / speed);
            return arrived;
        }
        public override void End(Cat c) { c.CurSpeed = 0; }
    }

    /// <summary>Take the starting pose, face the partner and wait for it.</summary>
    internal sealed class PoseStep : Step
    {
        readonly Interaction I;
        readonly bool faceLeft;
        public PoseStep(Interaction i, Posture p, bool faceLeft)
        {
            I = i; this.faceLeft = faceLeft;
            Need = p; Result = p; Interruptible = false;
        }
        public override void Begin(Cat c)
        {
            if (I.Over) return;
            c.Face(faceLeft);
            int row, col; PairSheet.PoseFrame(Need, out row, out col);
            c.Hold(row, col);
        }
        protected override bool Update(Cat c, double dt)
        {
            if (I.Over) return true;
            I.MarkReady(c);
            I.Tick(c, dt);
            return I.State != Interaction.Phase.Gathering;
        }
    }

    /// <summary>Takes part in the shared animation until it ends.</summary>
    internal sealed class DuoStep : Step
    {
        readonly Interaction I;
        public DuoStep(Interaction i, Posture end) { I = i; Result = end; Interruptible = false; }
        protected override bool Update(Cat c, double dt)
        {
            I.Tick(c, dt);
            return I.Over;
        }
    }
}
