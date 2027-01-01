# Phone remote (Outcomora's Automation page). Needs OUTCOMORA_URL and AGENT_TOKEN in config\.env; without them it
# does nothing. The app runs it about every 5 minutes and the session runs run it after their work.
#  1. Sends today's to-do (titles, leads, sessions, status) and the day, week and month % to Outcomora.
#  2. Tells Outcomora how each to-do you sent from the phone is going (running, ready for review, done, failed).
#  3. Takes the to-dos and run-now asks you sent from the phone and puts them on today's to-do (source remote).
#     A remote item is only ever a lead's task that drafts: nothing here sends, posts or runs a script.
#  4. With Settings > Approvals = this app: puts the last 7 days' waiting drafts on the phone's Review queue, tells
#     it what became of them here, and reads the Approve / Reject you pressed on the phone (after its 2-minute Undo).
#     The app then does exactly what its own Approve or Reject button does. Nothing here approves or sends.
#  -Apply (the Remote task in Task Scheduler, every 15 minutes, so the phone works while the app is closed): applies
#     those Approve / Reject decisions here itself, then runs the steps an Approve starts in the app: Zoho DRAFTS for
#     emails (never a send), site drafts or publish where you turned it on, Facebook Page posts, video folders.
# Last line: REMOTE: {"on":..,"pulled":..,"run_now":[ids],"reported":..,"decisions":[{id,pc_ref,status,reason}]}
param([switch]$Quiet, [switch]$Apply)
. "$PSScriptRoot\lib.ps1"
Import-Env
function Done([hashtable]$R) { [Console]::Out.WriteLine('REMOTE: ' + ($R | ConvertTo-Json -Compress -Depth 4)); exit 0 }
if (-not (Use-Outcomora)) {
  # Without Outcomora the Remote task still runs the schedule watchdog (alerts then go to Telegram only).
  if ($Apply) { try { & "$PSScriptRoot\run-watch.ps1" | Out-Null } catch {} }
  Done @{ on = $false; pulled = 0; run_now = @(); reported = 0 }
}
$rules = Get-TodoRules
$res = @{ on = $true; pulled = 0; run_now = @(); reported = 0; error = ''; decisions = @(); mirrored = 0 }

# Phone "Run now" on a to-do item: which command asked for which item (status goes back to that command).
$runFile = Join-Path $Team 'state\remote-run-items.json'
$runMap = @{}
if (Test-Path $runFile) { try { (Get-Content $runFile -Raw -Encoding UTF8 | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $runMap[$_.Name] = "$($_.Value)" } } catch {} }

