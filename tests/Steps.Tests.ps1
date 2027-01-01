# The steps themselves, run against fake program output, so nothing is updated.
# Invoke-StepBody (TestSetup.ps1) runs a step's Run or Check block.
#
# Programs (winget, npm, pip, ...) are replaced by stand-in functions for the whole file: each call
# is recorded in $global:FakeCalls ("npm install -g npm@11.0.0"; cleared by each Invoke-StepBody), and answered by the fake set with
# Set-Fake, if any. This works the same whether or not a program is installed, and for programs
# Pester can't mock (npm is npm.ps1 on most PCs). Cmdlets are mocked with Pester's Mock as usual.

# Mock bodies and stand-ins run in other scopes, so the state they share with the tests is global
# (and removed again afterwards); stand-ins declare the real commands' parameters without using them.
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Shared with mocks')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '', Justification = 'Stand-ins')]
param()

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')

    $global:FakeCalls = [System.Collections.Generic.List[string]]::new()
    $global:Fakes = @{}
    $script:standIns = @('winget', 'choco', 'npm', 'node', 'dotnet', 'docker', 'flutter', 'gh', 'wsl', 'code', 'fakepython')
    foreach ($t in $script:standIns) {
        Set-Item "function:global:$t" -Value ([scriptblock]::Create(
            # Arrays are flattened into separate arguments, as PowerShell does for real programs.
            "`$a = @(`$args | ForEach-Object { `$_ }); `$global:FakeCalls.Add(('$t ' + (`$a -join ' ')).Trim()); if (`$global:Fakes['$t']) { & `$global:Fakes['$t'] @a }"))
    }
    # The runner's gate, for steps that begin before the restore point is ready.
    Set-Item function:global:Wait-StepGate -Value { param([string[]]$Locks) $true }
    $script:standIns += 'Wait-StepGate'

    function Set-Fake([string]$Program, [scriptblock]$Body) { $global:Fakes[$Program] = $Body }
    # Recorded calls of a program, e.g. Get-FakeCalls npm -> 'npm update -g', 'npm -v', ...
    function Get-FakeCalls([string]$Program) { @($global:FakeCalls | Where-Object { $_ -eq $Program -or $_ -like "$Program *" }) }

    function New-TestSettings([hashtable]$Change = @{}) {
        $s = Get-DefaultSettings; foreach ($k in $Change.Keys) { $s[$k] = $Change[$k] }; $s
    }
}
AfterAll {
    foreach ($t in $script:standIns) { Remove-Item "function:global:$t" -ErrorAction SilentlyContinue }
    Remove-Variable FakeCalls, Fakes, driverVersion -Scope Global -ErrorAction SilentlyContinue
    Remove-TestFolder
}

Describe 'winget apps' {
    BeforeAll {
        $step = Get-TestStep 'winget apps'
        Mock Start-Sleep { }
        $logs = Join-Path $TestTemp 'winget-logs'
        # winget's list of updates: Foo.Bar 1 -> 2, Baz.Qux 2 -> 3, and a Store app (left to the Store step).
        $global:WingetList = @(
            'Name  Id       Version  Available  Source'
            '------------------------------------------'
            'Foo   Foo.Bar  1        2          winget'
            'Baz   Baz.Qux  2        3          winget'
            'Viber XPFM5P5  29.3     29.7       msstore'
            '3 upgrades available.'
        )
        function Get-Settings([hashtable]$Change = @{}) { $c = @{ CheckInstallerSigners = $false }; foreach ($k in $Change.Keys) { $c[$k] = $Change[$k] }; New-TestSettings $c }
    }
    AfterAll { Remove-Variable WingetList -Scope Global -ErrorAction SilentlyContinue }
    BeforeEach { Remove-Item -LiteralPath (Join-Path $logs 'state') -Recurse -Force -ErrorAction SilentlyContinue }

    It 'updates each app on its own, and leaves Store apps to the Store step' {
        Set-Fake winget {
            if ($args -contains '--id') { 'Successfully installed'; $global:LASTEXITCODE = 0 } else { $global:WingetList; $global:LASTEXITCODE = 0 }
        }
        $r = Invoke-StepBody $step @{ Settings = (Get-Settings); LogRoot = $logs }
        $r.Note | Should -Be '2 updated'
        $r.ExitCode | Should -Be 0
        @(Get-FakeCalls winget | Where-Object { $_ -like 'winget upgrade --id *' }) | Should -HaveCount 2
        Get-FakeCalls winget | Where-Object { $_ -like '*XPFM5P5*' } | Should -BeNullOrEmpty
        $r.Output | Should -Contain '  Foo 1 -> 2: updated'
    }
    It 'updates only the apps that were picked, and keeps what it knows about the others' {
        Set-Fake winget { if ($args -contains '--id') { 'Successfully installed'; $global:LASTEXITCODE = 0 } else { $global:WingetList; $global:LASTEXITCODE = 0 } }
        $LogRoot = $logs
        Save-StepState 'winget-failures' @{ 'Foo.Bar' = 2; 'Gone.App' = 4 }
        $r = Invoke-StepBody $step @{ Settings = (Get-Settings); LogRoot = $logs; OnlyApps = [string[]]@('baz.qux', 'No.More') }
        $r.Note | Should -Be '1 updated'
        @(Get-FakeCalls winget | Where-Object { $_ -like 'winget upgrade --id *' }) | Should -HaveCount 1
        $r.Output | Should -Contain '  Baz 2 -> 3: updated'
        $r.Output | Should -Contain 'No.More has no update waiting any more.'
        $left = Get-StepState 'winget-failures'
        $left.'Foo.Bar' | Should -Be 2
        $left.'Gone.App' | Should -BeNullOrEmpty
    }
    It 'updates nothing when nothing was picked' {
        Set-Fake winget { $global:WingetList; $global:LASTEXITCODE = 0 }
        (Invoke-StepBody $step @{ Settings = (Get-Settings); LogRoot = $logs; OnlyApps = [string[]]@() }).Note | Should -Be 'nothing to update'
        Get-FakeCalls winget | Where-Object { $_ -like '*--id*' } | Should -BeNullOrEmpty
    }
    It 'lists them for the page to pick from, without the ones left alone' {
        Mock Test-Tool { $true }
        Mock Invoke-HiddenWinget { @{ Lines = $global:WingetList; Code = 0 } }
        @(Get-AppUpdates @('foo.bar') | ForEach-Object Id) | Should -Be 'Baz.Qux'
        @(Get-AppUpdates $null | ForEach-Object Id) | Should -Be 'Foo.Bar', 'Baz.Qux'
        Mock Invoke-HiddenWinget { @{ Lines = @('Failed when opening source(s)'); Code = -1978335217 } }
        { Get-AppUpdates @() } | Should -Throw "winget couldn't list the updates*look again."
        Mock Test-Tool { $false }
        { Get-AppUpdates @() } | Should -Throw 'winget is missing*'
    }
    It 'takes only what can be an id: <Id>' -ForEach @(
        @{ Id = 'Mozilla.Firefox'; Ok = $true }, @{ Id = 'Notepad++.Notepad++'; Ok = $true }, @{ Id = '7zip.7zip'; Ok = $true }, @{ Id = 'A-B.C_D'; Ok = $true }
        @{ Id = ''; Ok = $false }, @{ Id = '--all'; Ok = $false }, @{ Id = 'a b'; Ok = $false }, @{ Id = 'a,b'; Ok = $false }, @{ Id = 'a"b'; Ok = $false }, @{ Id = "a'b"; Ok = $false }, @{ Id = 'a|b'; Ok = $false }, @{ Id = "a.b`n"; Ok = $false }
    ) { Test-AppId $Id | Should -Be $Ok }
    It 'fails, instead of saying nothing is waiting, when winget itself fails' {
        Set-Fake winget { 'Failed when opening source(s)'; $global:LASTEXITCODE = -1978335217 }
        $r = Invoke-StepBody $step @{ Settings = (Get-Settings); LogRoot = $logs }
        $r.Note | Should -BeLike "winget couldn't list the updates*"
        $r.ExitCode | Should -Not -Be 0
    }
    It 'goes on with the others when one fails, and names it' {
        Set-Fake winget {
            if ($args -contains 'Foo.Bar' -and $args -contains 'upgrade') { 'Installer failed with exit code: 5'; $global:LASTEXITCODE = -1978335226 }
            elseif ($args -contains 'list') { 'Foo   Foo.Bar  1  2  winget'; $global:LASTEXITCODE = 0 }
            elseif ($args -contains '--id') { 'Successfully installed'; $global:LASTEXITCODE = 0 }
            else { $global:WingetList; $global:LASTEXITCODE = 0 }
        }
        $r = Invoke-StepBody $step @{ Settings = (Get-Settings); LogRoot = $logs }
        $r.Note | Should -Be '1 updated, failed: Foo.Bar'
        $r.ExitCode | Should -Not -Be 0
        $r.Output | Should -Contain '  Foo 1 -> 2: failed (installer exit code 5)'
        $r.Output | Should -Contain '  Baz 2 -> 3: updated'
    }
    It 'retries an app whose installer found another installation running (1618)' {
        $global:Tries = 0
        Set-Fake winget {
            if ($args -contains 'Foo.Bar' -and $args -contains 'upgrade') {
                $global:Tries++
                if ($global:Tries -lt 2) { 'Installer failed with exit code: 1618'; $global:LASTEXITCODE = -1978335226 } else { 'Successfully installed'; $global:LASTEXITCODE = 0 }
            } elseif ($args -contains '--id') { 'Successfully installed'; $global:LASTEXITCODE = 0 }
            else { $global:WingetList; $global:LASTEXITCODE = 0 }
        }
        $r = Invoke-StepBody $step @{ Settings = (Get-Settings); LogRoot = $logs }
        $r.Note | Should -Be '2 updated'
        $global:Tries | Should -Be 2
        Remove-Variable Tries -Scope Global
    }
    It "counts an app as updated when its installer fails but it's at the new version" {
        Set-Fake winget {
            if ($args -contains 'upgrade' -and $args -contains 'Foo.Bar') { 'Installer failed with exit code: 1008'; $global:LASTEXITCODE = -1978335188 }
            elseif ($args -contains 'list') { 'Foo   Foo.Bar  2  winget'; $global:LASTEXITCODE = 0 }
            elseif ($args -contains '--id') { 'Successfully installed'; $global:LASTEXITCODE = 0 }
            else { $global:WingetList; $global:LASTEXITCODE = 0 }
        }
        $r = Invoke-StepBody $step @{ Settings = (Get-Settings); LogRoot = $logs }
        $r.ExitCode | Should -Be 0
        $r.Note | Should -Be "2 updated (Foo.Bar: the installer reported an error, but it's at the new version)"
    }
    It 'warns about an app that has failed WingetFailStreak runs in a row' {
        Set-Fake winget {
            if ($args -contains 'upgrade' -and $args -contains 'Foo.Bar') { 'Installer failed with exit code: 5'; $global:LASTEXITCODE = 1 }
            elseif ($args -contains 'list') { $global:LASTEXITCODE = 0 }
            elseif ($args -contains '--id') { 'Successfully installed'; $global:LASTEXITCODE = 0 }
            else { $global:WingetList; $global:LASTEXITCODE = 0 }
        }
        foreach ($run in 1..2) {
            $r = Invoke-StepBody $step @{ Settings = (Get-Settings @{ WingetFailStreak = 3 }); LogRoot = $logs }
            @($r.Output -like 'WARNING:*runs in a row*') | Should -HaveCount 0
        }
        $r = Invoke-StepBody $step @{ Settings = (Get-Settings @{ WingetFailStreak = 3 }); LogRoot = $logs }
        @($r.Output -like 'WARNING:*Foo has failed to update 3 runs in a row*winget apps to leave alone*(Foo.Bar)*') | Should -HaveCount 1
    }
    It "warns, without failing the step, about what nothing here can fix" {
        Set-Fake winget {
            if ($args -contains 'upgrade' -and $args -contains 'Foo.Bar') { 'Installer hash does not match'; $global:LASTEXITCODE = -1978335215 }
            elseif ($args -contains 'upgrade' -and $args -contains 'Baz.Qux') { 'The requested operation is not permitted from an administrator context'; $global:LASTEXITCODE = -1978335107 }
            elseif ($args -contains 'list') { $global:LASTEXITCODE = 0 }
            else { $global:WingetList; $global:LASTEXITCODE = 0 }
        }
        $r = Invoke-StepBody $step @{ Settings = (Get-Settings @{ WingetFailStreak = 2 }); LogRoot = $logs }
        $r.ExitCode | Should -Be 0
        $r.Note | Should -Be '0 updated, not updated (see the warnings): Foo.Bar, Baz.Qux'
        @($r.Output -like "WARNING:*Foo wasn't updated*checksum*") | Should -HaveCount 1
        @($r.Output -like "WARNING:*Baz wasn't updated*installed only for you*from its own menu*") | Should -HaveCount 1
        @($r.Output -like 'WARNING:*runs in a row*') | Should -HaveCount 0
        $r = Invoke-StepBody $step @{ Settings = (Get-Settings @{ WingetFailStreak = 2 }); LogRoot = $logs }
        @($r.Output -like 'WARNING:*2 runs in a row*winget apps to leave alone*(Foo.Bar)*') | Should -HaveCount 1
    }
    It 'skips an update whose installer is signed by someone else than last time' {
        Set-Fake winget { if ($args -contains '--id') { 'Successfully installed'; $global:LASTEXITCODE = 0 } else { $global:WingetList; $global:LASTEXITCODE = 0 } }
        Mock Get-InstallerSigner { @{ Signer = $(if ($Id -eq 'Foo.Bar') { 'Someone Else' } else { 'Baz Inc' }); Status = 'Valid' } }
        New-Item -ItemType Directory -Force -Path (Join-Path $logs 'state') | Out-Null
        '{"Foo.Bar":"Foo Ltd","Baz.Qux":"Baz Inc"}' | Set-Content -LiteralPath (Join-Path $logs 'state\installer-signers.json')
        $r = Invoke-StepBody $step @{ Settings = (Get-Settings @{ CheckInstallerSigners = $true }); LogRoot = $logs }
        $r.Note | Should -Be '1 updated, skipped (signer changed): Foo.Bar'
        @($r.Output -like "WARNING: Foo: its installer is signed by 'Someone Else', last time by 'Foo Ltd'*") | Should -HaveCount 1
        @(Get-FakeCalls winget | Where-Object { $_ -like 'winget upgrade --id Foo.Bar*' }) | Should -HaveCount 0
        (Get-Content -LiteralPath (Join-Path $logs 'state\installer-signers.json') -Raw | ConvertFrom-Json).'Foo.Bar' | Should -Be 'Foo Ltd'
        # The same day again: still not. A day later the new signer is accepted.
        (Invoke-StepBody $step @{ Settings = (Get-Settings @{ CheckInstallerSigners = $true }); LogRoot = $logs }).Note | Should -Be '1 updated, skipped (signer changed): Foo.Bar'
        '{"Foo.Bar":{"Signer":"Someone Else","Since":"2026-01-01"}}' | Set-Content -LiteralPath (Join-Path $logs 'state\installer-signers-changed.json')
        (Invoke-StepBody $step @{ Settings = (Get-Settings @{ CheckInstallerSigners = $true }); LogRoot = $logs }).Note | Should -Be '2 updated'
        (Get-Content -LiteralPath (Join-Path $logs 'state\installer-signers.json') -Raw | ConvertFrom-Json).'Foo.Bar' | Should -Be 'Someone Else'
    }
    It 'has nothing to do when nothing is waiting' {
        Set-Fake winget { 'No installed package found matching input criteria.'; $global:LASTEXITCODE = 0 }
        $r = Invoke-StepBody $step @{ Settings = (Get-Settings); LogRoot = $logs }
        $r.Note | Should -Be 'nothing to update'
        $r.ExitCode | Should -Be 0
    }
    It 'leaves WingetExclude packages alone, without touching their pins' {
        Set-Fake winget { if ($args -contains '--id') { 'Successfully installed'; $global:LASTEXITCODE = 0 } else { $global:WingetList; $global:LASTEXITCODE = 0 } }
        $r = Invoke-StepBody $step @{ Settings = (Get-Settings @{ WingetExclude = @('Foo.Bar') }); LogRoot = $logs }
        $r.Note | Should -Be '1 updated'
        @($r.Output -like 'Leaving Foo at *') | Should -HaveCount 1
        @(Get-FakeCalls winget | Where-Object { $_ -like '*pin*' -or $_ -like '*--id Foo.Bar*' }) | Should -BeNullOrEmpty
    }
    It 'starts no new app when most of its time is gone' {
        Set-Fake winget { if ($args -contains '--id') { [Threading.Thread]::Sleep(700); 'Successfully installed'; $global:LASTEXITCODE = 0 } else { $global:WingetList; $global:LASTEXITCODE = 0 } }
        $r = Invoke-StepBody $step @{ Settings = (Get-Settings @{ StepTimeouts = @{ 'winget apps' = 0.01 } }); LogRoot = $logs }
        $r.Note | Should -Be '1 updated, 1 left for the next run'
        $r.ExitCode | Should -Be 0
    }
    It 'checks how many upgrades are available' {
        Set-Fake winget { $global:WingetList; $global:LASTEXITCODE = 0 }
        (Invoke-StepBody $step @{ Settings = (New-TestSettings) } -Check).Note | Should -Be '2 available'
        Set-Fake winget { 'Failed when opening source(s)'; $global:LASTEXITCODE = -1978335217 }
        (Invoke-StepBody $step @{ Settings = (New-TestSettings) } -Check).Note | Should -Be "couldn't check"
    }
}

