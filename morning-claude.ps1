# morning-claude.ps1
# Runs at 6:00 AM via the "Claude Morning Ping" scheduled task:
# keeps the machine awake, waits for network, sends the daily prompt to
# Claude Code, writes the result to briefings\<date>.md, then hibernates.
#
# Manual test (no hibernate at the end):
#   powershell -ExecutionPolicy Bypass -File .\morning-claude.ps1 -NoHibernate

param(
    [switch]$NoHibernate
)

$ErrorActionPreference = 'Continue'

# ============================================================
# EDIT ME - what Claude does each morning
# ============================================================
$Today   = Get-Date -Format 'yyyy-MM-dd'
$WorkDir = 'C:\GitHub'   # claude runs from here so it can see your repos

$Prompt = @"
Write a short morning briefing for $Today in markdown, and print ONLY the briefing (no preamble).
1. Today's date and day of the week.
2. Scan the git repositories directly under C:\GitHub. For each, report the current branch, whether there are uncommitted changes, and whether there are unpushed commits.
3. Suggest one concrete focus item for today based on what you find.
Keep it under 40 lines.
"@

$Model = ''   # '' = your account default; or e.g. 'haiku' for the cheapest ping

# Tools the headless run may use without prompting (read-only git inspection)
$AllowedTools = 'Bash(git:*),Read,Glob,Grep'

$TimeoutSeconds = 20 * 60   # kill a hung run so the laptop doesn't stay up all day
# ============================================================

$BriefingDir  = Join-Path $PSScriptRoot 'briefings'
$BriefingFile = Join-Path $BriefingDir "$Today.md"
$LogDir       = Join-Path $PSScriptRoot 'logs'
$LogFile      = Join-Path $LogDir "morning-$Today.log"
foreach ($d in @($LogDir, $BriefingDir)) {
    if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d | Out-Null }
}

function Write-Log($msg) {
    "[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $msg |
        Out-File -FilePath $LogFile -Append -Encoding utf8
}

Write-Log "=== morning-claude starting (NoHibernate=$NoHibernate) ==="
$LastWake = ''
try { $LastWake = (powercfg /lastwake) -join ' | '; Write-Log "Last wake: $LastWake" } catch {}

# Only hibernate at the end if this run is a genuine unattended timer wake:
# the session was locked when we started AND the machine resumed from a low
# power state within the last few minutes with a timer as the wake source.
# This protects a machine left running-but-locked overnight (build, download,
# RDP) and a catch-up run that fires right after a manual power-on.
$LockedAtStart = [bool](Get-Process LogonUI -ErrorAction SilentlyContinue)
$TimerWake = $false
try {
    $resume = Get-WinEvent -FilterHashtable @{
        LogName = 'System'; ProviderName = 'Microsoft-Windows-Power-Troubleshooter'
        Id = 1; StartTime = (Get-Date).AddMinutes(-10)
    } -MaxEvents 1 -ErrorAction Stop
    if (($resume.Message -match 'Timer') -or ($LastWake -match 'Timer')) { $TimerWake = $true }
    else { Write-Log ("Recent resume found but wake source is not a timer: " + ($resume.Message -split "`n")[0]) }
} catch {
    Write-Log 'No resume-from-low-power event in the last 10 minutes.'
}
Write-Log "LockedAtStart=$LockedAtStart TimerWake=$TimerWake"

