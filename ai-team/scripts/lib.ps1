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
    $p = Join-Path ([string]$Root) $f
    try { if (-not (Test-Path -LiteralPath $p)) { continue } } catch { $found += "$f (path check failed: $($_.Exception.Message))"; continue }
    try { $j = Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $found += "$f (unreadable)"; continue }
    if ($j.env) { foreach ($n in $j.env.PSObject.Properties.Name) { if ($ClaudeRouteVars -contains $n) { $found += "$f -> $n" } } }
    if ($j.apiKeyHelper) { $found += "$f -> apiKeyHelper" }
  }
  return $found
}

# Names (never values) of route settings in the AI team's own Claude settings file. claude-team-setup.ps1
# writes only permissions there, so anything found here means someone added it by hand: no Claude run then.
function Get-TeamClaudeRouteSettings {
  $found = @()
  $p = Join-Path (Get-TeamClaudeHome) 'settings.json'
  if (-not (Test-Path $p)) { return $found }
  try { $j = Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return @('team settings.json (unreadable)') }
  if ($j.env) { foreach ($n in $j.env.PSObject.Properties.Name) { if ($ClaudeRouteVars -contains $n) { $found += "team settings.json -> $n" } } }
  if ($j.apiKeyHelper) { $found += 'team settings.json -> apiKeyHelper' }
  return $found
}

# What claude-team-setup.ps1 shared with AI team Claude runs: an MCP config file and plugin folders.
function Get-TeamClaudeExtras {
  $h = Get-TeamClaudeHome
  $x = @{ mcp = $null; plugins = @() }
  $m = Join-Path $h 'webtricker-mcp.json'
  if (Test-Path $m) { $x.mcp = $m }
  $p = Join-Path $h 'webtricker-plugins.txt'
  if (Test-Path $p) {
    $x.plugins = @(Get-Content $p -Encoding UTF8 | ForEach-Object { $_.Trim() } |
      Where-Object { $d = $_; $d -and $(try { Test-Path -LiteralPath $d } catch { $false }) })
  }
  return $x
}

# ---- Shared team memory (all engines) ----
# ai-team\state\memory\team-notes.md: one dated line per run (DONE line + drafts made) and per NOTE: line an
# agent writes. Each run gets only the recent lines that fit it, so it does not redo work or repeat itself.

function Get-AgentContextConfig {
  $c = [pscustomobject]@{ budget_chars = 60000; inbox_days = 3; notes_days = 14; notes_max_lines = 40; notes_max_chars = 4000; agents = $null }
  $f = Join-Path $Team 'config\agent-context.json'
  if (Test-Path $f) {
    try {
      $j = Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json
      foreach ($k in 'budget_chars', 'inbox_days', 'notes_days', 'notes_max_lines', 'notes_max_chars') { if ([int]$j.$k -gt 0) { $c.$k = [int]$j.$k } }
      $c.agents = $j.agents
    } catch { Write-Log 'runner' "agent-context.json unreadable, using defaults: $_" }
  }
  return $c
}

function Get-TeamNotesPath { return (Join-Path $Team 'state\memory\team-notes.md') }

# Email addresses and domains named in a text (used to find notes about the same person or company).
function Get-Addresses([string]$Text) {
  $set = New-Object System.Collections.Generic.HashSet[string]
  foreach ($m in [regex]::Matches("$Text", '[A-Za-z0-9._%+-]+@([A-Za-z0-9.-]+\.[A-Za-z]{2,})')) {
    [void]$set.Add($m.Value.ToLower()); [void]$set.Add($m.Groups[1].Value.ToLower())
  }
  return @($set)
}

function Get-TeamMemoryDigest([string]$ForAgent, [string]$ForTask) {
  $f = Get-TeamNotesPath
  if (-not (Test-Path $f)) { return '' }
  $cfg = Get-AgentContextConfig
  $since = (Get-Date).AddDays(-$cfg.notes_days).ToString('yyyy-MM-dd')
  $want = Get-Addresses $ForTask
  $keep = New-Object System.Collections.Generic.List[string]
  $idx = @{}
  foreach ($ln in Get-Content $f -Encoding UTF8) {
    if ($ln -notmatch '^- (\d{4}-\d{2}-\d{2}) \S+ (\S+)') { continue }
    if ($Matches[1] -lt $since) { continue }
    $who = $Matches[2]
    $fits = ($ForAgent -eq 'lead-engineer') -or ($who -eq $ForAgent) -or ($who -eq 'mosharaf') -or ($ln -match ' NOTE: ')
    if (-not $fits -and $want.Count) { foreach ($a in $want) { if ($ln.ToLower().Contains($a)) { $fits = $true; break } } }
    if (-not $fits) { continue }
    $key = ($ln -replace '^- \S+ \S+ ', '')   # same text on another day/time = one line
    if ($idx.ContainsKey($key)) { $keep[$idx[$key]] = $ln } else { $idx[$key] = $keep.Count; $keep.Add($ln) }
  }
  # Newest lines win when the list is too long.
  $out = New-Object System.Collections.Generic.List[string]; $chars = 0
  for ($i = $keep.Count - 1; $i -ge 0 -and $out.Count -lt $cfg.notes_max_lines; $i--) {
    if ($chars + $keep[$i].Length -gt $cfg.notes_max_chars) { break }
    $out.Insert(0, $keep[$i]); $chars += $keep[$i].Length
  }
  if (-not $out.Count) { return '' }
  return "TEAM MEMORY (last $($cfg.notes_days) days, from ai-team\state\memory\team-notes.md). Do not redo an item listed here as drafted unless the task asks for it; follow every NOTE.`n" + ($out -join "`n")
}

