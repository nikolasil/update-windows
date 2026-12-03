# When C: has less than LargeFolderReportBelowGB free, lists the biggest folders so you can see
# what is using the space (0 = never). Changes nothing. The scan can take a few minutes.
@{
    Name    = 'Disk space report'
    Timeout = 20
    When    = { $Settings.LargeFolderReportBelowGB -gt 0 }
    Run     = {
        $freeGB = [math]::Round((Get-PSDrive $env:SystemDrive.TrimEnd(':')).Free / 1GB, 1)
        if ($freeGB -ge $Settings.LargeFolderReportBelowGB) {
            Write-Host "$freeGB GB free on $env:SystemDrive - no need to look for big folders."
            Set-StepNote "$freeGB GB free"
            return
        }
        Write-Warning "Only $freeGB GB free on $env:SystemDrive."
        $top = @(Show-BiggestFolders "$env:SystemDrive\")
        Set-StepNote "$freeGB GB free; biggest: $(($top | Select-Object -First 3 | ForEach-Object { "$(Split-Path $_.Key -Leaf) $(Format-Size $_.Value)" }) -join ', ')"
    }
}
