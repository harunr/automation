# Daily mail check, READ ONLY in Zoho: reads the Inbox, Spam and Drafts folders of every mailbox you send from
# (mosharaf@webtricker.com and hello@webtricker.com, lib.ps1 Get-ZohoMailboxes) and matches them with the leads you
# emailed (outreach.md, which zoho-sync-outreach.ps1 fills from the Sent folders). It never sends, moves, marks or
# deletes mail. A reply that is new since the last check is sent to you on Telegram, and one in Spam says so.
#  - Inbox (last 21 days, read and unread): a bounce notice for an address you emailed puts it on the suppression list
#    and marks the lead dropped in the tracker; a mail from a lead counts as their reply (no more follow-ups to them).
#  - Drafts: each Zoho draft to someone you have already emailed since is listed as "already sent", for you to delete
#    in Zoho; the others are listed as waiting for your Send.
#  - Follow-ups: every lead with no reply, not bounced or suppressed, not closed, under 3 emails: the next step and its
#    date (4 days after the last email), due ones first.
# Writes state\zoho-check.json (Work tab > Follow-ups and mail check), then runs drafts-mark-sent.ps1.
param([int]$Days = 21)
. "$PSScriptRoot\lib.ps1"
Import-Env
function Say([string]$Text) { [Console]::Out.WriteLine($Text) }
if (-not $env:ZOHO_REFRESH_TOKEN -or -not $env:ZOHO_ACCOUNT_ID) { Say 'No Zoho key in config\.env; mail check skipped.'; return }
$utf8 = New-Object System.Text.UTF8Encoding $false
$dhaka = [TimeSpan]::FromHours(6)
function To-Day([long]$Ms) { return [DateTimeOffset]::FromUnixTimeMilliseconds($Ms).ToOffset($dhaka).ToString('yyyy-MM-dd') }
function Get-Addr([string]$Text) { $m = [regex]::Match([System.Net.WebUtility]::HtmlDecode("$Text"), '[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}'); if ($m.Success) { return $m.Value.ToLower() } else { return '' } }

# Leads you emailed: address -> rows (date, name, step, status)
$sent = @{}
$log = Join-Path $Team 'state\memory\outreach.md'
if (Test-Path $log) {
  foreach ($line in Get-Content $log -Encoding UTF8) {
    if ($line -notmatch '^\s*\|') { continue }
    $c = $line.Trim().Trim('|').Split('|') | ForEach-Object { $_.Trim() }
    if ($c.Count -lt 5 -or $c[0] -notmatch '^\d{4}-\d{2}-\d{2}$' -or $c[2] -notmatch '@') { continue }
    $e = $c[2].ToLower(); if (-not $sent.ContainsKey($e)) { $sent[$e] = @() }
    $sent[$e] += [pscustomobject]@{ date = $c[0]; name = $c[1]; step = $c[3]; status = $c[4] }
  }
}

$base = Get-ZohoBase
# Every mailbox we send from (lib.ps1 Get-ZohoMailboxes, night test J18): mosharaf@ first, then hello@webtricker.com.
$boxes = @(Get-ZohoMailboxes)
if (-not $boxes.Count) { Say 'No Zoho mailbox readable; mail check skipped.'; return }
$boxState = New-Object System.Collections.Generic.List[object]
function Get-Messages($Box, $Folder, [long]$SinceMs) {
  $out = @(); $start = 1
  while ($Folder -and $start -le 1000) {
    $page = @((Invoke-RestMethod -Uri "$base/accounts/$($Box.account_id)/messages/view?folderId=$($Folder.folderId)&start=$start&limit=100&sortBy=date&sortorder=false" -Headers $Box.headers).data)
    if (-not $page.Count) { break }
    $stop = $false
    foreach ($m in $page) {
      $t = [long]$m.receivedTime; if ($t -le 0) { $t = [long]$m.sentDateInGMT }
      if ($SinceMs -gt 0 -and $t -lt $SinceMs) { $stop = $true; break }
      $m | Add-Member -NotePropertyName ts -NotePropertyValue $t -Force; $out += $m
    }
    if ($stop -or $page.Count -lt 100) { break }
    $start += 100
  }
  return $out
}
$since = [DateTimeOffset]::UtcNow.AddDays(-$Days).ToUnixTimeMilliseconds()

