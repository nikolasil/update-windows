# Warns about scheduled tasks (outside Windows' own) and services that are new since the last run:
# apps add them to keep running in the background, and so does unwanted software. Changes nothing:
# switch a task off in Task Scheduler, a service in Services (services.msc), or uninstall its app.
@{
    Name = 'Scheduled tasks and services'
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
            foreach ($t in $newTasks) { Write-Warning "New scheduled task: $($t.Name)$(if (-not $t.Enabled) { ' (switched off)' }): $($t.Command)" }
            foreach ($s in $newServices) { Write-Warning "New service: $($s.Name) ($($s.StartMode)): $($s.Command)" }
            if ($newTasks.Count) { $note += "; new task(s): $(($newTasks | ForEach-Object { Split-Path $_.Name -Leaf }) -join ', ')" }
            if ($newServices.Count) { $note += "; new service(s): $(($newServices | ForEach-Object Name) -join ', ')" }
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
