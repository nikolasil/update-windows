# Installs everything Windows Update offers (including drivers). Never restarts by itself.
@{
    Name    = 'Windows Update'
    Timeout = 180
    Run     = {
        if (-not (Get-Module -ListAvailable PSWindowsUpdate)) {
            Write-Host 'Installing the PSWindowsUpdate module (one-time)...'
            Enable-Tls12
            if (-not (Get-PackageProvider -ListAvailable -Name NuGet -ErrorAction SilentlyContinue)) {
                Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force -ErrorAction Stop | Out-Null
            }
            Install-Module PSWindowsUpdate -Scope AllUsers -Force -ErrorAction Stop
        }
        Import-Module PSWindowsUpdate -ErrorAction Stop

        $updates = @(Install-WindowsUpdate -AcceptAll -IgnoreReboot -ErrorAction Stop)
        if (-not $updates.Count) { Write-Host 'No Windows updates available.'; Set-StepNote 'nothing to install'; return }

        # Keep the last status reported for each update.
        $final = @($updates | Group-Object Title | ForEach-Object { $_.Group[-1] })
        $final | Format-Table -AutoSize -Wrap KB, Size, Result, Title
        $bad = @($final | Where-Object { $_.Result -eq 'Failed' })
        if ($bad.Count) { Write-Warning "Failed to install: $(($bad | ForEach-Object Title) -join '; ')" }
        Set-StepNote "$($final.Count - $bad.Count) installed$(if ($bad.Count) { ", $($bad.Count) failed" })"
    }
}
