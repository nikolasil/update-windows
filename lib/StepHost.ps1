# The PowerShell that steps run in, several of them during a run: started by StepRunner (launcher\StepRunner.cs), which
# sends it the rest over a pipe, and one step after another. Keep it this small: the run that starts it may be of the
# version before (the self-update step).
param([Parameter(Mandatory)][string]$Pipe)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Paths.ps1"
# (Anonymous: whoever is at the other end can't act as this user.)
$stream = [IO.Pipes.NamedPipeClientStream]::new('.', $Pipe, [IO.Pipes.PipeDirection]::InOut, [IO.Pipes.PipeOptions]::Asynchronous, [Security.Principal.TokenImpersonationLevel]::Anonymous)
$stream.Connect(60000)
# As administrator only code from an administrator's pipe, should another program have made one with this name.
$me = New-Object Security.Principal.WindowsPrincipal ([Security.Principal.WindowsIdentity]::GetCurrent())
if ($me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    if ($stream.GetAccessControl().GetOwner([Security.Principal.SecurityIdentifier]).Value -ne 'S-1-5-32-544') { exit 5 }
}
$reader = New-Object IO.BinaryReader $stream
$code = [Reflection.Assembly]::Load($reader.ReadBytes($reader.ReadInt32()))
$code.GetType('UpdateWindowsApp.StepWorker')::Run($stream)
