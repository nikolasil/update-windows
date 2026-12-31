# Lists the apps none of whose programs Windows started in UnusedAppDays days, biggest first - ones
# you may want to uninstall to free space. Changes nothing: the menu's "Unused apps"
# uninstalls the ones you tick (from the list saved in state\unused-apps.json). It goes by Windows'
# Prefetch records, so an app only used as a background service or plug-in may show up too:
# UnusedAppsIgnore leaves apps out, and runtimes, shell extensions and anti-cheat services never show.
@{
    Name = 'Unused apps'
    Phase = 'check'
    Parallel = $true
    When = { $Settings.UnusedAppDays -gt 0 }
    Run  = {
        $runs = Get-ProgramLastRunTimes
        if (-not $runs.Times.Count) { Set-StepNote "can't tell: Windows isn't keeping Prefetch records"; return }
        $apps = @(Get-InstalledProgramFolders | ForEach-Object {
            $exes = @(Get-ChildItem -LiteralPath $_.Folder -Filter '*.exe' -File -Recurse -Depth 4 -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -notmatch '^(unins\d*|uninstall.*|update.*|.*crash.*|.*helper.*)\.exe$' } | ForEach-Object Name)
            $_ | Add-Member -NotePropertyName Exes -NotePropertyValue $exes -PassThru
        })
        $unused = @(Select-UnusedApps $apps $runs.Times $runs.Since $Settings.UnusedAppDays (Get-Date) @($Settings.UnusedAppsIgnore))
        # Programs without Windows' size estimate: measure their folder.
        foreach ($u in @($unused | Where-Object { -not $_.Bytes })) {
            $folder = ($apps | Where-Object Name -eq $u.Name | Select-Object -First 1).Folder
            $u.Bytes = [double](Get-ChildItem -LiteralPath $folder -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
        }
        $unused = @($unused | Sort-Object Bytes -Descending)
        $since = $runs.Since.ToString('yyyy-MM-dd')
        Save-UnusedAppsState $LogRoot @{
            Run = (Get-Date -Format 'yyyy-MM-dd HH:mm'); Days = $Settings.UnusedAppDays; Since = $since
            Apps = @($unused | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Bytes = $_.Bytes; LastUsed = $(if ($_.LastUsed) { $_.LastUsed.ToString('yyyy-MM-dd') } else { $null }); Uninstall = $_.Uninstall; Key = $_.Key } })
        }
        if (-not $unused.Count) { Set-StepNote "every app was used in the last $($Settings.UnusedAppDays) days"; return }
        Write-Host "Not used in $($Settings.UnusedAppDays)+ days (the menu's ""Unused apps"" (Clean up) uninstalls them):"
        $width = [math]::Min(60, (($unused | ForEach-Object { $_.Name.Length }) | Measure-Object -Maximum).Maximum)
        foreach ($u in $unused) {
            $name = if ($u.Name.Length -gt $width) { $u.Name.Substring(0, $width - 3) + '...' } else { $u.Name }
            $when = if ($u.LastUsed) { "last used $($u.LastUsed.ToString('yyyy-MM-dd'))" } else { 'not used since the records began' }
            Write-Host ("  {0} {1,9}  {2}" -f $name.PadRight($width), (Format-Size $u.Bytes), $when)
        }
        if (@($unused | Where-Object { -not $_.LastUsed }).Count) { Write-Host "Windows' records of when programs ran go back to $since." }
        $total = ($unused | Measure-Object Bytes -Sum).Sum
        Set-StepNote "$($unused.Count) app(s) not used in $($Settings.UnusedAppDays)+ days, $(Format-Size $total) in all"
    }
}