# ---------- Inbox and Spam of each mailbox: bounces and replies ----------
$suppFile = Join-Path $Team 'state\suppression.csv'
$suppressed = @{}
if (Test-Path $suppFile) { foreach ($r in (Import-Csv $suppFile -Encoding UTF8)) { $x = "$($r.address)".Trim().ToLower(); if ($x) { $suppressed[$x] = "$($r.reason)" } } }
$bounced = New-Object System.Collections.Generic.List[object]
$replied = @{}
$queue = Join-Path $Team 'state\tracker-queue.jsonl'
$zd = New-Object System.Collections.Generic.List[object]
foreach ($box in $boxes) {
  $st = [ordered]@{ address = $box.address; also = $box.also; how = $box.how; ok = $false; inbox = 0; spam = 0; drafts = 0; error = '' }
  try {
    $folders = @((Invoke-RestMethod -Uri "$base/accounts/$($box.account_id)/folders" -Headers $box.headers).data)
  } catch { $st.error = Get-Short1 "$($_.Exception.Message)" 160; $boxState.Add([pscustomobject]$st); continue }
  $st.ok = $true
  $inbox = $folders | Where-Object { $_.folderType -eq 'Inbox' -or $_.folderName -eq 'Inbox' } | Select-Object -First 1
  $spam = $folders | Where-Object { $_.folderType -eq 'Spam' -or $_.folderName -match '^(Spam|Junk)' } | Select-Object -First 1
  foreach ($pair in @(@('Inbox', $inbox), @('Spam', $spam))) {
    $fname = $pair[0]; $folder = $pair[1]
    if (-not $folder) { continue }
    $msgs = @(Get-Messages $box $folder $since)
    if ($fname -eq 'Inbox') { $st.inbox = $msgs.Count } else { $st.spam = $msgs.Count }
    foreach ($m in $msgs) {
      $from = Get-Addr "$($m.fromAddress)"
      $day = To-Day $m.ts
      $label = Get-MailboxLabel $box $m
      $isBounce = "$($m.fromAddress) $($m.subject)" -match '(?i)mailer-daemon|postmaster|undeliver|delivery status notification|delivery has failed|delivery failure|failure notice|returned mail|could not be delivered'
      if ($isBounce) {
        $text = "$($m.subject) $($m.summary)"
        try { $text += ' ' + ((Invoke-RestMethod -Uri "$base/accounts/$($box.account_id)/folders/$($m.folderId)/messages/$($m.messageId)/content" -Headers $box.headers).data.content -replace '<[^>]+>', ' ') } catch {}
        $hit = @([regex]::Matches($text, '[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}') | ForEach-Object { $_.Value.ToLower() } | Where-Object { $sent.ContainsKey($_) } | Select-Object -Unique)
        foreach ($a in $hit) { if (-not @($bounced | Where-Object { $_.email -eq $a }).Count) { $bounced.Add([pscustomobject]@{ email = $a; date = $day; name = "$($sent[$a][-1].name)"; account = $label }) } }
        continue
      }
      if ($from -and $sent.ContainsKey($from)) {
        $first = ($sent[$from] | Sort-Object date | Select-Object -First 1).date
        if ($day -ge $first -and -not $replied.ContainsKey($from)) {
          $replied[$from] = [pscustomobject]@{ email = $from; date = $day; subject = (Get-Short1 "$($m.subject)" 120); name = "$($sent[$from][-1].name)"; account = $label; folder = $fname; id = "$($m.messageId)" }
          $last = ($sent[$from] | Sort-Object date | Select-Object -Last 1).step
          $ev = [ordered]@{ event = 'reply_received'; key = "reply|$($m.messageId)"; date = $day; fields = [ordered]@{ date = $day; email = $from; name = ($from -split '@')[0]; subject = (Get-Short1 "$($m.subject)" 120); last_step = "$last" } }
          [IO.File]::AppendAllText($queue, (($ev | ConvertTo-Json -Depth 4 -Compress) + "`r`n"), $utf8)
        }
      }
    }
  }
  # ---------- Drafts: Zoho drafts that are already sent, or still waiting ----------
  $draftsF = $folders | Where-Object { $_.folderType -eq 'Drafts' -or $_.folderName -eq 'Drafts' } | Select-Object -First 1
  foreach ($m in @(Get-Messages $box $draftsF 0)) {
    $to = Get-Addr "$($m.toAddress)"
    if (-not $to) { continue }
    $st.drafts++
    $day = To-Day $m.ts
    $after = @($sent[$to] | Where-Object { $_ -and $_.date -ge $day })
    $state = if ($after.Count) { "already sent on $($after[0].date): delete this Zoho draft" } elseif ($suppressed.ContainsKey($to)) { "dropped lead ($($suppressed[$to])): delete this Zoho draft" } else { 'waiting for your Send in Zoho' }
    $zd.Add([pscustomobject]@{ to = $to; subject = (Get-Short1 "$($m.subject)" 120); date = $day; state = $state; stale = [bool]($after.Count -or $suppressed.ContainsKey($to)); account = (Get-MailboxLabel $box $m) })
  }
  $boxState.Add([pscustomobject]$st)
}
$newSupp = @($bounced | Where-Object { -not $suppressed.ContainsKey($_.email) })
if ($newSupp.Count) {
  $rows = @($newSupp | ForEach-Object { [pscustomobject]@{ address = $_.email; reason = "bounced ($($_.date))"; date = $Today } })
  if (Test-Path $suppFile) { $rows | Export-Csv $suppFile -Append -NoTypeInformation -Encoding UTF8 } else { $rows | Export-Csv $suppFile -NoTypeInformation -Encoding UTF8 }
  foreach ($b in $newSupp) {
    $suppressed[$b.email] = "bounced ($($b.date))"
    Write-Audit -Action 'lead_suppressed' -File $b.email -Note "bounced $($b.date)"
    $ev = [ordered]@{ event = 'lead_dropped'; key = "dropped|$($b.email)"; date = $Today; fields = [ordered]@{ date = $Today; email = $b.email; reason = "bounced $($b.date)" } }
    [IO.File]::AppendAllText($queue, (($ev | ConvertTo-Json -Depth 4 -Compress) + "`r`n"), $utf8)
  }
}
function Test-Dropped([string]$A) { $d = ($A -split '@')[-1]; return ($suppressed.ContainsKey($A) -or $suppressed.ContainsKey($d) -or $suppressed.ContainsKey("@$d")) }

