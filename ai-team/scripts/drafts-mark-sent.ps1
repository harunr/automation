# Keeps Drafts in step with what you actually sent from Zoho. Runs at the end of zoho-sync-outreach.ps1 (and from the
# app). Changes only this PC's outbox\approvals.csv and state\suppression.csv; never sends, deletes or touches Zoho.
#  1. An email draft (email, follow_up, invoice_reminder) to an address you sent mail to on or after the draft's date
#     (outreach.md, read from Zoho Sent) is done: Approved or InZoho becomes Sent, a Pending one becomes Rejected
#     (you already wrote to that person, so it is a leftover second version).
#  2. A bounce in your inbox (mailer-daemon / postmaster / "Undelivered") for an address you emailed puts that address
#     on the suppression list, so no agent drafts to it again.
#  3. Any Pending or Approved email or WhatsApp draft to a suppressed address or domain becomes Rejected.
#  4. A Pending or Approved follow-up to a lead who replied (zoho-check.json) becomes Rejected: answer the reply instead.
. "$PSScriptRoot\lib.ps1"
function Say([string]$Text) { [Console]::Out.WriteLine($Text) }
$emailKinds = @('email', 'follow_up', 'invoice_reminder')
$csv = Join-Path $Team 'outbox\approvals.csv'
$suppFile = Join-Path $Team 'state\suppression.csv'

# What you sent: address -> dates (outreach.md)
$sent = @{}
$log = Join-Path $Team 'state\memory\outreach.md'
if (Test-Path $log) {
  foreach ($line in Get-Content $log -Encoding UTF8) {
    if ($line -notmatch '^\s*\|\s*(\d{4}-\d{2}-\d{2})\s*\|') { continue }
    $d = $Matches[1]
    $m = [regex]::Match($line, '[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}')
    if ($m.Success) { $e = $m.Value.ToLower(); if (-not $sent.ContainsKey($e)) { $sent[$e] = @() }; $sent[$e] += $d }
  }
}

# Bounces -> suppression
$suppressed = @{}
if (Test-Path $suppFile) { foreach ($r in (Import-Csv $suppFile -Encoding UTF8)) { $x = "$($r.address)".Trim().ToLower(); if ($x) { $suppressed[$x] = $true } } }
$newSupp = @()
foreach ($f in Get-ChildItem (Join-Path $Team 'inbox\mail') -Recurse -Filter '*.json' -File -ErrorAction SilentlyContinue) {
  try { $mm = Get-Content $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { continue }
  if ("$($mm.from) $($mm.subject)" -notmatch '(?i)mailer-daemon|postmaster|undeliver|delivery status notification|delivery has failed|failure notice|returned mail') { continue }
  foreach ($a in [regex]::Matches("$($mm.content) $($mm.subject)", '[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}')) {
    $addr = $a.Value.ToLower()
    if ($sent.ContainsKey($addr) -and -not $suppressed.ContainsKey($addr)) {
      $suppressed[$addr] = $true
      $newSupp += [pscustomobject]@{ address = $addr; reason = "bounced ($($f.Directory.Name))"; date = $Today }
    }
  }
}
if ($newSupp.Count) {
  if (Test-Path $suppFile) { $newSupp | Export-Csv $suppFile -Append -NoTypeInformation -Encoding UTF8 } else { $newSupp | Export-Csv $suppFile -NoTypeInformation -Encoding UTF8 }
  foreach ($s in $newSupp) { Write-Audit -Action 'lead_suppressed' -File $s.address -Note $s.reason }
}
function Test-SuppressedHere([string]$Addr) {
  $a = $Addr.Trim().ToLower(); if (-not $a) { return $false }
  $dom = ($a -split '@')[-1]
  return ($suppressed.ContainsKey($a) -or $suppressed.ContainsKey($dom) -or $suppressed.ContainsKey("@$dom"))
}

# Leads who replied (state\zoho-check.json from zoho-check.ps1): their waiting follow-ups are no longer wanted.
$repliedTo = @{}
$chk = Join-Path $Team 'state\zoho-check.json'
if (Test-Path $chk) { try { foreach ($x in @((Get-Content $chk -Raw -Encoding UTF8 | ConvertFrom-Json).replied)) { if ($x.email) { $repliedTo["$($x.email)".ToLower()] = "$($x.date)" } } } catch {} }

$marked = 0; $superseded = 0; $dropped = 0; $answered = 0
if (Test-Path $csv) {
  $rows = @(Import-Csv $csv -Encoding UTF8)
  foreach ($r in $rows) {
    $st = "$($r.Status)"; $to = "$($r.To)".Trim().ToLower()
    if (-not $to -or @('Pending', 'Approved', 'InZoho') -notcontains $st) { continue }
    if (@($emailKinds + 'whatsapp') -contains "$($r.Kind)" -and $st -ne 'InZoho' -and (Test-SuppressedHere $to)) {
      $r.Status = 'Rejected'; $dropped++
      Write-Audit -Action 'draft_rejected' -Agent "$($r.Agent)" -File "$($r.File)" -Note "suppressed: $to"
      continue
    }
    if ("$($r.Kind)" -eq 'follow_up' -and $st -ne 'InZoho' -and $repliedTo.ContainsKey($to)) {
      $r.Status = 'Rejected'; $answered++
      Write-Audit -Action 'draft_rejected' -Agent "$($r.Agent)" -File "$($r.File)" -Note "$to replied on $($repliedTo[$to]); answer the reply instead"
      continue
    }
    if ($emailKinds -notcontains "$($r.Kind)" -or -not $sent.ContainsKey($to)) { continue }
    $after = @($sent[$to] | Where-Object { $_ -ge "$($r.Date)" })
    if (-not $after.Count) { continue }
    if ($st -eq 'Pending') { $r.Status = 'Rejected'; $superseded++; Write-Audit -Action 'draft_superseded' -Agent "$($r.Agent)" -File "$($r.File)" -Note "you emailed $to on $($after[0])" }
    else { $r.Status = 'Sent'; $marked++; Write-Audit -Action 'draft_marked_sent' -Agent "$($r.Agent)" -File "$($r.File)" -Note "Zoho Sent shows mail to $to on $($after[0])" }
  }
  if ($marked + $superseded + $dropped + $answered) { $rows | Export-Csv $csv -NoTypeInformation -Encoding UTF8 }
}
Say ("Drafts check: $marked marked Sent (Zoho Sent shows the mail), $superseded leftover pending version(s) rejected, " +
  "$dropped draft(s) to suppressed addresses rejected, $answered follow-up(s) to leads who replied rejected, $($newSupp.Count) bounced address(es) added to the suppression list.")