function Get-Short1([string]$Text, [int]$Max) {
  $t = ("$Text" -replace '\s+', ' ').Trim()
  if ($t.Length -gt $Max) { return $t.Substring(0, $Max) + '...' }
  return $t
}

# After a run: one line with the DONE line and the drafts made, plus one line per NOTE: the agent wrote (max 3).
function Add-TeamNotes([string]$ForAgent, [string]$Engine, [string]$Text, [string[]]$NewDrafts) {
  $f = Get-TeamNotesPath
  New-Item -ItemType Directory -Force (Split-Path $f) | Out-Null
  if (-not (Test-Path $f)) { Set-Content -Path $f -Value '# AI team notes (run-agent.ps1 writes this file; newest at the bottom)' -Encoding UTF8 }
  $stamp = Get-Date -Format 'yyyy-MM-dd HH:mm'
  $done = ''
  $m = [regex]::Matches("$Text", '(?m)^\W*DONE:\s*(.+)$')
  if ($m.Count) { $done = Get-Short1 $m[$m.Count - 1].Groups[1].Value 200 }
  $items = @()
  foreach ($p in @($NewDrafts | Select-Object -First 6)) {
    try {
      $d = Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json
      $to = if ($d.to) { " to $($d.to)" } elseif ($d.to_name) { " to $($d.to_name)" } else { '' }
      $sub = if ($d.subject) { " `"$(Get-Short1 $d.subject 50)`"" } else { '' }
      $items += "$($d.kind)$to$sub"
    } catch {}
  }
  if (@($NewDrafts).Count -gt 6) { $items += "+$(@($NewDrafts).Count - 6) more" }
  $line = "- $stamp $ForAgent [$Engine]: DONE: $(if ($done) { $done } else { '(no DONE line)' })"
  if ($items.Count) { $line += " | drafts: $($items -join '; ')" }
  $lines = @($line -replace '[\r\n]+', ' ')
  $n = 0
  foreach ($nm in [regex]::Matches("$Text", '(?m)^\W*NOTE:\s*(.+)$')) {
    if ($n -ge 3) { break }
    $lines += "- $stamp $ForAgent NOTE: $(Get-Short1 $nm.Groups[1].Value 220)"; $n++
  }
  Add-Content -Path $f -Value $lines -Encoding UTF8
  # Keep the file small: past 1500 lines, move the oldest to team-notes-archive.md (nothing is deleted).
  $all = @(Get-Content $f -Encoding UTF8)
  if ($all.Count -gt 1500) {
    $head = @($all | Where-Object { $_ -match '^#' })
    $body = @($all | Where-Object { $_ -notmatch '^#' })
    $cut = $body.Count - 1000
    Add-Content -Path (Join-Path (Split-Path $f) 'team-notes-archive.md') -Value $body[0..($cut - 1)] -Encoding UTF8
    Set-Content -Path $f -Value (@($head) + $body[$cut..($body.Count - 1)]) -Encoding UTF8
  }
}


# ---------- targets (config\targets.json): sites, projects and research topics the team works on ----------
function Get-Targets {
  $f = Join-Path $Team 'config\targets.json'
  if (-not (Test-Path $f)) { return $null }
  try { return (Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { Write-Log 'targets' "targets.json is not valid JSON: $_"; return $null }
}
function Get-TargetIds {
  $all = Get-Targets; if (-not $all) { return @() }
  return @($all.PSObject.Properties | Where-Object { $_.Name -notlike '_*' } | ForEach-Object { $_.Name })
}
function Get-Target([string]$Id) {
  if ($Id -notmatch '^[a-z0-9][a-z0-9-]{0,40}$') { return $null }
  $all = Get-Targets; if (-not $all) { return $null }
  return $all.$Id
}
function Get-TargetDir([string]$Id) {
  $d = Join-Path $Team "state\targets\$Id"
  New-Item -ItemType Directory -Force $d | Out-Null
  return $d
}
# Only read, draft and revise can ever be allowed; anything else in targets.json is ignored.
function Test-TargetAllows($T, [string]$Action) {
  if (@('read','draft','revise') -notcontains $Action) { return $false }
  return (@($T.allow) -contains $Action)
}
