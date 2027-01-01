# Go-live check: one safe, real test of each service the team uses, so you know before a run whether it will work.
# Every test only READS (a token refresh, an account or page name, a quota) and never posts, sends, publishes or
# uploads anything. Services without their keys are listed as "not set up" and skipped.
#   -Samples  also makes one test image (design card, plus Gemini or your image API) in outbox\images\go-live\, one short ElevenLabs
#             voice sample in outbox\video\go-live\ and sends one Telegram message to you. Nothing public.
#   -Daily    the morning run (go-live-daily.ps1): the same checks, then an alert only for a service that stopped
#             working since the last check and for a key that runs out within 7 days (once a day each)
# Writes state\go-live.json (Settings > Go-live check shows it). Last line: GOLIVE: <ok> ok, <warn> warn, <bad> bad
param([switch]$Samples, [switch]$Daily)
. "$PSScriptRoot\lib.ps1"
Import-Env
function Say([string]$t) { [Console]::Out.WriteLine($t) }
$checks = New-Object System.Collections.Generic.List[object]
# level: ok (works), warn (works with a catch, or runs out soon), bad (broken), off (not set up yet)
function Add-Check([string]$Name, [string]$Level, [string]$Note, [string]$Next = '', [string]$Expires = '') {
  $checks.Add([pscustomobject][ordered]@{ name = $Name; level = $Level; note = (Get-Short1 $Note 240); next = (Get-Short1 $Next 240); expires = $Expires })
  Say ("[{0}] {1}: {2}" -f $Level.ToUpper(), $Name, $Note)
}
# A secret never reaches the note: tokens are taken out of any error text.
function Clean-Err($e) {
  $m = "$($e.Exception.Message)"
  foreach ($k in @('ZOHO_REFRESH_TOKEN', 'ZOHO_CLIENT_SECRET', 'FB_PAGE_TOKEN', 'GEMINI_API_KEY', 'GEMINI_IMAGE_KEY', 'ELEVENLABS_API_KEY', 'TELEGRAM_BOT_TOKEN', 'AGENT_TOKEN', 'YT_REFRESH_TOKEN', 'GSC_REFRESH_TOKEN', 'GSC_CLIENT_SECRET', 'IMAGE_API_KEY')) {
    $v = [Environment]::GetEnvironmentVariable($k); if ($v -and $v.Length -ge 6) { $m = $m.Replace($v, '***') }
  }
  $code = try { [int]$e.Exception.Response.StatusCode } catch { 0 }
  if ($code) { $m = "HTTP ${code}: $m" }
  return (Get-Short1 ($m -replace '[\r\n]+', ' ') 200)
}
function Days-Left([datetime]$When) { return [int][Math]::Floor(($When - (Get-Date)).TotalDays) }

