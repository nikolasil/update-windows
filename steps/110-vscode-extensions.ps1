# Updates VS Code extensions.
@{
    Name     = 'VS Code extensions'
    Requires = 'code'
    Run      = {
        code --update-extensions | Tee-Object -Variable out
        if ($LASTEXITCODE -ne 0) { return }
        # "Extension 'docker.docker' v0.19.2 was successfully updated."
        $updated = @($out | ForEach-Object { if ("$_" -match "^Extension '([^']+)' v(\S+) was successfully updated") { "$($Matches[1]) $($Matches[2])" } })
        Set-StepNote $(if ($updated.Count) { "$($updated.Count) updated: $($updated -join ', ')" } else { 'all up to date' })
    }
}
