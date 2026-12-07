# Removes dangling images and unused build cache. Stopped containers and unused networks (and with
# them a stopped database's data) are left alone unless DockerPruneAll is on.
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
        $parts = @()
        $failed = $false
        if ($Settings.DockerPruneAll) {
            docker system prune -f | Tee-Object -Variable out
            $failed = $LASTEXITCODE -ne 0
            foreach ($line in $out) { if ($line -match 'Total reclaimed space: (.+)') { $parts += $Matches[1] } }
            Set-StepNote "reclaimed $($parts -join ', ')"
        } else {
            foreach ($job in @(@{ What = 'images'; Args = @('image', 'prune', '-f') }, @{ What = 'build cache'; Args = @('builder', 'prune', '-f') })) {
                docker @($job.Args) | Tee-Object -Variable out
                if ($LASTEXITCODE -ne 0) { $failed = $true; continue }
                foreach ($line in $out) { if ($line -match 'Total reclaimed space: (.+)') { $parts += "$($Matches[1]) $($job.What)" } }
            }
            Set-StepNote $(if ($parts.Count) { "reclaimed $($parts -join ', ')" } else { 'nothing to reclaim' })
        }
        $global:LASTEXITCODE = [int]$failed
    }
}
