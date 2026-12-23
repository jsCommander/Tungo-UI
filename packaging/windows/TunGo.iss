[Setup]
AppId=io.github.jscommander.tungo
AppName=TunGo
AppVersion={#AppVersion}
AppPublisher=TunGo
DefaultDirName={autopf}\TunGo
DefaultGroupName=TunGo
DisableDirPage=yes
UsePreviousAppDir=no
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

[UninstallRun]
Filename: "{app}\tungo-tunnel.exe"; Parameters: "--remove-service"; Flags: runhidden waituntilterminated; RunOnceId: "TunGoVPN"

[Code]
function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Code: Integer;
  OwnerSid: String;
  I: Integer;
begin
  Result := '';
  OwnerSid := ExpandConstant('{param:OWNER|}');
  for I := 1 to Length(OwnerSid) do
    if Pos(Copy(OwnerSid, I, 1), 'S-0123456789') = 0 then
    begin
      Result := 'Invalid TunGo service owner.';
      Exit;
    end;
  if (CompareText(ExpandConstant('{app}'), ExpandConstant('{autopf}\TunGo')) <> 0) or
     (Copy(OwnerSid, 1, 4) <> 'S-1-') then
    Result := 'Start the TunGo installer as your regular user.'
  else if RegKeyExists(HKLM, 'SYSTEM\CurrentControlSet\Services\TunGoVPN') then
    if not Exec(ExpandConstant('{app}\tungo-tunnel.exe'), '--stop-service', '',
                SW_HIDE, ewWaitUntilTerminated, Code) or (Code <> 0) then
      Result := 'Could not stop the TunGo VPN service.';
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  Code: Integer;
begin
  if CurStep = ssPostInstall then
    if not Exec(ExpandConstant('{app}\tungo-tunnel.exe'),
                '--install-service ' + ExpandConstant('{param:OWNER|}'), '',
                SW_HIDE, ewWaitUntilTerminated, Code) or (Code <> 0) then
      RaiseException('Could not start the TunGo VPN service.');
end;
