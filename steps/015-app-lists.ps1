# Saves lists of what is installed, before anything changes - handy for rebuilding the PC or seeing
# what a run changed. Saved in update-logs\App lists\<month>\<day>\ (the last run of the day wins).
# To reinstall from the winget list:  winget import -i winget.json
@{
    Name = 'App lists'
    Run  = {
        $dir = Join-Path $LogRoot "App lists\$(Get-Date -Format 'yyyy-MM')\$(Get-Date -Format 'yyyy-MM-dd')"
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        $saved = @()

        if (Test-Tool winget) {
            # Packages winget can't reinstall are listed as messages; the file still has the rest.
            winget export -o (Join-Path $dir 'winget.json') --include-versions --accept-source-agreements --disable-interactivity | Out-Null
            if ($LASTEXITCODE -eq 0) { $saved += 'winget' } else { Write-Host "winget export failed (exit code $LASTEXITCODE)." }
        }
        if (Test-Tool choco) {
            choco export (Join-Path $dir 'chocolatey.config') --include-version-numbers | Out-Null
            if ($LASTEXITCODE -eq 0) { $saved += 'Chocolatey' }
        }
        if (Test-Tool npm) {
            npm ls -g --depth=0 --json 2>$null | Set-Content -LiteralPath (Join-Path $dir 'npm-global.json') -Encoding UTF8
            $saved += 'npm'
        }
        if (Test-Tool code) {
            code --list-extensions --show-versions | Set-Content -LiteralPath (Join-Path $dir 'vscode-extensions.txt') -Encoding UTF8
            $saved += 'VS Code'
        }
        $modules = @(Get-InstalledModule -ErrorAction SilentlyContinue)
        if ($modules.Count) {
            $modules | ForEach-Object { "$($_.Name) $($_.Version)" } | Set-Content -LiteralPath (Join-Path $dir 'powershell-modules.txt') -Encoding UTF8
            $saved += 'PowerShell modules'
        }
        # Every installed program Windows knows about, from the registry (includes ones no package manager handles).
        $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
                'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
                'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
        Get-ItemProperty $keys -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName -and -not $_.SystemComponent } |
            Sort-Object DisplayName -Unique |
            Select-Object DisplayName, DisplayVersion, Publisher |
            Export-Csv -LiteralPath (Join-Path $dir 'installed-programs.csv') -NoTypeInformation -Encoding UTF8
        $saved += 'installed programs'

        $global:LASTEXITCODE = 0
        Write-Host "Saved in $dir"
        Set-StepNote "saved: $($saved -join ', ')"
    }
}
