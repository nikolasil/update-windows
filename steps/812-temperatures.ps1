# Temperatures: the board's thermal zones (when it reports them to Windows), the drives' (now and
# the highest they report), and whether the firmware slowed the processor down since the last run -
# a sign it ran too hot (or hit a power limit). Fans aren't reported to Windows on most PCs; the
# board maker's tool shows them. Changes nothing.
@{
    Name = 'Temperatures'
    Phase = 'check'; Locks = 'disk:shared'   # not while the drives work hard
    Parallel = $true
    When = { $Settings.CheckTemperatures }
    Run  = {
        $zones = @(Get-CimInstance -Namespace 'root/wmi' -ClassName MSAcpi_ThermalZoneTemperature -ErrorAction SilentlyContinue | ForEach-Object {
            [pscustomobject]@{ Name = "Thermal zone $(("$($_.InstanceName)" -split '\\')[-1] -replace '_0$', '')"; Celsius = [math]::Round($_.CurrentTemperature / 10 - 273.15) }
        })
        $drives = @(Get-PhysicalDisk -ErrorAction SilentlyContinue | ForEach-Object {
            $c = $_ | Get-StorageReliabilityCounter -ErrorAction SilentlyContinue
            [pscustomobject]@{ Name = "$($_.FriendlyName)".Trim(); Celsius = [int]$c.Temperature; MaxCelsius = [int]$c.TemperatureMax }
        })
        $since = Get-StepLastDone 'temperatures'
        if (-not $since) { $since = (Get-Date).AddDays(-7) }
        $throttles = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Processor-Power'; Id = 37; StartTime = $since } -ErrorAction SilentlyContinue).Count
        $f = Get-ThermalFindings $zones $throttles $drives
        $f.Lines | ForEach-Object { Write-Host $_ }
        $f.Warnings | ForEach-Object { Write-Warning $_ }
        foreach ($z in @($zones | Where-Object { $_.Celsius -ge 15 -and $_.Celsius -le 115 })) { Set-StepTrend 'Board temperature C' $z.Name $z.Celsius }
        Save-StepDone 'temperatures'
        $hot = @($zones + $drives | Where-Object { $_.Celsius -ge 15 -and $_.Celsius -le 115 } | Measure-Object Celsius -Maximum).Maximum
        Set-StepNote ("$(if ($hot) { "hottest $hot C" } else { 'no temperatures reported' })" + $(if ($throttles) { ", slowed down $throttles time(s)" }))
    }
}
