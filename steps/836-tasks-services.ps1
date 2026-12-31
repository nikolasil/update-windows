# Points out scheduled tasks (outside Windows' own) and services that are new since the last run, with
# who signed their program: apps add them to keep running in the background, and so does unwanted
# software. Only those whose program isn't validly signed are warnings. Changes nothing:
# switch a task off in Task Scheduler, a service in Services (services.msc), or uninstall its app.
@{
    Name = 'Scheduled tasks and services'
    Phase = 'check'
    Parallel = $true
    When = { $Settings.CheckTasksAndServices }
    Run  = {
        $tasks = @(Get-OtherScheduledTasks)
        $services = @(Get-ServiceList)
        $old = Get-StepState 'tasks-services'
        $note = "$($tasks.Count) task(s) outside Windows' own, $($services.Count) services"
        if ($null -ne $old) {
            $newTasks = @(Select-NewItems $old.Tasks $tasks)
            $newServices = @(Select-NewItems $old.Services $services)
            # Only what isn't validly signed is a warning; the rest is still listed, with its signer.
            $say = { param($Line, $Sig) if ($Sig.Status -eq 'Valid') { Write-Host $Line } else { Write-Warning $Line } }
            $taskNames = @(); $serviceNames = @()
            foreach ($t in $newTasks) {
                if (Test-OwnCommand $t.Command) { Write-Host "New scheduled task: this app's own schedule ($($t.Name))"; continue }
                $sig = Get-CommandSigner $t.Command
                & $say "New scheduled task: $($t.Name)$(if (-not $t.Enabled) { ' (switched off)' }): $($t.Command) - $(Format-CommandSigner $sig)" $sig
                $taskNames += "$(Split-Path $t.Name -Leaf)$(if ($sig.Status -eq 'Valid') { " ($($sig.Signer))" })"
            }
            foreach ($s in $newServices) {
                $sig = Get-CommandSigner $s.Command
                & $say "New service: $($s.Name) ($($s.StartMode)): $($s.Command) - $(Format-CommandSigner $sig)" $sig
                $serviceNames += "$($s.Name)$(if ($sig.Status -eq 'Valid') { " ($($sig.Signer))" })"
            }
            if ($taskNames.Count) { $note += "; new task(s): $($taskNames -join ', ')" }
            if ($serviceNames.Count) { $note += "; new service(s): $($serviceNames -join ', ')" }
            if (-not ($newTasks.Count + $newServices.Count)) { Write-Host 'Nothing new since the last run.' }
        } else {
            Write-Host 'First check: from now on, new scheduled tasks and services are pointed out.'
        }
        Write-Host "Scheduled tasks outside Windows' own:"
        foreach ($t in $tasks | Sort-Object Name) { Write-Host ("  {0,-50} {1}" -f $t.Name, $t.Command) }
        Save-StepState 'tasks-services' @{ Tasks = @($tasks | Select-Object Key, Name, Command); Services = @($services | Select-Object Key, Name) }
        Set-StepNote $note
    }
}
