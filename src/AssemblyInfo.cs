using System.Reflection;
using System.Runtime.InteropServices;

// Shown in Explorer (Properties > Details), Task Manager and the About window.
// Keep the version in sync with installer\DesktopCats.iss (build.ps1 reads it from here).
[assembly: AssemblyTitle("Desktop Cats")]
[assembly: AssemblyDescription("Little cats that live on your Windows desktop.")]
[assembly: AssemblyCompany("DeafC4t")]
[assembly: AssemblyProduct("Desktop Cats")]
[assembly: AssemblyCopyright("Copyright © 2026 Gunnar Mallon (DeafC4t). All rights reserved.")]
[assembly: AssemblyTrademark("")]
[assembly: ComVisible(false)]
[assembly: AssemblyVersion("1.0.0.0")]
[assembly: AssemblyFileVersion("1.0.0.0")]
[assembly: AssemblyInformationalVersion("1.0.0")]

namespace DesktopCat
{
    internal static class AppInfo
    {
        public const string Website = "https://codewithgunnar.com";
        public const string Publisher = "DeafC4t";
        public const string Author = "Gunnar Mallon";
    }
}
