# Removes stopped containers, unused networks, dangling images and build cache.
@{
    Name     = 'Docker cleanup'
    Requires = 'docker'
    Run      = {
        docker info *> $null
        if ($LASTEXITCODE -ne 0) {
            Write-Host "Docker isn't running - skipped."
            Set-StepNote 'skipped (Docker not running)'
            $global:LASTEXITCODE = 0
            return
        }
        docker system prune -f | Tee-Object -Variable out
        foreach ($line in $out) { if ($line -match 'Total reclaimed space: (.+)') { Set-StepNote "reclaimed $($Matches[1])" } }
    }
}
