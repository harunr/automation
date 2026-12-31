# Builds today's to-do: ai-team\state\todo\<today>.json (git-ignored). Reads only; sends nothing.
#  1. Each scheduled run due today (config\todo-rules.json "runs"): one item per agent job, in that run's session.
#  2. Today's plan (state\today-plan.json from sync-90d.ps1): one item per plan item, in its lead's session,
#     with P1 (overdue or due today), P2 (due within p2_days, or a job waiting on you) or P3.
#  3. Open P1 work the night run carried over from yesterday (already in today's file).
#  4. The next waiting gaps of each project whose plan you approved (Projects tab), project_gaps_per_day a day.
#  5. New high and medium findings of today's daily SEO check (seo-daily.ps1), 3 a project at most, for lead-seo.
# Run it again at any time: items already there keep their status, session and priority; only new ones are added.
param([switch]$Quiet)
. "$PSScriptRoot\lib.ps1"
Import-Env
function Say([string]$Text) { if (-not $Quiet) { [Console]::Out.WriteLine($Text) } }
$rules = Get-TodoRules
if (-not $rules) { Say 'config\todo-rules.json is missing or not valid JSON. Nothing built.'; exit 1 }
$sched = Get-Content (Join-Path $Team 'config\schedule.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$lk = Enter-Lock 'todo' 1
try {
  $t = Read-Todo
  if (-not $t) { $t = [pscustomobject]@{ date = $Today; built = ''; items = @(); eod = $null; updated = '' } }
  $items = New-Object System.Collections.Generic.List[object]
  foreach ($i in @($t.items)) { if ($i) { $items.Add($i) } }
  $have = @{}; foreach ($i in $items) { $have["$($i.id)"] = 1 }
  # A run that was stopped (Stop, a restart) leaves its item 'running'; after 3 hours it shows as blocked.
  foreach ($i in $items) {
    if ("$($i.status)" -ne 'running' -or "$($i.at)" -notmatch '^\d{2}:\d{2}$') { continue }
    try { if (((Get-Date) - [datetime]::ParseExact("$Today $($i.at)", 'yyyy-MM-dd HH:mm', $null)).TotalHours -gt 3) { $i.status = 'blocked'; Set-TodoField $i 'note' 'Stopped before it finished. Try again.' } } catch {}
  }
  $added = 0
  # task = what the lead is asked to do when it works the item; done_key = the app's key for a plan item you mark Done.
  function Add-Todo([string]$Id, [string]$Title, [string]$Detail, [string]$Lead, [string]$Session, [string]$Priority, [string]$Source, [string]$At, [string]$Key, [string]$Task, [string]$TargetId = '', [string]$DoneKey = '') {
    if ($have.ContainsKey($Id)) { return }
    $script:items.Add([pscustomobject][ordered]@{ id = $Id; title = (Get-Short1 $Title 160); detail = (Get-Short1 $Detail 240); lead = $Lead; session = $Session
      priority = $Priority; status = 'pending'; source = $Source; key = $Key; done_key = $DoneKey; task = (Get-Short1 $Task 1500); target = $TargetId
      at = $At; note = ''; drafts = 0; updated = (Get-Date).ToString('s') })
    $script:have[$Id] = 1; $script:added++
  }
  # 1. scheduled runs due today
  $dow = (Get-Date).ToString('ddd', [Globalization.CultureInfo]::InvariantCulture)
  if (-not (Test-DayOff)) {
    foreach ($r in @($rules.runs)) {
      if (@($r.days) -notcontains $dow -or $r.on -eq $false) { continue }
      # The session follows the run's time (Settings > Schedule can move it).
      $rs = "$($r.session)"
      if ("$($r.time)" -match '^\d{2}:\d{2}$') { $rs = if ("$($r.time)" -lt '12:00') { 'morning' } elseif ("$($r.time)" -lt '16:30') { 'midday' } else { 'evening' } }
      $p = $sched."$($r.plan)"
      if (-not $p) { continue }
      # affiliate_daily only shows when an active site lists it (so nothing waits before the sites are approved).
      if ("$($r.plan)" -eq 'affiliate_daily') {
        $runsIt = $false
        foreach ($tid in Get-TargetIds) { $tt = Get-Target $tid; if ($tt -and -not $tt.paused -and @($tt.schedule) -contains 'affiliate_daily') { $runsIt = $true } }
        if (-not $runsIt) { continue }
      }
      $n = 0
      foreach ($a in @($p.agents)) {
        $n++
        $title = "$($a.task)"
        if ("$($a.target)" -eq '*') { $title = "Website: $title" }
        Add-Todo "run-$($r.plan -replace '_', '-')-$n" $title "Part of the $($r.time) $($r.plan -replace '_', ' ') run" "$($a.agent)" $rs 'P2' 'schedule' "$($r.time)" "$($r.plan)|$n" "$($a.task)" "$($a.target)"
      }
    }
  }
  # 2. today's plan
  $planFile = Join-Path $Team 'state\today-plan.json'
  if (Test-Path $planFile) {
    try { $plan = Get-Content $planFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $plan = $null }
    if ($plan -and "$($plan.date)" -eq $Today) {
      $sha = [Security.Cryptography.SHA1]::Create()
      foreach ($pi in @($plan.items)) {
        if (-not $pi) { continue }
        $k = "$($pi.source)|$($pi.id)"
        $h = (($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($k)) | Select-Object -First 6 | ForEach-Object { $_.ToString('x2') }) -join '')
        $owner = if ("$($pi.owner)" -match '^lead-[a-z-]+$') { "$($pi.owner)" } else { 'lead-engineer' }
        $ses = "$($rules.lead_session.$owner)"; if (@('morning', 'midday', 'evening') -notcontains $ses) { $ses = 'midday' }
        $pri = 'P3'
        $due = $null; try { if ("$($pi.due)" -match '^\d{4}-\d{2}-\d{2}') { $due = [datetime]::ParseExact("$($pi.due)".Substring(0, 10), 'yyyy-MM-dd', $null) } } catch {}
        if ($pi.overdue -or ($due -and $due.Date -le (Get-Date).Date)) { $pri = 'P1' }
        elseif (("$($pi.source)" -eq '90d_job') -or ($due -and ($due.Date - (Get-Date).Date).TotalDays -le [int]$rules.p2_days)) { $pri = 'P2' }
        elseif (-not $due -and "$($pi.source)" -like '90d*') { $pri = 'P2' }
        $det = (@("$($pi.detail)", $(if ($pi.due) { "due $($pi.due)" })) | Where-Object { $_ }) -join ', '
        $dk = if ("$($pi.source)" -eq 'plan') { "plan|$($pi.title)" } else { "$($pi.source)|$(if ("$($pi.id)") { $pi.id } else { $pi.title })" }
        $sesName = "$($rules.sessions.$ses.name)"; if (-not $sesName) { $sesName = $ses }
        $task = "From today's to-do ($pri, $sesName): $($pi.title)$(if ($det) { ". $det" }). Do the part you can: research, plan and draft what is needed so Mosharaf only has to check and approve. Draft only; never send, post or apply. If something only Mosharaf can do blocks it, say so in a NOTE: line. End with the DONE line."
        Add-Todo "plan-$h" "$($pi.title)" $det $owner $ses $pri 'plan' '' $k $task '' $dk
      }
    }
  }
  # 4. approved project plans (config\projects.json from the app's Projects tab): a project whose plan you approved
  #    and that is in Daily work gives its next waiting gaps, P1 first, project_gaps_per_day a day (default 2).
  #    A paused target gives none. The gap moves to Running and then Review as its lead works it.
  $projects = Get-Projects
  if ($projects -and -not (Test-DayOff)) {
    $perDay = 2; if ($rules.project_gaps_per_day -ne $null) { $perDay = [int]$rules.project_gaps_per_day }
    $prank = @{ P1 = 1; P2 = 2; P3 = 3 }
    foreach ($pp in $projects.PSObject.Properties) {
      $pid0 = "$($pp.Name)"; $pm = $pp.Value
      if ($pid0 -notmatch '^[a-z0-9][a-z0-9-]{0,40}$' -or -not $pm -or -not "$($pm.plan_approved)" -or [int]$pm.stage -lt 3) { continue }
      $tg = Get-Target $pid0
      if ($tg -and $tg.paused) { continue }
      $open = @($items | Where-Object { "$($_.key)" -like "gap|$pid0|*" -and @('pending', 'running') -contains "$($_.status)" }).Count
      $room = $perDay - $open
      if ($room -le 0) { continue }
      $book = if ("$($pm.playbook)") { "$($pm.playbook)" } else { 'SEO growth' }
      $goal = ((("$($pm.goal)" -split "`r?`n") | ForEach-Object { $_.Trim() } | Where-Object { $_ }) -join '; ') -replace '\.$', ''
      if (-not $goal) { $goal = 'not set' } elseif ($goal.Length -gt 600) { $goal = $goal.Substring(0, 600) + " ... (full goal list: config\projects.json, project $pid0)" }
      $gaps = @($pm.gaps | Where-Object { $_ -and "$($_.status)" -eq 'pending' -and "$($_.id)" -match '^[a-z0-9-]{1,60}$' -and "$($_.lead)" -match '^lead-[a-z-]+$' } |
        Sort-Object @{ e = { $prank["$($_.priority)"] } }, title)
      foreach ($g in @($gaps | Select-Object -First $room)) {
        $gid = "$($g.id)" -replace '^gap-', ''
        $tid = "pg-$pid0-$gid"; if ($tid.Length -gt 80) { $tid = $tid.Substring(0, 80).TrimEnd('-') }
        $ses = "$($rules.lead_session."$($g.lead)")"; if (@('morning', 'midday', 'evening') -notcontains $ses) { $ses = 'midday' }
        $pri = "$($g.priority)"; if (@('P1', 'P2', 'P3') -notcontains $pri) { $pri = 'P2' }
        $site = if ("$($pm.url)") { " ($($pm.url))" } else { '' }
        if ("$($pm.category)" -match '^[a-z-]{2,20}$') { $site += ", category $($pm.category)" }
        $task = "$book playbook, project $pid0$site, daily work. Fix this gap from the approved plan: $($g.title) ($pri, about $($g.days) day(s)). Goal: $goal. Do your part as drafts (content, citations, a spec as HANDOFF to lead-developer for code); every change comes to Mosharaf's Review first, nothing is published, sent or submitted. If an account, key or sign-in only Mosharaf has blocks it, say so in a NOTE: line. End with the DONE line."
        $tgt = if ($tg) { $pid0 } else { '' }
        Add-Todo $tid "$($g.title)" "$pid0, $book plan, about $($g.days) day(s)" "$($g.lead)" $ses $pri 'gap' '' "gap|$pid0|$($g.id)" $task $tgt
      }
    }
  }
  # 5. today's daily SEO check (state\seo\<project>\daily.json): only findings that were not there the day before.
  if (-not (Test-DayOff)) {
    $seoRoot = Join-Path $Team 'state\seo'
    foreach ($sd in @(Get-ChildItem $seoRoot -Directory -ErrorAction SilentlyContinue)) {
      $pid1 = "$($sd.Name)"
      if ($pid1 -notmatch '^[a-z0-9][a-z0-9-]{0,40}$') { continue }
      $df = Join-Path $sd.FullName 'daily.json'
      if (-not (Test-Path $df)) { continue }
      try { $dj = Get-Content $df -Raw -Encoding UTF8 | ConvertFrom-Json } catch { continue }
      if ("$($dj.date)" -ne $Today) { continue }
      $tg1 = Get-Target $pid1
      if ($tg1 -and $tg1.paused) { continue }
      $ses1 = "$($rules.lead_session.'lead-seo')"; if (@('morning', 'midday', 'evening') -notcontains $ses1) { $ses1 = 'midday' }
      foreach ($f in @($dj.findings | Where-Object { $_ -and $_.new -and @('high', 'medium') -contains "$($_.severity)" -and "$($_.id)" -match '^[a-z0-9-]{1,40}$' } | Select-Object -First 3)) {
        $fid = "seo-$pid1-$($f.id)"; if ($fid.Length -gt 80) { $fid = $fid.Substring(0, 80).TrimEnd('-') }
        $pri1 = if ("$($f.severity)" -eq 'high') { 'P1' } else { 'P2' }
        $where = if ("$($f.url)") { " Page: $($f.url)." } else { '' }
        if ("$($f.area)" -eq 'citations') {
          $task1 = "Citations, project $pid1 ($($dj.site)). Finding: $($f.text) Listing: $($f.url). Read the business details in state\seo\$pid1\citations.json (nap) and state\memory\company-facts.md, then draft one citation (kind citation, target $pid1, target_url = the page where the listing is edited, body = the corrected listing text: name, address, phone, URL, short description) so Mosharaf can paste it. Signing in and editing the profile stay his. End with the DONE line."
        } else {
        $task1 = "Daily SEO check, project $pid1 ($($dj.site)), $Today. Finding ($($f.severity), $($f.area)): $($f.text)$where Find the cause from the files in ai-team\inbox\seo\$pid1\ (Search Console), state\seo\$pid1\daily.json and the live page, and draft the fix: content or meta changes as drafts on this target, code or server changes as a HANDOFF to lead-developer. Nothing is published or changed on the site without Mosharaf's Approve. If the finding is a false alarm, say so in a NOTE: line. End with the DONE line."
        }
        $tgt1 = if ($tg1) { $pid1 } else { '' }
        Add-Todo $fid "SEO: $(Get-Short1 "$($f.text)" 120)" "$pid1, daily SEO check$(if ("$($f.url)") { ", $($f.url)" })" 'lead-seo' $ses1 $pri1 'seo_daily' '' "seo|$pid1|$($f.id)" $task1 $tgt1
      }
    }
  }
  $t.items = [object[]]$items.ToArray()
  if (-not "$($t.built)") { Set-TodoField $t 'built' (Get-Date).ToString('s') }
  Save-Todo $t
  Write-Log 'todo' "to-do built: $added new, $($items.Count) in all"
  Say "Today's to-do: $added new item(s), $($items.Count) in all (ai-team\state\todo\$Today.json)."
} finally { Exit-Lock $lk }
