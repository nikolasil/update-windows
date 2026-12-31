# Updates VS Code extensions. VS Code can only update them all, so the ones in KeepPackages are put
# back to the version they had.
@{
    Name     = 'VS Code extensions'
    Phase = 'update'; After = 'winget apps', 'Chocolatey packages', 'Node.js'
    Requires = 'code'
    Run      = {
        $kept = @{}
        if (@(Get-KeptPackages).Count) {
            foreach ($line in @(code --list-extensions --show-versions 2>$null)) {
                if ($line -match '^(.+)@(\S+)$' -and (Test-KeptPackage $Matches[1])) { $kept[$Matches[1]] = $Matches[2] }
            }
        }
        code --update-extensions | Tee-Object -Variable out
        # Kept extensions are put back even when the update failed halfway; the exit code still counts.
        $exit = $LASTEXITCODE
        if ($kept.Count) {
            $now = @{}
            foreach ($line in @(code --list-extensions --show-versions 2>$null)) { if ($line -match '^(.+)@(\S+)$') { $now[$Matches[1]] = $Matches[2] } }
            foreach ($id in $kept.Keys) {
                if ($now[$id] -and $now[$id] -ne $kept[$id]) {
                    Write-Host "Putting $id back to $($kept[$id]) (KeepPackages)."
                    code --install-extension "$id@$($kept[$id])" --force
                    $out = @($out | Where-Object { "$_" -notmatch "^Extension '$([regex]::Escape($id))' " })
                }
            }
        }
        $global:LASTEXITCODE = $exit
        if ($exit -ne 0) { return }
        # "Extension 'docker.docker' v0.19.2 was successfully updated."
        $updated = @($out | ForEach-Object { if ("$_" -match "^Extension '([^']+)' v(\S+) was successfully updated") { "$($Matches[1]) $($Matches[2])" } })
        Set-StepNote $(if ($updated.Count) { "$($updated.Count) updated: $($updated -join ', ')" } else { 'all up to date' })
    }
}
