# Builds dist\UpdateWindows-Setup-<version>.exe with Inno Setup 6 (winget install JRSoftware.InnoSetup).
# The version is the one in VERSION.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$version = "$(Get-Content -LiteralPath (Join-Path $root 'VERSION') -TotalCount 1)".Trim()
if ($version -notmatch '^\d+\.\d+\.\d+$') { throw "VERSION must hold a version like 1.2.0, not '$version'." }
& (Join-Path $PSScriptRoot 'Build-Launcher.ps1') | Out-Null
$iscc = @("${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:ProgramFiles\Inno Setup 6\ISCC.exe", "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe") |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $iscc) { throw 'Inno Setup 6 is not installed (winget install JRSoftware.InnoSetup).' }
& $iscc /Qp "/DAppVersion=$version" (Join-Path $PSScriptRoot 'setup.iss')
if ($LASTEXITCODE -ne 0) { throw "Inno Setup failed (exit code $LASTEXITCODE)." }
Get-Item -LiteralPath (Join-Path $root "dist\UpdateWindows-Setup-$version.exe")