# 1. Outcomora (phone control, approvals, LinkedIn)
if (-not (Use-Outcomora)) {
  Add-Check 'Outcomora' 'off' 'OUTCOMORA_URL and AGENT_TOKEN are not set: no phone control' 'Settings > Keys: add OUTCOMORA_URL and AGENT_TOKEN'
} else {
  try {
    Invoke-Outcomora 'Get' '/api/agent/controls' | Out-Null
    Add-Check 'Outcomora' 'ok' "reached $($env:OUTCOMORA_URL.TrimEnd('/')) with your agent token"
    try {
      $hl = Invoke-Outcomora 'Get' '/api/agent/health'
      $li = $hl.linkedin
      if (-not $li -or -not $li.connected) { Add-Check 'LinkedIn (on Outcomora)' 'bad' 'not connected: approved LinkedIn posts cannot go out' 'Outcomora > Automation 90D > LinkedIn: Connect' }
      else {
        $exp = [datetime]::Parse("$($li.expires_at)").ToLocalTime(); $dl = Days-Left $exp
        $flags = if ($li.publish_enabled -and $li.auto_publish) { 'posting after Approve is on' } else { 'posting after Approve is OFF in Vercel (LINKEDIN_PUBLISH_ENABLED and LINKEDIN_AUTO_PUBLISH)' }
        $lvl = if ($dl -le 7 -or -not ($li.publish_enabled -and $li.auto_publish)) { 'warn' } else { 'ok' }
        Add-Check 'LinkedIn (on Outcomora)' $lvl "connected until $($exp.ToString('d MMM yyyy')) ($dl days); $flags" $(if ($dl -le 7) { 'Outcomora > Automation 90D > LinkedIn: Reconnect before it runs out' } else { '' }) $exp.ToString('yyyy-MM-dd')
      }
      # Outcomora's own alerts (quiet PC, LinkedIn running out): Telegram and email are set in Vercel, not in this app.
      $tg = [bool]$hl.telegram; $em = [bool]$hl.email
      if ($null -ne $hl.telegram) {
        $lvl = if ($tg -and $em) { 'ok' } elseif ($tg -or $em) { 'warn' } else { 'bad' }
        $note = "Telegram $(if ($tg) { 'set' } else { 'not set' }), email $(if ($em) { 'set' } else { 'not set' }) in Vercel"
        Add-Check 'Outcomora alerts (Vercel)' $lvl $note $(if (-not $tg) { 'Vercel > outcomora > Settings > Environment Variables: add TELEGRAM_BOT_TOKEN and TELEGRAM_CHAT_ID, then redeploy' } elseif (-not $em) { 'Vercel: add RESEND_API_KEY for the email copy' } else { '' })
      }
      if ($hl.pc_last_seen) { Add-Check 'Outcomora sees this PC' 'ok' "last sync $(([datetime]::Parse("$($hl.pc_last_seen)")).ToLocalTime().ToString('d MMM HH:mm'))" }
    } catch {
      $code = try { [int]$_.Exception.Response.StatusCode } catch { 0 }
      if ($code -eq 404) { Add-Check 'LinkedIn (on Outcomora)' 'warn' 'Outcomora has no health check yet, so the LinkedIn connection cannot be read from here' 'merge the Outcomora health PR' }
      else { Add-Check 'LinkedIn (on Outcomora)' 'warn' "health check failed: $(Clean-Err $_)" }
    }
  } catch { Add-Check 'Outcomora' 'bad' "not reached: $(Clean-Err $_)" 'check OUTCOMORA_URL and AGENT_TOKEN in Settings > Keys, and that the site opens' }
}

# 2. Zoho Mail (drafts, sending, mail check)
if (-not $env:ZOHO_REFRESH_TOKEN -or -not $env:ZOHO_CLIENT_ID) {
  Add-Check 'Zoho Mail' 'off' 'no Zoho keys: emails stay as drafts in the app' 'Settings > Keys: the ZOHO_ values (README, Zoho setup)'
} else {
  try {
    $zt = Get-ZohoToken
    $dc = if ($env:ZOHO_DC) { $env:ZOHO_DC } else { 'com' }
    $acc = Invoke-RestMethod -Method Get -Uri "https://mail.zoho.$dc/api/accounts" -Headers @{ Authorization = "Zoho-oauthtoken $zt" } -TimeoutSec 60
    $ids = @($acc.data | ForEach-Object { "$($_.accountId)" })
    if ($env:ZOHO_ACCOUNT_ID -and $ids -notcontains "$env:ZOHO_ACCOUNT_ID") { Add-Check 'Zoho Mail' 'bad' 'the key works, but ZOHO_ACCOUNT_ID is not one of its accounts' 'set ZOHO_ACCOUNT_ID to your account id (Zoho test shows it)' }
    else { Add-Check 'Zoho Mail' 'ok' "token refreshed; $($ids.Count) account(s) readable" }
  } catch { Add-Check 'Zoho Mail' 'bad' "token or account read failed: $(Clean-Err $_)" 'make a new Zoho refresh token (README, Zoho setup) and save it in Settings > Keys' }
  # Both mailboxes you send from (J18): each one's folders must be readable for the daily mail check.
  try {
    $boxes = @(Get-ZohoMailboxes)
    foreach ($b in $boxes) {
      try {
        $f = @((Invoke-RestMethod -Uri "$(Get-ZohoBase)/accounts/$($b.account_id)/folders" -Headers $b.headers -TimeoutSec 60).data)
        $names = @($f | Where-Object { @('Inbox', 'Spam', 'Sent') -contains "$($_.folderType)" } | ForEach-Object { "$($_.folderType)" } | Select-Object -Unique)
        Add-Check "Mailbox $($b.address)" 'ok' ("readable ($($b.how)$(if ($b.also) { ", $($b.also) read with it" })): " + ($names -join ', '))
      } catch { Add-Check "Mailbox $($b.address)" 'bad' "folders not readable: $(Clean-Err $_)" 'the key needs ZohoMail.folders.READ and ZohoMail.messages.READ' }
    }
    $note2 = "$($boxes[-1].note)"
    if ($note2) { Add-Check 'Second mailbox (hello@)' 'warn' $note2 'README, two mailboxes: make ZOHO_REFRESH_TOKEN_2 signed in as hello@webtricker.com and save it in Settings > Keys' }
  } catch { Add-Check 'Second mailbox (hello@)' 'warn' "not checked: $(Clean-Err $_)" '' }
}

