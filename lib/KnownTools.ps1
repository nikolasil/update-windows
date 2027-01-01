# The extra steps: things this tool knows how to update, which are off until you switch them on (the menu's
# "Extra steps", or the ExtraSteps setting). When one of these shows up on the PC, a run tells you. Add entries
# here to teach it new things.
#
# Each entry:
#   Name      the step's name (once a file in steps\ has a step with this name, this one is no longer used)
#   Help      what it updates, in a few words
#   Requires  command(s) that must exist for it to be detected
#   Detect    optional scriptblock instead of Requires; detected when it returns something truthy. Only look for
#             files: a program started here can ask something, or take its time.
#   Run       body of the step's Run block, as text. Nobody can answer a question: runs give programs an empty
#             input, and "@() | tool" does too in a terminal. Only the last program's exit code counts, so keep an
#             earlier one that failed. (Windows PowerShell drops double quotes inside a program's argument.)
#   Timeout   optional: minutes (default StepTimeoutMinutes)
#   Note      optional: why it's worth adding, or what to watch out for
#   Phase, After, Locks   when it may run beside others (lib\Plan.ps1)

# A tool can come from any of these, and nothing may replace it while it runs: the extra steps wait for them.
$own = 'winget apps', 'Microsoft Store apps', 'Chocolatey packages', 'WSL', 'Node.js', 'npm global packages', 'pip (*', 'VS Code extensions',
       '.NET tools', 'GitHub CLI extensions', 'Docker cleanup', 'Flutter'
$tools = $own + 'Scoop apps'
# mise brings languages of its own (Node.js, PHP, Java), and takes the old one away: what runs on those waits for it too.
$more = $tools + 'mise', 'Rust toolchains', 'pipx apps', 'uv tools', 'MSYS2 packages'

@{
    Name     = 'Scoop apps'
    Phase    = 'update'; After = $own; Locks = 'msi'
    Help     = 'Programs installed with Scoop'
    Requires = 'scoop'
    Run      = @'
scoop update
$first = $LASTEXITCODE
scoop update * 6>&1 | Tee-Object -Variable out
$code = $LASTEXITCODE
# It passes over an app that is open, and still says that all went well.
$done = @(); $open = @(); $app = ''
foreach ($line in $out) {
    if ("$line" -match "^Updating '([^']+)' \(") { $app = $Matches[1]; $done += $app }
    elseif ($app -and "$line" -like 'Running process detected*') { $open += $app; $done = @($done | Where-Object { $_ -ne $app }); $app = '' }
}
if ($open.Count) { Write-Warning "Not updated, as they are open: $($open -join ', '). Close them, and run this step again." }
if (-not $code) { Set-StepNote "$(if ($done.Count) { "$($done.Count) updated: $($done -join ', ')" } elseif ($open.Count) { 'none updated' } else { 'nothing to update' })$(if ($open.Count) { "; open, so not updated: $($open -join ', ')" })" }
$global:LASTEXITCODE = if ($first) { $first } else { $code }
'@
}

@{
    Name     = 'Rust toolchains'
    Phase    = 'update'; After = $tools
    Help     = 'The Rust programming language'
    Requires = 'rustup'
    Run      = 'rustup update'
}

@{
    Name     = 'pipx apps'
    Phase    = 'update'; After = $tools
    Help     = 'Python programs installed with pipx'
    Requires = 'pipx'
    Run      = 'pipx upgrade-all'
}

@{
    Name     = 'uv tools'
    Phase    = 'update'; After = $tools
    Help     = 'Python programs installed with uv'
    Requires = 'uv'
    Run      = 'uv tool upgrade --all'
}

@{
    Name     = 'Conda'
    Phase    = 'update'; After = $more
    Help     = 'Conda itself, not the packages in your environments'
    Detect   = { Get-CondaPath }
    Run      = '@() | & (Get-CondaPath) update -n base conda -y'
    Note     = 'Updates conda itself in the base environment, not the packages in your environments. Newer versions want Anaconda''s terms accepted first: open a conda prompt and run conda tos accept.'
}

@{
    Name     = 'pnpm global packages'
    Phase    = 'update'; After = $tools
    Help     = 'Command-line tools installed with pnpm'
    Requires = 'pnpm'
    Run      = 'pnpm update -g'
}

@{
    Name     = 'Bun'
    Phase    = 'update'; After = $tools
    Help     = 'The Bun JavaScript runtime'
    Requires = 'bun'
    Run      = 'bun upgrade'
}

@{
    Name     = 'Deno'
    Phase    = 'update'; After = $tools
    Help     = 'The Deno JavaScript runtime'
    Requires = 'deno'
    Run      = 'deno upgrade'
}

