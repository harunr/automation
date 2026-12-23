# Today's WhatsApp list: leads who may get a WhatsApp message today, by your rules. Reads only; sends nothing.
#  - WhatsApp is never the first touch: email 1 went out at least 3 days ago (outreach.md) and no reply came
#    (no mail from that address in inbox\mail).
#  - Only a published WhatsApp number: the WhatsApp column of Leads_Final (read through the tracker web app) or of a
#    list you imported (state\leads\leads.csv). A plain phone number is never used.
#  - Not Canada, India, Pakistan or Bangladesh; not suppressed; not messaged on WhatsApp before (Work tab log).
#  - At most 3 a day (minus the ones you already logged today); none on your days off.
# Writes state\whatsapp-candidates.json, which lead-collections drafts from and the Work tab shows.
param([int]$PerDay = 3)
. "$PSScriptRoot\lib.ps1"
Import-Env
function Say([string]$Text) { [Console]::Out.WriteLine($Text) }
$outFile = Join-Path $Team 'state\whatsapp-candidates.json'
$utf8 = New-Object System.Text.UTF8Encoding $false
$skip = 'canada|^ca$|india|^in$|pakistan|^pk$|bangladesh|^bd$'
function Get-Digits([string]$Text) { return ("$Text" -replace '[^\d+]', '') -replace '(?<!^)\+', '' }
function Save-List($Obj) { [IO.File]::WriteAllText($outFile, ($Obj | ConvertTo-Json -Depth 5), $utf8) }

if (Test-DayOff) { Save-List ([ordered]@{ date = $Today; per_day = $PerDay; left = 0; note = 'day off'; items = @() }); Say 'WhatsApp list: day off, none today.'; return }

# Email 1 dates and replies
$first = @{}
$log = Join-Path $Team 'state\memory\outreach.md'
if (Test-Path $log) {
  foreach ($line in Get-Content $log -Encoding UTF8) {
    if ($line -notmatch '^\s*\|\s*(\d{4}-\d{2}-\d{2})\s*\|') { continue }
    $d = $Matches[1]
    $m = [regex]::Match($line, '[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}')
    if (-not $m.Success) { continue }
    $e = $m.Value.ToLower()
    if (-not $first.ContainsKey($e) -or $d -lt $first[$e]) { $first[$e] = $d }
  }
}
$replied = @{}
foreach ($f in Get-ChildItem (Join-Path $Team 'inbox\mail') -Recurse -Filter '*.json' -File -ErrorAction SilentlyContinue) {
  try { $mm = Get-Content $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { continue }
  $a = ([regex]::Match("$($mm.from)", '[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}')).Value.ToLower()
  if ($a) { $replied[$a] = $true }
}
# Already on WhatsApp, and today's count (Work tab log)
$waDone = @{}; $todayCount = 0
$wl = Join-Path $Team 'state\work-log.jsonl'
if (Test-Path $wl) {
  $removed = @{}; $wa = @()
  foreach ($line in Get-Content $wl -Encoding UTF8) {
    try { $x = $line | ConvertFrom-Json } catch { continue }
    if ($x.removed) { $removed["$($x.removed)"] = $true } elseif ("$($x.kind)" -eq 'whatsapp') { $wa += $x }
  }
  foreach ($x in $wa) {
    if ($removed.ContainsKey("$($x.id)")) { continue }
    if ($x.fields.email) { $waDone["$($x.fields.email)".ToLower()] = $true }
    if ($x.fields.phone) { $waDone[(Get-Digits "$($x.fields.phone)")] = $true }
    if ("$($x.date)" -eq $Today) { $todayCount++ }
  }
}
# Leads with a published WhatsApp number
$leads = New-Object System.Collections.Generic.List[object]
$ledger = Join-Path $Team 'state\leads\leads.csv'
if (Test-Path $ledger) {
  foreach ($r in (Import-Csv $ledger -Encoding UTF8)) {
    if ("$($r.WhatsApp)".Trim()) { $leads.Add([pscustomobject]@{ email = "$($r.Email)".ToLower(); name = "$($r.Contact)"; company = "$($r.Company)"; country = "$($r.Country)"; wa = "$($r.WhatsApp)" }) }
  }
}
$fromTracker = $false
if ($env:TRACKER_WEBHOOK_URL -and $env:TRACKER_WEBHOOK_SECRET) {
  try {
    $body = @{ secret = $env:TRACKER_WEBHOOK_SECRET; action = 'read'; tab = 'Leads_Final'; columns = @('Email', 'Contact', 'Company', 'Country', 'WhatsApp (Run2 15 Dec)', 'Status') } | ConvertTo-Json -Compress
    $r = Invoke-RestMethod -Method Post -Uri $env:TRACKER_WEBHOOK_URL -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($body)) -TimeoutSec 120
    if ($r.ok) {
      $fromTracker = $true
      foreach ($row in @($r.rows | Select-Object -Skip 1)) {
        $c = @($row)
        if ("$($c[4])".Trim() -and "$($c[5])" -notmatch '(?i)hold|do not|unsubscribed|bounced') {
          $leads.Add([pscustomobject]@{ email = "$($c[0])".Trim().ToLower(); name = "$($c[1])"; company = "$($c[2])"; country = "$($c[3])"; wa = "$($c[4])" })
        }
      }
    }
  } catch { Say "Could not read Leads_Final ($(Get-Short1 "$($_.Exception.Message)" 120)); using imported lists only." }
}

$cut = (Get-Date).AddDays(-3).ToString('yyyy-MM-dd')
$left = [math]::Max(0, $PerDay - $todayCount)
$items = New-Object System.Collections.Generic.List[object]
$seen = @{}
$why = [ordered]@{ no_email_1_yet = 0; too_soon = 0; replied = 0; country = 0; done_before = 0; suppressed = 0 }
foreach ($l in $leads) {
  $digits = Get-Digits $l.wa
  if ($digits.Length -lt 9 -or $seen.ContainsKey($digits) -or ($l.email -and $seen.ContainsKey($l.email))) { continue }
  $seen[$digits] = $true; if ($l.email) { $seen[$l.email] = $true }
  if (-not $l.email -or -not $first.ContainsKey($l.email)) { $why.no_email_1_yet++; continue }
  if ($first[$l.email] -gt $cut) { $why.too_soon++; continue }
  if ($replied.ContainsKey($l.email)) { $why.replied++; continue }
  if ("$($l.country)".Trim().ToLower() -match $skip) { $why.country++; continue }
  if ($waDone.ContainsKey($l.email) -or $waDone.ContainsKey($digits)) { $why.done_before++; continue }
  if (Test-Suppressed $l.email) { $why.suppressed++; continue }
  $items.Add([ordered]@{ name = $l.name; company = $l.company; email = $l.email; whatsapp = $(if ($digits.StartsWith('+')) { $digits } else { "+$digits" }); country = $l.country; email_1 = $first[$l.email] })
}
$pick = @($items | Sort-Object { $_.email_1 } | Select-Object -First $left)
Save-List ([ordered]@{ date = $Today; per_day = $PerDay; sent_today = $todayCount; left = $left; from_tracker = $fromTracker
  waiting = [math]::Max(0, $items.Count - $pick.Count); skipped = $why; items = $pick })
Say ("WhatsApp list: $($pick.Count) for today (limit $PerDay, $todayCount already sent today). " +
  "Skipped: $($why.no_email_1_yet) no email 1 yet, $($why.too_soon) email 1 under 3 days ago, $($why.replied) replied, $($why.country) country rule, $($why.done_before) messaged before, $($why.suppressed) suppressed.")
