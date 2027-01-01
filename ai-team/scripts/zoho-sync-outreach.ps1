# Reads mail you sent from Zoho (Sent folder) and adds new rows to ai-team\state\memory\outreach.md:
# | date | name | email | step | status |
# READ ONLY: it never sends, drafts, moves, marks or deletes mail. It only reads Sent and writes the local log.
# Step = the number of earlier rows for that address + 1. A mail that says "close the loop" or "last email"
# gets status "sent, closed". A mail already in the log (same date and address) is not added again.
# Skipped on purpose: mail to your own domains and to anything listed in state\outreach-skip.txt
# (one address or @domain per line).
param([int]$Days = 7)
. "$PSScriptRoot\lib.ps1"
Import-Env
if (-not $env:ZOHO_REFRESH_TOKEN -or -not $env:ZOHO_ACCOUNT_ID) { Write-Log 'outreach' 'No Zoho key; outreach sync skipped'; [Console]::Out.WriteLine('No Zoho key in config\.env; outreach sync skipped.'); return }

$memDir = Join-Path $Team 'state\memory'
$log = Join-Path $memDir 'outreach.md'
$stateFile = Join-Path $Team 'state\outreach-sync.json'
$skipFile = Join-Path $Team 'state\outreach-skip.txt'
$ownDomains = @('webtricker.com', 'markupmarvel.com', 'outcomora.com')
$dhaka = [TimeSpan]::FromHours(6)   # Asia/Dhaka, no daylight saving

New-Item -ItemType Directory -Force $memDir | Out-Null
if (-not (Test-Path $log)) {
  Set-Content -Path $log -Encoding UTF8 -Value @(
    '# Outreach log (who, when, which step). Lead Collections reads this before drafting.',
    '| date | name | email | step | status |',
    '| --- | --- | --- | --- | --- |')
}

# Rows already in the log.
$rows = @()
foreach ($line in Get-Content $log -Encoding UTF8) {
  if ($line -notmatch '^\s*\|') { continue }
  $c = $line.Trim().Trim('|').Split('|') | ForEach-Object { $_.Trim() }
  if ($c.Count -lt 5 -or $c[0] -notmatch '^\d{4}-\d{2}-\d{2}$') { continue }
  $rows += [pscustomobject]@{ date = $c[0]; name = $c[1]; email = $c[2].ToLower(); step = $c[3]; status = $c[4] }
}