Describe 'Installer signers' {
    It 'reads the name from a certificate subject' {
        ConvertTo-SignerName 'CN=Google LLC, O=Google LLC, L=Mountain View, S=California, C=US' | Should -Be 'Google LLC'
        ConvertTo-SignerName 'CN="Foo, Inc.", O=Foo' | Should -Be 'Foo'
    }
    It 'worries about a new signer or a broken signature, not the first time or an unknown one' {
        Test-SignerChange 'Foo Ltd' @{ Signer = 'Foo Ltd'; Status = 'Valid' } | Should -BeNullOrEmpty
        Test-SignerChange $null @{ Signer = 'Foo Ltd'; Status = 'Valid' } | Should -BeNullOrEmpty
        Test-SignerChange 'Foo Ltd' @{ Signer = $null; Status = 'unknown' } | Should -BeNullOrEmpty
        Test-SignerChange 'Foo Ltd' @{ Signer = 'Bar'; Status = 'Valid' } | Should -Be "its installer is signed by 'Bar', last time by 'Foo Ltd'"
        Test-SignerChange 'Foo Ltd' @{ Signer = 'Foo Ltd'; Status = 'HashMismatch' } | Should -BeLike "*isn't validly signed any more (HashMismatch*"
    }
    It 'counts the runs in a row each package failed' {
        (Update-FailStreaks @{ 'A.A' = 2; 'Gone' = 4 } @('A.A') @() @('A.A')).Keys | Should -Be 'A.A'   # nothing waited for the other one
        $h = Update-FailStreaks ([pscustomobject]@{ 'A.A' = 2; 'B.B' = 1 }) @('A.A', 'C.C') @('B.B')
        $h['A.A'] | Should -Be 3
        $h['C.C'] | Should -Be 1
        $h.ContainsKey('B.B') | Should -BeFalse
    }
}

Describe 'Chocolatey packages' {
    BeforeAll { $step = Get-TestStep 'Chocolatey packages' }
    It 'notes how many it upgraded' {
        Set-Fake choco { 'Chocolatey upgraded 3/40 packages.'; $global:LASTEXITCODE = 0 }
        (Invoke-StepBody $step).Note | Should -Be '3 of 40 upgraded'
    }
    It "doesn't fail when Chocolatey says a restart is needed" {
        foreach ($global:chocoCode in 3010, 1641) {
            Set-Fake choco { 'Chocolatey upgraded 3/40 packages.'; $global:LASTEXITCODE = $global:chocoCode }
            $r = Invoke-StepBody $step
            $r.ExitCode | Should -Be 0
            $r.Note | Should -Be '3 of 40 upgraded, restart needed'
        }
        Set-Fake choco { $global:LASTEXITCODE = 350 }
        $r = Invoke-StepBody $step
        $r.ExitCode | Should -Be 0
        $r.Note | Should -Be 'nothing upgraded: restart first'
        @($r.Output -like 'WARNING: A restart is waiting, so Chocolatey upgraded nothing*') | Should -HaveCount 1
        Set-Fake choco { $global:LASTEXITCODE = 1 }
        (Invoke-StepBody $step).ExitCode | Should -Be 1
        Remove-Variable chocoCode -Scope Global -ErrorAction SilentlyContinue
    }
    It 'leaves out the packages in KeepPackages' {
        Set-Fake choco { $global:LASTEXITCODE = 0 }
        [void](Invoke-StepBody $step @{ Settings = (New-TestSettings @{ KeepPackages = @('git', 'nodejs') }) })
        Get-FakeCalls choco | Should -Be @('choco upgrade all -y --no-progress --except="git,nodejs"')
    }
    It 'checks what is outdated, marking pinned packages' {
        Set-Fake choco { 'git|2.43.0|2.44.0|false'; 'nodejs|20.0.0|22.0.0|true'; $global:LASTEXITCODE = 0 }
        $r = Invoke-StepBody $step -Check
        $r.Note | Should -Be '1 available, 1 kept as they are'
        $r.Output | Should -Contain '  nodejs 20.0.0 -> 22.0.0 (pinned)'
    }
}

Describe 'npm global packages' {
    BeforeAll {
        $step = Get-TestStep 'npm global packages'
        Set-Fake npm {
            $global:LASTEXITCODE = 0
            switch ($args -join ' ') {
                'update -g'                    { 'changed 2 packages in 3s' }
                '-v'                           { '10.0.0' }
                'view npm@latest version'      { '11.0.0' }
                'view npm@latest engines.node' { '^22.12.0 || >=24' }
                'outdated -g --json'           { '{"typescript":{"current":"5.3.0","latest":"5.4.0"}}'; $global:LASTEXITCODE = 1 }
            }
        }
    }
    It 'checks outdated packages and npm itself' {
        (Invoke-StepBody $step -Check).Note | Should -Be '1 available, npm 10.0.0 -> 11.0.0'
    }
    It 'keeps npm when the newest one needs a newer Node.js' {
        Set-Fake node { 'v20.1.0' }
        $r = Invoke-StepBody $step @{ Results = @{ 'Node.js' = 'OK' } }
        $r.Note | Should -Be '1 updated, npm 11.0.0 needs a newer Node.js'
        Get-FakeCalls npm | Should -Contain 'npm update -g typescript'
        Get-FakeCalls npm | Where-Object { $_ -like 'npm install*' } | Should -BeNullOrEmpty
    }
    It 'updates npm when the installed Node.js is new enough' {
        Set-Fake node { 'v24.1.0' }
        [void](Invoke-StepBody $step @{ Results = @{ 'Node.js' = 'OK' } })
        Get-FakeCalls npm | Should -Contain 'npm install -g npm@11.0.0'
    }
    It 'leaves the packages in KeepPackages, and npm itself, as they are' {
        Set-Fake node { 'v24.1.0' }
        $r = Invoke-StepBody $step @{ Results = @{ 'Node.js' = 'OK' }; Settings = (New-TestSettings @{ KeepPackages = @('typescript', 'npm') }) }
        $r.Note | Should -Be 'nothing to update'
        $r.Output | Should -Contain 'Keeping typescript 5.3.0 (KeepPackages).'
        Get-FakeCalls npm | Where-Object { $_ -like 'npm update*' -or $_ -like 'npm install*' } | Should -BeNullOrEmpty
    }
    It 'leaves npm alone when the Node.js step failed' {
        Set-Fake node { 'v24.1.0' }
        $r = Invoke-StepBody $step @{ Results = @{ 'Node.js' = 'FAILED (boom)' } }
        $r.Note | Should -Be '1 updated'
        Get-FakeCalls npm | Where-Object { $_ -like 'npm view*' } | Should -BeNullOrEmpty
    }
    It "doesn't reinstall everything when nothing is outdated (an outdated npm itself doesn't count)" {
        Set-Fake node { 'v24.1.0' }
        Set-Fake npm {
            $global:LASTEXITCODE = 0
            switch ($args -join ' ') {
                'outdated -g --json'      { '{"npm":{"current":"10.0.0","latest":"10.1.0"}}'; $global:LASTEXITCODE = 1 }
                '-v'                      { '10.1.0' }
                'view npm@latest version' { '10.1.0' }
            }
        }
        $r = Invoke-StepBody $step @{ Results = @{ 'Node.js' = 'OK' } }
        $r.Note | Should -Be 'nothing to update'
        Get-FakeCalls npm | Should -Not -Contain 'npm update -g'
    }
    It 'updates anyway when the outdated list fails' {
        Set-Fake node { 'v24.1.0' }
        Set-Fake npm {
            $global:LASTEXITCODE = 0
            switch ($args -join ' ') {
                'outdated -g --json'      { '{"error":{"code":"ENOTFOUND"}}'; $global:LASTEXITCODE = 1 }
                '-v'                      { '10.1.0' }
                'view npm@latest version' { '10.1.0' }
            }
        }
        $r = Invoke-StepBody $step @{ Results = @{ 'Node.js' = 'OK' } }
        $r.Note | Should -Be 'packages updated'
        Get-FakeCalls npm | Should -Contain 'npm update -g'
    }
}

Describe 'WSL' {
    BeforeAll { $step = Get-TestStep 'WSL' }
    It 'notes the new version after an update' {
        $global:wslVersion = '2.6.1.0'
        Set-Fake wsl {
            $global:LASTEXITCODE = 0
            switch ($args -join ' ') {
                '--version' { "WSL version: $global:wslVersion"; 'Kernel version: 6.6.87.2-1' }
                '--update'  { 'Installing: Windows Subsystem for Linux'; $global:wslVersion = '3.0.5.0' }
            }
        }
        (Invoke-StepBody $step).Note | Should -Be '2.6.1.0 -> 3.0.5.0'
    }
    It 'notes the version when already current' {
        Set-Fake wsl {
            $global:LASTEXITCODE = 0
            if ($args[0] -eq '--version') { 'WSL version: 3.0.5.0' } else { 'The most recent version of Windows Subsystem for Linux is already installed.' }
        }
        (Invoke-StepBody $step).Note | Should -Be 'already current (3.0.5.0)'
    }
    It "warns, without failing, when Microsoft's server turns the update down twice" {
        $global:wslTries = 0
        Set-Fake wsl {
            if ($args[0] -eq '--version') { $global:LASTEXITCODE = 0; 'WSL version: 3.0.5.0'; return }
            $global:wslTries++
            'Checking for updates.'; 'Forbidden (403).'; 'Error code: Wsl/UpdatePackage/HTTP_E_STATUS_FORBIDDEN'
            $global:LASTEXITCODE = -1
        }
        $r = Invoke-StepBody $step @{ Settings = (New-TestSettings @{ NetworkRetryDelaySeconds = 0 }) }
        $global:wslTries | Should -Be 2
        @($r.Output -like "WARNING: Microsoft's WSL update server turned the update down twice (Forbidden (403).)*at 3.0.5.0*") | Should -HaveCount 1
        $r.Note | Should -Be 'update server refused - still 3.0.5.0'
    }
    It 'is fine when the second try works' {
        $global:wslTries = 0
        Set-Fake wsl {
            if ($args[0] -eq '--version') { $global:LASTEXITCODE = 0; 'WSL version: 3.0.5.0'; return }
            $global:wslTries++
            if ($global:wslTries -eq 1) { 'Forbidden (403).'; $global:LASTEXITCODE = -1 } else { 'Already installed.'; $global:LASTEXITCODE = 0 }
        }
        $r = Invoke-StepBody $step @{ Settings = (New-TestSettings @{ NetworkRetryDelaySeconds = 0 }) }
        @($r.Output -like 'WARNING:*') | Should -BeNullOrEmpty
        $r.Note | Should -Be 'already current (3.0.5.0)'
    }
    AfterAll { Remove-Variable wslVersion, wslTries -Scope Global -ErrorAction SilentlyContinue }
}

Describe 'VS Code extensions' {
    BeforeAll { $step = Get-TestStep 'VS Code extensions' }
    It 'lists the updated extensions' {
        Set-Fake code {
            $global:LASTEXITCODE = 0
            'Updating extensions: docker.docker, ms-python.python'
            "Extension 'docker.docker' v0.19.2 was successfully updated."
            "Extension 'ms-python.python' v2026.12.0 was successfully updated."
        }
        (Invoke-StepBody $step).Note | Should -Be '2 updated: docker.docker 0.19.2, ms-python.python 2026.12.0'
    }
    It 'puts the extensions in KeepPackages back to the version they had' {
        $global:codeUpdated = $false
        Set-Fake code {
            $global:LASTEXITCODE = 0
            switch ($args[0]) {
                '--list-extensions' { if ($global:codeUpdated) { 'docker.docker@0.19.2'; 'ms-python.python@2026.12.0' } else { 'docker.docker@0.19.0'; 'ms-python.python@2026.10.0' } }
                '--update-extensions' {
                    $global:codeUpdated = $true
                    "Extension 'docker.docker' v0.19.2 was successfully updated."; "Extension 'ms-python.python' v2026.12.0 was successfully updated."
                }
            }
        }
        $r = Invoke-StepBody $step @{ Settings = (New-TestSettings @{ KeepPackages = @('ms-python.python') }) }
        Get-FakeCalls code | Should -Contain 'code --install-extension ms-python.python@2026.10.0 --force'
        $r.Note | Should -Be '1 updated: docker.docker 0.19.2'
        Remove-Variable codeUpdated -Scope Global
    }
    It 'puts kept extensions back even when the update failed, and still fails' {
        $global:codeUpdated = $false
        Set-Fake code {
            $global:LASTEXITCODE = 0
            switch ($args[0]) {
                '--list-extensions' { if ($global:codeUpdated) { 'ms-python.python@2026.12.0' } else { 'ms-python.python@2026.10.0' } }
                '--update-extensions' { $global:codeUpdated = $true; "Extension 'ms-python.python' v2026.12.0 was successfully updated."; $global:LASTEXITCODE = 1 }
            }
        }
        $r = Invoke-StepBody $step @{ Settings = (New-TestSettings @{ KeepPackages = @('ms-python.python') }) }
        Get-FakeCalls code | Should -Contain 'code --install-extension ms-python.python@2026.10.0 --force'
        $r.ExitCode | Should -Be 1
        Remove-Variable codeUpdated -Scope Global
    }
    It 'says when nothing needed updating' {
        Set-Fake code { $global:LASTEXITCODE = 0; 'No extension to update' }
        (Invoke-StepBody $step).Note | Should -Be 'all up to date'
    }
}

Describe 'Browsers' {
    BeforeAll { $step = Get-TestStep 'Browsers' }
    It 'warns about a browser a whole version behind, and notes a newer patch' {
        Mock Get-BrowserUpdater { $null }
        Mock Get-InstalledBrowsers { @{ Name = 'Chrome'; Version = '158.0.8127.91' }, @{ Name = 'Edge'; Version = '157.0.4300.10' }, @{ Name = 'Firefox'; Version = '161.0.1' } }
        Mock Get-LatestBrowserVersion { @{ Chrome = '158.0.8127.108'; Edge = '158.0.4370.61'; Firefox = '161.0.1' }[$Name] }
        $r = Invoke-StepBody $step
        $r.Note | Should -Be 'Chrome 158.0.8127.108 available, Edge 157.0.4300.10 behind 158.0.4370.61, Firefox up to date'
        @($r.Output -like 'WARNING:*') | Should -HaveCount 1
        $r.Output -like 'WARNING: Edge*' | Should -Not -BeNullOrEmpty
    }
    It "starts a browser's own updater when it's behind: in use now, or after a restart" {
        Mock Get-InstalledBrowsers { @{ Name = 'Chrome'; Version = '158.0.8127.91'; Path = 'c' }, @{ Name = 'Edge'; Version = '157.0.4300.10'; Path = 'e' } }
        Mock Get-LatestBrowserVersion { @{ Chrome = '158.0.8127.108'; Edge = '158.0.4370.61' }[$Name] }
        Mock Get-BrowserUpdater { @{ Path = "$Name-updater.exe"; Arguments = @() } }
        Mock Update-Browser { if ($Browser.Name -eq 'Chrome') { @{ State = 'updated'; Version = '158.0.8127.108' } } else { @{ State = 'staged'; Version = '158.0.4370.61' } } }
        $r = Invoke-StepBody $step @{ Settings = (New-TestSettings) }
        $r.Note | Should -Be 'Chrome updated to 158.0.8127.108, Edge 158.0.4370.61 ready - restart it'
        @($r.Output -like 'WARNING:*') | Should -BeNullOrEmpty
        # Still behind afterwards, or with UpdateBrowsers off: as before.
        Mock Update-Browser { @{ State = 'waiting' } }
        (Invoke-StepBody $step @{ Settings = (New-TestSettings) }).Note | Should -Be 'Chrome 158.0.8127.108 available, Edge 157.0.4300.10 behind 158.0.4370.61'
        $r = Invoke-StepBody $step @{ Settings = (New-TestSettings @{ UpdateBrowsers = $false }) }
        Should -Invoke Update-Browser -Times 4 -Exactly   # 2 + 2 above; none with it off
    }
    It "finds Chrome's and Edge's updaters, and a new version waiting for a restart" {
        $root = Join-Path $TestTemp 'browser-root'
        foreach ($f in 'Google\GoogleUpdater\140.0.1.0\updater.exe', 'Google\GoogleUpdater\141.0.2.0\updater.exe', 'Microsoft\EdgeUpdate\MicrosoftEdgeUpdate.exe',
                       'Google\Chrome\Application\chrome.exe', 'Google\Chrome\Application\158.0.8127.91\x.dll', 'Google\Chrome\Application\158.0.8127.108\x.dll') {
            New-Item -ItemType File -Force -Path (Join-Path $root $f) | Out-Null
        }
        $chrome = Get-BrowserUpdater 'Chrome' @($root)
        $chrome.Path | Should -Be (Join-Path $root 'Google\GoogleUpdater\141.0.2.0\updater.exe')
        $chrome.Arguments | Should -Be @('--wake', '--system')
        (Get-BrowserUpdater 'Edge' @($root)).Arguments | Should -Be @('/ua', '/installsource', 'scheduler')
        Get-BrowserUpdater 'Firefox' @($root) | Should -BeNullOrEmpty
        Get-StagedBrowserVersion (Join-Path $root 'Google\Chrome\Application\chrome.exe') | Should -Be ([version]'158.0.8127.108')
        Get-StagedBrowserVersion '' | Should -BeNullOrEmpty
    }
    It "says so when the new version is already there, waiting for a restart, without starting the updater" {
        Mock Get-InstalledBrowsers { @{ Name = 'Chrome'; Version = '158.0.8127.91'; Path = 'C:\x\chrome.exe' } }
        Mock Get-LatestBrowserVersion { '158.0.8127.108' }
        Mock Get-StagedBrowserVersion { [version]'158.0.8127.108' }
        Mock Update-Browser { }
        (Invoke-StepBody $step @{ Settings = (New-TestSettings) }).Note | Should -Be 'Chrome 158.0.8127.108 ready - restart it'
        Should -Invoke Update-Browser -Times 0 -Exactly
    }
    It "says so when it can't look up a version" {
        Mock Get-InstalledBrowsers { @{ Name = 'Chrome'; Version = '158.0.8127.91' } }
        Mock Get-LatestBrowserVersion { $null }
        (Invoke-StepBody $step).Note | Should -Be 'Chrome 158.0.8127.91 (couldn''t check)'
    }
    It 'is fine without any of the browsers' {
        Mock Get-InstalledBrowsers { }
        (Invoke-StepBody $step).Note | Should -Be 'none of Chrome, Edge or Firefox installed'
    }

    Context 'looking up the current version' {
        It "Chrome: the release most users get, not the newest one being tried out" {
            Mock Invoke-RestMethod { @{ releases = @(
                @{ version = '159.0.8154.58'; fraction = 0.005 }, @{ version = '158.0.8127.108'; fraction = 1 }, @{ version = '157.0.8103.81'; fraction = 0 }) } }
            Get-LatestBrowserVersion 'Chrome' | Should -Be '158.0.8127.108'
        }
        It 'Edge: the newest stable Windows x64 release' {
            Mock Invoke-RestMethod { @(
                @{ Product = 'Beta'; Releases = @(@{ Platform = 'Windows'; Architecture = 'x64'; ProductVersion = '159.0.1.1' }) }
                @{ Product = 'Stable'; Releases = @(
                    @{ Platform = 'MacOS'; Architecture = 'universal'; ProductVersion = '158.0.9999.1' }
                    @{ Platform = 'Windows'; Architecture = 'x64'; ProductVersion = '158.0.4370.61' }
                    @{ Platform = 'Windows'; Architecture = 'x64'; ProductVersion = '158.0.4370.9' }) }) }
            Get-LatestBrowserVersion 'Edge' | Should -Be '158.0.4370.61'
        }
        It 'Firefox: the latest release, or the latest ESR for an ESR install' {
            Mock Invoke-RestMethod { @{ LATEST_FIREFOX_VERSION = '161.0.1'; FIREFOX_ESR = '140.5.0esr' } }
            Get-LatestBrowserVersion 'Firefox' '160.0' | Should -Be '161.0.1'
            Get-LatestBrowserVersion 'Firefox' '140.3.1' | Should -Be '140.5.0'
        }
        It 'gives $null when the lookup fails' {
            Mock Invoke-RestMethod { throw 'The remote name could not be resolved' }
            Get-LatestBrowserVersion 'Chrome' | Should -BeNullOrEmpty
        }
    }
}

