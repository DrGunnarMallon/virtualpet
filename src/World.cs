using System;
using System.Collections.Generic;
using System.Drawing;
using System.Windows.Forms;

namespace DesktopCat
{
    /// <summary>A horizontal surface the cat can stand on: the top edge of a window.</summary>
    internal struct Ledge
    {
        public IntPtr Hwnd;
        public int Left, Right, Top;
        public int RawLeft; // un-clamped window left, used to follow window moves
        public int RawRight, Bottom;
    }

    /// <summary>The edge between the screen a cat is on and a neighbouring screen whose floor is higher.</summary>
    internal struct MonitorEdge
    {
        public double X;          // the edge
        public bool WallOnRight;  // the higher screen is to the right of the climbing cat
        public double TopY;       // the higher floor
        public double LandX;      // where the cat ends up on it
        public Rectangle Area;    // the higher screen's working area
    }

    /// <summary>Something upright the cat can scratch: a screen edge or a window's side.</summary>
    internal struct Wall
    {
        public int X;
        public bool OnRight;   // the wall is to the right of the cat
        public IntPtr Hwnd;    // zero for screen edges
    }

    /// <summary>Knows about monitors, the taskbar floor and window ledges.</summary>
    internal static class World
    {
        /// <summary>Windows of all cats; they are see-through for ledge and visibility checks.</summary>
        public static readonly HashSet<IntPtr> OwnHandles = new HashSet<IntPtr>();

        static readonly HashSet<string> ShellClasses = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            "Progman", "WorkerW", "Shell_TrayWnd", "Shell_SecondaryTrayWnd", "NotifyIconOverflowWindow",
            "Windows.UI.Core.CoreWindow", "ForegroundStaging", "MultitaskingViewFrame", "TaskListThumbnailWnd",
            "XamlExplorerHostIslandWindow", "TopLevelWindowForOverflowXamlIsland",
        };

        /// <summary>Working area (screen minus taskbar) of the monitor containing the point, or null.</summary>
        public static Rectangle? AreaAt(double x, double y)
        {
            var p = new Point((int)Math.Floor(x), (int)Math.Floor(y));
            foreach (var s in Screen.AllScreens)
                if (s.Bounds.Contains(p)) return s.WorkingArea;
            return null;
        }

        /// <summary>Working area of the monitor nearest to the point.</summary>
        public static Rectangle NearestArea(double x, double y)
        {
            return Screen.FromPoint(new Point((int)x, (int)y)).WorkingArea;
        }

        public static Rectangle PrimaryArea { get { return Screen.PrimaryScreen.WorkingArea; } }

        /// <summary>
        /// Window ledges the cat could stand on: visible, normal, not maximized app windows whose top
        /// edge is actually visible (not covered by other windows).
        /// </summary>
        public static List<Ledge> FindLedges(int minHeadroom)
        {
            var list = new List<Ledge>();
            IntPtr shell = Native.GetShellWindow();
            Native.EnumWindows((h, l) =>
            {
                try
                {
                    Ledge ledge;
                    if (!OwnHandles.Contains(h) && h != shell && TryLedge(h, minHeadroom, out ledge))
                        list.Add(ledge);
                }
                catch { }
                return true;
            }, IntPtr.Zero);
            return list;
        }

        public static bool TryLedge(IntPtr h, int minHeadroom, out Ledge ledge)
        {
            string why;
            return TryLedge(h, minHeadroom, out ledge, out why);
        }

