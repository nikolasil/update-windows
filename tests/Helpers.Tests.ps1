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
    It 'is empty by default' { (& { $Settings = Get-DefaultSettings; Get-WindowsUpdateFilter }).Count | Should -Be 0 }
    It 'leaves out drivers and KBs (with or without "KB")' {
        $f = & { $Settings = @{ WindowsUpdateSkipDrivers = $true; WindowsUpdateSkipKBs = @('KB5034441', '5001') }; Get-WindowsUpdateFilter }
        $f.NotCategory | Should -Be 'Drivers'
        $f.NotKBArticleID | Should -Be @('5034441', '5001')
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
    It 'adds up second-level folders' {
        $sizes[(Join-Path $tree 'big\a')] | Should -Be 3000
        $sizes[(Join-Path $tree 'big\b')] | Should -Be 1000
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
        [IO.File]::WriteAllBytes((Join-Path $temp 'new.tmp'), (New-Object byte[] 1000))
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
        $s['Temp files'].Bytes | Should -Be 4000
        $s['Temp files'].Freeable | Should -Be 3000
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
        $job = Start-CleanupSizes @{ TempFileAgeDays = 7; RecycleBinAgeDays = 30; ClearPackageCaches = $true }
        $sizes = $null
        for ($i = 0; $i -lt 600 -and $null -eq $sizes; $i++) { Start-Sleep -Milliseconds 100; $sizes = Receive-CleanupSizes $job }
        @($sizes | ForEach-Object Name) | Should -Contain 'Recycle Bin'
    }
}
