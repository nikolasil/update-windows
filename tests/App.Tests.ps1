# The tool itself (lib\helpers\App.ps1): version, where the data is, newer releases; and the first page (lib\WindowData.ps1).

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
    . (Join-Path $RepoRoot 'installer\Get-ReleaseNotes.ps1')
    # A copy like the installer makes, in the test folder.
    function New-TestCopy([string]$Name, [string]$Version = '1.0.0', [switch]$Installed) {
        $root = Join-Path $TestTemp $Name
        New-Item -ItemType Directory -Force -Path $root | Out-Null
        Set-Content (Join-Path $root 'VERSION') $Version
        Copy-Item (Join-Path $RepoRoot 'settings.psd1') $root
        if ($Installed) { Set-Content (Join-Path $root 'installed.txt') 'x' }
        $root
    }
    $SavedLocal = $env:LOCALAPPDATA
    $env:LOCALAPPDATA = Join-Path $TestTemp 'local'
}
AfterAll { $env:LOCALAPPDATA = $SavedLocal; Remove-TestFolder }

Describe 'Version and folders' {
    It 'has a version that CHANGELOG.md describes' {
        Get-AppVersion | Should -Match '^\d+\.\d+\.\d+$'
        Get-ReleaseNotes (Join-Path $RepoRoot 'CHANGELOG.md') (Get-AppVersion) | Should -Not -BeNullOrEmpty
        { Get-ReleaseNotes (Join-Path $RepoRoot 'CHANGELOG.md') '99.0.0' } | Should -Throw
    }
    It 'keeps the data beside a git copy, and in the user''s folder for an installed one' {
        $git = New-TestCopy 'git'; $installed = New-TestCopy 'installed' -Installed
        Get-LocalSettingsPath $git | Should -Be (Join-Path $git 'settings.local.psd1')
        Get-DataFolder $installed | Should -Be (Join-Path $TestTemp 'local\Update Windows')
    }
    It 'knows a newer version' {
        Test-NewerVersion 'v1.10.0' '1.9.0' | Should -BeTrue
        Test-NewerVersion '1.0.0' '1.0.0' | Should -BeFalse
        Test-NewerVersion '0.9.0' '1.0.0' | Should -BeFalse
        Test-NewerVersion 'latest' '1.0.0' | Should -BeFalse
        Test-NewerVersion '1.0.1' '' | Should -BeFalse
    }
    It 'every file the installer copies is there' {
        foreach ($m in [regex]::Matches((Get-Content (Join-Path $RepoRoot 'installer\setup.iss') -Raw), '(?m)^Source: "([^"]+)"(.*)$')) {
            if ($m.Groups[2].Value -like '*skipifsourcedoesntexist*') { continue }
            if ($m.Groups[1].Value -eq '..\Update Windows.exe') { continue }   # Build-Launcher.ps1 makes it
            Test-Path (Join-Path $RepoRoot "installer\$($m.Groups[1].Value)") | Should -BeTrue -Because $m.Groups[1].Value
        }
    }
}

