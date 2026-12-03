# Suggesting steps for newly installed tools (lib\Discovery.ps1, lib\KnownTools.ps1).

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
    It 'every drafted step file parses' {
        $bad = foreach ($k in $known) {
            $tok = $null; $errs = $null
            [void][System.Management.Automation.Language.Parser]::ParseInput((New-StepFileText $k), [ref]$tok, [ref]$errs)
            if ($errs.Count) { $k.Name }
        }
        $bad | Should -BeNullOrEmpty
    }
}

Describe 'Suggestions' {
    BeforeAll {
        # A fake catalog: one tool present, one missing, one ignored, one that already has a step, one detected.
        $fakeCatalog = Join-Path $TestTemp 'FakeTools.ps1'
        Set-Content $fakeCatalog -Value @'
@{ Name = 'Fake present'; Requires = 'cmd'; Run = "cmd /c echo hi`nSet-StepNote 'ok'"; Note = 'Has a | pipe' }
@{ Name = 'Fake missing'; Requires = 'no-such-tool-xyz'; Run = 'x' }
@{ Name = 'Fake ignored'; Requires = 'cmd'; Run = 'x' }
@{ Name = 'winget apps'; Requires = 'cmd'; Run = 'x' }
@{ Name = 'Fake detected'; Detect = { $true }; Run = 'x' }
'@
        $realCatalog = $KnownToolsPath
        $KnownToolsPath = $fakeCatalog
        $Run.Settings.IgnoredSuggestions = @('ignored')
        $folder = Join-Path $TestTemp 'suggested-steps'
        $sugg = @(Find-StepSuggestions $AllSteps)
    }
    AfterAll { $KnownToolsPath = $realCatalog; $Run.Settings.IgnoredSuggestions = @() }

    It 'only present, not-ignored, step-less tools are suggested' {
        @($sugg | ForEach-Object Name) | Should -Be @('Fake present', 'Fake detected')
    }
    It 'only suggestions not seen before count as new' {
        @(Update-StepSuggestions $folder $AllSteps $sugg) | Should -HaveCount 2
        @(Update-StepSuggestions $folder $AllSteps $sugg) | Should -HaveCount 0
    }
    It 'a draft gets a step number before the health checks and disk cleanup' {
        $draft = Get-ChildItem $folder -Filter '*fake-present.ps1'
        $draft.Name | Should -Match '^\d{3}-'
        [int]$draft.Name.Substring(0, 3) | Should -BeLessThan 800
    }
    It 'the README escapes pipes in notes' {
        Get-Content (Join-Path $folder 'README.md') -Raw | Should -Match 'Has a \\\| pipe'
    }
    It 'a draft loads and runs as a step' {
        $def = & (Get-ChildItem $folder -Filter '*fake-present.ps1').FullName
        $def.Run | Should -BeOfType [scriptblock]
        Invoke-Step $def 6>&1 | Out-Null
        $Run.Results['Fake present'] | Should -Be 'OK'
        $Run.Notes['Fake present'] | Should -Be 'ok'
    }
    It 'the folder is removed when nothing is left to suggest' {
        [void](Update-StepSuggestions $folder $AllSteps @())
        Test-Path $folder | Should -BeFalse
    }
}
