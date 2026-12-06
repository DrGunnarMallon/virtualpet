# Builds DesktopCat.exe (targets .NET Framework 4.8, which ships with Windows 10).
# Needs either the .NET SDK (uses its Roslyn compiler) or Visual Studio / Build Tools.
#   .\build.ps1              builds DesktopCat.exe
#   .\build.ps1 -Installer   also builds the Windows installer (dist\DesktopCats-Setup-<version>.exe); needs Inno Setup 6
param([switch]$Installer)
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
$cscArgs += "/resource:$root\branding\logo-256.png,DesktopCat.logo.png"   # About window
$cscArgs += Get-ChildItem "$root\src\*.cs" | ForEach-Object { $_.FullName }

if ($cscDll) { & dotnet $cscDll.FullName @cscArgs } else { & $cscExe.FullName @cscArgs }
if ($LASTEXITCODE -ne 0) { throw "Build failed." }
Write-Host "Built $out"

if ($Installer) {
    $version = [regex]::Match((Get-Content "$root\src\AssemblyInfo.cs" -Raw), 'AssemblyInformationalVersion\("([^"]+)"\)').Groups[1].Value
    $iscc = @("${env:LOCALAPPDATA}\Programs\Inno Setup 6\ISCC.exe",
              "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
              "$env:ProgramFiles\Inno Setup 6\ISCC.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $iscc) { $iscc = (Get-Command ISCC.exe -ErrorAction SilentlyContinue).Source }
    if (-not $iscc) { throw "Inno Setup 6 not found. Install it from https://jrsoftware.org/isdl.php (or: winget install JRSoftware.InnoSetup) and run again." }
    & $iscc "/DAppVersion=$version" "$root\installer\DesktopCats.iss"
    if ($LASTEXITCODE -ne 0) { throw "Installer build failed." }
    Write-Host "Built $root\dist\DesktopCats-Setup-$version.exe"
}
