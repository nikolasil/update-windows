# Upgrades all Chocolatey packages.
@{
    Name     = 'Chocolatey packages'
    Requires = 'choco'
    Run      = {
        choco upgrade all -y --no-progress | Tee-Object -Variable out
        foreach ($line in $out) {
            if ($line -match 'Chocolatey upgraded (\d+)/(\d+) packages') { Set-StepNote "$($Matches[1]) of $($Matches[2]) upgraded" }
        }
    }
}
