param([Parameter(Mandatory)][ValidateSet('morning','midday','evening','night','weekly_sunday','weekly_saturday','website_new_post','website_refresh')][string]$Plan)
. "$PSScriptRoot\lib.ps1"
Import-Env
$cfg = Get-Content (Join-Path $Team 'config\schedule.json') -Raw | ConvertFrom-Json
$p = $cfg.$Plan
$paused = Get-PausedAgents
if (Test-PausedAll) { Write-Log 'runner' "$Plan skipped: Pause all is on"; Write-Host "Pause all is on. Press Resume all in the app."; exit 0 }
if (Test-DayOff) { Write-Log 'runner' "$Plan skipped: $((Get-Date).DayOfWeek) is a day off (Settings > Days off)"; Write-Host 'Day off, nothing runs.'; exit 0 }
Write-Log 'runner' "=== $Plan start ==="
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
Write-Log 'runner' "=== $Plan end ==="
