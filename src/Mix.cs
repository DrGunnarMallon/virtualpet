using System;

namespace DesktopCat
{
    /// <summary>
    /// The activities and interactions whose share the user can set (Settings window). Each mix is a set
    /// of percentages that always add up to 100; changing one rescales the others.
    /// </summary>
    internal static class Mix
    {
        internal sealed class Item
        {
            public string Key, Name, Hint;
            public double Weight;   // relative default share
            public Item(string key, string name, double weight, string hint) { Key = key; Name = name; Weight = weight; Hint = hint; }
        }

        // indices into Solo (and each cat's Settings.CatMix.Solo)
        public const int Walk = 0, Zoomies = 1, Sit = 2, Sleep = 3, Stretch = 4, Play = 5, Hop = 6, Climb = 7,
                         Chase = 8, Visit = 9, Scratch = 10, Eat = 11, Friends = 12;

        public static readonly Item[] Solo =
        {
            new Item("walk",    "Walking around",        28,  "Strolls to a new spot, often sits there for a while."),
            new Item("zoomies", "Zoomies",                5,  "Sudden sprints across the screen."),
            new Item("sit",     "Sitting && watching",   20,  "Sits, blinks and looks around."),
            new Item("sleep",   "Napping",               10,  "Curls up for a nap. Cats still get sleepier when tired or when you're away."),
            new Item("stretch", "Stretching",             5,  "A big stretch."),
            new Item("play",    "Playing",                6,  "Rolls on its back and bats at the air."),
            new Item("hop",     "Hopping",                3,  "Little jumps."),
            new Item("climb",   "Climbing on windows",   10,  "Jumps or climbs onto window edges (if climbing is switched on)."),
            new Item("chase",   "Hunting the cursor",     4,  "Stalks and pounces on your mouse cursor (if chasing is switched on)."),
            new Item("visit",   "Coming to see you",      4,  "Walks over to your cursor while you're using the computer."),
            new Item("scratch", "Scratching",           3.5,  "Sharpens its claws on screen edges and window sides."),
            new Item("eat",     "Snacking",             1.5,  "Eats from its little bowl."),
            new Item("friends", "Time with other cats",  16,  "Visits, naps next to and interacts with other cats on screen."),
        };

        /// <summary>In the order of <see cref="DuoType"/>.</summary>
        public static readonly Item[] Duo =
        {
            new Item("chase", "Chasing each other", 16, "One cat chases the other across the screen."),
            new Item("play",  "Playing together",   18, "Rolling around and pawing at each other."),
            new Item("fight", "Play-fighting",      10, "Rearing up and boxing. Often ends in a chase."),
            new Item("greet", "Saying hello",       24, "Nose touch. Often turns into grooming."),
            new Item("groom", "Grooming",           18, "One cat grooms the other."),
            new Item("stare", "Stare-offs",         14, "A tense stare. May escalate into a play-fight."),
        };

        /// <summary>The default percentages of a mix.</summary>
        public static double[] Defaults(Item[] items)
        {
            var m = new double[items.Length];
            for (int i = 0; i < items.Length; i++) m[i] = items[i].Weight;
            Normalize(m);
            return m;
        }

        /// <summary>Scales a mix to add up to 100. Returns false if it is all zero.</summary>
        public static bool Normalize(double[] m)
        {
            double sum = 0;
            foreach (double v in m) sum += Math.Max(0, v);
            if (sum <= 0) return false;
            for (int i = 0; i < m.Length; i++) m[i] = Math.Max(0, m[i]) * 100 / sum;
            return true;
        }

        /// <summary>
        /// Sets one entry to a percentage and rescales all the others in proportion, so the mix still adds up
        /// to 100. If the others were all zero they share the rest equally.
        /// </summary>
        public static void Set(double[] m, int index, double percent)
        {
            percent = Math.Max(0, Math.Min(100, percent));
            double others = 0;
            for (int i = 0; i < m.Length; i++) if (i != index) others += m[i];
            double rest = 100 - percent;
            for (int i = 0; i < m.Length; i++)
            {
                if (i == index) continue;
                m[i] = others > 1e-9 ? m[i] * rest / others : rest / (m.Length - 1);
            }
            m[index] = percent;
        }

        /// <summary>Whole-number percentages for display that add up to exactly 100 (largest remainders get rounded up).</summary>
        public static int[] Rounded(double[] m)
        {
            var r = new int[m.Length];
            var rem = new double[m.Length];
            int total = 0;
            for (int i = 0; i < m.Length; i++) { r[i] = (int)Math.Floor(m[i]); rem[i] = m[i] - r[i]; total += r[i]; }
            while (total < 100)
            {
                int best = 0;
                for (int i = 1; i < m.Length; i++) if (rem[i] > rem[best]) best = i;
                r[best]++; rem[best] = -1; total++;
            }
            return r;
        }
    }
}
