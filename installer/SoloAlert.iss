; SoloAlert (孤军警戒) Inno Setup Installer Script
; Compile with: iscc.exe /DAppVersion=1.0.0 /DSourceExe="..\build\SoloAlert.exe" installer\SoloAlert.iss

#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif
#ifndef SourceExe
  #define SourceExe "..\build\SoloAlert.exe"
#endif
#ifndef OutputDir
  #define OutputDir "..\build"
#endif

[Setup]
AppId={{8F6C2B54-3D89-4E5C-9E3A-6A5B92C4F012}
AppName=SoloAlert (孤军警戒)
AppVersion={#AppVersion}
AppPublisher=SoloAlert Studio
DefaultDirName={localappdata}\Programs\SoloAlert
DefaultGroupName=SoloAlert (孤军警戒)
AllowNoIcons=yes
PrivilegesRequired=lowest
OutputDir={#OutputDir}
OutputBaseFilename=SoloAlert_Setup_v{#AppVersion}
SetupIconFile=..\icon.ico
UninstallDisplayIcon={app}\SoloAlert.exe
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
CloseApplications=force
ArchitecturesInstallIn64BitMode=x64compatible

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut (创建桌面快捷方式)"; GroupDescription: "Additional shortcuts:"; Flags: checkedonce

[Files]
Source: "{#SourceExe}"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{group}\SoloAlert (孤军警戒)"; Filename: "{app}\SoloAlert.exe"
Name: "{group}\Uninstall SoloAlert"; Filename: "{uninstallexe}"
Name: "{autodesktop}\SoloAlert (孤军警戒)"; Filename: "{app}\SoloAlert.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\SoloAlert.exe"; Description: "Launch SoloAlert (启动游戏)"; Flags: nowait postinstall skipifsilent
