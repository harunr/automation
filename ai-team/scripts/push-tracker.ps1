# Keeps your Google Sheets tracker up to date from this PC, through its Apps Script web app
# (ai-team\integrations\tracker-append.gs).
#  1. Adds new rows at the bottom of its own three "AI ..." tabs (outreach log, decisions, daily KPIs), as before.
#  2. Updates your own tabs (Outreach_Log, Leads_Final, Send_Queue, Replies_To_Handle, Applications, Content_Calendar,
#     LinkedIn_Requests, Weekly_KPI, Plan_3_6M, SEO_Client_Work, Client_Hunt) by the rules in config\tracker-rules.json, but only the tabs you
#     approved once in the app (Settings > Tracker), and only events from the day you approved a tab onwards.
#     Rows are found by their key columns (for example Email); rows are never deleted; formula cells are never
#     overwritten; every written cell goes to the "AI Change Log" tab with its old value, so a batch can be undone.
# -Undo <batch id> puts back the old values of one batch (cells changed since are left alone).
# Does nothing until TRACKER_WEBHOOK_URL and TRACKER_WEBHOOK_SECRET are in config\.env.
param([string]$Undo = '')
. "$PSScriptRoot\lib.ps1"
Import-Env
function Say([string]$Text) { [Console]::Out.WriteLine($Text) }
if (-not $env:TRACKER_WEBHOOK_URL -or -not $env:TRACKER_WEBHOOK_SECRET) {
  Say 'Tracker sync is off: add TRACKER_WEBHOOK_URL and TRACKER_WEBHOOK_SECRET to config\.env (see ai-team\integrations\tracker-append.gs).'
  return
}
$stateDir = Join-Path $Team 'state'; New-Item -ItemType Directory -Force $stateDir | Out-Null
$batchLog = Join-Path $stateDir 'tracker-batches.jsonl'
$utf8 = New-Object System.Text.UTF8Encoding $false

