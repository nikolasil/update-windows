# Removes dangling images and unused build cache. Stopped containers and unused networks (and with
# them a stopped database's data) are left alone unless DockerPruneAll is on.
@{
    Name     = 'Docker cleanup'
    Phase = 'update'; After = 'winget apps', 'Chocolatey packages', 'Node.js', 'WSL'
    Requires = 'docker'
    Run      = {
        # Only this PC's own Docker: a context or DOCKER_HOST can point at a server.
        $target = "$(docker context inspect --format '{{.Endpoints.docker.Host}}' 2>$null)".Trim()
        if (-not $target) { $target = "$env:DOCKER_HOST" }
        if ($target -and $target -notmatch '^(npipe:|unix:|tcp://(localhost|127\.0\.0\.1)(:|/|$))') {
            Write-Host 'Docker is set to another computer - left alone.'
            Set-StepNote 'skipped (Docker is set to another computer)'
            $global:LASTEXITCODE = 0
            return
        }
        docker info *> $null
        if ($LASTEXITCODE -ne 0) {
            Write-Host "Docker isn't running - skipped."
            Set-StepNote 'skipped (Docker not running)'
            $global:LASTEXITCODE = 0
            return
        }
        $parts = @()
        $failed = $false
        if ($Settings.DockerPruneAll) {
            docker system prune -f | Tee-Object -Variable out
            $failed = $LASTEXITCODE -ne 0
            foreach ($line in $out) { if ($line -match 'Total reclaimed space: (.+)') { $parts += $Matches[1] } }
            Set-StepNote "reclaimed $($parts -join ', ')"
        } else {
            # (The build cache's line is just "Total:" in newer versions.)
            foreach ($job in @(@{ What = 'images'; Args = @('image', 'prune', '-f') }, @{ What = 'build cache'; Args = @('builder', 'prune', '-f') })) {
                docker @($job.Args) | Tee-Object -Variable out
                if ($LASTEXITCODE -ne 0) { $failed = $true; continue }
                foreach ($line in $out) { if ($line -match '^\s*Total(?: reclaimed space)?:\s*(.+?)\s*$') { $parts += "$($Matches[1]) $($job.What)" } }
            }
            Set-StepNote $(if ($parts.Count) { "reclaimed $($parts -join ', ')" } else { 'nothing to reclaim' })
        }
        $global:LASTEXITCODE = [int]$failed
    }
}
