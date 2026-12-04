# Upgrades all Chocolatey packages, except those in KeepPackages.
@{
    Name     = 'Chocolatey packages'
    Requires = 'choco'
    Run      = {
        $keep = @(Get-KeptPackages)
        $except = @(if ($keep.Count) { "--except=`"$($keep -join ',')`"" })
        choco upgrade all -y --no-progress @except | Tee-Object -Variable out
        foreach ($line in $out) {
            if ($line -match 'Chocolatey upgraded (\d+)/(\d+) packages') { Set-StepNote "$($Matches[1]) of $($Matches[2]) upgraded" }
        }
    }
    Check    = {
        # -r: one "name|current|available|pinned" line per outdated package.
        $outdated = @(choco outdated -r | Where-Object { $_ -match '^[^|]+\|[^|]+\|[^|]+\|' })
        if ($LASTEXITCODE -ne 0) { return }
        $outdated | ForEach-Object { $p = $_ -split '\|'; Write-Host "  $($p[0]) $($p[1]) -> $($p[2])$(if ($p[3] -eq 'true') { ' (pinned)' })" }
        Set-StepNote $(if ($outdated.Count) { "$($outdated.Count) available" } else { 'up to date' })
    }
}
