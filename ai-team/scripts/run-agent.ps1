param(
  [Parameter(Mandatory)][string]$Agent,
  [Parameter(Mandatory)][string]$Task,
  # auto = use config\engines.json (default: Claude first, Gemini CLI if Claude fails). claude / gemini = that engine only.
  [ValidateSet('auto','claude','gemini')][string]$Engine = 'auto'
)
. "$PSScriptRoot\lib.ps1"
Import-Env
# claude and gemini print UTF-8; without this Windows PowerShell 5.1 garbles non-English text.
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$OutputEncoding = New-Object System.Text.UTF8Encoding $false
# Progress lines for the desktop app and the console. Not Write-Output: inside a function that would
# become part of the function's return value.
function Say([string]$Text) { [Console]::Out.WriteLine($Text) }

$draftDir = Join-Path $Team "outbox\drafts\$Today"
New-Item -ItemType Directory -Force $draftDir | Out-Null
$logDir = Join-Path $Team "logs\$Today"
New-Item -ItemType Directory -Force $logDir | Out-Null
Set-Location $Root
$prompt = "Today is $Today (Asia/Dhaka). $Task Follow ai-team\RULES.md."

# Which engines to try, in order.
$cfg = Get-EngineConfig
$order = switch ($Engine) {
  'claude' { @('claude') }
  'gemini' { @('gemini') }
  default {
    $first = if ($cfg.primary -eq 'gemini') { 'gemini' } else { 'claude' }
    $second = if ($first -eq 'claude') { 'gemini' } else { 'claude' }
    if ($cfg.fallback) { @($first, $second) } else { @($first) }
  }
}

function Invoke-Claude {
  if (-not (Get-Command claude -ErrorAction SilentlyContinue)) { return @{ ok = $false; why = 'claude is not installed' } }
  $prevPref = $ErrorActionPreference
  # Windows PowerShell 5.1 turns a native command's stderr into errors; with 'Stop' that would abort the run.
  $ErrorActionPreference = 'Continue'
  $out = & claude -p $prompt --agent $Agent --settings (Join-Path $Team "config\agent-settings.json") --permission-mode dontAsk --output-format json 2>&1
  $code = $LASTEXITCODE
  $ErrorActionPreference = $prevPref
  $file = Join-Path $logDir "$Agent-$(Get-Date -Format HHmm).json"
  $out | Out-File -FilePath $file -Encoding utf8
  $text = ($out | Out-String)
  # A usage limit can come back as exit 0 with is_error true.
  $isError = $false
  try { $j = $text | ConvertFrom-Json; if ($j.is_error) { $isError = $true } } catch {}
  if ($code -ne 0 -or $isError) {
    $why = if ($text -match '(?i)usage limit|rate limit|limit reached|overloaded|quota') { 'usage limit or overload' } else { "exit $code" }
    return @{ ok = $false; why = $why; log = $file }
  }
  return @{ ok = $true; log = $file }
}

function Get-AgentInstructions {
  $raw = Get-Content (Join-Path $Root ".claude\agents\$Agent.md") -Raw -Encoding UTF8
  # Drop the front matter (name, model, ...); keep the instructions.
  return ($raw -replace '(?s)^---.*?\r?\n---\r?\n', '')
}

# Gemini CLI does not read files that git ignores, so the private files (memory, suppression list, recent
# inbox, leads) go into the prompt. config\.env and other secrets are never included.
function Get-PrivateContext {
  $parts = New-Object System.Collections.Generic.List[string]
  $budget = 400000
  $files = @()
  $files += Get-ChildItem (Join-Path $Team 'state\memory') -Filter *.md -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -notlike '*.example.md' }
  $files += Get-ChildItem (Join-Path $Team 'state') -Filter suppression.csv -File -ErrorAction SilentlyContinue
  $files += Get-ChildItem (Join-Path $Team 'inbox') -Recurse -File -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -ne '.keep' -and $_.LastWriteTime -gt (Get-Date).AddDays(-3) } | Sort-Object LastWriteTime -Descending
  foreach ($f in $files) {
    if ($f.Name -like '*.env*' -or $f.Extension -in '.pem', '.key') { continue }
    $body = Get-Content $f.FullName -Raw -Encoding UTF8
    if (-not $body) { continue }
    $rel = $f.FullName.Substring($Root.Length).TrimStart('\', '/')
    if ($budget - $body.Length -lt 0) { $parts.Add("(Older files left out to keep the prompt small, starting with $rel.)"); break }
    $budget -= $body.Length
    $parts.Add("=== FILE: $rel ===`n$body")
  }
  return ($parts -join "`n`n")
}