# --- keep the system awake while we work ---------------------------------
# After a timer wake, Windows re-sleeps ~2 minutes later ("unattended sleep
# timeout") unless something requests the system stay on. ES_CONTINUOUS |
# ES_SYSTEM_REQUIRED holds it awake until this process exits or resets it.
$PowerState = Add-Type -Name PowerState -Namespace Win32Kernel -PassThru -MemberDefinition `
    '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint esFlags);'
[void]$PowerState::SetThreadExecutionState([uint32]'0x80000001')

# --- locate claude --------------------------------------------------------
$ClaudeExe = $null
$cmd = Get-Command claude -ErrorAction SilentlyContinue
if ($cmd) { $ClaudeExe = $cmd.Source }
if (-not $ClaudeExe) {
    $fallback = Join-Path $env:USERPROFILE '.local\bin\claude.exe'
    if (Test-Path $fallback) { $ClaudeExe = $fallback }
}
if (-not $ClaudeExe) {
    Write-Log 'ERROR: claude CLI not found on PATH or in ~\.local\bin. Aborting.'
    exit 1
}
Write-Log "Using claude at $ClaudeExe"

# --- wait for network (resume from hibernate can take a while) ------------
$online = $false
$deadline = (Get-Date).AddMinutes(5)
while ((Get-Date) -lt $deadline) {
    try {
        Invoke-WebRequest -Uri 'https://api.anthropic.com' -Method Head -UseBasicParsing -TimeoutSec 10 | Out-Null
        $online = $true; break
    } catch {
        if ($_.Exception.Response) { $online = $true; break }  # any HTTP status proves connectivity
    }
    Write-Log 'Network not ready, retrying in 15s...'
    Start-Sleep -Seconds 15
}

if (-not $online) {
    Write-Log 'ERROR: no network after 5 minutes. Skipping claude run.'
} else {
    Write-Log 'Network OK. Sending prompt to Claude Code...'
    $ErrFile = Join-Path $LogDir "morning-$Today.stderr.log"

    $argString = '-p --allowedTools "{0}"' -f $AllowedTools
    if ($Model) { $argString += ' --model "{0}"' -f $Model }

    # Direct Process invocation: explicit UTF-8 decoding of claude's output
    # (PS 5.1 otherwise garbles emoji/unicode via the OEM codepage), prompt via
    # stdin to avoid quoting issues, and a hard timeout that kills the tree.
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName               = $ClaudeExe
    $psi.Arguments              = $argString
    $psi.WorkingDirectory       = $WorkDir
    $psi.UseShellExecute        = $false
    $psi.CreateNoWindow         = $true
    $psi.RedirectStandardInput  = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError  = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding  = [System.Text.Encoding]::UTF8

    try {
        $proc = [System.Diagnostics.Process]::Start($psi)
        $proc.StandardInput.Write($Prompt)
        $proc.StandardInput.Close()
        # Async reads so neither full pipe buffer can deadlock the wait
        $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
        $stderrTask = $proc.StandardError.ReadToEndAsync()

        if ($proc.WaitForExit($TimeoutSeconds * 1000)) {
            $stdout = $stdoutTask.Result
            $stderr = $stderrTask.Result
            if ($stderr) { $stderr | Out-File -FilePath $ErrFile -Encoding utf8 }
            if ($proc.ExitCode -eq 0 -and $stdout.Trim()) {
                $stdout.Trim() | Out-File -FilePath $BriefingFile -Encoding utf8
                Write-Log "SUCCESS: briefing written to $BriefingFile"
            } else {
                Write-Log "ERROR: claude exited with code $($proc.ExitCode). See $ErrFile"
                if ($stdout.Trim()) { Write-Log ("Output was: " + $stdout.Trim()) }
            }
        } else {
            Write-Log "ERROR: claude run timed out after $($TimeoutSeconds / 60) minutes - killing process tree."
            taskkill /PID $proc.Id /T /F | Out-Null
        }
    } catch {
        Write-Log ("ERROR: failed to run claude: " + $_.Exception.Message)
    }
}

# --- back to hibernate -----------------------------------------------------
[void]$PowerState::SetThreadExecutionState([uint32]'0x80000000')  # release the awake hold

if ($NoHibernate) {
    Write-Log 'NoHibernate set - staying awake.'
} elseif (-not ($TimerWake -and $LockedAtStart)) {
    # Machine was already awake / in use, or this is a catch-up run after a
    # manual power-on - not our wake, so don't yank it away.
    Write-Log 'Not an unattended timer wake - skipping hibernate for safety.'
} elseif (-not (Get-Process LogonUI -ErrorAction SilentlyContinue)) {
    # No lock screen means someone unlocked the machine mid-run - don't yank it away.
    Write-Log 'Session appears unlocked/in use - skipping hibernate for safety.'
} else {
    Write-Log 'Hibernating in 30 seconds...'
    Start-Sleep -Seconds 30
    Write-Log '=== hibernating ==='
    shutdown /h
}
Write-Log '=== done ==='
