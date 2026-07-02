# test-wake.ps1 - go/no-go test: can this laptop wake itself from hibernate?
#
# Step 1:  .\test-wake.ps1
#          Schedules a wake ~4 minutes out, then hibernates the machine.
#          Leave it alone (plugged in, lid open) and watch whether it turns
#          itself back on around the announced time.
# Step 2:  .\test-wake.ps1 -Check
#          After the test, evaluates the result and cleans up the temp task.

param([switch]$Check)

$TaskName   = 'Claude Wake Test'
$Marker     = Join-Path $PSScriptRoot 'logs\wake-test-marker.txt'
$FireAtFile = Join-Path $PSScriptRoot 'logs\wake-test-fireat.txt'

if ($Check) {
    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if (-not (Test-Path $Marker) -and -not $task) {
        Write-Host 'No wake test is in progress (or its result was already checked).'
        Write-Host 'Run  .\test-wake.ps1  to start a new test.'
        exit
    }

    if (Test-Path $Marker) {
        # A marker alone is not proof: verify it was written at the scheduled
        # wake time, not later (e.g. by a run after a manual power-on).
        $onTime = $false
        if (Test-Path $FireAtFile) {
            try {
                $fireAt = [datetime]::Parse((Get-Content $FireAtFile -TotalCount 1))
                $delta  = [math]::Abs(((Get-Item $Marker).LastWriteTime - $fireAt).TotalMinutes)
                if ($delta -le 3) { $onTime = $true }
            } catch {}
        }
        if ($onTime) {
            Write-Host 'PASS - the machine woke itself from hibernate on schedule:' -ForegroundColor Green
            Get-Content $Marker
            Write-Host 'Hibernate overnight is safe to use. You are all set.'
        } else {
            Write-Host 'FAIL - the test task ran, but NOT at the scheduled wake time.' -ForegroundColor Red
            Write-Host 'The machine did not wake itself; the task only ran after a manual power-on.'
            Write-Host 'Fallback: use sleep overnight instead - see the README "If the wake test fails" section.'
        }
    } else {
        Write-Host 'FAIL - no marker file was written.' -ForegroundColor Red
        Write-Host 'This hardware likely cannot wake from hibernate on a timer.'
        Write-Host 'Fallback: use sleep overnight instead - see the README "If the wake test fails" section.'
    }

    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    Remove-Item $Marker, $FireAtFile -ErrorAction SilentlyContinue
    exit
}

$logDir = Split-Path $Marker
if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir | Out-Null }
Remove-Item $Marker, $FireAtFile -ErrorAction SilentlyContinue

$fireAt = (Get-Date).AddMinutes(4)
$action = New-ScheduledTaskAction -Execute 'powershell.exe' `
    -Argument ('-NoProfile -WindowStyle Hidden -Command "Get-Date | Out-File -FilePath ''{0}'' -Encoding utf8"' -f $Marker)
$trigger = New-ScheduledTaskTrigger -Once -At $fireAt
# Deliberately NO -StartWhenAvailable: if the machine fails to wake, the
# trigger must stay missed. Otherwise the marker task would run as catch-up
# the moment you power on manually, and -Check would report a false PASS.
$settings = New-ScheduledTaskSettingsSet -WakeToRun -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Settings $settings -Force | Out-Null
$fireAt.ToString('o') | Out-File -FilePath $FireAtFile -Encoding utf8

Write-Host ("Wake test scheduled for {0:HH:mm:ss}." -f $fireAt) -ForegroundColor Cyan
Write-Host 'Hibernating in 15 seconds. Leave the laptop plugged in with the lid OPEN for ~5 minutes.'
Write-Host ("If it turns itself back on around {0:HH:mm}, the test passed." -f $fireAt)
Write-Host 'Afterwards run:  .\test-wake.ps1 -Check'
Start-Sleep -Seconds 15
shutdown /h
