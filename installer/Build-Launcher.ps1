# Builds "Update Windows.exe" (launcher\Launcher.cs) into the project's folder, with the C# compiler that comes
# with Windows. The installer ships it; in a git copy it's optional (without it a terminal shows for a moment).
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$version = "$(Get-Content -LiteralPath (Join-Path $root 'VERSION') -TotalCount 1)".Trim()
$csc = Join-Path $env:windir 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$out = Join-Path $root 'Update Windows.exe'
$info = Join-Path ([IO.Path]::GetTempPath()) "update-windows-version-$PID.cs"
Set-Content -LiteralPath $info -Value "[assembly: System.Reflection.AssemblyVersion(`"$version.0`")]" -Encoding UTF8
try {
    & $csc /nologo /target:winexe /optimize+ /warnaserror+ "/out:$out" "/win32icon:$root\lib\app.ico" "/win32manifest:$root\launcher\app.manifest" `
        /reference:System.Windows.Forms.dll /reference:System.Drawing.dll "$root\launcher\Launcher.cs" $info
    if ($LASTEXITCODE -ne 0) { throw "The launcher didn't compile (exit code $LASTEXITCODE)." }
} finally { Remove-Item -LiteralPath $info -Force -ErrorAction SilentlyContinue }
Get-Item -LiteralPath $out
