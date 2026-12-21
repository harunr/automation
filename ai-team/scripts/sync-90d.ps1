# Today's plan for the desktop app's Today tab: reads (never writes) two places and saves the result to
# ai-team\state\today-plan.json (git-ignored):
#   1. Outcomora's Automation 90D tab: GET /api/agent/today (OUTCOMORA_URL + AGENT_TOKEN in config\.env):
#      today's plan tasks and open earlier ones, jobs waiting on you, schedules due in 24 hours.
#   2. The Plan_3_6M tab of your tracker, through the same Apps Script web app as push-tracker.ps1
#      (TRACKER_WEBHOOK_URL + TRACKER_WEBHOOK_SECRET, action "read"): milestones due in the next 14 days or overdue.
# Each item gets an owner lead from config\plan-owners.json. A source that is not set up is skipped.
. "$PSScriptRoot\lib.ps1"
Import-Env
function Say([string]$Text) { [Console]::Out.WriteLine($Text) }
# Not $today: PowerShell names ignore case, so that would overwrite lib.ps1's $Today string (used in log paths).
$todayDate = [datetime]::ParseExact($Today, 'yyyy-MM-dd', $null)
$items = New-Object System.Collections.Generic.List[object]
$status = [ordered]@{ outcomora = 'off'; plan = 'off' }
$dayNumber = $null

$rules = @(); $sourceOwner = $null
try {
  $po = Get-Content (Join-Path $Team 'config\plan-owners.json') -Raw -Encoding UTF8 | ConvertFrom-Json
  $rules = @($po.rules); $sourceOwner = $po.source_owner
} catch {}
function Get-Owner([string]$Text, [string]$Agent) {
  if ($Agent -match '^lead-[a-z-]+$') { return $Agent }
  $t = " $($Text.ToLower()) "
  foreach ($r in $rules) { foreach ($w in @($r.words)) { if ($w -and $t.Contains("$w".ToLower())) { return "$($r.lead)" } } }
  return 'lead-engineer'
}
function Add-Item($Source, $Id, $Title, $Detail, $Due, [bool]$Overdue, $Owner, $Url) {
  $items.Add([ordered]@{ source = $Source; id = "$Id"; title = "$Title"; detail = "$Detail"; due = "$Due"; overdue = $Overdue
    owner = $Owner; url = "$Url" })
}