function Save-GeminiDrafts([string]$Response) {
  $kinds = @('email','follow_up','invoice_reminder','linkedin_post','linkedin_comment','linkedin_connect','facebook_post','job_application','chat_reply','blog_post','proposal')
  $saved = 0
  foreach ($m in [regex]::Matches($Response, '(?s)```json\s*(\{.*?\})\s*```')) {
    try { $d = $m.Groups[1].Value | ConvertFrom-Json } catch { Write-Log 'runner' 'gemini: skipped a block that is not valid JSON'; continue }
    if (-not $d.kind -or $kinds -notcontains $d.kind -or -not $d.body) { Write-Log 'runner' 'gemini: skipped a block without a known kind or a body'; continue }
    $d | Add-Member -NotePropertyName agent -NotePropertyValue $Agent -Force
    $flags = @(); if ($d.risk_flags) { $flags = @($d.risk_flags) }
    $d | Add-Member -NotePropertyName risk_flags -NotePropertyValue @(@($flags) + 'engine_gemini' | Select-Object -Unique) -Force
    $label = if ($d.subject) { "$($d.subject)" } elseif ($d.to_name) { "$($d.to_name)" } else { 'item' }
    $slug = (($label.ToLower() -replace '[^a-z0-9]+', '-').Trim('-'))
    if ($slug.Length -gt 40) { $slug = $slug.Substring(0, 40).Trim('-') }
    if (-not $slug) { $slug = 'item' }
    $name = "$Agent-$($d.kind)-$slug.json"; $i = 2
    while (Test-Path (Join-Path $draftDir $name)) { $name = "$Agent-$($d.kind)-$slug-$i.json"; $i++ }
    [IO.File]::WriteAllText((Join-Path $draftDir $name), ($d | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding $false))
    $saved++
  }
  return $saved
}

