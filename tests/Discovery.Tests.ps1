# The extra steps, your own steps, and programs nothing updates (lib\Discovery.ps1, lib\KnownTools.ps1,
# lib\helpers\More.ps1).

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
    $known = @(& (Join-Path $RepoRoot 'lib\KnownTools.ps1'))
    $names = @($AllSteps | ForEach-Object Name)
}
AfterAll { Remove-TestFolder }

Describe 'Known tools' {
    It 'each has Name, Run and Requires or Detect' {
        $known | Where-Object { -not $_.Name -or -not $_.Run -or -not ($_.Requires -or $_.Detect) } | Should -BeNullOrEmpty
    }
    It 'none already has a step' {
        $known | Where-Object { $names -contains $_.Name } | Should -BeNullOrEmpty
    }
    It 'each says what it updates, and turns into a step' {
        foreach ($k in $known) {
            $k.Help | Should -Not -BeNullOrEmpty -Because $k.Name
            $step = ConvertTo-ExtraStep $k
            $step.Run | Should -BeOfType [scriptblock]
            Get-StepHelp $step.Name $step.File | Should -Be 'An extra step you switched on'
        }
    }
    It 'their text for a program has no double quotes, which Windows PowerShell drops' {
        foreach ($k in $known) {
            foreach ($c in ([regex]::Matches($k.Run, "(sh -c|-lc|-Command) \('?[^\r\n]*|(sh -c|-lc) '[^\r\n]*"))) { $c.Value | Should -Not -Match '"' -Because $k.Name }
        }
        ($known | Where-Object Name -eq 'Lenovo drivers and BIOS').Run | Should -Match '-includerebootpackages 3 -noreboot'
    }
    It 'says which Linux systems failed' {
        $step = ConvertTo-ExtraStep ($known | Where-Object Name -eq 'WSL Linux packages')
        Mock Get-LinuxSystems { 'Debian', 'Ubuntu' }
        function wsl { $global:LASTEXITCODE = if ($args[1] -eq 'Debian') { 100 } else { 0 } }
        $script:noted = ''
        Mock Set-StepNote { $script:noted = $Text }
        . $step.Run 6>$null
        $script:noted | Should -Be '1 of 2 Linux system(s) updated, failed: Debian'
        $LASTEXITCODE | Should -Be 1
        $global:LASTEXITCODE = 0
    }
    It 'knows the package managers of the Linux systems that Microsoft offers' {
        $run = ($known | Where-Object Name -eq 'WSL Linux packages').Run
        foreach ($tool in 'apt-get', 'dnf', 'pacman', 'zypper', 'apk') { $run | Should -Match "command -v $tool " }
    }
    It 'says which Scoop apps were open and so not updated: Scoop ends as if all went well' {
        # As the real one: a script that only shows what it did.
        Set-Content "$TestTemp\scoop.ps1" @'
if ($args.Count -eq 1) { Write-Host 'Scoop was updated successfully!'; exit 0 }
Write-Host 'Updating 2 outdated apps:'
Write-Host "Updating 'git' (2.50 -> 2.51)"
Write-Host "'git' (2.51) was installed successfully!"
Write-Host "Updating 'vlc' (3.0.20 -> 3.0.21)"
Write-Host 'ERROR The following instances of "vlc" are still running. Close them and try again.'
Write-Host 'Running process detected, skip updating.'
exit [int]$env:FAKE_SCOOP
'@
        Set-Alias scoop "$TestTemp\scoop.ps1"
        $step = ConvertTo-ExtraStep ($known | Where-Object Name -eq 'Scoop apps')
        $said = @(. $step.Run *>&1 | ForEach-Object { "$_" })
        $said | Should -Contain '##note: 1 updated: git; open, so not updated: vlc'
        $said | Should -Contain 'Not updated, as they are open: vlc. Close them, and run this step again.'
        $LASTEXITCODE | Should -Be 0
        $env:FAKE_SCOOP = '1'
        try { $said = @(. $step.Run *>&1 | ForEach-Object { "$_" }) } finally { $env:FAKE_SCOOP = $null }
        $LASTEXITCODE | Should -Be 1
        $said -like '##note*' | Should -BeNullOrEmpty
        Set-Content "$TestTemp\scoop.ps1" "Write-Host 'Latest versions for all apps are installed!'; exit 0"
        @(. $step.Run *>&1 | ForEach-Object { "$_" }) | Should -Contain '##note: nothing to update'
    }
    It 'an Azure extension that is up to date is no warning' {
        # As the real one: without that option it warns "Latest version ... is already installed".
        function az { if ($args[1] -eq 'list') { 'ssh' } elseif ($args -notcontains '--only-show-errors') { "WARNING: Latest version of 'ssh' is already installed." }; $global:LASTEXITCODE = 0 }
        $step = ConvertTo-ExtraStep ($known | Where-Object Name -eq 'Azure CLI')
        @(. $step.Run) | Should -Be '##note: 1 extension(s) looked at'
    }
    It 'installs only the PowerShell 7 modules that have a newer version' {
        $step = ConvertTo-ExtraStep ($known | Where-Object Name -eq 'PowerShell 7 modules')
        Mock Get-KeptPackages { 'Kept' }
        function pwsh { $script:asked = $args[-1] }
        . $step.Run
        $fake = @'
function Get-InstalledModule { foreach ($n in 'Same', 'Old', 'Kept') { [pscustomobject]@{ Name = $n; Version = '1.9.0'; Repository = 'PSGallery' } } }
function Find-Module($Name, $Repository) { if ($env:FAKE_GONE) { throw 'not there' }; [pscustomobject]@{ Version = $(if ($Name -eq 'Same') { '1.9.0' } else { '1.10.0' }) } }
function Update-Module($Name, [switch]$Force) { "did $Name" }
'@
        $file = "$TestTemp\pwsh.ps1"
        Set-Content $file "$fake`r`n$script:asked"
        @(powershell -NoProfile -ExecutionPolicy Bypass -File $file) | Should -Be @('did Old', '##note: updated Old 1.10.0')
        $LASTEXITCODE | Should -Be 0
        $env:FAKE_GONE = '1'
        try { @(powershell -NoProfile -ExecutionPolicy Bypass -File $file) | Should -Be @('not there', 'not there') } finally { $env:FAKE_GONE = $null }
        $LASTEXITCODE | Should -Be 1
        $global:LASTEXITCODE = 0
    }
    It 'says how the tools of Dell and HP went, by their exit codes' {
        $bat = "$TestTemp\maker.cmd"
        Set-Content $bat '@exit /b %FAKE_EXIT%'
        $try = { param($run, $code) $env:FAKE_EXIT = "$code"; $LogRoot = $TestTemp; "$(@(. ([scriptblock]::Create($run)) 3>&1) -join '|')|$LASTEXITCODE" }
        Mock Get-DellUpdatePath { $bat }
        $dell = ($known | Where-Object Name -eq 'Dell drivers and BIOS').Run
        $hp = ($known | Where-Object Name -eq 'HP drivers and BIOS').Run.Replace('"$env:ProgramFiles\HP\HPIA\HPImageAssistant.exe"', '$bat')
        try {
            & $try $dell 1 | Should -Be '##note: updates installed - restart needed|0'
            & $try $dell 5 | Should -BeLike '*Restart the PC*|##note: not finished: restart first|0'
            & $try $dell 2 | Should -Be '|2'
            & $try $hp 0 | Should -Be '##note: updates installed|0'
            & $try $hp 256 | Should -Be '##note: nothing to install|0'
            & $try $hp 3010 | Should -Be '##note: updates installed - restart needed|0'
            & $try $hp 3011 | Should -BeLike 'Some HP updates can only be installed by hand*|##note: some updates have to be installed by hand|0'
            & $try $hp 4104 | Should -BeLike "##note: done with HP's general list*|0"
            & $try $hp 3020 | Should -Be '|3020'
        } finally { $env:FAKE_EXIT = $null; $global:LASTEXITCODE = 0 }
    }
}

