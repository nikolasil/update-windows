# Runs every test in tests\ (Pester 5 or newer). Updates nothing; no admin rights needed.
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests\Invoke-Tests.ps1
# Exits with the number of failed tests (0 = all passed).
param(
    # Run only tests whose full name matches, e.g. "*winget*".
    [string]$Filter
)

$pester = Get-Module -ListAvailable Pester | Where-Object { $_.Version -ge [version]'5.0' } | Sort-Object Version -Descending | Select-Object -First 1
if (-not $pester) {
    Write-Host 'The tests need Pester 5 or newer (Windows comes with the old Pester 3). Install it once with:' -ForegroundColor Yellow
    Write-Host '  Install-Module Pester -Scope CurrentUser -Force -SkipPublisherCheck'
    exit 1
}
Import-Module $pester.Path -Force

$config = New-PesterConfiguration
$config.Run.Path = $PSScriptRoot
$config.Run.PassThru = $true
$config.Output.Verbosity = 'Detailed'
if ($Filter) { $config.Filter.FullName = $Filter }
if ($env:CI) { $config.TestResult.Enabled = $true; $config.TestResult.OutputPath = Join-Path $PSScriptRoot 'test-results.xml' }

$result = Invoke-Pester -Configuration $config
exit $result.FailedCount
