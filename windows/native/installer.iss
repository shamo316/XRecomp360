; SPDX-License-Identifier: GPL-3.0-or-later
; The installer of the Windows app, made with Inno Setup by native/package.sh. It installs for one person, without administrator rights.
; The app keeps its tools, projects and logs in %LOCALAPPDATA%\XRecomp360, so a new version finds them again.
#define Name "XRecomp360"

[Setup]
; Never change this id: it is how Windows and later installers find the app that is there.
AppId={{6B0E4C0A-5C1E-4B7B-9C55-3A0E9F6D3600}
AppName={#Name}
AppVersion={#Version}
AppVerName={#Name} {#Version}
AppPublisher={#Name}
VersionInfoVersion={#Version}.{#Build}
VersionInfoDescription={#Name} installer
DefaultDirName={localappdata}\Programs\{#Name}
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableReadyPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64os
ArchitecturesInstallIn64BitMode=x64os
MinVersion=10.0.19041
WizardStyle=modern
SetupIconFile={#Window}\icon.ico
UninstallDisplayIcon={app}\{#Name}.exe
UninstallDisplayName={#Name}
OutputDir={#Out}
OutputBaseFilename={#Result}
Compression=lzma2/max
SolidCompression=yes
CloseApplications=no
TimeStampsInUTC=yes

[Tasks]
Name: desktopicon; Description: "Put XRecomp360 on the desktop"

[InstallDelete]
; What an earlier version had and this one has not.
Type: filesandordirs; Name: "{app}\app"

[Files]
Source: "{#From}\*"; DestDir: "{app}"; Excludes: "\app\native\tools.zip"; Flags: ignoreversion recursesubdirs
Source: "{#From}\app\native\tools.zip"; DestDir: "{app}\app\native"; Flags: ignoreversion nocompression

[Icons]
Name: "{autoprograms}\{#Name}"; Filename: "{app}\{#Name}.exe"; AppUserModelID: "XRecomp360.App"
Name: "{autodesktop}\{#Name}"; Filename: "{app}\{#Name}.exe"; AppUserModelID: "XRecomp360.App"; Tasks: desktopicon

[Registry]
Root: HKCU; Subkey: "Software\{#Name}"; Flags: uninsdeletekey

[Run]
Filename: "{app}\{#Name}.exe"; Description: "Open XRecomp360"; Flags: nowait postinstall skipifsilent
Filename: "{app}\{#Name}.exe"; Flags: nowait; Check: IsUpdate

[UninstallDelete]
Type: filesandordirs; Name: "{app}\app"

[Code]
function IsUpdate: Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 1 to ParamCount do
    if CompareText(ParamStr(I), '/UPDATE') = 0 then
      Result := True;
end;

{ An update starts while the old app is still closing. Anyone else is asked to close it. }
function IsClosed(const Question: String): Boolean;
var
  I: Integer;
begin
  if IsUpdate then
    for I := 1 to 300 do begin
      if not CheckForMutexes('Local\XRecomp360') then
        Break;
      Sleep(100);
    end;
  Result := not CheckForMutexes('Local\XRecomp360');
  while not Result do begin
    if SuppressibleMsgBox(Question, mbError, MB_RETRYCANCEL, IDCANCEL) <> IDRETRY then
      Exit;
    Result := not CheckForMutexes('Local\XRecomp360');
  end;
end;

function InitializeSetup: Boolean;
begin
  Result := IsClosed('XRecomp360 is open. Close it, then choose Retry.');
end;

function InitializeUninstall: Boolean;
begin
  Result := IsClosed('XRecomp360 is open. Close it, then choose Retry.');
end;

procedure CurUninstallStepChanged(Step: TUninstallStep);
var
  Home, Packwright: String;
  Code: Integer;
begin
  if Step <> usPostUninstall then
    Exit;
  Home := ExpandConstant('{localappdata}\XRecomp360');
  if not DirExists(Home) then
    Exit;
  if SuppressibleMsgBox('Also remove the PS5 tools, projects and logs of XRecomp360?' + #13#10#13#10 + 'Finished .pkg files and your games stay. Choose No if you want to install XRecomp360 again.', mbConfirmation, MB_YESNO, IDNO) <> IDYES then
    Exit;
  { The setup in the app installed it, so it goes too. }
  Packwright := Home + '\tools\pkg-tools\packwright\unins000.exe';
  if FileExists(Packwright) then
    Exec(Packwright, '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART', '', SW_HIDE, ewWaitUntilTerminated, Code);
  if not DelTree(Home, True, True, True) then
    SuppressibleMsgBox('Some files are still in use. Restart Windows, then delete this folder yourself:' + #13#10 + Home, mbInformation, MB_OK, IDOK);
end;