Describe 'Node.js' {
    It 'checks whether a newer LTS line is out' {
        Mock Get-NodeFolder { Join-Path $env:ProgramFiles 'nodejs' }
        Mock Get-KeptPackages { }
        Set-Fake node { 'v20.5.0' }
        Set-Fake winget { 'Found Node.js LTS [OpenJS.NodeJS.LTS]'; 'Version: 24.11.1' }
        (Invoke-StepBody (Get-TestStep 'Node.js') -Check).Note | Should -Be '20.5.0 -> 24.11.1 (LTS) available'
    }
}

Describe 'pip' {
    BeforeAll {
        # The pip steps differ only in which python.exe they get; take the first (there is one per Python).
        $step = $AllSteps | Where-Object { $_.Name -like 'pip (Python*' } | Select-Object -First 1
        if (-not $step) {
            # No Python on this PC: load the step file as if one were installed.
            function Get-Pythons { [ordered]@{ '3.99' = 'fakepython' } }
            $step = @(& (Join-Path $RepoRoot 'steps\120-pip.ps1'))[0]
        }
        $global:site = Join-Path $TestTemp 'site-packages'
        New-Item -ItemType Directory -Force -Path (Join-Path $global:site '~equests') | Out-Null
        Set-Fake fakepython {
            $global:LASTEXITCODE = 0
            $a = $args -join ' '
            if ($a -like '-c *sysconfig*') { $global:site }
            elseif ($a -eq '-m pip --version') { 'pip 24.0 from somewhere'; '' }   # newer pip adds a blank line
            elseif ($a -like '-m pip list --format=json --exclude-editable*') {
                $v = if ($global:pipDone) { '2.32.0', '14.0' } else { '2.31.0', '13.0' }
                '[{"name":"requests","version":"' + $v[0] + '"},{"name":"rich","version":"' + $v[1] + '"},{"name":"idna","version":"3.0"},{"name":"pip","version":"24.0"}]'
            }
            elseif ($a -like '-m pip install --upgrade -r *') { $global:pipFile = @(Get-Content -LiteralPath $args[-1]); if ($global:pipFails) { $global:LASTEXITCODE = 1 } else { $global:pipDone = $true } }
            elseif ($a -eq '-m pip install --upgrade rich' -and $global:pipFails) { $global:LASTEXITCODE = 1 }
            elseif ($a -eq '-m pip install --upgrade requests') { }
            elseif ($a -like '-m pip list --outdated*') { '[{"name":"requests","version":"2.31.0","latest_version":"2.32.0"},{"name":"rich","version":"13.0","latest_version":"14.0"}]' }
        }
    }
    BeforeEach { $global:pipDone = $false; $global:pipFails = $false; $global:pipFile = $null }
    AfterAll { Remove-Variable site, pipDone, pipFails, pipFile -Scope Global -ErrorAction SilentlyContinue }

    It 'removes broken leftovers and upgrades every outdated package' {
        $r = Invoke-StepBody $step @{ Python = 'fakepython'; Settings = (New-TestSettings) }
        $r.Note | Should -Be 'removed 1 broken leftovers, 2 packages upgraded'
        Test-Path (Join-Path $global:site '~equests') | Should -BeFalse
        # All that's installed goes along, so that pip sees what each needs.
        @($global:pipFile | Sort-Object) | Should -Be @('idna', 'requests', 'rich')
    }
    It 'goes on one at a time when pip refuses them all together, and names what failed' {
        $global:pipFails = $true
        $r = Invoke-StepBody $step @{ Python = 'fakepython'; Settings = (New-TestSettings) }
        $r.Note | Should -BeLike '*failed: rich'
        $r.ExitCode | Should -Be 1
    }
    It 'only upgrades pip itself when UpgradeAllPipPackages is off' {
        [void](Invoke-StepBody $step @{ Python = 'fakepython'; Settings = (New-TestSettings @{ UpgradeAllPipPackages = $false }) })
        Get-FakeCalls fakepython | Should -Contain 'fakepython -m pip install --upgrade pip'
        Get-FakeCalls fakepython | Where-Object { $_ -like '*list --outdated*' } | Should -BeNullOrEmpty
    }
    It 'checks what is outdated' {
        (Invoke-StepBody $step @{ Python = 'fakepython' } -Check).Note | Should -Be '2 available'
    }
    It 'leaves the packages in KeepPackages, and pip itself, as they are' {
        $r = Invoke-StepBody $step @{ Python = 'fakepython'; Settings = (New-TestSettings @{ KeepPackages = @('requests', 'pip') }) }
        @($global:pipFile | Sort-Object) | Should -Be @('idna', 'requests==2.31.0', 'rich')
        Get-FakeCalls fakepython | Should -Not -Contain 'fakepython -m pip install --upgrade pip'
        $r.Output | Should -Contain 'Keeping requests 2.31.0 (KeepPackages).'
    }
}

Describe '.NET tools' {
    It 'notes how many tools it updated' {
        Set-Fake dotnet {
            $global:LASTEXITCODE = 0
            switch ($args -join ' ') {
                '--list-sdks'          { '8.0.100 [C:\Program Files\dotnet\sdk]' }
                'tool list -g'         { 'Package Id   Version   Commands'; '----------'; 'dotnet-ef    8.0.0     dotnet-ef' }
                'tool update --all -g' { "Tool 'dotnet-ef' was successfully updated from version '8.0.0' to version '8.0.1'." }
            }
        }
        (Invoke-StepBody (Get-TestStep '.NET tools')).Note | Should -Be '1 of 1 updated'
    }
    It 'skips without a .NET SDK' {
        Set-Fake dotnet { $global:LASTEXITCODE = 0 }
        (Invoke-StepBody (Get-TestStep '.NET tools')).Note | Should -Be 'skipped (no .NET SDK)'
    }
}

Describe 'Docker cleanup' {
    BeforeAll { $step = Get-TestStep 'Docker cleanup' }
    It 'skips, without failing, when Docker is not running' {
        Set-Fake docker { $global:LASTEXITCODE = 1 }
        $r = Invoke-StepBody $step
        $r.Note | Should -Be 'skipped (Docker not running)'
        $r.ExitCode | Should -Be 0
    }
    It 'removes only dangling images and build cache, and notes how much it reclaimed' {
        $global:dockerCalls = @()
        Set-Fake docker {
            $global:LASTEXITCODE = 0
            $global:dockerCalls += ($args -join ' ')
            if ($args[0] -eq 'context') { 'npipe:////./pipe/dockerDesktopLinuxEngine' }
            if ($args[0] -eq 'image') { 'Total reclaimed space: 1.2GB' } elseif ($args[0] -eq 'builder') { "Total:`t300MB" }
        }
        (Invoke-StepBody $step @{ Settings = (New-TestSettings @{}) }).Note | Should -Be 'reclaimed 1.2GB images, 300MB build cache'
        $global:dockerCalls | Select-Object -Skip 1 | Should -Be @('info', 'image prune -f', 'builder prune -f')
    }
    It 'also removes stopped containers and networks only when DockerPruneAll is on' {
        $global:dockerCalls = @()
        Set-Fake docker {
            $global:LASTEXITCODE = 0
            $global:dockerCalls += ($args -join ' ')
            if ($args[0] -eq 'system') { 'Total reclaimed space: 2GB' }
        }
        (Invoke-StepBody $step @{ Settings = (New-TestSettings @{ DockerPruneAll = $true }) }).Note | Should -Be 'reclaimed 2GB'
        $global:dockerCalls | Select-Object -Skip 1 | Should -Be @('info', 'system prune -f')
    }
    It "leaves another computer's Docker alone" {
        Set-Fake docker { $global:LASTEXITCODE = 0; if ($args[0] -eq 'context') { 'ssh://me@server' } }
        $r = Invoke-StepBody $step @{ Settings = (New-TestSettings @{ DockerPruneAll = $true }) }
        $r.Note | Should -Be 'skipped (Docker is set to another computer)'
        @(Get-FakeCalls docker) | Should -HaveCount 1
    }
    It 'fails when a prune fails' {
        Set-Fake docker { $global:LASTEXITCODE = if ($args[0] -eq 'builder') { 1 } else { 0 } }
        (Invoke-StepBody $step @{ Settings = (New-TestSettings @{}) }).ExitCode | Should -Be 1
    }
}

Describe 'GitHub CLI extensions' {
    It 'checks which extensions can be upgraded' {
        Set-Fake gh {
            $global:LASTEXITCODE = 0
            if ($args[1] -eq 'list') { 'gh dash  dlvhdr/gh-dash  v4.0.0' }
            else { '[dash]: would have upgraded from v4.0.0 to v4.1.0' }
        }
        (Invoke-StepBody (Get-TestStep 'GitHub CLI extensions') -Check).Note | Should -Be '1 available'
    }
}

Describe 'Flutter' {
    It 'checks whether a new version is out' {
        Set-Fake flutter { 'A new version of Flutter is available on channel stable!'; $global:LASTEXITCODE = 0 }
        (Invoke-StepBody (Get-TestStep 'Flutter') -Check).Note | Should -Be 'new version available'
    }
    It 'notes the version change' {
        $global:flutterCalls = 0
        Set-Fake flutter {
            $global:LASTEXITCODE = 0
            if ($args -contains '--machine') { $global:flutterCalls++; "{`"frameworkVersion`":`"3.$($global:flutterCalls).0`"}" }
        }
        (Invoke-StepBody (Get-TestStep 'Flutter')).Note | Should -Be '3.1.0 -> 3.2.0'
        Remove-Variable flutterCalls -Scope Global
    }
    Context 'with changes in its own folder' {
        BeforeEach {
            # The first upgrade refuses over the changes; one after they're put back works.
            $global:flutterUpgrades = 0
            Set-Fake flutter {
                $global:LASTEXITCODE = 0
                if ($args -contains '--machine') { '{"frameworkVersion":"3.50.1","flutterRoot":"C:\\flutter\\flutter"}' }
                elseif ($args -contains 'upgrade') {
                    $global:flutterUpgrades++
                    if ($global:flutterUpgrades -eq 1) { 'Your flutter checkout has local changes that would be erased by upgrading.'; $global:LASTEXITCODE = 1 }
                }
            }
        }
        AfterEach { Remove-Variable flutterUpgrades -Scope Global -ErrorAction SilentlyContinue }
        It 'puts back its pubspec.lock and upgrades again' {
            $global:gitCalls = [Collections.Generic.List[string]]::new()
            Mock git { $global:gitCalls.Add((@($args | ForEach-Object { $_ }) -join ' ')); if ($args -contains 'status') { ' M pubspec.lock'; ' M packages/flutter_tools/pubspec.lock' } }
            $r = Invoke-StepBody (Get-TestStep 'Flutter')
            $global:gitCalls | Should -Contain '-C C:\flutter\flutter checkout -- pubspec.lock packages/flutter_tools/pubspec.lock'
            Remove-Variable gitCalls -Scope Global
            $global:flutterUpgrades | Should -Be 2
            $r.Note | Should -Be 'already current (3.50.1)'
            $r.Output | Should -Contain "Putting back Flutter's own pubspec.lock, packages/flutter_tools/pubspec.lock (changed in C:\flutter\flutter), then upgrading again."
        }
        It 'leaves other changes alone, and says what they are' {
            $global:gitCalls = [Collections.Generic.List[string]]::new()
            Mock git { $global:gitCalls.Add((@($args | ForEach-Object { $_ }) -join ' ')); if ($args -contains 'status') { ' M pubspec.lock'; ' M packages/flutter/lib/src/widgets/text.dart' } }
            $r = Invoke-StepBody (Get-TestStep 'Flutter')
            @($global:gitCalls | Where-Object { $_ -like '*checkout*' }) | Should -HaveCount 0
            Remove-Variable gitCalls -Scope Global
            $global:flutterUpgrades | Should -Be 1
            $r.Note | Should -Be 'not upgraded: files changed in C:\flutter\flutter (pubspec.lock, packages/flutter/lib/src/widgets/text.dart)'
            $r.ExitCode | Should -Be 1
        }
    }
}

