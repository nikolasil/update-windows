# Lists folders that apps you uninstalled left behind (in AppData, ProgramData and Program Files),
# with their size: those of LeftoversMinMB or more. Which apps were uninstalled comes from the saved
# app lists (update-logs\App lists), so it finds apps uninstalled since the first run that saved
# them. Changes nothing: check a folder, then delete it (or use the app's own cleanup tool).
@{
    Name    = 'Leftovers of uninstalled apps'
    Phase = 'check'
    Parallel = $true
    Timeout = 15
    When    = { $Settings.LeftoversMinMB -gt 0 }
    Run     = {
        $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
                'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
                'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
        $programs = @(Get-ItemProperty $keys -ErrorAction SilentlyContinue | Where-Object DisplayName)
        $installed = @($programs | ForEach-Object DisplayName) + @($programs | Where-Object InstallLocation | ForEach-Object { "$($_.InstallLocation)".Trim('"', ' ').TrimEnd('\') })
        $gone = @(Get-UninstalledPrograms $LogRoot @($programs | ForEach-Object DisplayName))
        if (-not $gone.Count) { Set-StepNote 'no apps uninstalled since the app lists began'; return }
        Write-Host "$($gone.Count) app(s) uninstalled since the app lists began."
        $found = @(foreach ($l in @(Select-LeftoverFolders @(Get-AppDataFolders) $gone $installed)) {
            $bytes = Get-FolderBytes $l.Path
            if ($bytes -ge $Settings.LeftoversMinMB * 1MB) { [pscustomobject]@{ Path = $l.Path; App = $l.App; Bytes = $bytes } }
        })
        if (-not $found.Count) { Set-StepNote "nothing of $($Settings.LeftoversMinMB) MB or more left by the $($gone.Count) uninstalled app(s)"; return }
        $total = ($found | Measure-Object Bytes -Sum).Sum
        Write-Host "Left behind ($(Format-Size $total)):"
        foreach ($f in $found | Sort-Object Bytes -Descending) { Write-Host ("  {0,9}  {1}  (from {2})" -f (Format-Size $f.Bytes), $f.Path, $f.App) }
        Set-StepNote "$($found.Count) folder(s) left by uninstalled apps, $(Format-Size $total)"
    }
}