        /// <summary>Can a cat use this window's top edge? If not, <paramref name="why"/> says why (for --report).</summary>
        public static bool TryLedge(IntPtr h, int minHeadroom, out Ledge ledge, out string why)
        {
            ledge = new Ledge();
            why = null;
            if (!Native.IsWindowVisible(h)) { why = "hidden"; return false; }
            if (Native.IsIconic(h)) { why = "minimized"; return false; }
            if (Native.IsZoomed(h)) { why = "maximized"; return false; }
            int ex = Native.GetWindowLong(h, Native.GWL_EXSTYLE);
            int st = Native.GetWindowLong(h, Native.GWL_STYLE);
            if ((ex & Native.WS_EX_TOOLWINDOW) != 0 || (ex & Native.WS_EX_TRANSPARENT) != 0) { why = "tool window"; return false; }
            if ((st & Native.WS_CHILD) != 0) { why = "child"; return false; }
            if (Native.GetWindowTextLength(h) == 0) { why = "untitled"; return false; }
            if (Native.IsCloaked(h)) { why = "cloaked"; return false; }
            if (ShellClasses.Contains(Native.ClassOf(h))) { why = "shell"; return false; }
            Native.RECT r;
            if (!Native.FrameBounds(h, out r)) { why = "no bounds"; return false; }
            if (r.Width < 240 || r.Height < 120) { why = "small"; return false; }

            Rectangle? area = AreaAt(r.Left + r.Width / 2.0, r.Top + 1);
            if (area == null) { why = "top off-screen"; return false; }
            Rectangle a = area.Value;
            if (r.Top - minHeadroom < a.Top) { why = "no headroom above"; return false; }
            if (r.Top > a.Bottom - 40) { why = "top at the floor"; return false; }
            if (r.Left <= a.Left && r.Right >= a.Right && r.Top <= a.Top + 2) { why = "fills screen"; return false; }

            int left = Math.Max(r.Left, a.Left), right = Math.Min(r.Right, a.Right);
            if (right - left < 200) { why = "narrow on screen"; return false; }

            // the top edge must be visibly ours at a few points
            int visible = 0;
            for (int i = 1; i <= 5; i++)
            {
                int x = left + (right - left) * i / 6;
                if (EdgeVisible(h, x, r.Top)) visible++;
            }
            if (visible < 3) { why = "top edge covered (" + visible + "/5 visible)"; return false; }

            ledge.Hwnd = h; ledge.Left = left; ledge.Right = right; ledge.Top = r.Top; ledge.RawLeft = r.Left;
            ledge.RawRight = r.Right; ledge.Bottom = r.Bottom;
            return true;
        }

        /// <summary>Developer aid (--report): every visible top-level window (class name and position only) and whether cats can use it.</summary>
        public static List<string> DescribeWindows(int minHeadroom)
        {
            var lines = new List<string>();
            foreach (var s in Screen.AllScreens)
                lines.Add(string.Format("Screen {0} working area {1}", s.Bounds, s.WorkingArea));
            Native.EnumWindows((h, l) =>
            {
                try
                {
                    if (!Native.IsWindowVisible(h)) return true;
                    Ledge ledge; string why;
                    bool ok = TryLedge(h, minHeadroom, out ledge, out why);
                    if (why == "hidden" || why == "tool window" || why == "untitled" || why == "cloaked" || why == "child") return true;
                    Native.RECT r;
                    Native.FrameBounds(h, out r);
                    lines.Add(string.Format("  {0,-36} L{1} T{2} R{3} B{4}  {5}", Native.ClassOf(h), r.Left, r.Top, r.Right, r.Bottom, ok ? "OK" : why));
                }
                catch { }
                return true;
            }, IntPtr.Zero);
            return lines;
        }

        /// <summary>True if the given window is what you see just below (x, top).</summary>
        public static bool EdgeVisible(IntPtr h, int x, int top)
        {
            IntPtr root = Native.RootAt(x, top + 4);
            return root == h || OwnHandles.Contains(root);
        }

        /// <summary>Re-reads a ledge's current geometry. Returns false if it is no longer usable.</summary>
        public static bool Refresh(ref Ledge ledge, int minHeadroom)
        {
            IntPtr h = ledge.Hwnd;
            if (!Native.IsWindow(h) || !Native.IsWindowVisible(h) || Native.IsIconic(h) || Native.IsZoomed(h) || Native.IsCloaked(h))
                return false;
            Native.RECT r;
            if (!Native.FrameBounds(h, out r)) return false;
            Rectangle a = NearestArea(r.Left + r.Width / 2.0, r.Top + 1);
            if (r.Top < a.Top + minHeadroom / 2) return false;
            ledge.Left = Math.Max(r.Left, a.Left);
            ledge.Right = Math.Min(r.Right, a.Right);
            ledge.Top = r.Top;
            ledge.RawLeft = r.Left;
            ledge.RawRight = r.Right; ledge.Bottom = r.Bottom;
            return ledge.Right - ledge.Left > 60;
        }