Describe 'Windows Update' {
    BeforeAll {
        $step = Get-TestStep 'Windows Update'
        $logs = Join-Path $TestTemp 'wu-logs'
        $list = Join-Path $logs 'state\waiting-updates.json'
        function New-Found([string]$Title, [string]$KB, [string]$Kind = 'software', [switch]$Optional, [switch]$Restart) {
            [pscustomobject]@{ Id = $Title; Title = $Title; KBs = @($KB | Where-Object { $_ }); Kind = $Kind; Optional = [bool]$Optional; Bytes = 1MB; Restart = [bool]$Restart; Update = $null }
        }
        function Get-Left { @((Get-Content -LiteralPath $list -Raw | ConvertFrom-Json).Updates | ForEach-Object { $_.Title }) }
        $global:wuFound = @(); $global:wuResults = @{}; $global:wuDid = [Collections.Generic.List[string]]::new()
        Mock Find-WindowsUpdates { @{ Session = 'session'; Updates = $global:wuFound; When = [datetime]::UtcNow; Drivers = 'd'; Partial = $global:wuPartial } }
        Mock Wait-StepGate { $global:wuDid.Add("gate $($Locks -join ',')"); $true }
        Mock Install-FoundUpdate {
            $global:wuDid.Add($Found.Title); $global:wuBusy = $BusyMinutes
            $r = @{ Result = 'Installed'; Code = $null; Restart = $false; Threw = $false }
            $set = $global:wuResults[$Found.Title]
            if ($set) { foreach ($k in $set.Keys) { $r[$k] = $set[$k] } }
            $r
        }
        $vars = @{ Settings = (New-TestSettings); LogRoot = $logs }
    }
    BeforeEach { $global:wuPartial = $false; $global:wuDid.Clear(); $global:wuResults = @{}; $global:wuFound = @((New-Found 'Update A' '5000001'), (New-Found 'Update B' '5000002')) }
    AfterAll { Remove-Variable wuFound, wuResults, wuDid, wuPartial, wuBusy -Scope Global -ErrorAction SilentlyContinue }

    It 'counts only what was installed, and says virus definitions apart' {
        $global:wuFound = @((New-Found 'Security Intelligence Update (KB2267602)' '2267602'), (New-Found 'Update D' '5000004'), (New-Found 'A driver' '' 'driver' -Optional))
        $global:wuResults['Update D'] = @{ Result = 'Aborted' }
        $r = Invoke-StepBody $step $vars
        $r.Note | Should -Be 'virus definitions updated, 1 not installed yet'
        @($r.Output -like 'WARNING: Not installed yet: Update D (Aborted)*') | Should -HaveCount 1
        Get-Left | Should -Be @('Update D', 'A driver')
    }
    It 'reports installed and failed updates' {
        $global:wuResults['Update B'] = @{ Result = 'Failed'; Code = '0x80070070' }
        $r = Invoke-StepBody $step $vars
        $r.Note | Should -Be '1 installed, 1 failed'
        $r.Output | Should -Contain 'WARNING: Failed to install: Update B'
        $r.Output | Should -Contain '  Failed: Not enough free disk space. (error 0x80070070)'
        Test-Path -LiteralPath $list | Should -BeFalse   # a real update changes what else is offered
    }
    It 'looks first, and waits before it installs' {
        [void](Invoke-StepBody $step $vars)
        $global:wuDid | Should -Be @('gate msi,servicing', 'Update A', 'Update B')
    }
    It 'installs nothing when the run is being stopped' {
        Mock Wait-StepGate { $false }
        (Invoke-StepBody $step $vars).Note | Should -Be 'stopped before installing 2 update(s)'
        Should -Invoke Install-FoundUpdate -Times 0 -Exactly
        Test-Path -LiteralPath $list | Should -BeFalse
    }
    It 'leaves optional and preview updates to the user, also when it only checks, and waits for nothing then' {
        $global:wuFound = @((New-Found 'Preview' '5000009' -Optional), (New-Found 'Done already' '5000008' -Restart))
        $r = Invoke-StepBody $step $vars
        $r.Note | Should -Be 'nothing to install'
        $r.Output | Should -Contain 'Installed already, waiting for a restart: Done already'
        $global:wuDid | Should -BeNullOrEmpty
        Get-Left | Should -Be @('Preview')
        (Invoke-StepBody $step $vars -Check).Note | Should -Be 'up to date'
    }
    It 'keeps no list when Windows could only look at part of it' {
        $global:wuPartial = $true; $global:wuFound = @()
        [void](Invoke-StepBody $step $vars)
        Test-Path -LiteralPath $list | Should -BeFalse
    }
    It "doesn't fail when Windows waits for a restart before it installs more" {
        foreach ($t in 'Update A', 'Update B') { $global:wuResults[$t] = @{ Result = 'NotStarted'; Code = '0x80240016' } }
        $r = Invoke-StepBody $step $vars
        $r.Note | Should -Be '0 installed, 2 not installed yet'
        $global:wuBusy | Should -Be 0   # the second one doesn't wait again
        Get-Left | Should -Be @('Update A', 'Update B')
    }
    It 'leaves out drivers and the KBs in the settings' {
        $global:wuFound = @((New-Found 'Update A' '5034441'), (New-Found 'Update B (KB5034442)' ''), (New-Found 'Net' '' 'driver'), (New-Found 'Update C' '5000003'))
        [void](Invoke-StepBody $step @{ Settings = (New-TestSettings @{ WindowsUpdateSkipDrivers = $true; WindowsUpdateSkipKBs = @('KB5034441', 'KB5034442') }); LogRoot = $logs })
        $global:wuDid | Should -Be @('gate msi,servicing', 'Update C')
    }
    It 'fails, so that it is tried again, when not one update could be started' {
        foreach ($t in 'Update A', 'Update B') { $global:wuResults[$t] = @{ Result = 'Failed'; Code = '0x80072EE2'; Threw = $true } }
        { Invoke-StepBody $step $vars } | Should -Throw '*0x80072EE2*'
    }
    It 'passes over virus definitions that Defender got by itself meanwhile' {
        $global:wuFound = @(New-Found 'Definitions - KB2267602' '2267602')
        $global:wuResults['Definitions - KB2267602'] = @{ Result = 'NotNeeded'; Code = '0x80240017'; Threw = $true }
        $r = Invoke-StepBody $step $vars
        $r.Note | Should -Be 'virus definitions updated'
        $r.Output -like 'WARNING*' | Should -BeNullOrEmpty
        @(Get-Left) | Should -HaveCount 0
    }
    It 'checks without installing' {
        (Invoke-StepBody $step $vars -Check).Note | Should -Be '2 available'
        Should -Invoke Install-FoundUpdate -Times 0 -Exactly
        Should -Invoke Wait-StepGate -Times 0 -Exactly
    }
}

Describe "Windows Update's own objects" {
    BeforeAll {
        # An update and a session as Windows gives them; $global:wu has what they answer, and what was called.
        function New-FakeUpdate([hashtable]$Change = @{}) {
            $u = @{
                Identity = [pscustomobject]@{ UpdateID = 'id1'; RevisionNumber = 1 }; Title = 'Update A (KB5000001)'; KBArticleIDs = @('5000001'); Type = 1
                BrowseOnly = $false; AutoSelectOnWebSites = $true; MaxDownloadSize = 5MB; RebootRequired = $false; EulaAccepted = $true; IsDownloaded = $false
            }
            foreach ($k in $Change.Keys) { $u[$k] = $Change[$k] }
            [pscustomobject]$u | Add-Member ScriptMethod AcceptEula { $global:wu.Calls.Add('eula') } -PassThru
        }
        function New-FakeResult([int]$Code, [int]$HResult, [bool]$Reboot) {
            [pscustomobject]@{ ResultCode = $Code; HResult = 0; RebootRequired = $Reboot; One = [pscustomobject]@{ HResult = $HResult } } |
                Add-Member ScriptMethod GetUpdateResult { $this.One } -PassThru
        }
        function New-FakeSession {
            [pscustomobject]@{} |
                Add-Member ScriptMethod CreateUpdateDownloader { [pscustomobject]@{ Updates = $null } | Add-Member ScriptMethod Download { $global:wu.Calls.Add('download'); $global:wu.Download } -PassThru } -PassThru |
                Add-Member ScriptMethod CreateUpdateInstaller { [pscustomobject]@{ Updates = $null; RebootRequiredBeforeInstallation = [bool]$global:wu.RebootFirst } | Add-Member ScriptProperty IsBusy { $global:wu.Busy-- -gt 0 } -PassThru | Add-Member ScriptMethod Install { $global:wu.Calls.Add('install'); if ($global:wu.Throw) { throw $global:wu.Throw }; $global:wu.Install } -PassThru } -PassThru |
                Add-Member ScriptMethod CreateUpdateSearcher { [pscustomobject]@{} | Add-Member ScriptMethod Search { param($c) $global:wu.Calls.Add($c); if ($global:wu.Throw) { throw $global:wu.Throw }; $global:wu.Search } -PassThru } -PassThru
        }
        function Install-Fake([hashtable]$Change = @{}) {
            $u = New-FakeUpdate $Change
            Install-FoundUpdate (New-FakeSession) ([pscustomobject]@{ Title = $u.Title; KBs = $u.KBArticleIDs; Update = $u })
        }
        Mock New-Object { New-FakeSession } -ParameterFilter { $ComObject -eq 'Microsoft.Update.Session' }
        Mock New-Object { [pscustomobject]@{} | Add-Member ScriptMethod Add { param($u) if ($u) { 0 } } -PassThru } -ParameterFilter { $ComObject -eq 'Microsoft.Update.UpdateColl' }
    }
    BeforeEach { $global:wu = @{ Calls = [Collections.Generic.List[string]]::new(); Download = (New-FakeResult 2 0 $false); Install = (New-FakeResult 2 0 $true); Throw = $null; Search = $null } }
    AfterAll { Remove-Variable wu -Scope Global -ErrorAction SilentlyContinue }

    It 'finds everything with one search, and tells the kinds apart' {
        $global:wu.Search = [pscustomobject]@{ ResultCode = 2; Updates = @((New-FakeUpdate), (New-FakeUpdate @{ Title = 'Net'; Type = 2; BrowseOnly = $true; KBArticleIDs = @() }), (New-FakeUpdate @{ AutoSelectOnWebSites = $false })) }
        $f = Find-WindowsUpdates
        $global:wu.Calls | Should -Be @('IsInstalled=0 and IsHidden=0')
        $f.Updates[0].KBs | Should -Be @('5000001'); $f.Updates[0].Optional | Should -BeFalse
        $f.Updates[1].Kind | Should -Be 'driver'; $f.Updates[1].Optional | Should -BeTrue
        $f.Updates[2].Optional | Should -BeTrue   # Windows wouldn't pick it by itself
    }
    It 'says the code when it could not look, so that a network error is tried again' {
        $global:wu.Throw = [Runtime.InteropServices.COMException]::new('Exception from HRESULT: 0x8024402C', -2145107924)
        { Find-WindowsUpdates } | Should -Throw "*No connection to Microsoft's update server. (error 0x8024402C)"
        $global:wu.Throw = $null; $global:wu.Search = [pscustomobject]@{ ResultCode = 4; Updates = @() }
        { Find-WindowsUpdates } | Should -Throw '*stopped halfway*'
    }
    It 'downloads and installs, accepting the licence' {
        $r = Install-Fake @{ EulaAccepted = $false }
        $r.Result | Should -Be 'Installed'; $r.Restart | Should -BeTrue
        $global:wu.Calls | Should -Be @('eula', 'download', 'install')
    }
    It 'waits while Windows installs something itself, and begins nothing when a restart must come first' {
        Mock Start-Sleep { }
        $global:wu.Busy = 3
        (Install-Fake).Result | Should -Be 'Installed'
        Should -Invoke Start-Sleep -Times 3 -Exactly
        $global:wu.Calls.Clear(); $global:wu.RebootFirst = $true
        $r = Install-Fake
        $r.Result | Should -Be 'NotStarted'; $r.Code | Should -Be '0x80240016'; $r.Threw | Should -BeFalse
        $global:wu.Calls | Should -BeNullOrEmpty
    }
    It "doesn't download again what is there" {
        (Install-Fake @{ IsDownloaded = $true }).Result | Should -Be 'Installed'
        $global:wu.Calls | Should -Be @('install')
    }
    It "doesn't install what wasn't downloaded, and says why" {
        $global:wu.Download = New-FakeResult 4 -2147012894 $false
        $r = Install-Fake
        $r.Result | Should -Be 'Failed'; $r.Code | Should -Be '0x80072EE2'; $r.Threw | Should -BeFalse
        $global:wu.Calls | Should -Be @('download')
    }
    It 'gives every result its name' {
        foreach ($x in @(@(3, 'InstalledWithErrors'), @(4, 'Failed'), @(5, 'Aborted'), @(0, 'NotStarted'))) {
            $global:wu.Install = New-FakeResult $x[0] 0 $false
            (Install-Fake).Result | Should -Be $x[1]
        }
    }
    It 'goes on after an update that Windows refuses, except for definitions that are there already' {
        $global:wu.Throw = [Runtime.InteropServices.COMException]::new('x', -2145124329)   # 0x80240017: not applicable
        $r = Install-Fake
        $r.Result | Should -Be 'Failed'; $r.Code | Should -Be '0x80240017'; $r.Threw | Should -BeTrue
        (Install-Fake @{ Title = 'Definitions'; KBArticleIDs = @('2267602') }).Result | Should -Be 'NotNeeded'
    }
}

Describe 'System file check' {
    BeforeAll {
        $step = Get-TestStep 'System file check'
        Mock Test-RestartPending { $false }
        Mock Dism.exe { $global:LASTEXITCODE = 0 }
        # SFC writes UTF-16, which arrives with a NUL between the letters.
        function ConvertTo-Utf16Text([string]$Text) { $Text.ToCharArray() -join "`0" }
    }
    BeforeEach { Remove-Item (Join-Path $LogRoot 'state\system-file-check.txt') -ErrorAction SilentlyContinue }

    It 'finds no problems' {
        Mock sfc.exe { ConvertTo-Utf16Text 'Windows Resource Protection did not find any integrity violations.' }
        (Invoke-StepBody $step @{ Settings = (New-TestSettings) }).Note | Should -Be 'no problems found'
    }
    It 'warns about files it could not repair' {
        Mock sfc.exe { 'Windows Resource Protection found corrupt files but was unable to fix some of them.' }
        $r = Invoke-StepBody $step @{ Settings = (New-TestSettings) }
        $r.Note | Should -Be 'damaged files left unrepaired'
        $r.Output -match '^WARNING: Windows has damaged files' | Should -Not -BeNullOrEmpty
    }
    It "skips DISM's repair when its quick check finds the store fine" {
        Mock Dism.exe { 'No component store corruption detected.'; $global:LASTEXITCODE = 0 }
        Mock sfc.exe { 'did not find any integrity violations' }
        [void](Invoke-StepBody $step @{ Settings = (New-TestSettings) })
        Should -Invoke Dism.exe -Times 0 -Exactly -ParameterFilter { $args -contains '/RestoreHealth' }
        Should -Invoke Dism.exe -Times 1 -Exactly -ParameterFilter { $args -contains '/CheckHealth' }
    }
    It 'repairs the store when the quick check finds it damaged' {
        Mock Dism.exe { 'The component store is repairable.'; $global:LASTEXITCODE = 0 }
        Mock sfc.exe { 'did not find any integrity violations' }
        [void](Invoke-StepBody $step @{ Settings = (New-TestSettings) })
        Should -Invoke Dism.exe -Times 1 -Exactly -ParameterFilter { $args -contains '/RestoreHealth' }
    }
    It "repairs the store and checks again when SFC can't fix something" {
        Mock Dism.exe { 'No component store corruption detected.'; $global:LASTEXITCODE = 0 }
        Mock sfc.exe { 'found corrupt files but was unable to fix some of them.' }
        [void](Invoke-StepBody $step @{ Settings = (New-TestSettings) })
        Should -Invoke Dism.exe -Times 1 -Exactly -ParameterFilter { $args -contains '/RestoreHealth' }
        Should -Invoke sfc.exe -Times 2 -Exactly
    }
    It 'waits SystemFileCheckEveryDays before checking again' {
        Mock sfc.exe { 'did not find any integrity violations' }
        [void](Invoke-StepBody $step @{ Settings = (New-TestSettings) })
        (Invoke-StepBody $step @{ Settings = (New-TestSettings) }).Note | Should -BeLike 'not due until *'
        Should -Invoke sfc.exe -Times 1 -Exactly
    }
    It 'skips while a restart is pending' {
        Mock Test-RestartPending { $true }
        (Invoke-StepBody $step @{ Settings = (New-TestSettings) }).Note | Should -Be 'skipped (restart pending)'
    }
}

Describe 'Driver backup' {
    BeforeAll {
        $step = Get-TestStep 'Driver backup'
        $backupRoot = Join-Path $TestTemp 'driver-logs'
        $global:driverVersion = '1.0'
        Mock Get-WindowsDriver {
            [pscustomobject]@{ ProviderName = 'Intel'; ClassName = 'Net'; OriginalFileName = 'C:\x\netwtw.inf'; Version = $global:driverVersion }
            [pscustomobject]@{ ProviderName = 'NVIDIA'; ClassName = 'Display'; OriginalFileName = 'C:\x\nv.inf'; Version = '560.1' }
        }
        Mock Get-DriverStamp { $global:driverVersion }   # (changes when a driver does)
        Mock Export-WindowsDriver { Set-Content (Join-Path $Destination 'oem1.inf') 'x' }
        $vars = @{ Settings = (New-TestSettings @{ DriverBackupsToKeep = 2 }); LogRoot = $backupRoot }
    }
    It 'backs up the drivers' {
        (Invoke-StepBody $step $vars).Note | Should -BeLike '2 drivers backed up*'
        $made = @(Get-ChildItem (Join-Path $backupRoot 'Driver backups') -Directory)
        $made | Should -HaveCount 1
        @(Get-ChildItem $made[0].FullName | ForEach-Object Name) | Should -Be @('drivers.txt', 'drivers.zip')   # zipped (DriverBackupsCompress)
    }
    It 'does nothing while the drivers are unchanged' {
        (Invoke-StepBody $step $vars).Note | Should -BeLike 'unchanged since *'
        Should -Invoke Export-WindowsDriver -Times 0 -Exactly
        Should -Invoke Get-WindowsDriver -Times 0 -Exactly   # the list from before is still good
    }
    It 'backs up again when a driver changes, keeping DriverBackupsToKeep backups' {
        $dir = Join-Path $backupRoot 'Driver backups'
        foreach ($old in '2020-01-01_000000', '2020-02-01_000000') {
            New-Item -ItemType Directory -Force (Join-Path $dir $old) | Out-Null
            Set-Content (Join-Path $dir "$old\drivers.txt") 'old'
        }
        New-Item -ItemType Directory -Force (Join-Path $dir '2020-03-01_000000') | Out-Null   # interrupted: no drivers.txt
        Start-Sleep -Milliseconds 1100   # backup folder names go down to the second
        $global:driverVersion = '2.0'
        (Invoke-StepBody $step $vars).Note | Should -BeLike '2 drivers backed up; 2 backup(s), *, 2 old one(s) removed'
        $left = @(Get-ChildItem $dir -Directory | ForEach-Object Name)
        $left | Should -HaveCount 2
        $left | Should -Not -Contain '2020-01-01_000000'
        $left | Should -Not -Contain '2020-03-01_000000'
        (Get-DriverBackupsText $backupRoot) | Should -BeLike 'Driver backups: 2, *'
    }
    It 'keeps the backups within DriverBackupsMaxGB, always keeping the newest' {
        $b = @(4, 3, 2, 1) | ForEach-Object { [pscustomobject]@{ Name = "b$_"; Bytes = 1GB } }
        @(Select-OldDriverBackups $b 10 2.5 | ForEach-Object Name) | Should -Be @('b2', 'b1')
        @(Select-OldDriverBackups $b 3 0 | ForEach-Object Name) | Should -Be @('b1')
        @(Select-OldDriverBackups $b[0] 1 0.1 | ForEach-Object Name) | Should -BeNullOrEmpty
        @(Select-OldDriverBackups $b 10 0) | Should -BeNullOrEmpty
    }
}