@{
    Name     = 'mise'
    Phase    = 'update'; After = $tools + @('Rust toolchains', 'pipx apps', 'uv tools', 'pnpm global packages', 'Bun', 'Deno')
    Help     = 'mise, and the developer tools it installed'
    Requires = 'mise'
    Run      = @'
mise self-update --yes
if ($LASTEXITCODE -ne 0) { Write-Host 'mise itself was not updated: what installed it (winget, Scoop) does that.' }
mise upgrade
'@
}

@{
    Name     = 'Ruby gems'
    Phase    = 'update'; After = $more
    Help     = 'Ruby''s packages'
    Requires = 'gem'
    Run      = @'
@() | gem update --system
if ($LASTEXITCODE -ne 0) { Write-Warning 'RubyGems itself could not be updated. An old Ruby may need a newer one first.' }
@() | gem update
'@
}

@{
    Name     = 'Composer'
    Phase    = 'update'; After = $more
    Help     = 'Composer, and PHP''s global packages'
    Requires = 'composer'
    Run      = @'
composer self-update --no-interaction
$first = $LASTEXITCODE
# Without global packages there is nothing more, and "global update" would fail.
$folder = "$(composer config --global home 2>$null)".Trim()
if ($folder -and (Test-Path -LiteralPath (Join-Path $folder 'composer.json'))) { composer global update --no-interaction } else { $global:LASTEXITCODE = 0 }
if ($first) { $global:LASTEXITCODE = $first }
'@
}

@{
    Name     = 'Google Cloud CLI'
    Phase    = 'update'; After = $tools
    Help     = 'Google Cloud''s command-line tools'
    Requires = 'gcloud'
    Run      = @'
# Without questions it only updates when it runs on a copy of its own Python, not the one it would replace.
$was = $env:CLOUDSDK_PYTHON
try {
    if (-not $was) {
        $python = "$(@(gcloud components copy-bundled-python 2>$null)[-1])".Trim()
        if ($python -and (Test-Path -LiteralPath $python)) { $env:CLOUDSDK_PYTHON = $python }
    }
    gcloud components update --quiet
} finally { $env:CLOUDSDK_PYTHON = $was }
'@
}

@{
    Name     = 'Azure CLI'
    Phase    = 'update'; After = $tools
    Help     = 'Extensions of Microsoft Azure''s command-line tool; winget updates the tool itself'
    Requires = 'az'
    Run      = @'
# Not "az upgrade": it opens an installer and doesn't wait for it.
$names = @(az extension list --query '[].name' -o tsv | Where-Object { $_ })
$failed = @()
if ($LASTEXITCODE -ne 0) { return }
# (Without --only-show-errors, one that is up to date already counts as a warning.)
foreach ($n in $names) { az extension update --name $n --only-show-errors; if ($LASTEXITCODE -ne 0) { $failed += $n } }
Set-StepNote $(if ($failed.Count) { "failed: $($failed -join ', ')" } else { "$($names.Count) extension(s) looked at" })
$global:LASTEXITCODE = [int][bool]$failed.Count
'@
}

@{
    Name     = 'Android SDK'
    Phase    = 'update'; After = $more
    Help     = 'The parts of the Android developer kit'
    Timeout  = 60
    Detect   = { Get-SdkManagerPath }
    Run      = 'Update-AndroidSdk'
    Note     = 'Needs Java. A part with a licence you have not accepted yet stays as it is: accept it in Android Studio.'
}

@{
    Name     = '.NET workloads'
    Phase    = 'update'; After = $tools; Locks = 'msi', 'dotnet'
    Help     = 'Extra parts of the .NET developer kit'
    Requires = 'dotnet'
    Detect   = { (Test-Tool dotnet) -and (dotnet --list-sdks 2>$null) }
    Run      = 'dotnet workload update'
}

@{
    Name     = 'VS Code Insiders extensions'
    Phase    = 'update'; After = $tools
    Help     = 'Add-ons of the Insiders edition of Visual Studio Code'
    Requires = 'code-insiders'
    Run      = 'code-insiders --update-extensions'
}