function Invoke-Gemini {
  if (-not $env:GEMINI_API_KEY) {
    return @{ ok = $false; why = 'Gemini fallback is off: no GEMINI_API_KEY in ai-team\config\.env' }
  }
  if (-not (Get-Command gemini -ErrorAction SilentlyContinue)) {
    return @{ ok = $false; why = 'gemini is not installed (npm install -g @google/gemini-cli)' }
  }
  $private = if ($env:GEMINI_SEND_PRIVATE_FILES -eq 'true') { Get-PrivateContext } else {
    '(Withheld: Mosharaf has not allowed private files on Gemini. Work from the task, the rules and files you can read in the repo. If the task needs private data such as leads or inbox mail, draft nothing for it and say so in your DONE line.)'
  }
  $context = @"
You are running as the Webtricker AI team agent "$Agent". Your instructions are below, then the team rules,
then private files from this PC. Follow them exactly.

IMPORTANT for this run (you are on Gemini CLI, not Claude Code):
- You cannot write files, run commands or open web pages in this run. Do not try.
- Instead of writing draft files, put EACH draft in your answer as its own fenced block that starts with
  ``````json and holds one object in the draft format from the rules. The runner saves each block as a draft.
- Put report text (summaries, notes) in plain text outside the json blocks.
- You only draft. Nothing you write is sent except by Mosharaf himself, after he approves it.
- End with the DONE line the rules ask for.

===== AGENT INSTRUCTIONS ($Agent) =====
$(Get-AgentInstructions)

===== TEAM RULES (ai-team\RULES.md) =====
$(Get-Content (Join-Path $Team 'RULES.md') -Raw -Encoding UTF8)

===== MOSHARAF'S DECISIONS (ai-team\state\memory\decisions.md; newer ones win) =====
$(Get-Content (Join-Path $Team 'state\memory\decisions.md') -Raw -Encoding UTF8 -ErrorAction SilentlyContinue)

===== PRIVATE FILES (from this PC) =====
$private
"@
  # Gemini runs with a locked-down settings file: API-key login, no shell, no file writes, no web fetch, no MCP servers.
  $prevSettings = $env:GEMINI_CLI_SYSTEM_SETTINGS_PATH
  $env:GEMINI_CLI_SYSTEM_SETTINGS_PATH = Join-Path $Team 'config\gemini-settings.json'
  $prevPref = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  # The long context goes in on stdin (a command line is limited to 32K characters); -p adds the task.
  $file = Join-Path $logDir "$Agent-$(Get-Date -Format HHmm)-gemini.json"
  $errFile = "$file.stderr.txt"
  $out = $context | & gemini -p $prompt --approval-mode default --output-format json 2> $errFile
  $code = $LASTEXITCODE
  $ErrorActionPreference = $prevPref
  $env:GEMINI_CLI_SYSTEM_SETTINGS_PATH = $prevSettings
  $out | Out-File -FilePath $file -Encoding utf8
  $text = ($out | Out-String) + "`n" + (Get-Content $errFile -Raw -ErrorAction SilentlyContinue)
  $response = $null
  try {
    $j = ($out | Out-String) | ConvertFrom-Json
    $response = $j.response
    if ($j.error -and $code -eq 0) { $code = 1 }
  } catch {}
  if ($code -ne 0 -or -not $response) {
    $why = if ($text -match '(?i)quota|rate limit|resource.?exhausted|429') { 'Gemini limit reached' } else { "exit $code, see $file" }
    return @{ ok = $false; why = $why; log = $file }
  }
  $n = Save-GeminiDrafts $response
  $report = Join-Path $Team "outbox\reports\$Today-$Agent-gemini.md"
  New-Item -ItemType Directory -Force (Split-Path $report) | Out-Null
  Add-Content -Path $report -Value "# $Agent on Gemini, $(Get-Date -Format HH:mm)`n`nTask: $Task`n`n$response`n" -Encoding UTF8
  Say "Gemini saved $n draft(s). Report: ai-team\outbox\reports\$Today-$Agent-gemini.md"
  return @{ ok = $true; log = $file }
}

$result = $null; $used = $null; $tried = @()
foreach ($e in $order) {
  Say "ENGINE: $e ($Agent)"
  $r = if ($e -eq 'claude') { Invoke-Claude } else { Invoke-Gemini }
  if ($r.ok) { $result = $r; $used = $e; break }
  $tried += "$e ($($r.why))"
  Say "$e failed: $($r.why)"
  Write-Log 'runner' "$Agent on $e failed: $($r.why)"
}

if (-not $result) {
  $msg = "$Agent failed on every engine: $($tried -join '; ')"
  Say $msg
  Write-Log 'runner' $msg
  Send-Alert "Webtricker AI: $msg. Logs: ai-team\logs\$Today"
  if (Use-Outcomora) { try { Invoke-Outcomora 'Post' '/api/agent/runs' @{ agent = $Agent; ok = $false; summary = "Failed: $Task" } | Out-Null } catch {} }
  exit 1
}
if ($tried.Count -gt 0) { Send-Alert "Webtricker AI: $Agent ran on $used after: $($tried -join '; ')" }
Say "Done on $used. Log: $($result.log)"
Write-Log 'runner' "$Agent ok on $used"
if (Use-Outcomora) { try { Invoke-Outcomora 'Post' '/api/agent/runs' @{ agent = $Agent; ok = $true; summary = "[$used] $Task" } | Out-Null } catch { Write-Log 'runner' "Run log to Outcomora failed: $_" } }