Describe 'Extra steps' {
    BeforeAll {
        # A fake catalog: one tool present, one missing, one ignored, one that already has a step, one detected.
        $fakeCatalog = Join-Path $TestTemp 'FakeTools.ps1'
        Set-Content $fakeCatalog -Value @'
@{ Name = 'Fake present'; Help = 'h'; Requires = 'cmd'; Run = "cmd /c echo hi`nSet-StepNote 'ok'"; Note = 'Mind this' }
@{ Name = 'Fake missing'; Help = 'h'; Requires = 'no-such-tool-xyz'; Run = 'x' }
@{ Name = 'Fake ignored'; Help = 'h'; Requires = 'cmd'; Run = 'x' }
@{ Name = 'winget apps'; Help = 'h'; Requires = 'cmd'; Run = 'x' }
@{ Name = 'Fake detected'; Help = 'h'; Detect = { $true }; Run = 'x' }
@{ Name = 'Fake undetected'; Help = 'h'; Detect = { throw 'no' }; Run = 'x' }
'@
        $realCatalog = $KnownToolsPath
        $KnownToolsPath = $fakeCatalog
        $Run.Settings.IgnoredSuggestions = @('ignored')
        $sugg = @(Find-StepSuggestions $AllSteps)
    }
    AfterEach { $Run.Settings.ExtraSteps = @() }
    AfterAll { $KnownToolsPath = $realCatalog; $Run.Settings.IgnoredSuggestions = @() }

    It 'only present, not-ignored, step-less tools are suggested' {
        @($sugg | ForEach-Object Name) | Should -Be @('Fake present', 'Fake detected')
    }
    It 'only suggestions not seen before count as new' {
        @(Select-NewSuggestions $sugg) | Should -HaveCount 2
        @(Select-NewSuggestions $sugg) | Should -HaveCount 0
        @(Select-NewSuggestions @()) | Should -HaveCount 0
    }
    It 'none runs until it is switched on' {
        @(Get-AllSteps $RepoRoot | Where-Object { $_.Extra }) | Should -BeNullOrEmpty
    }
    It 'one that is switched on runs after the updates and before the checks' {
        $Run.Settings.ExtraSteps = @('Fake present', 'winget apps', 'not known')
        $all = @(Get-AllSteps $RepoRoot)
        @($all | Where-Object { $_.Extra } | ForEach-Object { $_.Name }) | Should -Be @('Fake present')
        $at = [array]::IndexOf(@($all | ForEach-Object { $_.Name }), 'Fake present')
        [int]$all[$at - 1].File.Substring(0, 3) | Should -BeLessThan 800
        [int]$all[$at + 1].File.Substring(0, 3) | Should -BeGreaterOrEqual 800
        @($all | Where-Object { -not $_.Extra } | ForEach-Object { $_.Name }) | Should -Be @($AllSteps | ForEach-Object { $_.Name })
        Invoke-Step $all[$at] 6>&1 | Out-Null
        $Run.Results['Fake present'] | Should -Be 'OK'
        $Run.Notes['Fake present'] | Should -Be 'ok'
    }
    It 'one whose tool is gone is left out, and says why' {
        $Run.Settings.ExtraSteps = @('Fake missing', 'Fake undetected')
        @(Get-ExtraSteps | ForEach-Object { Get-StepSkipReason $_ }) | Should -Be @('no-such-tool-xyz is not installed', 'not found on this PC')
    }
    It 'finds the tools on this PC for the window' {
        @(Find-KnownTools $fakeCatalog $null) | Should -Be @('Fake present', 'Fake ignored', 'winget apps', 'Fake detected')
    }
}

