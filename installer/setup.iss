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
; The first page's button installs right away.
DisableReadyPage=yes
; Stopping halfway is not offered: it takes seconds, and what fails is put back (DeinitializeSetup).
AllowCancelDuringInstall=no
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
; Light or dark, as Windows is. The pictures are New-Icon.ps1's.
WizardStyle=modern dynamic
WizardImageFile=wizard.png
WizardSmallImageFile=wizard-small.png
; The same in the dark: otherwise Inno Setup shows its own there.
WizardImageFileDynamicDark=wizard.png
WizardSmallImageFileDynamicDark=wizard-small.png
Compression=lzma2
SolidCompression=yes
OutputDir=..\dist
OutputBaseFilename=UpdateWindows-Setup-{#AppVersion}

[Messages]
WelcomeLabel1=Install [name]
WelcomeLabel2=Version {#AppVersion}. It keeps Windows and your apps up to date, checks the PC's health and cleans up.%n%nNothing runs by itself until you choose so, the first time you open it.
ClickNext=Click Install to start, or Cancel to leave.
FinishedHeadingLabel=Update Windows is installed
FinishedLabel=When it opens, it says what it does and asks a few questions, such as whether it should run by itself.%n%nLater, you find it in the Start menu.
ClickFinish=Click Finish to close this window.
; A run going on (AppMutex). A scheduled one has no window that could be closed, as Inno Setup's own text asks for.
SetupAppRunningError=Update Windows is updating this PC right now.%n%nWait until it has finished, then click OK. Or click Cancel and try again later.
UninstallAppRunningError=Update Windows is updating this PC right now.%n%nWait until it has finished, then click OK. Or click Cancel and remove it later.
ConfirmUninstall=Remove the app Update Windows from this PC?%n%nIts scheduled runs and the icon by the clock go too. Windows' own updates are not affected.
UninstalledAll=Update Windows is removed from this PC.

[InstallDelete]
; The windows until 1.8.0, in PowerShell.
Type: files; Name: "{app}\lib\Ui.ps1"
Type: files; Name: "{app}\lib\Menu.ps1"
Type: files; Name: "{app}\lib\MenuWindows.ps1"
Type: files; Name: "{app}\lib\SettingsWindow.ps1"
Type: files; Name: "{app}\lib\RunWindow.ps1"
Type: files; Name: "{app}\lib\FirstStart.ps1"
Type: files; Name: "{app}\lib\WarmUp.ps1"
Type: files; Name: "{app}\lib\Theme.ps1"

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
Name: "{autoprograms}\Update Windows"; Filename: "{app}\Update Windows.exe"; WorkingDir: "{app}"; IconFilename: "{app}\lib\app.ico"; AppUserModelID: "nikolasil.UpdateWindows"; Comment: "Update everything, check, reports, settings"
; (The desktop shortcut is asked for in the program: the first page, and This tool.)

[Run]
; The schedule and shortcuts an older version made start it the new way, and the icon by the clock starts again.
Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\update.ps1"" -AfterInstall"; Flags: runhidden waituntilterminated
; /OPENAFTER=1: from the main window's "Check for a new version".
Filename: "{app}\Update Windows.exe"; Flags: nowait; Check: OpenAfter
Filename: "{app}\Update Windows.exe"; Description: "Open Update Windows"; Flags: postinstall nowait skipifsilent runasoriginaluser

[UninstallRun]
; The schedule, the tray icon, its shortcuts, the reports' links and the Event Log source.
Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\update.ps1"" -Uninstall -Quiet"; Flags: runhidden waituntilterminated; RunOnceId: "RemoveSetUp"

[UninstallDelete]
Type: files; Name: "{app}\Update Windows.old.exe"
Type: filesandordirs; Name: "{app}\previous*"
Type: filesandordirs; Name: "{app}\updates"

[Code]
const
  { What an update replaces. unins000.* are Inno Setup's own; updates holds the installer that may be running. }
  Folders = 'lib,steps';
  Files = '"Update Windows.exe",menu.cmd,update.cmd,settings.cmd,tray.cmd,enable-schedule.cmd,disable-schedule.cmd,uninstall.cmd,update.ps1,settings.psd1,README.md,CHANGELOG.md,LICENSE,installed.txt,VERSION';

var
  Installed: String;   { the version there already, or empty }
  Compared: Integer;   { it is -1 older than this one, 0 the same, 1 newer }
  Previous: String;    { where the replaced files wait until the new ones are in place, or empty }
  Finished: Boolean;

{ Always there (UsePreviousAppDir), and known before the wizard knows its app folder. }
function AppDir: String;
begin
  Result := ExpandConstant('{autopf}\Update Windows');
end;

function OpenAfter: Boolean;
begin
  Result := ExpandConstant('{param:OPENAFTER|0}') = '1';
end;

{ The first page says which version is there already, and what installing this one does. }
procedure InitializeWizard;
var
  Text: AnsiString;
  Title, Body: String;
  Old, New: Int64;
begin
  if not LoadStringFromFile(AppDir + '\VERSION', Text) then exit;
  if not StrToVersion(Trim(String(Text)), Old) or not StrToVersion('{#AppVersion}', New) then exit;
  Installed := Trim(String(Text));
  Compared := ComparePackedVersion(Old, New);
  if Compared < 0 then begin
    Title := 'Update to version {#AppVersion}';
    Body := 'You have version ' + Installed + '. This replaces it with version {#AppVersion}.';
  end else if Compared = 0 then begin
    Title := 'Version {#AppVersion} is already installed';
    Body := 'You have this version already, so there is nothing to update. Reinstall it only if something in it is broken.';
  end else begin
    Title := 'You have a newer version';
    Body := 'You have version ' + Installed + ', which is newer than this one. You can go back to version {#AppVersion}, but the next full run updates it again unless you turn that off in its settings.';
  end;
  WizardForm.WelcomeLabel1.Caption := Title;
  WizardForm.WelcomeLabel2.Caption := Body + #13#10#13#10 + 'Your settings, reports and schedule stay as they are.';
  Log('Already installed: ' + Installed + '. ' + Title);
end;

{ The button says what it does, and the last page what was done. }
procedure CurPageChanged(CurPageID: Integer);
begin
  if CurPageID = wpWelcome then begin
    if Installed = '' then WizardForm.NextButton.Caption := SetupMessage(msgButtonInstall)
    else if Compared < 0 then WizardForm.NextButton.Caption := '&Update'
    else if Compared = 0 then WizardForm.NextButton.Caption := '&Reinstall'
    else WizardForm.NextButton.Caption := '&Go back';
  end;
  if (CurPageID = wpFinished) and (Installed <> '') then begin
    if Compared < 0 then WizardForm.FinishedHeadingLabel.Caption := 'Updated to version {#AppVersion}'
    else if Compared = 0 then WizardForm.FinishedHeadingLabel.Caption := 'Version {#AppVersion} is installed again'
    else WizardForm.FinishedHeadingLabel.Caption := 'You are back on version {#AppVersion}';
    WizardForm.FinishedLabel.Caption := 'Your settings, reports and schedule are as they were.';
  end;
end;

function NextButtonClick(CurPageID: Integer): Boolean;
begin
  Result := True;
  if (CurPageID = wpWelcome) and (Installed <> '') and (Compared > 0) and not WizardSilent then
    Result := MsgBox('Replace version ' + Installed + ' with the older version {#AppVersion}?', mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES;
end;

{ Moves a file or folder, and waits up to 5 seconds for it: a virus scanner may be reading it. }
function MoveWithPatience(Source, Target: String): Boolean;
var
  I: Integer;
begin
  Result := RenameFile(Source, Target);
  for I := 1 to 20 do begin
    if Result then exit;
    Sleep(250);
    Result := RenameFile(Source, Target);
  end;
end;

{ Puts the files of the version before back, over what was installed of the new one. }
procedure PutBack;
var
  Names: TStringList;
  I: Integer;
begin
  if Previous = '' then exit;
  Log('Putting the version before back.');
  Names := TStringList.Create;
  try
    Names.CommaText := Folders;
    for I := 0 to Names.Count - 1 do
      if DirExists(Previous + '\' + Names[I]) then begin
        DelTree(AppDir + '\' + Names[I], True, True, True);
        if not MoveWithPatience(Previous + '\' + Names[I], AppDir + '\' + Names[I]) then Log('Could not put back ' + Names[I]);
      end;
    Names.CommaText := Files;
    for I := 0 to Names.Count - 1 do
      if FileExists(Previous + '\' + Names[I]) then begin
        { The new one may be running already (the icon by the clock): out of the way then, until the next update. }
        if FileExists(AppDir + '\' + Names[I]) and not DeleteFile(AppDir + '\' + Names[I]) then RenameFile(AppDir + '\' + Names[I], Previous + '\new-' + Names[I]);
        if not MoveWithPatience(Previous + '\' + Names[I], AppDir + '\' + Names[I]) then Log('Could not put back ' + Names[I]);
      end;
  finally
    Names.Free;
  end;
  { Only when it is empty: what could not be put back is still there then. }
  RemoveDir(Previous);
  Previous := '';
end;

{ Moves the files of the version before aside. (A running program can't be overwritten but can be moved: the icon by
  the clock is one, and a scheduled run waits in Update Windows.exe while it starts this installer.) Until the new
  ones are all there, PutBack can undo it. This also takes away the files a newer version no longer has. }
function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Names: TStringList;
  I: Integer;
  Failed: String;
begin
  Result := '';
  { AppMutex looks only when the installer starts. }
  if CheckForMutexes('Global\UpdateWindowsScript') then begin
    Result := 'Update Windows is updating this PC right now. Wait until it has finished, then try again.';
    exit;
  end;
  DeleteFile(AppDir + '\Update Windows.old.exe');   { from before 1.2.0 }
  if not FileExists(AppDir + '\update.ps1') then exit;
  { One from the last time may still be in use. }
  I := 0;
  repeat
    I := I + 1;
    Previous := AppDir + '\previous' + IntToStr(I);
    if DirExists(Previous) then DelTree(Previous, True, True, True);
  until not DirExists(Previous) or (I = 20);
  if not ForceDirectories(Previous) then begin
    Previous := '';
    Result := 'The folder ' + AppDir + ' can''t be changed. Nothing was changed.';
    exit;
  end;
  Failed := '';
  Names := TStringList.Create;
  try
    Names.CommaText := Folders;
    for I := 0 to Names.Count - 1 do
      if (Failed = '') and DirExists(AppDir + '\' + Names[I]) and not MoveWithPatience(AppDir + '\' + Names[I], Previous + '\' + Names[I]) then Failed := Names[I];
    Names.CommaText := Files;
    for I := 0 to Names.Count - 1 do
      if (Failed = '') and FileExists(AppDir + '\' + Names[I]) and not MoveWithPatience(AppDir + '\' + Names[I], Previous + '\' + Names[I]) then Failed := Names[I];
  finally
    Names.Free;
  end;
  if Failed <> '' then begin
    Log('In use: ' + Failed);
    PutBack;
    Result := 'Another program is using ' + AppDir + '\' + Failed + '. Close it, then try again. Nothing was changed.';
  end;
end;

{ Deletes a folder with a version before, and waits up to 5 seconds for it: the icon by the clock runs from it until it
  has started again as the new version (-AfterInstall, just before this, told it to). }
procedure DeletePrevious(Folder: String);
var
  I: Integer;
begin
  DelTree(Folder, True, True, True);
  for I := 1 to 20 do begin
    if not DirExists(Folder) then exit;
    Sleep(250);
    DelTree(Folder, True, True, True);
  end;
  Log('Still in use, the next update deletes it: ' + Folder);
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  Found: TFindRec;
begin
  if CurStep <> ssPostInstall then exit;
  Finished := True;
  { Downloaded installers: one of a newer version would undo going back. The one running now can't be deleted. }
  DelTree(AppDir + '\updates', True, True, True);
  if FindFirst(AppDir + '\previous*', Found) then
    try
      repeat
        if Found.Attributes and FILE_ATTRIBUTE_DIRECTORY <> 0 then DeletePrevious(AppDir + '\' + Found.Name);
      until not FindNext(Found);
    finally
      FindClose(Found);
    end;
end;

procedure DeinitializeSetup;
var
  Code: Integer;
begin
  if Finished then exit;
  PutBack;
  { The main window closed for this update: it comes back, and says that the new version isn't installed. }
  if OpenAfter then Exec(AppDir + '\Update Windows.exe', '', '', SW_SHOWNORMAL, ewNoWait, Code);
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
