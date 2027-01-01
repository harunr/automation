# Turns APPROVED email items into Zoho DRAFTS. It never sends: mode is always 'draft'. You send from Zoho.
# Email items: the email kinds, and job applications the job takes by email (Test-MailDraft in lib.ps1).
. "$PSScriptRoot\lib.ps1"
Import-Env
if (-not $env:ZOHO_REFRESH_TOKEN) { Write-Log 'zoho' 'No Zoho key; drafts skipped'; return }
$emailKinds = @('email','follow_up','invoice_reminder')
$base = Get-ZohoBase; $h = @{ Authorization = "Zoho-oauthtoken $(Get-ZohoToken)" }
function New-ZohoDraft($to, $subject, $body, $attach = $null) {
  $m = [ordered]@{ fromAddress = $env:ZOHO_FROM_ADDRESS; toAddress = $to; subject = $subject; content = $body
    mailFormat = 'plaintext'; mode = 'draft' }
  if ($attach) { $m.attachments = @(Add-ZohoAttachment $attach $h -AsCv) }
  $b = $m | ConvertTo-Json -Depth 5
  Invoke-RestMethod -Method Post -Uri "$base/accounts/$($env:ZOHO_ACCOUNT_ID)/messages" -Headers $h `
    -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($b)) | Out-Null
}
$made = 0; $skipped = 0; $noCv = 0
# Job applications by email carry their tailored CV (or your default CV). Without one they stay Approved here.
function Get-RowCv($Date, $File) {
  try {
    $dp = Join-Path $Team "outbox\drafts\$Date\$File"
    $dd = if ($File -and (Test-Path $dp)) { Get-Content $dp -Raw -Encoding UTF8 | ConvertFrom-Json } else { [pscustomobject]@{} }
    $c = Get-DraftCv $dd
    if ($c) { return $c.file }
  } catch { Write-Log 'zoho' "CV for $File not attached: $($_.Exception.Message)" }
  return $null
}
# One email per address: a second approved email to an address that already got a Zoho draft or a send in the
# last 3 days (or earlier in this batch) is not turned into a Zoho draft. On 22 Dec two follow-ups each reached
# BlueSwitch and Techmac because both versions of a re-drafted follow-up were approved.
$recent = @{}
$cut = (Get-Date).AddDays(-3).ToString('yyyy-MM-dd')
if (Use-OutcomoraApprovals) {
  $items = (Invoke-Outcomora 'Get' '/api/agent/drafts?status=approved').drafts
  foreach ($i in $items) {
    if (-not (Test-MailDraft "$($i.kind)" "$($i.recipient)" $i.flags)) { continue }
    if (Test-Suppressed $i.recipient) { Invoke-Outcomora 'Post' "/api/agent/drafts/$($i.id)/status" @{ status = 'rejected'; reason = 'on suppression list' } | Out-Null; continue }
    $key = "$($i.recipient)".Trim().ToLower()
    if ($recent.ContainsKey($key)) {
      Invoke-Outcomora 'Post' "/api/agent/drafts/$($i.id)/status" @{ status = 'rejected'; reason = 'second email to this address in this batch' } | Out-Null
      $skipped++; continue
    }
    $cv = $null
    if ("$($i.kind)" -eq 'job_application') { $cv = Get-JobCv; if (-not $cv) { $noCv++; continue } }
    $recent[$key] = $true
    $body = if ($i.edited_body) { $i.edited_body } else { $i.prepared_pitch }
    New-ZohoDraft $i.recipient $i.subject $body $cv
    Invoke-Outcomora 'Post' "/api/agent/drafts/$($i.id)/status" @{ status = 'in_zoho' } | Out-Null
    $made++
  }
} else {
  $csv = Join-Path $Team 'outbox\approvals.csv'
  if (-not (Test-Path $csv)) { return }
  $rows = Import-Csv $csv
  $recentMail = Get-RecentMail; $repeat = 0
  foreach ($r in $rows) {
    if (@('InZoho', 'Sent') -contains "$($r.Status)" -and "$($r.Date)" -ge $cut -and $r.To) { $recent["$($r.To)".Trim().ToLower()] = "$($r.File)" }
  }
  foreach ($r in $rows) {
    if ($r.Status -ne 'Approved' -or -not (Test-MailDraft "$($r.Kind)" "$($r.To)" "$($r.Flags)")) { continue }
    if (Test-Suppressed $r.To) { $r.Status = 'Rejected'; continue }
    # Night test J7, J29: no Zoho draft while a placeholder, sample text or a missing price is left; it stays
    # Approved for you to fix. Checked on the draft file itself, which the card edits.
    $gd = [pscustomobject]@{ kind = "$($r.Kind)"; subject = "$($r.Subject)"; body = "$($r.Body)" }
    $gf = Join-Path $Team "outbox\drafts\$($r.Date)\$($r.File)"
    if (Test-Path $gf) { try { $gd = Get-Content $gf -Raw -Encoding UTF8 | ConvertFrom-Json } catch {} }
    $held = Test-OutputGate $gd
    if ($held) {
      Write-Host "$($r.File): held, not made a Zoho draft: $held"
      Write-Audit 'zoho_draft_skipped' $r.Agent 'zoho' '' $r.File (Get-Short1 $held 160)
      continue
    }
    $key = "$($r.To)".Trim().ToLower()
    if ($recent.ContainsKey($key)) {
      $r.Status = 'Rejected'; $skipped++
      Write-Audit 'zoho_draft_skipped' $r.Agent 'zoho' '' $r.File "second email to $key (first: $($recent[$key]))"
      continue
    }
    # A first email to someone who already got one in the last 30 days (and has not written back) stays Approved
    # here with a note, so nobody gets two pitches; follow-ups and replies are not affected.
    $prev = Get-RepeatMail ([pscustomobject]@{ kind = "$($r.Kind)"; to = "$($r.To)"; subject = "$($r.Subject)" }) "$($r.File)" $recentMail
    if ($prev) {
      $repeat++
      Write-Audit 'zoho_draft_skipped' $r.Agent 'zoho' '' $r.File "$key already got an email on $($prev.date)"
      continue
    }
    $cv = $null
    if ("$($r.Kind)" -eq 'job_application') { $cv = Get-RowCv $r.Date $r.File; if (-not $cv) { $noCv++; continue } }
    New-ZohoDraft $r.To $r.Subject $r.Body $cv
    $recent[$key] = "$($r.File)"
    $r.Status = 'InZoho'; $made++
    Write-Audit 'zoho_draft' $r.Agent 'zoho' '' $r.File "to $($r.To)"
  }
  $rows | Export-Csv $csv -NoTypeInformation -Encoding UTF8
}
Write-Log 'zoho' "Made $made Zoho drafts; skipped $skipped second email(s) to the same address"
if ($skipped -gt 0) { [Console]::Out.WriteLine("Skipped $skipped approved email(s): another email to the same address was already made a Zoho draft or sent in the last 3 days. They are marked Rejected; approve one again in Drafts if you really want two.") }
if ($repeat -gt 0) { [Console]::Out.WriteLine("$repeat approved email(s) not made Zoho drafts: that address already got an email from you in the last 30 days. Reject them in Review, or send a follow-up instead.") }
if ($noCv -gt 0) { [Console]::Out.WriteLine("$noCv approved job application(s) not made Zoho drafts: no CV to attach (its tailored CV is missing or changed, and no default JOB_CV_FILE). See logs\$Today\zoho.log.") }
if ($made -gt 0) { Send-Alert "Webtricker AI: $made approved emails are in Zoho Drafts. Check the date and press Send in Zoho." 'summary' }
