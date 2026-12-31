# Lists the extensions in Chrome, Edge, Brave and Firefox (every profile) and warns about ones that
# are new since the last run: extensions see the pages you visit, and adware often installs itself
# as one. Changes nothing: remove one in the browser's Extensions page.
@{
    Name = 'Browser extensions'
    Phase = 'check'; Anytime = $true
    Parallel = $true
    When = { $Settings.CheckBrowserExtensions }
    Run  = {
        $ext = @(Get-BrowserExtensions)
        if (-not $ext.Count) { Set-StepNote 'none'; Save-StepState 'browser-extensions' @(); return }
        foreach ($g in $ext | Group-Object Browser, Profile) {
            Write-Host "$($g.Group[0].Browser) ($($g.Group[0].Profile)):"
            foreach ($e in $g.Group | Sort-Object Name) { Write-Host ("  {0,-45} {1}" -f $e.Name, $e.Version) }
        }
        $old = Get-StepState 'browser-extensions'
        $note = "$($ext.Count) extension(s)"
        if ($null -ne $old) {
            $new = @(Select-NewItems $old $ext)
            foreach ($e in $new) { Write-Warning "New extension in $($e.Browser) ($($e.Profile)): $($e.Name) $($e.Version) - remove it if you didn't add it." }
            if ($new.Count) { $note += ", $($new.Count) new: $(($new | ForEach-Object Name) -join ', ')" }
        } else {
            Write-Host 'First check: from now on, new extensions are pointed out.'
        }
        Save-StepState 'browser-extensions' @($ext | Select-Object Key, Browser, Profile, Name, Version)
        Set-StepNote $note
    }
}
