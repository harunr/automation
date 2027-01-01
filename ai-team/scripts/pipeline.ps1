# Lead pipeline: every lead you emailed, and where it stands: emailed, replied, call, proposal, won (or lost).
# Read from what the app already knows: outreach.md (your emails), the Zoho check (replies and bounces), Work > I did
# it (calls booked, clients won) and approvals.csv (proposals you approved). It changes no mail and no tracker row.
#  - A lead that replied gets one to-do for lead-communication: draft a reply that answers them and offers a call
#    (CALL_LINK in config\.env, a booking page, is used when set). Not when a reply draft to them already exists.
#  - A lead with a call booked and no proposal gets one to-do: draft the proposal (prices only from offers.md).
#  Both are drafts for your Approve; nothing is sent.
# Writes state\pipeline.json (Work > Pipeline, the scorecard and Outcomora). Runs after the Zoho check.
param([switch]$Quiet)
. "$PSScriptRoot\lib.ps1"
Import-Env
function Say([string]$t) { if (-not $Quiet) { [Console]::Out.WriteLine($t) } }
$leads = @{}
function Get-Lead([string]$Email, [string]$Name) {
  $e = "$Email".Trim().ToLower()
  if ($e -notmatch '^[^@\s]+@[^@\s]+\.[a-z]{2,}$') { return $null }
  if (-not $leads.ContainsKey($e)) { $leads[$e] = [ordered]@{ email = $e; name = ''; emails = 0; first_emailed = ''; last_emailed = ''; replied = ''; reply_subject = ''; call = ''; proposal = ''; won = ''; lost = ''; stage = ''; since = ''; next = '' } }
  if ($Name -and -not $leads[$e].name) { $leads[$e].name = (Get-Short1 $Name 80) }
  return $leads[$e]
}
function Max-Date([string]$A, [string]$B) { if ("$A" -gt "$B") { return $A } else { return $B } }

