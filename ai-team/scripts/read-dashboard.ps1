# Reads the Dashboard tab of your tracker (its formulas count your work tabs against the TARGET rows in Weekly_KPI)
# into state\dashboard.json for the Work tab's "Targets vs actual". Reads only; changes nothing in the sheet.
# It also writes outbox\reports\<today>-targets.md (the same table, for the day summary and the night run).
. "$PSScriptRoot\lib.ps1"
Import-Env
function Say([string]$Text) { [Console]::Out.WriteLine($Text) }
if (-not $env:TRACKER_WEBHOOK_URL -or -not $env:TRACKER_WEBHOOK_SECRET) { Say 'Tracker is not set up (TRACKER_WEBHOOK_URL / TRACKER_WEBHOOK_SECRET in config\.env).'; return }
$body = @{ secret = $env:TRACKER_WEBHOOK_SECRET; action = 'read'; tab = 'Dashboard' } | ConvertTo-Json -Compress
try {
  $r = Invoke-RestMethod -Method Post -Uri $env:TRACKER_WEBHOOK_URL -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($body)) -TimeoutSec 120
} catch { Say "Could not read the Dashboard tab: $(Get-Short1 "$($_.Exception.Message)" 160)"; exit 1 }
if (-not $r.ok) { Say "The tracker did not return the Dashboard tab ($($r.error)). Paste the new tracker-append.gs and deploy a new version."; exit 2 }

$rows = @($r.rows); $info = [ordered]@{}; $items = New-Object System.Collections.Generic.List[object]; $inTable = $false
foreach ($row in $rows) {
  $c = @($row | ForEach-Object { "$_".Trim() })
  if ($c.Count -lt 2) { continue }
  if ($c[0] -eq 'Stream' -and $c[1] -eq 'Measure') { $inTable = $true; continue }
  if (-not $inTable) {
    if (@('Today', 'This week', 'Week starts', 'Week ends', 'Month starts', 'Month ends', 'Share of week gone') -contains $c[0]) { $info[$c[0]] = $c[1] }
    continue
  }
  if (-not $c[0] -or -not $c[1] -or $c[1] -match '^Period (from|to)$') { continue }
  $items.Add([ordered]@{ stream = $c[0]; measure = $c[1]; today = $c[2]; week = $c[3]; month = $c[4]; week_target = $c[5]
    month_target = $c[6]; week_status = $c[7]; month_done = $c[8] })
}
if (-not $items.Count) { Say 'The Dashboard tab has no Stream / Measure table.'; exit 1 }
$out = [ordered]@{ read_at = (Get-Date -Format 'yyyy-MM-dd HH:mm'); info = $info; rows = $items }
[IO.File]::WriteAllText((Join-Path $Team 'state\dashboard.json'), ($out | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding $false))
$behind = @($items | Where-Object { $_.week_status -eq 'Behind' })
Say "Dashboard: $($items.Count) measure(s) read; $($behind.Count) behind this week's target."
foreach ($b in $behind) { Say "  Behind: $($b.stream), $($b.measure): $($b.week) of $($b.week_target) this week ($($b.month_done) of the month's target)" }
if ($true) {
  $lines = @("# Targets vs actual, $Today", '', "Week $($info['This week']) ($($info['Week starts']) to $($info['Week ends'])), $($info['Share of week gone']) of the week gone. From the tracker's Dashboard tab.", '',
    '| Stream | Measure | Today | Week | Week target | Status | Month | Month target |', '|---|---|---|---|---|---|---|---|')
  foreach ($i in $items) { $lines += "| $($i.stream) | $($i.measure) | $($i.today) | $($i.week) | $($i.week_target) | $($i.week_status) | $($i.month) | $($i.month_target) |" }
  $dir = Join-Path $Team 'outbox\reports'; New-Item -ItemType Directory -Force $dir | Out-Null
  [IO.File]::WriteAllText((Join-Path $dir "$Today-targets.md"), ($lines -join "`r`n") + "`r`n", (New-Object System.Text.UTF8Encoding $false))
  Say "Report: outbox\reports\$Today-targets.md"
}
