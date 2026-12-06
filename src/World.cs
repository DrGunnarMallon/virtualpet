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
            ledge = new Ledge();
            if (!Native.IsWindowVisible(h) || Native.IsIconic(h) || Native.IsZoomed(h)) return false;
            int ex = Native.GetWindowLong(h, Native.GWL_EXSTYLE);
            int st = Native.GetWindowLong(h, Native.GWL_STYLE);
            if ((ex & Native.WS_EX_TOOLWINDOW) != 0 || (ex & Native.WS_EX_TRANSPARENT) != 0) return false;
            if ((st & Native.WS_CHILD) != 0) return false;
            if (Native.GetWindowTextLength(h) == 0) return false;
            if (Native.IsCloaked(h)) return false;
            if (ShellClasses.Contains(Native.ClassOf(h))) return false;
            Native.RECT r;
            if (!Native.FrameBounds(h, out r)) return false;
            if (r.Width < 240 || r.Height < 120) return false;

            Rectangle? area = AreaAt(r.Left + r.Width / 2.0, r.Top + 1);
            if (area == null) return false;
            Rectangle a = area.Value;
            if (r.Top - minHeadroom < a.Top) return false;          // no room for the cat above it
            if (r.Top > a.Bottom - 40) return false;                 // practically at the floor
            if (r.Left <= a.Left && r.Right >= a.Right && r.Top <= a.Top + 2) return false; // full screen-ish

            int left = Math.Max(r.Left, a.Left), right = Math.Min(r.Right, a.Right);
            if (right - left < 200) return false;

            // the top edge must be visibly ours at a few points
            int visible = 0;
            for (int i = 1; i <= 5; i++)
            {
                int x = left + (right - left) * i / 6;
                if (EdgeVisible(h, x, r.Top)) visible++;
            }
            if (visible < 3) return false;

            ledge.Hwnd = h; ledge.Left = left; ledge.Right = right; ledge.Top = r.Top; ledge.RawLeft = r.Left;
            ledge.RawRight = r.Right; ledge.Bottom = r.Bottom;
            return true;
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
