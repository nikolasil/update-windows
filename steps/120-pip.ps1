# One step per installed Python (found through the py launcher, or just 'python' without it):
# removes broken leftovers of interrupted installs, upgrades pip, then (if UpgradeAllPipPackages)
# every outdated package in that Python's global site-packages. Packages in KeepPackages (pip too)
# are left as they are.

$pythons = Get-Pythons   # version -> python.exe

foreach ($version in $pythons.Keys) {
    # Anaconda and uv look after their own Pythons: pip would break the one, and refuses in the other.
    $dir = if ("$($pythons[$version])" -match '\\') { Split-Path $pythons[$version] }
    if ($dir -and ((Test-Path -LiteralPath (Join-Path $dir 'conda-meta')) -or (Test-Path -LiteralPath (Join-Path $dir 'Lib\EXTERNALLY-MANAGED')))) { continue }
    @{
        Name      = "pip (Python $version)"
        Phase = 'update'; After = 'winget apps', 'Chocolatey packages', 'Node.js', 'Microsoft Store apps'; Locks = 'pip'   # (a Python can come from the Store)
        Variables = @{ Python = $pythons[$version] }
        Run       = {
            $done = @()
            [void](& $Python -m pip --version 2>$null)
            if ($LASTEXITCODE -ne 0) { $global:LASTEXITCODE = 0; Set-StepNote 'skipped (this Python has no pip)'; return }

            # Folders starting with ~ are leftovers of interrupted installs; they cause
            # "Ignoring invalid distribution" warnings.
            $site = (& $Python -c "import sysconfig; print(sysconfig.get_paths()['purelib'])").Trim()
            $junk = @(Get-ChildItem -LiteralPath $site -Filter '~*' -Force -ErrorAction SilentlyContinue)
            foreach ($j in $junk) {
                Write-Host "Removing broken leftover $($j.FullName)"
                Remove-Item -LiteralPath $j.FullName -Recurse -Force
            }
            if ($junk.Count) { $done += "removed $($junk.Count) broken leftovers" }

            # Newer pip prints a blank line after the version; only the first line counts.
            if (Test-KeptPackage 'pip') { Write-Host 'Keeping pip as it is (KeepPackages).' }
            else {
                $before = @(& $Python -m pip --version)[0] -replace '^pip (\S+).*', '$1'
                & $Python -m pip install --upgrade pip
                if ($LASTEXITCODE -ne 0) { return }
                $after = @(& $Python -m pip --version)[0] -replace '^pip (\S+).*', '$1'
                if ($before -ne $after) { $done += "pip $before -> $after" }
            }

            if ($Settings.UpgradeAllPipPackages) {
                # ForEach-Object unrolls the array - Windows PowerShell's ConvertFrom-Json returns it as one object.
                $outdated = @(& $Python -m pip list --outdated --format=json 2>$null | Out-String | ConvertFrom-Json | ForEach-Object { $_ })
                if ($LASTEXITCODE -ne 0) { return }
                $outdated | Where-Object { Test-KeptPackage $_.name } | ForEach-Object { Write-Host "Keeping $($_.name) $($_.version) (KeepPackages)." }
                $outdated = @($outdated | Where-Object { -not (Test-KeptPackage $_.name) })
                if ($outdated.Count) {
                    $outdated | ForEach-Object { Write-Host "  $($_.name) $($_.version) -> $($_.latest_version)" }
                    # Everything installed goes along by name (the kept ones with their version): pip then sees what
                    # each one needs, and doesn't upgrade one past what another allows.
                    $list = { @(& $Python -m pip list --format=json --exclude-editable --disable-pip-version-check 2>$null | Out-String | ConvertFrom-Json | ForEach-Object { $_ }) }
                    $trouble = { @(& $Python -m pip check --disable-pip-version-check 2>$null | Where-Object { "$_" -match ' (has requirement|requires) ' }) }
                    $had = @{}; foreach ($p in (& $list)) { $had["$($p.name)"] = "$($p.version)" }
                    $conflicts = @(& $trouble)
                    $code = 1
                    if ($had.Count) {
                        $file = [IO.Path]::GetTempFileName()
                        try {
                            [IO.File]::WriteAllLines($file, [string[]]@($had.Keys | Where-Object { $_ -ne 'pip' } | ForEach-Object { if (Test-KeptPackage $_) { "$_==$($had[$_])" } else { $_ } }))
                            & $Python -m pip install --upgrade -r $file
                            $code = $LASTEXITCODE
                        } finally { Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue }
                    }
                    $failed = @()
                    if ($code -ne 0) {
                        # One that isn't on the Internet's list, say, stops them all: the outdated ones one at a time.
                        foreach ($p in $outdated) { & $Python -m pip install --upgrade $p.name; if ($LASTEXITCODE -ne 0) { $failed += $p.name } }
                    }
                    $now = @{}; foreach ($p in (& $list)) { $now["$($p.name)"] = "$($p.version)" }
                    $new = @(& $trouble | Where-Object { $conflicts -notcontains $_ })
                    if ($new.Count) { Write-Warning "Some Python packages don't fit together any more: $($new -join '; '). Go back to an older version, in the menu, can undo one." }
                    $moved = @($outdated | Where-Object { $failed -notcontains $_.name -and (-not $now.Count -or $now["$($_.name)"] -ne "$($_.version)") })
                    $held = $outdated.Count - $moved.Count - $failed.Count
                    $done += "$($moved.Count) packages upgraded"
                    if ($held) { $done += "$held held back by what other packages need" }
                    if ($failed.Count) { $done += "failed: $($failed -join ', ')" }
                    $global:LASTEXITCODE = [int][bool]$failed.Count
                } else {
                    Write-Host 'All pip packages are up to date.'
                }
            }
            Set-StepNote $(if ($done.Count) { $done -join ', ' } else { 'nothing to update' })
        }
        Check     = {
            $outdated = @(& $Python -m pip list --outdated --format=json --disable-pip-version-check 2>$null | Out-String | ConvertFrom-Json | ForEach-Object { $_ })
            if ($LASTEXITCODE -ne 0) { return }
            if (-not $Settings.UpgradeAllPipPackages) { $outdated = @($outdated | Where-Object { $_.name -eq 'pip' }) }
            $outdated = @($outdated | Where-Object { -not (Test-KeptPackage $_.name) })
            $outdated | ForEach-Object { Write-Host "  $($_.name) $($_.version) -> $($_.latest_version)" }
            Set-StepNote $(if ($outdated.Count) { "$($outdated.Count) available" } else { 'up to date' })
        }
    }
}
