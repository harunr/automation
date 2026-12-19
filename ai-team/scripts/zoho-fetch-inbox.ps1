# Exports unread Inbox mail to inbox\mail\<today>\ for lead-communication. Does not mark anything read.
. "$PSScriptRoot\lib.ps1"
Import-Env
if (-not $env:ZOHO_REFRESH_TOKEN) { Write-Log 'zoho' 'No Zoho key; inbox fetch skipped'; return }
$base = Get-ZohoBase; $h = @{ Authorization = "Zoho-oauthtoken $(Get-ZohoToken)" }
$id = $env:ZOHO_ACCOUNT_ID
$inbox = (Invoke-RestMethod -Uri "$base/accounts/$id/folders" -Headers $h).data | Where-Object { $_.folderName -eq 'Inbox' } | Select-Object -First 1
$list = (Invoke-RestMethod -Uri "$base/accounts/$id/messages/view?folderId=$($inbox.folderId)&status=unread&limit=50" -Headers $h).data
$dir = Join-Path $Team "inbox\mail\$Today"; New-Item -ItemType Directory -Force $dir | Out-Null
$n = 0
foreach ($m in $list) {
  $f = Join-Path $dir "$($m.messageId).json"
  if (Test-Path $f) { continue }
  $c = (Invoke-RestMethod -Uri "$base/accounts/$id/folders/$($m.folderId)/messages/$($m.messageId)/content" -Headers $h).data.content
  $text = ($c -replace '<br\s*/?>', "`n" -replace '<[^>]+>', '' -replace '&nbsp;', ' ').Trim()
  [ordered]@{ messageId = "$($m.messageId)"; from = $m.fromAddress; subject = $m.subject
    received = $m.receivedTime; content = $text } | ConvertTo-Json | Out-File $f -Encoding utf8
  $n++
}
Write-Log 'zoho' "Fetched $n new unread messages"