Describe 'Self-update' {
    It '<Case>: <Action>' -ForEach @(
        @{ Case = 'nothing new'; Behind = 0; Ahead = 0; Changed = $false; Setting = 'pull'; Action = 'none' }
        @{ Case = 'newer on GitHub'; Behind = 2; Ahead = 0; Changed = $false; Setting = 'pull'; Action = 'pull' }
        @{ Case = 'newer, files changed here'; Behind = 2; Ahead = 0; Changed = $true; Setting = 'pull'; Action = 'tell' }
        @{ Case = 'newer, commits here'; Behind = 2; Ahead = 1; Changed = $false; Setting = 'pull'; Action = 'tell' }
        @{ Case = 'newer, only tell'; Behind = 1; Ahead = 0; Changed = $false; Setting = 'tell'; Action = 'tell' }
    ) {
        (Get-SelfUpdatePlan $Behind $Ahead $Changed $Setting).Action | Should -Be $Action
    }
    It 'says when the folder is not a git copy' {
        $vars = @{ Settings = (New-TestSettings @{ SelfUpdate = 'pull' }); Root = (Join-Path $TestTemp 'not-git') }
        (Invoke-StepBody (Get-TestStep 'Self-update') $vars).Note | Should -BeLike 'not a git copy*'
    }
    It 'is left out with SelfUpdate = never' {
        $Run.Settings.SelfUpdate = 'never'
        try { Get-StepSkipReason (Get-TestStep 'Self-update') | Should -Not -BeNullOrEmpty } finally { $Run.Settings.SelfUpdate = 'pull' }
    }
}

Describe 'Unused apps' {
    It 'reads when programs last ran from Prefetch' {
        $dir = Join-Path $TestTemp 'prefetch'
        New-Item -ItemType Directory -Force $dir | Out-Null
        foreach ($f in @(@('APP.EXE-0A1B2C3D.pf', '2026-10-01'), @('APP.EXE-11112222.pf', '2026-11-01'), @('OLD.EXE-AAAABBBB.pf', '2026-01-01'), @('Layout.ini', '2026-12-01'))) {
            $p = Join-Path $dir $f[0]; Set-Content $p 'x'; (Get-Item $p).LastWriteTime = [datetime]$f[1]
        }
        $r = Get-ProgramLastRunTimes $dir
        $r.Times['APP.EXE'] | Should -Be ([datetime]'2026-11-01')
        $r.Times['OLD.EXE'] | Should -Be ([datetime]'2026-01-01')
        $r.Since | Should -Be ([datetime]'2026-01-01')
    }
    It 'lists the apps not used in a while, biggest first' {
        $now = [datetime]'2026-12-03'
        $times = @{ 'USED.EXE' = [datetime]'2026-11-30'; 'OLD.EXE' = [datetime]'2026-05-01'; 'BIG.EXE' = [datetime]'2026-04-01' }
        $apps = @(
            [pscustomobject]@{ Name = 'Used'; Exes = @('used.exe', 'old.exe'); Bytes = 1MB; Installed = $null }
            [pscustomobject]@{ Name = 'Old'; Exes = @('old.exe'); Bytes = 1MB; Installed = $null }
            [pscustomobject]@{ Name = 'Big'; Exes = @('big.exe'); Bytes = 9MB; Installed = $null }
            [pscustomobject]@{ Name = 'Never'; Exes = @('never.exe'); Bytes = 2MB; Installed = $null }
            [pscustomobject]@{ Name = 'New'; Exes = @('new.exe'); Bytes = 5MB; Installed = [datetime]'2026-11-20' }
            [pscustomobject]@{ Name = 'No programs'; Exes = @(); Bytes = 5MB; Installed = $null }
        )
        $r = @(Select-UnusedApps $apps $times ([datetime]'2026-01-01') 90 $now)
        @($r | ForEach-Object Name) | Should -Be @('Big', 'Never', 'Old')
        $r[1].LastUsed | Should -BeNullOrEmpty
        # Prefetch records that only go back a month can't tell "never used" apart from "not seen yet".
        @(Select-UnusedApps $apps $times ([datetime]'2026-11-01') 90 $now | ForEach-Object Name) | Should -Be @('Big', 'Old')
        # UnusedAppsIgnore, whole names or parts.
        @(Select-UnusedApps $apps $times ([datetime]'2026-01-01') 90 $now @('ev', 'Old') | ForEach-Object Name) | Should -Be @('Big')
    }
    It 'leaves out runtimes, shell extensions and anti-cheat services' {
        foreach ($n in 'Microsoft Visual C++ 2015-2022 Redistributable (x64)', 'Microsoft Visual Studio 2010 Tools for Office Runtime (x64)',
                       'Corel Graphics - Windows Shell Extension', 'AntiCheatExpert', 'Easy Anti-Cheat') { Test-UnusedAppIgnored $n @() | Should -BeTrue }
        Test-UnusedAppIgnored 'Call of Duty' @() | Should -BeFalse
        Test-UnusedAppIgnored '7-Zip 26.06 (x64)' @('7-Zip') | Should -BeTrue
    }
    It 'lists them with one note on how far back the records go, and saves them for the menu' {
        $step = Get-TestStep 'Unused apps'
        $folder = Join-Path $TestTemp 'unused\Game'
        New-Item -ItemType File -Force -Path (Join-Path $folder 'game.exe') | Out-Null
        Mock Get-ProgramLastRunTimes { @{ Times = @{ 'OTHER.EXE' = (Get-Date) }; Since = [datetime]'2025-01-14' } }
        Mock Get-InstalledProgramFolders { [pscustomobject]@{ Name = 'Some Game'; Folder = $folder; Bytes = 5GB; Installed = $null; Uninstall = 'steam://uninstall/1'; Key = 'HKLM:\x' } }
        $logs = Join-Path $TestTemp 'unused-logs'
        $r = Invoke-StepBody $step @{ Settings = (New-TestSettings); LogRoot = $logs }
        $r.Output | Should -Contain ('  Some Game {0,9}  not used since the records began' -f (Format-Size 5GB))
        $r.Output | Should -Contain "Windows' records of when programs ran go back to 2025-01-14."
        $s = Read-UnusedAppsState $logs
        $s.Since | Should -Be '2025-01-14'
        $s.Apps[0].Name | Should -Be 'Some Game'
        $s.Apps[0].Uninstall | Should -Be 'steam://uninstall/1'
    }
    It 'knows how to run an uninstall command: <Text>' -ForEach @(
        @{ Text = 'steam://uninstall/1234'; Url = 'steam://uninstall/1234' }
        @{ Text = 'MsiExec.exe /I{12345678-ABCD-1234-ABCD-1234567890AB}'; File = 'msiexec.exe'; Arguments = '/X{12345678-ABCD-1234-ABCD-1234567890AB}' }
        @{ Text = '"C:\Program Files\App\unins000.exe" /SILENT'; File = 'C:\Program Files\App\unins000.exe'; Arguments = '/SILENT' }
        @{ Text = 'C:\Apps\uninstall.exe --remove'; File = 'C:\Apps\uninstall.exe'; Arguments = '--remove' }
    ) {
        $c = ConvertTo-UninstallCommand $Text
        if ($Url) { $c.Url | Should -Be $Url } else { $c.File | Should -Be $File; $c.Arguments | Should -Be $Arguments }
    }
}

Describe 'Microsoft Store apps' {
    BeforeAll { $step = Get-TestStep 'Microsoft Store apps' }
    It "starts the Store's scan and updates through winget's msstore source too" {
        Mock Get-CimInstance { New-Object Microsoft.Management.Infrastructure.CimInstance 'MDM_Test' }
        Mock Invoke-CimMethod { [pscustomobject]@{ ReturnValue = 0 } }
        Set-Fake winget { 'Successfully installed'; $global:LASTEXITCODE = -1978335212 }
        $r = Invoke-StepBody $step @{ Settings = (New-TestSettings) }
        $r.Note | Should -Be 'Store update scan started, 1 updated via winget'
        $r.ExitCode | Should -Be 0
        Get-FakeCalls winget | Where-Object { $_ -like 'winget upgrade --all --source msstore *' } | Should -HaveCount 1
    }
    It "names the apps only the Store can update" {
        Mock Get-CimInstance { throw 'no MDM' }
        Set-Fake winget {
            'Name  Id             Version  Available'
            '---------------------------------------'
            'Viber XPFM5P5KDWF0JP 29.3.0.0 29.7.0.0'
            'Maps  9WZDNCRDTBVB   5.0      6.0'
            '1 upgrades available.'
            $global:LASTEXITCODE = 0
        }
        $r = Invoke-StepBody $step @{ Settings = (New-TestSettings) }
        # (Viber's id says it's an ordinary program: the Store's scan never gets to it.)
        $r.Note | Should -Be '0 updated via winget, to update from its own menu: Viber, waiting for the Store: Maps'
        $r.Output | Should -Contain '  Viber 29.3.0.0 -> 29.7.0.0'
        $r.Output | Should -Contain '  Maps 5.0 -> 6.0'
        @($r.Output -like 'WARNING:*') | Should -BeNullOrEmpty
    }
    It 'reads the tables winget prints' {
        $rows = @(ConvertFrom-WingetTable @('   - ', 'Name          Id                   Version     Available   Source', '-----', 'Logi Options+ Logitech.OptionsPlus 3.0.1033034 3.0.1033036 winget', 'Some App      Some.App             1.0         2.0         winget', '2 upgrades available.', 'x'))
        $rows.Count | Should -Be 2
        $rows[0].Id | Should -Be 'Logitech.OptionsPlus'
        $rows[0].Available | Should -Be '3.0.1033036'
        $rows[1].Name | Should -Be 'Some App'
        @(ConvertFrom-WingetTable @('No installed package found.')).Count | Should -Be 0
        # Apps that winget only updates by name come in a second table; one source alone has no last column.
        $two = @('Name Id   Version Available Source', '-----------------------------------', 'Git  G.G  1       2         winget', '1 upgrades available.', '',
                 'The following packages have an upgrade available, but require explicit targeting for upgrade:',
                 'Name    Id  Version Available Source', '-----------------------------------', 'Discord D.D 3       4         winget')
        $rows = @(ConvertFrom-WingetTable $two)
        @($rows | ForEach-Object { "$($_.Id) $($_.Available) $([bool]$_.Explicit)" }) | Should -Be @('G.G 2 False', 'D.D 4 True')
        @(ConvertFrom-WingetTable @($two | Select-Object -Skip 5))[0].Explicit | Should -BeTrue
        @(& { $Settings = @{}; Select-WingetApps $rows } 6>$null | ForEach-Object Id) | Should -Be 'G.G'
        @(ConvertFrom-WingetTable @('Nome  ID  Versione Disponibile', '------------------------------', 'Maps  M1  5        6'))[0].Available | Should -Be '6'
    }
    It "uses winget alone when the Store's scan can't start" {
        Mock Get-CimInstance { throw 'no MDM' }
        Set-Fake winget { $global:LASTEXITCODE = 0 }
        (Invoke-StepBody $step @{ Settings = (New-TestSettings) }).Note | Should -Be '0 updated via winget'
    }
    It 'remembers since when each app waits for the Store' {
        $old = @([pscustomobject]@{ Name = 'Viber'; Id = 'V1'; Since = '2026-11-20' }, [pscustomobject]@{ Name = 'Gone'; Id = 'G1'; Since = '2026-11-01' })
        $behind = @([pscustomobject]@{ Name = 'Viber'; Id = 'V1'; Version = '1'; Available = '2' }, [pscustomobject]@{ Name = 'New'; Id = 'N1'; Version = '3'; Available = '4' })
        $m = @(Merge-StoreWaiting $old $behind ([datetime]'2026-12-04'))
        @($m | ForEach-Object Name) | Should -Be @('Viber', 'New')
        $m[0].Since | Should -Be '2026-11-20'
        $m[1].Since | Should -Be '2026-12-04'
        @(Merge-StoreWaiting $old @()) | Should -HaveCount 0
    }
}

Describe 'Store apps, second look' {
    BeforeAll {
        $step = Get-TestStep 'Store apps, second look'
        $logs = Join-Path $TestTemp 'store-recheck'
        function Set-Waiting($Items) {
            New-Item -ItemType Directory -Force -Path (Join-Path $logs 'state') | Out-Null
            ConvertTo-Json -InputObject @($Items) -Depth 3 | Set-Content -LiteralPath (Join-Path $logs 'state\store-waiting.json') -Encoding UTF8
        }
    }
    BeforeEach { Mock Get-CimInstance { throw 'no MDM' }; Mock Start-Sleep { } }

    It 'has nothing to do when nothing waits' {
        Set-Waiting @()
        Set-Fake winget { $global:LASTEXITCODE = 0 }
        (Invoke-StepBody $step @{ Settings = (New-TestSettings); LogRoot = $logs }).Note | Should -Be 'nothing waiting for the Store'
        @(Get-FakeCalls winget) | Should -HaveCount 0
    }
    It 'says which apps the Store caught up with, and which still wait' {
        $today = (Get-Date).ToString('yyyy-MM-dd')
        Set-Waiting @(@{ Name = 'Viber'; Id = 'V1'; Version = '1'; Available = '2'; Since = $today }, @{ Name = 'Maps'; Id = 'M1'; Version = '5'; Available = '6'; Since = $today })
        Set-Fake winget {
            'Name  Id  Version  Available'
            '----------------------------'
            'Maps  M1  5        6'
            $global:LASTEXITCODE = 0
        }
        $r = Invoke-StepBody $step @{ Settings = (New-TestSettings); LogRoot = $logs }
        $r.Note | Should -Be "no longer waiting: Viber; still waiting: Maps (since $today)"
        $r.Output | Should -Contain 'Viber: no longer waiting for 2.'
        @($r.Output -like 'WARNING:*') | Should -BeNullOrEmpty
        $saved = @(Get-Content -LiteralPath (Join-Path $logs 'state\store-waiting.json') -Raw | ConvertFrom-Json | ForEach-Object { $_ })
        @($saved | ForEach-Object Name) | Should -Be @('Maps')
    }
    It 'warns about an app that has waited StoreWaitWarnDays or more' {
        Set-Waiting @(@{ Name = 'Maps'; Id = 'M1'; Version = '5'; Available = '6'; Since = (Get-Date).AddDays(-9).ToString('yyyy-MM-dd') })
        Set-Fake winget {
            'Name  Id  Version  Available'
            '----------------------------'
            'Maps  M1  5        6'
            $global:LASTEXITCODE = 0
        }
        $r = Invoke-StepBody $step @{ Settings = (New-TestSettings @{ StoreWaitWarnDays = 7 }); LogRoot = $logs }
        @($r.Output -like 'WARNING:*Maps 5 -> 6: still waiting for the Store (9 day(s))*') | Should -HaveCount 1
        Should -Invoke Start-Sleep -Times 0 -Exactly   # one that has waited for days: a look is enough
    }
    It "keeps the list when winget can't look" {
        Set-Waiting @(@{ Name = 'Maps'; Id = 'M1'; Version = '5'; Available = '6'; Since = '2026-12-01' })
        Set-Fake winget { $global:LASTEXITCODE = -1978335217 }
        $r = Invoke-StepBody $step @{ Settings = (New-TestSettings); LogRoot = $logs }
        $r.Note | Should -BeLike "couldn't look*"
        @(Get-Content -LiteralPath (Join-Path $logs 'state\store-waiting.json') -Raw | ConvertFrom-Json | ForEach-Object { $_ } | ForEach-Object Name) | Should -Be @('Maps')
    }
    It 'waits for one that is new today' {
        Set-Waiting @(@{ Name = 'Maps'; Id = 'M1'; Version = '5'; Available = '6'; Since = (Get-Date).ToString('yyyy-MM-dd') })
        Set-Fake winget {
            'Name  Id  Version  Available'
            '----------------------------'
            'Maps  M1  5        6'
            $global:LASTEXITCODE = 0
        }
        [void](Invoke-StepBody $step @{ Settings = (New-TestSettings); LogRoot = $logs })
        Should -Invoke Start-Sleep -Times 8 -Exactly
        # The time since the Store apps step asked the Store counts.
        (Get-Item -LiteralPath (Join-Path $logs 'state\store-waiting.json')).LastWriteTimeUtc = [datetime]::UtcNow.AddSeconds(-100)
        [void](Invoke-StepBody $step @{ Settings = (New-TestSettings); LogRoot = $logs; Results = @{ 'Microsoft Store apps' = 'OK' } })
        Should -Invoke Start-Sleep -Times 10 -Exactly
    }
    It "takes the Store apps step's word for one that has waited for days" {
        Set-Waiting @(@{ Name = 'Maps'; Id = 'M1'; Version = '5'; Available = '6'; Since = (Get-Date).AddDays(-9).ToString('yyyy-MM-dd') })
        Set-Fake winget { $global:LASTEXITCODE = 0 }
        $r = Invoke-StepBody $step @{ Settings = (New-TestSettings @{ StoreWaitWarnDays = 7 }); LogRoot = $logs; Results = @{ 'Microsoft Store apps' = 'OK' } }
        @($r.Output -like 'WARNING:*Maps 5 -> 6: still waiting for the Store (9 day(s))*') | Should -HaveCount 1
        $r.Note | Should -BeLike 'still waiting: Maps*'
        @(Get-FakeCalls winget) | Should -HaveCount 0
        Should -Invoke Start-Sleep -Times 0 -Exactly
    }
}