Describe 'Newer releases' {
    BeforeAll {
        $bytes = [Text.Encoding]::ASCII.GetBytes('the installer')
        $hash = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($bytes)).Replace('-', '').ToLower()
        function New-TestRelease([string]$Version = '1.1.0', [string]$Digest = "sha256:$hash", [string]$From = 'https://github.com/nikolasil/update-windows/releases/download') {
            [pscustomobject]@{ tag_name = "v$Version"; assets = @([pscustomobject]@{ name = "UpdateWindows-Setup-$Version.exe"; digest = $Digest; browser_download_url = "$From/v$Version/UpdateWindows-Setup-$Version.exe" }) }
        }
        function Invoke-UpdateStep([string]$Root, [string]$Setting = 'pull') {
            Invoke-StepBody (Get-TestStep 'Self-update') @{ Settings = @{ SelfUpdate = $Setting }; Root = $Root }
        }
    }
    It 'a download that was cut off is not installed' {
        $root = New-TestCopy 'cut' -Installed
        New-Item -ItemType Directory -Force (Join-Path $root 'updates') | Out-Null
        Set-Content (Join-Path $root 'updates\UpdateWindows-Setup-1.1.0.exe.part') 'half'
        Get-WaitingUpdate $root | Should -BeNullOrEmpty
    }
    It 'downloads the installer, and it is installed after the run' {
        $root = New-TestCopy 'new' -Installed
        Mock Invoke-RestMethod { New-TestRelease }
        Mock Invoke-WebRequest { [IO.File]::WriteAllBytes($OutFile, [Text.Encoding]::ASCII.GetBytes('the installer')) }
        Mock Start-Process { }
        (Invoke-UpdateStep $root).Note | Should -Be '1.0.0 -> 1.1.0, installed when this run is over'
        Install-WaitingUpdate $root
        Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter { $FilePath -eq (Join-Path $root 'updates\UpdateWindows-Setup-1.1.0.exe') -and $ArgumentList -contains '/VERYSILENT' }
        # Installed by now: not again.
        Set-Content (Join-Path $root 'VERSION') '1.1.0'
        Get-WaitingUpdate $root | Should -BeNullOrEmpty
    }
    It 'Home says that a version is new, until it was seen, or that one was not installed' {
        $root = New-TestCopy 'notice' -Installed
        Mock Test-RunInProgress { $false }
        Mock Get-DataFolder { Join-Path $root 'data' }
        Get-VersionNotice $root | Should -BeNullOrEmpty   # the first page is still to come
        $mark = Get-FirstStartMark $root
        New-Item -ItemType Directory -Force (Split-Path $mark) | Out-Null
        Set-Content $mark '1.0.0'
        Get-VersionNotice $root | Should -BeNullOrEmpty
        Set-Content (Join-Path $root 'VERSION') '1.1.0'
        (Get-VersionNotice $root).Kind | Should -Be 'updated'
        Set-VersionSeen $root
        Get-VersionNotice $root | Should -BeNullOrEmpty
        New-Item -ItemType File -Force (Join-Path $root 'updates\UpdateWindows-Setup-1.2.0.exe') | Out-Null
        $n = Get-VersionNotice $root
        "$($n.Kind) $($n.Title)" | Should -Be 'waiting Version 1.2.0 of Update Windows was not installed'
        Mock Test-RunInProgress { $true }
        Get-VersionNotice $root | Should -BeNullOrEmpty
    }
    It 'a release shows each point of the changelog on one line' {
        . (Join-Path $RepoRoot 'installer\Get-ReleaseNotes.ps1')
        $file = Join-Path $TestTemp 'notes.md'
        Set-Content $file "# Changes`n`n## 1.2.0`n`nFirst line`nsecond line.`n`n- **A.** One`n  two`n  three`n- B`n`n## 1.1.0`n`n- old"
        Get-ReleaseNotes $file '1.2.0' | Should -Be "First line second line.`n`n- **A.** One two three`n- B"
    }
    It 'keeps nothing when the download is another file' {
        $root = New-TestCopy 'bad' -Installed
        Mock Invoke-RestMethod { New-TestRelease }
        Mock Invoke-WebRequest { [IO.File]::WriteAllText($OutFile, 'something else') }
        $r = Invoke-UpdateStep $root
        $r.Note | Should -Be '1.1.0 not downloaded'
        "$($r.Output)" | Should -BeLike '*WARNING*checksum differs*'
        Test-Path (Join-Path $root 'updates') | Should -BeFalse
    }
    It 'downloads nothing when <Case>' -ForEach @(
        @{ Case = 'it is the newest'; Release = { New-TestRelease '1.0.0' }; Setting = 'pull'; Note = 'up to date (1.0.0)' }
        @{ Case = 'only told to say so'; Release = { New-TestRelease }; Setting = 'tell'; Note = '1.1.0 is out' }
        @{ Case = 'there is no checksum'; Release = { New-TestRelease -Digest '' }; Setting = 'pull'; Note = "1.1.0 can't be downloaded yet" }
        @{ Case = 'the file is somewhere else'; Release = { New-TestRelease -From 'https://example.com' }; Setting = 'pull'; Note = "1.1.0 can't be downloaded yet" }
        @{ Case = 'GitHub is out of reach'; Release = { throw 'offline' }; Setting = 'pull'; Note = "couldn't check" }
    ) {
        $root = New-TestCopy 'none' -Installed
        Mock Invoke-RestMethod $Release
        Mock Invoke-WebRequest { throw 'should not download' }
        (Invoke-UpdateStep $root $Setting).Note | Should -Be $Note
        Should -Invoke Invoke-WebRequest -Times 0 -Exactly
    }
}

