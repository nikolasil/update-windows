# Checks GitHub for a newer version of this tool. A copy made by the installer downloads the newest release
# (SelfUpdate = 'pull'), and update.ps1 installs it once the run is over. A copy made with git pulls it when no
# files here were changed; it's used from the next run. With 'tell' both only say so.
@{
    Name      = 'Self-update'
    Phase = $(if (Test-Installed (Split-Path $PSScriptRoot)) { 'check' }); Anytime = $true; Locks = 'network:shared'   # a git copy changes its own files: alone, without a phase
    Timeout   = 5
    When      = { $Settings.SelfUpdate -ne 'never' }
    Variables = @{ Root = Split-Path $PSScriptRoot }
    Run       = {
        if (Test-Installed $Root) {
            $now = Get-AppVersion $Root
            try { $release = Get-LatestRelease }
            catch { Write-Warning "Couldn't reach GitHub to look for a newer version."; Set-StepNote "couldn't check"; return }
            if (-not (Test-NewerVersion $release.Version $now)) { Set-StepNote "up to date ($now)"; return }
            if ($Settings.SelfUpdate -ne 'pull') {
                Write-Warning "Version $($release.Version) is out (this is $now): https://github.com/nikolasil/update-windows/releases/latest"
                Set-StepNote "$($release.Version) is out"; return
            }
            if (-not $release.Url) { Write-Warning "Version $($release.Version) is out, but its installer isn't there to download yet."; Set-StepNote "$($release.Version) can't be downloaded yet"; return }
            try { [void](Save-Release $release $Root) }
            catch { Write-Warning "Version $($release.Version) was not downloaded: $_"; Set-StepNote "$($release.Version) not downloaded"; return }
            Set-StepNote "$now -> $($release.Version), installed when this run is over"
            return
        }
        if (-not (Test-Path -LiteralPath (Join-Path $Root '.git')) -or -not (Get-Command git -ErrorAction SilentlyContinue)) { Set-StepNote 'not a git copy - nothing to check'; return }
        # The run is elevated while the folder belongs to you, and git refuses such folders unless told.
        $safe = "safe.directory=$($Root.Replace('\', '/'))"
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