Describe 'Downloads folder' {
    BeforeAll {
        $step = Get-TestStep 'Downloads folder'
        $global:downloads = Join-Path $TestTemp 'Downloads'
        New-Item -ItemType Directory -Force -Path $global:downloads | Out-Null
        foreach ($f in @(@('node-v22.1.0-x64.msi', 1MB, 5), @('ChromeSetup.exe', 2MB, 1), @('movie.mkv', 300MB, 200), @('notes.txt', 1KB, 400), @('new-big.iso', 500MB, 3), @('Mystery Setup.exe', 1MB, 1))) {
            $p = Join-Path $global:downloads $f[0]
            $fs = [IO.File]::Create($p); $fs.SetLength($f[1]); $fs.Close()
            (Get-Item $p).LastWriteTime = (Get-Date).AddDays(-$f[2])
        }
        Mock Get-DownloadsFolder { $global:downloads }
        Mock Get-MsiProductName { 'Node.js' }
        Mock Get-ItemProperty { [pscustomobject]@{ DisplayName = 'Node.js' }; [pscustomobject]@{ DisplayName = 'Google Chrome' }; [pscustomobject]@{ DisplayName = 'Microsoft Edge' } }
    }
    AfterAll { Remove-Variable downloads -Scope Global -ErrorAction SilentlyContinue }
    It 'lists installers of installed apps, and big files not changed in a while' {
        $r = Invoke-StepBody $step @{ Settings = (New-TestSettings) }
        $r.Note | Should -Be "2 installer(s) of installed apps, $(Format-Size 3MB); 1 big old file(s), $(Format-Size 300MB)"
        @($r.Output -like '*node-v22.1.0-x64.msi*Node.js') | Should -HaveCount 1
        @($r.Output -like '*ChromeSetup.exe*Google Chrome') | Should -HaveCount 1
        @($r.Output -like '*Mystery*') | Should -BeNullOrEmpty
        @($r.Output -like '*new-big.iso*') | Should -BeNullOrEmpty
    }
    It 'turns names into the words that matter' {
        ConvertTo-ProductKey 'node-v22.1.0-x64.msi' | Should -Be 'node'
        ConvertTo-ProductKey 'Node.js 22.1.0 (x64)' | Should -Be 'node js'
        ConvertTo-ProductKey 'ChromeSetup.exe' | Should -Be 'chrome'
        ConvertTo-ProductKey 'Discord Setup 1.0.9.exe' | Should -Be 'discord'
    }
}

Describe 'Graphics driver and BIOS' {
    BeforeAll { $step = Get-TestStep 'Graphics driver and BIOS' }
    It 'warns when they are old, with where to get newer ones' {
        Mock Get-CimInstance -ParameterFilter { $ClassName -eq 'Win32_VideoController' } {
            [pscustomobject]@{ Name = 'NVIDIA GeForce RTX 3070'; DriverVersion = '31.0.15.1'; DriverDate = (Get-Date).AddDays(-500) }
            [pscustomobject]@{ Name = 'Microsoft Basic Display Adapter'; DriverVersion = '10.0'; DriverDate = (Get-Date).AddDays(-3000) }
        }
        Mock Get-CimInstance -ParameterFilter { $ClassName -eq 'Win32_BIOS' } { [pscustomobject]@{ SMBIOSBIOSVersion = 'F5'; Manufacturer = 'AMI'; ReleaseDate = (Get-Date).AddDays(-1000) } }
        Mock Get-CimInstance -ParameterFilter { $ClassName -eq 'Win32_ComputerSystem' } { [pscustomobject]@{ Manufacturer = 'To Be Filled By O.E.M.'; Model = 'To Be Filled By O.E.M.' } }
        Mock Get-CimInstance -ParameterFilter { $ClassName -eq 'Win32_BaseBoard' } { [pscustomobject]@{ Manufacturer = 'ASRock' } }
        $r = Invoke-StepBody $step @{ Settings = (New-TestSettings @{ GraphicsDriverMaxAgeDays = 365; BiosMaxAgeDays = 730; BoardDriverMaxAgeDays = 0 }) }
        @($r.Output -like 'WARNING: The NVIDIA GeForce RTX 3070 driver is 1 year 4 months old.*nvidia.com*') | Should -HaveCount 1
        @($r.Output -like 'WARNING: The BIOS is 2 years 9 months old.*asrock.com*') | Should -HaveCount 1
        @($r.Output -like '*How to update it (Instant Flash):*') | Should -HaveCount 1
        @($r.Output -like '*Basic Display*') | Should -BeNullOrEmpty
        $r.Note | Should -Be 'NVIDIA GeForce RTX 3070 driver 1 year 4 months old, BIOS 2 years 9 months old'
    }
    It 'says nothing when they are recent' {
        Mock Get-CimInstance -ParameterFilter { $ClassName -eq 'Win32_VideoController' } { [pscustomobject]@{ Name = 'AMD Radeon RX 6600'; DriverVersion = '32.0'; DriverDate = [datetime]'2026-11-16' } }
        Mock Get-CimInstance -ParameterFilter { $ClassName -eq 'Win32_BIOS' } { [pscustomobject]@{ SMBIOSBIOSVersion = 'F5'; Manufacturer = 'AMI'; ReleaseDate = (Get-Date).AddDays(-10) } }
        Mock Get-CimInstance { [pscustomobject]@{ Manufacturer = 'Dell Inc.'; Model = 'XPS' } }
        $r = Invoke-StepBody $step @{ Settings = (New-TestSettings @{ GraphicsDriverMaxAgeDays = 365; BiosMaxAgeDays = 730; BoardDriverMaxAgeDays = 0 }) }
        @($r.Output -like 'WARNING:*') | Should -BeNullOrEmpty
        $r.Note | Should -BeLike 'graphics driver from 2026-11-16, BIOS from *'
    }
    It "warns about old motherboard drivers, with the board's download page" {
        $old = (Get-Date).AddDays(-800); $new = (Get-Date).AddDays(-30)
        Mock Get-CimInstance -ParameterFilter { $ClassName -eq 'Win32_PnPSignedDriver' } {
            [pscustomobject]@{ DeviceClass = 'SYSTEM'; DeviceName = 'AMD SMBus'; DriverProviderName = 'Advanced Micro Devices, Inc'; Manufacturer = 'AMD'; DriverVersion = '5.12'; DriverDate = $old }
            [pscustomobject]@{ DeviceClass = 'NET'; DeviceName = 'Realtek Gaming 2.5GbE Family Controller'; DriverProviderName = 'Realtek'; DriverVersion = '1125'; DriverDate = $new }
            [pscustomobject]@{ DeviceClass = 'NET'; DeviceName = 'VirtualBox Host-Only Ethernet Adapter'; DriverProviderName = 'Oracle'; DriverVersion = '7'; DriverDate = $old }
            [pscustomobject]@{ DeviceClass = 'MEDIA'; DeviceName = 'Realtek High Definition Audio'; DriverProviderName = 'Realtek Semiconductor Corp.'; DriverVersion = '6.0'; DriverDate = $old }
            [pscustomobject]@{ DeviceClass = 'MEDIA'; DeviceName = 'AMD High Definition Audio Device'; DriverProviderName = 'AMD'; DriverVersion = '10'; DriverDate = $old }
        }.GetNewClosure()
        Mock Get-CimInstance -ParameterFilter { $ClassName -eq 'Win32_ComputerSystem' } { [pscustomobject]@{ Manufacturer = 'Gigabyte Technology Co., Ltd.'; Model = 'B650' } }
        Mock Get-CimInstance -ParameterFilter { $ClassName -eq 'Win32_BaseBoard' } { [pscustomobject]@{ Manufacturer = 'Gigabyte Technology Co., Ltd.'; Product = 'B650 AORUS ELITE' } }
        $r = Invoke-StepBody $step @{ Settings = (New-TestSettings @{ GraphicsDriverMaxAgeDays = 0; BiosMaxAgeDays = 0; BoardDriverMaxAgeDays = 365 }) }
        $warnings = @($r.Output -like 'WARNING:*')
        $warnings | Should -HaveCount 2
        $warnings[0] | Should -BeLike 'WARNING: The chipset driver (AMD SMBus) is 2 years*B650 AORUS ELITE*gigabyte.com*'
        $warnings[1] | Should -BeLike '*sound driver (Realtek High Definition Audio)*'
        @($r.Output -like '*VirtualBox*') | Should -BeNullOrEmpty
        @($r.Output -like '*Network (wired)*Realtek Gaming*') | Should -HaveCount 1
        $r.Note | Should -Be 'chipset, sound drivers over 1 year old'
    }
    It 'says how to update the BIOS with the board maker''s tool' {
        $g = @(Get-BiosUpdateSteps 'Gigabyte Technology Co., Ltd.' 'B550 AORUS ELITE AX V2' 'F15')
        $g[0] | Should -Be '  How to update it (Q-Flash):'
        $g[1] | Should -BeLike '*B550 AORUS ELITE AX V2*(you have F15)*'
        ($g -join "`n") | Should -Match 'XMP/EXPO'
        ($g -join "`n") | Should -Match 'BitLocker'
        @(Get-BiosUpdateSteps 'ASUSTeK COMPUTER INC.' '' '')[0] | Should -BeLike '*EZ Flash*'
        $dell = @(Get-BiosUpdateSteps 'Dell Inc.' 'XPS 13' '1.2')
        $dell[0] | Should -Be '  How to update it:'
        ($dell -join "`n") | Should -Match 'run it'
        ($dell -join "`n") | Should -Match 'BitLocker.*recovery key'
    }
    It 'knows where makers put their downloads' {
        Get-GraphicsDriverPage 'AMD Radeon RX 6600' | Should -BeLike '*amd.com*'
        Get-GraphicsDriverPage 'Intel(R) UHD Graphics 620' | Should -BeLike '*intel.com*'
        Get-GraphicsDriverPage 'Some Card' | Should -BeNullOrEmpty
        Get-BiosSupportPage 'Gigabyte Technology Co., Ltd.' '' | Should -BeLike '*gigabyte.com*'
        Get-BiosSupportPage 'System manufacturer' 'ASUSTeK COMPUTER INC.' | Should -BeLike '*asus.com*'
        Get-BiosSupportPage 'HP' '' | Should -BeLike '*hp.com*'
        Get-BiosSupportPage 'Nobody' 'Nobody' | Should -BeNullOrEmpty
    }
    It 'says ages in years, months or days' {
        Format-Age 1 | Should -Be '1 day'
        Format-Age 20 | Should -Be '20 days'
        Format-Age 65 | Should -Be '2 months'
        Format-Age 365 | Should -Be '1 year'
        Format-Age 1000 | Should -Be '2 years 9 months'
    }
}

