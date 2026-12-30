; The installer (Inno Setup 6). Build it with installer\Build.ps1, which passes the version.
; The program goes to Program Files, where only administrators can change it: scheduled runs start it as
; administrator. Settings and reports are in the user's %LOCALAPPDATA%\Update Windows (lib\helpers\App.ps1).

#ifndef AppVersion
  #error Build it with installer\Build.ps1
#endif

[Setup]
AppId={{6B0E6C5D-3C0F-4E0B-9B0E-2D8E4B6C1A57}
AppName=Update Windows
AppVersion={#AppVersion}
AppVerName=Update Windows {#AppVersion}
AppPublisher=nikolasil
AppPublisherURL=https://github.com/nikolasil/update-windows
AppSupportURL=https://github.com/nikolasil/update-windows/issues
AppUpdatesURL=https://github.com/nikolasil/update-windows/releases
VersionInfoVersion={#AppVersion}
DefaultDirName={autopf}\Update Windows
; Always there: a folder anyone can write to would let any program change what runs as administrator.
DisableDirPage=yes
; It says what is installed already (InitializeWizard). Inno Setup leaves this page out unless told.
DisableWelcomePage=no
UsePreviousAppDir=no
DisableProgramGroupPage=yes
PrivilegesRequired=admin
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
; The lock a run holds (Enter-SingleRun): not in the middle of a run.
AppMutex=Global\UpdateWindowsScript
CloseApplications=no
; (Update Windows.exe may be running: see PrepareToInstall.)
SetupIconFile=..\lib\app.ico
UninstallDisplayIcon={app}\lib\app.ico
UninstallDisplayName=Update Windows
WizardStyle=modern
Compression=lzma2
SolidCompression=yes
OutputDir=..\dist
OutputBaseFilename=UpdateWindows-Setup-{#AppVersion}

[Messages]
WelcomeLabel2=This installs [name/ver].%n%nIt keeps Windows and your apps up to date, checks the PC's health and cleans up. Nothing runs by itself until you choose so, the first time you open it.
FinishedLabel=Update Windows is installed. Open it from the Start menu.

[Tasks]
Name: desktop; Description: "A shortcut on the desktop"; Flags: unchecked

[InstallDelete]
; Files a newer version no longer has.
Type: files; Name: "{app}\*.cmd"
Type: files; Name: "{app}\Update Windows.old.exe"
Type: filesandordirs; Name: "{app}\lib"
Type: filesandordirs; Name: "{app}\steps"

[Files]
Source: "..\lib\*"; DestDir: "{app}\lib"; Flags: recursesubdirs ignoreversion
Source: "..\steps\*"; DestDir: "{app}\steps"; Flags: recursesubdirs ignoreversion
Source: "..\Update Windows.exe"; DestDir: "{app}"; Flags: ignoreversion
; menu.cmd: a desktop shortcut from 1.0.0 opens it. update.cmd: for the terminal.
Source: "..\menu.cmd"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\update.cmd"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\update.ps1"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\settings.psd1"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\README.md"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\CHANGELOG.md"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\LICENSE"; DestDir: "{app}"; Flags: ignoreversion
Source: "installed.txt"; DestDir: "{app}"; Flags: ignoreversion
; Last: the tray icon starts again when the version changes, so everything else is there by then.
Source: "..\VERSION"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\Update Windows"; Filename: "{app}\Update Windows.exe"; WorkingDir: "{app}"; IconFilename: "{app}\lib\app.ico"; Comment: "Update everything, check, reports, settings"
Name: "{autodesktop}\Update Windows"; Filename: "{app}\Update Windows.exe"; WorkingDir: "{app}"; IconFilename: "{app}\lib\app.ico"; Comment: "Update everything, check, reports, settings"; Tasks: desktop

[Run]
; The schedule and shortcuts an older version made start it the new way.
Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\update.ps1"" -AfterInstall"; Flags: runhidden waituntilterminated
; /OPENAFTER=1: from the main window's "Check for a new version".
Filename: "{app}\Update Windows.exe"; Flags: nowait; Check: OpenAfter
Filename: "{app}\Update Windows.exe"; Description: "Open Update Windows"; Flags: postinstall nowait skipifsilent runasoriginaluser

[UninstallRun]
; The schedule, the tray icon, its shortcuts, the reports' links and the Event Log source.
Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\update.ps1"" -Uninstall -Quiet"; Flags: runhidden waituntilterminated; RunOnceId: "RemoveSetUp"

[UninstallDelete]
Type: files; Name: "{app}\Update Windows.old.exe"
Type: filesandordirs; Name: "{app}\updates"

[Code]
{ The first page says which version is there already, and what installing this one does. }
procedure InitializeWizard;
var
  Text: AnsiString;
  Installed, Title, Body: String;
  Old, New: Int64;
begin
  { Not the app folder's constant: it isn't known yet. The folder is always this one. }
  if not LoadStringFromFile(ExpandConstant('{autopf}\Update Windows\VERSION'), Text) then exit;
  Installed := Trim(String(Text));
  if not StrToVersion(Installed, Old) or not StrToVersion('{#AppVersion}', New) then exit;
  if ComparePackedVersion(Old, New) < 0 then begin
    Title := 'Update to version {#AppVersion}';
    Body := 'You have version ' + Installed + '. This replaces it with version {#AppVersion}.';
    WizardForm.FinishedHeadingLabel.Caption := 'Updated to version {#AppVersion}';
  end else if ComparePackedVersion(Old, New) = 0 then begin
    Title := 'Version {#AppVersion} is already installed';
    Body := 'You have this version already, so there is nothing to update. Choose Next only to install it again, for example to repair it.';
  end else begin
    Title := 'You have a newer version';
    Body := 'You have version ' + Installed + ', which is newer than this one. Choose Next only to go back to version {#AppVersion}.';
  end;
  WizardForm.WelcomeLabel1.Caption := Title;
  WizardForm.WelcomeLabel2.Caption := Body + #13#10#13#10 + 'Your settings, reports and schedule stay as they are.';
  Log('Already installed: ' + Installed + '. ' + Title);
end;

function OpenAfter: Boolean;
begin
  Result := ExpandConstant('{param:OPENAFTER|0}') = '1';
end;

{ A running program can't be overwritten but can be renamed: a scheduled run waits in Update Windows.exe while
  it starts this installer. }
function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Exe, Old: String;
begin
  Result := '';
  Exe := ExpandConstant('{app}\Update Windows.exe');
  Old := ExpandConstant('{app}\Update Windows.old.exe');
  DeleteFile(Old);
  if FileExists(Exe) then RenameFile(Exe, Old);
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  Data: String;
begin
  if CurUninstallStep <> usPostUninstall then exit;
  Data := ExpandConstant('{localappdata}\Update Windows');
  { Kept when nobody is asked (a silent uninstall). }
  if DirExists(Data) and (SuppressibleMsgBox('Delete your settings, reports and driver backups too?' + #13#10#13#10 + Data + #13#10#13#10 +
      'This can''t be undone. Choose No if you may install Update Windows again.', mbConfirmation, MB_YESNO or MB_DEFBUTTON2, IDNO) = IDYES) then
    DelTree(Data, True, True, True);
end;