# 3. Google Sheets tracker
if (-not $env:TRACKER_WEBHOOK_URL -or -not $env:TRACKER_WEBHOOK_SECRET) {
  Add-Check 'Tracker (Google Sheets)' 'off' 'not set up: the tracker is not updated' 'add TRACKER_WEBHOOK_URL and TRACKER_WEBHOOK_SECRET'
} else {
  try {
    $b = @{ secret = $env:TRACKER_WEBHOOK_SECRET; action = 'schema' } | ConvertTo-Json
    $r = Invoke-RestMethod -Method Post -Uri $env:TRACKER_WEBHOOK_URL -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($b)) -TimeoutSec 60
    if ($r.ok -and $null -ne $r.tabs) { Add-Check 'Tracker (Google Sheets)' 'ok' "answered with $(@($r.tabs).Count) tab(s) (read only)" }
    else { Add-Check 'Tracker (Google Sheets)' 'bad' "answered without its tabs ($($r.error))" 'paste the newest tracker-append.gs and deploy a new version' }
  } catch { Add-Check 'Tracker (Google Sheets)' 'bad' "not reached: $(Clean-Err $_)" 'check TRACKER_WEBHOOK_URL (the Apps Script web app address)' }
}

# 4. Facebook Page
if (-not $env:FB_PAGE_TOKEN -or "$env:FB_PAGE_ID" -notmatch '^\d{5,25}$') {
  Add-Check 'Facebook Page' 'off' 'not set up: Page posts stay for you to post' 'setup checklist section 3 (FB_PAGE_ID, FB_PAGE_TOKEN, FB_PUBLISH_ENABLED)'
} else {
  $graph = if ($env:FB_GRAPH_BASE) { $env:FB_GRAPH_BASE.TrimEnd('/') } else { 'https://graph.facebook.com/v21.0' }
  try {
    $pg = Invoke-RestMethod -Method Get -Uri "$graph/$($env:FB_PAGE_ID)?fields=id,name" -Headers @{ Authorization = "Bearer $env:FB_PAGE_TOKEN" } -TimeoutSec 60
    $note = "Page '$($pg.name)' readable with the token"
    $lvl = if ("$env:FB_PUBLISH_ENABLED" -eq 'true') { 'ok' } else { 'warn' }
    if ($lvl -eq 'warn') { $note += '; FB_PUBLISH_ENABLED is not true, so nothing is posted' }
    $expires = ''
    try {
      $dbg = Invoke-RestMethod -Method Get -Uri "$graph/debug_token?input_token=$([uri]::EscapeDataString($env:FB_PAGE_TOKEN))" -Headers @{ Authorization = "Bearer $env:FB_PAGE_TOKEN" } -TimeoutSec 60
      $dd = $dbg.data
      if ($dd -and -not $dd.is_valid) { $lvl = 'bad'; $note = 'Facebook says the Page token is no longer valid' }
      elseif ($dd -and @($dd.scopes) -and @($dd.scopes) -notcontains 'pages_manage_posts') { $lvl = 'bad'; $note += '; the token lacks pages_manage_posts' }
      if ($dd -and [long]$dd.expires_at -gt 0) {
        $exp = [DateTimeOffset]::FromUnixTimeSeconds([long]$dd.expires_at).LocalDateTime; $dl = Days-Left $exp; $expires = $exp.ToString('yyyy-MM-dd')
        $note += "; the token runs out $($exp.ToString('d MMM yyyy')) ($dl days)"
        if ($dl -le 7 -and $lvl -eq 'ok') { $lvl = 'warn' }
      } elseif ($dd) { $note += '; the token does not run out' }
    } catch {}
    Add-Check 'Facebook Page' $lvl $note $(if ($lvl -ne 'ok') { 'make a new Page token (setup checklist section 3) and save it as FB_PAGE_TOKEN' } else { '' }) $expires
  } catch { Add-Check 'Facebook Page' 'bad' "Page not readable: $(Clean-Err $_)" 'make a new Page token (setup checklist section 3) and save it as FB_PAGE_TOKEN in Settings > Keys' }
}