# 3 first, so what you sent shows in the list we send back.
try {
  $got = Invoke-Outcomora 'Get' '/api/agent/commands'
  $cmds = @($got.commands | Where-Object { $_ })
  if ($cmds.Count) {
    $lk = Enter-Lock 'todo' 1
    try {
      $t = Read-Todo
      if (-not $t) { & "$PSScriptRoot\todo-build.ps1" -Quiet; $t = Read-Todo }
      if (-not $t) { $t = [pscustomobject]@{ date = $Today; built = ''; items = @(); eod = $null; updated = '' } }
      $list = New-Object System.Collections.Generic.List[object]
      foreach ($i in @($t.items)) { if ($i) { $list.Add($i) } }
      $now = (Get-Date).ToString('HH:mm')
      $ses = if ($now -lt '12:00') { 'morning' } elseif ($now -lt '16:30') { 'midday' } else { 'evening' }
      foreach ($c in $cmds) {
        $cid = "$($c.id)"
        if ($cid -notmatch '^rc-[a-z0-9-]{4,40}$') { continue }
        # Run now on an item already on today's to-do (the phone's Next or Blocked list).
        if ("$($c.kind)" -eq 'run_item') {
          $iid = "$($c.item_id)"
          $it = if ($iid -match '^[a-z0-9-]{3,80}$') { @($list | Where-Object { "$($_.id)" -eq $iid })[0] } else { $null }
          if ($it -and @('pending', 'blocked') -contains "$($it.status)" -and "$($it.source)" -ne 'schedule' -and "$($it.target)" -ne '*') {
            $runMap[$cid] = $iid
            if ("$($it.status)" -eq 'blocked') { $it.status = 'pending' }
            $res.run_now += $iid; $res.pulled++
            Write-Audit 'remote_command' "$($it.lead)" '' '' '' "run now: $(Get-Short1 "$($it.title)" 120)"
          } else {
            try { Invoke-Outcomora 'Post' "/api/agent/commands/$cid/status" @{ status = 'failed'; note = 'Not waiting on today''s to-do any more.' } | Out-Null } catch {}
          }
          continue
        }
        if (@($list | Where-Object { "$($_.key)" -eq "remote|$cid" }).Count) { continue }
        $text = (Get-Short1 ("$($c.text)" -replace '[\r\n\t]+', ' ') 1000)
        $lead = if ("$($c.lead)" -match '^lead-[a-z-]{2,30}$' -and (Test-Path (Join-Path $Root ".claude\agents\$($c.lead).md"))) { "$($c.lead)" } else { 'lead-engineer' }
        $run = "$($c.kind)" -eq 'run'
        $task = "From Mosharaf's phone (Outcomora), $(if ($run) { 'run now' } else { "today's to-do" }): $text. Do the part you can as research, plans and drafts; every send, post, submit or merge comes to Mosharaf's Review first. Never pay, sign up or accept terms. If something only Mosharaf can do blocks it, say so in a NOTE: line. End with the DONE line."
        $list.Add([pscustomobject][ordered]@{ id = $cid; title = (Get-Short1 $text 160); detail = 'Sent from your phone'; lead = $lead; session = $ses
          priority = $(if ($run) { 'P1' } else { 'P2' }); status = 'pending'; source = 'remote'; key = "remote|$cid"; done_key = ''; task = (Get-Short1 $task 1500); target = ''
          at = ''; note = ''; drafts = 0; run_now = $run; updated = (Get-Date).ToString('s') })
        $res.pulled++
        if ($run) { $res.run_now += $cid }
        Write-Audit 'remote_command' $lead '' '' '' "$(if ($run) { 'run now' } else { 'to-do' }): $(Get-Short1 $text 120)"
      }
      $t.items = [object[]]$list.ToArray()
      Save-Todo $t
    } finally { Exit-Lock $lk }
  }
} catch { $res.error = "commands: $($_.Exception.Message)"; Write-Log 'remote' $res.error }

# 2. status of what you sent from the phone (only changes are sent)
$t = Read-Todo
$sentFile = Join-Path $Team 'state\remote-reported.json'
$sent = @{}
if (Test-Path $sentFile) { try { (Get-Content $sentFile -Raw -Encoding UTF8 | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $sent[$_.Name] = "$($_.Value)" } } catch {} }
if ($t) {
  $pairs = @()
  foreach ($i in @($t.items | Where-Object { $_ -and "$($_.key)" -like 'remote|*' })) { $pairs += ,@("$($i.key)".Substring(7), $i) }
  foreach ($k in @($runMap.Keys)) { $it = @($t.items | Where-Object { $_ -and "$($_.id)" -eq $runMap[$k] })[0]; if ($it) { $pairs += ,@($k, $it) } }
  foreach ($pr in $pairs) {
    $cid = $pr[0]; $i = $pr[1]
    $st = switch ("$($i.status)") { 'running' { 'running' } 'review' { 'review' } 'done' { 'done' } 'blocked' { 'failed' } default { '' } }
    if (-not $st -or $sent[$cid] -eq $st) { continue }
    try {
      Invoke-Outcomora 'Post' "/api/agent/commands/$cid/status" @{ status = $st; note = (Get-Short1 "$($i.note)" 300) } | Out-Null
      $sent[$cid] = $st; $res.reported++
    } catch { Write-Log 'remote' "status of $cid not sent: $($_.Exception.Message)" }
  }
  [IO.File]::WriteAllText($sentFile, ($sent | ConvertTo-Json -Depth 3), (New-Object System.Text.UTF8Encoding $false))
}
# Keep the last 50 run-now asks.
$keep = [ordered]@{}; foreach ($k in @($runMap.Keys | Select-Object -Last 50)) { $keep[$k] = $runMap[$k] }
[IO.File]::WriteAllText($runFile, ($keep | ConvertTo-Json -Depth 3), (New-Object System.Text.UTF8Encoding $false))