# ---- 1. Outcomora Automation 90D ----
if ($env:OUTCOMORA_URL -and $env:AGENT_TOKEN) {
  try {
    $r = Invoke-RestMethod -Method Get -Uri ($env:OUTCOMORA_URL.TrimEnd('/') + "/api/agent/today?date=$Today") `
      -Headers @{ Authorization = "Bearer $($env:AGENT_TOKEN)" } -TimeoutSec 30
    $dayNumber = $r.dayNumber
    foreach ($t in @($r.tasks)) {
      if (-not $t -or $t.is_completed) { continue }
      $over = [int]$t.day_number -lt [int]$r.dayNumber
      Add-Item '90d_task' $t.id $t.title "$($t.category) - $($t.task_time)" "Day $($t.day_number)" $over (Get-Owner "$($t.title) $($t.category)" '') ''
    }
    foreach ($j in @($r.jobs)) {
      if (-not $j) { continue }
      # A draft an agent made stays with that agent; other 90D jobs (job applications) go to source_owner.90d_job.
      $owner = Get-Owner "$($j.title) $($j.platform) $($j.kind)" "$($j.agent)"
      if ("$($j.agent)" -notmatch '^lead-' -and $sourceOwner -and "$($sourceOwner.'90d_job')" -match '^lead-[a-z-]+$') { $owner = "$($sourceOwner.'90d_job')" }
      Add-Item '90d_job' $j.id $j.title "$($j.platform): $($j.reason_for_human)" 'waiting on you' $false $owner $j.target_url
    }
    foreach ($s in @($r.schedules)) {
      if (-not $s) { continue }
      $when = try { ([datetime]$s.scheduled_for).ToLocalTime().ToString('MMM d HH:mm') } catch { "$($s.scheduled_for)" }
      Add-Item '90d_schedule' $s.id $s.title "$($s.kind)" $when $false (Get-Owner "$($s.title) $($s.kind)" '') ''
    }
    $status.outcomora = "ok: $(@($r.tasks).Count) task(s), $(@($r.jobs).Count) job(s), $(@($r.schedules).Count) schedule(s)"
  } catch {
    $code = try { [int]$_.Exception.Response.StatusCode } catch { 0 }
    $status.outcomora = "error: $(Get-Short1 "$($_.Exception.Message)" 200)"
    if ($code -eq 404) { $status.outcomora = 'not ready: Outcomora has no /api/agent/today yet (merge the Outcomora PR)' }
    if ($code -eq 401) { $status.outcomora = 'refused: AGENT_TOKEN in .env does not match Outcomora' }
  }
} else { $status.outcomora = 'off: set OUTCOMORA_URL and AGENT_TOKEN in config\.env' }

# ---- 2. Plan_3_6M tab of the tracker ----
function Get-PlanDates([string]$s) {
  # "2026-12-30", "2026-12-11..16" or "2026-12-16..2026-12-19"
  if ($s -notmatch '^\s*(\d{4})-(\d{2})-(\d{2})(?:\s*\.\.\s*(\S+))?') { return $null }
  $start = [datetime]::new([int]$Matches[1], [int]$Matches[2], [int]$Matches[3])
  $end = $start
  $tail = $Matches[4]
  if ($tail -match '^\d{1,2}$') { try { $end = [datetime]::new($start.Year, $start.Month, [int]$tail) } catch {} }
  elseif ($tail -match '^(\d{4})-(\d{2})-(\d{2})$') { $end = [datetime]::new([int]$Matches[1], [int]$Matches[2], [int]$Matches[3]) }
  return @($start, $end)
}
if ($env:TRACKER_WEBHOOK_URL -and $env:TRACKER_WEBHOOK_SECRET) {
  try {
    $body = @{ secret = $env:TRACKER_WEBHOOK_SECRET; action = 'read'; tab = 'Plan_3_6M' } | ConvertTo-Json
    $r = Invoke-RestMethod -Method Post -Uri $env:TRACKER_WEBHOOK_URL -ContentType 'application/json; charset=utf-8' `
      -Body ([Text.Encoding]::UTF8.GetBytes($body)) -TimeoutSec 60
    if (-not $r.ok) {
      $status.plan = "refused: $($r.error)"
      if ("$($r.error)" -match 'unknown tab') { $status.plan = 'not ready: paste the new tracker-append.gs and deploy a new version' }
    } else {
      $rows = @($r.rows)
      $head = @($rows[0] | ForEach-Object { "$_".Trim().ToLower() })
      $ci = @{ date = [Array]::IndexOf($head, 'date'); what = 1; src = [Array]::IndexOf($head, 'source'); done = [Array]::IndexOf($head, 'done?') }
      for ($k = 0; $k -lt $head.Count; $k++) { if ($head[$k] -match 'milestone|gate|task') { $ci.what = $k; break } }
      if ($ci.date -lt 0) { $ci.date = 0 }
      $n = 0
      for ($i = 1; $i -lt $rows.Count; $i++) {
        $row = @($rows[$i])
        $title = if ($ci.what -lt $row.Count) { "$($row[$ci.what])".Trim() } else { '' }
        if (-not $title) { continue }
        $d = Get-PlanDates "$($row[$ci.date])"
        if (-not $d) { continue }
        $doneText = if ($ci.done -ge 0 -and $ci.done -lt $row.Count) { "$($row[$ci.done])".Trim() } else { '' }
        $done = $doneText -match '^(done|yes|complete|completed|closed)\b'
        if ($done) { continue }
        $over = $d[1] -lt $todayDate
        if (-not $over -and $d[0] -gt $todayDate.AddDays(14)) { continue }
        $src = if ($ci.src -ge 0 -and $ci.src -lt $row.Count) { "$($row[$ci.src])" } else { '' }
        $detail = (@($src, $doneText) | Where-Object { $_ }) -join ' - '
        Add-Item 'plan' "plan-$i" $title $detail "$($row[$ci.date])" $over (Get-Owner $title '') ''
        $n++
      }
      $status.plan = "ok: $n milestone(s) due in 14 days or overdue"
    }
  } catch { $status.plan = "error: $(Get-Short1 "$($_.Exception.Message)" 200)" }
} else { $status.plan = 'off: set TRACKER_WEBHOOK_URL and TRACKER_WEBHOOK_SECRET in config\.env' }

# Windows PowerShell 5.1 throws "Argument types do not match" for @($genericList) inside a hashtable literal,
# so the list becomes a plain array first and the result is filled key by key.
$itemArray = [object[]]$items.ToArray()
$out = [ordered]@{}
$out['synced_at'] = (Get-Date).ToString('yyyy-MM-dd HH:mm')
$out['date'] = $Today
$out['day_number'] = $dayNumber
$out['status'] = $status
$out['items'] = $itemArray
$dir = Join-Path $Team 'state'; New-Item -ItemType Directory -Force $dir | Out-Null
[IO.File]::WriteAllText((Join-Path $dir 'today-plan.json'), ($out | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding $false))
Say "Outcomora 90D: $($status.outcomora)"
Say "Plan_3_6M: $($status.plan)"
Say "Today's plan: $($items.Count) item(s) saved to ai-team\state\today-plan.json"
Write-Log 'sync-90d' "outcomora=$($status.outcomora) plan=$($status.plan) items=$($items.Count)"
