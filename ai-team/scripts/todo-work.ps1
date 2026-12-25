# Runs this session's waiting to-do items from today's plan and approved project plans with their lead: P1 first, at most max_per_session
# (config\todo-rules.json). The lead researches, plans and drafts only; drafts wait in Review for you, nothing is sent.
# Without -Session it picks the session by the clock. Scheduled agent jobs are not run here: their own run does them.
param([ValidateSet('', 'morning', 'midday', 'evening')][string]$Session = '')
. "$PSScriptRoot\lib.ps1"
Import-Env
function Say([string]$Text) { [Console]::Out.WriteLine($Text) }
if (Test-PausedAll) { Say 'Pause all is on. Nothing ran.'; exit 0 }
$rules = Get-TodoRules
if (-not $Session) {
  $now = (Get-Date).ToString('HH:mm')
  $Session = if ($now -lt '12:00') { 'morning' } elseif ($now -lt '16:30') { 'midday' } else { 'evening' }
}
& "$PSScriptRoot\todo-build.ps1" -Quiet
$t = Read-Todo
if (-not $t) { Say 'No to-do for today.'; exit 0 }
$paused = Get-PausedAgents
$rank = @{ P1 = 1; P2 = 2; P3 = 3 }
$todo = @($t.items | Where-Object { $_ -and $_.session -eq $Session -and $_.status -eq 'pending' -and @('plan', 'carry', 'gap', 'remote', 'seo_daily') -contains "$($_.source)" -and $paused -notcontains "$($_.lead)" } |
  Sort-Object @{ e = { $rank["$($_.priority)"] } }, title)
$max = [int]$rules.max_per_session; if ($max -lt 1) { $max = 3 }
$todo = @($todo | Select-Object -First $max)
if (-not $todo.Count) { Say "Nothing waiting in $Session."; exit 0 }
Say "To-do, ${Session}: $($todo.Count) item(s) to work on."
foreach ($it in $todo) {
  if (Test-PausedAll) { Say 'Pause all pressed; the rest waits.'; break }
  $task = if ("$($it.task)") { "$($it.task)" } else { "From today's to-do ($($it.priority), $Session): $($it.title)$(if ($it.detail) { ". $($it.detail)" }). Do the part you can: research, plan and draft what is needed so Mosharaf only has to check and approve. Draft only; never send, post or apply. If something only Mosharaf can do blocks it, say so in a NOTE: line. End with the DONE line." }
  $env:WT_JOB_ID = ''; $env:WT_JOB_ATTEMPT = ''; $env:WT_TODO_ID = "$($it.id)"
  try {
    if ("$($it.target)" -match '^[a-z0-9][a-z0-9-]{0,40}$') { & "$PSScriptRoot\run-agent.ps1" -Agent "$($it.lead)" -Task $task -Target "$($it.target)" }
    else { & "$PSScriptRoot\run-agent.ps1" -Agent "$($it.lead)" -Task $task }
  } catch { Set-TodoItem "$($it.id)" @{ status = 'blocked'; note = (Get-Short1 "Stopped: $($_.Exception.Message)" 160) } }
  $env:WT_TODO_ID = ''
}