Describe 'The first page' {
    BeforeEach {
        Mock Get-ScheduledTask { }
        Mock Get-ShortcutPaths { @{ Desktop = Join-Path $TestTemp 'none.lnk'; Tray = Join-Path $TestTemp 'none.lnk' } }
        Mock Register-UpdateTask { }
        Mock Unregister-UpdateTask { $false }
        Mock Set-Shortcut { }
        Mock Get-ScriptProcesses { }
        Mock Stop-Process { }
        Mock Test-OtherAccount { $false }
    }
    It "schedules the other copy's time without bringing it over, and points the desktop shortcut here" {
        $old = New-TestCopy 'old2'; $root = New-TestCopy 'moved2' -Installed
        Set-Content (Join-Path $old 'settings.local.psd1') "@{ ScheduleDays = @('Monday'); ScheduleTime = '05:15'; MinFreeSpaceGB = 77 }"
        Mock Test-Shortcut { $true }
        Set-FirstStart $root @{ Bring = $false; Schedule = $true; Desktop = $true } $old
        Should -Invoke Register-UpdateTask -Times 1 -Exactly -ParameterFilter { "$($Settings.ScheduleDays) $($Settings.ScheduleTime)" -eq 'Monday 05:15' -and $Settings.MinFreeSpaceGB -ne 77 }
        Should -Invoke Set-Shortcut -Times 1 -Exactly -ParameterFilter { $Which -eq 'Desktop' -and -not $Remove }
    }
    It 'saves the choices, and does not come again' {
        $root = New-TestCopy 'first'
        Test-FirstStart $root | Should -BeTrue
        Set-FirstStart $root @{ Bring = $false; Schedule = $false; Tray = $true; Pip = $false; Bin = $false } $null
        Test-FirstStart $root | Should -BeFalse
        $s = Read-Settings (Join-Path $root 'settings.psd1') (Join-Path $root 'settings.local.psd1')
        $s.UpgradeAllPipPackages | Should -BeFalse
        $s.RecycleBinAgeDays | Should -Be 0
        Should -Invoke Register-UpdateTask -Times 0 -Exactly
        Should -Invoke Set-Shortcut -Times 1 -Exactly -ParameterFilter { $Which -eq 'Tray' -and -not $Remove }
        Should -Invoke Set-Shortcut -Times 0 -Exactly -ParameterFilter { $Which -eq 'Desktop' }
        Set-FirstStart $root @{ Tray = $true; Desktop = $true } $null
        Should -Invoke Set-Shortcut -Times 1 -Exactly -ParameterFilter { $Which -eq 'Desktop' -and -not $Remove }
    }
    It 'does not come on a PC with runs' {
        $root = New-TestCopy 'used'
        New-Item -ItemType File -Force (Join-Path $root 'update-logs\history.csv') | Out-Null
        Test-FirstStart $root | Should -BeFalse
    }
    It 'finds the copy used before, starts from its choices, and copies its data' {
        $old = New-TestCopy 'old'; $root = New-TestCopy 'moved' -Installed
        New-Item -ItemType File -Force (Join-Path $old 'update-logs\history.csv') | Out-Null
        Set-Content (Join-Path $old 'settings.local.psd1') "@{ ScheduleDays = @('Monday'); RecycleBinAgeDays = 14; UpgradeAllPipPackages = `$false }"
        Mock Get-ScheduledTask { [pscustomobject]@{ Actions = @([pscustomobject]@{ Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$old\update.ps1`" -Unattended" }) } }
        Get-OtherCopy $root | Should -Be $old
        Get-OtherCopy $old | Should -BeNullOrEmpty
        $c = Get-FirstStartChoices $root $old
        $c.Schedule | Should -BeTrue; $c.Bin | Should -BeTrue; $c.Pip | Should -BeFalse

        Set-FirstStart $root @{ Bring = $true; Schedule = $true; Tray = $false; Pip = $false; Bin = $true } $old
        Test-Path (Join-Path (Get-DataFolder $root) 'update-logs\history.csv') | Should -BeTrue
        Test-Path (Join-Path $old 'update-logs\history.csv') | Should -BeTrue
        $s = Read-Settings (Join-Path $root 'settings.psd1') (Get-LocalSettingsPath $root)
        $s.RecycleBinAgeDays | Should -Be 14
        Should -Invoke Register-UpdateTask -Times 1 -Exactly -ParameterFilter { $ScriptPath -eq (Join-Path $root 'update.ps1') -and "$($Settings.ScheduleDays)" -eq 'Monday' }
    }
}