# 1. today's to-do and the %
function Get-DayCount([string]$Date) {
  $d = Read-Todo $Date
  if (-not $d) { return @(0, 0) }
  $all = @($d.items | Where-Object { $_ })
  return @(@($all | Where-Object { @('done', 'review') -contains "$($_.status)" }).Count, $all.Count)
}
try {
  $dayC = Get-DayCount $Today
  $wk = @(0, 0); $mo = @(0, 0)
  $now = Get-Date
  $monday = $now.Date.AddDays(-((([int]$now.DayOfWeek) + 6) % 7))
  for ($d = $now.Date.AddDays(1 - $now.Day); $d -le $now.Date; $d = $d.AddDays(1)) {
    $c = Get-DayCount $d.ToString('yyyy-MM-dd')
    $mo[0] += $c[0]; $mo[1] += $c[1]
  }
  for ($d = $monday; $d -le $now.Date; $d = $d.AddDays(1)) {
    $c = Get-DayCount $d.ToString('yyyy-MM-dd')
    $wk[0] += $c[0]; $wk[1] += $c[1]
  }
  $items = @()
  if ($t) {
    $items = @($t.items | Where-Object { $_ } | Select-Object -First 80 | ForEach-Object {
      [ordered]@{ id = "$($_.id)"; title = "$($_.title)"; lead = "$($_.lead)"; session = "$($_.session)"; priority = "$($_.priority)"; status = "$($_.status)"; source = "$($_.source)"; note = (Get-Short1 "$($_.note)" 200); detail = (Get-Short1 "$($_.detail)" 160); at = "$($_.at)" } })
  }
  Invoke-Outcomora 'Post' '/api/agent/todo' @{ date = $Today; items = $items; today = @{ done = $dayC[0]; total = $dayC[1] }; week = @{ done = $wk[0]; total = $wk[1] }; month = @{ done = $mo[0]; total = $mo[1] } } | Out-Null
} catch { $res.error = (@($res.error, "to-do: $($_.Exception.Message)") | Where-Object { $_ }) -join '; '; Write-Log 'remote' "to-do not sent: $($_.Exception.Message)" }
# 4. drafts on the phone and your decisions there
if (-not (Use-OutcomoraApprovals)) {
  try {
    $mirFile = Join-Path $Team 'state\remote-drafts.json'
    $mir = @{}
    if (Test-Path $mirFile) { try { (Get-Content $mirFile -Raw -Encoding UTF8 | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $mir[$_.Name] = "$($_.Value)" } } catch {} }
    $csvStat = @{}
    $csv = Join-Path $Team 'outbox\approvals.csv'
    if (Test-Path $csv) { foreach ($r in @(Import-Csv $csv -Encoding UTF8)) { if ($r.File) { $csvStat["$($r.Date)|$($r.File)"] = "$($r.Status)" } } }
    $new = @(); $changes = @(); $seen = @{}
    for ($n = 0; $n -lt 7; $n++) {
      $day = (Get-Date).Date.AddDays(-$n).ToString('yyyy-MM-dd')
      $ddir = Join-Path $Team "outbox\drafts\$day"
      if (-not (Test-Path $ddir)) { continue }
      foreach ($f in Get-ChildItem $ddir -Filter *.json -File) {
        if ($f.Name -notmatch '^[A-Za-z0-9._-]{1,150}\.json$') { continue }
        $ref = "$day|$($f.Name)"
        $st = if ($csvStat.ContainsKey($ref) -and $csvStat[$ref]) { $csvStat[$ref] } else { 'Pending' }
        if ($st -notmatch '^[A-Za-z]{2,20}$') { continue }
        $seen[$ref] = $true
        if (-not $mir.ContainsKey($ref)) {
          if ($st -ne 'Pending') { continue }
          try { $d = Get-Content $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { continue }
          if (-not $d -or -not "$($d.body)".Trim()) { continue }
          if ($d.to -and (Test-Suppressed "$($d.to)")) { continue }
          if (Test-OutputGate $d) { continue }   # J29: not on the phone while a placeholder or sample text is left
          $new += [ordered]@{ pc_ref = $ref; source_file = $f.Name; kind = "$($d.kind)"; channel = "$($d.channel)"; to = "$($d.to)"; subject = "$($d.subject)"
            body = "$($d.body)"; agent = "$($d.agent)"; why = "$($d.why)"; risk_flags = @($d.risk_flags | Where-Object { $_ }); target_url = "$($d.target_url)" }
        } elseif ($mir[$ref] -ne $st) {
          # J29: an Approve goes to Outcomora (which posts LinkedIn) only while the draft passes the output check.
          if ($st -eq 'Approved') { try { $gd = Get-Content $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json; $held = Test-OutputGate $gd; if ($held) { Write-Log 'remote' "$ref held, not sent as approved: $held"; continue } } catch {} }
          $changes += [ordered]@{ pc_ref = $ref; pc_status = $st; _st = $st }
        }
      }
    }
    for ($k = 0; $k -lt $new.Count; $k += 40) {
      $batch = @($new[$k..([Math]::Min($k + 39, $new.Count - 1))])
      $r = Invoke-Outcomora 'Post' '/api/agent/drafts' @{ drafts = $batch }
      $bad = @($r.rejected | ForEach-Object { "$_" })
      foreach ($b in $batch) { if ($bad -notcontains $b.source_file) { $mir[$b.pc_ref] = 'Pending'; $res.mirrored++ } }
    }
    # The image of each waiting social post goes to Outcomora too (one file a post, at most 4 MB), so the phone's
    # Review queue shows it and the LinkedIn post goes out with it. Sent again only when the image changes.
    $imgFile = Join-Path $Team 'state\remote-images.json'
    $sentImg = @{}
    if (Test-Path $imgFile) { try { (Get-Content $imgFile -Raw -Encoding UTF8 | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $sentImg[$_.Name] = "$($_.Value)" } } catch {} }
    $upN = 0
    foreach ($ref in @($mir.Keys)) {
      if ($upN -ge 5 -or -not $seen.ContainsKey($ref)) { continue }
      $date, $file = $ref -split '\|', 2
      try { $dd = Get-Content (Join-Path $Team "outbox\drafts\$date\$file") -Raw -Encoding UTF8 | ConvertFrom-Json } catch { continue }
      if (@('linkedin_post', 'facebook_post', 'facebook_personal') -notcontains "$($dd.kind)") { continue }
      $im = @($dd.images | Where-Object { $_ -and "$($_.file)" }) | Select-Object -First 1
      if (-not $im -or "$($im.file)" -notmatch '^\d{4}-\d{2}-\d{2}/[A-Za-z0-9._-]{1,120}\.(png|jpe?g|webp)$') { continue }
      if ($sentImg[$ref] -eq "$($im.file)") { continue }
      $ip = Join-Path $Team ("outbox\images\" + ("$($im.file)" -replace '/', '\'))
      if (-not (Test-Path $ip)) { continue }
      if ((Get-Item $ip).Length -gt 4MB) { Write-Log 'remote' "image of $ref is over 4 MB, not sent to Outcomora"; $sentImg[$ref] = "$($im.file)"; continue }
      $mime = switch -regex ("$($im.file)") { '\.png$' { 'image/png' } '\.webp$' { 'image/webp' } default { 'image/jpeg' } }
      $q = 'pc_ref=' + [uri]::EscapeDataString($ref) + '&name=' + [uri]::EscapeDataString(("$($im.file)" -split '/')[-1]) +
        '&alt=' + [uri]::EscapeDataString((Get-Short1 "$($im.alt)" 300)) + '&title=' + [uri]::EscapeDataString((Get-Short1 "$($im.title)" 200))
      try {
        Invoke-RestMethod -Method Post -Uri ($env:OUTCOMORA_URL.TrimEnd('/') + '/api/agent/drafts/image?' + $q) -Headers @{ Authorization = "Bearer $($env:AGENT_TOKEN)" } `
          -ContentType $mime -Body ([IO.File]::ReadAllBytes($ip)) -TimeoutSec 60 | Out-Null
        $sentImg[$ref] = "$($im.file)"; $upN++
      } catch {
        $code = try { [int]$_.Exception.Response.StatusCode } catch { 0 }
        if ($code -eq 404) { break }  # Outcomora without image support yet: the posts still go, text only
        Write-Log 'remote' "image of $ref not sent: $($_.Exception.Message)"
      }
    }
    if ($upN) { $res.images = $upN }
    $keepI = [ordered]@{}; foreach ($k in @($sentImg.Keys)) { if ($seen.ContainsKey($k)) { $keepI[$k] = $sentImg[$k] } }
    [IO.File]::WriteAllText($imgFile, ($keepI | ConvertTo-Json -Depth 3), (New-Object System.Text.UTF8Encoding $false))
    if ($changes.Count) {
      $send = @($changes | ForEach-Object { @{ pc_ref = $_.pc_ref; pc_status = $_.pc_status } })
      Invoke-Outcomora 'Post' '/api/agent/drafts/mirror' @{ items = $send } | Out-Null
      foreach ($c in $changes) { $mir[$c.pc_ref] = $c._st }
    }
    # Your Approve / Reject on the phone, for drafts still waiting here.
    $dec = Invoke-Outcomora 'Get' '/api/agent/decisions'
    foreach ($x in @($dec.decisions | Where-Object { $_ })) {
      $ref = "$($x.pc_ref)"
      if (-not $mir.ContainsKey($ref) -or -not $seen.ContainsKey($ref)) { continue }
      $cur = if ($csvStat.ContainsKey($ref) -and $csvStat[$ref]) { $csvStat[$ref] } else { 'Pending' }
      if ($cur -ne 'Pending') { continue }
      $stx = switch ("$($x.status)") { 'approved' { 'Approved' } 'rejected' { 'Rejected' } default { '' } }
      if (-not $stx) { continue }
      $res.decisions += [ordered]@{ id = "$($x.id)"; pc_ref = $ref; status = $stx; reason = (Get-Short1 ("$($x.reject_reason)" -replace '[\r\n\t]+', ' ') 200) }
    }
    $keepM = [ordered]@{}; foreach ($k in @($mir.Keys)) { if ($seen.ContainsKey($k)) { $keepM[$k] = $mir[$k] } }
    [IO.File]::WriteAllText($mirFile, ($keepM | ConvertTo-Json -Depth 3), (New-Object System.Text.UTF8Encoding $false))
  } catch { $res.error = (@($res.error, "drafts: $($_.Exception.Message)") | Where-Object { $_ }) -join '; '; Write-Log 'remote' "drafts not mirrored: $($_.Exception.Message)" }
}
# 5. LinkedIn posts you approved (on Outcomora, or here in the app, which tells Outcomora) go out 2 minutes after
#    Outcomora hears of your Approve, with their image (Outcomora decides; off unless LINKEDIN_AUTO_PUBLISH=true
#    there). This only asks whether one is due; the posted ones are marked Published here.
try {
  $li = Invoke-Outcomora 'Post' '/api/agent/linkedin/publish-due' @{}
  if ($li.published) { $res.linkedin = [int]$li.published; Write-Audit 'linkedin_published' 'lead-marketing' 'outcomora' '' '' "$($li.published) post(s) after your Approve" }
  $pubRefs = @($li.pc_refs | Where-Object { "$_" -match '^\d{4}-\d{2}-\d{2}\|[A-Za-z0-9._-]{1,150}\.json$' })
  if ($pubRefs.Count) {
    $lkP = Enter-Lock 'approvals' 2
    try {
      $csvP = Join-Path $Team 'outbox\approvals.csv'
      if (Test-Path $csvP) {
        $rowsP = @(Import-Csv $csvP -Encoding UTF8); $nP = 0
        foreach ($r in $rowsP) { if ($pubRefs -contains "$($r.Date)|$($r.File)" -and $r.Kind -eq 'linkedin_post' -and $r.Status -eq 'Approved') { $r.Status = 'Published'; $nP++ } }
        if ($nP) { $rowsP | Export-Csv $csvP -NoTypeInformation -Encoding UTF8 }
      }
    } finally { Exit-Lock $lkP }
  }
} catch { $code = try { [int]$_.Exception.Response.StatusCode } catch { 0 }; if ($code -ne 404) { Write-Log 'remote' "LinkedIn check: $($_.Exception.Message)" } }
# 6. -Apply: your phone decisions take effect even while the desktop app is closed.
if ($Apply -and @($res.decisions).Count -and -not (Test-PausedAll)) {
  $applied = 0; $kinds = @{}
  $lk = Enter-Lock 'approvals' 2
  try {
    $csv = Join-Path $Team 'outbox\approvals.csv'
    $rows = New-Object System.Collections.Generic.List[object]
    if (Test-Path $csv) { foreach ($r in @(Import-Csv $csv -Encoding UTF8)) { $rows.Add($r) } }
    foreach ($x in @($res.decisions)) {
      $date, $file = "$($x.pc_ref)" -split '\|', 2
      if ($date -notmatch '^\d{4}-\d{2}-\d{2}$' -or $file -notmatch '^[A-Za-z0-9._-]{1,150}\.json$') { continue }
      $dp = Join-Path $Team "outbox\drafts\$date\$file"
      if (-not (Test-Path $dp)) { continue }
      $d = Get-Content $dp -Raw -Encoding UTF8 | ConvertFrom-Json
      $row = $rows | Where-Object { $_.Date -eq $date -and $_.File -eq $file } | Select-Object -First 1
      if ($row -and "$($row.Status)" -ne 'Pending') { continue }
      # J29: a phone Approve doesn't count while the draft still has a placeholder, sample text or a missing price.
      if ("$($x.status)" -eq 'Approved') { $held = Test-OutputGate $d; if ($held) { Write-Log 'remote' "phone approve of $file held: $held"; Write-Audit 'approve_held' "$($d.agent)" 'outcomora' "$($d.target)" $file (Get-Short1 $held 160); continue } }
      if (-not $row) {
        $row = [pscustomobject]@{ Id = [guid]::NewGuid().ToString().Substring(0, 8); Date = $date; Agent = "$($d.agent)"; Kind = "$($d.kind)"; Channel = "$($d.channel)"
          To = "$($d.to)"; Subject = "$($d.subject)"; Body = "$($d.body)"; Why = "$($d.why)"; Flags = (@($d.risk_flags) -join ';'); Status = 'Pending'; File = $file }
        $rows.Add($row)
      }
      $row.Status = "$($x.status)"
      if ($x.status -eq 'Rejected' -and $x.reason) { $d | Add-Member -NotePropertyName reject_reason -NotePropertyValue "$($x.reason)" -Force; [IO.File]::WriteAllText($dp, ($d | ConvertTo-Json -Depth 10), (New-Object Text.UTF8Encoding $false)) }
      Write-Audit $(if ($x.status -eq 'Approved') { 'approved_on_phone' } else { 'rejected_on_phone' }) "$($d.agent)" 'outcomora' "$($d.target)" $file 'applied by the Remote task'
      if ($x.status -eq 'Approved') { $kinds["$($d.kind)"] = $true }
      $applied++
    }
    if ($applied) { $rows | Export-Csv $csv -NoTypeInformation -Encoding UTF8 }
  } finally { Exit-Lock $lk }
  if ($applied) {
    $res.applied = $applied
    Write-Log 'remote' "applied $applied phone decision(s)"
    $mailKinds = @('email', 'follow_up', 'invoice_reminder', 'job_application')
    $step = {
      param($n)
      try { & "$PSScriptRoot\$n" | Out-Null } catch { Write-Log 'remote' "$n after phone approvals failed: $_" }
    }
    if (@($kinds.Keys | Where-Object { $mailKinds -contains $_ }).Count) { & $step 'zoho-make-drafts.ps1' }
    if (@($kinds.Keys | Where-Object { @('blog_post', 'blog_revision', 'landing_page') -contains $_ }).Count) { & $step 'push-target-drafts.ps1' }
    if ($kinds.ContainsKey('facebook_post')) { & $step 'fb-publish.ps1' }
    if ($kinds.ContainsKey('video_script')) { & $step 'video-pack.ps1' }
  }
}
# 7. -Apply (the Remote task): the schedule watchdog, so a run that did not start or got stuck reaches your phone.
if ($Apply) { try { & "$PSScriptRoot\run-watch.ps1" | Out-Null } catch { Write-Log 'remote' "run-watch failed: $_" } }
if ($res.error) { Send-Alert "Webtricker AI: the phone sync to Outcomora failed: $(Get-Short1 $res.error 200)" 'failed' 'check OUTCOMORA_URL and AGENT_TOKEN (Settings > Keys) and that outcomora.com opens; the next try is in 15 minutes' }
if (-not $Quiet -and $res.pulled) { [Console]::Out.WriteLine("Phone remote: $($res.pulled) new item(s) from your phone.") }
Done $res
