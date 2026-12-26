# Self-test for the desktop app: checks that need Windows itself. Read only: it changes no setting.
# Prints one line per check: CHECK {"name":..,"level":"ok|warn|bad","note":..}
. "$PSScriptRoot\lib.ps1"
function Out-Check([string]$Name, [string]$Level, [string]$Note) {
  [Console]::Out.WriteLine('CHECK ' + (@{ name = $Name; level = $Level; note = $Note } | ConvertTo-Json -Compress))
}

# Sleep on AC power (keep-awake). powercfg prints the value as hex seconds; 0 = never.
try {
  $q = powercfg /query SCHEME_CURRENT SUB_SLEEP STANDBYIDLE 2>$null | Out-String
  $m = [regex]::Match($q, '(?i)AC Power Setting Index:\s*0x([0-9a-f]+)')
  if ($m.Success) {
    $sec = [Convert]::ToInt32($m.Groups[1].Value, 16)
    if ($sec -eq 0) { Out-Check 'PC sleep (plugged in)' 'ok' 'Never' }
    else { Out-Check 'PC sleep (plugged in)' 'warn' "after $([int]($sec / 60)) min: scheduled runs wake the PC, but a run can stop if it sleeps. Settings > System > Power > Sleep: Never" }
  } else { Out-Check 'PC sleep (plugged in)' 'warn' 'could not read the power plan' }
  $w = powercfg /query SCHEME_CURRENT SUB_SLEEP RTCWAKE 2>$null | Out-String
  $m2 = [regex]::Match($w, '(?i)AC Power Setting Index:\s*0x([0-9a-f]+)')
  if ($m2.Success) {
    if ([Convert]::ToInt32($m2.Groups[1].Value, 16) -ge 1) { Out-Check 'Wake timers' 'ok' 'allowed' }
    else { Out-Check 'Wake timers' 'warn' 'off: a run due while the PC sleeps waits until you wake it. Power Options > Sleep > Allow wake timers: Enable' }
  }
} catch { Out-Check 'PC sleep (plugged in)' 'warn' "could not run powercfg: $($_.Exception.Message)" }

# Windows Update active hours (restarts happen outside them).
try {
  $k = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings' -ErrorAction Stop
  if ($null -ne $k.ActiveHoursStart -and $null -ne $k.ActiveHoursEnd) {
    Out-Check 'Windows Update active hours' 'ok' ("{0:00}:00 to {1:00}:00. Restarts for updates happen outside these hours; set them to cover your work day" -f [int]$k.ActiveHoursStart, [int]$k.ActiveHoursEnd)
  } else { Out-Check 'Windows Update active hours' 'warn' 'not set: Settings > Windows Update > Advanced options > Active hours' }
} catch { Out-Check 'Windows Update active hours' 'warn' 'could not read them' }

