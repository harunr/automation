# Shared helpers. Dot-source with: . "$PSScriptRoot\lib.ps1"
$ErrorActionPreference = 'Stop'
$Team = Split-Path $PSScriptRoot -Parent
$Root = Split-Path $Team -Parent
$Today = Get-Date -Format 'yyyy-MM-dd'

function Import-Env {
  $f = Join-Path $Team 'config\.env'
  if (-not (Test-Path $f)) { throw "Missing $f. Copy config\.env.example to config\.env and fill it in." }
  foreach ($line in Get-Content $f) {
    if ($line -match '^\s*#' -or $line -notmatch '=') { continue }
    $k, $v = $line -split '=', 2
    Set-Item -Path "env:$($k.Trim())" -Value $v.Trim()
  }
}

function Write-Log([string]$Name, [string]$Text) {
  $dir = Join-Path $Team "logs\$Today"
  New-Item -ItemType Directory -Force $dir | Out-Null
  Add-Content -Path (Join-Path $dir "$Name.log") -Value "$(Get-Date -Format 'HH:mm:ss') $Text" -Encoding UTF8
}

function Send-Alert([string]$Text) {
  if (-not $env:TELEGRAM_BOT_TOKEN -or -not $env:TELEGRAM_CHAT_ID) { return }
  try {
    $body = @{ chat_id = $env:TELEGRAM_CHAT_ID; text = $Text } | ConvertTo-Json
    Invoke-RestMethod -Method Post -Uri "https://api.telegram.org/bot$($env:TELEGRAM_BOT_TOKEN)/sendMessage" `
      -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($body)) | Out-Null
  } catch { Write-Log 'alerts' "Telegram failed: $_" }
}

function Use-Outcomora { return ([bool]$env:OUTCOMORA_URL -and [bool]$env:AGENT_TOKEN) }

function Invoke-Outcomora([string]$Method, [string]$Path, $Body = $null) {
  $h = @{ Authorization = "Bearer $($env:AGENT_TOKEN)" }
  $uri = $env:OUTCOMORA_URL.TrimEnd('/') + $Path
  if ($null -eq $Body) { return Invoke-RestMethod -Method $Method -Uri $uri -Headers $h }
  $json = $Body | ConvertTo-Json -Depth 8
  return Invoke-RestMethod -Method $Method -Uri $uri -Headers $h -ContentType 'application/json; charset=utf-8' `
    -Body ([Text.Encoding]::UTF8.GetBytes($json))
}

function Get-ZohoToken {
  $dc = if ($env:ZOHO_DC) { $env:ZOHO_DC } else { 'com' }
  $r = Invoke-RestMethod -Method Post -Uri "https://accounts.zoho.$dc/oauth/v2/token" -Body @{
    refresh_token = $env:ZOHO_REFRESH_TOKEN; client_id = $env:ZOHO_CLIENT_ID
    client_secret = $env:ZOHO_CLIENT_SECRET; grant_type = 'refresh_token' }
  if (-not $r.access_token) { throw "Zoho token refresh failed: $($r | ConvertTo-Json -Compress)" }
  return $r.access_token
}

function Get-ZohoBase { $dc = if ($env:ZOHO_DC) { $env:ZOHO_DC } else { 'com' }; return "https://mail.zoho.$dc/api" }

function Test-Suppressed([string]$Address) {
  $f = Join-Path $Team 'state\suppression.csv'
  if (-not (Test-Path $f) -or -not $Address) { return $false }
  $a = $Address.Trim().ToLower(); $domain = ($a -split '@')[-1]
  foreach ($row in Import-Csv $f) {
    $x = "$($row.address)".Trim().ToLower()
    if ($x -and ($x -eq $a -or $x -eq $domain -or $x -eq "@$domain")) { return $true }
  }
  return $false
}

function Get-PausedAgents {
  $p = @()
  $f = Join-Path $Team 'config\paused.txt'
  if (Test-Path $f) { $p += Get-Content $f | Where-Object { $_.Trim() } | ForEach-Object { $_.Trim() } }
  if (Use-Outcomora) {
    try { $c = Invoke-Outcomora 'Get' '/api/agent/controls'; if ($c.paused) { $p += $c.paused } }
    catch { Write-Log 'runner' "Could not read Outcomora controls: $_" }
  }
  return $p
}

# Which AI engine runs agents: config\engines.json (git-ignored, written by the desktop app).
# Default: Claude Code first, Gemini CLI if a Claude run fails (usage limit or error).
function Get-EngineConfig {
  # idle_seconds: a run that prints nothing this long counts as stuck (then the other engine takes over).
  # max_minutes: a run longer than this is stopped.
  # approvals: 'app' = approve in the desktop app (outbox\approvals.csv); 'outcomora' = on Outcomora's Automation 90D tab.
  # gemini_auth: 'api_key' = Gemini CLI with GEMINI_API_KEY; 'google_login' = Antigravity CLI (agy) with your
  # Google AI Pro login (Gemini CLI no longer accepts personal Google logins).
  $c = [pscustomobject]@{ primary = 'claude'; fallback = $true; idle_seconds = 120; max_minutes = 20; approvals = 'app'; gemini_auth = 'api_key' }
  $f = Join-Path $Team 'config\engines.json'
  if (Test-Path $f) {
    try {
      $j = Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json
      if ($j.primary -in 'claude', 'gemini') { $c.primary = $j.primary }
      if ($null -ne $j.fallback) { $c.fallback = [bool]$j.fallback }
      if ([int]$j.idle_seconds -ge 30) { $c.idle_seconds = [int]$j.idle_seconds }
      if ([int]$j.max_minutes -ge 2) { $c.max_minutes = [int]$j.max_minutes }
      if ($j.approvals -in 'app', 'outcomora') { $c.approvals = $j.approvals }
      if ($j.gemini_auth -in 'api_key', 'google_login') { $c.gemini_auth = $j.gemini_auth }
    } catch { Write-Log 'runner' "engines.json unreadable, using Claude first with Gemini fallback: $_" }
  }
  return $c
}

# Drafts go to Outcomora's approval queue only when Outcomora is set up AND you chose to approve there.
function Use-OutcomoraApprovals { return ((Use-Outcomora) -and (Get-EngineConfig).approvals -eq 'outcomora') }

# Drafts must sit in outbox\drafts\<date>\. Moves any .json an agent left directly in outbox\drafts\ into
# today's folder, under a new name if that name is taken. Nothing is deleted.
function Move-StrayDrafts {
  $root = Join-Path $Team 'outbox\drafts'
  $dest = Join-Path $root $Today
  foreach ($f in Get-ChildItem $root -Filter *.json -File -ErrorAction SilentlyContinue) {
    New-Item -ItemType Directory -Force $dest | Out-Null
    $name = $f.Name; $i = 2
    while (Test-Path (Join-Path $dest $name)) { $name = "$($f.BaseName)-$i.json"; $i++ }
    Move-Item $f.FullName (Join-Path $dest $name)
    Write-Log 'runner' "Moved stray draft $($f.Name) to drafts\$Today\$name"
  }
}

# AI team Claude runs use their own Claude Code config folder, so the env block in your personal
# ~\.claude\settings.json (gateway URL, token, model) never applies to them. Log in there once with
# ai-team\scripts\claude-login.ps1. Credentials stay in this folder on your PC, outside the repo.
function Get-TeamClaudeHome {
  $base = if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { $HOME }
  $dir = Join-Path $base 'WebtrickerAI\claude'
  New-Item -ItemType Directory -Force $dir | Out-Null
  $s = Join-Path $dir 'settings.json'
  if (-not (Test-Path $s)) { Set-Content -Path $s -Value '{}' -Encoding ASCII }
  return $dir
}

# Environment names that send Claude Code somewhere other than Anthropic with your claude.ai login.
$ClaudeRouteVars = @('ANTHROPIC_BASE_URL', 'ANTHROPIC_AUTH_TOKEN', 'ANTHROPIC_API_KEY', 'ANTHROPIC_MODEL',
  'ANTHROPIC_DEFAULT_OPUS_MODEL', 'ANTHROPIC_DEFAULT_SONNET_MODEL', 'ANTHROPIC_DEFAULT_HAIKU_MODEL',
  'ANTHROPIC_SMALL_FAST_MODEL', 'ANTHROPIC_CUSTOM_HEADERS', 'CLAUDE_CODE_USE_BEDROCK', 'CLAUDE_CODE_USE_VERTEX',
  'CLAUDE_CODE_ENABLE_GATEWAY_MODEL_DISCOVERY', 'CLAUDE_CODE_OAUTH_TOKEN', 'CLAUDE_CONFIG_DIR')

# Names (never values) of route settings that the repo's own Claude settings files would still apply.
function Get-RepoClaudeRouteSettings {
  $found = @()
  foreach ($f in @('.claude\settings.json', '.claude\settings.local.json')) {
    $p = Join-Path $Root $f
    if (-not (Test-Path $p)) { continue }
    try { $j = Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $found += "$f (unreadable)"; continue }
    if ($j.env) { foreach ($n in $j.env.PSObject.Properties.Name) { if ($ClaudeRouteVars -contains $n) { $found += "$f -> $n" } } }
    if ($j.apiKeyHelper) { $found += "$f -> apiKeyHelper" }
  }
  return $found
}
