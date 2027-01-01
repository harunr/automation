# Weekly results scorecard, counted from files (no AI guessing): the last 7 days and the 90-day plan so far
# (from PLAN_START, default 2026-12-01), against the weekly targets in state\memory\targets.md.
#   emails sent       outreach.md rows (each email you sent, from Zoho or the app)
#   replies           state\zoho-check.json (replies the Zoho check found)
#   calls booked      Work > I did it "Booked a call", outreach.md status call/meeting, tracker Dashboard
#   clients won       Work > I did it "Won a client", outreach.md status won/client, tracker Dashboard
#   posts published   LinkedIn, Facebook Page, website and YouTube publishes (audit log) plus posts you logged
#   job applications  emailed applications (audit log) plus applications you logged
#   LinkedIn requests the requests you logged
# Writes outbox\reports\<today>-scorecard.json and -scorecard-numbers.md, shows on the Work tab, goes to Outcomora
# (Automation page, agent "scorecard") and to Telegram. lead-data-ads then adds best and worst channel and one change.
param([datetime]$Now = (Get-Date))
. "$PSScriptRoot\lib.ps1"
Import-Env
function Say([string]$t) { [Console]::Out.WriteLine($t) }
$end = $Now.Date; $start = $end.AddDays(-6)
$planStart = [datetime]'2026-12-01'; if ("$env:PLAN_START" -match '^\d{4}-\d{2}-\d{2}$') { $planStart = [datetime]$env:PLAN_START }
$s7 = $start.ToString('yyyy-MM-dd'); $e7 = $end.ToString('yyyy-MM-dd'); $sp = $planStart.ToString('yyyy-MM-dd')
$m = [ordered]@{}
foreach ($k in 'emails_sent', 'replies', 'calls_booked', 'proposals_sent', 'clients_won', 'posts_published', 'job_apps', 'li_requests', 'links_placed', 'comment_replies_personal', 'comment_replies_company') { $m[$k] = [ordered]@{ week = 0; plan = 0 } }
function Add([string]$K, [string]$Date, [int]$N = 1) {
  if ($Date -notmatch '^\d{4}-\d{2}-\d{2}') { return }
  $d = $Date.Substring(0, 10)
  if ($d -ge $s7 -and $d -le $e7) { $m[$K].week += $N }
  if ($d -ge $sp -and $d -le $e7) { $m[$K].plan += $N }
}
# outreach.md: | date | name | email | step | status |
$of = Join-Path $Team 'state\memory\outreach.md'
if (Test-Path $of) {
  foreach ($line in Get-Content $of -Encoding UTF8) {
    $c = @($line.Trim().Trim('|') -split '\|' | ForEach-Object { $_.Trim() })
    if ($c.Count -lt 3 -or $c[0] -notmatch '^\d{4}-\d{2}-\d{2}$' -or $c[2] -notmatch '@') { continue }
    Add 'emails_sent' $c[0]
    $st = if ($c.Count -ge 5) { $c[4].ToLower() } else { '' }
    if ($st -match 'call|meeting') { Add 'calls_booked' $c[0] }
    if ($st -match '\bwon\b|client|signed') { Add 'clients_won' $c[0] }
  }
}
$zf = Join-Path $Team 'state\zoho-check.json'
if (Test-Path $zf) { try { foreach ($r in @((Get-Content $zf -Raw -Encoding UTF8 | ConvertFrom-Json).replied)) { Add 'replies' "$($r.date)" } } catch {} }
# Replies you logged yourself are in zoho-check.json when they carry a lead's email (folder 'logged'); the ones
# without an email are counted from the work log below.
# Things you did yourself (Work > I did it)
$wf = Join-Path $Team 'state\work-log.jsonl'
if (Test-Path $wf) {
  $rows = @(); $removed = @{}
  foreach ($line in Get-Content $wf -Encoding UTF8) { try { $w = $line | ConvertFrom-Json } catch { continue }; if ($w.removed) { $removed["$($w.removed)"] = $true } else { $rows += $w } }
  foreach ($w in $rows) {
    if ($removed.ContainsKey("$($w.id)")) { continue }
    switch ("$($w.kind)") {
      'applied' { if (-not "$($w.fields.draft)") { Add 'job_apps' "$($w.date)" } }
      'posted' { Add 'posts_published' "$($w.date)" }
      'connected' { Add 'li_requests' "$($w.date)" }
      'call' { Add 'calls_booked' "$($w.date)" }
      'won' { Add 'clients_won' "$($w.date)" }
      'proposal' { Add 'proposals_sent' "$($w.date)" }
      'link' { Add 'links_placed' "$($w.date)" }
      'reply' { if (-not "$($w.fields.email)") { Add 'replies' "$($w.date)" } }
      'comment_reply' { if ("$($w.fields.account)" -eq 'company') { Add 'comment_replies_company' "$($w.date)" } else { Add 'comment_replies_personal' "$($w.date)" } }
    }
  }
}
# What the app did after your Approve (audit log)
$af = Join-Path $Team 'logs\audit.csv'
if (Test-Path $af) {
  foreach ($r in @(Import-Csv $af -Header 'at', 'job', 'agent', 'engine', 'target', 'action', 'file', 'note' -Encoding UTF8)) {
    switch ("$($r.action)") {
      { $_ -in 'linkedin_published', 'facebook_publish', 'site_publish', 'youtube_upload', 'facebook_video' } {
        $n = 1; if ("$($r.action)" -eq 'linkedin_published' -and "$($r.note)" -match '^(\d+) post') { $n = [int]$Matches[1] }
        Add 'posts_published' "$($r.at)" $n
      }
      'email_sent' { if ("$($r.file)" -match 'job_application') { Add 'job_apps' "$($r.at)" } }
      'zoho_draft' { if ("$($r.file)" -match 'job_application') { Add 'job_apps' "$($r.at)" } }
    }
  }
}
# Your tracker's Dashboard (read-dashboard.ps1) can count calls and clients you keep there; the higher count wins.
$df = Join-Path $Team 'state\dashboard.json'
$fromSheet = @()
if (Test-Path $df) {
  try {
    foreach ($it in @((Get-Content $df -Raw -Encoding UTF8 | ConvertFrom-Json).items)) {
      $w = 0; if ("$($it.week)" -match '^\d+') { $w = [int]$Matches[0] }
      $key = if ("$($it.measure)" -match '(?i)call|meeting') { 'calls_booked' } elseif ("$($it.measure)" -match '(?i)client|won|deal') { 'clients_won' } elseif ("$($it.measure)" -match '(?i)repl') { 'replies' } else { '' }
      if ($key -and $w -gt $m[$key].week) { $m[$key].week = $w; $fromSheet += $key }
    }
  } catch {}
}
# Weekly targets from targets.md ("- Cold emails sent: 30")
$tg = @{}
$tf = Join-Path $Team 'state\memory\targets.md'
if (Test-Path $tf) {
  foreach ($line in Get-Content $tf -Encoding UTF8) {
    if ($line -notmatch '^\s*-\s*(.+?):\s*(\d+)') { continue }
    $label = $Matches[1].ToLower(); $n = [int]$Matches[2]
    $k = if ($label -match 'comment') { if ($label -match 'company|webtricker|page') { 'comment_replies_company' } else { 'comment_replies_personal' } } elseif ($label -match 'proposal|quote') { 'proposals_sent' } elseif ($label -match 'link|backlink|guest') { 'links_placed' } elseif ($label -match 'email') { 'emails_sent' } elseif ($label -match 'repl') { 'replies' } elseif ($label -match 'call|meeting') { 'calls_booked' } elseif ($label -match 'client|won') { 'clients_won' } elseif ($label -match 'post') { 'posts_published' } elseif ($label -match 'job|appl') { 'job_apps' } elseif ($label -match 'connect|request') { 'li_requests' } else { '' }
    if ($k) { $tg[$k] = $n }
  }
}
$labels = [ordered]@{ emails_sent = 'Emails sent'; replies = 'Replies'; calls_booked = 'Calls or meetings booked'; proposals_sent = 'Proposals or quotes sent'; clients_won = 'Clients won'; posts_published = 'Posts published'; job_apps = 'Job applications'; li_requests = 'LinkedIn requests'; links_placed = 'Links placed (free)'; comment_replies_personal = 'Comment replies (Mosharaf)'; comment_replies_company = 'Comment replies (Webtricker page)' }
$weeksSoFar = [Math]::Max(1, [Math]::Ceiling((($end - $planStart).TotalDays + 1) / 7))
$planDay = [int](($end - $planStart).TotalDays) + 1
$rowsOut = @(); $md = New-Object System.Collections.Generic.List[string]
$md.Add("# Results $s7 to $e7 (plan day $planDay of 90)"); $md.Add('')
$md.Add('| Measure | This week | Weekly target | Plan so far | Plan target so far |'); $md.Add('|---|---|---|---|---|')
foreach ($k in $labels.Keys) {
  $t = if ($tg.ContainsKey($k)) { $tg[$k] } else { $null }
  $rowsOut += [ordered]@{ key = $k; label = $labels[$k]; week = $m[$k].week; plan = $m[$k].plan; week_target = $t; plan_target = $(if ($null -ne $t) { $t * $weeksSoFar } else { $null }); source = $(if ($fromSheet -contains $k) { 'tracker' } else { 'app' }) }
  $md.Add("| $($labels[$k]) | $($m[$k].week) | $(if ($null -ne $t) { $t } else { 'not set' }) | $($m[$k].plan) | $(if ($null -ne $t) { $t * $weeksSoFar } else { '' }) |")
}
$md.Add(''); $md.Add('Counted from the outreach log, the Zoho check, Work > I did it, the audit log and your tracker Dashboard. Weekly targets come from state\memory\targets.md.')
# The lead pipeline (pipeline.ps1) goes with it: how many reached each step and the rates between them.
$funnel = $null
$pf = Join-Path $Team 'state\pipeline.json'
if (Test-Path $pf) { try { $funnel = (Get-Content $pf -Raw -Encoding UTF8 | ConvertFrom-Json).funnel } catch {} }
if ($funnel) { $md.Add(''); $md.Add("Pipeline: $($funnel.emailed) emailed, $($funnel.replied) replied, $($funnel.call) call, $($funnel.proposal) proposal, $($funnel.won) won, $($funnel.lost) lost.") }
$card = [ordered]@{ from = $s7; to = $e7; plan_day = $planDay; made = $Now.ToString('s'); rows = $rowsOut; targets_set = [bool]$tg.Count; funnel = $funnel }
$rep = Join-Path $Team 'outbox\reports'; New-Item -ItemType Directory -Force $rep | Out-Null
[IO.File]::WriteAllText((Join-Path $rep "$e7-scorecard.json"), ($card | ConvertTo-Json -Depth 5), (New-Object Text.UTF8Encoding $false))
[IO.File]::WriteAllText((Join-Path $rep "$e7-scorecard-numbers.md"), ($md -join "`r`n"), (New-Object Text.UTF8Encoding $false))
$line = "Week $s7 to ${e7}: " + (@($rowsOut | ForEach-Object { "$($_.label) $($_.week)$(if ($null -ne $_.week_target) { "/$($_.week_target)" })" }) -join ', ') + '.'
if (Use-Outcomora) {
  # The results board on Outcomora (Automation 90D); an Outcomora without the board yet answers 404, which is fine.
  try { Invoke-Outcomora 'Post' '/api/agent/scorecard' $card | Out-Null } catch { $code = try { [int]$_.Exception.Response.StatusCode } catch { 0 }; if ($code -ne 404) { Write-Log 'runner' "scorecard board to Outcomora failed: $($_.Exception.Message)" } }
}
if (Use-Outcomora) { try { Invoke-Outcomora 'Post' '/api/agent/runs' @{ agent = 'scorecard'; ok = $true; summary = "Webtricker AI results. $line" } | Out-Null } catch { Write-Log 'runner' "scorecard to Outcomora failed: $_" } }
Send-Alert "Webtricker AI results. $line" 'summary'
Write-Audit 'scorecard' 'lead-data-ads' '' '' "$e7-scorecard.json" $line
Say $line
