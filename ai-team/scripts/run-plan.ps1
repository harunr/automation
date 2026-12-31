param([Parameter(Mandatory)][ValidateSet('morning','midday','evening','night','weekly_sunday','weekly_saturday','website_new_post','website_refresh','affiliate_daily')][string]$Plan, [switch]$Force, [switch]$Manual)
. "$PSScriptRoot\lib.ps1"
Import-Env
$cfg = Get-Content (Join-Path $Team 'config\schedule.json') -Raw | ConvertFrom-Json
$p = $cfg.$Plan
$paused = Get-PausedAgents
if (Test-PausedAll) { Write-Log 'runner' "$Plan skipped: Pause all is on"; Write-Host "Pause all is on. Press Resume all in the app."; exit 0 }
# Settings > Schedule can switch a run off. Task Scheduler still starting it (before you saved there) is skipped; Run now in the app (-Manual) still runs.
$runCfg = @((Get-TodoRules).runs | Where-Object { $_.plan -eq $Plan })[0]
if ($runCfg -and $runCfg.on -eq $false -and -not $Manual) { Write-Log 'runner' "$Plan skipped: switched off in Settings > Schedule"; Write-Host "$Plan is switched off in Settings > Schedule."; exit 0 }
if (Test-DayOff) { Write-Log 'runner' "$Plan skipped: $((Get-Date).DayOfWeek) is a day off (Settings > Days off)"; Write-Host 'Day off, nothing runs.'; exit 0 }
# A plan runs once a day. A second run the same day re-drafts the same emails and posts (on 22 Dec it left a
# second copy of every follow-up), so it only happens with -Force: the app asks you first.
$runsFile = Join-Path $Team 'state\plan-runs.json'
$runs = @{}
if (Test-Path $runsFile) { try { $j = Get-Content $runsFile -Raw -Encoding UTF8 | ConvertFrom-Json; foreach ($d in $j.PSObject.Properties) { $runs[$d.Name] = @{}; foreach ($q in $d.Value.PSObject.Properties) { $runs[$d.Name][$q.Name] = $q.Value } } } catch {} }
function Save-PlanRun([string]$Status) {
  if (-not $runs.ContainsKey($Today)) { $runs[$Today] = @{} }
  $prev = $runs[$Today][$Plan]
  $started = if ($Status -eq 'running' -or -not $prev) { (Get-Date).ToString('HH:mm') } else { "$($prev.started)" }
  $runs[$Today][$Plan] = [ordered]@{ status = $Status; started = $started; ended = $(if ($Status -eq 'running') { '' } else { (Get-Date).ToString('HH:mm') }); forced = [bool]$Force }
  $keep = [ordered]@{}; foreach ($d in ($runs.Keys | Sort-Object -Descending | Select-Object -First 14)) { $keep[$d] = $runs[$d] }
  try { [IO.File]::WriteAllText($runsFile, ($keep | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding $false)) } catch { Write-Log 'runner' "plan-runs.json not saved: $_" }
}
$before = if ($runs.ContainsKey($Today)) { $runs[$Today][$Plan] } else { $null }
if ($before -and -not $Force) {
  $stale = $false
  if ("$($before.status)" -eq 'running') {
    try { $stale = ((Get-Date) - [datetime]::ParseExact("$Today $($before.started)", 'yyyy-MM-dd HH:mm', $null)).TotalHours -gt 3 } catch { $stale = $true }
  }
  if (-not $stale) {
    $msg = "$Plan already ran today (started $($before.started), $($before.status)). Nothing ran, so no second drafts. To run it again on purpose: run-plan.ps1 -Plan $Plan -Force (the app asks you first)."
    Write-Log 'runner' "PLAN-SKIP: $msg"; Write-Audit 'plan_skipped' '' '' '' '' "$Plan already ran today"
    Write-Host "PLAN-SKIP: $msg"; exit 0
  }
}
$planLock = Enter-Lock "plan-$($Plan -replace '_', '-')" 1
if (-not $planLock) { Write-Log 'runner' "$Plan is already running; this start was skipped"; Write-Host "PLAN-SKIP: $Plan is already running right now."; exit 0 }
Save-PlanRun 'running'
Write-Log 'runner' "=== $Plan start$(if ($Force) { ' (run again on purpose)' }) ==="
$env:WT_SCHEDULED = '1'   # hand-offs from scheduled runs also respect days off
Write-Audit 'plan_start' '' '' '' '' $Plan
Send-HeldAlerts
foreach ($s in $p.before) { try { & "$PSScriptRoot\$s" } catch { Write-Log 'runner' "$s failed: $_"; Send-Alert "Webtricker AI: step $s failed in the $Plan run: $(Get-Short1 "$_" 160)" 'failed' 'open Logs > runner for this run; the rest of the run went on. Run it again from Today when fixed' } }
# Today's to-do (scheduled jobs, today's plan, carried P1 work). Each agent job below moves its own item.
try { & "$PSScriptRoot\todo-build.ps1" -Quiet } catch { Write-Log 'runner' "todo-build failed: $_" }
# "target": "*" means every active site in targets.json whose "schedule" lists this plan. "role" picks the lead
# that target names for it in "leads" (for example new_post -> lead-marketing), so each site can use its own lead.
$jobs = @()
$jobNo = 0
foreach ($a in $p.agents) {
  $jobNo++
  $todoId = "run-$($Plan -replace '_', '-')-$jobNo"
  if ("$($a.target)" -ne '*') { $jobs += [pscustomobject]@{ agent = $a.agent; target = $a.target; task = $a.task; todo = $todoId }; continue }
  # "rotate": true (affiliate_daily) runs the job on one of the matching sites per day, in turn by day of the year.
  $siteJobs = @()
  foreach ($tid in Get-TargetIds) {
    $t = Get-Target $tid
    if (-not $t -or $t.paused -or "$($t.type)" -ne 'site') { continue }
    # No "schedule" in the entry: sites the team can write drafts to get both website plans (as before).
    $sched = if ($null -eq $t.schedule) { if (@('agent-api', 'wordpress') -contains "$($t.adapter)") { @('website_new_post', 'website_refresh') } else { @() } } else { @($t.schedule) }
    if ($sched -notcontains $Plan) { continue }
    $who = $a.agent
    if ($a.role -and $t.leads -and "$($t.leads.$($a.role))" -match '^lead-[a-z-]+$') { $who = "$($t.leads.$($a.role))" }
    $siteJobs += [pscustomobject]@{ agent = $who; target = $tid; task = $a.task; todo = $todoId }
  }
  if ($a.rotate -eq $true -and $siteJobs.Count -gt 1) { $siteJobs = @($siteJobs[(Get-Date).DayOfYear % $siteJobs.Count]) }
  $jobs += $siteJobs
}
if (-not $jobs.Count) { Write-Log 'runner' "${Plan}: no agent or target to run (no active site lists this plan in its schedule)" }
foreach ($a in $jobs) {
  if (Test-PausedAll) { Write-Log 'runner' "Pause all pressed during $Plan; the rest is skipped"; break }
  if ($paused -contains $a.agent) { Write-Log 'runner' "$($a.agent) paused, skipped"; Set-TodoItem "$($a.todo)" @{ status = 'blocked'; note = "$($a.agent) is paused (Team)" }; continue }
  $env:WT_TODO_ID = "$($a.todo)"
  if ($a.target) {
    $t = Get-Target "$($a.target)"
    if (-not $t -or $t.paused) { Write-Log 'runner' "target $($a.target) missing or paused, $($a.agent) skipped"; continue }
    $env:WT_JOB_ID = ''; $env:WT_JOB_ATTEMPT = ''
    & "$PSScriptRoot\run-agent.ps1" -Agent $a.agent -Task $a.task -Target "$($a.target)"
  } else {
    $env:WT_JOB_ID = ''; $env:WT_JOB_ATTEMPT = ''
    & "$PSScriptRoot\run-agent.ps1" -Agent $a.agent -Task $a.task
  }
}
$env:WT_TODO_ID = ''
# Then this session's waiting items from today's plan (drafts only, at most max_per_session).
if (@('morning', 'midday', 'evening') -contains $Plan -and -not (Test-PausedAll)) {
  try { & "$PSScriptRoot\todo-work.ps1" -Session $Plan } catch { Write-Log 'runner' "todo-work failed: $_" }
}
if (-not (Test-PausedAll)) {
  foreach ($s in $p.after) { try { & "$PSScriptRoot\$s" } catch { Write-Log 'runner' "$s failed: $_"; Send-Alert "Webtricker AI: step $s failed in the $Plan run: $(Get-Short1 "$_" 160)" 'failed' 'open Logs > runner for this run; the rest of the run went on. Run it again from Today when fixed' } }
}
$n = (Get-ChildItem (Join-Path $Team "outbox\drafts\$Today") -Filter *.json -ErrorAction SilentlyContinue | Measure-Object).Count
# Only when there is something to approve; a run with nothing new sends nothing.
# Only when there is something to look at: "N ready for review", with the to-do items and the drafts waiting.
$pendingNow = 0
try { $csvA = Join-Path $Team 'outbox\approvals.csv'; $pendingRows = if (Test-Path $csvA) { @(Import-Csv $csvA -Encoding UTF8 | Where-Object { $_.Status -eq 'Pending' }).Count } else { 0 }; $pendingNow = $pendingRows } catch {}
$td = Read-Todo
$rev = if ($td) { @($td.items | Where-Object { $_ -and $_.status -eq 'review' }).Count } else { 0 }
$blk = if ($td) { @($td.items | Where-Object { $_ -and $_.status -eq 'blocked' }).Count } else { 0 }
if ($n -gt 0 -or $rev -gt 0) {
  $msg = "Webtricker AI ${Plan}: $rev to-do item(s) ready for review, $n draft(s) made today$(if ($pendingNow) { ", $pendingNow waiting in Review" }). Open Review in the app."
  if ($blk) { $msg += " $blk item(s) blocked: see Today." }
  Send-Alert $msg 'summary'
}
# Night: the end-of-day summary, and open P1 work carried to tomorrow.
if ($Plan -eq 'night') { try { & "$PSScriptRoot\todo-eod.ps1" } catch { Write-Log 'runner' "todo-eod failed: $_" } }
# Phone remote: today's to-do and % to Outcomora, and what you sent from the phone onto the to-do (needs OUTCOMORA_URL).
if (@('morning', 'midday', 'evening', 'night') -contains $Plan) { try { & "$PSScriptRoot\remote-sync.ps1" -Quiet | Out-Null } catch { Write-Log 'runner' "remote-sync failed: $_" } }
Write-Audit 'plan_end' '' '' '' '' "$Plan, drafts today $n"
Save-PlanRun $(if (Test-PausedAll) { 'stopped' } else { 'done' })
Exit-Lock $planLock
Write-Log 'runner' "=== $Plan end ==="