Describe 'Disk space report' {
    BeforeAll {
        $step = Get-TestStep 'Disk space report'
        $global:freeC = 100GB
        Mock Get-CimInstance { [pscustomobject]@{ DeviceID = 'C:'; FreeSpace = $global:freeC; Size = 400GB }; [pscustomobject]@{ DeviceID = 'D:'; FreeSpace = 200GB; Size = 500GB } } -ParameterFilter { $ClassName -eq 'Win32_LogicalDisk' }
        Mock Show-BiggestFolders { [pscustomobject]@{ Key = 'C:\Users'; Value = 100GB }; [pscustomobject]@{ Key = 'C:\Windows'; Value = 30GB } }
    }
    AfterAll { Remove-Variable freeC, sizes -Scope Global -ErrorAction SilentlyContinue }
    Context 'without TrackFolderGrowth' {
        BeforeEach { Mock Get-FolderSizesAll { $r = @{}; foreach ($x in $Roots) { $r[$x] = @{ 'C:\Users' = 100GB } }; $r } }
        It 'does nothing when there is plenty of space' {
            $global:freeC = 100GB
            (Invoke-StepBody $step @{ Settings = (New-TestSettings @{ TrackFolderGrowth = $false }) }).Note | Should -Be '100 GB free'
            Should -Invoke Get-FolderSizesAll -Times 0 -Exactly -ParameterFilter { @($Roots).Count -gt 0 }
        }
        It 'lists the biggest folders when space is low' {
            $global:freeC = 5GB
            (Invoke-StepBody $step @{ Settings = (New-TestSettings @{ TrackFolderGrowth = $false }) }).Note | Should -Be "C: 5 GB free; biggest: Users $(Format-Size 100GB), Windows $(Format-Size 30GB)"
            Should -Invoke Get-FolderSizesAll -Times 1 -Exactly -ParameterFilter { @($Roots) -join ',' -eq 'C:\' }
        }
    }
    Context 'with TrackFolderGrowth' {
        BeforeAll {
            $global:freeC = 100GB
            $logs = Join-Path $TestTemp 'growth-logs'
            Mock Get-FolderSizesAll { $r = @{}; foreach ($x in $Roots) { $r[$x] = $global:sizes[$x.TrimEnd('\')] }; $r }
        }
        It 'saves the folder sizes of every drive the first time' {
            $global:sizes = @{ 'C:' = @{ 'C:\Users' = 50GB }; 'D:' = @{ 'D:\Videos' = 10GB; 'D:\Videos\2026' = 1GB } }
            (Invoke-StepBody $step @{ Settings = (New-TestSettings); LogRoot = $logs }).Note | Should -Be 'folder sizes saved; the next run shows what grew'
            Should -Invoke Get-FolderSizesAll -Times 1 -Exactly -ParameterFilter { @($Roots) -join ',' -eq 'C:\,D:\' }
        }
        It 'lists what grew since then, for the drop warning too' {
            $global:sizes = @{ 'C:' = @{ 'C:\Users' = 50.5GB }; 'D:' = @{ 'D:\Videos' = 21GB; 'D:\Videos\2026' = 12GB } }
            $r = Invoke-StepBody $step @{ Settings = (New-TestSettings); LogRoot = $logs }
            $r.Note | Should -Be "grew: D:\Videos\2026 +$(Format-Size 11GB)"
            $saved = Get-Content -LiteralPath (Join-Path $logs 'state\folder-growth.json') -Raw | ConvertFrom-Json
            @($saved.Grown)[0].Path | Should -Be 'D:\Videos\2026'
            @($saved.Grown)[0].GB | Should -Be 11
        }
        It 'says when nothing grew much' {
            (Invoke-StepBody $step @{ Settings = (New-TestSettings); LogRoot = $logs }).Note | Should -Be 'no folder grew much'
        }
    }
}

Describe 'Windows status' {
    BeforeAll {
        $step = Get-TestStep 'Windows status'
        Mock Get-CimInstance { [pscustomobject]@{ LastBootUpTime = (Get-Date).AddDays(-20) } } -ParameterFilter { $ClassName -eq 'Win32_OperatingSystem' }
        Mock Get-CimInstance { [pscustomobject]@{ LicenseStatus = 1 } } -ParameterFilter { $ClassName -eq 'SoftwareLicensingProduct' }
        Mock Get-WinEvent { [pscustomobject]@{ Id = 1001 } } -ParameterFilter { $FilterHashtable.Id -eq 1001 }
        Mock Get-WinEvent { } -ParameterFilter { $FilterHashtable.Id -ne 1001 }
        Mock Get-ItemProperty { [pscustomobject]@{ HiberbootEnabled = 1; CurrentBuild = '26100'; DisplayVersion = '24H2'; EditionID = 'Core' } }
        Mock Test-Path { $false }   # not an Insider build; no earlier run of this step
        Mock Get-RestartPendingReasons { }
        Mock Get-WindowsUpdateHistory { }
        $r = Invoke-StepBody $step @{ Settings = (New-TestSettings); LogRoot = (Join-Path $TestTemp 'status-logs') }
    }
    It 'says what is waiting for a restart, and warns about updates that keep failing' {
        Mock Get-RestartPendingReasons { 'Windows Update installed updates that finish on restart' }
        Mock Test-RestartPending { $true }
        $old = (Get-Date).AddDays(-10)
        Mock Get-WindowsUpdateHistory {
            [pscustomobject]@{ Date = $old.AddDays(1); Title = '2026-11 Cumulative Update (KB5050001)'; ResultCode = 4; HResult = -2146498530 }
            [pscustomobject]@{ Date = $old; Title = '2026-11 Cumulative Update (KB5050001)'; ResultCode = 4; HResult = -2146498530 }
        }
        $r2 = Invoke-StepBody $step @{ Settings = (New-TestSettings); LogRoot = (Join-Path $TestTemp 'status-logs-2') }
        $r2.Output | Should -Contain '  - Windows Update installed updates that finish on restart'
        @($r2.Output -like 'WARNING: Windows Update failed to install 2026-11 Cumulative Update (KB5050001) 2 times*error 0x800F081E*catalog.update.microsoft.com/Search.aspx?q=KB5050001*') | Should -HaveCount 1
        $r2.Note | Should -BeLike '*, restart pending, 1 update(s) keep failing'
    }
    It 'warns about a long time without a restart, mentioning Fast Startup' {
        $r.Output | Should -Contain "WARNING: Windows hasn't restarted in 20 days. Shutting down does not count with Fast Startup on - use Restart."
    }
    It 'warns about blue screens' { $r.Output | Where-Object { $_ -like 'WARNING: 1 blue screen*' } | Should -Not -BeNullOrEmpty }
    It 'notes activation and the support end date' {
        $r.Note | Should -Be 'up 20 days, 1 blue screens, 0 app crashes since last run, activated, Windows 11 24H2 supported until 2026-10-13'
    }
    It "doesn't chart the first time's 30 days of crashes" { $r.Trends.Count | Should -Be 0 }
    It 'records crashes since the last run and the startup time, naming what slowed it' {
        Mock Get-StepLastDone { (Get-Date).AddDays(-1) }
        $boot = [pscustomobject]@{ TimeCreated = Get-Date } |
            Add-Member -MemberType ScriptMethod -Name ToXml -Value { '<Event><EventData><Data Name="BootTime">31500</Data></EventData></Event>' } -PassThru
        $slow = [pscustomobject]@{ } |
            Add-Member -MemberType ScriptMethod -Name ToXml -Value { '<Event><EventData><Data Name="TotalTime">8200</Data><Data Name="FriendlyName">Steam</Data></EventData></Event>' } -PassThru
        Mock Get-WinEvent { $boot } -ParameterFilter { $FilterHashtable.Id -eq 100 }
        Mock Get-WinEvent { $slow } -ParameterFilter { $FilterHashtable.Id -contains 101 }
        $r2 = Invoke-StepBody $step @{ Settings = (New-TestSettings); LogRoot = (Join-Path $TestTemp 'status-logs') }
        $r2.Trends['Blue screens|'] | Should -Be 1
        $r2.Trends['App crashes|'] | Should -Be 0
        $r2.Trends['Startup seconds|'] | Should -Be 32
        $r2.Output | Should -Contain ('  {0,5:N1} s  Steam' -f 8.2)
        $r2.Note | Should -BeLike '*, started in 32 s, *'
    }
}

Describe 'Disk and battery health' {
    It 'warns about a worn-out, unhealthy drive' {
        Mock Get-CimInstance { }
        # Pester can't mock the storage cmdlets in Windows PowerShell, so stand-ins take their place for this test.
        function global:Get-PhysicalDisk { [pscustomobject]@{ FriendlyName = 'Old SSD'; HealthStatus = 'Warning'; DeviceId = '0' } }
        function global:Get-StorageReliabilityCounter { param([Parameter(ValueFromPipeline = $true)]$Disk) process { [pscustomobject]@{ Wear = 85; Temperature = 40; ReadErrorsUncorrected = 0 } } }
        try { $r = Invoke-StepBody (Get-TestStep 'Disk and battery health') }
        finally { Remove-Item function:global:Get-PhysicalDisk, function:global:Get-StorageReliabilityCounter }
        $r.Output | Should -Contain 'WARNING: Old SSD reports its health as Warning - back up its data.'
        $r.Output | Should -Contain 'WARNING: Old SSD is 85% worn out - plan to replace it.'
        $r.Note | Should -Be 'Old SSD needs attention'
        $r.Trends['Drive wear %|Old SSD'] | Should -Be 85
        $r.Trends['Drive temperature C|Old SSD'] | Should -Be 40
    }
}

Describe 'Startup apps' {
    BeforeAll {
        $step = Get-TestStep 'Startup apps'
        $logs = Join-Path $TestTemp 'startup-logs'
        function New-App([string]$Name, [bool]$Enabled = $true) { @{ Key = "Run (you)|$Name"; Name = $Name; Where = 'Run (you)'; Command = "$Name.exe"; Enabled = $Enabled } }
    }
    It 'lists them the first time, without warnings' {
        Mock Get-StartupApps { New-App 'Steam'; New-App 'OneDrive' $false }
        $r = Invoke-StepBody $step @{ LogRoot = $logs }
        $r.Note | Should -Be '1 start with Windows'
        @($r.Output -like 'WARNING*').Count | Should -Be 0
    }
    It 'warns about anything new since the last run' {
        Mock Get-StartupApps { New-App 'Steam'; New-App 'OneDrive' $false; New-App 'Updater' }
        $r = Invoke-StepBody $step @{ LogRoot = $logs }
        $r.Output | Should -Contain 'WARNING: New at startup: Updater (Run (you)): Updater.exe - its file was not found'
        $r.Note | Should -Be '2 start with Windows, 1 new: Updater'
    }
    It 'names a new, validly signed one with its signer, without a warning' {
        Mock Get-StartupApps { New-App 'Steam'; New-App 'OneDrive' $false; New-App 'Updater'; New-App 'Amd' }
        Mock Get-CommandSigner { @{ File = 'C:\Amd.exe'; Signer = 'AMD Inc.'; Status = 'Valid' } }
        $r = Invoke-StepBody $step @{ LogRoot = $logs }
        @($r.Output -like 'WARNING*').Count | Should -Be 0
        $r.Output | Should -Contain 'New at startup: Amd (Run (you)): Amd.exe - signed by AMD Inc.'
        $r.Note | Should -Be '3 start with Windows, 1 new: Amd (AMD Inc.)'
    }
    It "doesn't point out an app that updated itself, but warns about any other change" {
        function global:New-OneDriveTask([string]$Cmd) { @{ Key = 'Task|\OneDrive-S-1-5-21-1-2-3-1001'; Name = 'OneDrive-S-1-5-21-1-2-3-1001'; Where = 'Scheduled task'; Command = $Cmd; Enabled = $true } }
        Mock Get-CommandSigner { @{ File = 'x'; Signer = 'Microsoft Corporation'; Status = 'Valid' } }
        Mock Get-StartupApps { New-OneDriveTask 'C:\OneDrive\26.1.0.1\OneDriveLauncher.exe'; New-App 'Steam' }
        $null = Invoke-StepBody $step @{ LogRoot = $logs }
        Mock Get-StartupApps { New-OneDriveTask 'C:\OneDrive\26.2.0.7\OneDriveLauncher.exe'; New-App 'Steam' }
        $r = Invoke-StepBody $step @{ LogRoot = $logs }
        $r.Output | Should -Contain 'Updated itself: OneDrive now runs C:\OneDrive\26.2.0.7\OneDriveLauncher.exe - signed by Microsoft Corporation'
        $r.Note | Should -Be '2 start with Windows'

        Mock Get-CommandSigner { @{ File = $null; Signer = $null; Status = 'NotFound' } }
        Mock Get-StartupApps { New-OneDriveTask 'C:\Temp\evil.exe'; New-App 'Steam' }
        $r = Invoke-StepBody $step @{ LogRoot = $logs }
        $r.Output | Should -Contain 'WARNING: Changed at startup: OneDrive (Scheduled task) now runs: C:\Temp\evil.exe (was: C:\OneDrive\26.2.0.7\OneDriveLauncher.exe) - its file was not found'
        $r.Note | Should -Be '2 start with Windows, changed: OneDrive'
    }
}

Describe 'Security status' {
    BeforeAll {
        $step = Get-TestStep 'Security status'
        $logs = Join-Path $TestTemp 'security-logs'
        Mock Get-CimInstance { }
        Mock Get-ItemProperty { }
        # Pester can't mock these cmdlets in Windows PowerShell, so stand-ins take their place.
        function global:Get-MpComputerStatus { [pscustomobject]@{ AntivirusEnabled = $true; RealTimeProtectionEnabled = $true; IsTamperProtected = $false } }
        function global:Get-NetFirewallProfile { }
        function global:Get-SmbServerConfiguration { [pscustomobject]@{ EnableSMB1Protocol = $true } }
        function global:Confirm-SecureBootUEFI { $true }
        function global:Get-BitLockerVolume { [pscustomobject]@{ ProtectionStatus = 'On' } }
        function global:Get-LocalUser { [pscustomobject]@{ SID = 'S-1-5-21-1-2-3-501'; Enabled = $true } }
        $global:admins = @('PC\me')
        Mock Get-AdminAccounts { $global:admins }
        Mock Get-UnsignedDrivers { }
    }
    AfterAll {
        Remove-Item function:global:Get-MpComputerStatus, function:global:Get-NetFirewallProfile, function:global:Get-SmbServerConfiguration,
            function:global:Confirm-SecureBootUEFI, function:global:Get-BitLockerVolume, function:global:Get-LocalUser -ErrorAction SilentlyContinue
        Remove-Variable admins -Scope Global -ErrorAction SilentlyContinue
    }
    It 'warns about tamper protection, the Guest account and SMBv1' {
        $r = Invoke-StepBody $step @{ LogRoot = $logs }
        $r.Output | Should -Contain 'WARNING: Microsoft Defender tamper protection is off (Windows Security > Virus & threat protection settings).'
        $r.Output | Should -Contain 'WARNING: The Guest account is switched on.'
        $r.Output | Where-Object { $_ -like 'WARNING: SMBv1*' } | Should -Not -BeNullOrEmpty
        $r.Note | Should -BeLike '*Guest account: ON, SMBv1: ON, admins: 1'
    }
    It "says nothing about Defender's own protection while another antivirus is in charge" {
        Mock Get-CimInstance { [pscustomobject]@{ displayName = 'Other AV'; productState = 0x041000 } } -ParameterFilter { $ClassName -eq 'AntiVirusProduct' }
        $was = ${function:global:Get-MpComputerStatus}
        try {
            foreach ($mode in 'SxS Passive Mode', 'Passive Mode', 'EDR Block Mode', 'Normal') {
                $global:mpMode = $mode
                function global:Get-MpComputerStatus { [pscustomobject]@{ AntivirusEnabled = $true; RealTimeProtectionEnabled = $false; IsTamperProtected = $false; AMRunningMode = $global:mpMode } }
                $r = Invoke-StepBody $step @{ LogRoot = $logs }
                $r.Note | Should -BeLike 'antivirus: Other AV*'
                @($r.Output -like 'WARNING: Microsoft Defender*').Count | Should -Be $(if ($mode -eq 'Normal') { 2 } else { 0 }) -Because $mode
            }
        } finally { Set-Item function:global:Get-MpComputerStatus $was; Remove-Variable mpMode -Scope Global -ErrorAction SilentlyContinue }
    }
    It 'warns about a new administrator and a new unsigned driver' {
        $global:admins = @('PC\me', 'PC\helper')
        Mock Get-UnsignedDrivers { 'Odd device (Nobody)' }
        $r = Invoke-StepBody $step @{ LogRoot = $logs }
        $r.Output | Should -Contain 'WARNING: New administrator account: PC\helper'
        $r.Output | Should -Contain 'WARNING: New unsigned driver: Odd device (Nobody)'
    }
}

Describe 'Old driver versions' {
    BeforeAll {
        $step = Get-TestStep 'Old driver versions'
        Mock Get-WindowsDriver { [pscustomobject]@{ Driver = 'oem1.inf' } }
        Mock Get-DriverStamp { 'same' }
        Mock Select-OldDrivers {
            [pscustomobject]@{ Published = 'oem1.inf'; Name = 'amd.inf'; Version = '31.0'; Class = 'Display'; Provider = 'AMD'; Bytes = 2GB }
            [pscustomobject]@{ Published = 'oem2.inf'; Name = 'net.inf'; Version = '1.0'; Class = 'Net'; Provider = 'Intel'; Bytes = 1GB }
        }
        Mock Remove-DriverPackage { if ($Published -eq 'oem2.inf') { 'in use' } }
    }
    It 'lists them, removing nothing, without RemoveOldDrivers' {
        (Invoke-StepBody $step @{ Settings = (New-TestSettings @{ RemoveOldDrivers = $false }) }).Note | Should -Be "2 old driver version(s), $(Format-Size 3GB)"
        Should -Invoke Remove-DriverPackage -Times 0 -Exactly
    }
    It 'removes them with RemoveOldDrivers, keeping those in use' {
        (Invoke-StepBody $step @{ Settings = (New-TestSettings @{ RemoveOldDrivers = $true }) }).Note | Should -Be "removed 1 old driver version(s), freed $(Format-Size 2GB); 1 still in use"
        Should -Invoke Get-WindowsDriver -Times 1 -Exactly   # what gets removed comes from Windows, not from the kept list
    }
    It 'uses the list of drivers from before while no driver changed' {
        $vars = @{ Settings = (New-TestSettings @{ RemoveOldDrivers = $false }); LogRoot = (Join-Path $TestTemp 'old-drivers') }
        [void](Invoke-StepBody $step $vars); [void](Invoke-StepBody $step $vars)
        Should -Invoke Get-WindowsDriver -Times 1 -Exactly
        Mock Get-DriverStamp { 'other' }
        [void](Invoke-StepBody $step $vars)
        Should -Invoke Get-WindowsDriver -Times 2 -Exactly
    }
}

Describe 'The list of drivers' {
    It 'sees a driver that was added, changed or removed' {
        $inf = Join-Path $TestTemp 'inf'
        New-Item -ItemType Directory -Force -Path $inf | Out-Null
        Set-Content "$inf\oem1.inf" 'a'; Set-Content "$inf\net.inf" 'Windows has it itself'
        $was = Get-DriverStamp $inf
        Get-DriverStamp $inf | Should -Be $was
        Set-Content "$inf\oem2.inf" 'b'; Get-DriverStamp $inf | Should -Not -Be $was
        Remove-Item "$inf\oem2.inf"; Get-DriverStamp $inf | Should -Be $was
        Set-Content "$inf\oem1.inf" 'changed'; Get-DriverStamp $inf | Should -Not -Be $was
    }
}

Describe 'Disk cleanup' {
    BeforeAll {
        $junk = Join-Path $TestTemp 'junk'; $logs = Join-Path $TestTemp 'junk-logs'
        New-Item -ItemType Directory -Force $junk | Out-Null
        foreach ($n in 'old', 'new') { [IO.File]::WriteAllBytes("$junk\$n.tmp", (New-Object byte[] 2MB)) }
        [IO.File]::SetCreationTime("$junk\old.tmp", (Get-Date).AddDays(-30)); [IO.File]::SetLastWriteTime("$junk\old.tmp", (Get-Date).AddDays(-30))
        # Only that folder; nothing else of this PC.
        Mock Get-CleanupPaths { [ordered]@{ 'Temp files' = @($junk) } }
        Mock Get-Command { } -ParameterFilter { "$Name" -eq 'Delete-DeliveryOptimizationCache' }
        Mock Test-RestartPending { $true }
        $vars = @{ Settings = (New-TestSettings @{ TempFileAgeDays = 7; RecycleBinAgeDays = 0; ClearPackageCaches = $false }); LogRoot = $logs }
    }
    It 'deletes what is old, and keeps one record of it from the start to the end' {
        if ("$(@((Get-CleanupPaths).Values | ForEach-Object { $_ }) -join '|')" -ne $junk -or (Get-Command Delete-DeliveryOptimizationCache) -or -not (Test-RestartPending)) { throw 'This would clean the PC itself.' }
        Mock Save-CleanupRecord { $global:summaries += $Summary; Write-FileSafely "$logs\record.txt" @(Format-CleanupRecord $Items $Summary); "$logs\record.txt" }
        New-Item -ItemType Directory -Force $logs | Out-Null
        $global:summaries = @()
        try {
            $r = Invoke-StepBody (Get-TestStep 'Disk cleanup') $vars
            $global:summaries[0] | Should -BeLike 'Not finished*'   # before anything goes
            $global:summaries[-1] | Should -BeLike 'Freed about *'
        } finally { Remove-Variable summaries -Scope Global }
        $r.Output | Should -Contain "Removed $(Format-Size 2MB) of temp files older than 7 days."
        $r.Note | Should -BeLike 'freed about *'
        Test-Path -LiteralPath "$junk\old.tmp" | Should -BeFalse
        Test-Path -LiteralPath "$junk\new.tmp" | Should -BeTrue
        $text = @(Get-Content -LiteralPath "$logs\record.txt")
        $text | Should -Contain "Temp files: 1 item(s), $(Format-Size 2MB)"
        $text[-1] | Should -BeLike '*\junk\old.tmp'
    }
}

Describe 'Duplicate files' {
    BeforeAll {
        $step = Get-TestStep 'Duplicate files'
        $logs = Join-Path $TestTemp 'dupe-logs'
        Mock Get-CimInstance { [pscustomobject]@{ DeviceID = 'C:'; Size = 100GB } } -ParameterFilter { $ClassName -eq 'Win32_LogicalDisk' }
        Mock Get-LargeFiles { }
        Mock Find-DuplicateFiles { [pscustomobject]@{ Bytes = 1GB; Count = 3; Wasted = 2GB; Paths = @('C:\a', 'C:\b', 'C:\c') } }
    }
    It 'lists the files stored more than once, then waits DuplicateFilesEveryDays' {
        $vars = @{ Settings = (New-TestSettings @{ DuplicateFilesEveryDays = 7 }); LogRoot = $logs }
        $r = Invoke-StepBody $step $vars
        $r.Note | Should -Be "1 file(s) stored more than once, $(Format-Size 2GB) in extra copies"
        $r.Output | Should -Contain '      C:\b'
        (Invoke-StepBody $step $vars).Note | Should -BeLike 'not due until *'
    }
}

Describe 'Backups' {
    It 'warns when nothing backs up the files' {
        Mock Get-BackupState { @{ OneDriveFolders = @(); FileHistory = $false; SystemImage = $null } }
        $r = Invoke-StepBody (Get-TestStep 'Backups') @{ Settings = (New-TestSettings @{}) }
        $r.Note | Should -Be 'no backups found'
        @($r.Output -like 'WARNING: No backup of your files was found*').Count | Should -Be 1
    }
    It 'sums up what backs them up' {
        Mock Get-BackupState { @{ OneDriveFolders = @('Desktop', 'Documents'); FileHistory = $true; SystemImage = $null } }
        $r = Invoke-StepBody (Get-TestStep 'Backups') @{ Settings = (New-TestSettings @{}) }
        $r.Note | Should -Be 'OneDrive: Desktop, Documents, File History on'
        @($r.Output -like 'WARNING*').Count | Should -Be 0
    }
}

Describe 'Optional updates' {
    It 'lists what Windows Update has waiting' {
        Mock Get-WaitingUpdates {
            [pscustomobject]@{ Title = 'AMD - Display - 32.0'; Kind = 'driver'; Optional = $true; Bytes = 900MB }
            [pscustomobject]@{ Title = '2026-12 Preview update'; Kind = 'software'; Optional = $true; Bytes = 300MB }
            [pscustomobject]@{ Title = 'Defender update'; Kind = 'software'; Optional = $false; Bytes = 1MB }
        }
        $r = Invoke-StepBody (Get-TestStep 'Optional updates') @{ Settings = (New-TestSettings @{}) }
        $r.Note | Should -Be '3 waiting (1 driver(s), 2 optional)'
        @($r.Output -like '*AMD - Display - 32.0 (optional)').Count | Should -Be 1
    }
    It 'says when none are waiting' {
        Mock Get-WaitingUpdates { }
        (Invoke-StepBody (Get-TestStep 'Optional updates') @{ Settings = (New-TestSettings @{}) }).Note | Should -Be 'none waiting'
    }
    Context "with the Windows Update step's list" {
        BeforeAll {
            $step = Get-TestStep 'Optional updates'
            $vars = @{ Settings = (New-TestSettings @{}); LogRoot = (Join-Path $TestTemp 'optional'); Results = @{ 'Windows Update' = 'OK' } }
            Mock Find-WindowsUpdates { @{ Updates = @([pscustomobject]@{ Title = 'Found now'; Kind = 'software'; Optional = $true; Bytes = 1MB; Restart = $false }) } }
        }
        BeforeEach {
            Mock Get-DriverStamp { 'same' }
            Mock Get-WindowsUpdateHistory { }
            $LogRoot = $vars.LogRoot
            Save-WaitingUpdates @{ When = [datetime]::UtcNow; Drivers = Get-DriverStamp } @([pscustomobject]@{ Title = 'Kept'; Kind = 'driver'; Optional = $true; Bytes = 2MB; Restart = $false })
        }
        It 'reads it instead of looking again, also when it is empty' {
            $r = Invoke-StepBody $step $vars
            $r.Note | Should -Be '1 waiting (1 driver(s), 1 optional)'
            @($r.Output -like '*Kept (optional)') | Should -HaveCount 1
            Save-WaitingUpdates @{ When = [datetime]::UtcNow; Drivers = Get-DriverStamp } @()
            (Invoke-StepBody $step $vars).Note | Should -Be 'none waiting'
            Should -Invoke Find-WindowsUpdates -Times 0 -Exactly
        }
        It 'looks itself when <Why>' -ForEach @(
            @{ Why = 'there is no list'; Do = { Clear-WaitingUpdates } }
            @{ Why = 'the list is from another run'; Do = { $vars = $vars.Clone(); $vars.Results = @{} } }
            @{ Why = 'a driver was installed since'; Do = { Mock Get-DriverStamp { 'other' } } }
            @{ Why = 'an update was installed since'; Do = { Mock Get-WindowsUpdateHistory { [pscustomobject]@{ Date = (Get-Date).AddMinutes(1); Title = 'Update A'; ResultCode = 2; Store = $false } } } }
        ) {
            . $Do
            @((Invoke-StepBody $step $vars).Output -like '*Found now*') | Should -HaveCount 1
        }
        It "doesn't mind Store apps and virus definitions installed since" {
            Mock Get-WindowsUpdateHistory {
                [pscustomobject]@{ Date = (Get-Date).AddMinutes(1); Title = 'Photos'; ResultCode = 2; Store = $true }
                [pscustomobject]@{ Date = (Get-Date).AddMinutes(1); Title = 'Definitions - KB2267602'; ResultCode = 2; Store = $false }
                [pscustomobject]@{ Date = (Get-Date).AddMinutes(-9); Title = 'Update A'; ResultCode = 2; Store = $false }
            }
            [void](Invoke-StepBody $step $vars)
            Should -Invoke Find-WindowsUpdates -Times 0 -Exactly
        }
    }
}

Describe 'Defender scan' {
    BeforeAll {
        $step = Get-TestStep 'Defender scan'
        Mock Start-MpScan { }
        Mock Get-MpThreat { [pscustomobject]@{ ThreatID = 7; ThreatName = 'Trojan:Win32/Test' } }
    }
    It 'runs a quick scan and says what it found' {
        Mock Get-MpComputerStatus { [pscustomobject]@{ AntivirusEnabled = $true; AMRunningMode = 'Normal' } }
        Mock Get-MpThreatDetection { [pscustomobject]@{ ThreatID = 7; InitialDetectionTime = (Get-Date); Resources = @('file:_C:\x.exe'); ActionSuccess = $true } }
        $vars = @{ Settings = (New-TestSettings @{ DefenderScanEveryDays = 7 }); LogRoot = (Join-Path $TestTemp 'scan-logs') }
        $r = Invoke-StepBody $step $vars
        $r.Note | Should -Be 'quick scan found 1 threat(s)'
        $r.Output | Should -Contain 'WARNING: Defender found Trojan:Win32/Test in file:_C:\x.exe - dealt with.'
        Should -Invoke Start-MpScan -Times 1 -Exactly
        (Invoke-StepBody $step $vars).Note | Should -BeLike 'not due until *'
    }
    It 'leaves it to another antivirus' {
        Mock Get-MpComputerStatus { [pscustomobject]@{ AntivirusEnabled = $true; AMRunningMode = 'Passive Mode' } }
        $vars = @{ Settings = (New-TestSettings @{ DefenderScanEveryDays = 7 }); LogRoot = (Join-Path $TestTemp 'scan-logs-2') }
        (Invoke-StepBody $step $vars).Note | Should -BeLike "Defender isn't the antivirus in charge (Passive Mode)*"
        Should -Invoke Start-MpScan -Times 0 -Exactly
    }
}

Describe 'Scheduled tasks and services' {
    BeforeAll {
        $step = Get-TestStep 'Scheduled tasks and services'
        $vars = @{ Settings = (New-TestSettings @{}); LogRoot = (Join-Path $TestTemp 'tasks-logs') }
        Mock Get-ServiceList { [pscustomobject]@{ Key = 'Spooler'; Name = 'Print Spooler'; Command = 'spoolsv.exe'; StartMode = 'Auto' } }
    }
    It 'lists them the first time, without warnings' {
        Mock Get-OtherScheduledTasks { [pscustomobject]@{ Key = '\Steam'; Name = 'Steam'; Command = 'steam.exe'; Enabled = $true } }
        $r = Invoke-StepBody $step $vars
        $r.Note | Should -Be "1 task(s) outside Windows' own, 1 services"
        @($r.Output -like 'WARNING*').Count | Should -Be 0
    }
    It 'warns about new ones' {
        Mock Get-OtherScheduledTasks {
            [pscustomobject]@{ Key = '\Steam'; Name = 'Steam'; Command = 'steam.exe'; Enabled = $true }
            [pscustomobject]@{ Key = '\Updater'; Name = 'Updater'; Command = 'C:\Temp\u.exe'; Enabled = $true }
        }
        Mock Get-ServiceList {
            [pscustomobject]@{ Key = 'Spooler'; Name = 'Print Spooler'; Command = 'spoolsv.exe'; StartMode = 'Auto' }
            [pscustomobject]@{ Key = 'XSvc'; Name = 'X Helper'; Command = 'C:\x\x.exe'; StartMode = 'Auto' }
        }
        $r = Invoke-StepBody $step $vars
        $r.Output | Should -Contain 'WARNING: New scheduled task: Updater: C:\Temp\u.exe - its file was not found'
        $r.Output | Should -Contain 'WARNING: New service: X Helper (Auto): C:\x\x.exe - its file was not found'
        $r.Note | Should -Be "2 task(s) outside Windows' own, 2 services; new task(s): Updater; new service(s): X Helper"
    }
    It 'names new, validly signed ones with their signer, without a warning' {
        Mock Get-OtherScheduledTasks {
            [pscustomobject]@{ Key = '\Steam'; Name = 'Steam'; Command = 'steam.exe'; Enabled = $true }
            [pscustomobject]@{ Key = '\Updater'; Name = 'Updater'; Command = 'C:\Temp\u.exe'; Enabled = $true }
            [pscustomobject]@{ Key = '\AMD Install'; Name = 'AMD Install'; Command = '"C:\AMD\i.exe" -Auto'; Enabled = $true }
        }
        Mock Get-CommandSigner { @{ File = 'C:\AMD\i.exe'; Signer = 'AMD Inc.'; Status = 'Valid' } }
        $r = Invoke-StepBody $step $vars
        @($r.Output -like 'WARNING*').Count | Should -Be 0
        $r.Output | Should -Contain 'New scheduled task: AMD Install: "C:\AMD\i.exe" -Auto - signed by AMD Inc.'
        $r.Note | Should -BeLike '*; new task(s): AMD Install (AMD Inc.)'
    }
}

Describe 'Hosts file and DNS' {
    BeforeAll {
        $step = Get-TestStep 'Hosts file and DNS'
        $vars = @{ Settings = (New-TestSettings @{}); LogRoot = (Join-Path $TestTemp 'net-logs') }
    }
    It 'notes them the first time, then warns about changes' {
        Mock Get-NetworkRedirects { @{ Hosts = @('127.0.0.1 a.test'); Dns = @('Wi-Fi: 192.168.1.1'); Proxy = '' } }
        $r = Invoke-StepBody $step $vars
        $r.Note | Should -Be '1 hosts entry, proxy: none'
        @($r.Output -like 'WARNING*').Count | Should -Be 0
        Mock Get-NetworkRedirects { @{ Hosts = @('127.0.0.1 a.test', '6.6.6.6 bank.example'); Dns = @('Wi-Fi: 192.168.1.1'); Proxy = '' } }
        $r = Invoke-StepBody $step $vars
        $r.Output | Should -Contain 'WARNING: New in the hosts file: 6.6.6.6 bank.example'
        $r.Note | Should -Be '2 hosts entries, proxy: none; 1 change(s)'
    }
}

Describe 'Windows features' {
    It 'lists the unneeded ones that are on, with how to turn them off' {
        Mock Get-WindowsOptionalFeature { [pscustomobject]@{ FeatureName = 'TelnetClient'; State = 'Enabled' }; [pscustomobject]@{ FeatureName = 'TFTP'; State = 'Disabled' } }
        $r = Invoke-StepBody (Get-TestStep 'Windows features') @{ Settings = (New-TestSettings @{}) }
        $r.Note | Should -Be '1 probably unneeded: Telnet client'
        $r.Output | Should -Contain '      Disable-WindowsOptionalFeature -Online -FeatureName TelnetClient'
    }
}

Describe 'Leftovers of uninstalled apps' {
    It 'lists the big folders uninstalled apps left' {
        Mock Get-UninstalledPrograms { [pscustomobject]@{ Name = 'FreeCAD 1.1.4' } }
        Mock Select-LeftoverFolders { [pscustomobject]@{ Path = 'C:\AppData\FreeCAD'; App = 'FreeCAD 1.1.4' }; [pscustomobject]@{ Path = 'C:\AppData\FreeCAD2'; App = 'FreeCAD 1.1.4' } }
        Mock Get-AppDataFolders { }
        Mock Get-FolderBytes { if ($Path -like '*2') { 1MB } else { 300MB } }
        $r = Invoke-StepBody (Get-TestStep 'Leftovers of uninstalled apps') @{ Settings = (New-TestSettings @{ LeftoversMinMB = 50 }); LogRoot = $TestTemp }
        $r.Note | Should -Be "1 folder(s) left by uninstalled apps, $(Format-Size 300MB)"
    }
}

Describe 'Browser extensions' {
    BeforeAll {
        $step = Get-TestStep 'Browser extensions'
        $vars = @{ Settings = (New-TestSettings @{}); LogRoot = (Join-Path $TestTemp 'ext-logs') }
    }
    It 'lists them the first time, then warns about new ones' {
        Mock Get-BrowserExtensions { [pscustomobject]@{ Browser = 'Edge'; Profile = 'Default'; Id = 'u'; Name = 'uBlock Origin'; Version = '1'; Key = 'Edge|Default|u' } }
        $r = Invoke-StepBody $step $vars
        $r.Note | Should -Be '1 extension(s)'
        $r.Output | Should -Contain 'Edge (Default):'
        Mock Get-BrowserExtensions {
            [pscustomobject]@{ Browser = 'Edge'; Profile = 'Default'; Id = 'u'; Name = 'uBlock Origin'; Version = '1'; Key = 'Edge|Default|u' }
            [pscustomobject]@{ Browser = 'Chrome'; Profile = 'Default'; Id = 'x'; Name = 'Coupons'; Version = '2'; Key = 'Chrome|Default|x' }
        }
        $r = Invoke-StepBody $step $vars
        $r.Output | Should -Contain "WARNING: New extension in Chrome (Default): Coupons 2 - remove it if you didn't add it."
        $r.Note | Should -Be '2 extension(s), 1 new: Coupons'
    }
}

Describe 'Network' {
    It 'sums up the connection' {
        Mock Get-NetAdapter { [pscustomobject]@{ Name = 'Ethernet'; Status = 'Up'; MediaType = '802.3'; ReceiveLinkSpeed = 1e9 } }
        Mock netsh { 'There is no wireless interface on the system.' }
        Mock Get-WinEvent { }
        Mock Get-NetRoute { [pscustomobject]@{ NextHop = '192.168.1.1'; RouteMetric = 0 } }
        Mock Get-PingStats { @{ Target = $Target; Sent = 10; Lost = 0; AvgMs = 12 } }
        $r = Invoke-StepBody (Get-TestStep 'Network') @{ Settings = (New-TestSettings @{}); LogRoot = (Join-Path $TestTemp 'net2-logs') }
        $r.Note | Should -Be 'wired 1 Gbps, ping 12 ms'
        @($r.Output -like 'WARNING*').Count | Should -Be 0
    }
}

Describe 'Temperatures' {
    It 'warns when the processor was slowed down' {
        Mock Get-CimInstance { [pscustomobject]@{ InstanceName = 'ACPI\ThermalZone\TZ00_0'; CurrentTemperature = 3332 } } -ParameterFilter { $ClassName -eq 'MSAcpi_ThermalZoneTemperature' }
        Mock Get-PhysicalDisk { }
        Mock Get-WinEvent { 1, 2 }
        $r = Invoke-StepBody (Get-TestStep 'Temperatures') @{ Settings = (New-TestSettings @{}); LogRoot = (Join-Path $TestTemp 'temp-logs') }
        $r.Note | Should -Be 'hottest 60 C, slowed down 2 time(s)'
        @($r.Output -like 'WARNING: The firmware slowed*').Count | Should -Be 1
    }
}

Describe 'Sleep and wake' {
    It 'lists what woke the PC, and warns about night wake-ups that are not its own' {
        Mock Get-WakeEvents {
            foreach ($d in 1..3) { [pscustomobject]@{ Time = (Get-Date "2026-12-0$d 02:00"); Source = 'Device -Mouse' } }
            [pscustomobject]@{ Time = (Get-Date '2026-12-03 03:00'); Source = "Timer - 'Update Windows (update-windows)'" }
        }
        Mock powercfg { }
        $r = Invoke-StepBody (Get-TestStep 'Sleep and wake') @{ Settings = (New-TestSettings @{}); LogRoot = (Join-Path $TestTemp 'sleep-logs') }
        $r.Output | Should -Contain 'WARNING: Device -Mouse woke the PC 3 times at night since the last run.'
        $r.Note | Should -Be '4 wake-up(s), 3 at night, 0 device(s) can wake it'
    }
    It "doesn't take 'there are none' in another language for a wake timer" {
        Mock Get-WakeEvents { }
        Mock powercfg { if ($args -contains '/waketimers') { $global:timerLines } }
        try {
            $vars = @{ Settings = (New-TestSettings @{}); LogRoot = (Join-Path $TestTemp 'sleep-logs2') }
            $global:timerLines = 'Im System sind keine aktiven Zeitgeber zur Aktivierung vorhanden.'
            (Invoke-StepBody (Get-TestStep 'Sleep and wake') $vars).Output | Should -Not -Contain 'Wake timers:'
            $global:timerLines = 'Timer set by [SERVICE] \Device\svchost.exe (SystemEventsBroker) expires at 03:00:00.'
            (Invoke-StepBody (Get-TestStep 'Sleep and wake') $vars).Output | Should -Contain 'Wake timers:'
        } finally { Remove-Variable timerLines -Scope Global -ErrorAction SilentlyContinue }
    }
}

Describe 'Certificates and passwords' {
    It 'warns about expiring certificates' {
        Mock Get-PersonalCertificates { [pscustomobject]@{ Subject = 'CN=Me'; NotAfter = (Get-Date).AddDays(5); HasPrivateKey = $true; Store = 'yours' } }
        Mock Get-LocalUser { [pscustomobject]@{ PrincipalSource = 'MicrosoftAccount'; PasswordExpires = $null } }
        $r = Invoke-StepBody (Get-TestStep 'Certificates and passwords') @{ Settings = (New-TestSettings @{ CertificateWarnDays = 30 }) }
        @($r.Output -like 'WARNING: Expires * - a certificate of yours: CN=Me*').Count | Should -Be 1
        $r.Note | Should -Be '1 certificate(s) of yours, 1 expiring'
    }
}
