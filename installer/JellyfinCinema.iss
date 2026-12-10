#define MyAppName "Jellyfin Cinema"
#ifndef MyAppVersion
  #define MyAppVersion "1.0.0-rc.6"
#endif
#define MyAppExeName "jellyfin_universal_player.exe"
[Setup]
AppId={{B8C82F4A-784B-4F48-A8EA-1B50B29B7118}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
DefaultDirName={localappdata}\Programs\Jellyfin Cinema
DefaultGroupName={#MyAppName}
OutputDir=..\dist
OutputBaseFilename=Jellyfin-Cinema-{#MyAppVersion}-Windows-x64-Setup
Compression=lzma2
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=lowest
[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon
[Tasks]
Name: "desktopicon"; Description: "创建桌面快捷方式"; GroupDescription: "附加任务:"
[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "启动 Jellyfin Cinema"; Flags: nowait postinstall skipifsilent
