param([Parameter(Mandatory)][ValidateSet('morning','midday','evening','night','weekly_sunday','weekly_saturday','website_new_post','website_refresh')][string]$Plan, [switch]$Force)
. "$PSScriptRoot\lib.ps1"
Import-Env
$cfg = Get-Content (Join-Path $Team 'config\schedule.json') -Raw | ConvertFrom-Json
$p = $cfg.$Plan
$paused = Get-PausedAgents
if (Test-PausedAll) { Write-Log 'runner' "$Plan skipped: Pause all is on"; Write-Host "Pause all is on. Press Resume all in the app."; exit 0 }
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
foreach ($s in $p.before) { try { & "$PSScriptRoot\$s" } catch { Write-Log 'runner' "$s failed: $_"; Send-Alert "Webtricker AI: $s failed ($Plan)" 'failed' } }
# "target": "*" means every active site in targets.json whose "schedule" lists this plan. "role" picks the lead
# that target names for it in "leads" (for example new_post -> lead-marketing), so each site can use its own lead.
$jobs = @()
foreach ($a in $p.agents) {
  if ("$($a.target)" -ne '*') { $jobs += $a; continue }
  foreach ($tid in Get-TargetIds) {
    $t = Get-Target $tid
    if (-not $t -or $t.paused -or "$($t.type)" -ne 'site') { continue }
    # No "schedule" in the entry: sites the team can write drafts to get both website plans (as before).
    $sched = if ($null -eq $t.schedule) { if (@('agent-api', 'wordpress') -contains "$($t.adapter)") { @('website_new_post', 'website_refresh') } else { @() } } else { @($t.schedule) }
    if ($sched -notcontains $Plan) { continue }
    $who = $a.agent
    if ($a.role -and $t.leads -and "$($t.leads.$($a.role))" -match '^lead-[a-z-]+$') { $who = "$($t.leads.$($a.role))" }
    $jobs += [pscustomobject]@{ agent = $who; target = $tid; task = $a.task }
  }
}
if (-not $jobs.Count) { Write-Log 'runner' "${Plan}: no agent or target to run (no active site lists this plan in its schedule)" }
foreach ($a in $jobs) {
  if (Test-PausedAll) { Write-Log 'runner' "Pause all pressed during $Plan; the rest is skipped"; break }
  if ($paused -contains $a.agent) { Write-Log 'runner' "$($a.agent) paused, skipped"; continue }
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
if (-not (Test-PausedAll)) {
  foreach ($s in $p.after) { try { & "$PSScriptRoot\$s" } catch { Write-Log 'runner' "$s failed: $_"; Send-Alert "Webtricker AI: $s failed ($Plan)" 'failed' } }
}
$n = (Get-ChildItem (Join-Path $Team "outbox\drafts\$Today") -Filter *.json -ErrorAction SilentlyContinue | Measure-Object).Count
# Only when there is something to approve; a run with nothing new sends nothing.
if ($n -gt 0) { Send-Alert "Webtricker AI $Plan run done. Drafts today: $n. Approve them in the app (Drafts tab)." 'summary' }
Write-Audit 'plan_end' '' '' '' '' "$Plan, drafts today $n"
Save-PlanRun $(if (Test-PausedAll) { 'stopped' } else { 'done' })
Exit-Lock $planLock
Write-Log 'runner' "=== $Plan end ==="
