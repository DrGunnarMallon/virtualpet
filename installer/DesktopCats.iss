; Inno Setup 6 script for Desktop Cats.
; Build with:  .\build.ps1 -Installer      (from the repository root)
; or directly: ISCC.exe installer\DesktopCats.iss   (after building DesktopCat.exe)

#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif
#define AppName      "Desktop Cats"
#define AppExe       "DesktopCat.exe"
#define AppPublisher "DeafC4t"
#define AppAuthor    "Gunnar Mallon"
#define AppURL       "https://codewithgunnar.com"

[Setup]
; NEVER change AppId: it is how Windows recognises upgrades and the uninstaller.
AppId={{83D3E343-41FA-4726-B013-55224B605FD7}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher={#AppPublisher}
AppPublisherURL={#AppURL}
AppSupportURL={#AppURL}
AppUpdatesURL={#AppURL}
AppCopyright=Copyright (C) 2026 {#AppAuthor} ({#AppPublisher})
VersionInfoVersion={#AppVersion}
VersionInfoCompany={#AppPublisher}
VersionInfoDescription={#AppName} Setup
VersionInfoProductName={#AppName}
VersionInfoCopyright=Copyright (C) 2026 {#AppAuthor} ({#AppPublisher})

SourceDir=..
OutputDir=dist
OutputBaseFilename=DesktopCats-Setup-{#AppVersion}

; Per-user install by default (no admin prompt); the user can choose "all users" instead.
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog commandline
DefaultDirName={autopf}\{#AppName}
DisableProgramGroupPage=yes
UninstallDisplayName={#AppName}
UninstallDisplayIcon={app}\{#AppExe}

; .NET Framework 4.8 ships with Windows 10 (1903+) and 11.
MinVersion=10.0
ArchitecturesInstallIn64BitMode=x64compatible

; Close a running copy before installing/uninstalling (the app holds this mutex).
AppMutex=DesktopCat.SingleInstance
CloseApplications=yes

WizardStyle=modern
SetupIconFile=assets\cat.ico
WizardImageFile=installer\wizard-large-100.bmp,installer\wizard-large-200.bmp
WizardSmallImageFile=installer\wizard-small-100.bmp,installer\wizard-small-200.bmp
LicenseFile=legal\EULA.txt

Compression=lzma2/max
SolidCompression=yes

; Code signing (recommended before public release, avoids SmartScreen "unknown publisher" warnings).
; Define a sign tool named "signtool" in the Inno Setup IDE (Tools > Configure Sign Tools), then uncomment:
; SignTool=signtool
; SignedUninstaller=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[CustomMessages]
english.StartupTask=Start Desktop Cats when I sign in to Windows
english.RemoveUserData=Do you also want to delete your cats folder and settings?%n%nChoose No to keep any cats you added, in case you install Desktop Cats again.
english.NeedNetFx=Desktop Cats needs the Microsoft .NET Framework 4.8, which is not installed on this PC.%n%nIt is a free download from Microsoft (Windows Update usually installs it too). Open the download page now?

[Tasks]
Name: "startup";     Description: "{cm:StartupTask}"
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "DesktopCat.exe";        DestDir: "{app}"; Flags: ignoreversion
Source: "legal\EULA.txt";        DestDir: "{app}"; Flags: ignoreversion
Source: "legal\PRIVACY.txt";     DestDir: "{app}"; Flags: ignoreversion
Source: "installer\README.txt";  DestDir: "{app}"; Flags: ignoreversion isreadme

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#AppExe}"; Comment: "Little cats that live on your desktop"
Name: "{autodesktop}\{#AppName}";  Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Registry]
; "Start with Windows": the same per-user Run value the app's own setting uses, so the two stay in sync.
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "DesktopCat"; ValueData: """{app}\{#AppExe}"""; Tasks: startup; Flags: uninsdeletevalue
; Always remove that value on uninstall, even if it was switched on later from inside the app.
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: none; ValueName: "DesktopCat"; Flags: uninsdeletevalue dontcreatekey

[Run]
Filename: "{app}\{#AppExe}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent

[Code]
const
  NetFx48Release = 528040;

function InitializeSetup(): Boolean;
var
  Release: Cardinal;
  ErrorCode: Integer;
begin
  Result := True;
  if not RegQueryDWordValue(HKLM, 'SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full', 'Release', Release) or (Release < NetFx48Release) then
  begin
    if not WizardSilent() and (MsgBox(CustomMessage('NeedNetFx'), mbError, MB_YESNO) = IDYES) then
      ShellExec('open', 'https://dotnet.microsoft.com/download/dotnet-framework/net48', '', '', SW_SHOWNORMAL, ewNoWait, ErrorCode);
    Result := False;
  end;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  LocalCats, RoamingData: String;
begin
  if CurUninstallStep <> usPostUninstall then Exit;
  { The app keeps its cats next to the exe when that folder is writable (per-user installs),
    otherwise in %APPDATA%\DesktopCat\Cats. Settings are always in %APPDATA%\DesktopCat. }
  LocalCats := ExpandConstant('{app}\Cats');
  RoamingData := ExpandConstant('{userappdata}\DesktopCat');
  if not (DirExists(LocalCats) or DirExists(RoamingData)) then Exit;
  if UninstallSilent() then Exit;
  if MsgBox(CustomMessage('RemoveUserData'), mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES then
  begin
    DelTree(LocalCats, True, True, True);
    DelTree(RoamingData, True, True, True);
    RemoveDir(ExpandConstant('{app}'));
  end;
end;
