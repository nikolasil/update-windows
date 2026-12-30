# While update.ps1 loads for a window, two threads of its own process get ahead of it: one reads the script files
# that it comes to last, the other loads WPF and makes a few controls (the first ones take longest), thrown away.
# Only time depends on them: what isn't ready, update.ps1 does itself (Get-ScriptFile in lib\StepHelpers.ps1).

# A script file as Get-ScriptFile gives it, for whoever claims it first (Taken: path -> 0 while a thread here reads
# it, 1 once it's update.ps1's).
$WarmUpReader = @'
param($State)
function Read-Ahead([string]$Path) {
    if (-not $State.Taken.TryAdd($Path, 0)) { return }
    $script = $null
    try {
        $text = [IO.File]::ReadAllText($Path); $mistakes = $null
        if ($text -notmatch '[^\x00-\x7F]') {
            $parsed = [Management.Automation.Language.Parser]::ParseInput($text, $Path, [ref]$null, [ref]$mistakes)
            if (-not $mistakes.Count) { $script = $parsed.GetScriptBlock() }
        }
    } finally { [void]$State.Ready.TryAdd($Path, $script) }
    $script
}

'@

# Windows' antivirus looks at a script when it's run first, which for some takes longer than reading it, and not again
# in the other thread. (Those in lib\ only define functions; what Report.ps1 loads is in the list itself.)
$WarmUpScripts = $WarmUpReader + @'
function Get-ScriptFile { {} }
for ($i = $State.Files.Count - 1; $i -ge 0; $i--) { if ($script = Read-Ahead $State.Files[$i]) { . $script } }
foreach ($f in $State.Steps) { [void](Read-Ahead $f) }
# Compiled each time (0.1 s), and used by every window.
. ([Management.Automation.Language.Parser]::ParseFile("$($State.Lib)\Theme.ps1", [ref]$null, [ref]$null).GetScriptBlock())
if ($State.Taken.TryAdd('Add-ThemeType', 0)) { try { Add-ThemeType } finally { $State.Taken['Add-ThemeType'] = 1 } }
'@

$WarmUpControls = $WarmUpReader + @'
try {
    foreach ($f in 'Theme', 'Ui') { if ($script = Read-Ahead "$($State.Lib)\$f.ps1") { . $script } }
    Initialize-Ui
    $page = ConvertFrom-UiXaml '<Grid><StackPanel x:Name="Panel"/></Grid>'
    $page.Resources.MergedDictionaries.Add((Get-UiStyleSet))
    $cards = @((New-UiCard -Icon 0xE713 -Title 'a' -Help 'b' -Fact 'c' -Chevron), (New-UiCard -Icon 0xE713 -Title 'a' -Help 'b' -ButtonText 'c'), (New-UiCard -Icon 0xE713 -Title 'a' -Help 'b' -Switch))
    foreach ($c in $cards) { [void]$page.FindName('Panel').Children.Add($c.Root) }
    Add-UiHandler $cards[1].Button 'Click' { }
    $page.Measure((New-Object Windows.Size 800, 600)); $page.Arrange((New-Object Windows.Rect 0, 0, 800, 600)); $page.UpdateLayout()
} finally {
    # WPF has hidden windows in each thread that uses it. Left there without anyone to answer their messages, they
    # would hold up other programs, for example when Windows' theme changes.
    if ('Windows.Threading.Dispatcher' -as [type]) { [Windows.Threading.Dispatcher]::CurrentDispatcher.InvokeShutdown() }
}
'@

# Starts them. $Root: update.ps1's folder; $Files: the scripts it loads, in its order. Returns what Get-ScriptFile looks at.
function Start-WarmUp([string]$Root, [string[]]$Files) {
    $state = @{
        Lib   = "$Root\lib"
        Files = $Files
        Steps = [IO.Directory]::GetFiles("$Root\steps", '*.ps1')
        Taken = [Collections.Concurrent.ConcurrentDictionary[string, int]]::new([StringComparer]::OrdinalIgnoreCase)
        Ready = [Collections.Concurrent.ConcurrentDictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)
    }
    $state.Shells = @(foreach ($code in $WarmUpScripts, $WarmUpControls) {
        $space = [runspacefactory]::CreateRunspace([initialsessionstate]::CreateDefault2())
        $space.ApartmentState = 'STA'; $space.ThreadOptions = 'UseNewThread'   # which ends with the script
        $shell = [powershell]::Create()
        $shell.Runspace = $space
        [void]$shell.AddScript($code).AddArgument($state)
        $space.OpenAsync()
        $shell
    })
    foreach ($shell in $state.Shells) {
        while ("$($shell.Runspace.RunspaceStateInfo.State)" -in 'BeforeOpen', 'Opening') { [Threading.Thread]::Sleep(1) }
        [void]$shell.BeginInvoke()
    }
    $state
}
