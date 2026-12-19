# Checks your Zoho key: lists your account and saves ONE test draft addressed to yourself. Sends nothing.
. "$PSScriptRoot\lib.ps1"
Import-Env
$base = Get-ZohoBase
try { $tok = Get-ZohoToken; Write-Host "1/3 Token OK" } catch { Write-Host "1/3 FAILED: token. Check client id, secret, refresh token and ZOHO_DC. $_"; exit 1 }
$h = @{ Authorization = "Zoho-oauthtoken $tok" }
try {
  $acc = Invoke-RestMethod -Uri "$base/accounts" -Headers $h
  $a = $acc.data | Select-Object -First 1
  Write-Host "2/3 Account OK: accountId = $($a.accountId)  (put this in ZOHO_ACCOUNT_ID)"
} catch { Write-Host "2/3 FAILED: reading accounts. Add scope ZohoMail.accounts.READ. $_"; exit 1 }
$id = if ($env:ZOHO_ACCOUNT_ID) { $env:ZOHO_ACCOUNT_ID } else { $a.accountId }
$body = @{ fromAddress = $env:ZOHO_FROM_ADDRESS; toAddress = $env:ZOHO_FROM_ADDRESS
  subject = 'Webtricker AI test draft (safe to delete)'; content = 'Test draft from zoho-test.ps1.'
  mailFormat = 'plaintext'; mode = 'draft' } | ConvertTo-Json
try {
  Invoke-RestMethod -Method Post -Uri "$base/accounts/$id/messages" -Headers $h -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($body)) | Out-Null
  Write-Host "3/3 Draft OK: check Zoho Drafts for 'Webtricker AI test draft'."
} catch { Write-Host "3/3 FAILED: saving a draft. Add scope ZohoMail.messages.CREATE. $_"; exit 1 }
try {
  Invoke-RestMethod -Uri "$base/accounts/$id/folders" -Headers $h | Out-Null
  Write-Host "Extra: folders OK (inbox reading will work)."
} catch { Write-Host "Extra FAILED: reading folders. Add scopes ZohoMail.folders.READ and ZohoMail.messages.READ." }
