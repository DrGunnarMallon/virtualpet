# Builds DesktopCat.exe (targets .NET Framework 4.8, which ships with Windows 10).
# Needs either the .NET SDK (uses its Roslyn compiler) or Visual Studio / Build Tools.
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$out  = Join-Path $root 'DesktopCat.exe'

$refDir = "${env:ProgramFiles(x86)}\Reference Assemblies\Microsoft\Framework\.NETFramework\v4.8"
if (-not (Test-Path $refDir)) { $refDir = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319" }

# Find a modern C# compiler
$cscDll = Get-ChildItem "$env:ProgramFiles\dotnet\sdk\*\Roslyn\bincore\csc.dll" -ErrorAction SilentlyContinue |
          Sort-Object FullName -Descending | Select-Object -First 1
$cscExe = $null
if (-not $cscDll) {
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    if (Test-Path $vswhere) {
        $vs = & $vswhere -latest -products * -property installationPath
        if ($vs) { $cscExe = Get-ChildItem "$vs\MSBuild\Current\Bin\Roslyn\csc.exe" -ErrorAction SilentlyContinue | Select-Object -First 1 }
    }
    if (-not $cscExe) { throw "No C# compiler found. Install the .NET SDK (https://dot.net) and run again." }
}

$cscArgs = @(
    '/nologo', '/noconfig', '/nostdlib+', '/target:winexe', '/langversion:7.3', '/optimize+', '/platform:anycpu',
    "/out:$out",
    "/win32icon:$root\assets\cat.ico",
    "/r:$refDir\mscorlib.dll", "/r:$refDir\System.dll", "/r:$refDir\System.Core.dll",
    "/r:$refDir\System.Drawing.dll", "/r:$refDir\System.Windows.Forms.dll"
)
# the built-in cats (copied into the Cats folder on first run):
#   assets\defaults\<file> -> DesktopCat.defaults.<file, spaces as _>
$cscArgs += Get-ChildItem "$root\assets\defaults\*" -File | ForEach-Object { "/resource:$($_.FullName),DesktopCat.defaults.$($_.Name.Replace(' ', '_'))" }
$cscArgs += Get-ChildItem "$root\src\*.cs" | ForEach-Object { $_.FullName }

if ($cscDll) { & dotnet $cscDll.FullName @cscArgs } else { & $cscExe.FullName @cscArgs }
if ($LASTEXITCODE -ne 0) { throw "Build failed." }
Write-Host "Built $out"
