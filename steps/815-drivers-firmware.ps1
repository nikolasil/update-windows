# Warns when the graphics driver or the BIOS is old, with where to get a newer one. Changes nothing:
# Windows Update rarely brings these, and a BIOS update is best done by hand.
@{
    Name = 'Graphics driver and BIOS'
    When = { $Settings.GraphicsDriverMaxAgeDays -gt 0 -or $Settings.BiosMaxAgeDays -gt 0 }
    Run  = {
        $notes = @()
        if ($Settings.GraphicsDriverMaxAgeDays -gt 0) {
            $adapters = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue |
                Where-Object { $_.DriverDate -and $_.Name -notmatch 'Basic Display|Basic Render|Remote|Virtual|Parsec|Hyper-V|Mirage' })
            foreach ($a in $adapters) {
                $days = [int]((Get-Date) - $a.DriverDate).TotalDays
                Write-Host ("  {0,-40} driver {1} from {2:yyyy-MM-dd} ({3} old)" -f $a.Name, $a.DriverVersion, $a.DriverDate, (Format-Age $days))
                if ($days -gt $Settings.GraphicsDriverMaxAgeDays) {
                    $page = Get-GraphicsDriverPage $a.Name
                    Write-Warning "The $($a.Name) driver is $(Format-Age $days) old.$(if ($page) { " Newer ones: $page" } else { ' Look for a newer one on its maker''s site.' })"
                    $notes += "$($a.Name) driver $(Format-Age $days) old"
                } else { $notes += "graphics driver from $($a.DriverDate.ToString('yyyy-MM-dd'))" }
            }
        }
        if ($Settings.BiosMaxAgeDays -gt 0) {
            $bios = Get-CimInstance Win32_BIOS -ErrorAction SilentlyContinue
            if ($bios.ReleaseDate) {
                $pc = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
                $board = Get-CimInstance Win32_BaseBoard -ErrorAction SilentlyContinue
                $days = [int]((Get-Date) - $bios.ReleaseDate).TotalDays
                Write-Host ("  BIOS {0} ({1}) from {2:yyyy-MM-dd} ({3} old), {4} {5}" -f $bios.SMBIOSBIOSVersion, $bios.Manufacturer, $bios.ReleaseDate, (Format-Age $days), $pc.Manufacturer, $pc.Model)
                if ($days -gt $Settings.BiosMaxAgeDays) {
                    $page = Get-BiosSupportPage $pc.Manufacturer $board.Manufacturer
                    $where = if ($page) { "Look for a newer one for your $(("$($pc.Manufacturer) $($pc.Model)").Trim()) at $page" } else { 'Look for a newer one on the PC or motherboard maker''s site.' }
                    Write-Warning "The BIOS is $(Format-Age $days) old. $where (it often fixes security and stability problems)."
                    $notes += "BIOS $(Format-Age $days) old"
                } else { $notes += "BIOS from $($bios.ReleaseDate.ToString('yyyy-MM-dd'))" }
            }
        }
        Set-StepNote ($notes -join ', ')
    }
}
