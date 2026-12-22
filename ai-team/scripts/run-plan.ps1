param([Parameter(Mandatory)][ValidateSet('morning','midday','evening','night','weekly_sunday','weekly_saturday','website_new_post','website_refresh')][string]$Plan)
. "$PSScriptRoot\lib.ps1"
Import-Env
$cfg = Get-Content (Join-Path $Team 'config\schedule.json') -Raw | ConvertFrom-Json
$p = $cfg.$Plan
$paused = Get-PausedAgents
Write-Log 'runner' "=== $Plan start ==="
foreach ($s in $p.before) { try { & "$PSScriptRoot\$s" } catch { Write-Log 'runner' "$s failed: $_"; Send-Alert "Webtricker AI: $s failed ($Plan)" } }
foreach ($a in $p.agents) {
  if ($paused -contains $a.agent) { Write-Log 'runner' "$($a.agent) paused, skipped"; continue }
  if ($a.target) {
    $t = Get-Target "$($a.target)"
    if (-not $t -or $t.paused) { Write-Log 'runner' "target $($a.target) missing or paused, $($a.agent) skipped"; continue }
    & "$PSScriptRoot\run-agent.ps1" -Agent $a.agent -Task $a.task -Target "$($a.target)"
  } else {
    & "$PSScriptRoot\run-agent.ps1" -Agent $a.agent -Task $a.task
  }
}
foreach ($s in $p.after) { try { & "$PSScriptRoot\$s" } catch { Write-Log 'runner' "$s failed: $_"; Send-Alert "Webtricker AI: $s failed ($Plan)" } }
$n = (Get-ChildItem (Join-Path $Team "outbox\drafts\$Today") -Filter *.json -ErrorAction SilentlyContinue | Measure-Object).Count
Send-Alert "Webtricker AI $Plan run done. Drafts today: $n. Approve in Outcomora (or outbox\approvals.csv)."
Write-Log 'runner' "=== $Plan end ==="
