# Builds "Update Windows.exe" (launcher\*.cs) into the project's folder, with the C# compiler that comes with
# Windows. The installer ships it; in a git copy it's optional (without it a terminal shows for a moment).
# -Library: a dll with the same code at $Out, for the tests.
param([string]$Out, [switch]$Library)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$version = "$(Get-Content -LiteralPath (Join-Path $root 'VERSION') -TotalCount 1)".Trim()
$net = Join-Path $env:windir 'Microsoft.NET\Framework64\v4.0.30319'
if (-not $Out) { $Out = Join-Path $root 'Update Windows.exe' }
$info = Join-Path ([IO.Path]::GetTempPath()) "update-windows-version-$PID-$(Get-Random).cs"
Set-Content -LiteralPath $info -Value "[assembly: System.Reflection.AssemblyVersion(`"$version.0`")]" -Encoding UTF8
# (Part of Windows: PowerShell itself, which the windows use for the work behind them.)
$shell = @(Get-ChildItem "$env:windir\Microsoft.NET\assembly\GAC_MSIL\System.Management.Automation\*\System.Management.Automation.dll")[0].FullName
$what = if ($Library) { '/target:library' } else { '/target:winexe', "/win32icon:$root\lib\app.ico", "/win32manifest:$root\launcher\app.manifest" }
try {
    & "$net\csc.exe" /nologo /optimize+ /warnaserror+ "/out:$Out" $what "/lib:$net,$net\WPF" `
        /reference:System.Windows.Forms.dll /reference:System.Drawing.dll /reference:System.Xaml.dll /reference:System.Web.Extensions.dll `
        /reference:WindowsBase.dll /reference:PresentationCore.dll /reference:PresentationFramework.dll /reference:WindowsFormsIntegration.dll "/reference:$shell" `
        "/resource:$root\lib\Colors.csv,Colors.csv" "/resource:$root\lib\Styles.xaml,Styles.xaml" "/resource:$root\lib\app.ico,app.ico" `
        "/recurse:$root\launcher\*.cs" $info
    if ($LASTEXITCODE -ne 0) { throw "The launcher didn't compile (exit code $LASTEXITCODE)." }
} finally { Remove-Item -LiteralPath $info -Force -ErrorAction SilentlyContinue }
Get-Item -LiteralPath $Out