@{
    Name     = 'PowerShell 7 modules'
    Phase    = 'update'; After = $tools; Locks = 'msi'
    Help     = 'Add-ons of PowerShell 7'
    Detect   = { (Test-Tool pwsh) -and @(Get-ChildItem -LiteralPath (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'PowerShell\Modules'), "$env:ProgramFiles\PowerShell\Modules" -Directory -ErrorAction SilentlyContinue).Count }
    Run      = @'
$keep = (@(Get-KeptPackages) | ForEach-Object { ConvertTo-QuotedText $_ }) -join ','
# Only those with a newer version: -Force installs the others again, each time.
pwsh -NoProfile -NonInteractive -Command ('$keep = @(' + $keep + '); $bad = 0; $new = @(); foreach ($m in @(Get-InstalledModule | Where-Object { $keep -notcontains $_.Name })) { try { $v = (Find-Module -Name $m.Name -Repository $m.Repository -ErrorAction Stop).Version; if (($v -as [version]) -gt ($m.Version -as [version])) { Update-Module -Name $m.Name -Force -ErrorAction Stop; $new += $m.Name + [char]32 + $v } } catch { Write-Host $_; $bad = 1 } }; if ($new.Count) { ''##note: updated '' + ($new -join '', '') } elseif (-not $bad) { ''##note: nothing to update'' }; exit $bad')
'@
    Note     = 'Modules installed for PowerShell 7 are separate from the ones the "PowerShell modules" step updates.'
}

@{
    Name     = 'Microsoft Office'
    Phase    = 'update'; After = $tools; Locks = 'msi'
    Help     = 'Starts Office''s own updater, which goes on in the background'
    Detect   = { Test-Path "$env:ProgramFiles\Common Files\microsoft shared\ClickToRun\OfficeC2RClient.exe" }
    Run      = @'
# Starts Office's own updater; it finishes in the background.
& "$env:ProgramFiles\Common Files\microsoft shared\ClickToRun\OfficeC2RClient.exe" /update user displaylevel=false forceappshutdown=false
Set-StepNote 'Office update started'
'@
}

@{
    Name     = 'WSL Linux packages'
    Phase    = 'update'; After = $tools
    Help     = 'The programs inside your Linux systems'
    Timeout  = 60
    # Any distribution besides Docker Desktop's own.
    Detect   = { @(Get-LinuxSystems).Count }
    Run      = @'
$distros = @(Get-LinuxSystems); $failed = @()
foreach ($d in $distros) {
    Write-Host "--- $d ---"
    # A settings file you changed stays as it is: nobody could answer the question.
    @() | wsl -d $d -u root -- sh -c 'if command -v apt-get >/dev/null; then apt-get update && DEBIAN_FRONTEND=noninteractive apt-get -y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold upgrade; elif command -v dnf >/dev/null; then dnf -y upgrade; elif command -v pacman >/dev/null; then pacman -Syu --noconfirm; elif command -v zypper >/dev/null; then zypper --non-interactive refresh && if grep -qi tumbleweed /etc/os-release; then zypper --non-interactive dup; else zypper --non-interactive update; fi; elif command -v apk >/dev/null; then apk update && apk upgrade; else echo no known package manager; exit 3; fi'
    if ($LASTEXITCODE -ne 0) { $failed += $d }
}
Set-StepNote "$($distros.Count - $failed.Count) of $($distros.Count) Linux system(s) updated$(if ($failed.Count) { ", failed: $($failed -join ', ')" })"
$global:LASTEXITCODE = [int][bool]$failed.Count
'@
}

@{
    Name     = 'Go tools'
    Phase    = 'update'; After = $more
    Help     = 'Programs installed with go install'
    Requires = 'gup'
    Run      = 'gup update'
    Note     = 'Uses gup (go install github.com/nao1215/gup@latest) to update binaries installed with go install.'
}

@{
    Name     = 'Cargo apps'
    Phase    = 'update'; After = $more
    Help     = 'Programs installed with cargo install'
    Requires = 'cargo-install-update'
    Run      = 'cargo install-update -a'
    Note     = 'Updates programs installed with cargo install (needs cargo install cargo-update).'
}

@{
    Name     = 'Poetry'
    Phase    = 'update'; After = $more + 'Conda'
    Help     = 'Python''s Poetry tool'
    Requires = 'poetry'
    Run      = 'poetry self update'
    Note     = 'If Poetry was installed with pipx, the pipx step already updates it - ignore this one.'
}

@{
    Name     = 'Yarn global packages'
    Phase    = 'update'; After = $more
    Help     = 'Command-line tools installed with Yarn 1'
    Detect   = { (Test-Tool yarn) -and (Test-Path -LiteralPath "$env:LOCALAPPDATA\Yarn\Data\global\package.json") }
    Run      = @'
if ("$(@() | yarn --version 2>$null)" -notlike '1.*') { $global:LASTEXITCODE = 0; Set-StepNote 'not Yarn 1'; return }
yarn global upgrade
'@
    Note     = 'Yarn 1 only; newer Yarn versions have no global packages.'
}