# 5. Google: Search Console and YouTube (same Google Cloud client)
$tokenUrl = if ($env:GSC_TOKEN_URL) { $env:GSC_TOKEN_URL } else { 'https://oauth2.googleapis.com/token' }
function Get-GToken([string]$Refresh) {
  return (Invoke-RestMethod -Method Post -Uri $tokenUrl -Body @{ client_id = $env:GSC_CLIENT_ID; client_secret = $env:GSC_CLIENT_SECRET; refresh_token = $Refresh; grant_type = 'refresh_token' } -TimeoutSec 60).access_token
}
if (-not $env:GSC_CLIENT_ID -or -not $env:GSC_REFRESH_TOKEN) {
  Add-Check 'Search Console' 'off' 'not connected: SEO runs without Google data' 'run gsc-auth.ps1 once (setup checklist)'
} else {
  try {
    $gt = Get-GToken $env:GSC_REFRESH_TOKEN
    $gb = if ($env:GSC_API_BASE) { $env:GSC_API_BASE.TrimEnd('/') } else { 'https://www.googleapis.com/webmasters/v3' }
    $sites = Invoke-RestMethod -Method Get -Uri "$gb/sites" -Headers @{ Authorization = "Bearer $gt" } -TimeoutSec 60
    Add-Check 'Search Console' 'ok' "$(@($sites.siteEntry).Count) site(s) readable"
  } catch { Add-Check 'Search Console' 'bad' "Google refused: $(Clean-Err $_)" 'run gsc-auth.ps1 again; if the Google app is in Testing mode, publish it so the sign-in lasts' }
}
if (-not $env:GSC_CLIENT_ID -or -not $env:YT_REFRESH_TOKEN) {
  Add-Check 'YouTube' 'off' 'not connected: videos are not uploaded' 'run gsc-auth.ps1 -For youtube once (setup checklist section 6)'
} else {
  try {
    $yt = Get-GToken $env:YT_REFRESH_TOKEN
    $yb = if ($env:YOUTUBE_API_BASE) { $env:YOUTUBE_API_BASE.TrimEnd('/') } else { 'https://www.googleapis.com/youtube/v3' }
    $ch = Invoke-RestMethod -Method Get -Uri "$yb/channels?part=snippet,status&mine=true" -Headers @{ Authorization = "Bearer $yt" } -TimeoutSec 60
    $c0 = @($ch.items)[0]
    if (-not $c0) { Add-Check 'YouTube' 'bad' 'signed in, but this Google account has no channel' 'run gsc-auth.ps1 -For youtube and pick the Mystery 99 channel account' }
    else {
      $lu = "$($c0.status.longUploadsStatus)"
      $lvl = if ($lu -and $lu -ne 'allowed') { 'warn' } else { 'ok' }
      Add-Check 'YouTube' $lvl "channel '$($c0.snippet.title)' readable$(if ($lu) { "; long uploads: $lu" })" $(if ($lvl -eq 'warn') { 'verify the channel by phone in YouTube Studio (needed for videos over 15 minutes and custom thumbnails)' } else { '' })
    }
  } catch { Add-Check 'YouTube' 'bad' "Google refused: $(Clean-Err $_)" 'run gsc-auth.ps1 -For youtube again (enable YouTube Data API v3 first)' }
}