        /// <summary>
        /// Neighbouring monitors whose floor (taskbar) is higher than the floor at y, touching the walkable
        /// stretch [left, right] at one of its ends: a cat can climb up the edge between the screens.
        /// </summary>
        public static List<MonitorEdge> HigherNeighbours(double y, double left, double right, double catH, double bodyHalf)
        {
            var list = new List<MonitorEdge>();
            foreach (var s in Screen.AllScreens)
            {
                Rectangle wa = s.WorkingArea, b = s.Bounds;
                if (wa.Bottom > y - catH * 0.6) continue;              // not (much) higher
                bool atLeft = Math.Abs(b.Right - left) <= 2, atRight = Math.Abs(b.Left - right) <= 2;
                if (!atLeft && !atRight) continue;
                double x = atLeft ? left : right;
                // our side of the edge has to reach up high enough for the climbing cat
                Rectangle? ours = AreaAt(atLeft ? x + 1 : x - 1, y - 2);
                Screen own = Screen.FromPoint(new Point((int)(atLeft ? x + 1 : x - 1), (int)y - 2));
                if (ours == null || own.Bounds.Top > wa.Bottom - catH * 1.2) continue;
                // and the higher floor must have room next to the edge
                double land = atLeft ? Math.Min(wa.Right, b.Right) - bodyHalf * 1.2 : Math.Max(wa.Left, b.Left) + bodyHalf * 1.2;
                if (land < wa.Left + bodyHalf || land > wa.Right - bodyHalf) continue;
                list.Add(new MonitorEdge { X = x, WallOnRight = atRight, TopY = wa.Bottom, LandX = land, Area = wa });
            }
            return list;
        }

        /// <summary>Is the window what you see just inside its side edge, between y0 and y1?</summary>
        public static bool SideVisible(IntPtr h, int x, bool leftSide, int y0, int y1)
        {
            int ix = leftSide ? x + 4 : x - 5;
            for (int i = 0; i < 4; i++)
            {
                int y = y0 + (y1 - y0) * i / 3;
                IntPtr root = Native.RootAt(ix, y);
                if (root != h && !OwnHandles.Contains(root)) return false;
            }
            return true;
        }

        /// <summary>
        /// Window sides next to a floor at height floorY between minX and maxX (windows that come down to
        /// about the floor).
        /// </summary>
        public static List<Wall> FindWalls(double floorY, double minX, double maxX, double catH)
        {
            var walls = new List<Wall>();
            foreach (var l in FindLedges((int)(catH * 0.5)))
            {
                if (l.Bottom < floorY - catH * 0.35 || l.Top > floorY - catH * 1.3) continue;
                int y0 = (int)(floorY - catH * 1.1), y1 = (int)(floorY - catH * 0.15);
                if (l.RawLeft > minX + catH * 0.5 && l.RawLeft < maxX && SideVisible(l.Hwnd, l.RawLeft, true, y0, y1))
                    walls.Add(new Wall { X = l.RawLeft, OnRight = true, Hwnd = l.Hwnd });
                if (l.RawRight < maxX - catH * 0.5 && l.RawRight > minX && SideVisible(l.Hwnd, l.RawRight, false, y0, y1))
                    walls.Add(new Wall { X = l.RawRight, OnRight = false, Hwnd = l.Hwnd });
            }
            return walls;
        }

        /// <summary>Is the foreground window a fullscreen app (game, video, presentation) on the monitor at (x, y)?</summary>
        public static bool FullscreenAppOn(double x, double y)
        {
            IntPtr h = Native.GetForegroundWindow();
            if (h == IntPtr.Zero || OwnHandles.Contains(h) || h == Native.GetShellWindow()) return false;
            if (ShellClasses.Contains(Native.ClassOf(h))) return false;
            Native.RECT r;
            if (!Native.GetWindowRect(h, out r)) return false;
            Screen s = Screen.FromHandle(h);
            Rectangle b = s.Bounds;
            bool full = r.Left <= b.Left && r.Top <= b.Top && r.Right >= b.Right && r.Bottom >= b.Bottom;
            if (!full) return false;
            return s.Bounds.Contains(new Point((int)x, (int)y - 2));
        }
    }
}
