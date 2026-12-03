# Things update.ps1 knows how to update but that have no step yet.
# When one of these shows up on the PC (and no step has the same Name), the run drafts a step
# file for it in suggested-steps\ and tells you. Add entries here to teach it new things.
#
# Each entry:
#   Name      step name for the draft (once a step with this Name exists, it's no longer suggested)
#   Requires  command(s) that must exist for it to be detected
#   Detect    optional scriptblock instead of Requires; detected when it returns something truthy
#   Run       body of the draft step's Run block, as text
#   Note      optional: why it's worth adding, or what to watch out for

@{
    Name     = 'Scoop apps'
    Requires = 'scoop'
    Run      = @'
scoop update
scoop update *
'@
}

@{
    Name     = 'Rust toolchains'
    Requires = 'rustup'
    Run      = 'rustup update'
}

@{
    Name     = 'pipx apps'
    Requires = 'pipx'
    Run      = 'pipx upgrade-all'
}

@{
    Name     = 'uv tools'
    Requires = 'uv'
    Run      = 'uv tool upgrade --all'
}

@{
    Name     = 'Conda'
    Requires = 'conda'
    Run      = 'conda update -n base conda -y'
    Note     = 'Updates conda itself in the base environment, not the packages in your environments.'
}

@{
    Name     = 'pnpm global packages'
    Requires = 'pnpm'
    Run      = 'pnpm update -g'
}

@{
    Name     = 'Bun'
    Requires = 'bun'
    Run      = 'bun upgrade'
}

@{
    Name     = 'Deno'
    Requires = 'deno'
    Run      = 'deno upgrade'
}

@{
    Name     = 'mise'
    Requires = 'mise'
    Run      = @'
mise self-update --yes
mise upgrade
'@
}

@{
    Name     = 'Ruby gems'
    Requires = 'gem'
    Run      = @'
gem update --system
gem update
'@
}

@{
    Name     = 'Composer'
    Requires = 'composer'
    Run      = @'
composer self-update
composer global update
'@
}

@{
    Name     = 'Flutter'
    Requires = 'flutter'
    Run      = 'flutter upgrade'
}

@{
    Name     = 'Google Cloud CLI'
    Requires = 'gcloud'
    Run      = 'gcloud components update --quiet'
}

@{
    Name     = 'Azure CLI'
    Requires = 'az'
    Run      = 'az upgrade --yes'
}

@{
    Name     = 'Android SDK'
    Requires = 'sdkmanager'
    Run      = 'sdkmanager --update'
}

@{
    Name     = '.NET workloads'
    Requires = 'dotnet'
    Detect   = { (Test-Tool dotnet) -and (dotnet --list-sdks 2>$null) }
    Run      = 'dotnet workload update'
}

@{
    Name     = 'VS Code Insiders extensions'
    Requires = 'code-insiders'
    Run      = 'code-insiders --update-extensions'
}

@{
    Name     = 'PowerShell 7 modules'
    Requires = 'pwsh'
    Detect   = { (Test-Tool pwsh) -and (pwsh -NoProfile -Command 'Get-InstalledModule -ErrorAction SilentlyContinue | Select-Object -First 1') }
    Run      = @'
pwsh -NoProfile -Command 'Get-InstalledModule | ForEach-Object { Update-Module -Name $_.Name -Force }'
'@
    Note     = 'Modules installed for PowerShell 7 are separate from the ones the "PowerShell modules" step updates.'
}

@{
    Name     = 'Microsoft Office'
    Detect   = { Test-Path "$env:ProgramFiles\Common Files\microsoft shared\ClickToRun\OfficeC2RClient.exe" }
    Run      = @'
# Starts Office's own updater; it finishes in the background.
& "$env:ProgramFiles\Common Files\microsoft shared\ClickToRun\OfficeC2RClient.exe" /update user displaylevel=false forceappshutdown=false
Set-StepNote 'Office update started'
'@
}

@{
    Name     = 'WSL Linux packages'
    Requires = 'wsl'
    # Any distribution besides Docker Desktop's own.
    Detect   = { (Test-Tool wsl) -and (@((wsl -l -q) -replace "`0", '' | Where-Object { $_.Trim() -and $_ -notlike 'docker-desktop*' }).Count) }
    Run      = @'
$distros = @((wsl -l -q) -replace "`0", '' | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_ -notlike 'docker-desktop*' })
foreach ($d in $distros) {
    Write-Host "--- $d ---"
    wsl -d $d -u root -- sh -c 'if command -v apt-get >/dev/null; then apt-get update && DEBIAN_FRONTEND=noninteractive apt-get -y upgrade; elif command -v dnf >/dev/null; then dnf -y upgrade; elif command -v pacman >/dev/null; then pacman -Syu --noconfirm; else echo "no known package manager"; fi'
}
Set-StepNote "$($distros.Count) distribution(s) updated"
'@
}
