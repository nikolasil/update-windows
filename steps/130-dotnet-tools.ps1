# Updates .NET global tools (needs a .NET SDK, not just the runtime).
@{
    Name     = '.NET tools'
    Phase = 'update'; After = 'winget apps', 'Chocolatey packages', 'Node.js'; Locks = 'dotnet', 'msi'   # Windows Update can replace .NET
    Requires = 'dotnet'
    Run      = {
        if (-not (dotnet --list-sdks)) { Write-Host 'No .NET SDK installed - skipped.'; Set-StepNote 'skipped (no .NET SDK)'; return }
        $tools = @(dotnet tool list -g | Select-Object -Skip 2 | Where-Object { $_.Trim() })
        if (-not $tools.Count) { Set-StepNote 'no global tools installed'; return }
        $was = $env:DOTNET_CLI_UI_LANGUAGE
        $env:DOTNET_CLI_UI_LANGUAGE = 'en'   # its answer is read below
        try {
            $out = @(dotnet tool update --all -g 2>&1 | ForEach-Object { "$_" })
            $failed = @()
            # Older SDKs don't know --all, and one tool that fails shouldn't hold up the rest: one at a time then.
            if ($LASTEXITCODE -ne 0) {
                $out = @(foreach ($id in @($tools | ForEach-Object { ($_.Trim() -split '\s+')[0] })) {
                    dotnet tool update -g $id 2>&1 | ForEach-Object { "$_" }
                    if ($LASTEXITCODE -ne 0) { $failed += $id }
                })
            }
        } finally { $env:DOTNET_CLI_UI_LANGUAGE = $was }
        $out
        Set-StepNote "$(Measure-Match $out 'successfully updated') of $($tools.Count) updated$(if ($failed.Count) { ", failed: $($failed -join ', ')" })"
        $global:LASTEXITCODE = [int][bool]$failed.Count
    }
}
