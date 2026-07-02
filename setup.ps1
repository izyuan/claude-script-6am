# setup.ps1 - one-time setup for the 6 AM Claude wake-ping.
# Needs administrator rights (for powercfg). Right-click > Run with PowerShell
# from an elevated window, or let it self-elevate.

$ErrorActionPreference = 'Stop'

$identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host 'Administrator rights required (powercfg changes). Requesting elevation...' -ForegroundColor Yellow
    # Single pre-quoted string: PS 5.1 joins array -ArgumentList unquoted,
    # which breaks -File for any path containing spaces.
    Start-Process powershell.exe -Verb RunAs -ArgumentList (
        '-NoProfile -ExecutionPolicy Bypass -NoExit -File "{0}"' -f $PSCommandPath)
    exit
}

$RepoDir  = $PSScriptRoot
$TaskName = 'Claude Morning Ping'
$WakeTime = '6:00AM'

Write-Host '1/4 Enabling hibernate...'
powercfg /hibernate on

Write-Host '2/4 Enabling wake timers (AC + battery)...'
powercfg /setacvalueindex SCHEME_CURRENT SUB_SLEEP RTCWAKE 1
powercfg /setdcvalueindex SCHEME_CURRENT SUB_SLEEP RTCWAKE 1
powercfg /setactive SCHEME_CURRENT

Write-Host "3/4 Registering scheduled task '$TaskName' (daily $WakeTime, wakes the machine)..."
$scriptPath = Join-Path $RepoDir 'morning-claude.ps1'
$action   = New-ScheduledTaskAction -Execute 'powershell.exe' `
    -Argument ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}"' -f $scriptPath)
$trigger  = New-ScheduledTaskTrigger -Daily -At $WakeTime
$settings = New-ScheduledTaskSettingsSet -WakeToRun -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries -StartWhenAvailable `
    -ExecutionTimeLimit (New-TimeSpan -Minutes 30) -MultipleInstances IgnoreNew
# Interactive logon: hibernate preserves your login session, so the task runs
# inside it and the claude CLI finds your normal credentials.
$taskUser = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" `
    -LogonType Interactive -RunLevel Limited
Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger `
    -Settings $settings -Principal $taskUser -Force | Out-Null

Write-Host "4/4 Creating 'Goodnight (hibernate)' desktop shortcut..."
$desktop = [Environment]::GetFolderPath('Desktop')
$shell   = New-Object -ComObject WScript.Shell
$lnk     = $shell.CreateShortcut((Join-Path $desktop 'Goodnight (hibernate).lnk'))
$lnk.TargetPath   = 'powershell.exe'
$lnk.Arguments    = ('-NoProfile -ExecutionPolicy Bypass -File "{0}"' -f (Join-Path $RepoDir 'goodnight.ps1'))
$lnk.IconLocation = '%SystemRoot%\System32\SHELL32.dll,44'
$lnk.Save()

Write-Host ''
Write-Host 'Setup complete.' -ForegroundColor Green
$info = Get-ScheduledTaskInfo -TaskName $TaskName
Write-Host ("Next run: {0}" -f $info.NextRunTime)
Write-Host 'Now verify wake-from-hibernate works on this laptop:  .\test-wake.ps1'