# Scheduled runs registered.
try {
  $tasks = @(Get-ScheduledTask -TaskPath '\WebtrickerAI\' -ErrorAction Stop)
  $off = @($tasks | Where-Object { $_.State -eq 'Disabled' } | ForEach-Object { $_.TaskName })
  if (-not $tasks.Count) { Out-Check 'Scheduled runs' 'bad' 'none: run ai-team\scripts\register-tasks.ps1 once' }
  elseif ($off.Count) { Out-Check 'Scheduled runs' 'warn' "$($tasks.Count) tasks, disabled: $($off -join ', ')" }
  else { Out-Check 'Scheduled runs' 'ok' "$($tasks.Count) tasks in Task Scheduler > WebtrickerAI" }
} catch { Out-Check 'Scheduled runs' 'bad' 'not found: run ai-team\scripts\register-tasks.ps1 once' }

# Disk space on the drive that holds the repo.
try {
  $drive = (Split-Path -Qualifier $Root).TrimEnd(':')
  $free = (Get-PSDrive $drive -ErrorAction Stop).Free / 1GB
  if ($free -ge 5) { Out-Check 'Disk space' 'ok' ("{0:N0} GB free on {1}:" -f $free, $drive) }
  else { Out-Check 'Disk space' 'bad' ("only {0:N1} GB free on {1}: logs and drafts may fail to save" -f $free, $drive) }
} catch { Out-Check 'Disk space' 'warn' 'could not read it' }

# Git: which branch the app runs from, and whether GitHub has a newer main (fetch only; nothing is changed).
try {
  Push-Location $Root
  $env:GIT_TERMINAL_PROMPT = '0'
  $b = (git rev-parse --abbrev-ref HEAD 2>$null | Out-String).Trim()
  $dirty = @(git status --porcelain --untracked-files=no 2>$null).Count
  $fetched = $false
  $job = Start-Job -ScriptBlock { param($r) Set-Location $r; $env:GIT_TERMINAL_PROMPT = '0'; git fetch --quiet origin main 2>$null; $LASTEXITCODE } -ArgumentList $Root
  if (Wait-Job $job -Timeout 25) { $fetched = ((Receive-Job $job) -eq 0) } else { Stop-Job $job }
  Remove-Job $job -Force -ErrorAction SilentlyContinue
  $behind = 0; $appChanged = $false
  if ($fetched) {
    $behind = [int]((git rev-list --count HEAD..origin/main 2>$null | Out-String).Trim())
    if ($behind -gt 0) { $appChanged = [bool]((git diff --name-only HEAD origin/main -- ai-team/desktop 2>$null | Out-String).Trim()) }
  }
  Pop-Location
  if (-not $b) { Out-Check 'Code version' 'warn' 'git not found or not a git folder' }
  elseif ($b -eq 'HEAD') { Out-Check 'Code version' 'warn' 'on an earlier build (rollback). Back to the newest: cd D:\automation; git switch main; git pull' }
  elseif ($b -ne 'main') { Out-Check 'Code version' 'warn' "on branch $b, not main: git switch main; git pull" }
  elseif ($behind -gt 0) {
    $steps = 'cd D:\automation; git switch main; git pull'
    if ($appChanged) { $steps = 'cd D:\automation\ai-team\scripts; .\build-app.ps1 (pulls, builds and keeps this build so you can go back with rollback.ps1)' }
    Out-Check 'Update ready' 'warn' "GitHub has $behind newer commit(s) on main. In PowerShell: $steps"
  }
  elseif (-not $fetched) { Out-Check 'Code version' 'ok' "main$(if ($dirty) { ", $dirty changed file(s)" }) (could not reach GitHub to check for updates)" }
  else { Out-Check 'Code version' 'ok' "main, up to date with GitHub$(if ($dirty) { ", $dirty changed file(s)" })" }
} catch { Out-Check 'Code version' 'warn' 'git not found' }

# Last backup.
try {
  $bd = Join-Path (Split-Path $Root -Parent) 'automation-backups'
  $bf = Join-Path $Team 'config\backup.json'
  if (Test-Path $bf) { $j = Get-Content $bf -Raw -Encoding UTF8 | ConvertFrom-Json; if ("$($j.dir)".Trim()) { $bd = "$($j.dir)".Trim() } }
  $last = Get-ChildItem $bd -Filter '*.zip' -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^\d{4}-\d{2}-\d{2}\.zip$' } | Sort-Object Name -Descending | Select-Object -First 1
  if (-not $last) { Out-Check 'Backups' 'warn' "none yet in ${bd}: Settings > Backups > Back up now (and register-tasks.ps1 adds the nightly one)" }
  elseif ($last.LastWriteTime -lt (Get-Date).AddDays(-2)) { Out-Check 'Backups' 'warn' "last one $($last.BaseName), more than 2 days old" }
  else { Out-Check 'Backups' 'ok' "last one $($last.BaseName) in $bd" }
} catch { Out-Check 'Backups' 'warn' 'could not read the backup folder' }

# Pause all, days off and quiet hours.
$h = Get-HoursConfig
if (Test-PausedAll) { Out-Check 'Pause all' 'bad' 'ON: nothing runs. Press Resume all at the top' } else { Out-Check 'Pause all' 'ok' 'off' }
Out-Check 'Days off' 'ok' "$(if (@($h.days_off).Count) { @($h.days_off) -join ', ' } else { 'none' }); quiet hours $(if ($h.quiet_start) { "$($h.quiet_start)-$($h.quiet_end)" } else { 'off' })"

# Today's plans: which ran, and whether one was run twice (a second run makes second drafts).
try {
  $rf = Join-Path $Team 'state\plan-runs.json'
  $today = if (Test-Path $rf) { (Get-Content $rf -Raw -Encoding UTF8 | ConvertFrom-Json).$Today } else { $null }
  if (-not $today) { Out-Check "Today's plans" 'ok' 'none ran yet today' }
  else {
    $parts = @(); $lvl = 'ok'
    foreach ($q in $today.PSObject.Properties) {
      $parts += "$($q.Name) $($q.Value.status) $($q.Value.started)$(if ($q.Value.forced) { ' (run again by you)' })"
      if ("$($q.Value.status)" -eq 'running') {
        try { if (((Get-Date) - [datetime]::ParseExact("$Today $($q.Value.started)", 'yyyy-MM-dd HH:mm', $null)).TotalHours -gt 3) { $lvl = 'warn'; $parts[-1] += ' (stuck over 3 hours: check Logs)' } } catch {}
      }
    }
    Out-Check "Today's plans" $lvl ($parts -join '; ')
  }
} catch { Out-Check "Today's plans" 'warn' 'could not read state\plan-runs.json' }

# Last result of each scheduled task (0 = fine; 267011 = has not run yet).
try {
  $badRuns = @()
  foreach ($t in @(Get-ScheduledTask -TaskPath '\WebtrickerAI\' -ErrorAction Stop)) {
    $i = $t | Get-ScheduledTaskInfo
    if ($i.LastTaskResult -ne 0 -and $i.LastTaskResult -ne 267011 -and $i.LastTaskResult -ne 267009) { $badRuns += "$($t.TaskName) ($($i.LastTaskResult), $($i.LastRunTime.ToString('MMM d HH:mm')))" }
  }
  if ($badRuns.Count) { Out-Check 'Scheduled run results' 'warn' "last run ended with an error: $($badRuns -join ', '). Open Logs for that day" }
  else { Out-Check 'Scheduled run results' 'ok' 'every task that ran ended fine' }
} catch {}

# Guards that stop double emails (PR #25).
try {
  $ra = Get-Content (Join-Path $PSScriptRoot 'run-agent.ps1') -Raw
  if ($ra -match 'duplicate_recipient') { Out-Check 'Double-email guard' 'ok' 'on: a second email to one address is flagged, and Zoho gets one per address in 3 days' }
  else { Out-Check 'Double-email guard' 'warn' 'not in this version yet (PR #25): approve follow-ups one by one, never two to one address' }
} catch {}

# Parts that have never run on this PC yet, from the audit log. Each is a one-time check you can do.
try {
  $audit = Join-Path $Team 'logs\audit.csv'
  $acts = @{}
  if (Test-Path $audit) { foreach ($r in (Import-Csv $audit -Encoding UTF8)) { $acts["$($r.Action)"] = $true } }
  $todo = @()
  if (-not $acts['engine_fallback']) { $todo += 'engine fallback (Settings > Engines: switch the first engine off, run one small task, switch it back on)' }
  if (-not $acts['handoff']) { $todo += 'hand-off (Command: lead-engineer with a target, a task that needs two leads)' }
  if (-not $acts['target_inspected']) { $todo += 'site check (Settings > Targets > Add a site > Check site)' }
  if (-not (Test-Path (Join-Path $Team 'state\tracker-batches.jsonl'))) { $todo += 'tracker update (Settings > Tracker > Update tracker now)' }
  if (-not $acts['backup']) { $todo += 'backup (Settings > Backups > Back up now)' }
  if ($todo.Count) { Out-Check 'Not tried on this PC yet' 'warn' ($todo -join '; ') }
  else { Out-Check 'Not tried on this PC yet' 'ok' 'fallback, hand-off, site check, tracker update and backup have all run here' }
} catch {}
