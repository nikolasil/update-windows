# First of all, for update.ps1 and for "Update Windows.exe" (lib\Engine.ps1): where modules come from, and the calendar.

# PowerShell looks for modules in your Documents first, where any program of yours can put one: those of Windows and
# Program Files first instead, as runs are administrator. (Not left out: PowerShell would put them back in front.)
$folders = @(); $own = @()
foreach ($p in $env:PSModulePath.Split(';')) {
    if ($p -like "$env:ProgramFiles\*" -or $p -like "$env:SystemRoot\*") { $folders += $p } elseif ($p) { $own += $p }
}
$env:PSModulePath = ($folders + $own) -join ';'
# Thailand, Saudi Arabia and Iran count years differently: files, logs and the history all use this one.
$culture = [Globalization.CultureInfo]::CurrentCulture
if ($culture.DateTimeFormat.Calendar -isnot [Globalization.GregorianCalendar]) {
    try {
        $culture = $culture.Clone()
        $culture.DateTimeFormat.Calendar = New-Object Globalization.GregorianCalendar
        [Threading.Thread]::CurrentThread.CurrentCulture = $culture
        [Globalization.CultureInfo]::DefaultThreadCurrentCulture = $culture
    } catch { }
}