# ---------- Replies you logged yourself (Work > I did it > Got a reply, for WhatsApp or LinkedIn) ----------
# They count as replied, so that lead's email follow-ups are held like after a mail reply. Matched by the email you
# typed, or by a name that fits exactly one lead you emailed. They don't go to Telegram (you logged them).
$wl = Join-Path $Team 'state\work-log.jsonl'
if (Test-Path $wl) {
  $wrows = @(); $wrem = @{}
  foreach ($line in Get-Content $wl -Encoding UTF8) { try { $w = $line | ConvertFrom-Json } catch { continue }; if ($w.removed) { $wrem["$($w.removed)"] = $true } elseif ("$($w.kind)" -eq 'reply') { $wrows += $w } }
  $cut = (Get-Date).AddDays(-$Days).ToString('yyyy-MM-dd')
  foreach ($w in $wrows) {
    if ($wrem.ContainsKey("$($w.id)") -or "$($w.date)" -lt $cut) { continue }
    $e = "$($w.fields.email)".Trim().ToLower()
    if (-not $e -and "$($w.fields.lead)") {
      $nm = "$($w.fields.lead)".Trim().ToLower()
      $hits = @($sent.Keys | Where-Object { "$($sent[$_][-1].name)".Trim().ToLower() -eq $nm })
      if ($hits.Count -eq 1) { $e = $hits[0] }
    }
    if (-not $e -or $replied.ContainsKey($e)) { continue }
    $replied[$e] = [pscustomobject]@{ email = $e; date = "$($w.date)"; subject = "$($w.fields.platform) reply (you logged it)"; name = "$($w.fields.lead)"; account = "$($w.fields.platform)"; folder = 'logged'; id = "$($w.id)" }
  }
}

