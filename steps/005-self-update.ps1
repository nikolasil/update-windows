# Checks GitHub for a newer version of this script. With SelfUpdate = 'pull' it pulls it when no
# files here were changed; with 'tell' it only says so. The new version is used from the next run.
@{
    Name      = 'Self-update'
    Timeout   = 5
    Requires  = 'git'
    When      = { $Settings.SelfUpdate -ne 'never' }
    Variables = @{ Root = Split-Path $PSScriptRoot }
    Run       = {
        if (-not (Test-Path -LiteralPath (Join-Path $Root '.git'))) { Set-StepNote 'not a git copy - nothing to check'; return }
        # The run is elevated while the folder belongs to you, and git refuses such folders unless told.
        $safe = "safe.directory=$($Root -replace '\', '/')"
        $git = { git -C $Root -c $safe @args }
        & $git fetch --quiet
        if ($LASTEXITCODE -ne 0) {
            Write-Warning "Couldn't reach GitHub to look for a newer version."
            $global:LASTEXITCODE = 0; Set-StepNote "couldn't check"; return
        }
        $counts = @("$(& $git rev-list --left-right --count 'HEAD...@{u}')".Trim() -split '\s+')
        if ($LASTEXITCODE -ne 0 -or $counts.Count -ne 2) {
            $global:LASTEXITCODE = 0; Set-StepNote 'this branch has no upstream on GitHub - nothing to compare'; return
        }
        $changed = [bool](& $git status --porcelain --untracked-files=no)
        $plan = Get-SelfUpdatePlan ([int]$counts[1]) ([int]$counts[0]) $changed $Settings.SelfUpdate
        if ($plan.Action -eq 'pull') {
            & $git pull --ff-only --quiet
            if ($LASTEXITCODE -ne 0) { Write-Warning 'git pull failed; the script was left as it was.'; $global:LASTEXITCODE = 0; Set-StepNote 'pull failed'; return }
        }
        if ($plan.Action -eq 'tell') { Write-Warning $plan.Note }
        Set-StepNote $plan.Note
    }
}
