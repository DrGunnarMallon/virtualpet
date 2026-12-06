using System;
using System.Threading;
using System.Windows.Forms;

namespace DesktopCat
{
    internal static class Program
    {
        [STAThread]
        static void Main(string[] args)
        {
            // Per-monitor DPI awareness keeps the cat crisp (no bitmap stretching by Windows).
            try { if (!Native.SetProcessDpiAwarenessContext(new IntPtr(-4))) Native.SetProcessDPIAware(); }
            catch (EntryPointNotFoundException) { Native.SetProcessDPIAware(); }

            int rep = Array.IndexOf(args, "--report");
            if (rep >= 0 && rep + 1 < args.Length)
            {
                // developer aid: describe how the sheets in the cats folder are read, then exit
                var lib = new CatLibrary(CatLibrary.ChooseFolder());
                lib.EnsureDefaults();
                lib.Scan();
                System.IO.File.WriteAllText(args[rep + 1], lib.Report());
                return;
            }

            bool created;
            using (var mutex = new Mutex(true, "DesktopCat.SingleInstance", out created))
            {
                if (!created) return; // only one copy of the app (it can host several cats)
                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                int snap = Array.IndexOf(args, "--snapshot");
                if (snap >= 0 && snap + 1 < args.Length) CatForm.SnapshotDir = args[snap + 1];
                Application.Run(new CatApp(Array.IndexOf(args, "--demo") >= 0));
            }
        }
    }
}