# 6. Images: the design card (default), Gemini images or your image API
. "$PSScriptRoot\card-lib.ps1"
$gKey = if ($env:GEMINI_IMAGE_KEY) { $env:GEMINI_IMAGE_KEY } else { $env:GEMINI_API_KEY }
$imgEngine = "$env:IMAGE_ENGINE".Trim().ToLower()
if ($imgEngine -eq 'none') { Add-Check 'Images' 'off' 'IMAGE_ENGINE=none: images are off' }
else {
  $br = Get-CardBrowser
  if ($br) { Add-Check 'Images (design card)' 'ok' "drawn by $(Split-Path $br -Leaf); Claude writes the card, then Gemini text or FreeLLMAPI when Claude is out$(if (-not $Samples) { '; Run with samples makes one test card' })" }
  else { Add-Check 'Images (design card)' 'bad' 'no Edge or Chrome found to draw the cards' 'install Microsoft Edge, or set CARD_BROWSER in .env to the full path of msedge.exe or chrome.exe' }
  if ($imgEngine -eq 'gemini' -and $gKey) {
    $gbase = if ($env:GEMINI_IMAGE_BASE) { $env:GEMINI_IMAGE_BASE.TrimEnd('/') } else { 'https://generativelanguage.googleapis.com/v1beta' }
    $model = if ($env:GEMINI_IMAGE_MODEL) { $env:GEMINI_IMAGE_MODEL } else { 'gemini-2.5-flash-image' }
    try {
      $m = Invoke-RestMethod -Method Get -Uri "$gbase/models/$model" -Headers @{ 'x-goog-api-key' = $gKey } -TimeoutSec 60
      Add-Check 'Images (Gemini, first)' 'ok' "the key reaches $model; a free key has no image quota, so then the design card makes them"
    } catch { Add-Check 'Images (Gemini, first)' 'bad' "Gemini refused: $(Clean-Err $_)" 'check GEMINI_IMAGE_KEY (or GEMINI_API_KEY) in Settings > Keys, or remove IMAGE_ENGINE=gemini to use only the design card' }
  } elseif ($imgEngine -eq 'openai-compatible' -or (-not $imgEngine -and $env:IMAGE_API_BASE -and $env:IMAGE_API_KEY)) {
    Add-Check 'Images (your image API, first)' 'ok' "set up ($($env:IMAGE_API_BASE)); the design card takes over when it fails"
  }
}

# 7. ElevenLabs (voiceover)
if (-not $env:ELEVENLABS_API_KEY) {
  Add-Check 'ElevenLabs' 'off' 'not set up: voiceovers are yours to make' 'Settings > Keys: ELEVENLABS_API_KEY and ELEVENLABS_VOICE_ID (setup checklist section 5)'
} else {
  $eb = if ($env:ELEVENLABS_BASE) { $env:ELEVENLABS_BASE.TrimEnd('/') } else { 'https://api.elevenlabs.io/v1' }
  try {
    $sub = Invoke-RestMethod -Method Get -Uri "$eb/user/subscription" -Headers @{ 'xi-api-key' = $env:ELEVENLABS_API_KEY } -TimeoutSec 60
    $left = [long]$sub.character_limit - [long]$sub.character_count
    $lvl = if ($left -lt 5000) { 'warn' } else { 'ok' }
    $vn = ''
    if ($env:ELEVENLABS_VOICE_ID) { try { $vn = (Invoke-RestMethod -Method Get -Uri "$eb/voices/$($env:ELEVENLABS_VOICE_ID)" -Headers @{ 'xi-api-key' = $env:ELEVENLABS_API_KEY } -TimeoutSec 60).name } catch { $lvl = 'bad'; $vn = '' } }
    $note = "$left characters left this month (plan $($sub.tier))" + $(if ($vn) { "; voice '$vn'" } elseif ($env:ELEVENLABS_VOICE_ID) { '; ELEVENLABS_VOICE_ID was not found' } else { '; no ELEVENLABS_VOICE_ID yet' })
    Add-Check 'ElevenLabs' $lvl $note $(if ($lvl -eq 'bad') { 'copy the voice id again from ElevenLabs > Voices' } elseif ($lvl -eq 'warn') { 'a long video needs about 7,000 characters: wait for the monthly reset or raise the plan' } else { '' })
  } catch { Add-Check 'ElevenLabs' 'bad' "ElevenLabs refused: $(Clean-Err $_)" 'check ELEVENLABS_API_KEY in Settings > Keys' }
}

