[Setup]
AppId=io.github.jscommander.tungo
AppName=TunGo
AppVersion={#AppVersion}
AppPublisher=TunGo
DefaultDirName={autopf}\TunGo
DefaultGroupName=TunGo
DisableDirPage=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=admin
CloseApplications=no
RestartApplications=no
OutputBaseFilename=TunGo-Setup-{#AppVersion}-windows-x86_64

[Files]
Source: "{#BundleDir}\*"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\TunGo"; Filename: "{app}\TunGo.exe"