Describe 'Steps of your own' {
    BeforeAll {
        $root = Join-Path $TestTemp 'own'
        New-Item -ItemType Directory -Force "$root\steps" | Out-Null
        Set-Content "$root\steps\100-one.ps1" "@{ Name = 'One'; Run = { } }`n@{ Name = 'One b'; Run = { } }"
        Set-Content "$root\steps\900-last.ps1" "@{ Name = 'Last'; Run = { } }"
    }
    It 'needs no folder' { @(Get-AllSteps $root | ForEach-Object { $_.Name }) | Should -Be @('One', 'One b', 'Last') }
    It 'makes the folder with how to write one, and keeps what is in it' {
        $folder = New-OwnStepsFolder $root
        $how = Join-Path $folder 'How to add a step.txt'
        $text = Get-Content $how -Raw
        $text | Should -BeLike '*Requires = *'
        # The example in it is a step that loads.
        $example = [regex]::Match($text, '(?ms)^    @\{.*?^    \}').Value
        (& ([scriptblock]::Create($example))).Name | Should -Be 'Rust'
        Set-Content $how 'mine'
        [void](New-OwnStepsFolder $root)
        Get-Content $how | Should -Be 'mine'
    }
    It 'puts each where its number says, and one without a number with the updates' {
        Set-Content "$root\my-steps\050-early.ps1" "@{ Name = 'Early'; Run = { } }"
        Set-Content "$root\my-steps\zzz.ps1" "@{ Name = 'Mine'; Run = { } }"
        Set-Content "$root\my-steps\950-end.ps1" "@{ Name = 'End'; Run = { } }"
        $all = @(Get-AllSteps $root)
        @($all | ForEach-Object { $_.Name }) | Should -Be @('Early', 'One', 'One b', 'Mine', 'Last', 'End')
        Get-StepHelp 'Mine' $all[3].File $all[3].Own | Should -Be 'A step of your own (my-steps\zzz.ps1)'
        Get-StepNames $root | Should -Be @('Early', 'One', 'One b', 'Mine', 'Last', 'End')
    }
    It 'passes over one that has a mistake or a name that is taken, and says so' {
        Set-Content "$root\my-steps\960-bad.ps1" '@{ Name = '
        Set-Content "$root\my-steps\970-twice.ps1" "@{ Name = 'One'; Run = { } }"
        $said = @(Get-AllSteps $root 6>&1 | Where-Object { $_ -is [Management.Automation.InformationRecord] } | ForEach-Object { "$_" })
        $said -match '^my-steps\\960-bad\.ps1 couldn''t be loaded' | Should -Not -BeNullOrEmpty
        $said -match "^my-steps\\970-twice\.ps1: there is a step named 'One' already" | Should -Not -BeNullOrEmpty
    }
    It 'in an installed copy, only what administrators alone can change' {
        # This folder belongs to whoever runs the tests.
        Test-AdminOnly $TestTemp | Should -BeFalse
        Test-AdminOnly "$env:SystemRoot\System32\drivers\etc\hosts" | Should -BeTrue
        Test-AdminOnly "$TestTemp\not there" | Should -BeFalse
        Set-Content "$root\installed.txt" 'x'
        try {
            @(Get-AllSteps $root 6>$null | ForEach-Object { $_.Name }) | Should -Be @('One', 'One b', 'Last')
            $Run.StepProblems | Should -BeLike 'The steps in my-steps were left out*'
            Mock Test-AdminOnly { $Path -notlike '*zzz.ps1' }
            @(Get-AllSteps $root 6>$null | ForEach-Object { $_.Name }) | Should -Be @('Early', 'One', 'One b', 'Last', 'End')
            @($Run.StepProblems) -match '^my-steps\\zzz\.ps1 was left out' | Should -Not -BeNullOrEmpty
        } finally { Remove-Item "$root\installed.txt"; $Run.StepProblems = @() }
    }
    It 'survives an update of the program' {
        $iss = Get-Content "$RepoRoot\installer\setup.iss" -Raw
        $iss | Should -Match "Folders = 'lib,steps';"
        $iss | Should -Not -Match 'my-steps'
    }
}

