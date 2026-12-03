# PSScriptAnalyzer settings, used by CI (.github\workflows\checks.yml) and for local runs:
#   Invoke-ScriptAnalyzer -Path . -Recurse -Settings .\PSScriptAnalyzerSettings.psd1
@{
    Severity     = @('Error', 'Warning')
    ExcludeRules = @(
        # This is a console tool: Write-Host is how it talks to the person running it.
        'PSAvoidUsingWriteHost'
        # Names like Remove-OldLogs and Get-StepDefinitions read better plural.
        'PSUseSingularNouns'
        # Internal helpers, not cmdlets for others to call; -WhatIf isn't offered.
        'PSUseShouldProcessForStateChangingFunctions'
        # Empty catches are deliberate (best-effort checks and clean-up) and commented where it matters.
        'PSAvoidUsingEmptyCatchBlock'
        # Flags native programs such as npm, whose arguments are positional by nature.
        'PSAvoidUsingPositionalParameters'
        # Misreads variables set in dot-sourced script blocks ($drain in lib\Runner.ps1) and those
        # set for step files and When conditions ($Settings, $LogRoot in update.ps1).
        'PSUseDeclaredVarsMoreThanAssignments'
    )
}
