# Updates global npm packages, then npm itself (only when the Node.js step succeeded,
# because a new npm major usually needs a recent Node.js).
@{
    Name     = 'npm global packages'
    Requires = 'npm'
    Run      = {
        npm update -g | Tee-Object -Variable out
        if ($LASTEXITCODE -ne 0) { return }
        $changed = 0
        foreach ($line in $out) { if ($line -match '(added|removed|changed) (\d+) package') { $changed += [int]$Matches[2] } }
        $note = if ($changed) { "$changed package changes" } else { 'nothing to update' }

        if ($Results['Node.js'] -like 'OK*') {
            $before = (npm -v).Trim()
            npm install -g npm@latest
            if ($LASTEXITCODE -ne 0) { return }
            $after = (npm -v).Trim()
            if ($before -ne $after) { $note += ", npm $before -> $after" }
        } else {
            Write-Host "Skipped updating npm itself because the Node.js step didn't run or didn't succeed."
        }
        Set-StepNote $note
    }
}