# 8. Telegram (alerts to your phone)
if (-not $env:TELEGRAM_BOT_TOKEN -or -not $env:TELEGRAM_CHAT_ID) {
  Add-Check 'Telegram alerts' 'off' 'not set up: alerts show only in the app and on Outcomora' 'setup checklist section 9b'
} else {
  try {
    $me = Invoke-RestMethod -Method Get -Uri "https://api.telegram.org/bot$($env:TELEGRAM_BOT_TOKEN)/getMe" -TimeoutSec 30
    Add-Check 'Telegram alerts' 'ok' "bot @$($me.result.username) answers$(if ($Samples) { '; a test message was sent to you' })"
  } catch { Add-Check 'Telegram alerts' 'bad' "the bot did not answer: $(Clean-Err $_)" 'check TELEGRAM_BOT_TOKEN in Settings > Keys (from @BotFather)' }
}

# 9. Your sites (targets): read access only
$all = Get-Targets
if ($all) {
  foreach ($p in @($all.PSObject.Properties | Where-Object { $_.Name -notlike '_*' })) {
    $id = $p.Name; $t = $p.Value
    if ($t.paused -or "$($t.mode)" -ne 'live') { continue }
    try {
      switch ("$($t.adapter)") {
        'agent-api' {
          $key = [Environment]::GetEnvironmentVariable("$($t.key_env)")
          if (-not $key) { Add-Check "Site $id" 'bad' "$($t.key_env) is not set" "Settings > Keys: $($t.key_env)"; break }
          $r = Invoke-RestMethod -Method Get -Uri "$($t.api_url)?status=all&limit=1" -Headers @{ Authorization = "Bearer $key" } -TimeoutSec 60
          Add-Check "Site $id" 'ok' "agent API reachable with its key (read only)$(if ($t.pages_url) { '; pages endpoint set' })"
        }
        'wordpress' {
          $u = [Environment]::GetEnvironmentVariable("$($t.user_env)"); $pw = [Environment]::GetEnvironmentVariable("$($t.key_env)")
          if (-not $u -or -not $pw) { Add-Check "Site $id" 'bad' "$($t.user_env) / $($t.key_env) are not set" 'add the WordPress user and Application Password in Settings > Keys'; break }
          $h = @{ Authorization = 'Basic ' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("${u}:$pw")) }
          $me = Invoke-RestMethod -Method Get -Uri "$("$($t.site_url)".TrimEnd('/'))/wp-json/wp/v2/users/me?context=edit" -Headers $h -TimeoutSec 60
          $canPub = $me.capabilities -and $me.capabilities.publish_posts
          Add-Check "Site $id" $(if ($canPub) { 'ok' } else { 'warn' }) "signed in to WordPress as $($me.name)$(if (-not $canPub) { '; this user cannot publish posts' })"
        }
        default {}
      }
    } catch { Add-Check "Site $id" 'bad' "not reached with its key: $(Clean-Err $_)" "check $($t.key_env) and the site address in Settings > Targets" }
  }
}

