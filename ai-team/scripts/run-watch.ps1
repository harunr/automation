# Watchdog for the schedule (the Remote task runs it every 15 minutes). It sends a phone alert (Telegram, and the
# Automation page on Outcomora) when:
#  - a scheduled run did not start within 45 minutes of its time (PC off or asleep, task disabled, PowerShell error),
#  - a run still shows "running" 3 hours after it started (stuck),
#  - a WebtrickerAI task in Task Scheduler ended with an error code.
# Each problem is alerted once. Nothing is started or changed here. Quiet hours hold the alert until they end.
param([datetime]$Now = (Get-Date))
. "$PSScriptRoot\lib.ps1"
Import-Env
if (Test-PausedAll) { return }
$names = @{ morning = 'Morning'; midday = 'Midday'; evening = 'Evening'; night = 'Night'; weekly_sunday = 'SundaySEO'; weekly_saturday = 'Scorecard'; website_new_post = 'WebsiteNewPost'; website_refresh = 'WebsiteRefresh'; affiliate_daily = 'AffiliateDaily' }
$today = $Now.ToString('yyyy-MM-dd')
$seenF = Join-Path $Team 'state\watch-alerts.json'
$seen = @{}; if (Test-Path $seenF) { try { foreach ($p in (Get-Content $seenF -Raw -Encoding UTF8 | ConvertFrom-Json).PSObject.Properties) { $seen[$p.Name] = "$($p.Value)" } } catch {} }
$runs = @{}
$rf = Join-Path $Team 'state\plan-runs.json'
if (Test-Path $rf) { try { $j = Get-Content $rf -Raw -Encoding UTF8 | ConvertFrom-Json; if ($j.$today) { foreach ($q in $j.$today.PSObject.Properties) { $runs[$q.Name] = $q.Value } } } catch {} }
$out = New-Object System.Collections.Generic.List[string]
function Alert([string]$Key, [string]$Text, [string]$Next) {
  if ($seen.ContainsKey($Key)) { return }
  $seen[$Key] = $Now.ToString('s')
  Send-Alert "Webtricker AI: $Text" 'failed' $Next
  $out.Add($Text)
}
$day = $Now.DayOfWeek.ToString().Substring(0, 3)
if (-not (Test-DayOff $Now)) {
  foreach ($r in @((Get-TodoRules).runs)) {
    if (-not $r -or $r.on -eq $false -or @($r.days) -notcontains $day -or "$($r.time)" -notmatch '^\d{2}:\d{2}$') { continue }
    $at = [datetime]::ParseExact("$today $($r.time)", 'yyyy-MM-dd HH:mm', $null)
    $name = if ($names[$r.plan]) { $names[$r.plan] } else { $r.plan }
    $got = $runs["$($r.plan)"]
    if (-not $got -and $Now -gt $at.AddMinutes(45) -and $Now -lt $at.AddHours(12)) {
      Alert "missed|$($r.plan)|$today" "the $name run did not start at $($r.time) today." "check that the PC is on and awake, then press Run now for $name in the app (Settings > Schedule), or in Task Scheduler > WebtrickerAI > $name press Run."
    } elseif ($got -and "$($got.status)" -eq 'running' -and "$($got.started)" -match '^\d{2}:\d{2}$') {
      $st = [datetime]::ParseExact("$today $($got.started)", 'yyyy-MM-dd HH:mm', $null)
      if ($Now -gt $st.AddHours(3)) { Alert "stuck|$($r.plan)|$today" "the $name run has shown running since $($got.started), over 3 hours." "open the app: if Command shows nothing running, press Stop, then Run now for $name (Settings > Schedule)." }
    }
  }
}
# Task Scheduler's own result for each task (Windows only).
if (Get-Command Get-ScheduledTask -ErrorAction SilentlyContinue) {
  foreach ($t in @(Get-ScheduledTask -TaskPath '\WebtrickerAI\' -ErrorAction SilentlyContinue)) {
    try { $i = $t | Get-ScheduledTaskInfo } catch { continue }
    $code = [int64]$i.LastTaskResult
    # 0 = ok, 267009 = running, 267011 = not run yet, 267014 = stopped by you
    if (@(0, 267009, 267011, 267014) -contains $code -or -not $i.LastRunTime -or $i.LastRunTime -lt $Now.AddHours(-24)) { continue }
    Alert "task|$($t.TaskName)|$($i.LastRunTime.ToString('s'))" ("Task Scheduler task $($t.TaskName) ended with error 0x{0:X} at {1:HH:mm}." -f $code, $i.LastRunTime) "open Logs > runner for that time; if it says nothing, run the task once by hand to see the error: Task Scheduler > WebtrickerAI > $($t.TaskName) > Run."
  }
}
$keep = @{}; foreach ($k in $seen.Keys) { try { if (([datetime]$seen[$k]) -gt $Now.AddDays(-3)) { $keep[$k] = $seen[$k] } } catch {} }
New-Item -ItemType Directory -Force (Split-Path $seenF) | Out-Null
[IO.File]::WriteAllText($seenF, ($keep | ConvertTo-Json), (New-Object Text.UTF8Encoding $false))
[Console]::Out.WriteLine("Watch: $($out.Count) new problem(s).$(if ($out.Count) { ' ' + ($out -join ' ') })")
