# How the network connection is doing: the wired link speed (a 100 Mbps link on a gigabit port
# usually means a bad cable), the Wi-Fi signal, how often Wi-Fi dropped since the last run, and
# pings to the router and the internet (lost pings mean an unreliable connection). The ping time
# and Wi-Fi signal are charted in History.html. Changes nothing.
@{
    Name    = 'Network'
    Phase = 'check'; Locks = 'network'   # alone on it: downloads make the pings slow
    Parallel = $true
    Timeout = 5
    When    = { $Settings.CheckNetwork }
    Run     = {
        $wired = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' -and $_.MediaType -eq '802.3' } |
            ForEach-Object { [pscustomobject]@{ Name = $_.Name; Mbps = [math]::Round($_.ReceiveLinkSpeed / 1e6) } })
        $wifi = ConvertFrom-WlanInterfaces @(netsh wlan show interfaces 2>$null)
        $global:LASTEXITCODE = 0
        $since = Get-StepLastDone 'network'
        if (-not $since) { $since = (Get-Date).AddDays(-7) }
        # Not the times Windows or you left Wi-Fi on purpose (the reason in the event: 3, 5, 11).
        $drops = @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-WLAN-AutoConfig/Operational'; Id = 8003; StartTime = $since } -ErrorAction SilentlyContinue |
            Where-Object { -not ($_.Properties.Count -gt 8 -and $_.Properties[8].Value -in 3, 5, 11) }).Count
        $gateway = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Sort-Object RouteMetric | Select-Object -First 1 -ExpandProperty NextHop
        $router = if ($gateway -and $gateway -ne '0.0.0.0') { Get-PingStats $gateway }
        $internet = Get-PingStats '1.1.1.1'
        $f = Get-NetworkFindings $wifi $wired $router $internet $drops
        $f.Lines | ForEach-Object { Write-Host $_ }
        $f.Warnings | ForEach-Object { Write-Warning $_ }
        if ($null -ne $internet.AvgMs) { Set-StepTrend 'Ping ms' 'Internet' $internet.AvgMs }
        if ($wifi) { Set-StepTrend 'Wi-Fi signal %' $wifi.Ssid $wifi.Signal }
        Save-StepDone 'network'
        Set-StepNote $(if ($f.Note) { $f.Note } else { 'not connected' })
    }
}