# 10. Samples: real outputs that stay with you
if ($Samples) {
  if ($checks | Where-Object { $_.name -like 'Images*' -and $_.level -eq 'ok' }) {
    $o = (& "$PSScriptRoot\image-render.ps1" -Test 2>&1 | Out-String)
    if ($o -match 'IMAGE TEST OK (\S+)') { Add-Check 'Test image' 'ok' "made $($Matches[1]) (open outbox\images\go-live)" }
    else { Add-Check 'Test image' 'bad' "no image: $(Get-Short1 ($o -replace '[\r\n]+', ' ') 200)" 'the design card needs Edge (or Chrome) on this PC and one of Claude, Gemini text or FreeLLMAPI; without them it uses the built-in card' }
  }
  if ($checks | Where-Object { $_.name -eq 'ElevenLabs' -and $_.level -ne 'bad' -and $_.level -ne 'off' }) {
    $o = (& "$PSScriptRoot\elevenlabs-tts.ps1" -Test 2>&1 | Out-String)
    if ($o -match 'VOICE TEST OK (\S+)') { Add-Check 'Test voice' 'ok' "made $($Matches[1]) (open outbox\video\go-live)" }
    else { Add-Check 'Test voice' 'bad' "no voice: $(Get-Short1 ($o -replace '[\r\n]+', ' ') 200)" 'check the voice id and the plan in ElevenLabs' }
  }
  if ($checks | Where-Object { $_.name -eq 'Telegram alerts' -and $_.level -eq 'ok' }) {
    if (-not (Send-Telegram 'Webtricker AI go-live check: alerts reach your phone.')) { Add-Check 'Telegram test message' 'bad' 'the bot answered but the message did not arrive' 'check TELEGRAM_CHAT_ID: send the bot a message, then read getUpdates (checklist 9b)' }
  }
}

$ok = @($checks | Where-Object { $_.level -eq 'ok' }).Count; $wn = @($checks | Where-Object { $_.level -eq 'warn' }).Count
$bd = @($checks | Where-Object { $_.level -eq 'bad' }).Count; $of = @($checks | Where-Object { $_.level -eq 'off' }).Count
$file = Join-Path $Team 'state\go-live.json'
$prev = $null; if (Test-Path $file) { try { $prev = Get-Content $file -Raw -Encoding UTF8 | ConvertFrom-Json } catch {} }
$out = [ordered]@{ checked_at = (Get-Date).ToString('s'); samples = $Samples.IsPresent; ok = $ok; warn = $wn; bad = $bd; off = $of; checks = $checks.ToArray() }
[IO.File]::WriteAllText($file, ($out | ConvertTo-Json -Depth 5), (New-Object Text.UTF8Encoding $false))
Write-Audit 'go_live_check' '' '' '' '' "$ok ok, $wn warn, $bd bad, $of not set up$(if ($Samples) { ', with samples' })"
if ($Daily) {
  # Alert only for what is new since the last check: a service that turned red, or a key that runs out within 7 days
  # (once a day at most for each).
  $was = @{}; if ($prev) { foreach ($c in @($prev.checks)) { $was["$($c.name)"] = "$($c.level)" } }
  $newBad = @($checks | Where-Object { $_.level -eq 'bad' -and $was["$($_.name)"] -ne 'bad' })
  # LinkedIn is left out: Outcomora warns about it itself (7 days and 1 day before, by Telegram and email).
  $soon = @($checks | Where-Object { $_.expires -and $_.name -notlike 'LinkedIn*' -and (Days-Left ([datetime]$_.expires)) -le 7 })
  $sentF = Join-Path $Team 'state\go-live-alerts.json'
  $sent = @{}; if (Test-Path $sentF) { try { (Get-Content $sentF -Raw -Encoding UTF8 | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $sent[$_.Name] = "$($_.Value)" } } catch {} }
  foreach ($c in $newBad) { Send-Alert "Webtricker AI: $($c.name) stopped working: $($c.note)" 'failed' $c.next }
  foreach ($c in $soon) {
    $k = "expiry|$($c.name)"
    if ($sent[$k] -eq $Today) { continue }
    Send-Alert "Webtricker AI: the $($c.name) connection runs out on $(([datetime]$c.expires).ToString('d MMM yyyy')) ($(Days-Left ([datetime]$c.expires)) days)." 'blocker' $(if ($c.next) { $c.next } else { 'reconnect it before then' })
    $sent[$k] = $Today
  }
  [IO.File]::WriteAllText($sentF, ([pscustomobject]$sent | ConvertTo-Json -Depth 3), (New-Object Text.UTF8Encoding $false))
}
Say "GOLIVE: $ok ok, $wn warn, $bd bad, $of not set up"