# Sync state: last sync time and the message ids already handled.
$state = [pscustomobject]@{ lastSync = 0; seen = @() }
if (Test-Path $stateFile) { try { $state = Get-Content $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch {} }
$seen = @{}; $seenList = New-Object System.Collections.Generic.List[string]
foreach ($id in @($state.seen)) { if ($id -and -not $seen.ContainsKey("$id")) { $seen["$id"] = $true; $seenList.Add("$id") } }
$since = [long]$state.lastSync
if ($since -le 0) { $since = [DateTimeOffset]::UtcNow.AddDays(-$Days).ToUnixTimeMilliseconds() }

$skip = @()
if (Test-Path $skipFile) { $skip = Get-Content $skipFile -Encoding UTF8 | ForEach-Object { $_.Trim().ToLower() } | Where-Object { $_ -and -not $_.StartsWith('#') } }

$base = Get-ZohoBase
# The Sent folder of every mailbox you send from (night test J18): mosharaf@ and hello@webtricker.com. Each box keeps
# its own last-sync time, so a mailbox added later starts from -Days back.
$boxes = @(Get-ZohoMailboxes)
if (-not $boxes.Count) { throw 'No Zoho mailbox readable.' }
$boxSync = @{}
if ($state.PSObject.Properties.Name -contains 'boxes' -and $state.boxes) { foreach ($bp in $state.boxes.PSObject.Properties) { $boxSync[$bp.Name] = [long]$bp.Value } }
$msgs = @()
foreach ($box in $boxes) {
  $bSince = if ($boxSync.ContainsKey($box.account_id)) { $boxSync[$box.account_id] } elseif ($box.how -like 'primary*') { $since } else { [DateTimeOffset]::UtcNow.AddDays(-$Days).ToUnixTimeMilliseconds() }
  try { $folders = (Invoke-RestMethod -Uri "$base/accounts/$($box.account_id)/folders" -Headers $box.headers).data }
  catch { Write-Log 'outreach' "Sent folder of $($box.address) not read: $_"; [Console]::Out.WriteLine("Sent folder of $($box.address) not read: $($_.Exception.Message)"); continue }
  $sentF = $folders | Where-Object { $_.folderType -eq 'Sent' -or $_.folderName -eq 'Sent' } | Select-Object -First 1
  if (-not $sentF) { [Console]::Out.WriteLine("No Sent folder in $($box.address)."); continue }
  # Newest first; stop at this box's last sync time.
  $start = 1; $done = $false; $bNewest = $bSince
  while (-not $done -and $start -le 1000) {
    $page = (Invoke-RestMethod -Uri "$base/accounts/$($box.account_id)/messages/view?folderId=$($sentF.folderId)&start=$start&limit=100&sortBy=date&sortorder=false" -Headers $box.headers).data
    if (-not $page) { break }
    foreach ($m in $page) {
      $t = [long]$m.sentDateInGMT; if ($t -le 0) { $t = [long]$m.receivedTime }
      if ($t -lt $bSince) { $done = $true; break }
      if ($t -gt $bNewest) { $bNewest = $t }
      $m | Add-Member -NotePropertyName ts -NotePropertyValue $t -Force
      $m | Add-Member -NotePropertyName box -NotePropertyValue $box -Force
      $m | Add-Member -NotePropertyName from_box -NotePropertyValue (Get-MailboxLabel $box $m) -Force
      $msgs += $m
    }
    if (@($page).Count -lt 100) { break }
    $start += 100
  }
  $boxSync[$box.account_id] = $bNewest
}
$primAddr = "$($boxes[0].address)"

$added = 0; $newest = $since
# Oldest first, so steps count up in order.
foreach ($m in ($msgs | Sort-Object ts)) {
  if ($m.ts -gt $newest) { $newest = $m.ts }
  $id = "$($m.messageId)"
  if ($seen.ContainsKey($id)) { continue }
  $seen[$id] = $true; $seenList.Add($id)
  $to = [System.Net.WebUtility]::HtmlDecode("$($m.toAddress)")
  $first = ($to -split '[,;]')[0]
  $mm = [regex]::Match($first, '[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}')
  if (-not $mm.Success) { continue }
  $email = $mm.Value.ToLower()
  $domain = ($email -split '@')[1]
  if ($ownDomains -contains $domain -or $skip -contains $email -or $skip -contains "@$domain" -or $skip -contains $domain) { continue }
  $date = [DateTimeOffset]::FromUnixTimeMilliseconds($m.ts).ToOffset($dhaka).ToString('yyyy-MM-dd')
  $todayDhaka = [DateTimeOffset]::UtcNow.ToOffset($dhaka).ToString('yyyy-MM-dd')
  if ($date -gt $todayDhaka) { $date = $todayDhaka }   # a sent mail is never dated in the future
  # A row for this address dated after this mail was written ahead of the send (the planned date, not the real one):
  # it becomes this mail's row with the real date, instead of a new step.
  $ahead = @($rows | Where-Object { $_.email -eq $email -and $_.date -gt $date })
  if ($ahead.Count -gt 0) {
    $fix = $ahead[0]
    $lines = [System.Collections.Generic.List[string]](Get-Content $log -Encoding UTF8)
    for ($k = 0; $k -lt $lines.Count; $k++) {
      $cc = $lines[$k].Trim().Trim('|').Split('|') | ForEach-Object { $_.Trim() }
      if ($cc.Count -ge 5 -and $cc[0] -eq $fix.date -and $cc[2].ToLower() -eq $email -and $cc[3] -eq "$($fix.step)") {
        $lines[$k] = "| $date | $($cc[1]) | $($cc[2]) | $($cc[3]) | $($cc[4]) |"; break
      }
    }
    Set-Content -Path $log -Encoding UTF8 -Value $lines
    Write-Log 'outreach' "Row for $email dated $($fix.date) (ahead of the send) corrected to $date"
    $fix.date = $date
    continue
  }
  $earlier = @($rows | Where-Object { $_.email -eq $email })
  # Already logged by hand (same day, same address): leave it.
  if (@($earlier | Where-Object { $_.date -eq $date }).Count -gt 0) { continue }
  $name = ($first -replace '<[^>]*>', '' -replace '"', '').Trim()
  if (-not $name -or $name -match '@') { $name = ($email -split '@')[0] }
  if ($earlier.Count -gt 0 -and $earlier[-1].name) { $name = $earlier[-1].name }
  $step = $earlier.Count + 1
  # Mail from the second mailbox says so in its status ("sent (hello@webtricker.com)"), so you can tell them apart.
  $status = if ($m.from_box -and $m.from_box -ne $primAddr) { "sent ($($m.from_box))" } else { 'sent' }
  try {
    $content = (Invoke-RestMethod -Uri "$base/accounts/$($m.box.account_id)/folders/$($m.folderId)/messages/$id/content" -Headers $m.box.headers).data.content
    $text = "$($m.subject) " + ($content -replace '<[^>]+>', ' ')
    if ($text -match '(?i)close the loop|closing the loop|last email|final email|last note from me') { $status = $status -replace '^sent', 'sent, closed' }
  } catch { Write-Log 'outreach' "Could not read content of $id; logged without the closing check" }
  $name = $name -replace '\|', '/'
  Add-Content -Path $log -Encoding UTF8 -Value "| $date | $name | $email | $step | $status |"
  $rows += [pscustomobject]@{ date = $date; name = $name; email = $email; step = "$step"; status = $status }
  $added++
}

# Outcomora: today's and other touched dates' sent-mail count (the KPI keeps the larger of old and new).
if ($added -gt 0 -and (Use-Outcomora)) {
  $touched = @($rows | Select-Object -Last $added | ForEach-Object { $_.date } | Select-Object -Unique)
  foreach ($d in $touched) {
    $n = @($rows | Where-Object { $_.date -eq $d -and $_.status -like 'sent*' }).Count
    try { Invoke-Outcomora 'Post' '/api/agent/metrics' @{ date = $d; emails_sent = $n } | Out-Null }
    catch { Write-Log 'outreach' "Outcomora metrics for $d failed: $_" }
  }
}

# Keep the newest 2000 ids so the file stays small.
$keep = @($seenList | Select-Object -Last 2000)
[pscustomobject]@{ lastSync = $newest; seen = $keep; boxes = [pscustomobject]$boxSync } | ConvertTo-Json -Depth 3 | Set-Content -Path $stateFile -Encoding UTF8
Write-Log 'outreach' "Outreach sync: $added new row(s) from $(@($msgs).Count) sent mail(s)"
[Console]::Out.WriteLine("Outreach sync: added $added row(s) to state\memory\outreach.md from $(@($msgs).Count) sent mail(s) since the last sync.")
# Drafts you already sent from Zoho stop showing as Approved; bounced addresses go on the suppression list.
try { & "$PSScriptRoot\drafts-mark-sent.ps1" } catch { Write-Log 'outreach' "drafts-mark-sent failed: $_" }
