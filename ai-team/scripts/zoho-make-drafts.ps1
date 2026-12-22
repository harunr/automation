# Turns APPROVED email items into Zoho DRAFTS. It never sends: mode is always 'draft'. You send from Zoho.
. "$PSScriptRoot\lib.ps1"
Import-Env
if (-not $env:ZOHO_REFRESH_TOKEN) { Write-Log 'zoho' 'No Zoho key; drafts skipped'; return }
$emailKinds = @('email','follow_up','invoice_reminder')
$base = Get-ZohoBase; $h = @{ Authorization = "Zoho-oauthtoken $(Get-ZohoToken)" }
function New-ZohoDraft($to, $subject, $body) {
  $b = @{ fromAddress = $env:ZOHO_FROM_ADDRESS; toAddress = $to; subject = $subject; content = $body
    mailFormat = 'plaintext'; mode = 'draft' } | ConvertTo-Json
  Invoke-RestMethod -Method Post -Uri "$base/accounts/$($env:ZOHO_ACCOUNT_ID)/messages" -Headers $h `
    -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($b)) | Out-Null
}
$made = 0
if (Use-OutcomoraApprovals) {
  $items = (Invoke-Outcomora 'Get' '/api/agent/drafts?status=approved').drafts
  foreach ($i in $items) {
    if ($emailKinds -notcontains $i.kind -or -not $i.recipient) { continue }
    if (Test-Suppressed $i.recipient) { Invoke-Outcomora 'Post' "/api/agent/drafts/$($i.id)/status" @{ status = 'rejected'; reason = 'on suppression list' } | Out-Null; continue }
    $body = if ($i.edited_body) { $i.edited_body } else { $i.prepared_pitch }
    New-ZohoDraft $i.recipient $i.subject $body
    Invoke-Outcomora 'Post' "/api/agent/drafts/$($i.id)/status" @{ status = 'in_zoho' } | Out-Null
    $made++
  }
} else {
  $csv = Join-Path $Team 'outbox\approvals.csv'
  if (-not (Test-Path $csv)) { return }
  $rows = Import-Csv $csv
  foreach ($r in $rows) {
    if ($r.Status -ne 'Approved' -or $emailKinds -notcontains $r.Kind -or -not $r.To) { continue }
    if (Test-Suppressed $r.To) { $r.Status = 'Rejected'; continue }
    New-ZohoDraft $r.To $r.Subject $r.Body
    $r.Status = 'InZoho'; $made++
    Write-Audit 'zoho_draft' $r.Agent 'zoho' '' $r.File "to $($r.To)"
  }
  $rows | Export-Csv $csv -NoTypeInformation -Encoding UTF8
}
Write-Log 'zoho' "Made $made Zoho drafts"
if ($made -gt 0) { Send-Alert "Webtricker AI: $made approved emails are in Zoho Drafts. Check the date and press Send in Zoho." 'summary' }
