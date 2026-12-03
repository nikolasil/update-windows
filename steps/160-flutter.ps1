# Upgrades the Flutter SDK (and its Dart SDK) on its current channel.
# The first run after a long gap can be a big jump - projects may need `flutter pub upgrade`.
@{
    Name     = 'Flutter'
    Requires = 'flutter'
    Timeout  = 30
    Run      = {
        # --machine prints the version as JSON (any "new version available" banner goes elsewhere).
        function Get-FlutterVersion {
            (flutter --version --machine 2>$null | Out-String | ConvertFrom-Json).frameworkVersion
        }

        $before = Get-FlutterVersion
        flutter upgrade
        if ($LASTEXITCODE -ne 0) { return }
        $after = Get-FlutterVersion

        if ($before -and $after -and $before -ne $after) { Set-StepNote "$before -> $after" }
        else { Set-StepNote "already current ($after)" }
    }
    Check    = {
        flutter upgrade --verify-only | Tee-Object -Variable out
        if ($LASTEXITCODE -ne 0) { return }
        Set-StepNote $(if ($out -match 'new version of Flutter is available') { 'new version available' } else { 'up to date' })
    }
}
