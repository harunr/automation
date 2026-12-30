# Daily Review backlog digest (night run, and Scripts in the app). Reads only: outbox\drafts\<date>\*.json from the
# last -Days days and their status in outbox\approvals.csv (a draft with no row counts as waiting, as in Review).
# Counts drafts waiting for you, how many have waited over 24 hours and over 7 days, and approved drafts that have
# not gone out yet (not in Zoho, not on the site, not posted), by kind. Writes outbox\reports\<date>-backlog.md and
# state\backlog.json, and sends one short Telegram summary when anything waits. Changes no draft.
param([int]$Days = 30, [switch]$NoAlert)
. "$PSScriptRoot\lib.ps1"
Import-Env
function Say([string]$t) { [Console]::Out.WriteLine($t) }

$csv = Join-Path $Team 'outbox\approvals.csv'
$status = @{}
if (Test-Path $csv) {
  foreach ($r in @(Import-Csv $csv -Encoding UTF8)) { if ($r.File) { $status["$($r.Date)|$($r.File)"] = "$($r.Status)" } }
}
$now = Get-Date
$waiting = New-Object System.Collections.Generic.List[object]
$approved = New-Object System.Collections.Generic.List[object]
for ($i = 0; $i -lt $Days; $i++) {
  $day = $now.AddDays(-$i).ToString('yyyy-MM-dd')
  $dir = Join-Path $Team "outbox\drafts\$day"
  if (-not (Test-Path $dir)) { continue }
  # Only the day's own folder: drafts\<date>\skipped holds second versions the runner set aside.
  foreach ($f in @(Get-ChildItem $dir -Filter *.json -File)) {
    $st = $status["$day|$($f.Name)"]
    if (-not $st) { $st = 'Pending' }
    if ($st -notin 'Pending', 'Approved') { continue }
    $kind = ''
    try { $kind = "$((Get-Content $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json).kind)" } catch { $kind = 'unreadable' }
    $item = [pscustomobject]@{ date = $day; file = $f.Name; kind = $(if ($kind) { $kind } else { 'other' }); hours = [int]($now - $f.LastWriteTime).TotalHours }
    if ($st -eq 'Pending') { $waiting.Add($item) } else { $approved.Add($item) }
  }
}
$over24 = @($waiting | Where-Object { $_.hours -ge 24 }).Count
$over7d = @($waiting | Where-Object { $_.hours -ge 168 }).Count
function Get-ByKind($List) { return (@($List | Group-Object kind | Sort-Object Count -Descending | ForEach-Object { "$($_.Count) $($_.Name)" }) -join ', ') }
$wk = Get-ByKind $waiting
$ak = Get-ByKind $approved

$summary = "Review backlog: $($waiting.Count) waiting for you ($over24 over 24 hours, $over7d over 7 days); $($approved.Count) approved but not out yet."
Say $summary
if ($wk) { Say "  Waiting: $wk" }
if ($ak) { Say "  Approved, not out yet: $ak" }

$md = New-Object System.Collections.Generic.List[string]
$md.Add("# Review backlog, $Today"); $md.Add('')
$md.Add("- Waiting for you: $($waiting.Count) ($over24 over 24 hours, $over7d over 7 days)")
$md.Add("- Approved, not out yet: $($approved.Count)")
if ($wk) { $md.Add("- Waiting by kind: $wk") }
if ($ak) { $md.Add("- Approved by kind: $ak") }
$md.Add(''); $md.Add('Oldest waiting:')
foreach ($w in @($waiting | Sort-Object hours -Descending | Select-Object -First 10)) { $md.Add("- $($w.date) $($w.file) ($($w.kind), $($w.hours) h)") }
try {
  $rep = Join-Path $Team "outbox\reports\$Today-backlog.md"
  New-Item -ItemType Directory -Force (Split-Path $rep) | Out-Null
  [IO.File]::WriteAllText($rep, ($md -join "`r`n"), (New-Object System.Text.UTF8Encoding $false))
  $js = [ordered]@{ date = $Today; waiting = $waiting.Count; waiting_over_24h = $over24; waiting_over_7d = $over7d; approved_not_out = $approved.Count; waiting_by_kind = $wk; approved_by_kind = $ak }
  [IO.File]::WriteAllText((Join-Path $Team 'state\backlog.json'), ($js | ConvertTo-Json), (New-Object System.Text.UTF8Encoding $false))
} catch { Write-Log 'runner' "backlog digest not saved: $_" }
Write-Log 'runner' $summary

if (-not $NoAlert -and ($waiting.Count -or $approved.Count)) {
  $msg = "Webtricker AI: $summary"
  if ($wk) { $msg += "`nWaiting: $wk" }
  if ($ak) { $msg += "`nApproved, not out yet: $ak" }
  Send-Alert $msg 'summary' $(if ($over24) { 'open Review in the app (or Outcomora): approve, reject with a reason, or reject old ones with Not now' } else { '' })
}
