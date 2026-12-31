# Sends ONE email draft from Zoho, only when Mosharaf presses "Approve & send via Zoho" on that draft in the app.
# Agents and scheduled runs never call this script. Checks: email kind, a recipient, not on the suppression list,
# not already sent or in Zoho Drafts, and the daily cap (MAX_SENDS_PER_DAY in .env, default 6).
param(
  [Parameter(Mandatory)][string]$Date,
  [Parameter(Mandatory)][string]$File
)
. "$PSScriptRoot\lib.ps1"
Import-Env
if ($Date -notmatch '^\d{4}-\d{2}-\d{2}$' -or $File -notmatch '^[A-Za-z0-9._-]+\.json$') { throw 'Bad draft reference.' }
if (-not $env:ZOHO_REFRESH_TOKEN -or -not $env:ZOHO_ACCOUNT_ID -or -not $env:ZOHO_FROM_ADDRESS) { throw 'Zoho is not set up in config\.env (ZOHO_REFRESH_TOKEN, ZOHO_ACCOUNT_ID, ZOHO_FROM_ADDRESS).' }
$emailKinds = @('email', 'follow_up', 'invoice_reminder')
$draftPath = Join-Path $Team "outbox\drafts\$Date\$File"
if (-not (Test-Path $draftPath)) { throw "Draft not found: $Date\$File" }
$d = Get-Content $draftPath -Raw -Encoding UTF8 | ConvertFrom-Json
if (-not (Test-MailDraft "$($d.kind)" "$($d.to)" $d.risk_flags)) {
  if ("$($d.kind)" -eq 'job_application') { throw "This job application is not one the job takes by email (or it is flagged). Apply on the job's site yourself." }
  throw "Only emails can be sent this way (this is $($d.kind))."
}
$to = "$($d.to)".Trim()
if ($to -notmatch '^[^@\s,;]+@[^@\s,;]+\.[^@\s,;]+$') { throw "This draft has no single valid recipient: '$to'." }
if (Test-Suppressed $to) { throw "$to is on the suppression list. Not sent." }
# Night test J7 and J10: no send while a [placeholder] is left, or to an address the check marked Bad.
$left = @(Get-Placeholders "$($d.subject)`n$($d.body)")
if ($left.Count) { throw "Fill $($left -join ', ') in the draft first. Not sent." }
if ("$($d.email_check)" -eq 'Bad') { throw "The address check marked $to Bad ($($d.email_check_note)). Not sent." }

$csv = Join-Path $Team 'outbox\approvals.csv'
$rows = @(); if (Test-Path $csv) { $rows = @(Import-Csv $csv -Encoding UTF8) }
$row = $rows | Where-Object { $_.File -eq $File -and $_.Date -eq $Date } | Select-Object -Last 1
if ($row -and @('Sent', 'InZoho', 'Rejected') -contains $row.Status) { throw "This draft is already $($row.Status). Not sent again." }

# Daily cap (business rule: max 6 Zoho emails a day).
$cap = 6; if ($env:MAX_SENDS_PER_DAY -match '^\d+$') { $cap = [int]$env:MAX_SENDS_PER_DAY }
$sentLog = Join-Path $Team "state\sent-$Today.txt"
$sentToday = 0; if (Test-Path $sentLog) { $sentToday = @(Get-Content $sentLog).Count }
if ($sentToday -ge $cap) { throw "Daily cap reached: $sentToday of $cap emails sent today. Not sent." }
# One email per address: refuse when another email to this address was sent or made a Zoho draft in the last 3 days.
$cut = (Get-Date).AddDays(-3).ToString('yyyy-MM-dd')
$toLow = "$to".Trim().ToLower()
$other = $rows | Where-Object { "$($_.To)".Trim().ToLower() -eq $toLow -and @('Sent', 'InZoho') -contains "$($_.Status)" -and "$($_.Date)" -ge $cut -and $_.File -ne $File } | Select-Object -First 1
if ($other) { throw "Another email to $to is already $($other.Status) ($($other.Date) $($other.File)). Not sent; reject one of them first." }
# One pitch per person: a first email to someone who already got one from you in the last 30 days (and has not
# written back) is not sent. Follow-ups and replies are not affected.
$prev = Get-RepeatMail $d $File
if ($prev) { throw "$to already got an email from you on $($prev.date)$(if ($prev.file) { " ($($prev.file))" }). Not sent, so they don't get two; reject this draft, or send a follow-up instead." }

# A job application goes with its tailored CV (or your default base CV), or not at all.
$cv = $null
if ("$($d.kind)" -eq 'job_application') {
  $c = Get-DraftCv $d
  if (-not $c) { throw 'No CV to attach: this job has no tailored CV and JOB_CV_FILE (your default CV in JOB_CV_DIR) is not set. Not sent.' }
  $cv = $c.file
}
$h = @{ Authorization = "Zoho-oauthtoken $(Get-ZohoToken)" }
$msg = [ordered]@{ fromAddress = $env:ZOHO_FROM_ADDRESS; toAddress = $to; subject = "$($d.subject)"; content = "$($d.body)"; mailFormat = 'plaintext' }
if ($cv) { $msg.attachments = @(Add-ZohoAttachment $cv $h -AsCv) }
$body = $msg | ConvertTo-Json -Depth 5
Invoke-RestMethod -Method Post -Uri "$(Get-ZohoBase)/accounts/$($env:ZOHO_ACCOUNT_ID)/messages" -Headers $h `
  -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($body)) | Out-Null

Add-Content -Path $sentLog -Value "$(Get-Date -Format HH:mm) $to $File" -Encoding UTF8
if ($row) { $row.Status = 'Sent' }
else {
  $rows += [pscustomobject]@{ Id = [guid]::NewGuid().ToString().Substring(0, 8); Date = $Date; Agent = $d.agent; Kind = $d.kind
    Channel = $d.channel; To = $to; Subject = $d.subject; Body = $d.body; Why = $d.why; Flags = (@($d.risk_flags) -join ';'); Status = 'Sent'; File = $File }
}
$rows | Export-Csv $csv -NoTypeInformation -Encoding UTF8
Write-Log 'zoho' "Sent on your press: $File to $to"
Write-Audit 'email_sent' "$($d.agent)" 'zoho' '' $File "to $to, on your press$(if ($cv) { ", with $($cv.Name)" })"
Write-Host "Sent from Zoho to $to : $($d.subject) ($($sentToday + 1) of $cap today)"
