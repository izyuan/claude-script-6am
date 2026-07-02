# goodnight.ps1 - run this (or the desktop shortcut) instead of Start > Shut down.
# Hibernate draws ~0 power like shutdown, but keeps the 6 AM wake timer working
# and preserves your login session so the morning task can run.

$TaskName = 'Claude Morning Ping'
try {
    $info = Get-ScheduledTaskInfo -TaskName $TaskName -ErrorAction Stop
    Write-Host ("Next Claude wake: {0}" -f $info.NextRunTime) -ForegroundColor Cyan
} catch {
    Write-Host "WARNING: scheduled task '$TaskName' not found - run setup.ps1 first." -ForegroundColor Yellow
}

Write-Host 'Hibernating in 5 seconds... close this window to cancel.'
Start-Sleep -Seconds 5
shutdown /h
