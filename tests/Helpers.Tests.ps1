# Functions in lib\StepHelpers.ps1.

# Mock bodies and stand-ins run in other scopes, so the state they share with the tests is global
# (and removed again afterwards); stand-ins declare the real commands' parameters without using them.
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Shared with mocks')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '', Justification = 'Stand-ins')]
param()

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
}
AfterAll { Remove-TestFolder }

Describe 'Version ranges (npm''s Node.js requirement)' {
    It '<Version> in "<Range>" is <Expected>' -ForEach @(
        @{ Version = 'v20.18.0'; Range = '^20.17.0 || >=22.9.0'; Expected = $true }
        @{ Version = 'v21.0.0';  Range = '^20.17.0 || >=22.9.0'; Expected = $false }
        @{ Version = 'v22.9.0';  Range = '^20.17.0 || >=22.9.0'; Expected = $true }
        @{ Version = 'v18.20.0'; Range = '^20.17.0 || >=22.9.0'; Expected = $false }
        @{ Version = 'v18.5.0';  Range = '>=18 <21';             Expected = $true }
        @{ Version = 'v21.1.0';  Range = '>=18 <21';             Expected = $false }
        @{ Version = 'v16.3.0';  Range = '~16.2.0';              Expected = $false }
        @{ Version = 'v16.2.9';  Range = '~16.2.0';              Expected = $true }
        @{ Version = 'v0.2.5';   Range = '^0.2.3';               Expected = $true }
        @{ Version = 'v0.3.0';   Range = '^0.2.3';               Expected = $false }
        @{ Version = 'v14.0.0';  Range = '14.x || 16.x';         Expected = $true }
        @{ Version = 'v15.0.0';  Range = '14.x || 16.x';         Expected = $false }
        @{ Version = 'v12.0.0';  Range = '10 - 12';              Expected = $true }
        @{ Version = 'v12.22.0'; Range = '>= 12.22';             Expected = $true }
        @{ Version = 'v20.0.0';  Range = '*';                    Expected = $true }
        @{ Version = 'v20.0.0';  Range = 'banana';               Expected = $null }
    ) {
        Test-VersionInRange $Version $Range | Should -Be $Expected
    }
}

Describe 'Windows support end dates' {
    It '<Name> ends on <Expected>' -ForEach @(
        @{ Name = 'Windows 10 22H2';             Build = 19045; Version = '22H2'; Edition = 'Professional'; Expected = '2025-10-14' }
        @{ Name = 'Windows 11 22H2 Home';        Build = 22621; Version = '22H2'; Edition = 'Core';         Expected = '2024-10-08' }
        @{ Name = 'Windows 11 23H2 Pro';         Build = 22631; Version = '23H2'; Edition = 'Professional'; Expected = '2025-11-11' }
        @{ Name = 'Windows 11 23H2 Enterprise';  Build = 22631; Version = '23H2'; Edition = 'Enterprise';   Expected = '2026-11-10' }
        @{ Name = 'Windows 11 24H2 Home';        Build = 26100; Version = '24H2'; Edition = 'Core';         Expected = '2026-10-13' }
        @{ Name = 'Windows 11 25H2 Education';   Build = 26200; Version = '25H2'; Edition = 'Education';    Expected = '2028-10-10' }
    ) {
        (Get-WindowsSupportEnd $Build $Version $Edition).ToString('yyyy-MM-dd') | Should -Be $Expected
    }
    It 'an unknown version gives no date' { Get-WindowsSupportEnd 26300 'Dev' 'Core' | Should -BeNullOrEmpty }
}

Describe 'Windows Update filter' {
    It 'only leaves out optional updates by default' {
        $f = & { $Settings = Get-DefaultSettings; Get-WindowsUpdateFilter }
        @($f.Keys) | Should -Be @('BrowseOnly')
        $f.BrowseOnly | Should -BeFalse
    }
    It 'leaves out drivers and KBs (with or without "KB")' {
        $f = & { $Settings = @{ WindowsUpdateSkipDrivers = $true; WindowsUpdateSkipKBs = @('KB5034441', 'kb 5001234') }; Get-WindowsUpdateFilter }
        $f.UpdateType | Should -Be 'Software'
        $f.NotKBArticleID | Should -Be @('5034441', '5001234')
    }
}

Describe 'Steps that run every few days' {
    It 'a step that never ran has no date' { Get-StepLastDone 'test-key' | Should -BeNullOrEmpty }
    It 'the date a step finished is kept' {
        Save-StepDone 'test-key'
        ((Get-Date) - (Get-StepLastDone 'test-key')).TotalMinutes | Should -BeLessThan 1
    }
}

Describe 'winget exclusions' {
    BeforeAll {
        $global:wingetCalls = @()
        # Pinning works for A.B; C.D is already pinned (or not installed).
        Mock winget { $global:wingetCalls += ($args -join ' '); $global:LASTEXITCODE = if ($args -contains 'C.D' -and $args -contains 'add') { 1 } else { 0 } }
    }
    It 'pins only what WingetExclude lists, and unpins only what it pinned' {
        $pinned = & { $Settings = @{ WingetExclude = @('A.B', 'C.D') }; @(Add-WingetExclusions 6>$null) }
        $pinned | Should -Be @('A.B')
        Remove-WingetExclusions $pinned
        $global:wingetCalls | Should -Contain 'pin remove --id A.B --exact --disable-interactivity'
        $global:wingetCalls | Where-Object { $_ -like 'pin remove*C.D*' } | Should -BeNullOrEmpty
    }
    It 'pins the winget IDs in KeepPackages too, quietly skipping names winget does not know' {
        $global:wingetCalls = @()
        $pinned = & { $Settings = @{ WingetExclude = @(); KeepPackages = @('A.B', 'typescript', 'C.D') }; @(Add-WingetExclusions 6>$null) }
        $pinned | Should -Be @('A.B')
        @($global:wingetCalls | Where-Object { $_ -like '*typescript*' }) | Should -BeNullOrEmpty
    }
    It 'knows the kept packages, whatever their case' {
        & { $Settings = @{ KeepPackages = @(' Requests ', '') }; Test-KeptPackage 'requests'; Test-KeptPackage 'rich' } | Should -Be @($true, $false)
    }
    It 'keeps the exit code of the upgrade it wraps' {
        $global:LASTEXITCODE = 5
        Remove-WingetExclusions @('A.B')
        $LASTEXITCODE | Should -Be 5
    }
    It 'takes off the pins that a run which was cut off left behind' {
        $LogRoot = Join-Path $TestTemp 'pins'
        $Settings = @{ WingetExclude = @('A.B') }
        [void](Add-WingetExclusions 6>$null)   # and then the PC went off
        $global:wingetCalls = @()
        $Settings.WingetExclude = @()
        @(Add-WingetExclusions 6>$null) | Should -BeNullOrEmpty
        $global:wingetCalls | Should -Be @('pin remove --id A.B --exact --disable-interactivity')
        @(Get-StepState 'winget-pins' | Where-Object { $_ }) | Should -BeNullOrEmpty
    }
}

Describe 'Restart reasons' {
    It 'names what is waiting for a restart' {
        $r = @(Get-RestartPendingReasons @{ WindowsUpdate = $true; Servicing = $false; Installer = $true; Renamed = $false
                                            FileRenames = @('\??\C:\Windows\a.dll', '\??\C:\Windows\a.dll.new', '\??\C:\Temp\b.tmp', '', '\??\C:\x\c.sys', '', '\??\C:\x\d.sys', '') })
        $r | Should -Be @('Windows Update installed updates that finish on restart', 'an app installer asked for a restart',
                          '4 file(s) are waiting to be replaced or deleted (a.dll, b.tmp, c.sys, ...)')
        @(Get-RestartPendingReasons @{ FileRenames = @() }) | Should -BeNullOrEmpty
    }
}

Describe 'Windows updates that keep failing' {
    BeforeAll {
        $now = [datetime]'2026-12-04'
        function New-Entry([int]$DaysAgo, [string]$Title, [int]$Code, [int]$HResult = 0) { [pscustomobject]@{ Date = $now.AddDays(-$DaysAgo); Title = $Title; ResultCode = $Code; HResult = $HResult } }
    }
    It 'lists updates that failed twice or more and never worked since' {
        $entries = @(
            New-Entry 1 'Cumulative Update (KB5050001)' 4 -2146498530
            New-Entry 8 'Cumulative Update (KB5050001)' 4 -2146498530
            New-Entry 2 'Security Intelligence Update (KB2267602) (Version 1.2)' 2
            New-Entry 3 'Security Intelligence Update (KB2267602) (Version 1.1)' 4
            New-Entry 4 'Security Intelligence Update (KB2267602) (Version 1.0)' 4
            New-Entry 5 'Some driver' 4
            New-Entry 90 'Old Update (KB1)' 4
            New-Entry 95 'Old Update (KB1)' 4
        )
        $r = @(Select-FailingUpdates $entries 60 2 $now)
        $r | Should -HaveCount 1
        $r[0].KB | Should -Be 'KB5050001'
        $r[0].Fails | Should -Be 2
        $r[0].Code | Should -Be '0x800F081E'
    }
    It 'knows what fixes common errors' {
        Get-UpdateErrorHint '0x800f081f' | Should -BeLike '*System file check*'
        Get-UpdateErrorHint '0x800F0922' | Should -BeLike '*System Reserved*'
        Get-UpdateErrorHint '0x12345678' | Should -BeNullOrEmpty
    }
}

