# Upgrades the Flutter SDK (and its Dart SDK) on its current channel.
# The first run after a long gap can be a big jump - projects may need `flutter pub upgrade`.
# Flutter won't upgrade over changes in its own folder. When the only ones are its pubspec.lock files
# (which Flutter writes itself, e.g. when a package update ran inside its folder), they're put back
# and the upgrade runs again; any other change is left for you, and the note says what it is.
@{
    Name     = 'Flutter'
    Phase = 'update'; After = 'winget apps', 'Chocolatey packages', 'Node.js'
    Requires = 'flutter'
    Timeout  = 30
    Run      = {
        # --machine prints the version as JSON (any "new version available" banner goes elsewhere).
        function Get-FlutterInfo {
            try { flutter --version --machine 2>$null | Out-String | ConvertFrom-Json } catch { $null }
        }
        function Invoke-FlutterUpgrade {
            $out = @(flutter upgrade 2>&1 | ForEach-Object { "$_" })
            $out | ForEach-Object { Write-Host $_ }
            @{ Code = $LASTEXITCODE; Text = $out -join "`n" }
        }

        $info = Get-FlutterInfo
        $before = $info.frameworkVersion
        $r = Invoke-FlutterUpgrade
        if ($r.Code -ne 0 -and $r.Text -match 'local changes that would be erased' -and $info.flutterRoot) {
            $changed = @(git -C $info.flutterRoot status --porcelain 2>$null | ForEach-Object { "$_".Substring(3).Trim('"') } | Where-Object { $_ })
            $locks = @($changed | Where-Object { $_ -match '(^|/)pubspec\.lock$' })
            if ($changed.Count -and $locks.Count -eq $changed.Count) {
                Write-Host "Putting back Flutter's own $($locks -join ', ') (changed in $($info.flutterRoot)), then upgrading again."
                git -C $info.flutterRoot checkout '--' @locks   # quoted: PowerShell would drop a bare --
                $r = Invoke-FlutterUpgrade
            } elseif ($changed.Count) {
                Set-StepNote "not upgraded: files changed in $($info.flutterRoot) ($(($changed | Select-Object -First 3) -join ', ')$(if ($changed.Count -gt 3) { ', ...' }))"
            }
        }
        $global:LASTEXITCODE = $r.Code
        if ($r.Code -ne 0) { return }
        $after = (Get-FlutterInfo).frameworkVersion

        if ($before -and $after -and $before -ne $after) { Set-StepNote "$before -> $after" }
        else { Set-StepNote "already current ($after)" }
    }
    Check    = {
        flutter upgrade --verify-only | Tee-Object -Variable out
        if ($LASTEXITCODE -ne 0) { return }
        Set-StepNote $(if ($out -match 'new version of Flutter is available') { 'new version available' } else { 'up to date' })
    }
}