function Invoke-Tracker($Body) {
  $Body['secret'] = $env:TRACKER_WEBHOOK_SECRET
  $json = $Body | ConvertTo-Json -Depth 12 -Compress
  return Invoke-RestMethod -Method Post -Uri $env:TRACKER_WEBHOOK_URL -ContentType 'application/json; charset=utf-8' `
    -Body ([Text.Encoding]::UTF8.GetBytes($json)) -TimeoutSec 120
}
function Add-BatchLog($Obj) {
  [IO.File]::AppendAllText($batchLog, (($Obj | ConvertTo-Json -Depth 6 -Compress) + "`r`n"), $utf8)
}

# ---------- Undo one batch ----------
if ($Undo) {
  if ($Undo -notmatch '^[A-Za-z0-9-]{6,40}$') { Say "Not a batch id: $Undo"; exit 1 }
  $r = Invoke-Tracker ([ordered]@{ action = 'undo'; batch = $Undo })
  if (-not $r.ok) { Say "The tracker refused the undo: $($r.error)"; exit 1 }
  $added = @($r.rows_added_not_removed)
  Add-BatchLog ([ordered]@{ batch = $Undo; undone_at = (Get-Date).ToString('yyyy-MM-dd HH:mm'); restored = [int]$r.restored
    changed_since = [int]$r.changed_since; rows_left = $added.Count })
  Write-Audit -Action 'tracker_undo' -File $Undo -Note "restored $($r.restored), changed since $($r.changed_since)"
  Say "Undo of batch ${Undo}: $($r.restored) cell(s) put back."
  if ([int]$r.changed_since) { Say "$($r.changed_since) cell(s) were changed after that batch, so they were left as they are." }
  if ($added.Count) { Say "Rows that batch added stay (rows are never deleted): $($added -join ', ')." }
  exit 0
}

# ---------- 1. The three AI tabs (append only, as before) ----------
$stateFile = Join-Path $stateDir 'tracker-sync.json'
$st = [pscustomobject]@{ outreach = @(); decisions = 0; kpi = @(); rule_sent = @() }
if (Test-Path $stateFile) { try { $st = Get-Content $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch {} }
$sentOut = @{}; foreach ($k in @($st.outreach)) { if ($k) { $sentOut["$k"] = $true } }
$sentKpi = @{}; foreach ($k in @($st.kpi)) { if ($k) { $sentKpi["$k"] = $true } }
$ruleSent = @{}; foreach ($k in @($st.rule_sent)) { if ($k) { $ruleSent["$k"] = $true } }

function Send-Rows([string]$Tab, $Rows) {
  if (@($Rows).Count -eq 0) { return 0 }
  $r = Invoke-Tracker ([ordered]@{ tab = $Tab; rows = @($Rows) })
  if (-not $r.ok) { throw "Tracker refused rows for '$Tab': $($r.error)" }
  return [int]$r.added
}

# outreach.md rows: | date | name | email | step | status |
$outreach = New-Object System.Collections.Generic.List[object]
$log = Join-Path $Team 'state\memory\outreach.md'
if (Test-Path $log) {
  foreach ($line in Get-Content $log -Encoding UTF8) {
    if ($line -notmatch '^\s*\|') { continue }
    $c = $line.Trim().Trim('|').Split('|') | ForEach-Object { $_.Trim() }
    if ($c.Count -lt 5 -or $c[0] -notmatch '^\d{4}-\d{2}-\d{2}$') { continue }
    $outreach.Add([pscustomobject]@{ date = $c[0]; name = $c[1]; email = $c[2].ToLower(); step = $c[3]; status = $c[4] })
  }
}
$outRows = @(); $outKeys = @()
foreach ($o in $outreach) {
  $key = "$($o.date)|$($o.email)|$($o.step)"
  if ($sentOut.ContainsKey($key)) { continue }
  $outRows += ,@($o.date, $o.name, $o.email, $o.step, $o.status); $outKeys += $key
}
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
$kpis = @()
foreach ($f in Get-ChildItem (Join-Path $Team 'outbox\reports') -Filter '*-kpi.json' -File -ErrorAction SilentlyContinue) {
  try { $k = Get-Content $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { continue }
  if ($k.date) { $kpis += $k }
}
$kpiRows = @(); $kpiDates = @()
foreach ($k in $kpis) {
  if ($sentKpi.ContainsKey("$($k.date)")) { continue }
  $kpiRows += ,@($k.date, $k.emails_sent, $k.li_requests, $k.li_posts, $k.job_apps, $k.replies, $k.positive_replies, $k.calls_booked, $k.notes)
  $kpiDates += "$($k.date)"
}
$a = Send-Rows 'AI Outreach Log' $outRows
$b = Send-Rows 'AI Decisions' $decRows
$c2 = Send-Rows 'AI Daily KPIs' $kpiRows
Say "Tracker AI tabs: added $a outreach row(s), $b decision(s), $c2 KPI row(s)."

# ---------- 2. Your own tabs, by the approved rules ----------
$rulesFile = Join-Path $Team 'config\tracker-rules.json'
$approvalFile = Join-Path $stateDir 'tracker-approval.json'
$rules = @(); $approved = @{}
try { $rules = @((Get-Content $rulesFile -Raw -Encoding UTF8 | ConvertFrom-Json).rules) } catch { Say "Could not read config\tracker-rules.json: $($_.Exception.Message)" }
if (Test-Path $approvalFile) {
  try {
    $ap = Get-Content $approvalFile -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($p in $ap.tabs.PSObject.Properties) { if ($p.Value.approved) { $approved[$p.Name] = "$($p.Value.from)" } }
  } catch {}
}

# Events: event name, a key that is sent once per rule, the event's date, and its fields ({e.field} in the rules).
$events = New-Object System.Collections.Generic.List[object]
function Add-Event([string]$Event, [string]$Key, [string]$Date, $Fields) {
  $events.Add([pscustomobject]@{ event = $Event; key = $Key; date = $Date; e = $Fields })
}
# email_sent: one per outreach.md row
$firstDate = @{}; $lastStep = @{}
foreach ($o in ($outreach | Sort-Object date)) {
  if (-not $firstDate.ContainsKey($o.email)) { $firstDate[$o.email] = $o.date }
  $lastStep[$o.email] = $o.step
}
foreach ($o in $outreach) {
  $n = 0; [void][int]::TryParse("$($o.step)", [ref]$n)
  $next = ([datetime]::ParseExact($o.date, 'yyyy-MM-dd', $null)).AddDays(4).ToString('yyyy-MM-dd')
  $na = if ($n -ge 3) { 'Wait for reply' } else { "Wait for reply; touch $($n + 1) if none" }
  if ($o.status -match 'close|last') { $na = 'Last email sent; wait for reply'; $next = '' }
  Add-Event 'email_sent' "$($o.date)|$($o.email)|$($o.step)" $o.date @{ date = $o.date; name = $o.name; email = $o.email; step = "$($o.step)"
    first_date = $firstDate[$o.email]; next_action = $na; next_date = $next }
}
# reply_received: mail in your inbox (inbox\mail\<date>\*.json) from an address you emailed
foreach ($f in Get-ChildItem (Join-Path $Team 'inbox\mail') -Recurse -Filter '*.json' -File -ErrorAction SilentlyContinue) {
  try { $m = Get-Content $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { continue }
  $addr = ([regex]::Match("$($m.from)", '[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}')).Value.ToLower()
  if (-not $addr -or -not $firstDate.ContainsKey($addr)) { continue }
  $day = $f.Directory.Name
  if ($day -notmatch '^\d{4}-\d{2}-\d{2}$' -or $day -lt $firstDate[$addr]) { continue }
  Add-Event 'reply_received' "reply|$($m.messageId)" $day @{ date = $day; email = $addr; name = ($addr -split '@')[0]
    subject = (Get-Short1 "$($m.subject)" 120); last_step = "$($lastStep[$addr])" }
}
# Drafts you approved: job applications, posts, LinkedIn connection notes (approvals.csv, newest status per file)
$appr = Join-Path $Team 'outbox\approvals.csv'
if (Test-Path $appr) {
  $last = @{}
  foreach ($r in (Import-Csv $appr -Encoding UTF8)) { if ($r.File) { $last["$($r.Date)|$($r.File)"] = $r } }
  foreach ($k in $last.Keys) {
    $r = $last[$k]
    if (@('Approved', 'InZoho') -notcontains "$($r.Status)") { continue }
    $kind = "$($r.Kind)"
    if (@('job_application', 'linkedin_post', 'facebook_post', 'facebook_personal', 'linkedin_connect') -notcontains $kind) { continue }
    $d = $null
    try { $d = Get-Content (Join-Path $Team "outbox\drafts\$($r.Date)\$($r.File)") -Raw -Encoding UTF8 | ConvertFrom-Json } catch {}
    $to = if ($d) { "$($d.to)" } else { "$($r.To)" }
    $toName = if ($d) { "$($d.to_name)" } else { '' }
    $subject = if ($d) { "$($d.subject)" } else { "$($r.Subject)" }
    $body = if ($d) { "$($d.body)" } else { "$($r.Body)" }
    $link = if ($d -and $d.target_url) { "$($d.target_url)" } elseif ($to -match '^https?://') { $to } else { '' }
    $date = "$($r.Date)"
    if ($d -and "$($d.send_after)" -match '^(\d{4}-\d{2}-\d{2})') { $date = $Matches[1] }
    if ($kind -eq 'job_application') {
      $company = if ($toName) { $toName } elseif ($to -and $to -notmatch '^https?://') { $to } else { '(see link)' }
      Add-Event 'application_approved' "draft|$k" "$($r.Date)" @{ date = "$($r.Date)"; company = $company; role = (Get-Short1 $subject 120)
        platform = $(if ($d) { "$($d.channel)" } else { "$($r.Channel)" }); link = $link }
    } elseif ($kind -eq 'linkedin_connect') {
      if ($to -match '^https?://') { Add-Event 'connect_approved' "draft|$k" "$($r.Date)" @{ date = "$($r.Date)"; url = $to; name = $toName } }
    } else {
      $hook = "$(@("$body" -split "`n" | Where-Object { $_.Trim() } | Select-Object -First 1))".Trim()
      $platform = if ($kind -like 'facebook_*') { 'Facebook' } else { 'LinkedIn' }
      Add-Event 'post_approved' "draft|$k" "$($r.Date)" @{ date = $date; platform = $platform; hook = (Get-Short1 $hook 100) }
    }
  }
}
# site_draft: a website draft the team put on your site as an UNPUBLISHED draft (approvals.csv Status InSite):
# one SEO_Client_Work row (Type SEO for your own sites, Client work for a client's).
if (Test-Path $appr) {
  $seen = @{}
  foreach ($r in (Import-Csv $appr -Encoding UTF8)) {
    if (@('InSite', 'Published') -notcontains "$($r.Status)" -or @('blog_post', 'blog_revision', 'landing_page') -notcontains "$($r.Kind)" -or -not $r.File) { continue }
    $k = "$($r.Date)|$($r.File)"; if ($seen.ContainsKey($k)) { continue }; $seen[$k] = $true
    $d = $null
    try { $d = Get-Content (Join-Path $Team "outbox\drafts\$($r.Date)\$($r.File)") -Raw -Encoding UTF8 | ConvertFrom-Json } catch {}
    $tid = if ($d) { "$($d.target)" } else { '' }
    $t = if ($tid) { Get-Target $tid } else { $null }
    $site = if ($t -and $t.name) { "$($t.name)" } elseif ($tid) { $tid } else { 'website' }
    $title = Get-Short1 $(if ($d) { "$($d.subject)" } else { "$($r.Subject)" }) 100
    $what = if ("$($r.Kind)" -eq 'landing_page') { 'Landing page draft' } elseif ("$($r.Kind)" -eq 'blog_revision') { 'Post refresh draft' } elseif ("$($r.Status)" -eq 'Published') { 'New post published' } else { 'New post draft' }
    Add-Event 'site_draft' "site|$k" "$($r.Date)" @{ date = "$($r.Date)"; site = $site; task = "${what}: $title"
      type = $(if ($t -and "$($t.owner)" -eq 'client') { 'Client work' } else { 'SEO' }); link = $(if ($t) { "$($t.site_url)" } else { '' })
      status = 'Draft on site (unpublished, publish it yourself)' }
  }
}
# kpi_day: finished days only, so a day's numbers are added once and complete
foreach ($k in $kpis) {
  if ("$($k.date)" -ge $Today) { continue }
  $f = @{ date = "$($k.date)" }
  foreach ($n in 'emails_sent', 'replies', 'positive_replies', 'calls_booked', 'li_requests', 'li_posts', 'job_apps') {
    $v = 0; [void][double]::TryParse("$($k.$n)", [ref]$v); $f[$n] = "$v"
  }
  Add-Event 'kpi_day' "kpi|$($k.date)" "$($k.date)" $f
}
# "I did it" on a draft (Work tab or Drafts): the same company, role, hook and link the approved-draft rules wrote,
# so the press updates that row instead of adding a second one.
function Add-DraftFields($F, [string]$Day, [string]$File) {
  $d = $null
  try { $d = Get-Content (Join-Path $Team "outbox\drafts\$Day\$File") -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return }
  if (-not $d) { return }
  $to = "$($d.to)"; $toName = "$($d.to_name)"
  $link = if ($d.target_url) { "$($d.target_url)" } elseif ($to -match '^https?://') { $to } else { '' }
  switch ("$($d.kind)") {
    'job_application' {
      $F['company'] = if ($toName) { $toName } elseif ($to -and $to -notmatch '^https?://') { $to } else { '(see link)' }
      $F['role'] = Get-Short1 "$($d.subject)" 120
      if (-not $F['platform']) { $F['platform'] = "$($d.channel)" }
    }
    { $_ -in 'linkedin_post', 'facebook_post', 'facebook_personal' } {
      $hook = "$(@("$($d.body)" -split "`n" | Where-Object { $_.Trim() } | Select-Object -First 1))".Trim()
      $F['hook'] = Get-Short1 $hook 100
      $F['platform'] = if ("$($d.kind)" -like 'facebook_*') { 'Facebook' } else { 'LinkedIn' }
    }
    'linkedin_connect' { if ($to -match '^https?://') { $F['url'] = $to }; if (-not $F['name']) { $F['name'] = $toName } }
    default { if (-not $F['name'] -and $toName) { $F['name'] = $toName } }
  }
  if (-not $F['link'] -and $link) { $F['link'] = $link }
}
# Events the app queued (Done on a Plan_3_6M item, Work tab > I did it): state\tracker-queue.jsonl
$queueFile = Join-Path $stateDir 'tracker-queue.jsonl'
if (Test-Path $queueFile) {
  foreach ($line in Get-Content $queueFile -Encoding UTF8) {
    if (-not $line.Trim()) { continue }
    try { $q = $line | ConvertFrom-Json } catch { continue }
    if (-not $q.event -or -not $q.key) { continue }
    $f = @{}; foreach ($p in $q.fields.PSObject.Properties) { $f[$p.Name] = "$($p.Value)" }
    if ("$($q.event)" -like 'work_*' -and "$($f['draft'])" -match '^(\d{4}-\d{2}-\d{2})\|([A-Za-z0-9._-]+\.json)$') { Add-DraftFields $f $Matches[1] $Matches[2] }
    Add-Event "$($q.event)" "$($q.key)" "$($q.date)" $f
  }
}

function Fill([string]$Text, $E) {
  return [regex]::Replace($Text, '\{e\.([a-z_]+)\}', { param($mm) $v = $E[$mm.Groups[1].Value]; if ($null -eq $v) { '' } else { "$v" } })
}
function Fill-Map($Obj, $E) {
  $h = [ordered]@{}
  if ($null -eq $Obj) { return $h }
  foreach ($p in $Obj.PSObject.Properties) { $h[$p.Name] = Fill "$($p.Value)" $E }
  return $h
}

$changes = New-Object System.Collections.Generic.List[object]
$changeKeys = New-Object System.Collections.Generic.List[string]
$waiting = @{}; $future = 0
foreach ($ev in $events) {
  if ($ev.date -and $ev.date -gt $Today) { $future++; continue }   # dated ahead of today: wait (a sent mail is never in the future)
  foreach ($rule in $rules) {
    if ($rule.event -ne $ev.event) { continue }
    $sk = "$($rule.id)|$($ev.key)"
    if ($ruleSent.ContainsKey($sk)) { continue }
    $tab = "$($rule.tab)"
    if (-not $approved.ContainsKey($tab)) { $waiting[$tab] = 1 + [int]$waiting[$tab]; continue }
    $from = $approved[$tab]
    if ($from -and $ev.date -and $ev.date -lt $from) { $ruleSent[$sk] = $true; continue }   # before you approved this tab: never sent
    $c = [ordered]@{ tab = $tab; mode = "$($rule.mode)"; match = (Fill-Map $rule.match $ev.e); set = (Fill-Map $rule.set $ev.e)
      source = "$($rule.id): $(Get-Short1 $ev.key 80)" }
    if ($rule.lookup) { $c['lookup'] = [ordered]@{ tab = "$($rule.lookup.tab)"; match = (Fill-Map $rule.lookup.match $ev.e); get = (Fill-Map $rule.lookup.get @{}) } }
    if ($rule.if_not_found) {
      $inf = [ordered]@{}
      if ($rule.if_not_found.match) { $inf['match'] = Fill-Map $rule.if_not_found.match $ev.e }
      if ($rule.if_not_found.set) { $inf['set'] = Fill-Map $rule.if_not_found.set $ev.e }
      if ($rule.if_not_found.skip) { $inf['skip'] = $true }
      $c['if_not_found'] = $inf
    }
    $changes.Add($c); $changeKeys.Add($sk)
  }
}

$tot = [ordered]@{ updated = 0; appended = 0; unchanged = 0; skipped = 0; errors = 0 }
$batches = 0; $notReady = $false
for ($i = 0; $i -lt $changes.Count; $i += 150) {
  $part = @($changes | Select-Object -Skip $i -First 150)
  $keys = @($changeKeys | Select-Object -Skip $i -First 150)
  $batch = 'b' + (Get-Date).ToString('yyyyMMddHHmmss') + '-' + ([guid]::NewGuid().ToString('N').Substring(0, 4))
  try { $r = Invoke-Tracker ([ordered]@{ action = 'update'; batch = $batch; changes = $part }) }
  catch { Say "Tracker update failed: $(Get-Short1 "$($_.Exception.Message)" 200)"; $tot.errors += $part.Count; break }
  if (-not $r.ok -or $null -eq $r.results) {
    $notReady = $true
    Say "The tracker did not take updates ($($r.error)). Paste the new tracker-append.gs and deploy a new version (README 5c)."
    break
  }
  $batches++
  $tabs = @{}
  foreach ($res in @($r.results)) {
    $n = [int]$res.n; $s = "$($res.status)"
    if ($s -eq 'updated') { $tot.updated++ } elseif ($s -eq 'appended') { $tot.appended++ } elseif ($s -eq 'unchanged') { $tot.unchanged++ }
    elseif ($s -match '^error|tab not found|column not found|tab not editable') { $tot.errors++; Say "  $($part[$n].tab): $s" } else { $tot.skipped++ }
    if ($s -notmatch '^error|tab not found|tab not editable|column not found') { $ruleSent[$keys[$n]] = $true }
    if ($s -eq 'updated' -or $s -eq 'appended') { $tabs[$part[$n].tab] = 1 + [int]$tabs[$part[$n].tab] }
  }
  if ([int]$r.logged) {
    Add-BatchLog ([ordered]@{ batch = $batch; at = (Get-Date).ToString('yyyy-MM-dd HH:mm'); cells = [int]$r.logged
      tabs = (($tabs.Keys | Sort-Object | ForEach-Object { "$_ $($tabs[$_])" }) -join ', ') })
  }
}

[pscustomobject]@{
  outreach = @(@($st.outreach) + $outKeys | Where-Object { $_ } | Select-Object -Last 5000)
  decisions = $decTotal
  kpi = @(@($st.kpi) + $kpiDates | Where-Object { $_ })
  rule_sent = @($ruleSent.Keys | Select-Object -Last 20000)
} | ConvertTo-Json -Depth 3 | Set-Content -Path $stateFile -Encoding UTF8

$msg = "Your tabs: $($tot.updated) row(s) updated, $($tot.appended) added, $($tot.unchanged) already right, $($tot.skipped) with no matching row"
if ($tot.errors) { $msg += ", $($tot.errors) error(s)" }
Say "$msg."
if ($future) { Say "Held back $future event(s) dated after today (for example an outreach.md row with a planned date); they go once that date comes." }
if ($waiting.Count) { Say ("Waiting for your one-time approval (Settings > Tracker): " + (($waiting.Keys | Sort-Object | ForEach-Object { "$_ ($($waiting[$_]))" }) -join ', ')) }
Write-Log 'push' "Tracker: AI tabs $a/$b/$c2; own tabs updated=$($tot.updated) added=$($tot.appended) unchanged=$($tot.unchanged) skipped=$($tot.skipped) errors=$($tot.errors) batches=$batches waiting=$($waiting.Count)"
if ($notReady) { exit 2 }
