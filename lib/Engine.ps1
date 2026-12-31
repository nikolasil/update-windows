# What "Update Windows.exe" loads into itself for the work behind its windows (launcher\Engine.cs): the functions and
# the state that update.ps1 has, without its windows.
param([Parameter(Mandatory)][string]$Root)

# (A file that can't be read just now: then all of this is tried again, instead of going on without its functions.)
$ErrorActionPreference = 'Stop'
. "$Root\lib\Paths.ps1"
. "$Root\lib\StepHelpers.ps1"
foreach ($lib in 'Session', 'Settings', 'Logging', 'Runner', 'Discovery', 'Report', 'Alerts', 'Trends', 'Tray', 'WindowData') { . (Get-ScriptFile "$Root\lib\$lib.ps1") }
$ErrorActionPreference = 'Continue'
$DataFolder = Get-DataFolder $Root   # settings.local.psd1 and update-logs
$Run = @{
    LogRoot  = Join-Path $DataFolder 'update-logs'
    Started  = Get-Date; Today = Get-Date -Format 'yyyy-MM-dd'; Month = Get-Date -Format 'yyyy-MM'
    Settings = Read-Settings (Join-Path $Root 'settings.psd1') (Get-LocalSettingsPath $Root)
    Only = @(); Skip = @(); Unattended = $false; Windowed = $true; Results = [ordered]@{}; Notes = @{}; Skipped = [ordered]@{}; StepProblems = @()
}
$Settings = $Run.Settings   # for the steps' When conditions
$LogRoot = $Run.LogRoot