# ---------- Follow-ups ----------
$fu = New-Object System.Collections.Generic.List[object]
foreach ($e in $sent.Keys) {
  $r = @($sent[$e] | Sort-Object date)
  $last = $r[-1]
  $n = 0; [void][int]::TryParse("$($last.step)", [ref]$n)
  if ($replied.ContainsKey($e) -or (Test-Dropped $e) -or "$($last.status)" -match 'close' -or $n -ge 3) { continue }
  $due = ([datetime]::ParseExact($last.date, 'yyyy-MM-dd', $null)).AddDays(4).ToString('yyyy-MM-dd')
  $fu.Add([pscustomobject]@{ name = $last.name; email = $e; last_step = $n; next_step = $n + 1; last_date = $last.date; due = $due; overdue = [bool]($due -lt $Today); due_now = [bool]($due -le $Today) })
}
$fuSorted = @($fu.ToArray() | Sort-Object -Property due, email)
$repSorted = @($replied.Values | Sort-Object -Property date -Descending)
$out = [ordered]@{}
$out['read_at'] = (Get-Date -Format 'yyyy-MM-dd HH:mm'); $out['days'] = $Days
$out['followups'] = $fuSorted; $out['bounced'] = @($bounced.ToArray()); $out['replied'] = $repSorted; $out['zoho_drafts'] = @($zd.ToArray())
$out['mailboxes'] = @($boxState.ToArray())
$out['mailbox_note'] = "$($boxes[-1].note)"
# New replies since the last check (J18): the Today tab lists them, and Telegram gets one message for them.
$prevFile = Join-Path $Team 'state\zoho-check.json'
$prevKeys = @{}
if (Test-Path $prevFile) { try { foreach ($r in @((Get-Content $prevFile -Raw -Encoding UTF8 | ConvertFrom-Json).replied)) { $prevKeys["$($r.email)|$($r.date)"] = $true } } catch {} }
$fresh = @($repSorted | Where-Object { $_.folder -ne 'logged' -and -not $prevKeys.ContainsKey("$($_.email)|$($_.date)") })
$out['new_replies'] = $fresh
$inSpam = @($repSorted | Where-Object { $_.folder -eq 'Spam' })
$out['spam_replies'] = $inSpam
[IO.File]::WriteAllText((Join-Path $Team 'state\zoho-check.json'), ($out | ConvertTo-Json -Depth 5), $utf8)
$dueNow = @($fu | Where-Object { $_.due_now }).Count
$stale = @($zd | Where-Object { $_.stale }).Count
foreach ($b in $boxState) { Say ("Mailbox {0}{1}: {2}" -f $b.address, $(if ($b.also) { " (and $($b.also))" } else { '' }), $(if ($b.ok) { "Inbox $($b.inbox), Spam $($b.spam), Drafts $($b.drafts) read" } else { "NOT READ: $($b.error)" })) }
$note2 = "$($boxes[-1].note)"
if ($note2) { Say "Second mailbox: $note2" }
if ($fresh.Count) {
  $lines = @($fresh | Select-Object -First 8 | ForEach-Object { "- $($_.name) <$($_.email)> to $($_.account)$(if ($_.folder -eq 'Spam') { ' (IN SPAM: move it to Inbox in Zoho)' }): $($_.subject)" })
  Send-Alert ("Webtricker AI: $($fresh.Count) new repl$(if ($fresh.Count -eq 1) { 'y' } else { 'ies' }) from leads. Their follow-ups are held.`n" + ($lines -join "`n")) 'summary'
}
Say "Mail check (Inbox, Spam, Drafts of $($boxState.Count) mailbox(es), last $Days days): $dueNow follow-up(s) due now, $($fu.Count - $dueNow) coming up; $($replied.Count) replied; $($bounced.Count) bounced ($($newSupp.Count) new, now suppressed); $($zd.Count) Zoho draft(s), $stale already sent or dropped (delete those in Zoho)."
Write-Log 'zoho' "Mail check: due $dueNow, replied $($replied.Count), bounced $($bounced.Count), zoho drafts $($zd.Count) stale $stale"
try { & "$PSScriptRoot\drafts-mark-sent.ps1" } catch { Write-Log 'zoho' "drafts-mark-sent failed: $_" }
