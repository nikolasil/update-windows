# Updates the Windows Subsystem for Linux itself (not the Linux distributions inside it).
@{
    Name     = 'WSL'
    Requires = 'wsl'
    Run      = { wsl --update }
}
