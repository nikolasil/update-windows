# Updates GitHub CLI extensions.
@{
    Name     = 'GitHub CLI extensions'
    Requires = 'gh'
    Run      = {
        $ext = @(gh extension list 2>$null | Where-Object { $_.Trim() })
        $global:LASTEXITCODE = 0
        if (-not $ext.Count) { Set-StepNote 'no extensions installed'; return }
        gh extension upgrade --all
    }
}
