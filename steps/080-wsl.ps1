# Updates the Windows Subsystem for Linux itself (not the Linux distributions inside it). When
# Microsoft's update server turns the update down (403 Forbidden and other HTTP errors), it tries
# once more after NetworkRetryDelaySeconds; if it's refused again, that's a warning, not a failure:
# WSL still works, at the version it has.
@{
    Name     = 'WSL'
    Phase = 'update'; Locks = 'msi'
    Requires = 'wsl'
    When     = { Test-WslInstalled }
    WhenNot  = 'WSL is not installed'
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
        $serverError = '(?i)HTTP_E_STATUS|Forbidden \(403\)|\((40[38]|429|50[0234])\)'
        for ($try = 1; ; $try++) {
            $out = @(wsl --update 2>&1 | ForEach-Object { "$_" })
            $code = $LASTEXITCODE
            $out
            if ($code -eq 0) { break }
            if (-not (@($out) -match $serverError)) { return }   # a real failure
            if ($try -ge 2) {
                $global:LASTEXITCODE = 0
                Write-Warning "Microsoft's WSL update server turned the update down twice ($(@(@($out) -match $serverError)[0].Trim())). WSL still works$(if ($before) { " at $before" }); it usually works again by the next run."
                Set-StepNote "update server refused - still $(if ($before) { $before } else { 'as it was' })"
                return
            }
            $delay = [int]$Settings.NetworkRetryDelaySeconds
            Write-Host "The WSL update server turned the update down - trying again in $delay seconds."
            Start-Sleep -Seconds $delay
        }
        $after = Get-WslVersion

        if ($before -and $after -and $before -ne $after) { Set-StepNote "$before -> $after" }
        elseif ($after) { Set-StepNote "already current ($after)" }
        else { Set-StepNote 'up to date' }
    }
}
