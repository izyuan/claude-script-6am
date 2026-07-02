# claude-script — 6 AM Claude wake-ping

Wakes this laptop from hibernate at **6:00 AM every day**, sends a Claude Code
message (which starts your subscription's 5-hour usage window early), writes a
morning briefing to a file, and hibernates again.

> **Why hibernate, not shutdown?** Windows cannot wake itself from a true
> shutdown — only a BIOS RTC alarm can do that, and most Lenovo consumer
> laptops don't have one. Hibernate draws ~0 power just like shutdown, but a
> Task Scheduler wake timer *can* power the machine back on from it, and your
> login session survives so the claude CLI has your credentials.

## Files

| File | Purpose |
|---|---|
| `morning-claude.ps1` | The 6 AM payload: wait for network → run `claude -p` → save briefing → hibernate |
| `setup.ps1` | One-time setup (admin): enable hibernate + wake timers, register the scheduled task, create the desktop shortcut |
| `goodnight.ps1` | Your nightly "shutdown" replacement — hibernates instead |
| `test-wake.ps1` | Verifies your hardware can actually wake from hibernate |

## Setup (once)

1. Run `setup.ps1` from an elevated PowerShell (it self-elevates if needed).
2. Run `.\test-wake.ps1` — the laptop hibernates and should turn itself back
   on ~4 minutes later. Leave it **plugged in, lid open**.
3. After it wakes, run `.\test-wake.ps1 -Check` to confirm PASS and clean up.

## Nightly routine

Instead of **Start → Shut down**, double-click the **"Goodnight (hibernate)"**
shortcut on your desktop (or run `goodnight.ps1`). That's it — at 6:00 AM the
laptop wakes, sends the message, and hibernates again before you're up.

Outputs land in:

- `briefings\YYYY-MM-DD.md` — what Claude wrote for you this morning
- `logs\morning-YYYY-MM-DD.log` — what the run did (and stderr in `*.stderr.log`)

## Changing what Claude does each morning

Edit the **`EDIT ME`** block at the top of `morning-claude.ps1`:

- `$Prompt` — the task. Default: scan your `C:\GitHub` repos and write a briefing.
- `$Model` — leave `''` for your default, or `'haiku'` for the cheapest possible ping.
- `$AllowedTools` — tools the headless run may use without prompting.

Test any change safely with:

```powershell
.\morning-claude.ps1 -NoHibernate
```

## If the wake test fails

Some Modern Standby laptops can't wake from hibernate on a timer. Fallbacks, in order:

1. **Use sleep overnight instead** — most reliable wake, costs a few percent of
   battery per night. Change the last line of `goodnight.ps1` from `shutdown /h` to:
   ```powershell
   powershell -Command "Add-Type -AssemblyName System.Windows.Forms; [System.Windows.Forms.Application]::SetSuspendState('Suspend', $false, $false)"
   ```
   (Keep `morning-claude.ps1` on `shutdown /h` or change it the same way — waking
   from sleep works either way.)
2. **BIOS RTC alarm** — check BIOS/UEFI setup for "Wake on RTC / Alarm" to boot
   from true power-off at a set time. If yours has it, you can use real shutdown.

## Troubleshooting

- **Didn't wake at 6 AM?** Check Task Scheduler → "Claude Morning Ping" → History,
  and `powercfg /lastwake` after waking it manually. Make sure the laptop was
  hibernated (not shut down!) and ideally plugged in.
- **Woke but no briefing?** Read `logs\morning-<date>.log` — most likely network
  wasn't up in time or the claude CLI needs re-authentication (`claude` once manually).
- **It hibernated while I was using it at 6 AM?** It shouldn't — the script skips
  hibernate when the session is unlocked — but `-NoHibernate` is your friend when testing.
