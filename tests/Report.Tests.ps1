# Run history, HTML reports and the before/after app lists (lib\Report.ps1).

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
}
AfterAll { Remove-TestFolder }

Describe 'Run history and reports' {
    BeforeAll {
        # Three earlier runs where both steps took 1 minute; now Ok takes 5 and Exit failed.
        New-Item -ItemType Directory -Force -Path $Run.LogRoot | Out-Null
        @(foreach ($d in 1..3) { foreach ($s in 'Ok', 'Exit') { [pscustomobject]@{ Run = "2026-01-0$d 10:00"; Step = $s; Status = 'OK'; Minutes = 1; Note = '' } } }) |
            Export-Csv -LiteralPath (Get-HistoryPath) -NoTypeInformation -Encoding UTF8
        $Run.Results['Ok'] = 'OK'; $Run.Minutes['Ok'] = 5; $Run.Notes['Ok'] = 'did a thing'
        $Run.Results['Exit'] = 'FAILED (exit code 3)'; $Run.Minutes['Exit'] = 1.5
        $Run.Output['Ok'] = @('hello', 'all good')
        $Run.Output['Exit'] = @('working', 'ERROR: disk <full>', 'bye')
        $Run.Skipped['Docker cleanup'] = 'docker is not installed'
        $Run.Settings.LogRetentionMonths = 1200
        Add-RunHistory
        $rows = @(Get-RunHistory)
        $usual = Get-UsualMinutes $rows
        $slow = @(Get-SlowSteps $usual)
        $changes = @([pscustomobject]@{ List = 'Programs'; Name = 'Firefox <x>'; Before = '133.0'; After = '134.0' })
        $report = Write-RunReport @{ Warnings = @('Running on battery & stuff'); Suggestions = @(@{ Name = 'Fake <tool>'; Note = 'n' })
                                     Restart = $true; RestartReasons = @('Windows Update installed updates <x>'); Slow = $slow; Usual = $usual; Changes = $changes
                                     Drives = @(@{ Drive = 'C:'; Label = ''; FreeGB = 40; SizeGB = 500 })
                                     DrivesBefore = @([pscustomobject]@{ Run = '2026-01-01 10:00'; Drive = 'C:'; FreeGB = '45.5'; SizeGB = '500' })
                                     Grown = @([pscustomobject]@{ Path = 'C:\Users\me\Downloads'; Bytes = 3GB })
                                     Measured = @([pscustomobject]@{ Measure = 'Startup seconds'; Item = ''; Value = '31' })
                                     TrendsBefore = @([pscustomobject]@{ Run = '2026-01-01 10:00'; Measure = 'Startup seconds'; Item = ''; Value = '25.5' })
                                     CleanupSizes = @([pscustomobject]@{ Name = 'Recycle Bin'; Bytes = 2GB; Freeable = 1GB }, [pscustomobject]@{ Name = 'Temp files'; Bytes = 300MB; Freeable = 0 }) }
        $html = Get-Content -LiteralPath $report -Raw
    }

    It 'history.csv gets one row per step' { $rows | Should -HaveCount 8 }
    It 'the usual time is the median of earlier successful runs' { $usual['Ok'] | Should -Be 1 }
    It 'a step taking much longer than usual is slow' {
        $slow | Should -HaveCount 1
        $slow[0].Step | Should -Be 'Ok'
    }
    It 'the report shows results, warnings and the restart' {
        $html | Should -Match 'Restart required</strong> to finish installing updates\.<ul><li>Windows Update installed updates &lt;x&gt;</li></ul>'
        $html | Should -Match 'battery &amp; stuff'
        $html | Should -Match 'FAILED \(exit code 3\)'
        $html | Should -Match '\(slow\)'
    }
    It 'the report starts with how it went, failed steps first and the OK ones folded away' {
        $html | Should -Match '<h1>1 step failed</h1>'
        $html | Should -Match '(?s)id="steps">.*<td class="fail"><svg [^>]*><use href="#i-fail"/></svg>Failed \(exit code 3\)</td>.*<details class="more"><summary>1 step OK, 1 slower than usual</summary>.*#out-0'
    }
    It 'every link to a section of the page has its section, and nothing is loaded from elsewhere' {
        foreach ($page in $html, (Get-Content -LiteralPath (Write-HistoryPage) -Raw)) {
            foreach ($m in [regex]::Matches($page, 'href="#([^"]+)"')) { $page | Should -Match "id=`"$([regex]::Escape($m.Groups[1].Value))`"" }
            $page | Should -Not -Match '(?i)<link|<img|<iframe|\ssrc=|@import|url\('
            $page | Should -Match '<meta name="viewport"'
        }
    }
    It 'the health card shows each area, as wide as its points, with what took points off' {
        $card = Get-HealthCard @{ Score = 84; Parts = @([pscustomobject]@{ Name = 'Security'; Points = 22; Of = 30; Why = 'warnings from <x>' }, [pscustomobject]@{ Name = 'Space'; Points = 20; Of = 20; Why = '' }) }
        $card | Should -Match '<div class="score warn">84</div>'
        $card | Should -Match 'grid-template-columns:30fr 20fr'
        $card | Should -Match '#i-warn"/></svg>Security</p><div class="sub">22 of 30<br>warnings from &lt;x&gt;</div>'
        $card | Should -Match '#i-ok"/></svg>Space</p><div class="sub">20 of 20</div>'
    }
    It 'the report shows what changed and suggestions, escaped' {
        $html | Should -Match 'What changed \(1\)'
        $html | Should -Match 'Firefox &lt;x&gt;</td><td>133\.0</td><td>134\.0</td><td></td>'
        $html | Should -Match 'Fake &lt;tool&gt;'
    }
    It 'the report has a bar of links to its sections' {
        $html | Should -Match '(?s)<nav class="top">.*href="#steps">Steps</a>.*href="#changes">.*href="#output">.*href="#measurements">.*href="#disk">.*href="#skipped">.*href="#suggestions">.*href="#details">.*History\.html">All runs</a></nav>'
    }
    It 'the report says what got worse since the last run' {
        $html | Should -Match 'class="box red"><svg [^>]*><use href="#i-fail"/></svg><div><strong>Since the last run</strong> \(2026-01-03 10:00\): worse: Exit <span class="fail">'
    }
    It "the report shows each step's output, open when it failed, with the lines to look at" {
        $html | Should -Match '<td><a href="#out-1">Exit</a></td>'
        $html | Should -Match '(?s)<details id="out-0"><summary>.*all good</pre></details>'
        $html | Should -Match '(?s)<details id="out-1" open>.*1 to look at.*<pre class="look">ERROR: disk &lt;full&gt;</pre>'
    }
    It 'the report shows the measurements, the disk space and the steps that did not run' {
        $html | Should -Match '<td>Startup seconds</td><td></td><td class="num">31</td><td class="num">25.5</td><td class="num">\+5.5</td>'
        $html | Should -Match '<td>C:</td><td class="num fail">40</td><td class="num">500</td><td class="num">8</td><td class="num" title="since 2026-01-01 10:00">-5.5</td>'
        $html | Should -Match 'Downloads <strong>\+3 GB</strong>'
        $html | Should -Match '<td>Docker cleanup</td><td>docker is not installed</td>'
    }
    It 'the report shows what the cleanup cleans and the space it takes up' {
        $html | Should -Match "<td>Recycle Bin</td><td class=`"num`">$(Format-Size 2GB)</td><td class=`"num`">$(Format-Size 1GB)</td>"
        $html | Should -Match "<tr><th>Total</th><th class=`"num`">$(Format-Size (2GB + 300MB))</th><th class=`"num`">$(Format-Size 1GB)</th></tr>"
        $html | Should -Match 'take up [^<]+ \(Recycle Bin [^,]+, Temp files [^)]+\); the cleanup would free'
    }
    It 'the report shows how the run started and on which Windows' {
        $html | Should -Match '<th>Started by</th><td>the schedule</td>'
        # Any edition: the checks on GitHub run on Windows Server.
        $html | Should -Match '<th>Windows</th><td>Windows [^<]+\(build \d+\.\d+\)</td>'
        $html | Should -Match '<th>Steps</th><td>2 ran, 1 not run</td>'
    }
    It 'compares with the run before: <Show>' -ForEach @(
        @{ Show = 'worse and better'; Before = @('OK', 'FAILED (x)', 'OK (warnings)'); Now = @('FAILED (y)', 'OK', 'OK (warnings)'); Worse = @('a'); Better = @('b') }
        @{ Show = 'the same'; Before = @('OK', 'OK', 'OK'); Now = @('OK', 'OK', 'OK'); Worse = @(); Better = @() }
    ) {
        $h = @(foreach ($i in 0..2) {
            [pscustomobject]@{ Run = '2026-02-01 10:00'; Step = "$('abc'[$i])"; Status = $Before[$i] }
            [pscustomobject]@{ Run = '2026-02-02 10:00'; Step = "$('abc'[$i])"; Status = $Now[$i] }
        })
        $c = Compare-WithPreviousRun $h '2026-02-02 10:00'
        $c.Previous | Should -Be '2026-02-01 10:00'
        @($c.Worse | ForEach-Object Step) | Should -Be $Worse
        @($c.Better | ForEach-Object Step) | Should -Be $Better
        (Compare-WithPreviousRun $h '2026-02-01 10:00').Previous | Should -BeNullOrEmpty
    }
    It 'finds steps that keep warning or failing' {
        $h = @(foreach ($d in 1..6) {
            [pscustomobject]@{ Run = "2026-02-0$d 10:00"; Step = 'flaky'; Status = $(if ($d % 2) { 'FAILED (x)' } else { 'OK' }) }
            [pscustomobject]@{ Run = "2026-02-0$d 10:00"; Step = 'fine'; Status = $(if ($d -eq 6) { 'OK (warnings)' } else { 'OK' }) }
        })
        $stats = @(Get-StepStats $h @('flaky', 'fine'))
        $stats[0].Failed | Should -Be 3
        $stats[1].LastProblem.Run | Should -Be '2026-02-06 10:00'
        $r = @(Get-RecurringProblems $stats 6 3)
        $r.Count | Should -Be 1
        $r[0].Step | Should -Be 'flaky'
        $r[0].Last.Run | Should -Be '2026-02-05 10:00'
    }
    It 'History.html lists past runs with coloured results' {
        $page = Get-Content -LiteralPath (Write-HistoryPage) -Raw
        $page | Should -Match '2026-01-01 10:00'
        $page | Should -Match 'cell-fail'
    }
    It 'History.html has a bar of links to its sections and starts with the last run' {
        $page = Get-Content -LiteralPath (Write-HistoryPage) -Raw
        $page | Should -Match '(?s)<nav class="top">.*href="#last">Last run</a>.*href="#space">Disk space</a>.*href="#runs">Runs</a>.*href="#every">Every run</a></nav>'
        $page | Should -Match '(?s)id="last">Last run: .*<span class="fail">1 failed</span>.*<span class="fail">Exit</span>: FAILED \(exit code 3\)'
        $page | Should -Match '(?s)id="space">.*id="runs">.*id="every">'
        $page | Should -Match 'id="m-2026-01"><th colspan="5">January 2026</th>'
        $page | Should -Match '(?s)id="steps">Steps</h2>.*<td><a href="#step-\d+">Exit</a></td><td class="num">4</td><td class="num">3</td><td class="num">0</td><td class="num fail">1</td>'
    }
    It "History.html has a chart of each step's minutes, its dots coloured by result" {
        $page = Get-Content -LiteralPath (Write-HistoryPage) -Raw
        $id = [regex]::Match($page, '<td><a href="#(step-\d+)">Exit</a>').Groups[1].Value
        $page | Should -Match "(?s)<details id=`"$id`"><summary>Exit <span class=`"sub`">4 runs</span></summary><svg .*class=`"dot c0 fail`"><title>[^<]*FAILED \(exit code 3\)"
        $page | Should -Match "location\.hash"
    }
    It 'History.html links each run to its report' {
        $dir = Join-Path (Join-Path $Run.LogRoot 'Report') '2026-01'
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        Set-Content -LiteralPath (Join-Path $dir '2026-01-02_100012.html') -Value 'x'
        $page = Get-Content -LiteralPath (Write-HistoryPage) -Raw
        $page | Should -Match '<a href="Report/2026-01/2026-01-02_100012.html">2026-01-02 10:00</a>'
        $page | Should -Not -Match '<a href="[^"]*">2026-01-01 10:00</a>'
    }
    It 'History.html charts the free space on each drive, the Windows drive first' {
        $Run.Started = [datetime]'2026-01-01 10:00'
        Add-DiskSpaceRows @(@{ Drive = 'D:'; Label = 'Data'; FreeGB = 200; SizeGB = 500 }, @{ Drive = $env:SystemDrive; Label = ''; FreeGB = 50; SizeGB = 400 })
        $Run.Started = [datetime]'2026-01-02 10:00'
        Add-DiskSpaceRows @(@{ Drive = 'D:'; Label = 'Data'; FreeGB = 190; SizeGB = 500 }, @{ Drive = $env:SystemDrive; Label = ''; FreeGB = 49; SizeGB = 400 })
        $Run.Started = Get-Date
        $page = Get-Content -LiteralPath (Write-HistoryPage) -Raw
        $page | Should -Match "(?s)Free space on $env:SystemDrive \(GB of 400\).*runs are cancelled below.*Free space on D: \(Data\) \(GB of 500\).*warns when heading below"
        Remove-Item -LiteralPath (Get-DiskSpacePath) -Force
    }
    It "History.html can search every run's steps" {
        $page = Get-Content -LiteralPath (Write-HistoryPage) -Raw
        $page | Should -Match 'href="#search">Search</a>'
        $page | Should -Match '<input id="find" type="search"'
        $json = [regex]::Match($page, '(?s)<script type="application/json" id="search-data">(.*?)</script>').Groups[1].Value
        $data = @($json | ConvertFrom-Json)
        $data[0].Lines | Should -Contain 'Exit: FAILED (exit code 3)'
        $data[0].Lines | Should -Contain 'Ok: OK - did a thing'
    }
    It 'history older than LogRetentionMonths is dropped' {
        $Run.Settings.LogRetentionMonths = 1
        Add-RunHistory
        Get-RunHistory | Where-Object { $_.Run -like '2026-01-0*' } | Should -BeNullOrEmpty
    }
}

Describe 'What changed (app lists)' {
    BeforeAll {
        $before = Join-Path $TestTemp 'apps\before'; $after = Join-Path $TestTemp 'apps\after'
        New-Item -ItemType Directory -Force -Path $before, $after | Out-Null
        function Set-Both([string]$Name, [string]$OldText, [string]$NewText) {
            Set-Content -LiteralPath (Join-Path $before $Name) -Value $OldText -Encoding UTF8
            Set-Content -LiteralPath (Join-Path $after $Name) -Value $NewText -Encoding UTF8
        }
        Set-Both 'installed-programs.csv' "`"DisplayName`",`"DisplayVersion`",`"Publisher`"`n`"Firefox`",`"133.0`",`"Mozilla`"`n`"7-Zip`",`"23.01`",`"Igor`"`n`"Old App`",`"1.0`",`"X`"" `
                                          "`"DisplayName`",`"DisplayVersion`",`"Publisher`"`n`"Firefox`",`"134.0`",`"Mozilla`"`n`"7-Zip`",`"24.08`",`"Igor`"`n`"New App`",`"2.0`",`"Y`""
        Set-Both 'pip-3.12.txt' "requests==2.31.0`npip==24.0" "requests==2.32.0`npip==24.0"
        Set-Both 'vscode-extensions.txt' 'ms-python.python@2024.1.0' 'ms-python.python@2024.2.0'
        Set-Both 'powershell-modules.txt' 'PSWindowsUpdate 2.2.1.4' 'PSWindowsUpdate 2.2.1.5'
        Set-Both 'store-apps.txt' 'Microsoft.WindowsCalculator 11.2401.0.0' 'Microsoft.WindowsCalculator 11.2401.0.0'
        Set-Both 'npm-global.json' '{"dependencies":{"typescript":{"version":"5.3.0"}}}' '{"dependencies":{"typescript":{"version":"5.4.0"}}}'
        Set-Both 'chocolatey.config' '<packages><package id="git" version="2.43.0" /></packages>' '<packages><package id="git" version="2.44.0" /></packages>'
        Set-Both 'winget.json' '{"Sources":[{"Packages":[{"PackageIdentifier":"Mozilla.Firefox","Version":"133.0"}]}]}' '{"Sources":[{"Packages":[{"PackageIdentifier":"Mozilla.Firefox","Version":"134.0"}]}]}'
        Set-Content -LiteralPath (Join-Path $after 'only-after.txt') -Value 'x'
        $changes = @(Compare-AppLists $before $after)
        $byName = @{}; foreach ($c in $changes) { $byName[$c.Name] = $c }
    }

    It 'finds updated programs' { $byName['7-Zip'].Before | Should -Be '23.01'; $byName['7-Zip'].After | Should -Be '24.08' }
    It 'lists an update once when winget has it too' { $byName.Keys | Should -Not -Contain 'Firefox' }
    It 'finds added and removed programs' {
        $byName['New App'].Before | Should -BeNullOrEmpty
        $byName['Old App'].After | Should -BeNullOrEmpty
    }
    It 'reads pip, VS Code, PowerShell, npm and Chocolatey lists' {
        $byName['requests'].List | Should -Be 'pip (Python 3.12)'
        $byName['ms-python.python'].After | Should -Be '2024.2.0'
        $byName['PSWindowsUpdate'].List | Should -Be 'PowerShell modules'
        $byName['typescript'].After | Should -Be '5.4.0'
        $byName['git'].List | Should -Be 'Chocolatey'
    }
    It 'leaves out what did not change and files it does not know' {
        $byName.Keys | Should -Not -Contain 'pip'
        $byName.Keys | Should -Not -Contain 'Microsoft.WindowsCalculator'
        $changes | Should -HaveCount 9
    }
    It 'reads the winget list' {
        $byName['Mozilla.Firefox'].List | Should -Be 'winget'
        $byName['Mozilla.Firefox'].Before | Should -Be '133.0'
    }
    It 'gives the command that goes back to the old version: <List>' -ForEach @(
        @{ Name = 'Mozilla.Firefox'; List = 'winget'; Command = 'winget install --id Mozilla.Firefox --version 133.0 --exact --force' }
        @{ Name = 'requests'; List = 'pip'; Command = 'py -3.12 -m pip install "requests==2.31.0"' }
        @{ Name = 'ms-python.python'; List = 'VS Code'; Command = 'code --install-extension ms-python.python@2024.1.0 --force' }
        @{ Name = 'PSWindowsUpdate'; List = 'PowerShell'; Command = 'Install-Module PSWindowsUpdate -RequiredVersion 2.2.1.4 -Force -ErrorAction Stop; Uninstall-Module PSWindowsUpdate -RequiredVersion 2.2.1.5 -Force -ErrorAction Stop' }
        @{ Name = 'typescript'; List = 'npm'; Command = 'npm install -g typescript@5.3.0' }
        @{ Name = 'git'; List = 'Chocolatey'; Command = 'choco install git --version 2.43.0 --allow-downgrade -y' }
    ) {
        Get-UndoCommand $byName[$Name] | Should -Be $Command
    }
    It 'has no command to go back for programs, or for new ones' {
        Get-UndoCommand $byName['7-Zip'] | Should -BeNullOrEmpty
        Get-UndoCommand $byName['New App'] | Should -BeNullOrEmpty
    }
    It "the report's Go back link opens the undo window for that run and app" {
        $Run.Started = [datetime]'2026-12-01 03:00'
        try { $html = Get-Content -LiteralPath (Write-RunReport @{ Usual = @{}; Changes = @($byName['requests'], $byName['7-Zip']) }) -Raw }
        finally { $Run.Started = Get-Date }
        $html | Should -Match '<td><a href="update-windows:undo\?run=2026-12-01%2003%3A00&amp;name=requests">Go back</a> <code>py -3.12 -m pip install &quot;requests==2.31.0&quot;</code></td>'
        ([regex]::Matches($html, 'Go back</a>')).Count | Should -Be 1
    }
    It 'reads a Go back link back, and turns down anything else' {
        $link = ConvertFrom-UpdateLink (Get-UndoLink '2026-12-01 03:00' 'Name & <odd> 1+1=2')
        $link.Action | Should -Be 'undo'
        $link.Run | Should -Be '2026-12-01 03:00'
        $link.Name | Should -Be 'Name & <odd> 1+1=2'
        (ConvertFrom-UpdateLink 'update-windows://undo/?run=2026-12-01+03%3A00&name=git').Name | Should -Be 'git'
        foreach ($url in 'update-windows:dashboard', 'update-windows://dashboard/') { (ConvertFrom-UpdateLink $url).Action | Should -Be 'dashboard' }
        ConvertFrom-UpdateLink 'update-windows:dashboard?run=x' | Should -BeNullOrEmpty
        foreach ($bad in 'update-windows:install?run=2026-12-01%2003%3A00&name=git',
                         'update-windows:undo?run=yesterday&name=git',
                         'update-windows:undo?run=2026-12-01%2003%3A00',
                         'update-windows:undo?run=2026-12-01%2003%3A00&name=a%0Ab',
                         "update-windows:undo?run=2026-12-01%2003%3A00&name=$('x' * 201)",
                         'https://example.com/?run=2026-12-01%2003%3A00&name=git') {
            ConvertFrom-UpdateLink $bad | Should -BeNullOrEmpty -Because $bad
        }
    }
    It 'finds the runs whose lists were saved, and compares two runs on a page' {
        $logs = Join-Path $TestTemp 'compare-logs'
        $Run = @{ LogRoot = $logs }
        $a = Join-Path $logs 'App lists\2026-12\2026-12-01_030000'; $b = Join-Path $logs 'App lists\2026-12\2026-12-02_030000'
        foreach ($d in "$a\before", "$a\after", "$b\before") { New-Item -ItemType Directory -Force -Path $d | Out-Null }
        Set-Content -LiteralPath "$a\after\pip-3.12.txt" -Value 'requests==2.31.0'
        Set-Content -LiteralPath "$b\before\pip-3.12.txt" -Value "requests==2.32.0`nrich==14.0"
        $runs = @(Get-AppListRuns $logs)
        @($runs | ForEach-Object Run) | Should -Be @('2026-12-02 03:00', '2026-12-01 03:00')
        $runs[0].After | Should -BeNullOrEmpty
        $runs[1].After | Should -Be "$a\after"

        @([pscustomobject]@{ Run = '2026-12-01 03:00'; Step = 'pip'; Status = 'OK'; Minutes = 1; Note = 'nothing to update' }
          [pscustomobject]@{ Run = '2026-12-01 03:00'; Step = 'WSL'; Status = 'OK'; Minutes = 1; Note = 'same' }
          [pscustomobject]@{ Run = '2026-12-02 03:00'; Step = 'pip'; Status = 'FAILED (exit code 1)'; Minutes = 2; Note = '' }
          [pscustomobject]@{ Run = '2026-12-02 03:00'; Step = 'WSL'; Status = 'OK'; Minutes = 1; Note = 'same' }) |
            Export-Csv -LiteralPath (Join-Path $logs 'history.csv') -NoTypeInformation -Encoding UTF8
        @([pscustomobject]@{ Run = '2026-12-01 03:00'; Drive = 'C:'; Label = ''; FreeGB = '50'; SizeGB = '500' }
          [pscustomobject]@{ Run = '2026-12-02 03:00'; Drive = 'C:'; Label = ''; FreeGB = '42.5'; SizeGB = '500' }) |
            Export-Csv -LiteralPath (Join-Path $logs 'disk-space.csv') -NoTypeInformation -Encoding UTF8
        $page = Get-Content -LiteralPath (Write-RunComparePage '2026-12-02 03:00' '2026-12-01 03:00') -Raw
        $page | Should -Match '<h1>2026-12-01 03:00 and 2026-12-02 03:00</h1>'
        $page | Should -Match '1 of 2 steps went differently'
        $page | Should -Match '(?s)<tbody>\s*<tr><td><strong>pip</strong></td><td class="ok"><svg [^>]*><use href="#i-ok"/></svg>OK</td>.*<td class="fail"><svg [^>]*><use href="#i-fail"/></svg>Failed \(exit code 1\)</td>'
        $page | Should -Match '<td>Free GB</td><td>C:</td><td class="num">50</td><td class="num">42.5</td><td class="num">-7.5</td>'
        $page | Should -Match '<td>requests</td><td>2.31.0</td><td>2.32.0</td>'
        $page | Should -Match '<td>rich</td><td><em>not installed</em></td><td>14.0</td>'
    }
    It 'keeps what a run changed, so it is compared once' {
        $entry = [pscustomobject]@{ Run = '2026-12-01 03:00'; Before = $before; After = $after }
        $first = @(Get-RunAppChanges $entry)
        $first | Should -HaveCount 9
        Join-Path (Split-Path $after) 'changes.json' | Should -Exist
        Set-Content -LiteralPath (Join-Path $after 'pip-3.12.txt') -Value "requests==9.0.0`npip==24.0" -Encoding UTF8
        try {
            $again = @(Get-RunAppChanges $entry)
            ($again | Where-Object Name -eq 'requests').After | Should -Be '2.32.0'
            @(Get-RunAppChanges ([pscustomobject]@{ Run = 'x'; Before = $before; After = $null })) | Should -HaveCount 0
        } finally {
            Set-Content -LiteralPath (Join-Path $after 'pip-3.12.txt') -Value "requests==2.32.0`npip==24.0" -Encoding UTF8
            Remove-Item -LiteralPath (Join-Path (Split-Path $after) 'changes.json')
        }
    }
    It 'writes each change as a line the History search finds' {
        Format-AppChange $byName['7-Zip'] | Should -Be '7-Zip 23.01 -> 24.08 (Programs)'
        Format-AppChange $byName['New App'] | Should -Be 'New App added (2.0) (Programs)'
        Format-AppChange $byName['Old App'] | Should -Be 'Old App removed (was 1.0) (Programs)'
        $runs = @(@([pscustomobject]@{ Run = '2026-12-01 03:00'; Step = 'winget apps'; Status = 'OK'; Minutes = 1; Note = '1 updated' }) | Group-Object Run)
        $data = @(Get-HistorySearchData $runs @{ '2026-12-01 03:00' = 'Report/x.html' } @([pscustomobject]@{ Run = '2026-12-01 03:00'; Before = $before; After = $after }))
        $data[0].Report | Should -Be 'Report/x.html'
        $data[0].Lines | Should -Contain 'winget apps: OK - 1 updated'
        $data[0].Lines | Should -Contain '7-Zip 23.01 -> 24.08 (Programs)'
        Remove-Item -LiteralPath (Join-Path (Split-Path $after) 'changes.json')
    }
    It 'saves real app lists from this PC' {
        $dir = Join-Path $TestTemp 'apps\real'
        $saved = @(Save-AppLists $dir)
        $saved | Should -Contain 'installed programs'
        Test-Path (Join-Path $dir 'installed-programs.csv') | Should -BeTrue
        @(Compare-AppLists $dir $dir) | Should -HaveCount 0
    }
}

Describe 'Release notes' {
    It 'links to the page of the version each package went to' {
        $c = { param($List, $Name, $After) [pscustomobject]@{ List = $List; Name = $Name; Before = '1.0'; After = $After } }
        Get-ReleaseNotesUrl (& $c 'npm' '@angular/cli' '19.0.1') | Should -Be 'https://www.npmjs.com/package/@angular/cli/v/19.0.1'
        Get-ReleaseNotesUrl (& $c 'pip (Python 3.12)' 'requests' '2.33.0') | Should -Be 'https://pypi.org/project/requests/2.33.0/'
        Get-ReleaseNotesUrl (& $c 'VS Code extensions' 'ms-python.python' '2026.1.0') | Should -Be 'https://marketplace.visualstudio.com/items/ms-python.python/changelog'
        Get-ReleaseNotesUrl (& $c 'PowerShell modules' 'Pester' '5.7.1') | Should -Be 'https://www.powershellgallery.com/packages/Pester/5.7.1'
        Get-ReleaseNotesUrl (& $c 'npm' 'gone' $null) | Should -BeNullOrEmpty
        Get-ReleaseNotesUrl (& $c 'Programs' 'Firefox' '140') | Should -BeNullOrEmpty
    }
    It "reads winget's release notes link, or else the homepage" {
        ConvertFrom-WingetShow @('Found Git [Git.Git]', 'Homepage: https://gitforwindows.org/', 'Release Notes Url: https://github.com/git/releases/tag/v2') | Should -Be 'https://github.com/git/releases/tag/v2'
        ConvertFrom-WingetShow @('Homepage: https://example.org/') | Should -Be 'https://example.org/'
        ConvertFrom-WingetShow @('No package found.') | Should -BeNullOrEmpty
    }
    It 'asks winget once per version and keeps the answer' {
        Mock Get-WingetReleaseNotes { "https://notes/$Id/$Version" }
        $root = Join-Path $TestTemp 'notes-logs'
        $changes = @([pscustomobject]@{ List = 'winget'; Name = 'Git.Git'; Before = '1'; After = '2' }
                     [pscustomobject]@{ List = 'winget'; Name = 'Old.App'; Before = '1'; After = $null }
                     [pscustomobject]@{ List = 'npm'; Name = 'typescript'; Before = '5.0.0'; After = '5.1.0' })
        $out = @(Add-ReleaseNotesLinks $changes $root)
        $out[0].Notes | Should -Be 'https://notes/Git.Git/2'
        $out[1].Notes | Should -BeNullOrEmpty
        $out[2].Notes | Should -BeLike '*npmjs.com/package/typescript/v/5.1.0'
        [void](Add-ReleaseNotesLinks @([pscustomobject]@{ List = 'winget'; Name = 'Git.Git'; Before = '1'; After = '2' }) $root)
        Should -Invoke Get-WingetReleaseNotes -Times 1 -Exactly
    }
}

Describe 'Monthly summary' {
    It 'sums up a month' {
        $history = @(
            [pscustomobject]@{ Run = '2026-11-30 03:00'; Step = 'npm'; Status = 'FAILED (x)'; Minutes = '9'; Note = '' }
            [pscustomobject]@{ Run = '2026-12-01 03:00'; Step = 'npm'; Status = 'OK'; Minutes = '1'; Note = '' }
            [pscustomobject]@{ Run = '2026-12-01 03:00'; Step = 'pip'; Status = 'OK (warnings)'; Minutes = '2'; Note = 'one warned' }
            [pscustomobject]@{ Run = '2026-12-02 03:00'; Step = 'npm'; Status = 'FAILED (exit code 1)'; Minutes = '1'; Note = 'broke' }
            [pscustomobject]@{ Run = '2026-12-03 03:00'; Step = 'npm'; Status = 'OK'; Minutes = '1'; Note = '' }
        )
        $trends = @(
            [pscustomobject]@{ Run = '2026-12-01 03:00'; Measure = 'App crashes'; Item = ''; Value = '2' }
            [pscustomobject]@{ Run = '2026-12-02 03:00'; Measure = 'App crashes'; Item = ''; Value = '3' }
            [pscustomobject]@{ Run = '2026-12-01 03:00'; Measure = 'Drive wear %'; Item = 'SSD'; Value = '4' }
            [pscustomobject]@{ Run = '2026-12-03 03:00'; Measure = 'Drive wear %'; Item = 'SSD'; Value = '5' }
        )
        $space = @(
            [pscustomobject]@{ Run = '2026-12-01 03:00'; Drive = 'C:'; FreeGB = '100'; SizeGB = '400' }
            [pscustomobject]@{ Run = '2026-12-03 03:00'; Drive = 'C:'; FreeGB = '90.5'; SizeGB = '400' }
        )
        $changes = @(
            [pscustomobject]@{ List = 'npm'; Name = 'typescript'; Before = '5.3'; After = '5.4' }
            [pscustomobject]@{ List = 'npm'; Name = 'typescript'; Before = '5.4'; After = '5.5' }
            [pscustomobject]@{ List = 'winget'; Name = 'New.App'; Before = $null; After = '1.0' }
        )
        $s = Get-MonthSummary '2026-12' $history $trends $space $changes
        $s.Runs | Should -Be 3
        @($s.OK, $s.Warned, $s.Failed) | Should -Be @(1, 1, 1)
        $s.Problems[0].Step | Should -Be 'npm'
        $s.Problems[0].Failed | Should -Be 1
        $s.Updated | Should -HaveCount 1
        "$($s.Updated[0].From) -> $($s.Updated[0].To)" | Should -Be '5.3 -> 5.5'
        $s.Added | Should -HaveCount 1
        $s.Drives[0].Last - $s.Drives[0].First | Should -Be -9.5
        $s.Health['App crashes'] | Should -Be 5
        "$($s.Wear[0].First) -> $($s.Wear[0].Last)" | Should -Be '4 -> 5'
    }
    It 'writes the page' {
        $was = $Run.LogRoot
        $Run.LogRoot = Join-Path $TestTemp 'month-logs'
        try {
            $path = Write-MonthPage '2026-12'
            $path | Should -Exist
            Get-Content $path -Raw | Should -BeLike '*Update Windows: December 2026*'
        } finally { $Run.LogRoot = $was }
    }
}

Describe 'Support bundle' {
    BeforeAll {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $logs = Join-Path $TestTemp 'support-logs'
        $secret = 'https://ntfy.example/very-private-topic'
        $put = { param($rel, $text) $p = Join-Path $logs $rel; New-Item -ItemType Directory -Force -Path (Split-Path $p) | Out-Null; Set-Content -LiteralPath $p -Value $text -Encoding UTF8 }
        & $put 'Full run\2026-12\2026-12-03_030000.log' 'older run'
        & $put 'Full run\2026-12\2026-12-04_030000.log' "the run`nposting to $secret"
        & $put 'Report\2026-12\2026-12-04_030000.html' '<html>report</html>'
        & $put 'Summary\2026-12\2026-12-04.log' 'summary'
        & $put 'winget apps\2026-12\2026-12-04.log' 'winget log'
        & $put 'WSL\2026-12\2026-12-04.log' 'wsl log'
        & $put 'settings.local.psd1' "@{ PushNotifyUrl = '$secret' }"
        @([pscustomobject]@{ Run = '2026-12-03 03:00'; Step = 'WSL'; Status = 'FAILED (exit code 1)'; Minutes = 1; Note = '' }
          [pscustomobject]@{ Run = '2026-12-04 03:00'; Step = 'winget apps'; Status = 'OK (warnings)'; Minutes = 2; Note = '' }
          [pscustomobject]@{ Run = '2026-12-04 03:00'; Step = 'WSL'; Status = 'OK'; Minutes = 1; Note = '' }) |
            Export-Csv -LiteralPath (Join-Path $logs 'history.csv') -NoTypeInformation -Encoding UTF8
        $settings = Get-DefaultSettings
        $settings.PushNotifyUrl = $secret
        $settings.MinFreeSpaceGB = 33
        $zip = Export-SupportBundle $logs $settings ([datetime]'2026-12-04 17:00')
        $entries = @{}
        $archive = [IO.Compression.ZipFile]::OpenRead($zip)
        try {
            foreach ($e in $archive.Entries) { $r = New-Object IO.StreamReader($e.Open()); $entries[$e.FullName] = $r.ReadToEnd(); $r.Dispose() }
        } finally { $archive.Dispose() }
    }

    It 'is saved in update-logs\Support' { $zip | Should -Be (Join-Path $logs 'Support\support-2026-12-04_1700.zip') }
    It "holds the last run's transcript, report and summary, and history.csv" {
        @($entries.Keys | Sort-Object) | Should -Contain 'Full run - 2026-12-04_030000.log'
        $entries.Keys | Should -Contain 'Report - 2026-12-04_030000.html'
        $entries.Keys | Should -Contain 'Summary - 2026-12-04.log'
        $entries.Keys | Should -Contain 'history.csv'
        $entries.Keys | Should -Not -Contain 'Full run - 2026-12-03_030000.log'
    }
    It 'holds the logs of the steps that went wrong in the last run only' {
        $entries.Keys | Should -Contain 'Step - winget apps - 2026-12-04.log'
        $entries.Keys | Should -Not -Contain 'Step - WSL - 2026-12-04.log'
    }
    It 'never holds settings.local.psd1 or a private value' {
        $entries.Keys | Should -Not -Contain 'settings.local.psd1'
        foreach ($t in $entries.Values) { $t | Should -Not -BeLike '*very-private-topic*' }
        $entries['Full run - 2026-12-04_030000.log'] | Should -BeLike '*posting to (private - left out)*'
    }
    It "takes the last run's transcript and a newer one, also while a run writes to it, and hides names in every form" {
        $dir = Join-Path $TestTemp 'support-more'
        Copy-Item -LiteralPath $logs -Destination $dir -Recurse
        $month = Join-Path $dir 'Full run\2026-12'
        Set-Content -LiteralPath "$month\2026-12-04_090000.log" -Value 'only a check' -Encoding UTF8
        "Run,Measure,Item,Value`n2026-12-04 03:00,Wi-Fi signal %,Fam Jansen,70" | Set-Content -LiteralPath (Join-Path $dir 'trends.csv') -Encoding UTF8
        $busy = [IO.File]::Open("$month\2026-12-04_090000.log", 'Open', 'ReadWrite', 'Read')
        try { $zip = Export-SupportBundle $dir $settings ([datetime]'2026-12-04 17:05') } finally { $busy.Dispose() }
        $archive = [IO.Compression.ZipFile]::OpenRead($zip)
        try { $names = @($archive.Entries | ForEach-Object FullName) } finally { $archive.Dispose() }
        $names | Should -Contain 'Full run - 2026-12-04_030000.log'
        $names | Should -Contain 'Full run - 2026-12-04_090000.log'
        $names | Should -Not -Contain 'Full run - 2026-12-03_030000.log'
        $was = $env:USERPROFILE, $env:USERNAME
        try {
            $env:USERPROFILE = "C:\Users\Jos$([char]0xE9) Vos"; $env:USERNAME = 'jvos'
            Hide-PrivateText "file:///C:/Users/Jos%C3%A9%20Vos/x Jos&#233; Vos Jos$([char]0xE9) Vos Fam Jansen Fam%20Jansen" @() @('Fam Jansen') |
                Should -Be 'file:///C:/Users/(user)/x (user) (user) (Wi-Fi) (Wi-Fi)'
        } finally { $env:USERPROFILE, $env:USERNAME = $was }
    }
    It 'describes the PC and the settings changed, without the private ones' {
        $entries['system.txt'] | Should -BeLike '*Windows: *'
        $entries['system.txt'] | Should -BeLike '*MinFreeSpaceGB = 33*'
        $entries['system.txt'] | Should -Not -BeLike '*PushNotifyUrl*'
    }
    It 'keeps only the newest bundles' {
        foreach ($d in 1..5) { Set-Content -LiteralPath (Join-Path $logs "Support\support-2026-11-0${d}_1200.zip") -Value 'old' }
        Mock Remove-FileToRecycleBin { Remove-Item -LiteralPath $Path }
        $z = Export-SupportBundle $logs $settings ([datetime]'2026-12-05 09:00') -Keep 3
        @(Get-ChildItem -LiteralPath (Join-Path $logs 'Support') -Filter '*.zip' | ForEach-Object Name | Sort-Object) |
            Should -Be @('support-2026-11-05_1200.zip', 'support-2026-12-04_1700.zip', 'support-2026-12-05_0900.zip')
        $z | Should -BeLike '*support-2026-12-05_0900.zip'
    }
    It 'hides addresses, passwords and names' {
        $text = Hide-PrivateText "x https://ntfy.sh/my-topic y`n--token=abc123 --size=5`nC:\Users\$env:USERNAME\x on $env:COMPUTERNAME" @()
        $text | Should -Not -BeLike '*my-topic*'
        $text | Should -Not -BeLike '*abc123*'
        $text | Should -BeLike '*--size=5*'
        $text | Should -Not -Match "(?i)\\$([regex]::Escape($env:USERNAME))\\"
        $text | Should -BeLike '*on (this PC)'
    }
    It 'is not made when there are no runs' {
        Export-SupportBundle (Join-Path $TestTemp 'no-logs') (Get-DefaultSettings) | Should -BeNullOrEmpty
    }
    It 'knows which settings are private' {
        Test-PrivateSetting 'PushNotifyUrl' | Should -BeTrue
        Test-PrivateSetting 'MinFreeSpaceGB' | Should -BeFalse
    }
}

Describe 'Runs on a Windows set to another region' {
    BeforeAll { $script:SavedRun = $Run.Clone() }
    AfterAll { foreach ($k in @($SavedRun.Keys)) { $Run[$k] = $SavedRun[$k] } }
    It 'writes times and minutes the same way in <_>' -ForEach 'fi-FI', 'da-DK', 'el-GR', 'th-TH', 'ar-SA' {
        $culture = [Threading.Thread]::CurrentThread.CurrentCulture
        $Run.LogRoot = Join-Path $TestTemp "region-$_"
        $Run.Started = Get-Date
        $Run.Results = [ordered]@{ 'Region step' = 'OK' }; $Run.Minutes = @{ 'Region step' = 1.5 }; $Run.Notes = @{}
        try {
            [Threading.Thread]::CurrentThread.CurrentCulture = $_
            Add-RunHistory
            Add-RunHistory   # keeps the earlier rows
            Write-HistoryPage | Out-Null
        } finally { [Threading.Thread]::CurrentThread.CurrentCulture = $culture }
        $rows = @(Import-Csv (Get-HistoryPath))
        $rows.Count | Should -Be 2
        $rows[0].Run | Should -Be $Run.Started.ToString('yyyy-MM-dd HH:mm', [Globalization.CultureInfo]::InvariantCulture)
        $rows[0].Minutes | Should -Be '1.5'
    }
    It 'puts rows of an earlier version right' {
        $Run.LogRoot = Join-Path $TestTemp 'region-old'
        New-Item -ItemType Directory -Force $Run.LogRoot | Out-Null
        Set-Content (Get-HistoryPath) 'Run,Step,Status,Minutes,Note', '2026-12-28 11.27,A,OK,"1,5",'
        $row = @(Get-RunHistory)[0]
        $row.Run | Should -Be '2026-12-28 11:27'
        $row.Minutes | Should -Be '1.5'
        ConvertTo-RunTime '2026-12-28 11.27' | Should -Be ([datetime]'2026-12-28 11:27')
        ConvertTo-RunTime 'nonsense' | Should -BeNullOrEmpty
    }
}


Describe 'Fixes from real runs' {
    It 'the usual time follows the last 10 runs, without the ones that were not due' {
        $rows = @(1..20 | ForEach-Object { [pscustomobject]@{ Run = '2026-01-{0:00} 03:00' -f $_; Step = 'Slow now'; Status = 'OK'; Minutes = $(if ($_ -le 12) { 1 } else { 9 }); Note = '' } }) +
            @(1..5 | ForEach-Object { [pscustomobject]@{ Run = '2026-01-{0:00} 03:00' -f $_; Step = 'Weekly'; Status = 'OK'; Minutes = $(if ($_ -eq 3) { 6 } else { 0 }); Note = $(if ($_ -ne 3) { 'not due until 2026-02-01' }) } })
        $usual = Get-UsualMinutes $rows
        $usual['Slow now'] | Should -Be 9
        $usual.ContainsKey('Weekly') | Should -BeFalse
        (Get-UsualMinutes $rows 1)['Weekly'] | Should -Be 6
    }
    It 'a program with its version in its name is one update' {
        $row = { param($n, $b, $a, $l = 'Programs') [pscustomobject]@{ List = $l; Name = $n; Before = $b; After = $a } }
        $rows = @((& $row '7-Zip 26.06 (x64)' '26.06' $null), (& $row '7-Zip 26.07 (x64)' $null '26.07'), (& $row 'Tool' $null '1'), (& $row 'Py 3.11' '3.11' $null), (& $row 'Py 3.12' $null '3.12'), (& $row 'Py 3.13' $null '3.13'), (& $row '7zip.7zip' '26.06' '26.07' 'winget'))
        $joined = @(Join-RenamedPrograms $rows)
        @($joined | ForEach-Object { "$($_.Name): $($_.Before) > $($_.After)" }) | Should -Be @('7-Zip 26.07 (x64): 26.06 > 26.07', 'Tool:  > 1', 'Py 3.11: 3.11 > ', 'Py 3.12:  > 3.12', 'Py 3.13:  > 3.13', '7zip.7zip: 26.06 > 26.07')
    }
    It 'the support bundle hides mail addresses, sign-ins and other accounts, not versions' {
        $text = Hide-PrivateText 'a.b@example.com https://me:pass1@host.example/x Authorization: Bearer abcdefghijklmnop123 C:\Users\SomeoneElse\x typescript@5.3.0 C:\Users\Public\y' @()
        $text | Should -Not -Match 'a\.b@|pass1|abcdefghij|SomeoneElse'
        $text | Should -BeLike '*typescript@5.3.0 C:\Users\Public\y'
    }
    It 'a long cleanup record names the biggest thousand' {
        $items = @(1..1200 | ForEach-Object { [pscustomobject]@{ Group = 'Temp files'; Path = "f$_"; Bytes = [double]$_ } })
        $text = @(Format-CleanupRecord $items 'x')
        $text | Should -Contain '  ... and 200 smaller ones'
        @($text -match '  f\d+$').Count | Should -Be 1000
        $text -match '^Temp files: 1200 item' | Should -Not -BeNullOrEmpty
    }
    It 'a sparse file counts for what it takes up' {
        $dir = Join-Path $TestTemp 'sparse'; New-Item -ItemType Directory -Force "$dir\a" | Out-Null
        [IO.File]::WriteAllText("$dir\a\small.bin", 'x')
        fsutil sparse setflag "$dir\a\small.bin" | Out-Null
        $f = [IO.File]::OpenWrite("$dir\a\small.bin"); $f.SetLength(300MB); $f.Dispose()
        (Get-FolderSizes $dir)["$dir\a"] | Should -BeLessThan 5MB
    }
    It 'reads the version winget shows in any language' {
        foreach ($l in 'Version: 24.12.0', "Version$([char]0xA0): 24.12.0", "$([char]0x7248)$([char]0x672C)$([char]0xFF1A) 24.12.0", "Versi$([char]0xF3)n: 24.12.0") {
            "$(Get-WingetShowVersion @('Found Node.js (LTS) [OpenJS.NodeJS.LTS]', $l, 'Other: 9.9.9'))" | Should -Be '24.12.0' -Because $l
        }
    }
    It 'programs get an empty input, so a question ends at once' {
        $code = ". '$RepoRoot\lib\StepHelpers.ps1'; . '$RepoRoot\lib\Session.ps1'; `$Run = @{ LogRoot = '$TestTemp\input' }; Disable-ConsoleInput; `$a = cmd /c 'set /p x=Go on? & echo done'; Write-Output `"`$a`""
        $out = "$TestTemp\input.txt"
        $p = Start-Process powershell.exe -WindowStyle Hidden -PassThru -RedirectStandardOutput $out -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', ([Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($code)))
        $ended = $p.WaitForExit(30000); if (-not $ended) { $p.Kill() }
        $ended | Should -BeTrue
        Get-Content $out -Raw | Should -Match 'done'
    }
}
