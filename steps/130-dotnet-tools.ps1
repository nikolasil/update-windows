# Updates .NET global tools (needs a .NET SDK, not just the runtime).
@{
    Name     = '.NET tools'
    Requires = 'dotnet'
    Run      = {
        if (-not (dotnet --list-sdks)) { Write-Host 'No .NET SDK installed - skipped.'; Set-StepNote 'skipped (no .NET SDK)'; return }
        $tools = @(dotnet tool list -g | Select-Object -Skip 2 | Where-Object { $_.Trim() })
        if (-not $tools.Count) { Set-StepNote 'no global tools installed'; return }
        dotnet tool update --all -g | Tee-Object -Variable out
        Set-StepNote "$(Measure-Match $out 'successfully updated') of $($tools.Count) updated"
    }
}
