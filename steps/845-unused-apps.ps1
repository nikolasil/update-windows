# Lists the apps none of whose programs Windows started in UnusedAppDays days, biggest first - ones
# you may want to uninstall to free space. Changes nothing. It goes by Windows' Prefetch records, so
# an app only used as a background service or plug-in may show up too.
@{
    Name = 'Unused apps'
    When = { $Settings.UnusedAppDays -gt 0 }
    Run  = {
        $runs = Get-ProgramLastRunTimes
        if (-not $runs.Times.Count) { Set-StepNote "can't tell: Windows isn't keeping Prefetch records"; return }
        $apps = @(Get-InstalledProgramFolders | ForEach-Object {
            $exes = @(Get-ChildItem -LiteralPath $_.Folder -Filter '*.exe' -File -Recurse -Depth 2 -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -notmatch '^(unins\d*|uninstall.*|update.*|.*crash.*|.*helper.*)\.exe$' } | ForEach-Object Name)
            $_ | Add-Member -NotePropertyName Exes -NotePropertyValue $exes -PassThru
        })
        $unused = @(Select-UnusedApps $apps $runs.Times $runs.Since $Settings.UnusedAppDays)
        # Programs without Windows' size estimate: measure their folder.
        foreach ($u in @($unused | Where-Object { -not $_.Bytes })) {
            $folder = ($apps | Where-Object Name -eq $u.Name | Select-Object -First 1).Folder
            $u.Bytes = [double](Get-ChildItem -LiteralPath $folder -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
        }
        $unused = @($unused | Sort-Object Bytes -Descending)
        if (-not $unused.Count) { Set-StepNote "every app was used in the last $($Settings.UnusedAppDays) days"; return }
        Write-Host "Not used in $($Settings.UnusedAppDays)+ days (uninstall in Settings > Apps > Installed apps):"
        foreach ($u in $unused) {
            $when = if ($u.LastUsed) { "last used $($u.LastUsed.ToString('yyyy-MM-dd'))" } else { "not used since at least $($runs.Since.ToString('yyyy-MM-dd'))" }
            Write-Host ("  {0,-45} {1,9}  {2}" -f $u.Name, (Format-Size $u.Bytes), $when)
        }
        $total = ($unused | Measure-Object Bytes -Sum).Sum
        Set-StepNote "$($unused.Count) app(s) not used in $($Settings.UnusedAppDays)+ days, $(Format-Size $total) in all"
    }
}