Describe 'Programs to update yourself' {
    BeforeAll {
        function New-Program([string]$Name, [hashtable]$More = @{}) {
            $p = @{ Id = $Name; Name = $Name; Version = '1'; Publisher = 'Someone'; Folder = ''; Uninstall = ''; Site = ''; Part = $false }
            foreach ($k in $More.Keys) { $p[$k] = $More[$k] }
            [pscustomobject]$p
        }
    }
    It 'takes what winget has no package for, by its registry key' {
        $dots = [char]0x2026
        $rows = @([pscustomobject]@{ Id = 'ARP\Machine\X64\{ABC}' }, [pscustomobject]@{ Id = "ARP\User\X86\A long na$dots" }, [pscustomobject]@{ Id = 'Mozilla.Firefox' }, [pscustomobject]@{ Id = 'MSIX\Some.App' })
        Get-UnmatchedIds $rows | Should -Be @('{ABC}', "A long na$dots")
        $programs = @((New-Program 'Corel' @{ Id = '{abc}' }), (New-Program 'A long name that is cut'), (New-Program 'Firefox'))
        @(Select-UnmanagedPrograms $programs (Get-UnmatchedIds $rows) @() | ForEach-Object Name) | Should -Be @('A long name that is cut', 'Corel')
    }
    It 'leaves out games, drivers, parts of other programs, web apps, Microsoft and Chocolatey ones' {
        $programs = @(
            New-Program 'Photo Tool'
            New-Program 'Stray' @{ Uninstall = 'steam://uninstall/1' }
            New-Program 'Realtek Audio Driver'
            New-Program 'AMD Chipset Software'
            New-Program 'Some Runtime 5'
            New-Program 'Update for Tool' @{ Part = $true }
            New-Program 'Visual Thing' @{ Publisher = 'Microsoft Corporation' }
            New-Program 'Paint.NET 5.1'
            New-Program 'Screwdriver Shop'
            New-Program 'YouTube' @{ Publisher = 'Google\Chrome' }
            New-Program 'Update Windows' @{ Publisher = 'nikolasil' }
            New-Program 'BlueStacks Services'
            New-Program 'GBT_RGB_Sync 26.1'
        )
        @(Select-UnmanagedPrograms $programs @($programs | ForEach-Object Id) @('paint.net.install', 'git') | ForEach-Object Name) | Should -Be @('Photo Tool', 'Screwdriver Shop')
    }
    It 'takes only the address of a web page' {
        foreach ($good in 'https://example.com', 'http://www.example.co.uk/a/b?x=1') { Test-WebAddress $good | Should -BeTrue -Because $good }
        foreach ($bad in '', 'example.com', 'file:///c:/x.exe', 'https://a.com" /select', "https://a.com`nx", 'ms-settings:about', '\\server\x', 'https://localhost') { Test-WebAddress $bad | Should -BeFalse -Because $bad }
    }
    It 'says so when winget has no list' {
        Mock Test-Tool { $true }
        Mock Get-WingetInstalled { 'broken' }
        { Get-UnmanagedPrograms $null } | Should -Throw "*couldn't list*"
    }
}

