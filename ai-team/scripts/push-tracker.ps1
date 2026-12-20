# Adds new rows from this PC to your Google Sheets tracker through its Apps Script web app
# (ai-team\integrations\tracker-append.gs): outreach log rows, decisions and daily KPIs.
# Append only: the web app only adds rows at the bottom of its own three "AI ..." tabs.
# Does nothing until TRACKER_WEBHOOK_URL and TRACKER_WEBHOOK_SECRET are in config\.env.
. "$PSScriptRoot\lib.ps1"
Import-Env
function Say([string]$Text) { [Console]::Out.WriteLine($Text) }
if (-not $env:TRACKER_WEBHOOK_URL -or -not $env:TRACKER_WEBHOOK_SECRET) {
  Say 'Tracker sync is off: add TRACKER_WEBHOOK_URL and TRACKER_WEBHOOK_SECRET to config\.env (see ai-team\integrations\tracker-append.gs).'
  return
}
$stateFile = Join-Path $Team 'state\tracker-sync.json'
$st = [pscustomobject]@{ outreach = @(); decisions = 0; kpi = @() }
if (Test-Path $stateFile) { try { $st = Get-Content $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch {} }
$sentOut = @{}; foreach ($k in @($st.outreach)) { if ($k) { $sentOut["$k"] = $true } }
$sentKpi = @{}; foreach ($k in @($st.kpi)) { if ($k) { $sentKpi["$k"] = $true } }

function Send-Rows([string]$Tab, $Rows) {
  if (@($Rows).Count -eq 0) { return 0 }
  $body = @{ secret = $env:TRACKER_WEBHOOK_SECRET; tab = $Tab; rows = @($Rows) } | ConvertTo-Json -Depth 6
  $r = Invoke-RestMethod -Method Post -Uri $env:TRACKER_WEBHOOK_URL -ContentType 'application/json; charset=utf-8' `
    -Body ([Text.Encoding]::UTF8.GetBytes($body))
  if (-not $r.ok) { throw "Tracker refused rows for '$Tab': $($r.error)" }
  return [int]$r.added
}

# 1. Outreach rows (key: date|email|step).
$outRows = @(); $outKeys = @()
$log = Join-Path $Team 'state\memory\outreach.md'
if (Test-Path $log) {
  foreach ($line in Get-Content $log -Encoding UTF8) {
    if ($line -notmatch '^\s*\|') { continue }
    $c = $line.Trim().Trim('|').Split('|') | ForEach-Object { $_.Trim() }
    if ($c.Count -lt 5 -or $c[0] -notmatch '^\d{4}-\d{2}-\d{2}$') { continue }
    $key = "$($c[0])|$($c[2].ToLower())|$($c[3])"
    if ($sentOut.ContainsKey($key)) { continue }
    $outRows += ,@($c[0], $c[1], $c[2], $c[3], $c[4]); $outKeys += $key
  }
}
# 2. Decisions ("- yyyy-MM-dd: decision. Why: why."), new lines since the last push.
$decRows = @(); $decTotal = 0
$dec = Join-Path $Team 'state\memory\decisions.md'
if (Test-Path $dec) {
  $lines = @(Get-Content $dec -Encoding UTF8 | Where-Object { $_ -match '^\s*-\s*\d{4}-\d{2}-\d{2}:' })
  $decTotal = $lines.Count
  foreach ($l in ($lines | Select-Object -Skip ([int]$st.decisions))) {
    $m = [regex]::Match($l, '^\s*-\s*(\d{4}-\d{2}-\d{2}):\s*(.*?)(?:\s+Why:\s*(.*))?$')
    $decRows += ,@($m.Groups[1].Value, $m.Groups[2].Value.TrimEnd('.'), $m.Groups[3].Value.TrimEnd('.'))
  }
}
# 3. Daily KPI files from lead-data-ads (outbox\reports\<date>-kpi.json), one row per date, sent once.
$kpiRows = @(); $kpiDates = @()
foreach ($f in Get-ChildItem (Join-Path $Team 'outbox\reports') -Filter '*-kpi.json' -File -ErrorAction SilentlyContinue) {
  try { $k = Get-Content $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { continue }
  if (-not $k.date -or $sentKpi.ContainsKey("$($k.date)")) { continue }
  $kpiRows += ,@($k.date, $k.emails_sent, $k.li_requests, $k.li_posts, $k.job_apps, $k.replies, $k.positive_replies, $k.calls_booked, $k.notes)
  $kpiDates += "$($k.date)"
}

$a = Send-Rows 'AI Outreach Log' $outRows
$b = Send-Rows 'AI Decisions' $decRows
$c2 = Send-Rows 'AI Daily KPIs' $kpiRows
[pscustomobject]@{
  outreach = @(@($st.outreach) + $outKeys | Where-Object { $_ } | Select-Object -Last 5000)
  decisions = $decTotal
  kpi = @(@($st.kpi) + $kpiDates | Where-Object { $_ })
} | ConvertTo-Json -Depth 3 | Set-Content -Path $stateFile -Encoding UTF8
Write-Log 'push' "Tracker: $a outreach, $b decisions, $c2 KPI rows added"
Say "Tracker: added $a outreach row(s), $b decision(s), $c2 KPI row(s)."