@{
    Name     = 'Julia'
    Phase    = 'update'; After = $tools
    Help     = 'The Julia programming language'
    Requires = 'juliaup'
    Run      = 'juliaup update'
}

@{
    Name     = 'MSYS2 packages'
    Phase    = 'update'; After = $tools
    Help     = 'The programs inside MSYS2'
    Timeout  = 60
    Detect   = { Test-Path "$env:SystemDrive\msys64\usr\bin\bash.exe" }
    Run      = @'
# Twice: the first time can stop after updating its own core.
foreach ($i in 1, 2) { @() | & "$env:SystemDrive\msys64\usr\bin\bash.exe" -lc 'pacman --noconfirm -Syuu' }
'@
}

@{
    Name     = 'Dell drivers and BIOS'
    Phase    = 'update'; After = $tools + 'Windows Update'; Locks = 'msi', 'servicing', 'wua'
    Help     = 'With Dell Command | Update; may need a restart'
    Timeout  = 60
    Detect   = { Get-DellUpdatePath }
    Run      = @'
# Dell Command | Update. Exit codes: 0 = done, 1 = restart needed, 5 = restart first, and look again after it, 500 = nothing to install.
& (Get-DellUpdatePath) /applyUpdates -reboot=disable -silent
if ($LASTEXITCODE -eq 1) { Set-StepNote 'updates installed - restart needed'; $global:LASTEXITCODE = 0 }
elseif ($LASTEXITCODE -eq 5) {
    Write-Warning 'Dell Command | Update waits for a restart from before. Restart the PC; the next run looks for updates again.'
    Set-StepNote 'not finished: restart first'; $global:LASTEXITCODE = 0
}
elseif ($LASTEXITCODE -eq 500) { Set-StepNote 'nothing to install'; $global:LASTEXITCODE = 0 }
elseif ($LASTEXITCODE -eq 0) { Set-StepNote 'updates installed' }
'@
    Note     = 'Dell Command | Update suspends BitLocker for BIOS updates itself.'
}

@{
    Name     = 'Lenovo drivers and BIOS'
    Phase    = 'update'; After = $tools + 'Windows Update'; Locks = 'msi', 'servicing', 'wua'
    Help     = 'With Lenovo System Update; may need a restart'
    Timeout  = 60
    Detect   = { Test-Path "${env:ProgramFiles(x86)}\Lenovo\System Update\tvsu.exe" }
    Run      = @'
# Lenovo System Update: installs recommended and critical updates. Only type 3 ones: types 1 and 4 restart or shut
# down the PC themselves, whatever -noreboot says.
& "${env:ProgramFiles(x86)}\Lenovo\System Update\tvsu.exe" /CM -search R -action INSTALL -noicon -includerebootpackages 3 -noreboot -nolicense
'@
    Note     = 'Updates that restart the PC by themselves (some BIOS ones) are left to you: open Lenovo System Update for those. It may return before it finishes installing.'
}

@{
    Name     = 'HP drivers and BIOS'
    Phase    = 'update'; After = $tools + 'Windows Update'; Locks = 'msi', 'servicing', 'wua'
    Help     = 'With HP Image Assistant; may need a restart'
    Timeout  = 60
    Detect   = { Test-Path "$env:ProgramFiles\HP\HPIA\HPImageAssistant.exe" }
    Run      = @'
# HP Image Assistant: installs recommended drivers, BIOS and firmware silently.
$report = Join-Path $LogRoot 'HP Image Assistant'
& "$env:ProgramFiles\HP\HPIA\HPImageAssistant.exe" /Operation:Analyze /Action:Install /Selection:All /Category:Drivers,BIOS,Firmware /Silent /AutoCleanup /ReportFolder:"$report"
# 256 and 257 = nothing to install, 3010 = restart needed, 3011 = some can only be installed by hand, 4104 = HP has no list for
# this version of Windows yet and took a general one (said in place of how it went).
$note = switch ($LASTEXITCODE) {
    0 { 'updates installed' }
    { $_ -in 256, 257 } { 'nothing to install' }
    3010 { 'updates installed - restart needed' }
    3011 { Write-Warning 'Some HP updates can only be installed by hand: open HP Image Assistant for those.'; 'some updates have to be installed by hand' }
    4104 { "done with HP's general list, as it has none for this Windows version yet" }
}
if ($note) { Set-StepNote $note; $global:LASTEXITCODE = 0 }
'@
    Note     = 'Expects HP Image Assistant extracted to Program Files\HP\HPIA (it has no installer).'
}
