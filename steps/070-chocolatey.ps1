# Upgrades all Chocolatey packages, except those in KeepPackages. The exit codes that mean "worked,
# restart needed" (3010, 1641, 350) aren't failures.
@{
    Name     = 'Chocolatey packages'
    Phase = 'update'; Locks = 'msi'
    Requires = 'choco'
    Run      = {
        $keep = @(Get-KeptPackages)
        $except = @(if ($keep.Count) { "--except=`"$($keep -join ',')`"" })
        choco upgrade all -y --no-progress @except | Tee-Object -Variable out
        $note = $null
        foreach ($line in $out) {
            if ($line -match 'Chocolatey upgraded (\d+)/(\d+) packages') { $note = "$($Matches[1]) of $($Matches[2]) upgraded" }
        }
        # 3010 and 1641: it worked, a restart is needed.
        if ($LASTEXITCODE -in 3010, 1641) {
            Write-Host "Chocolatey finished with code ${LASTEXITCODE}: a restart is needed."
            $global:LASTEXITCODE = 0
            $note = (@($note, 'restart needed') | Where-Object { $_ }) -join ', '
        }
        # 350: a restart was already waiting, so Chocolatey upgraded nothing. Not a failure, but not done either.
        elseif ($LASTEXITCODE -eq 350) {
            Write-Warning 'A restart is waiting, so Chocolatey upgraded nothing. Restart the PC; the next run upgrades them.'
            $global:LASTEXITCODE = 0
            $note = 'nothing upgraded: restart first'
        }
        if ($note) { Set-StepNote $note }
    }
    Check    = {
        # -r: one "name|current|available|pinned" line per outdated package.
        $outdated = @(choco outdated -r | Where-Object { $_ -match '^[^|]+\|[^|]+\|[^|]+\|' })
        if ($LASTEXITCODE -ne 0) { return }
        # Those a run leaves as they are don't count.
        $stay = @(foreach ($line in $outdated) {
            $p = $line -split '\|'
            $why = if ($p[3] -eq 'true') { 'pinned' } elseif (Test-KeptPackage $p[0]) { 'KeepPackages' }
            Write-Host "  $($p[0]) $($p[1]) -> $($p[2])$(if ($why) { " ($why)" })"
            if ($why) { $p[0] }
        })
        $n = $outdated.Count - $stay.Count
        Set-StepNote "$(if ($n) { "$n available" } else { 'up to date' })$(if ($stay.Count) { ", $($stay.Count) kept as they are" })"
    }
}