Describe 'Folder sizes' {
    BeforeAll {
        $tree = Join-Path $TestTemp 'tree'
        foreach ($p in 'big\a', 'big\b', 'small', 'empty') { New-Item -ItemType Directory -Force (Join-Path $tree $p) | Out-Null }
        [IO.File]::WriteAllBytes((Join-Path $tree 'big\a\f1'), (New-Object byte[] 3000))
        [IO.File]::WriteAllBytes((Join-Path $tree 'big\b\f2'), (New-Object byte[] 1000))
        [IO.File]::WriteAllBytes((Join-Path $tree 'big\f3'), (New-Object byte[] 500))
        [IO.File]::WriteAllBytes((Join-Path $tree 'small\f4'), (New-Object byte[] 10))
        $sizes = Get-FolderSizes $tree
    }
    It 'adds up first-level folders, including everything below them' { $sizes[(Join-Path $tree 'big')] | Should -Be 4500 }
    It 'measures several roots at once' {
        $all = Get-FolderSizesAll @($tree, (Join-Path $tree 'big'))
        $all[$tree][(Join-Path $tree 'big')] | Should -Be 4500
        $all[(Join-Path $tree 'big')][(Join-Path $tree 'big\a')] | Should -Be 3000
        (Get-FolderSizesAll @()).Count | Should -Be 0
    }
    It 'adds up second-level folders' {
        $sizes[(Join-Path $tree 'big\a')] | Should -Be 3000
        $sizes[(Join-Path $tree 'big\b')] | Should -Be 1000
    }
    It 'counts each file once: no links, long paths too, any number of threads' {
        $odd = Join-Path $TestTemp 'odd'; New-Item -ItemType Directory -Force "$odd\a\b" | Out-Null
        foreach ($i in 1..40) { New-Item -ItemType Directory -Force "$odd\a\b\$i" | Out-Null; [IO.File]::WriteAllBytes("$odd\a\b\$i\f", (New-Object byte[] 10)) }
        cmd /c mklink /J "$odd\a\loop" "$odd" | Out-Null
        $long = "\\?\$odd\long\$('x' * 200)\$('y' * 200)"
        cmd /c mkdir "$long" 2>&1 | Out-Null
        try {
            cmd /c "echo 12345678> ""$long\f""" 2>&1 | Out-Null
            foreach ($threads in 1, 8) {
                $s = [UpdateWindows.FolderSizer]::MeasureMany([string[]]@($odd), $threads)[$odd]
                $s["$odd\a"] | Should -Be 400
                $s["$odd\a\b"] | Should -Be 400
                $s["$odd\long"] | Should -Be 10
                $s.ContainsKey("$odd\a\loop") | Should -BeFalse
            }
        } finally { [IO.Directory]::Delete("$odd\a\loop"); cmd /c rmdir /s /q "\\?\$odd\long" }
    }
    It 'knows how many threads a disk is good for' {
        [UpdateWindows.Disk]::Threads("$env:SystemDrive\", 8) | Should -BeIn 1, 2, 4, 8
        [UpdateWindows.Disk]::Threads("$env:SystemDrive\", 1) | Should -Be 1
        [UpdateWindows.Disk]::Threads('\\nowhere\share', 8) | Should -Be 1
        [UpdateWindows.Disk]::Threads('', 8) | Should -Be 1
    }
    It 'lists empty folders' { $sizes[(Join-Path $tree 'empty')] | Should -Be 0 }
    It 'puts the biggest first' {
        $top = @(Show-BiggestFolders $tree 2 1 6>$null)
        $top[0].Key | Should -Be (Join-Path $tree 'big')
        $top | Should -HaveCount 2
    }
    It 'formats sizes' {
        Format-Size 1.5GB | Should -Be ('{0:N1} GB' -f 1.5)
        Format-Size 300MB | Should -Be ('{0:N0} MB' -f 300)
    }
}

Describe 'Folder growth' {
    It 'lists folders that grew by the minimum or more, the most first' {
        $old = @{ 'D:\Videos' = 10GB; 'D:\Videos\2026' = 1GB; 'D:\Games' = 50GB; 'D:\Docs' = 5GB }
        $new = @{ 'D:\Videos' = 21GB; 'D:\Videos\2026' = 12GB; 'D:\Games' = 52GB; 'D:\Docs' = 4GB; 'D:\New' = 3GB }
        $g = @(Compare-FolderSizes $old $new 1GB)
        # D:\Videos is left out: its subfolder D:\Videos\2026 says where the space went.
        ($g | ForEach-Object Path) | Should -Be @('D:\Videos\2026', 'D:\New', 'D:\Games')
        $g[0].Bytes | Should -Be 11GB
    }
    It 'treats folder names with wildcard characters as plain text' {
        $g = @(Compare-FolderSizes @{} @{ 'D:\[a]' = 2GB; 'D:\[a]\b' = 2GB } 1GB)
        ($g | ForEach-Object Path) | Should -Be @('D:\[a]\b')
    }
}

Describe 'Startup apps' {
    BeforeAll {
        function New-App([string]$Name, [string]$Command, [bool]$Enabled = $true) { @{ Key = "Run (you)|$Name"; Name = $Name; Where = 'Run (you)'; Command = $Command; Enabled = $Enabled } }
    }
    It 'finds new and changed items that are switched on' {
        $old = @(New-App 'Steam' 'steam.exe -silent'; New-App 'Discord' 'discord.exe')
        $new = @(New-App 'Steam' 'steam.exe -silent'; New-App 'Discord' 'C:\Temp\x.exe'; New-App 'Spotify' 'spotify.exe'; New-App 'Off' 'off.exe' $false)
        $d = Compare-StartupApps $old $new
        ($d.Added | ForEach-Object Name) | Should -Be @('Spotify')
        ($d.Changed | ForEach-Object Name) | Should -Be @('Discord')
    }
    It 'finds the program a command line runs' {
        $sys = Join-Path $env:SystemRoot 'System32'
        Get-CommandFile "`"$sys\svchost.exe`" -k netsvcs" | Should -Be "$sys\svchost.exe"
        Get-CommandFile '%SystemRoot%\System32\svchost.exe -k netsvcs -p' | Should -Be "$sys\svchost.exe"
        Get-CommandFile 'rundll32.exe shell32.dll,Control_RunDLL' | Should -Be "$sys\rundll32.exe"
        Get-CommandFile 'C:\No Such Folder\x.exe /a' | Should -BeNullOrEmpty
        Get-CommandFile '' | Should -BeNullOrEmpty
    }
    It "tells who signed it, and when that can't be told" {
        $s = Get-CommandSigner "$env:SystemRoot\System32\svchost.exe -k netsvcs"
        $s.Status | Should -Be 'Valid'
        Format-CommandSigner $s | Should -BeLike 'signed by Microsoft*'
        (Get-CommandSigner 'rundll32.exe x.dll,Run').Status | Should -Be 'Host'
        Format-CommandSigner (Get-CommandSigner 'C:\nope\x.exe') | Should -Be 'its file was not found'
    }
    It "leaves out Windows' own tasks, including its per-user SoftLanding ones" {
        Mock Get-ScheduledTask {
            foreach ($p in @(@('\Microsoft\Windows\X\', 'Own'), @('\SoftLanding\S-1-5-21-1-2-3-1001\', 'ActionCenterDeferralTask-{1}'), @('\', 'Mine'))) {
                [pscustomobject]@{ TaskPath = $p[0]; TaskName = $p[1]; State = 'Ready'; Actions = @([pscustomobject]@{ Execute = 'x.exe'; Arguments = '' }) }
            }
        }
        @(Get-OtherScheduledTasks | ForEach-Object Name) | Should -Be @('Mine')
    }
    It 'tells an app that only changed version from another change' {
        Test-VersionOnlyChange 'C:\OneDrive\26.1.0.1\od.exe /a' 'C:\OneDrive\26.213.1101.0009\od.exe /a' | Should -BeTrue
        Test-VersionOnlyChange 'C:\OneDrive\26.1.0.1\od.exe' 'C:\Temp\od.exe' | Should -BeFalse
        Test-VersionOnlyChange 'a.exe' 'a.exe' | Should -BeFalse
    }
    It 'writes a file by way of a .tmp file, leaving the old one when that fails' {
        $f = Join-Path $TestTemp 'safe.txt'
        Write-FileSafely $f @('one', 'two')
        Get-Content -LiteralPath $f | Should -Be @('one', 'two')
        Write-FileSafely $f @('three')
        Get-Content -LiteralPath $f | Should -Be @('three')
        Test-Path -LiteralPath "$f.tmp" | Should -BeFalse
        # The same bytes as Set-Content -Encoding UTF8 (what wrote these files before), Greek included.
        # (Written as character codes so this file stays plain ASCII: the analyzer wants a BOM otherwise.)
        $greek = -join ([char[]](0x395, 0x3BB, 0x3BB, 0x3B7, 0x3BD, 0x3B9, 0x3BA, 0x3AC, 0x20, 0x2713))
        $lines = @($greek, '', 'last')
        Write-FileSafely $f $lines
        Set-Content -LiteralPath "$f.ref" -Value $lines -Encoding UTF8
        [IO.File]::ReadAllBytes($f) | Should -Be ([IO.File]::ReadAllBytes("$f.ref"))
        Write-FileSafely $f @()
        [IO.File]::ReadAllBytes($f) | Should -Be ([byte[]](0xEF, 0xBB, 0xBF))
        # A relative path is PowerShell's current folder, not the process's.
        Push-Location $TestTemp
        try { Write-FileSafely 'relative.txt' @('r') } finally { Pop-Location }
        Get-Content -LiteralPath (Join-Path $TestTemp 'relative.txt') | Should -Be 'r'
        # Read by a window meanwhile, and one that lets nobody else in: the old one stays.
        $file = [IO.File]::Open($f, 'Open', 'Read', 'ReadWrite, Delete')
        try { Write-FileSafely $f @('four') } finally { $file.Dispose() }
        Get-Content -LiteralPath $f | Should -Be 'four'
        $file = [IO.File]::Open($f, 'Open', 'Read', 'None')
        try { { Write-FileSafely $f @('five') } | Should -Throw; { Save-StateFile $f 'five' } | Should -Not -Throw } finally { $file.Dispose() }
        Get-Content -LiteralPath $f | Should -Be 'four'
        @(Get-ChildItem -LiteralPath $TestTemp -Filter 'safe.txt.*.tmp') | Should -BeNullOrEmpty
        # A failure is reported, and no .tmp file is left behind.
        $gone = Join-Path $TestTemp 'no such folder\x.txt'
        { Write-FileSafely $gone @('x') } | Should -Throw
        Test-Path -LiteralPath "$gone.tmp" | Should -BeFalse
    }
    It 'treats a saved state it cannot read as none' {
        $LogRoot = Join-Path $TestTemp 'state-broken'
        New-Item -ItemType Directory -Force -Path (Join-Path $LogRoot 'state') | Out-Null
        Set-Content -LiteralPath (Join-Path $LogRoot 'state\x.json') -Value '{"a": [1, 2'
        Get-StepState 'x' | Should -BeNullOrEmpty
        Save-StepState 'x' @{ a = 1 }
        (Get-StepState 'x').a | Should -Be 1
    }
    It 'reads the saved list back the same' {
        $LogRoot = Join-Path $TestTemp 'state-test'
        Save-StepState 'startup-apps' @(New-App 'Steam' 'steam.exe' | ForEach-Object { [pscustomobject]$_ })
        $d = Compare-StartupApps (Get-StepState 'startup-apps') @(New-App 'Steam' 'steam.exe')
        $d.Added.Count + $d.Changed.Count | Should -Be 0
    }
    It 'lists what starts with Windows on this PC' {
        foreach ($a in @(Get-StartupApps)) {
            $a.Key | Should -Not -BeNullOrEmpty
            $a.Where | Should -BeIn @('Run (you)', 'Run (all users)', 'Run (all users, 32-bit)', 'Startup folder (you)', 'Startup folder (all users)', 'Scheduled task')
            $a.Enabled | Should -BeOfType [bool]
        }
    }
}

Describe 'Step state' {
    It 'is $null the first time, then what was saved' {
        $LogRoot = Join-Path $TestTemp 'state-test2'
        Get-StepState 'x' | Should -BeNullOrEmpty
        Save-StepState 'x' @{ Admins = @('PC\me'); UnsignedDrivers = @() }
        (Get-StepState 'x').Admins | Should -Be 'PC\me'
    }
}

Describe 'What the cleanup cleans' {
    BeforeAll {
        # A temp folder with an old and a new file, a pip cache, and an npm cache that isn't emptied.
        $dir = Join-Path $TestTemp 'cleanup'
        $temp = New-Item -ItemType Directory -Force -Path (Join-Path $dir 'temp')
        $old = Join-Path $temp 'old.tmp'; [IO.File]::WriteAllBytes($old, (New-Object byte[] 3000))
        (Get-Item -LiteralPath $old).LastWriteTime = (Get-Date).AddDays(-30)
        (Get-Item -LiteralPath $old).CreationTime = (Get-Date).AddDays(-30)
        [IO.File]::WriteAllBytes((Join-Path $temp 'new.tmp'), (New-Object byte[] 1000))
        # Unzipped just now from an old archive: changed long ago, created now.
        $unzipped = Join-Path $temp 'unzipped.tmp'; [IO.File]::WriteAllBytes($unzipped, (New-Object byte[] 700))
        (Get-Item -LiteralPath $unzipped).LastWriteTime = (Get-Date).AddDays(-30)
        $pip = New-Item -ItemType Directory -Force -Path (Join-Path $dir 'pip')
        [IO.File]::WriteAllBytes((Join-Path $pip 'wheel'), (New-Object byte[] 500))
        $npm = New-Item -ItemType Directory -Force -Path (Join-Path $dir 'npm')
        [IO.File]::WriteAllBytes((Join-Path $npm 'index'), (New-Object byte[] 200))
        Mock Get-CleanupPaths { [ordered]@{ 'Temp files' = @("$temp", (Join-Path $dir 'missing')); 'Windows Update downloads' = @() } }
        Mock Get-PackageCachePaths {
            @(@{ Name = 'pip cache'; Path = "$pip"; Cleared = $true }, @{ Name = 'npm cache'; Path = "$npm"; Cleared = $false }
              @{ Name = 'Yarn cache'; Path = (Join-Path $dir 'none'); Cleared = $true })
        }
        function Get-TestSizes($Settings) { $r = @{}; foreach ($x in @(Get-CleanupSizes $Settings)) { $r[$x.Name] = $x }; $r }
    }
    It 'measures everything, and what is old enough to go' {
        $s = Get-TestSizes @{ TempFileAgeDays = 7; RecycleBinAgeDays = 30; ClearPackageCaches = $true }
        $s['Temp files'].Bytes | Should -Be 4700
        $s['Temp files'].Freeable | Should -Be 3000   # not the file that was only just created
        $s['pip cache'].Freeable | Should -Be 500
        $s['npm cache'].Bytes | Should -Be 200
        $s['npm cache'].Freeable | Should -Be 0   # only checked, not emptied
        $s.ContainsKey('Recycle Bin') | Should -BeTrue
        $s.ContainsKey('Yarn cache') | Should -BeFalse   # no cache, no row
    }
    It 'frees no package cache when ClearPackageCaches is off' {
        (Get-TestSizes @{ TempFileAgeDays = 7; RecycleBinAgeDays = 0; ClearPackageCaches = $false })['pip cache'].Freeable | Should -Be 0
    }
    It 'sums it up, naming the biggest parts' {
        $rows = @([pscustomobject]@{ Name = 'Recycle Bin'; Bytes = 8GB; Freeable = 1GB }, [pscustomobject]@{ Name = 'Temp files'; Bytes = 50MB; Freeable = 50MB })
        # Parts under 100 MB aren't named.
        Format-CleanupTotal $rows | Should -Be ("Temp files, update downloads, crash dumps, the Recycle Bin and package caches take up $(Format-Size (8GB + 50MB)) " +
            "(Recycle Bin $(Format-Size 8GB)); the cleanup would free about $(Format-Size (1GB + 50MB)) of it now.")
    }
    It 'measures in the background for the windows' {
        # In a small Temp folder and caches, not this PC's own.
        $was = $env:TEMP, $env:LOCALAPPDATA
        try {
            $env:TEMP = "$temp"; $env:LOCALAPPDATA = "$dir"
            $job = Start-CleanupSizes @{ TempFileAgeDays = 7; RecycleBinAgeDays = 30; ClearPackageCaches = $true }
            $sizes = $null
            for ($i = 0; $i -lt 600 -and $null -eq $sizes; $i++) { Start-Sleep -Milliseconds 100; $sizes = Receive-CleanupSizes $job }
        } finally { $env:TEMP, $env:LOCALAPPDATA = $was }
        @($sizes | ForEach-Object Name) | Should -Contain 'Recycle Bin'
    }
    Context 'old files' {
        BeforeAll {
            $root = Join-Path $TestTemp 'oldfiles'; $outside = Join-Path $TestTemp 'outside'
            $cutoff = (Get-Date).AddDays(-7)
            function New-AgedFile([string]$Path, [int]$Changed, [int]$Created) {
                New-Item -ItemType Directory -Force -Path (Split-Path $Path) | Out-Null
                if (Test-Path -LiteralPath $Path) { [IO.File]::SetAttributes($Path, 'Normal') }
                [IO.File]::WriteAllBytes($Path, (New-Object byte[] 100))
                [IO.File]::SetCreationTime($Path, (Get-Date).AddDays(-$Created)); [IO.File]::SetLastWriteTime($Path, (Get-Date).AddDays(-$Changed))
            }
        }
        BeforeEach {
            New-AgedFile "$root\old.tmp" 30 30
            New-AgedFile "$root\a [1]\b\deep.tmp" 30 30
            New-AgedFile "$root\unzipped.tmp" 30 0
            New-AgedFile "$root\edited.tmp" 0 30
            New-AgedFile "$root\hidden.tmp" 30 30; [IO.File]::SetAttributes("$root\hidden.tmp", 'Hidden, ReadOnly')
            New-AgedFile "$outside\keep.txt" 30 30
            if (-not (Test-Path -LiteralPath "$root\link")) { New-Item -ItemType Junction -Path "$root\link" -Target $outside | Out-Null }
        }
        AfterAll { if (Test-Path -LiteralPath "$root\link") { [IO.Directory]::Delete("$root\link") } }   # only the link
        BeforeAll { Add-FolderSizesType }
        It 'finds those old by both dates, hidden ones too, and never goes through a link' {
            $m = Measure-Files $root $cutoff
            $m.Bytes | Should -Be 500
            $m.Old | Should -Be 300
            $record = New-CleanupRecord
            (Remove-OldFilesUnder $root $cutoff $record 'Temp files').Bytes | Should -Be 300
            @($record.Largest($record.Groups[0]) | ForEach-Object { Split-Path $_.Path -Leaf } | Sort-Object) | Should -Be @('deep.tmp', 'hidden.tmp', 'old.tmp')
        }
        It 'takes a single file, and a path that is not there' {
            (Measure-Files "$root\old.tmp" $cutoff).Old | Should -Be 100
            (Measure-Files "$root\edited.tmp" $cutoff).Old | Should -Be 0
            (Remove-OldFilesUnder "$root\none" $cutoff).Count | Should -Be 0
            (Measure-Files "$root\none").Bytes | Should -Be 0
        }
        It 'a folder swapped for a link while it works leads nowhere' {
            $under = "\\?\$((Get-Item -LiteralPath $root).FullName)\"
            $before = $cutoff.ToFileTimeUtc()
            [UpdateWindows.SafeDelete]::One("$root\link\keep.txt", $under, $before) | Should -BeFalse
            Test-Path -LiteralPath "$outside\keep.txt" | Should -BeTrue
            [UpdateWindows.SafeDelete]::One("$root\old.tmp", $under, $before) | Should -BeTrue
            Test-Path -LiteralPath "$root\old.tmp" | Should -BeFalse
        }
        It 'leaves a file that is new by its own dates, whatever the folder says' {
            $odd = Join-Path $TestTemp 'odd names'
            # "new.tmp." is old, but Windows opens new.tmp for it.
            New-AgedFile "$odd\new.tmp" 0 0; New-AgedFile "$odd\old.tmp" 30 30
            $names = Add-Type -Namespace UpdateWindowsTests -Name OddNames -PassThru -MemberDefinition @'
[DllImport("kernel32.dll", CharSet = CharSet.Unicode)] public static extern bool MoveFile(string from, string to);
[DllImport("kernel32.dll", CharSet = CharSet.Unicode)] public static extern bool DeleteFile(string file);
'@
            $names::MoveFile("\\?\$odd\old.tmp", "\\?\$odd\new.tmp.") | Should -BeTrue
            # A second name of a file that was written to by its first one: the folder still has the old date.
            New-AgedFile "$TestTemp\first.tmp" 30 30
            New-Item -ItemType HardLink -Path "$odd\second.tmp" -Target "$TestTemp\first.tmp" | Out-Null
            [IO.File]::WriteAllText("$TestTemp\first.tmp", 'new')
            try {
                (Remove-OldFilesUnder $odd $cutoff).Count | Should -Be 0
                Test-Path -LiteralPath "$odd\new.tmp" | Should -BeTrue
            } finally { [void]$names::DeleteFile("\\?\$odd\new.tmp.") }
        }
        It 'leaves a folder that is itself a link alone, and one file in use' {
            (Remove-OldFilesUnder "$root\link" $cutoff).Count | Should -Be 0
            Test-Path -LiteralPath "$outside\keep.txt" | Should -BeTrue
            # A temp folder that was moved with a link: the place it really is, and only that.
            $temp = Join-Path $TestTemp 'my temp'
            New-Item -ItemType Junction -Path $temp -Target $outside | Out-Null
            try {
                Get-SafeTempFolder $temp | Should -BeLike '*\outside'
                (Remove-OldFilesUnder "$temp\keep.txt" $cutoff).Count | Should -Be 0
            } finally { [IO.Directory]::Delete($temp) }
            (Remove-OldFilesUnder $outside $cutoff).Count | Should -Be 1
            $open = [IO.File]::Open("$root\old.tmp", 'Open', 'Read', 'Read')
            try { (Remove-OldFilesUnder "$root\old.tmp" $cutoff).Count | Should -Be 0 } finally { $open.Dispose() }
            (Remove-OldFilesUnder "$root\old.tmp" $cutoff).Count | Should -Be 1
        }
        It 'several threads delete each file of a big folder once, and leave the new ones' {
            $many = Join-Path $TestTemp 'manyold'; New-Item -ItemType Directory -Force "$many\sub" | Out-Null
            foreach ($i in 1..700) {
                $f = $(if ($i % 7) { "$many\$i.tmp" } else { "$many\sub\$i.tmp" })
                [IO.File]::WriteAllBytes($f, (New-Object byte[] 10))
                if ($i -gt 50) { [IO.File]::SetCreationTime($f, (Get-Date).AddDays(-30)); [IO.File]::SetLastWriteTime($f, (Get-Date).AddDays(-30)) }
            }
            $record = New-CleanupRecord
            $gone = [UpdateWindows.SafeDelete]::Old($many, $cutoff, $record, 'Temp files', 4)
            $gone.Wait(60000) | Should -BeTrue
            $gone.Count | Should -Be 650
            $gone.Bytes | Should -Be 6500
            $record.Groups[0].Count | Should -Be 650
            @(Get-ChildItem -LiteralPath $many -Recurse -File).Count | Should -Be 50
            Test-Path -LiteralPath "$many\sub" | Should -BeTrue   # folders stay
        }
        It 'the Disk cleanup step deletes those and nothing else' {
            # Only its function: the step itself would clean this PC.
            $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $RepoRoot 'steps\900-disk-cleanup.ps1'), [ref]$null, [ref]$null)
            $code = $ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Remove-OldFiles' }, $true).Extent.Text
            $record = New-CleanupRecord; $notDone = 'x'; $saved = $null
            . ([scriptblock]::Create($code))
            Remove-OldFiles @($root, "$root\none") 'Temp files' | Should -Be 300
            $record.Groups[0].Count | Should -Be 3
            foreach ($gone in 'old.tmp', 'a [1]\b\deep.tmp', 'hidden.tmp') { Test-Path -LiteralPath "$root\$gone" | Should -BeFalse }
            foreach ($kept in "$root\unzipped.tmp", "$root\edited.tmp", "$outside\keep.txt") { Test-Path -LiteralPath $kept | Should -BeTrue }
        }
    }
}

Describe 'Tips, suggestions and ads' {
    BeforeEach { $root = "TestRegistry:\$(Get-Random)"; [void](New-Item $root) }
    It 'are on until something switches them off' {
        $all = @(Get-QuietSwitches $root)
        $all.Count | Should -Be $QuietItems.Count
        @($all | Where-Object { -not $_.Enabled }).Count | Should -Be 0
        @($all | Group-Object Key | Where-Object Count -gt 1).Count | Should -Be 0
    }
    It 'switches <_> off and on again, and nothing else' -ForEach 'start', 'search', 'lock', 'settings', 'tips', 'welcome', 'finish', 'explorer', 'apps', 'ads', 'personal' {
        Set-QuietSwitch $_ $false $root
        @(Get-QuietSwitches $root | Where-Object { -not $_.Enabled } | ForEach-Object Key) | Should -Be $_
        Set-QuietSwitch $_ $true $root
        @(Get-QuietSwitches $root | Where-Object { -not $_.Enabled }).Count | Should -Be 0
    }
    It 'counts one as on while a part of it is, and keeps the other values beside it' {
        [void](New-Item "$root\ContentDeliveryManager"); Set-ItemProperty "$root\ContentDeliveryManager" 'SubscribedContent-338393Enabled' 0 -Type DWord; Set-ItemProperty "$root\ContentDeliveryManager" 'Mine' 'x'
        (Get-QuietSwitches $root | Where-Object Key -eq 'settings').Enabled | Should -BeTrue
        Set-QuietSwitch 'settings' $false $root
        (Get-QuietSwitches $root | Where-Object Key -eq 'settings').Enabled | Should -BeFalse
        (Get-ItemProperty "$root\ContentDeliveryManager").Mine | Should -Be 'x'
    }
    It 'refuses a switch it does not have' { { Set-QuietSwitch 'nonsense' $false $root } | Should -Throw "There is no switch 'nonsense'." }
}

Describe 'Drivers, duplicates, backups, games, reinstalling and logs' {
    It 'switches a startup app off with the date, the way Task Manager does' {
        $when = Get-Date '2026-12-04T10:00:00Z'
        $off = Get-StartupApprovedBytes $false $when
        $off.Count | Should -Be 12
        $off[0] | Should -Be 3
        [DateTime]::FromFileTimeUtc([BitConverter]::ToInt64($off, 4)) | Should -Be $when.ToUniversalTime()
        $on = Get-StartupApprovedBytes $true
        $on[0] | Should -Be 2
        @($on[1..11] | Where-Object { $_ }) | Should -BeNullOrEmpty
    }
    It 'finds the old versions of each driver, keeping the newest two to roll back to' {
        $d = @(
            [pscustomobject]@{ Driver = 'oem1.inf'; OriginalFileName = 'C:\s\u1\amd.inf'; ProviderName = 'AMD'; ClassName = 'Display'; Version = '31.0.1'; Date = (Get-Date '2025-01-01'); Bytes = 1GB }
            [pscustomobject]@{ Driver = 'oem2.inf'; OriginalFileName = 'C:\s\u2\amd.inf'; ProviderName = 'AMD'; ClassName = 'Display'; Version = '32.0.10'; Date = (Get-Date '2026-01-01'); Bytes = 1GB }
            [pscustomobject]@{ Driver = 'oem3.inf'; OriginalFileName = 'C:\s\u3\amd.inf'; ProviderName = 'AMD'; ClassName = 'Display'; Version = '32.0.9'; Date = (Get-Date '2025-06-01'); Bytes = 2GB }
            [pscustomobject]@{ Driver = 'oem5.inf'; OriginalFileName = 'C:\s\u5\amd.inf'; ProviderName = 'AMD'; ClassName = 'Display'; Version = '30.0.1'; Date = (Get-Date '2024-06-01'); Bytes = 3GB }
            [pscustomobject]@{ Driver = 'oem4.inf'; OriginalFileName = 'C:\s\u4\net.inf'; ProviderName = 'Intel'; ClassName = 'Net'; Version = '1.0'; Date = (Get-Date '2025-01-01'); Bytes = 1MB }
            [pscustomobject]@{ Driver = 'oem6.inf'; OriginalFileName = 'C:\s\u6\net.inf'; ProviderName = 'Intel'; ClassName = 'Net'; Version = '1.1'; Date = (Get-Date '2025-06-01'); Bytes = 1MB }
        )
        $old = @(Select-OldDrivers $d | Sort-Object Published)
        @($old | ForEach-Object Published) | Should -Be @('oem1.inf', 'oem5.inf')
        $old[1].Bytes | Should -Be 3GB
        $old[1].Name | Should -Be 'amd.inf'
        @(Select-OldDrivers $d -Keep 1 | ForEach-Object Published | Sort-Object) | Should -Be @('oem1.inf', 'oem3.inf', 'oem4.inf', 'oem5.inf')
    }
    It 'leaves the graphics driver and its add-ons out of a driver backup' {
        $d = @(
            [pscustomobject]@{ OriginalFileName = 'C:\s\u0123.inf_amd64_aa\u0123.inf'; ProviderName = 'AMD'; ClassName = 'Display' }
            [pscustomobject]@{ OriginalFileName = 'C:\s\amdsc.inf_amd64_bb\amdsc.inf'; ProviderName = 'AMD'; ClassName = 'SoftwareComponent' }
            [pscustomobject]@{ OriginalFileName = 'C:\s\other.inf_amd64_cc\other.inf'; ProviderName = 'Realtek'; ClassName = 'SoftwareComponent' }
            [pscustomobject]@{ OriginalFileName = 'C:\s\net.inf_amd64_dd\net.inf'; ProviderName = 'AMD'; ClassName = 'Net' }
        )
        Get-GraphicsDriverFolders $d | Should -Be @('u0123.inf_amd64_aa', 'amdsc.inf_amd64_bb')
    }
    It 'finds big files stored more than once' {
        $dir = Join-Path $TestTemp 'dupes'
        New-Item -ItemType Directory -Force "$dir\a", "$dir\b", "$dir\Windows" | Out-Null
        $same = [byte[]](1..200 | ForEach-Object { $_ % 7 })
        $other = [byte[]](1..200 | ForEach-Object { $_ % 5 })
        foreach ($p in "$dir\a\x.bin", "$dir\b\x copy.bin", "$dir\Windows\x.bin") { [IO.File]::WriteAllBytes($p, $same) }
        [IO.File]::WriteAllBytes("$dir\b\y.bin", $other)
        [IO.File]::WriteAllBytes("$dir\a\small.bin", [byte[]](1..10))
        $files = @(Get-LargeFiles $dir 100)
        $files | Should -HaveCount 3   # Windows is left out, small.bin is too small
        $prints = [UpdateWindows.BigFiles]::Fingerprints(@("$dir\a\x.bin", "$dir\b\x copy.bin", "$dir\b\y.bin", "$dir\none"), 4)
        $prints[0] | Should -Be $prints[1]
        $prints[0] | Should -Not -Be $prints[2]
        $prints[3] | Should -BeNullOrEmpty   # can't be read
        $d = @(Find-DuplicateFiles $files)
        $d | Should -HaveCount 1
        $d[0].Count | Should -Be 2
        $d[0].Wasted | Should -Be 200
        @(Get-LargeFiles $dir 100 @("$dir\b")) | Should -HaveCount 1
        New-Item -ItemType Directory -Force "$dir\SteamLibrary\steamapps\common\G" | Out-Null
        [IO.File]::WriteAllBytes("$dir\SteamLibrary\steamapps\common\G\x.bin", $same)
        New-Item -ItemType Directory -Force "$dir\Program Files (x86)\App" | Out-Null
        [IO.File]::WriteAllBytes("$dir\Program Files (x86)\App\x.bin", $same)
        @(Get-LargeFiles $dir 100) | Should -HaveCount 5
        @(Get-LargeFiles $dir 100 -SkipApps) | Should -HaveCount 3
        # Your own folder can be called Windows too; a link is left out.
        New-Item -ItemType Directory -Force "$dir\a\Windows" | Out-Null
        [IO.File]::WriteAllBytes("$dir\a\Windows\iso.bin", $same)
        cmd /c mklink /J "$dir\a\link" "$dir\b" | Out-Null
        @(Get-LargeFiles $dir 100 -SkipApps | ForEach-Object Path) | Should -Contain "$dir\a\Windows\iso.bin"
        @(Get-LargeFiles $dir 100 -SkipApps) | Should -HaveCount 4
        $stop = New-Object Threading.CancellationTokenSource; $stop.Cancel()
        @(Get-LargeFiles $dir 100 -Stop $stop.Token) | Should -BeNullOrEmpty
    }
    It 'compares all of a copy with the one that stays before it may go' {
        $dir = Join-Path $TestTemp 'compare'
        New-Item -ItemType Directory -Force $dir | Out-Null
        $bytes = New-Object byte[] 3000001
        foreach ($n in 'a', 'b', 'c') { [IO.File]::WriteAllBytes("$dir\$n.img", $bytes) }
        $bytes[3000000] = 1; [IO.File]::WriteAllBytes("$dir\d.img", $bytes)
        $g = @(@{ Paths = @('a', 'b', 'c', 'd' | ForEach-Object { "$dir\$_.img" }) })
        @(Compare-WithKeptCopy $g @("$dir\b.img", "$dir\c.img")) | Should -BeNullOrEmpty
        $odd = @(Compare-WithKeptCopy $g @("$dir\b.img", "$dir\c.img", "$dir\d.img"))
        $odd | Should -HaveCount 1
        $odd[0].Path | Should -Be "$dir\d.img"
        $odd[0].Why | Should -Be 'it is not the same as the copy you keep'
        @(Compare-WithKeptCopy $g @("$dir\a.img", "$dir\b.img", "$dir\c.img")) | Should -HaveCount 3   # only the other one stays
        @(Compare-WithKeptCopy $g @("$dir\gone.img")) | Should -BeNullOrEmpty
    }
    It 'takes one file with two paths for one file, and keeps it' {
        $dir = Join-Path $TestTemp 'twopaths'
        New-Item -ItemType Directory -Force "$dir\real" | Out-Null
        cmd /c mklink /J "$dir\again" "$dir\real" | Out-Null   # as a drive letter made with subst
        foreach ($n in 'a', 'b') { [IO.File]::WriteAllBytes("$dir\real\$n.img", (New-Object byte[] 5000)) }
        $file = { param($p) [pscustomobject]@{ Path = "$dir\$p"; Bytes = 5000.0 } }
        @(Find-DuplicateFiles @((& $file 'real\a.img'), (& $file 'again\a.img'))) | Should -BeNullOrEmpty
        $d = @(Find-DuplicateFiles @('real\a.img', 'again\a.img', 'real\b.img', 'again\b.img' | ForEach-Object { & $file $_ }))
        $d | Should -HaveCount 1
        $d[0].Paths | Should -Be @("$dir\real\a.img", "$dir\real\b.img")
        # Also in a list saved before.
        $g = @(@{ Paths = @("$dir\real\a.img", "$dir\again\a.img") })
        @(Compare-WithKeptCopy $g @("$dir\again\a.img"))[0].Why | Should -Be 'it is the very file you keep, seen in two places'
        $g = @(@{ Paths = @("$dir\real\a.img", "$dir\again\a.img", "$dir\real\b.img") })
        @(Compare-WithKeptCopy $g @("$dir\again\a.img")) | Should -BeNullOrEmpty   # b stays
    }
    It 'cleans TEMP only when it is a folder for temporary files' {
        Test-SafeTempFolder (Join-Path $env:LOCALAPPDATA 'Temp') | Should -BeTrue
        Test-SafeTempFolder "$env:SystemDrive\" | Should -BeFalse
        Test-SafeTempFolder $env:USERPROFILE | Should -BeFalse
        Test-SafeTempFolder (Split-Path $env:USERPROFILE) | Should -BeFalse
        Test-SafeTempFolder $env:SystemRoot | Should -BeFalse
        Test-SafeTempFolder ([Environment]::GetFolderPath('MyDocuments')) | Should -BeFalse
        Test-SafeTempFolder '' | Should -BeFalse
        # A link called Temp to somewhere else counts as that place.
        $link = Join-Path $TestTemp 'Temp'
        cmd /c mklink /J "$link" "$env:PUBLIC" | Out-Null
        Test-SafeTempFolder $link | Should -BeFalse
        [IO.Directory]::Delete($link)
        $was = $env:TEMP
        try { $env:TEMP = "$env:SystemDrive\"; @((Get-CleanupPaths)['Temp files']) | Should -Be @(Join-Path $env:SystemRoot 'Temp') } finally { $env:TEMP = $was }
    }
    It 'says whether the files are backed up: <Case>' -ForEach @(
        @{ Case = 'nothing'; State = @{ OneDriveFolders = @(); FileHistory = $false; SystemImage = $null }; Warn = 'No backup of your files was found*' }
        @{ Case = 'OneDrive Documents'; State = @{ OneDriveFolders = @('Desktop', 'Documents'); FileHistory = $false; SystemImage = $null }; Warn = $null }
        @{ Case = 'only Desktop on OneDrive'; State = @{ OneDriveFolders = @('Desktop'); FileHistory = $false; SystemImage = $null }; Warn = 'No backup of your files was found*' }
        @{ Case = 'File History'; State = @{ OneDriveFolders = @(); FileHistory = $true; SystemImage = $null }; Warn = $null }
        @{ Case = 'a recent image'; State = @{ OneDriveFolders = @(); FileHistory = $false; SystemImage = (Get-Date '2026-11-20') }; Warn = $null }
        @{ Case = 'an old image'; State = @{ OneDriveFolders = @(); FileHistory = $false; SystemImage = (Get-Date '2026-01-20') }; Warn = 'The only backup is a system image from 2026-01-20*' }
    ) {
        $f = Get-BackupFindings $State 30 (Get-Date '2026-12-04')
        if ($Warn) { $f.Warning | Should -BeLike $Warn } else { $f.Warning | Should -BeNullOrEmpty }
        $f.Lines.Count | Should -Be 3
    }
    It 'finds the big games on C: that would fit on another drive' {
        $p = @(
            [pscustomobject]@{ Name = 'Big'; Folder = 'C:\Program Files (x86)\Steam\steamapps\common\Big'; Bytes = 80GB }
            [pscustomobject]@{ Name = 'Huge'; Folder = 'C:\XboxGames\Huge'; Bytes = 300GB }
            [pscustomobject]@{ Name = 'Epic one'; Folder = 'C:\Program Files\Epic Games\One'; Bytes = 20GB }
            [pscustomobject]@{ Name = 'Small'; Folder = 'C:\Program Files\Epic Games\Small'; Bytes = 1GB }
            [pscustomobject]@{ Name = 'Not a game'; Folder = 'C:\Program Files\Office'; Bytes = 20GB }
            [pscustomobject]@{ Name = 'On D'; Folder = 'D:\SteamLibrary\steamapps\common\X'; Bytes = 50GB }
        )
        $drives = @([pscustomobject]@{ Drive = 'C:'; FreeBytes = 5GB }, [pscustomobject]@{ Drive = 'D:'; FreeBytes = 200GB }, [pscustomobject]@{ Drive = 'E:'; FreeBytes = 50GB })
        $g = @(Select-GamesToMove $p $drives -SystemDrive 'C:')
        @($g | ForEach-Object Name) | Should -Be @('Big', 'Epic one')
        $g[0].Launcher | Should -Be 'Steam'
        $g[0].To | Should -Be 'D:'
        $g[0].How | Should -BeLike 'Steam > Settings > Storage*'
        Get-GameLauncher ([pscustomobject]@{ Folder = 'C:\Games\X'; Uninstall = 'steam://uninstall/123' }) | Should -Be 'Steam'
    }
    It 'makes the commands that install what a run had' {
        $dir = Join-Path $TestTemp 'reinstall\after'
        New-Item -ItemType Directory -Force $dir | Out-Null
        Set-Content "$dir\npm-global.json" '{"dependencies":{"typescript":{"version":"5.3.0"},"npm":{"version":"10.0.0"}}}'
        Set-Content "$dir\pip-3.12.txt" "requests==2.31.0`npip==24.0"
        Set-Content "$dir\vscode-extensions.txt" 'ms-python.python@2024.1.0'
        Set-Content "$dir\powershell-modules.txt" 'Pester 5.5.0'
        $newest = @(Get-ReinstallCommands $dir $false)
        @($newest | ForEach-Object Source) | Should -Be @('npm', 'VS Code extensions', 'pip (Python 3.12)', 'PowerShell modules')
        $newest[0].Command | Should -Be 'npm install -g typescript'
        $newest[2].Command | Should -Be 'py -3.12 -m pip install requests'
        $same = @(Get-ReinstallCommands $dir $true)
        $same[0].Command | Should -Be 'npm install -g typescript@5.3.0'
        $same[1].Command | Should -Be 'code --install-extension ms-python.python@2024.1.0 --force'
        $same[2].Command | Should -Be 'py -3.12 -m pip install requests==2.31.0'
        $same[3].Command | Should -Be 'Install-Module Pester -RequiredVersion 5.5.0 -Force -AllowClobber'
    }
    It "lists the steps' logs and filters their lines" {
        $root = Join-Path $TestTemp 'log-root'
        foreach ($f in 'npm\2026-12\2026-12-03.log', 'npm\2026-12\2026-12-04.log', 'Report\2026-12-04.log', 'pip (Python 3.12)\2026-12\2026-12-04.log', 'pip\2026-12\2026-12-01.log') {
            New-Item -ItemType File -Force (Join-Path $root $f) | Out-Null
        }
        New-Item -ItemType Directory -Force (Join-Path $root 'Empty') | Out-Null
        $logs = @(Get-StepLogs $root)
        @($logs | ForEach-Object Step) | Should -Be @('npm', 'pip (Python 3.12)')
        Split-Path $logs[0].Files[0] -Leaf | Should -Be '2026-12-04.log'
        Select-LogLines @('Updated [x]', 'ok', 'WARNING: y') 'warning' | Should -Be @('WARNING: y')
        Select-LogLines @('Updated [x]', 'ok') '[x]' | Should -Be @('Updated [x]')
        Select-LogLines @('a', 'b') ' ' | Should -Be @('a', 'b')
    }
}

Describe 'Cleanup records' {
    It 'lists what was removed by kind, biggest first, and saves it' {
        $items = @(
            [pscustomobject]@{ Group = 'Temp files'; Path = 'C:\t\a.tmp'; Bytes = 1KB }
            [pscustomobject]@{ Group = 'Temp files'; Path = 'C:\t\b.tmp'; Bytes = 5MB }
            [pscustomobject]@{ Group = 'Windows components'; Path = 'Superseded Windows components'; Bytes = $null })
        $text = @(Format-CleanupRecord $items 'Freed about 1 GB.' ([datetime]'2026-12-04 10:30'))
        $text[0] | Should -Be 'Disk cleanup on 2026-12-04 10:30 - Freed about 1 GB.'
        $text | Should -Contain 'Temp files: 2 item(s), 5 MB'
        ($text | Select-String 'b.tmp').LineNumber | Should -BeLessThan ($text | Select-String 'a.tmp').LineNumber
        $text | Should -Contain 'Windows components: 1 item(s)'
        @(Format-CleanupRecord @() '')[-1] | Should -Be 'Nothing was removed.'
        # As the step keeps them: in a List.
        $list = New-Object 'System.Collections.Generic.List[object]'
        foreach ($i in $items) { $list.Add($i) }
        @(Format-CleanupRecord $list 'x') | Should -Contain 'Temp files: 2 item(s), 5 MB'

        # Totals of everything, names of the largest thousand.
        $many = New-CleanupRecord
        foreach ($i in 1..9000) { $many.Add('Temp files', "f$i", $i) }
        $many.Add('Caches', 'all of it', -1)
        $text = @(Format-CleanupRecord $many 'x')
        $text -match '^Temp files: 9000 item' | Should -Not -BeNullOrEmpty
        $text | Should -Contain '  ... and 8000 smaller ones'
        @($text -match '  f\d+$')[0] | Should -BeLike '*  f9000'
        @($text -match '  f\d+$')[-1] | Should -BeLike '*  f8001'

        $LogRoot = Join-Path $TestTemp 'record-logs'
        $file = Save-CleanupRecord $items 'x'
        Test-Path -LiteralPath $file | Should -BeTrue
        $records = @(Get-CleanupRecords $LogRoot)
        $records.Count | Should -Be 1
        $records[0].Path | Should -Be $file
        # Again into the same file; one that can't be written leaves the one before.
        Save-CleanupRecord $many 'finished' $file | Should -Be $file
        @(Get-CleanupRecords $LogRoot).Count | Should -Be 1
        Get-Content -LiteralPath $file -TotalCount 1 | Should -BeLike '* - finished'
        Mock Write-FileSafely { throw 'no' }
        Save-CleanupRecord $items 'x' $file | Should -Be $file
        Get-Content -LiteralPath $file -TotalCount 1 | Should -BeLike '* - finished'
    }
    It 'removes the old dashboard page and nothing else' {
        $root = Join-Path $TestTemp 'retired-page'
        foreach ($f in 'Dashboard.html', 'History.html') { New-Item -ItemType File -Force (Join-Path $root $f) | Out-Null }
        Remove-RetiredPage $root
        Remove-RetiredPage $root
        (Get-ChildItem $root).Name | Should -Be 'History.html'
    }
    It "removes the old 'pip' step's logs and nothing else" {
        $root = Join-Path $TestTemp 'retired-logs'
        foreach ($f in 'pip\2026-12\2026-12-03.log', 'pip (Python 3.12)\2026-12\2026-12-04.log') { New-Item -ItemType File -Force (Join-Path $root $f) | Out-Null }
        @(Remove-RetiredLogs $root) | Should -Be @('pip')
        Test-Path (Join-Path $root 'pip') | Should -BeFalse
        Test-Path (Join-Path $root 'pip (Python 3.12)') | Should -BeTrue
        @(Remove-RetiredLogs $root).Count | Should -Be 0
    }
}

Describe 'Leftovers, extensions, tasks, network and features' {
    It 'finds the apps uninstalled since the app lists began' {
        $root = Join-Path $TestTemp 'gone-logs'
        foreach ($r in @(@('2026-11', '2026-11-01_030000', "`"A`",`"1`",`"X`"`n`"Old App`",`"2`",`"Y`""), @('2026-12', '2026-12-01_030000', "`"A`",`"1`",`"X`""))) {
            $d = Join-Path $root "App lists\$($r[0])\$($r[1])\after"
            New-Item -ItemType Directory -Force $d | Out-Null
            Set-Content "$d\installed-programs.csv" ("`"DisplayName`",`"DisplayVersion`",`"Publisher`"`n" + $r[2])
        }
        $g = @(Get-UninstalledPrograms $root @('A'))
        $g | Should -HaveCount 1
        $g[0].Name | Should -Be 'Old App'
        $g[0].Publisher | Should -Be 'Y'
        $g[0].LastSeen | Should -Be '2026-11-01_030000'
    }
    It 'matches the folders an uninstalled app left, not those of installed ones' {
        $folders = @(
            [pscustomobject]@{ Path = 'C:\AppData\FreeCAD'; Name = 'FreeCAD' }
            [pscustomobject]@{ Path = 'C:\AppData\Adobe'; Name = 'Adobe' }
            [pscustomobject]@{ Path = 'C:\AppData\Discord'; Name = 'Discord' }
            [pscustomobject]@{ Path = 'C:\AppData\npm'; Name = 'npm' }
            [pscustomobject]@{ Path = 'C:\Program Files\Blender Foundation'; Name = 'Blender Foundation' }
        )
        $gone = @([pscustomobject]@{ Name = 'FreeCAD 1.1.4' }, [pscustomobject]@{ Name = 'Adobe Photoshop 2024' }, [pscustomobject]@{ Name = 'npm' }, [pscustomobject]@{ Name = 'Blender' })
        $l = @(Select-LeftoverFolders $folders $gone @('Adobe Acrobat (64-bit)', 'Discord', 'C:\Program Files\Other'))
        @($l | ForEach-Object Path) | Should -Be @('C:\AppData\FreeCAD', 'C:\Program Files\Blender Foundation')
        $l[0].App | Should -Be 'FreeCAD 1.1.4'
        # The maker's folder still holds another of its programs.
        $jet = @([pscustomobject]@{ Path = 'C:\Program Files\JetBrains'; Name = 'JetBrains' }, [pscustomobject]@{ Path = 'C:\Users\x\AppData\Roaming\JetBrains'; Name = 'JetBrains' })
        @(Select-LeftoverFolders $jet @([pscustomobject]@{ Name = 'JetBrains Toolbox' }) @('PyCharm 2026.1', 'C:\Program Files\JetBrains\PyCharm')) | Should -BeNullOrEmpty
        @(Select-LeftoverFolders $jet @([pscustomobject]@{ Name = 'JetBrains Toolbox' }) @()) | Should -HaveCount 2
    }
    It "reads an extension's name, from its locales when the manifest points there" {
        $dir = Join-Path $TestTemp 'ext\1.0_0'
        New-Item -ItemType Directory -Force "$dir\_locales\en" | Out-Null
        Set-Content "$dir\manifest.json" '{"name":"__MSG_appName__","default_locale":"en"}' -Encoding UTF8
        $dash = [string][char]0x2013   # read as UTF-8, not the system code page
        Set-Content "$dir\_locales\en\messages.json" ('{"appName":{"message":"Loom ' + $dash + ' Screen Recorder"}}') -Encoding UTF8
        Get-ExtensionName $dir | Should -Be "Loom $dash Screen Recorder"
        Set-Content "$dir\manifest.json" '{"name":"uBlock Origin"}' -Encoding UTF8
        Get-ExtensionName $dir | Should -Be 'uBlock Origin'
    }
    It 'picks out what is new' {
        $old = @([pscustomobject]@{ Key = 'a' }, [pscustomobject]@{ Key = 'b' })
        @(Select-NewItems $old @([pscustomobject]@{ Key = 'b' }, [pscustomobject]@{ Key = 'c' }) | ForEach-Object Key) | Should -Be @('c')
        @(Select-NewItems @() @([pscustomobject]@{ Key = 'x' })) | Should -HaveCount 1
    }
    It 'keys services without the per-sign-in suffix' {
        Mock Get-CimInstance { [pscustomobject]@{ Name = 'CDPUserSvc_4f2a1'; DisplayName = 'Connected Devices'; PathName = 'svchost.exe'; StartMode = 'Auto' } } -ParameterFilter { $ClassName -eq 'Win32_Service' }
        (Get-ServiceList).Key | Should -Be 'CDPUserSvc'
    }
    It 'tells hosts file, proxy and DNS changes apart' {
        $old = @{ Hosts = @('127.0.0.1 a.test'); Dns = @('Wi-Fi: 192.168.1.1', 'Ethernet: 192.168.1.1'); Proxy = '' }
        $new = @{ Hosts = @('127.0.0.1 a.test', '1.2.3.4 bank.example'); Dns = @('Wi-Fi: 10.0.0.1', 'Ethernet: 45.9.9.9'); Proxy = 'server 1.2.3.4:8080' }
        $d = Compare-NetworkRedirects $old $new
        $d.Warnings | Should -Be @('New in the hosts file: 1.2.3.4 bank.example', "DNS servers of Ethernet changed: 192.168.1.1 -> 45.9.9.9 (not your router's or a well-known one)", 'Proxy changed: none -> server 1.2.3.4:8080')
        $d.Notes | Should -Be @('DNS servers of Wi-Fi changed: 192.168.1.1 -> 10.0.0.1')
        Test-UnknownDnsServer '1.1.1.1' | Should -BeFalse
        Test-UnknownDnsServer '172.20.0.1' | Should -BeFalse
        Test-UnknownDnsServer '172.40.0.1' | Should -BeTrue
    }
    It "sums up an ad blocker's hosts file in one line, quickly, and still warns about the rest" {
        $was = @{ Hosts = @(1..50000 | ForEach-Object { "0.0.0.0 ad$_.test" }); Dns = @(); Proxy = '' }
        $is = @{ Hosts = @(@(11..50020 | ForEach-Object { "0.0.0.0 ad$_.test" }) + '1.2.3.4 bank.example'); Dns = @(); Proxy = '' }
        $took = Measure-Command { $script:d = Compare-NetworkRedirects $was $is }
        $script:d.Warnings | Should -Be @('New in the hosts file: 1.2.3.4 bank.example')
        $script:d.Notes | Should -Be @("The hosts file blocks other sites than before: 20 added, 10 gone (an ad blocker's list does this)")
        $took.TotalSeconds | Should -BeLessThan 30
        # A few can be malware that blocks antivirus sites.
        @((Compare-NetworkRedirects @{ Hosts = @(); Dns = @() } @{ Hosts = @('127.0.0.1 update.antivirus.example'); Dns = @() }).Warnings) | Should -HaveCount 1
    }
    It "says nothing more about a failed monthly update once the next month's worked" {
        $e = { param($t, $d, $r, $h = 1) [pscustomobject]@{ Title = $t; Date = (Get-Date).AddDays(-$d); ResultCode = $r; HResult = $h } }
        $nov = @((& $e '2026-11 Cumulative Update for Windows 11 (KB5000001) (26200.7171)' 30 4), (& $e '2026-11 Cumulative Update for Windows 11 (KB5000001) (26200.7171)' 29 4))
        @(Select-FailingUpdates $nov) | Should -HaveCount 1
        @(Select-FailingUpdates ($nov + (& $e '2026-12 Cumulative Update for Windows 11 (KB5000002) (26200.7400)' 2 2 0))) | Should -BeNullOrEmpty
        @(Select-FailingUpdates ($nov + (& $e '2026-12 .NET Framework Update (KB5000003)' 2 2 0))) | Should -HaveCount 1
        @(Select-FailingUpdates @((& $e 'A driver' 3 5 0), (& $e 'A driver' 2 5 0))) | Should -BeNullOrEmpty   # cancelled
    }
    It 'reads names in any language from the list winget prints' {
        # As a run has it: the letters of the old DOS programs.
        $file = Join-Path $TestTemp 'winget.txt'
        $name = "Caf$([char]0xE9) Tools$([char]0xAE)"
        [IO.File]::WriteAllLines($file, [string[]]@("Name          Id        Version Available Source", ('-' * 50), "$name   Cafe.Tool 1.0     2.0       winget"), (New-Object Text.UTF8Encoding $false))
        $was = [Console]::OutputEncoding
        try {
            [Console]::OutputEncoding = [Text.Encoding]::GetEncoding(437)
            function winget { cmd /c type $file }
            $rows = @(ConvertFrom-WingetTable (Get-WingetUpgrades '--include-unknown'))
            [Console]::OutputEncoding.CodePage | Should -Be 437
        } finally { [Console]::OutputEncoding = $was }
        $rows[0].Name | Should -Be $name
        $rows[0].Id | Should -Be 'Cafe.Tool'
        # Chinese letters are two columns wide.
        $wide = -join [char[]](0x5FAE, 0x4FE1)
        $rows = @(ConvertFrom-WingetTable @('Name      Id            Version Available Source', ('-' * 50), "$wide      Tencent.Chat  3.1     3.2       winget"))
        $rows[0].Name | Should -Be $wide
        $rows[0].Id | Should -Be 'Tencent.Chat'
        $rows[0].Available | Should -Be '3.2'
    }
    It 'knows its own schedule and tray icon by their full path' {
        Test-OwnCommand "$AppRoot\Update Windows.exe -Tray" | Should -BeTrue
        Test-OwnCommand 'C:\Evil\Update Windows.exe -Tray' | Should -BeFalse
        $ps = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
        Test-OwnCommand "$ps -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$AppRoot\update.ps1`" -Unattended" | Should -BeTrue
        Test-OwnCommand "$ps -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"C:\Evil\update.ps1`" -Unattended" | Should -BeFalse
        Test-OwnCommand "$ps -NoProfile -Command evil; `"$AppRoot\update.ps1`"" | Should -BeFalse
    }
    It 'points out the optional features most PCs do without' {
        $f = @(Select-UnneededFeatures @('TelnetClient', 'Microsoft-Hyper-V-All', 'NetFx4', 'Microsoft-Windows-Subsystem-Linux') @('Microsoft-Hyper-V-All'))
        $f | Should -HaveCount 1
        $f[0].Label | Should -Be 'Telnet client'
    }
    It 'lists the biggest files, biggest first' {
        $dir = Join-Path $TestTemp 'biggest'
        New-Item -ItemType Directory -Force $dir | Out-Null
        [IO.File]::WriteAllBytes("$dir\a.bin", (New-Object byte[] 300))
        [IO.File]::WriteAllBytes("$dir\b.bin", (New-Object byte[] 500))
        [IO.File]::WriteAllBytes("$dir\c.bin", (New-Object byte[] 400))
        $b = @(Get-BiggestFiles $dir 2 100)
        @($b | ForEach-Object { Split-Path $_.Path -Leaf }) | Should -Be @('b.bin', 'c.bin')
        $b[0].Modified | Should -BeOfType [datetime]
    }
}

Describe 'Duplicates, Secure Boot, network, heat, sleep, crashes and certificates' {
    It 'keeps one copy of each duplicate' {
        $g = @([pscustomobject]@{ Bytes = 10; Paths = @('a1', 'a2') }, [pscustomobject]@{ Bytes = 5; Paths = @('b1', 'b2', 'b3') })
        Select-FullyTickedGroups $g @('a1', 'a2', 'b1') | Should -Be @('a1')
        @(Select-FullyTickedGroups $g @('a1', 'b1', 'b2')) | Should -BeNullOrEmpty
        $left = @(Remove-PathsFromGroups $g @('a1', 'b1'))
        $left | Should -HaveCount 1
        $left[0].Paths | Should -Be @('b2', 'b3')
        $left[0].Wasted | Should -Be 5
    }
    It 'says how to turn Secure Boot on: <Case>' -ForEach @(
        @{ Case = 'UEFI and GPT'; State = @{ Uefi = $true; Gpt = $true; Maker = 'Gigabyte Technology Co., Ltd.' }; Like = 'This PC can use Secure Boot*press Del at start-up; Secure Boot is under Boot*' }
        @{ Case = 'legacy on MBR'; State = @{ Uefi = $false; Gpt = $false; Maker = 'ASUSTeK' }; Like = '*MBR disk*' }
        @{ Case = 'legacy on GPT'; State = @{ Uefi = $false; Gpt = $true; Maker = 'Unknown' }; Like = '*ready for UEFI*often Del or F2*' }
    ) {
        $a = @(Get-SecureBootAdvice $State)
        $a[0] | Should -BeLike $Like
        $a[-1] | Should -BeLike '*BitLocker*recovery key*'
        if ($Case -eq 'legacy on MBR') { $a[1] | Should -BeLike '*mbr2gpt /validate*' }
    }
    It 'reads the Wi-Fi connection from netsh' {
        $w = ConvertFrom-WlanInterfaces @('    Name                   : Wi-Fi', '    State                  : connected', '    SSID                   : Home', '    BSSID                  : aa:bb',
                                          '    Receive rate (Mbps)    : 866.7', '    Transmit rate (Mbps)   : 650', '    Signal                 : 38% ')
        $w.Ssid | Should -Be 'Home'
        $w.Signal | Should -Be 38
        $w.RxMbps | Should -Be 866.7
        ConvertFrom-WlanInterfaces @('    State                  : disconnected') | Should -BeNullOrEmpty
    }
    It 'sums up the network' {
        $f = Get-NetworkFindings @{ Ssid = 'Home'; Signal = 30; RxMbps = 100; TxMbps = 50 } @([pscustomobject]@{ Name = 'Ethernet'; Mbps = 100 }) `
            @{ Target = '192.168.1.1'; Sent = 10; Lost = 3; AvgMs = 3 } @{ Target = '1.1.1.1'; Sent = 10; Lost = 0; AvgMs = 18 } 6
        $f.Warnings.Count | Should -Be 4   # 100 Mbps, weak signal, drops, lost pings
        $f.Note | Should -Be 'wired 100 Mbps, Wi-Fi 30%, 6 Wi-Fi drop(s), ping 18 ms'
        $ok = Get-NetworkFindings $null @([pscustomobject]@{ Name = 'Ethernet'; Mbps = 1000 }) $null @{ Target = '1.1.1.1'; Sent = 10; Lost = 0; AvgMs = 9 } 0
        $ok.Warnings | Should -BeNullOrEmpty
        $ok.Note | Should -Be 'wired 1 Gbps, ping 9 ms'
    }
    It 'pings' {
        $p = Get-PingStats '127.0.0.1' 2
        $p.Lost | Should -Be 0
        $p.AvgMs | Should -Not -BeNullOrEmpty
    }
    It 'warns about heat and slowing down' {
        $f = Get-ThermalFindings @([pscustomobject]@{ Name = 'Thermal zone TZ00'; Celsius = 95 }, [pscustomobject]@{ Name = 'odd'; Celsius = -270 }) 3 @([pscustomobject]@{ Name = 'SSD'; Celsius = 41; MaxCelsius = 70 })
        $f.Lines | Should -Be @('Thermal zone TZ00: 95 C', 'SSD: 41 C (highest it reports: 70 C)', 'The processor was slowed down 3 time(s) since the last run.')
        $f.Warnings.Count | Should -Be 2
        (Get-ThermalFindings @() 0 @()).Lines | Should -BeLike "*doesn't report its temperatures*"
    }
    It 'reads what keeps the PC awake' {
        $lines = @('DISPLAY:', '[PROCESS] \Device\HarddiskVolume3\Program Files\Mozilla Firefox\firefox.exe', 'Playing video', '', 'SYSTEM:', '[DRIVER] Realtek High Definition Audio', 'An audio stream is in use.', '', 'AWAYMODE:', 'None.', '', 'EXECUTION:', '[PROCESS] x.exe', '', 'PERFBOOST:', 'None.')
        $r = @(ConvertFrom-PowerRequests $lines)
        $r | Should -HaveCount 2
        $r[0] | Should -Be '[PROCESS] \Device\HarddiskVolume3\Program Files\Mozilla Firefox\firefox.exe: Playing video (keeps the display on)'
        $r[1] | Should -Be '[DRIVER] Realtek High Definition Audio: An audio stream is in use. (keeps the system on)'
    }
    It 'sums up what woke the PC' {
        $e = @(
            [pscustomobject]@{ Time = (Get-Date '2026-12-01 03:00'); Source = "Timer - Windows will execute 'Update Windows (update-windows)' scheduled task" }
            [pscustomobject]@{ Time = (Get-Date '2026-12-02 02:10'); Source = 'Device -Intel(R) Ethernet' }
            [pscustomobject]@{ Time = (Get-Date '2026-12-02 14:10'); Source = 'Device -Intel(R) Ethernet' }
        )
        $w = @(Get-WakeSummary $e 'Update Windows (update-windows)')
        $w[0].Source | Should -Be 'Device -Intel(R) Ethernet'
        $w[0].Count | Should -Be 2
        $w[0].Night | Should -Be 1
        $w[1].Own | Should -BeTrue
    }
    It 'says which app crashed, how, and whether it was updated since' {
        $e = @(
            [pscustomobject]@{ App = 'game.exe'; Version = '1.2.0.0'; Module = 'd3d11.dll'; Code = 'c0000005'; Path = 'C:\g\game.exe'; Time = (Get-Date '2026-12-01') }
            [pscustomobject]@{ App = 'game.exe'; Version = '1.2.0.0'; Module = 'd3d11.dll'; Code = 'c0000005'; Path = 'C:\g\game.exe'; Time = (Get-Date '2026-12-02') }
            [pscustomobject]@{ App = 'tool.exe'; Version = '3.0'; Module = 'tool.exe'; Code = 'e0434352'; Path = 'C:\t\tool.exe'; Time = (Get-Date '2026-12-02') }
        )
        $s = @(Get-CrashSummary $e { param($p) if ($p -like '*game*') { '1.3.0.0' } else { '3.0' } })
        $s[0].App | Should -Be 'game.exe'
        $s[0].Count | Should -Be 2
        $s[0].Hint | Should -Be 'memory access error'
        $s[0].Fixed | Should -BeTrue
        $s[1].Hint | Should -Be '.NET error'
        $s[1].Fixed | Should -BeFalse
    }
    It 'finds the certificates about to expire, not renewed ones' {
        $now = Get-Date '2026-12-04'
        $c = @(
            [pscustomobject]@{ Subject = 'CN=Signing'; NotAfter = $now.AddDays(10); HasPrivateKey = $true; Store = 'yours' }
            [pscustomobject]@{ Subject = 'CN=Renewed'; NotAfter = $now.AddDays(5); HasPrivateKey = $true; Store = 'yours' }
            [pscustomobject]@{ Subject = 'CN=Renewed'; NotAfter = $now.AddDays(400); HasPrivateKey = $true; Store = 'yours' }
            [pscustomobject]@{ Subject = 'CN=Gone'; NotAfter = $now.AddDays(-10); HasPrivateKey = $true; Store = "the PC's" }
            [pscustomobject]@{ Subject = 'CN=Ancient'; NotAfter = $now.AddDays(-400); HasPrivateKey = $true; Store = 'yours' }
            [pscustomobject]@{ Subject = 'CN=NoKey'; NotAfter = $now.AddDays(3); HasPrivateKey = $false; Store = 'yours' }
        )
        $x = @(Select-ExpiringCertificates $c 30 $now)
        @($x | ForEach-Object Subject) | Should -Be @('CN=Gone', 'CN=Signing')
        $x[0].Expired | Should -BeTrue
    }
    It 'leaves out certificates that only ever last some days' {
        $now = Get-Date '2026-12-04'
        $c = @(
            [pscustomobject]@{ Subject = 'CN=Work account'; NotBefore = $now.AddHours(-20); NotAfter = $now.AddHours(4); HasPrivateKey = $true; Store = "the PC's" }
            [pscustomobject]@{ Subject = 'CN=VPN'; NotBefore = $now.AddDays(-360); NotAfter = $now.AddDays(5); HasPrivateKey = $true; Store = 'yours' }
        )
        @(Select-ExpiringCertificates $c 30 $now | ForEach-Object Subject) | Should -Be @('CN=VPN')
    }
}

Describe 'PCs unlike this one' {
    It "a python.exe that only says Python isn't installed is no Python" {
        Mock Test-Tool { $Name -eq 'python' }
        function python { $global:LASTEXITCODE = 9009 }
        (Get-Pythons).Count | Should -Be 0
    }
    It "reads winget's table in another language" {
        $rows = @(ConvertFrom-WingetTable @(
            "Name        ID        Version  Verf$([char]0xFC)gbar  Quelle"
            '----------------------------------------------'
            'Foo App     Foo.Bar   1.0      2.0        winget'
            'Wide app        Wide.App  1.0      2.0        winget'
            'Baz App     Baz.Qux   1.0      2.0        winget'
            "1 Aktualisierungen verf$([char]0xFC)gbar."))
        $rows.Id | Should -Be @('Foo.Bar', 'Baz.Qux')   # one that doesn't line up is left out, not all after it
        "$($rows[0].Name)|$($rows[0].Id)|$($rows[0].Version)|$($rows[0].Available)|$($rows[0].Source)" | Should -Be 'Foo App|Foo.Bar|1.0|2.0|winget'
    }
    It 'tells a failed winget from nothing to update' {
        Get-WingetListProblem @('No installed package found matching input criteria.') -1978335212 | Should -BeNullOrEmpty
        Get-WingetListProblem @() 0 | Should -BeNullOrEmpty
        Get-WingetListProblem @('Failed when opening source(s)') -1978335217 | Should -BeLike "*couldn't list the updates*"
        Get-WingetListProblem @('A B C', '-------', 'x y z') 0 | Should -BeLike "*couldn't be read"
        Get-WingetListProblem @('Name  Id  Version  Available', '-------', 'Foo   F1  1        2') 1 | Should -BeNullOrEmpty
    }
    It 'finds a system image in another language' {
        Mock Get-ItemProperty { }
        function wbadmin { 'Sicherungszeit: 03.11.2026 10:00', 'Sicherungsziel: 1394/USB-Datentraeger E:', 'Versions-ID: 11/03/2026-09:00', '', 'Sicherungszeit: 05.10.2026 11:00', 'Versions-ID: 10/05/2026-09:00' }
        (Get-BackupState).SystemImage.ToUniversalTime() | Should -Be ([datetime]'2026-11-03 09:00')
        function wbadmin { 'Backup time: 11/3/2026 10:00 AM', 'Backup target: 1394/USB Disk labeled E:', 'Version identifier: 11/03/2026-09:00', 'Can recover: Volume(s), File(s)' }
        (Get-BackupState).SystemImage.ToUniversalTime() | Should -Be ([datetime]'2026-11-03 09:00')
        function wbadmin { }
        (Get-BackupState).SystemImage | Should -BeNullOrEmpty
    }
    It 'reads the Wi-Fi connection in another language, and of a second adapter' {
        $w = ConvertFrom-WlanInterfaces @('    Name                   : WLAN 2', '    Status                 : Getrennt', '', '    Name                   : WLAN', '    Status                 : Verbunden', '    SSID                   : Zuhause',
                                          '    BSSID                  : aa:bb:cc', '    Kanal                  : 36', '    Empfangsrate (MBit/s)  : 866.7', "    $([char]0xDC)bertragungsrate (MBit/s) : 650", '    Signal                 : 38% ')
        $w.Ssid | Should -Be 'Zuhause'
        $w.Signal | Should -Be 38
        $w.RxMbps | Should -Be 866.7
        $w.TxMbps | Should -Be 650
        ConvertFrom-WlanInterfaces @('    Status                 : Getrennt') | Should -BeNullOrEmpty
    }
    It 'reads what woke the PC in another language' {
        Mock Get-WinEvent {
            foreach ($m in "Zur$([char]0xFC)ck aus dem Energiesparmodus.`r`n`r`nReaktivierungszeit: 2026-12-01T02:00:00Z`r`n`r`nReaktivierungsquelle: Zeitgeber - Die Aufgabe 'NT TASK\Update Windows (update-windows)' wird ausgef$([char]0xFC)hrt.",
                "Back.`r`n`r`nWake Time: 2026-12-01T02:00:00Z`r`n`r`nWake Source: Device -USB Root Hub: 3.0`r`n", '') { [pscustomobject]@{ Message = $m; TimeCreated = (Get-Date '2026-12-01 03:00') } }
        }
        $e = @(Get-WakeEvents (Get-Date '2026-11-30'))
        @($e | ForEach-Object Source)[1, 2] | Should -Be @('Device -USB Root Hub: 3.0', 'Unknown')
        @(Get-WakeSummary $e[0] 'Update Windows (update-windows)')[0].Own | Should -BeTrue
    }
    It "reads how SFC ended from Windows' log when it speaks another language" {
        $log = Join-Path $TestTemp 'CBS.log'
        $since = [datetime]'2026-12-02 03:00:00'
        Set-Content $log '2026-12-01 03:00:00, Info  CSI  1 [SR] Cannot repair member file x', '2026-12-02 03:01:00, Info  CSI  2 [SR] Verify complete'
        Get-SfcResult 'Der Windows-Ressourcenschutz hat keine...' $since $log | Should -Be 'fine'
        Add-Content $log '2026-12-02 03:02:00, Info  CSI  3 [SR] Repairing corrupted file y'
        Get-SfcResult '...' $since $log | Should -Be 'repaired'
        Add-Content $log '2026-12-02 03:03:00, Info  CSI  4 [SR] Cannot repair member file z'
        Get-SfcResult '...' $since $log | Should -Be 'broken'
        Get-SfcResult '...' $since (Join-Path $TestTemp 'none.log') | Should -Be 'unknown'
    }
}