Describe 'Updating the Android developer kit' {
    BeforeEach {
        $kit = Join-Path $TestTemp "a kit $(Get-Random)"
        New-Item -ItemType Directory -Force "$kit\cmdline-tools\latest\bin", "$kit\cmdline-tools\latest\lib" | Out-Null
        Set-Content "$kit\cmdline-tools\latest\lib\a.jar" 'old'
        # As the real one: it says what it was asked, and from where.
        Set-Content "$kit\cmdline-tools\latest\bin\sdkmanager.bat" "@echo off`r`necho from %~dp0`r`necho asked %*`r`nif not exist `"%~dp0..\lib\a.jar`" exit /b 9`r`nexit /b 3"
    }
    It 'runs a copy of the tool on the kit, keeps its exit code, and leaves no copy behind' {
        $said = @(Update-AndroidSdk "$kit\cmdline-tools\latest\bin\sdkmanager.bat")
        $LASTEXITCODE | Should -Be 3
        $from = ($said -like 'from *') -replace '^from '
        $from | Should -Not -BeLike "$kit*"
        Test-Path -LiteralPath "$from" | Should -BeFalse
        ($said -like 'asked *') -replace '"' | Should -Be "asked --sdk_root=$kit --update"
        Get-Content "$kit\cmdline-tools\latest\lib\a.jar" | Should -Be 'old'
    }
    It 'notes the parts that are newer afterwards, whatever the tool says' {
        $image = 'system-images\android-35\google_apis\x86_64'
        New-Item -ItemType Directory "$kit\emulator", "$kit\$image" | Out-Null
        Set-Content "$kit\emulator\source.properties" 'Pkg.Revision=35.2.10', 'Pkg.Path=emulator'; Set-Content "$kit\$image\source.properties" 'Pkg.Revision = 8'
        $bat = "$kit\cmdline-tools\latest\bin\sdkmanager.bat"
        Set-Content $bat "@echo off`r`n>`"$kit\$image\source.properties`" echo Pkg.Revision=9`r`nexit /b 0"
        Update-AndroidSdk $bat | Should -Be '##note: 1 updated: system-images;android-35;google_apis;x86_64 9'
        Update-AndroidSdk $bat | Should -Be '##note: nothing to update'
        Set-Content $bat '@exit /b 1'
        Update-AndroidSdk $bat | Should -BeNullOrEmpty
        $LASTEXITCODE | Should -Be 1
    }
    It 'does not take the notice that the tool gets a successor for a warning, but does its other warnings' {
        Test-IgnoredWarning 'WARNING: The SDK Manager CLI tool (sdkmanager) is deprecated. Android CLI will be used instead.' | Should -BeTrue
        Test-IgnoredWarning 'Warning: An error occurred during installation: x.jar' | Should -BeFalse
    }
    It 'runs one that is not in a kit as it is' {
        New-Item -ItemType Directory "$kit\other\bin" | Out-Null
        Copy-Item "$kit\cmdline-tools\latest\bin\sdkmanager.bat" "$kit\other\bin"
        $said = @(Update-AndroidSdk "$kit\other\bin\sdkmanager.bat")
        $said[0] | Should -BeLike "from $kit\other\bin*"
        $said[1] | Should -Be 'asked --update'
    }
}
