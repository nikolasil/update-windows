# Warns when the graphics driver, the BIOS or the motherboard's drivers (chipset, network, sound)
# are old, with where to get newer ones. Changes nothing: Windows Update rarely brings these, the
# maker's site can't be read reliably to know the newest, and a BIOS update is best done by hand.
@{
    Name = 'Graphics driver and BIOS'
    Phase = 'check'
    Parallel = $true
    When = { $Settings.GraphicsDriverMaxAgeDays -gt 0 -or $Settings.BiosMaxAgeDays -gt 0 -or $Settings.BoardDriverMaxAgeDays -gt 0 }
    Run  = {
        $notes = @()
        # In a virtual machine nobody can update the BIOS from inside.
        $pc = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
        $vm = "$($pc.Manufacturer) $($pc.Model)" -match 'Virtual Machine|VMware|VirtualBox|innotek|QEMU|\bKVM\b|\bXen\b|Parallels|HVM domU'
        if ($vm) { $notes += 'a virtual machine: its BIOS comes from the program that runs it' }
        if ($Settings.GraphicsDriverMaxAgeDays -gt 0) {
            $adapters = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue |
                Where-Object { $_.DriverDate -and $_.Name -notmatch 'Basic Display|Basic Render|Remote|Virtual|Parsec|Hyper-V|Mirage|VMware|QXL|Parallels|VirtualBox' })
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
        if ($Settings.BiosMaxAgeDays -gt 0 -and -not $vm) {
            $bios = Get-CimInstance Win32_BIOS -ErrorAction SilentlyContinue
            if ($bios.ReleaseDate) {
                $board = Get-CimInstance Win32_BaseBoard -ErrorAction SilentlyContinue
                $days = [int]((Get-Date) - $bios.ReleaseDate).TotalDays
                Write-Host ("  BIOS {0} ({1}) from {2:yyyy-MM-dd} ({3} old), {4} {5}" -f $bios.SMBIOSBIOSVersion, $bios.Manufacturer, $bios.ReleaseDate, (Format-Age $days), $pc.Manufacturer, $pc.Model)
                if ($days -gt $Settings.BiosMaxAgeDays) {
                    $page = Get-BiosSupportPage $pc.Manufacturer $board.Manufacturer
                    $where = if ($page) { "Look for a newer one for your $(("$($pc.Manufacturer) $($pc.Model)").Trim()) at $page" } else { 'Look for a newer one on the PC or motherboard maker''s site.' }
                    Write-Warning "The BIOS is $(Format-Age $days) old. $where (it often fixes security and stability problems)."
                    $maker = if ($pc.Manufacturer -match 'O\.?E\.?M|System manufacturer|Default') { $board.Manufacturer } else { $pc.Manufacturer }
                    Get-BiosUpdateSteps "$maker $($board.Manufacturer)" "$($board.Product)" "$($bios.SMBIOSBIOSVersion)" | ForEach-Object { Write-Host $_ }
                    $notes += "BIOS $(Format-Age $days) old"
                } else { $notes += "BIOS from $($bios.ReleaseDate.ToString('yyyy-MM-dd'))" }
            }
        }
        if ($Settings.BoardDriverMaxAgeDays -gt 0 -and -not $vm) {
            $board = @(Select-BoardDrivers @(Get-CimInstance Win32_PnPSignedDriver -ErrorAction SilentlyContinue))
            if ($board.Count) { Write-Host '  Motherboard drivers:' }
            $old = @()
            foreach ($d in $board) {
                $days = [int]((Get-Date) - $d.Date).TotalDays
                Write-Host ("    {0,-16} {1,-42} {2} from {3:yyyy-MM-dd} ({4} old)" -f $d.Kind, $d.Name, $d.Version, $d.Date, (Format-Age $days))
                if ($days -gt $Settings.BoardDriverMaxAgeDays) { $old += $d }
            }
            if ($old.Count) {
                $boardInfo = Get-CimInstance Win32_BaseBoard -ErrorAction SilentlyContinue
                $page = Get-BiosSupportPage $pc.Manufacturer $boardInfo.Manufacturer
                $model = "$($boardInfo.Manufacturer) $($boardInfo.Product)".Trim()
                $where = if ($page) { "the downloads for your board$(if ($model) { " ($model)" }) at $page" } else { 'the PC or motherboard maker''s site' }
                foreach ($d in $old) { Write-Warning "The $($d.Kind.ToLower()) driver ($($d.Name)) is $(Format-Age ([int]((Get-Date) - $d.Date).TotalDays)) old. Look for a newer one in $where." }
                $notes += "$(($old | ForEach-Object { $_.Kind.ToLower() } | Select-Object -Unique) -join ', ') driver$(if ($old.Count -gt 1) { 's' }) over $(Format-Age $Settings.BoardDriverMaxAgeDays) old"
            }
        }
        Set-StepNote ($notes -join ', ')
    }
}
