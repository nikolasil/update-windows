# Installs the built installer for real, checks it, installs it again over itself, and uninstalls it.
# For GitHub's throwaway machines only (checks.yml): it changes the PC, and needs admin rights.
param([Parameter(Mandatory)][string]$Setup)
$ErrorActionPreference = 'Stop'
if (-not $env:GITHUB_ACTIONS) { throw 'Only for GitHub Actions: this installs and uninstalls Update Windows on this PC.' }
$app = Join-Path $env:ProgramFiles 'Update Windows'
$data = Join-Path $env:LOCALAPPDATA 'Update Windows'
$version = "$(Get-Content (Join-Path (Split-Path $PSScriptRoot) 'VERSION') -TotalCount 1)".Trim()
$failed = 0
function Assert-That([string]$What, [bool]$Ok) { Write-Host "$(if ($Ok) { 'OK    ' } else { 'FAILED' }) $What"; if (-not $Ok) { $script:failed++ } }
function Invoke-Setup([string]$File, [string]$Log) {
    $p = Start-Process $File -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/LOG=$Log" -PassThru
    if (-not $p.WaitForExit(180000)) { $p.Kill(); throw "$File did not finish in 3 minutes" }
    $p.ExitCode
}
function Get-Entry { Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue | Where-Object { "$($_.DisplayName)" -eq 'Update Windows' } }
function Invoke-App([string[]]$Options) { (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$app\update.ps1" @Options *>&1 | Out-String) }

Assert-That 'installs' ((Invoke-Setup $Setup "$env:RUNNER_TEMP\install.log") -eq 0)
Assert-That "is version $version" ((Get-Content "$app\VERSION" -TotalCount 1).Trim() -eq $version)
Assert-That 'is listed in Windows'' apps with its version' ((Get-Entry).DisplayVersion -eq $version)
Assert-That 'is in the Start menu' (Test-Path "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\Update Windows.lnk")
Assert-That 'leaves out what is only for development' (-not (Test-Path "$app\tests") -and -not (Test-Path "$app\installer") -and -not (Test-Path "$app\settings.local.psd1"))
# Who may change the program: only the system and administrators.
$others = @((Get-Acl "$app\update.ps1").Access | Where-Object {
    $_.AccessControlType -eq 'Allow' -and ($_.FileSystemRights -band ([Security.AccessControl.FileSystemRights]'WriteData, AppendData, Delete, ChangePermissions, TakeOwnership')) -and
    "$($_.IdentityReference)" -notmatch 'SYSTEM$|Administrators$|TrustedInstaller$|CREATOR OWNER$' })
Assert-That 'only administrators can change the program' ($others.Count -eq 0)
Assert-That 'sets up no scheduled run by itself' (-not (Get-ScheduledTask -TaskName 'Update Windows*' -ErrorAction SilentlyContinue))

$list = Invoke-App '-List'
Assert-That 'the installed copy lists its steps' ($list -like '*Self-update*' -and $list -like '*Disk cleanup*' -and $list -notlike '*Exception*')
$doctor = Invoke-App '-Doctor'
Assert-That 'its data is in the user''s folder' ($doctor -like "*$data*" -and $doctor -like "*$version, installed*" -and (Test-Path "$data\update-logs") -and -not (Test-Path "$app\update-logs"))

# A real run, of one step that changes nothing.
[void](Invoke-App '-Only', 'Hosts file', '-Unattended')
Assert-That 'a run writes its report there' (@(Get-ChildItem "$data\update-logs\Report" -Recurse -Filter *.html -ErrorAction SilentlyContinue).Count -eq 1)

# Again over itself, as an update does.
Set-Content "$data\settings.local.psd1" "@{ TempFileAgeDays = 9 }"
Set-Content "$app\lib\Gone.ps1" '# from an older version'
Set-Content "$app\VERSION" '0.0.1'
Assert-That 'installs over an older version' ((Invoke-Setup $Setup "$env:RUNNER_TEMP\again.log") -eq 0)
Assert-That 'the version is the new one' ((Get-Content "$app\VERSION" -TotalCount 1).Trim() -eq $version)
Assert-That 'files the new version lacks are gone' (-not (Test-Path "$app\lib\Gone.ps1"))
Assert-That 'settings and reports stay' ((Get-Content "$data\settings.local.psd1" -Raw) -like '*TempFileAgeDays = 9*' -and (Test-Path "$data\update-logs\history.csv"))

[void](Invoke-App '-Schedule', '-Unattended')
Assert-That 'the schedule starts the installed copy' ((Get-ScheduledTask -TaskName 'Update Windows*').Actions.Arguments -like "*$app\update.ps1*")

$code = Invoke-Setup "$app\unins000.exe" "$env:RUNNER_TEMP\uninstall.log"
foreach ($i in 1..60) { if (-not (Test-Path "$app\unins000.exe")) { break }; Start-Sleep 1 }   # it finishes in a copy of itself
Assert-That 'uninstalls' ($code -eq 0)
Assert-That 'the program is gone' (-not (Test-Path $app))
Assert-That 'and so are the schedule and the Start menu entry' (-not (Get-ScheduledTask -TaskName 'Update Windows*' -ErrorAction SilentlyContinue) -and -not (Test-Path "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\Update Windows.lnk") -and -not (Get-Entry))
Assert-That 'settings and reports are kept' (Test-Path "$data\update-logs\history.csv")
if ($failed) {
    Write-Host $list; Write-Host $doctor
    Get-ChildItem "$env:RUNNER_TEMP\*.log" | ForEach-Object { Write-Host "--- $($_.Name)"; Get-Content $_ -Tail 60 }
    throw "$failed check(s) failed"
}