# 1. Your emails: outreach.md | date | name | email | step | status |
$of = Join-Path $Team 'state\memory\outreach.md'
if (Test-Path $of) {
  foreach ($line in Get-Content $of -Encoding UTF8) {
    $c = @($line.Trim().Trim('|') -split '\|' | ForEach-Object { $_.Trim() })
    if ($c.Count -lt 3 -or $c[0] -notmatch '^\d{4}-\d{2}-\d{2}$') { continue }
    $l = Get-Lead $c[2] $c[1]; if (-not $l) { continue }
    $l.emails++
    if (-not $l.first_emailed -or $c[0] -lt $l.first_emailed) { $l.first_emailed = $c[0] }
    $l.last_emailed = Max-Date $l.last_emailed $c[0]
    $st = if ($c.Count -ge 5) { $c[4].ToLower() } else { '' }
    if ($st -match 'lost|not interested|closed|unsubscribe|no thanks|declined') { $l.lost = Max-Date $l.lost $c[0] }
    if ($st -match 'call|meeting') { $l.call = Max-Date $l.call $c[0] }
    if ($st -match '\bwon\b|signed') { $l.won = Max-Date $l.won $c[0] }
  }
}
# 2. Replies and bounces: the Zoho check
$zf = Join-Path $Team 'state\zoho-check.json'
if (Test-Path $zf) {
  try {
    $z = Get-Content $zf -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($r in @($z.replied)) { $l = Get-Lead "$($r.email)" "$($r.name)"; if ($l -and "$($r.date)" -gt $l.replied) { $l.replied = "$($r.date)"; $l.reply_subject = (Get-Short1 "$($r.subject)" 120) } }
    foreach ($b in @($z.bounced)) { $l = Get-Lead "$($b.email)" "$($b.name)"; if ($l) { $l.lost = Max-Date $l.lost "$($b.date)" } }
  } catch {}
}
# 3. Calls and clients you logged (Work > I booked a call / I won a client), matched by email
$wf = Join-Path $Team 'state\work-log.jsonl'
if (Test-Path $wf) {
  $rows = @(); $removed = @{}
  foreach ($line in Get-Content $wf -Encoding UTF8) { try { $w = $line | ConvertFrom-Json } catch { continue }; if ($w.removed) { $removed["$($w.removed)"] = $true } else { $rows += $w } }
  foreach ($w in $rows) {
    if ($removed.ContainsKey("$($w.id)") -or @('call', 'won', 'proposal') -notcontains "$($w.kind)") { continue }
    $e = "$($w.fields.email)"
    if (-not $e -and "$($w.fields.lead)") {
      # No email logged: match the name you typed with one lead of that name.
      $nm = "$($w.fields.lead)".Trim().ToLower()
      $hits = @($leads.Values | Where-Object { $_.name -and $_.name.ToLower() -eq $nm })
      if ($hits.Count -eq 1) { $e = $hits[0].email }
    }
    if (-not $e) { continue }
    $l = Get-Lead $e "$($w.fields.name)"; if (-not $l) { continue }
    if ("$($w.kind)" -eq 'call') { $l.call = Max-Date $l.call "$($w.date)" } elseif ("$($w.kind)" -eq 'proposal') { $l.proposal = Max-Date $l.proposal "$($w.date)" } else { $l.won = Max-Date $l.won "$($w.date)" }
  }
}
# 4. Proposals you approved (kind proposal, to the lead's address)
$csv = Join-Path $Team 'outbox\approvals.csv'
$draftTo = @{}
if (Test-Path $csv) {
  foreach ($r in @(Import-Csv $csv -Encoding UTF8)) {
    $to = "$($r.To)".Trim().ToLower()
    if (-not $to) { continue }
    if (@('Pending', 'Approved', 'InZoho', 'Sent') -contains "$($r.Status)") { $draftTo[$to] = Max-Date $draftTo[$to] "$($r.Date)" }
    if ("$($r.Kind)" -eq 'proposal' -and @('Approved', 'InZoho', 'Sent') -contains "$($r.Status)" -and $leads.ContainsKey($to)) { $leads[$to].proposal = Max-Date $leads[$to].proposal "$($r.Date)" }
  }
}
# Drafts not yet decided count too (a reply draft may already be waiting for you).
for ($n = 0; $n -lt 7; $n++) {
  $day = (Get-Date).Date.AddDays(-$n).ToString('yyyy-MM-dd')
  $dd = Join-Path $Team "outbox\drafts\$day"
  if (-not (Test-Path $dd)) { continue }
  foreach ($f in Get-ChildItem $dd -Filter *.json -File) {
    try { $d = Get-Content $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { continue }
    $to = "$($d.to)".Trim().ToLower(); if ($to) { $draftTo[$to] = Max-Date $draftTo[$to] $day }
  }
}

# Stage: the furthest step reached; a lost lead stays lost unless it moved on after that.
$order = @('emailed', 'replied', 'call', 'proposal', 'won')
foreach ($l in $leads.Values) {
  $stage = 'emailed'; $since = $l.last_emailed
  if ($l.replied) { $stage = 'replied'; $since = $l.replied }
  if ($l.call) { $stage = 'call'; $since = $l.call }
  if ($l.proposal) { $stage = 'proposal'; $since = $l.proposal }
  if ($l.won) { $stage = 'won'; $since = $l.won }
  if ($l.lost -and $stage -ne 'won' -and $l.lost -ge $since) { $stage = 'lost'; $since = $l.lost }
  $l.stage = $stage; $l.since = $since
  $l.next = switch ($stage) {
    'replied' { 'Answer them and offer a call' }
    'call' { 'Send the proposal after the call' }
    'proposal' { 'Follow up on the proposal 3 days after sending it' }
    'emailed' { if ($l.emails -ge 3) { 'No reply after 3 emails: leave it' } else { 'Follow-up from the mail check' } }
    default { '' }
  }
}
$all = @($leads.Values)
$count = [ordered]@{}; foreach ($s in $order + 'lost') { $count[$s] = @($all | Where-Object { $_.stage -eq $s }).Count }
# Reached = at or past a stage (a won lead also replied and had a call).
function Reached([string]$S) { $i = $order.IndexOf($S); return @($all | Where-Object { $order.IndexOf($_.stage) -ge $i -or ($_.stage -eq 'lost' -and (($S -eq 'replied' -and $_.replied) -or ($S -eq 'call' -and $_.call) -or ($S -eq 'proposal' -and $_.proposal))) }).Count }
$emailed = $all.Count; $rep = Reached 'replied'; $cal = Reached 'call'; $pro = Reached 'proposal'; $won = $count['won']
function Pct([int]$A, [int]$B) { if ($B -le 0) { return $null } return [Math]::Round(100.0 * $A / $B, 1) }
$funnel = [ordered]@{ emailed = $emailed; replied = $rep; call = $cal; proposal = $pro; won = $won; lost = $count['lost']
  reply_rate = (Pct $rep $emailed); call_rate = (Pct $cal $rep); proposal_rate = (Pct $pro $cal); win_rate = (Pct $won $pro) }

# To-dos for the next step (drafts only), once per lead and step.
$prevF = Join-Path $Team 'state\pipeline.json'
$prev = @{}; if (Test-Path $prevF) { try { foreach ($x in @((Get-Content $prevF -Raw -Encoding UTF8 | ConvertFrom-Json).leads)) { $prev["$($x.email)"] = "$($x.stage)" } } catch {} }
$added = 0
if (-not (Test-PausedAll)) {
  $want = @()
  foreach ($l in @($all | Where-Object { $_.stage -eq 'replied' -or $_.stage -eq 'call' })) {
    if ($prev[$l.email] -eq $l.stage) { continue }
    # Only fresh steps (last 14 days), and not when a draft to them was made after this step.
    if ($l.since -lt (Get-Date).Date.AddDays(-14).ToString('yyyy-MM-dd')) { continue }
    if ($draftTo[$l.email] -and $draftTo[$l.email] -ge $l.since) { continue }
    $who = if ($l.name) { "$($l.name) <$($l.email)>" } else { $l.email }
    if ($l.stage -eq 'replied') {
      $link = if ("$env:CALL_LINK" -match '^https://') { " Offer a short call with this booking link: $env:CALL_LINK" } else { ' Offer a 20-minute call with two times in their working hours (Mosharaf works 10:00 to 22:00 Dhaka time, never Friday); they can suggest another time' }
      $want += [pscustomobject]@{ key = "pipeline|reply|$($l.email)"; lead = 'lead-communication'; title = "Reply to ${who}: they answered on $($l.since)"
        task = "Pipeline: the lead $who replied on $($l.since) (subject: $($l.reply_subject)). Read their mail in the inbox files, then draft ONE reply email (kind email) in Mosharaf's voice that answers what they asked.$link. Proof and prices only from case-studies.md and offers.md. Draft only." }
    } else {
      $want += [pscustomobject]@{ key = "pipeline|proposal|$($l.email)"; lead = 'lead-communication'; title = "Proposal for $who after the call on $($l.since)"
        task = "Pipeline: Mosharaf had a call with $who on $($l.since). Draft the proposal as kind proposal to $($l.email): their need in their words from the mail thread and the call notes in Work, the scope, the timeline, and prices only from offers.md (if offers.md has no price for it, leave the price for Mosharaf to fill). Draft only." }
    }
  }
  if ($want.Count) {
    $lk = Enter-Lock 'todo' 1
    try {
      $t = Read-Todo
      if (-not $t) { & "$PSScriptRoot\todo-build.ps1" -Quiet; $t = Read-Todo }
      if ($t) {
        $list = New-Object System.Collections.Generic.List[object]
        foreach ($i in @($t.items)) { if ($i) { $list.Add($i) } }
        $now = (Get-Date).ToString('HH:mm')
        $ses = if ($now -lt '12:00') { 'morning' } elseif ($now -lt '16:30') { 'midday' } else { 'evening' }
        foreach ($w in $want) {
          if (@($list | Where-Object { "$($_.key)" -eq $w.key }).Count) { continue }
          $id = 'pl-' + ([guid]::NewGuid().ToString('N').Substring(0, 8))
          $list.Add([pscustomobject][ordered]@{ id = $id; title = (Get-Short1 $w.title 160); detail = 'Pipeline: next step for a lead'; lead = $w.lead; session = $ses
            priority = 'P1'; status = 'pending'; source = 'pipeline'; key = $w.key; done_key = ''; task = (Get-Short1 $w.task 1500); target = ''
            at = ''; note = ''; drafts = 0; run_now = $false; updated = (Get-Date).ToString('s') })
          $added++
        }
        $t.items = [object[]]$list.ToArray()
        Save-Todo $t
      }
    } finally { Exit-Lock $lk }
  }
}
$active = @($all | Where-Object { @('replied', 'call', 'proposal') -contains $_.stage } | Sort-Object { $order.IndexOf($_.stage) }, since -Descending)
$out = [ordered]@{ made = (Get-Date).ToString('s'); funnel = $funnel; counts = $count; leads = @($all | Sort-Object since -Descending | Select-Object -First 400) }
[IO.File]::WriteAllText($prevF, ($out | ConvertTo-Json -Depth 5), (New-Object Text.UTF8Encoding $false))
if ($added) { Write-Audit 'pipeline_todo' 'lead-communication' '' '' '' "$added next step(s) for leads" }
Say ("Pipeline: {0} emailed, {1} replied, {2} call, {3} proposal, {4} won, {5} lost; {6} active; {7} new to-do(s)." -f $emailed, $rep, $cal, $pro, $won, $count['lost'], $active.Count, $added)
