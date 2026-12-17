; HebFix installer (Inno Setup 6). Built by build/build-setup.ps1 from the files in out/exe.
; Installs for the current user only (no administrator rights), into %LOCALAPPDATA%\HebFix,
; the same folder the older script version used, so settings and the ignore list are kept.

#ifndef AppVersion
  #define AppVersion "0.0.0-dev"
#endif
#ifndef NumericVersion
  #define NumericVersion "0.0.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\out\exe"
#endif
#ifndef IconFile
  #define IconFile "..\out\HebFix.ico"
#endif
#ifndef OutputDir
  #define OutputDir "..\out"
#endif

[Setup]
AppId={{F87F0543-57A7-448A-98DC-695799C9037E}
AppName=HebFix
AppVersion={#AppVersion}
AppVerName=HebFix {#AppVersion}
AppPublisher=HebFix contributors
AppPublisherURL=https://github.com/AH-smart-tools/HebFix
AppSupportURL=https://github.com/AH-smart-tools/HebFix/issues
AppUpdatesURL=https://github.com/AH-smart-tools/HebFix/releases
DefaultDirName={localappdata}\HebFix
DisableDirPage=yes
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
MinVersion=6.2
OutputDir={#OutputDir}
OutputBaseFilename=HebFix-Setup-{#AppVersion}
SetupIconFile={#IconFile}
UninstallDisplayIcon={app}\HebFix.exe
UninstallDisplayName=HebFix
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
RestartApplications=no
VersionInfoVersion={#NumericVersion}
VersionInfoProductName=HebFix
VersionInfoProductVersion={#NumericVersion}
VersionInfoProductTextVersion={#AppVersion}
VersionInfoDescription=HebFix Setup
VersionInfoCompany=HebFix contributors
VersionInfoCopyright=Copyright (c) 2026 HebFix contributors. MIT License.

[Languages]
Name: "he"; MessagesFile: "compiler:Languages\Hebrew.isl"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion

[InstallDelete]
; files of the older PowerShell script version
Type: files; Name: "{app}\HebFix.ps1"
Type: files; Name: "{app}\uninstall.ps1"
Type: files; Name: "{app}\uninstall.cmd"

[Icons]
; the same name as the older version's shortcut, so it is replaced
Name: "{userprograms}\HebFix"; Filename: "{app}\HebFix.exe"; WorkingDir: "{app}"; Comment: "HebFix - תיקון עברית שהוקלדה באנגלית"

[Registry]
; HebFix itself adds this value only when the user picks "Start with Windows" in the tray menu.
; Nothing is written here at install time; the value is only removed on uninstall.
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueName: "HebFix"; ValueType: none; Flags: uninsdeletevalue dontcreatekey

[Run]
Filename: "{app}\HebFix.exe"; Description: "הפעל את HebFix עכשיו"; WorkingDir: "{app}"; Flags: nowait postinstall skipifsilent

[UninstallDelete]
; the two files HebFix writes: the ignore list and the settings
Type: files; Name: "{app}\ignore-words.txt"
Type: files; Name: "{app}\settings.txt"
Type: dirifempty; Name: "{app}"

[Code]
procedure StopHebFix();
var
  R: Integer;
begin
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /IM HebFix.exe', '', SW_HIDE, ewWaitUntilTerminated, R);
  { the older version ran as a PowerShell script: stop it only if it is installed here }
  if FileExists(ExpandConstant('{app}\HebFix.ps1')) then
    Exec(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'),
      '-NoProfile -NonInteractive -Command "Get-CimInstance Win32_Process | Where-Object { $_.Name -eq ''powershell.exe'' -and $_.CommandLine -like ''*HebFix.ps1*'' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }"',
      '', SW_HIDE, ewWaitUntilTerminated, R);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  StopHebFix();
  Result := '';
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usUninstall then StopHebFix();
end;
