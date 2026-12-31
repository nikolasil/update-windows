# Updates GitHub CLI extensions.
@{
    Name     = 'GitHub CLI extensions'
    Phase = 'update'; After = 'winget apps', 'Chocolatey packages', 'Node.js'
    Requires = 'gh'
    Run      = {
        $ext = @(gh extension list 2>$null | Where-Object { $_.Trim() })
        $global:LASTEXITCODE = 0
        if (-not $ext.Count) { Set-StepNote 'no extensions installed'; return }
        gh extension upgrade --all
    }
    Check    = {
        $ext = @(gh extension list 2>$null | Where-Object { $_.Trim() })
        $global:LASTEXITCODE = 0
        if (-not $ext.Count) { Set-StepNote 'no extensions installed'; return }
        gh extension upgrade --all --dry-run 2>&1 | Tee-Object -Variable out | Out-Host
        $n = Measure-Match $out 'would have upgraded'
        Set-StepNote $(if ($n) { "$n available" } else { 'up to date' })
    }
}
