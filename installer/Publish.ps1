# Publishes dist\UpdateWindows-Setup-<version>.exe as a GitHub release (checks.yml, on main only), with its
# version's part of CHANGELOG.md. Does nothing when the version already has a release.
$root = Split-Path $PSScriptRoot
. (Join-Path $PSScriptRoot 'Get-ReleaseNotes.ps1')
$version = "$(Get-Content -LiteralPath (Join-Path $root 'VERSION') -TotalCount 1)".Trim()
$tags = @(gh release list --limit 1000 --json tagName --jq '.[].tagName')
if ($LASTEXITCODE -ne 0) { Write-Host "::error::Couldn't read the releases"; exit 1 }
$drafts = @(gh release list --limit 1000 --json tagName,isDraft --jq '.[] | select(.isDraft) | .tagName')
if ($LASTEXITCODE -ne 0) { Write-Host "::error::Couldn't read the drafts"; exit 1 }
if ($drafts -contains "v$version") { Write-Host "::error::v$version is only a draft, from a release that was cut off: publish or delete it"; exit 1 }
if ($tags -contains "v$version") { Write-Host "v$version is already released."; exit 0 }

# A release that was taken back (its tag stays) must not come back with the next change: every PC would install it.
$refs = @(gh api "repos/$env:GITHUB_REPOSITORY/git/matching-refs/tags/v$version" --jq '.[].ref')
if ($LASTEXITCODE -ne 0) { Write-Host "::error::Couldn't read the tags"; exit 1 }
if ($refs -contains "refs/tags/v$version") { Write-Host "::error::v$version was released before and taken back: raise VERSION"; exit 1 }

$ErrorActionPreference = 'Stop'
$setup = Get-Item -LiteralPath (Join-Path $root "dist\UpdateWindows-Setup-$version.exe")
$notes = Get-ReleaseNotes (Join-Path $root 'CHANGELOG.md') $version
$hash = (Get-FileHash -LiteralPath $setup.FullName -Algorithm SHA256).Hash.ToLower()
$notes = "**To install or update:** download **$($setup.Name)** under Assets below and open it. Your settings and reports stay.`n`n$notes"
$notes += "`n`n### If Windows warns you`n`nUpdate Windows is free and not signed, so Windows doesn't know its publisher. If it says " +
    "**Windows protected your PC**, choose *More info*, then *Run anyway*. Only do that for a file from this page. " +
    "To check that you have the real file, compare its SHA-256 " +
    "(``Get-FileHash $($setup.Name)`` in PowerShell):`n`n``````text`n$hash`n``````"
$file = Join-Path ([IO.Path]::GetTempPath()) 'release-notes.md'
[IO.File]::WriteAllText($file, $notes, (New-Object Text.UTF8Encoding($false)))
$ErrorActionPreference = 'Continue'
gh release create "v$version" $setup.FullName --target $env:GITHUB_SHA --title "Update Windows $version" --notes-file $file
exit $LASTEXITCODE
