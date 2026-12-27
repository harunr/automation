# One-time Google sign-in for Search Console (read only). You run it yourself once, after GSC_CLIENT_ID and
# GSC_CLIENT_SECRET (a Google Cloud "Desktop app" OAuth client) are in config\.env. It opens Google's sign-in page in
# your browser, you allow "View Search Console data", and it saves the refresh token in Windows Credential Manager
# (WebtrickerAI:GSC_REFRESH_TOKEN). The token is never printed. Scope: webmasters.readonly (it can't change anything).
# -For youtube: the same sign-in for YouTube uploads (scope youtube, saved as WebtrickerAI:YT_REFRESH_TOKEN). Sign in
# with the Google account that owns the channel and pick the channel (Mystery 99) when Google asks which one.
# -For youtube -Channel <id>: the sign-in for another channel in config\video-series.json (saved under its token_env).
param([ValidateSet('gsc', 'youtube')][string]$For = 'gsc', [string]$Channel = '')
. "$PSScriptRoot\lib.ps1"
Import-Env
$yt = $For -eq 'youtube'
$tokName = if ($yt) { 'YT_REFRESH_TOKEN' } else { 'GSC_REFRESH_TOKEN' }
if ($yt -and $Channel) {
  $ch = (Get-Content (Join-Path $Team 'config\video-series.json') -Raw -Encoding UTF8 | ConvertFrom-Json).channels.$Channel
  if (-not $ch) { throw "No channel '$Channel' in config\video-series.json." }
  if ("$($ch.token_env)" -notmatch '^YT_REFRESH_TOKEN[A-Z0-9_]*$') { throw "Channel '$Channel' needs a token_env such as YT_REFRESH_TOKEN_$($Channel.ToUpper() -replace '[^A-Z0-9]', '_')." }
  $tokName = "$($ch.token_env)"
  Write-Host "Sign in with the Google account that owns $($ch.name), and pick that channel when Google asks."
}
$scope = if ($yt) { 'https://www.googleapis.com/auth/youtube' } else { 'https://www.googleapis.com/auth/webmasters.readonly' }
if (-not $env:GSC_CLIENT_ID -or -not $env:GSC_CLIENT_SECRET) { throw 'Put GSC_CLIENT_ID and GSC_CLIENT_SECRET in config\.env first (Google Cloud > APIs and services > Credentials > OAuth client, type Desktop app).' }
$port = Get-Random -Minimum 49200 -Maximum 49900
$redirect = "http://127.0.0.1:$port/"
Add-Type -AssemblyName System.Web
$rb = New-Object byte[] 32; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($rb)
$verifier = [Convert]::ToBase64String($rb).TrimEnd('=').Replace('+', '-').Replace('/', '_')
$sha = [Security.Cryptography.SHA256]::Create()
$challenge = [Convert]::ToBase64String($sha.ComputeHash([Text.Encoding]::ASCII.GetBytes($verifier))).TrimEnd('=').Replace('+', '-').Replace('/', '_')
$state = [guid]::NewGuid().ToString('N')
$q = @{ client_id = $env:GSC_CLIENT_ID; redirect_uri = $redirect; response_type = 'code'; scope = $scope
  access_type = 'offline'; prompt = 'consent'; state = $state; code_challenge = $challenge; code_challenge_method = 'S256' }
$url = 'https://accounts.google.com/o/oauth2/v2/auth?' + (($q.GetEnumerator() | ForEach-Object { "$($_.Key)=$([uri]::EscapeDataString("$($_.Value)"))" }) -join '&')

$l = New-Object Net.HttpListener
$l.Prefixes.Add($redirect)
$l.Start()
if ($yt) { Write-Host 'Opening Google sign-in in your browser. Sign in with the account that owns the YouTube channel, pick the channel, then allow "Manage your YouTube account".' }
else { Write-Host 'Opening Google sign-in in your browser. Sign in with the Google account that sees your sites in Search Console, then allow "View Search Console data".' }
Start-Process $url
$code = $null
try {
  $task = $l.GetContextAsync()
  if (-not $task.Wait([TimeSpan]::FromMinutes(5))) { throw 'No answer from the browser in 5 minutes. Run this again.' }
  $ctx = $task.Result
  $p = [Web.HttpUtility]::ParseQueryString($ctx.Request.Url.Query)
  $ok = ($p['state'] -eq $state) -and $p['code']
  $msg = if ($ok) { "$(if ($yt) { 'YouTube' } else { 'Search Console' }) is connected. You can close this tab and go back to PowerShell." } else { 'Sign-in did not finish. Go back to PowerShell.' }
  $bytes = [Text.Encoding]::UTF8.GetBytes("<html><body style='font-family:sans-serif'><p>$msg</p></body></html>")
  $ctx.Response.ContentType = 'text/html; charset=utf-8'
  $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length); $ctx.Response.Close()
  if (-not $ok) { throw "Google answered: $(if ($p['error']) { $p['error'] } else { 'state did not match' }). Nothing was saved." }
  $code = $p['code']
} finally { $l.Stop() }

$r = Invoke-RestMethod -Method Post -Uri 'https://oauth2.googleapis.com/token' -Body @{ code = $code; client_id = $env:GSC_CLIENT_ID
  client_secret = $env:GSC_CLIENT_SECRET; redirect_uri = $redirect; grant_type = 'authorization_code'; code_verifier = $verifier }
if (-not $r.refresh_token) { throw 'Google gave no refresh token. Remove the app at myaccount.google.com > Security > Third-party access, then run this again.' }
if (Initialize-CredApi) {
  if (-not [WtCred]::Write("WebtrickerAI:$tokName", "$($r.refresh_token)")) { throw 'Could not save the token in Credential Manager.' }
  $list = Join-Path $Team 'config\keys-stored.txt'
  $names = @(); if (Test-Path $list) { $names = @(Get-Content $list | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
  if ($names -notcontains $tokName) { $names += $tokName; Set-Content -Path $list -Value $names -Encoding ASCII }
  Write-Host "Saved in Windows Credential Manager as WebtrickerAI:$tokName." 
} else {
  Add-Content -Path (Join-Path $Team 'config\.env') -Value "$tokName=$($r.refresh_token)" -Encoding UTF8
  Write-Host "Saved as $tokName in config\.env (Credential Manager was not available)." 
}
$r = $null
if ($yt) { Write-Audit 'youtube_connected' 'lead-video' 'google' '' '' 'YouTube sign-in saved'; Write-Host 'Done. The app can now upload a finished video after you press Upload on its card.' }
else { Write-Audit 'gsc_connected' 'lead-seo' 'google' '' '' 'Search Console read-only sign-in saved'; Write-Host 'Done. Next: run gsc-pull.ps1 (or wait for the Sunday SEO run).' }
