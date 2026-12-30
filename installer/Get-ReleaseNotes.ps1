# The part of CHANGELOG.md about one version (under its "## 1.2.0" heading), each point on one line: GitHub shows
# every line break of a release's text. Throws when there is none.
function Get-ReleaseNotes([string]$Path, [string]$Version) {
    $lines = @(Get-Content -LiteralPath $Path -Encoding UTF8)
    $start = [array]::IndexOf($lines, "## $Version")
    if ($start -lt 0) { throw "CHANGELOG.md has no part about $Version." }
    $part = foreach ($line in $lines[($start + 1)..$lines.Count]) { if ($line -like '## *') { break }; $line }
    $text = [regex]::Replace(($part -join "`n").Trim(), '(?<=\S)\n(?! *([-*#|>]|\d+\.)|\n|```) *', ' ')
    if (-not $text) { throw "CHANGELOG.md says nothing about $Version." }
    $text
}
