# One step per installed Python (found through the py launcher, or just 'python' without it):
# removes broken leftovers of interrupted installs, upgrades pip, then (if UpgradeAllPipPackages)
# every outdated package in that Python's global site-packages. Packages in KeepPackages (pip too)
# are left as they are.

$pythons = Get-Pythons   # version -> python.exe

foreach ($version in $pythons.Keys) {
    @{
        Name      = "pip (Python $version)"
        Variables = @{ Python = $pythons[$version] }
        Run       = {
            $done = @()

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
                    & $Python -m pip install --upgrade @($outdated | ForEach-Object { $_.name })
                    if ($LASTEXITCODE -ne 0) { return }
                    $done += "$($outdated.Count) packages upgraded"
                } else {
                    Write-Host 'All pip packages are up to date.'
                }
            }
            Set-StepNote $(if ($done.Count) { $done -join ', ' } else { 'nothing to update' })
        }
        Check     = {
            $outdated = @(& $Python -m pip list --outdated --format=json --disable-pip-version-check 2>$null | Out-String | ConvertFrom-Json | ForEach-Object { $_ })
            if ($LASTEXITCODE -ne 0) { return }
            $outdated | ForEach-Object { Write-Host "  $($_.name) $($_.version) -> $($_.latest_version)" }
            Set-StepNote $(if ($outdated.Count) { "$($outdated.Count) available" } else { 'up to date' })
        }
    }
}
