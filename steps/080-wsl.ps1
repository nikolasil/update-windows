# Updates the Windows Subsystem for Linux itself (not the Linux distributions inside it).
@{
    Name     = 'WSL'
    Requires = 'wsl'
    Run      = {
        # Without this wsl.exe prints UTF-16, which shows up as "C h e c k i n g".
        $env:WSL_UTF8 = '1'
        # Reads all the output: stopping wsl early (Select-Object -First 1) makes it exit with 255.
        function Get-WslVersion {
            $v = "$(@(wsl --version 2>$null)[0])" -replace '^\D*', ''
            $global:LASTEXITCODE = 0   # older WSL doesn't know --version; that's not a failure
            $v
        }

        $before = Get-WslVersion
        wsl --update
        if ($LASTEXITCODE -ne 0) { return }
        $after = Get-WslVersion

        if ($before -and $after -and $before -ne $after) { Set-StepNote "$before -> $after" }
        elseif ($after) { Set-StepNote "already current ($after)" }
        else { Set-StepNote 'up to date' }
    }
}
