# PowerShell inside "Update Windows.exe" (launcher\Engine.cs, lib\Engine.ps1).
BeforeAll {
    . "$PSScriptRoot\TestSetup.ps1"
    Add-Type -AssemblyName WindowsBase
    Add-AppCode
}
AfterAll { [UpdateWindowsApp.Engine]::Fake = $null; Remove-TestFolder }

Describe 'PowerShell inside the program' {
    It 'has the functions and the state of a run' {
        $r = Wait-App ([UpdateWindowsApp.Engine]::Script('param($a) "$a $($Run.Settings.Count -gt 10) $(@(Get-AllSteps $Root).Count -gt 20) $(Get-AppVersion $Root)"', @('x; exit')))
        $r | Should -Be "x; exit True True $(Get-AppVersion $RepoRoot)"
    }
    It 'calls a function by its name, one after another' {
        $first = [UpdateWindowsApp.Engine]::Script('Start-Sleep -Milliseconds 200; $global:order = "first"', @())
        $second = [UpdateWindowsApp.Engine]::Script('"$global:order, second"', @())
        Wait-App $second | Should -Be 'first, second'
        $first.IsCompleted | Should -BeTrue
        @(Wait-App ([UpdateWindowsApp.Engine]::Call('Join-Path', @('Path', 'C:\a', 'ChildPath', 'b'))))[0] | Should -Be 'C:\a\b'
    }
    It 'gives an error to the one who asked, and goes on' {
        { Wait-App ([UpdateWindowsApp.Engine]::Script('throw "no luck"', @())) } | Should -Throw '*no luck*'
        @(Wait-App ([UpdateWindowsApp.Engine]::Script('1', @())))[0] | Should -Be 1
    }
    It 'reads properties and keys, one or several' {
        $r = @(Wait-App ([UpdateWindowsApp.Engine]::Script('@{ Name = "n"; Size = 1.5; On = $true; Rows = @(@{ A = 1 }, [pscustomobject]@{ A = 2 }) }', @())))[0]
        [UpdateWindowsApp.Engine]::Text($r, 'name') | Should -Be 'n'
        [UpdateWindowsApp.Engine]::Number($r, 'Size') | Should -Be 1.5
        [UpdateWindowsApp.Engine]::Flag($r, 'On') | Should -BeTrue
        [UpdateWindowsApp.Engine]::Flag($r, 'Off') | Should -BeFalse
        @([UpdateWindowsApp.Engine]::List($r, 'Rows') | ForEach-Object { [UpdateWindowsApp.Engine]::Number($_, 'A') }) | Should -Be 1, 2
    }
}
