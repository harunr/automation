param(
  [Parameter(Mandatory)][string]$Agent,
  [Parameter(Mandatory)][string]$Task,
  # auto = use config\engines.json (default: Claude first, Gemini CLI if Claude fails). claude / gemini = that engine only.
  [ValidateSet('auto','claude','gemini','omniroute')][string]$Engine = 'auto',
  # Optional target from config\targets.json (a site, project or research topic). Adds its rules, notes and
  # content list to the task; a private or client target makes the whole run private.
  [string]$Target = '',
  # Optional to-do item (state\todo\<today>.json) this run works on; the app's Start now passes it.
  [string]$Todo = ''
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

# ---------- Pause all, job state ----------
if (Test-PausedAll) {
  Say 'PAUSED: Pause all is on (config\paused.txt has *). Press Resume all in the app to run again.'
  Say 'PHASE: paused'
  Write-Log 'runner' "$Agent not started: Pause all is on"
  exit 3
}
if ("$env:WT_JOB_ID" -notmatch '^[A-Za-z0-9-]{6,40}$') { $env:WT_JOB_ID = (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + ([guid]::NewGuid().ToString('N').Substring(0, 6)) }
$JobId = $env:WT_JOB_ID
$attempt = 1; if ([int]"$env:WT_JOB_ATTEMPT" -gt 1) { $attempt = [int]$env:WT_JOB_ATTEMPT }
Save-JobState $JobId @{ id = $JobId; agent = $Agent; task = $Task; target = $Target; engine = $Engine; pid = $PID
  started = (Get-Date).ToString('s'); status = 'running'; drafts = 0; attempt = $attempt }
Write-Audit 'run_start' $Agent '' $Target '' (Get-Short1 $Task 120)
# A run for a to-do item (todo-work.ps1, run-plan.ps1 or the app's Start now) moves that item along. Cleared here so
# hand-offs and reviews started by this run don't move it again.
$TodoId = if ($Todo -match '^[a-z0-9-]{3,80}$') { $Todo } elseif ("$env:WT_TODO_ID" -match '^[a-z0-9-]{3,80}$') { "$env:WT_TODO_ID" } else { '' }
$env:WT_TODO_ID = ''
if ($TodoId) { Set-TodoItem $TodoId @{ status = 'running'; at = (Get-Date).ToString('HH:mm'); job = $JobId; note = '' } }
if ($TodoId) { Set-GapFromTodo $TodoId 'running' }

# Privacy is judged on the task as given, before the runner adds target rules, notes and the board.
$TaskAsGiven = $Task

# ---------- target (config\targets.json) ----------
$targetCfg = $null
if ($Target) {
  $targetCfg = Get-Target $Target
  if (-not $targetCfg) { Say "TARGET: '$Target' is not in config\targets.json"; Save-JobState $JobId @{ status = 'failed'; why = 'unknown target' }; throw "Unknown target $Target" }
  $tDir = Get-TargetDir $Target
  $tb = New-Object System.Collections.Generic.List[string]
  $tb.Add("TARGET: $Target = $($targetCfg.name) ($($targetCfg.type), adapter $($targetCfg.adapter))$(if ($targetCfg.site_url) { ", $($targetCfg.site_url)" }).")
  $allow = @(@($targetCfg.allow) | Where-Object { @('read','draft','revise') -contains $_ })
  $tb.Add("You may: $($allow -join ', '). Publishing, sending, deleting and deploying are always Mosharaf's. Put ""target"": ""$Target"" in every draft.")
  if ("$($targetCfg.type)" -eq 'site') {
    $tb.Add('Website drafts: kind blog_post (new post: subject = title, body = full HTML content, plus slug, seo_title <=60, seo_description <=160, focus_keyword, excerpt) or blog_revision (change to an existing post: slug from the snapshot, only the fields you change, why = the reason). channel website.')
    $tb.Add('Landing and authority pages: kind landing_page, page_type landing | service | authority | resource | comparison, subject = the H1, body = the whole page as HTML sections (problem, offer, proof only as written in the facts, FAQ, one call to action), plus slug, seo_title, seo_description, focus_keyword. It always reaches the site as an unpublished page draft.')
    if (@('agent-api', 'wordpress') -notcontains "$($targetCfg.adapter)") {
      $tb.Add('This site has no write access: Mosharaf copies the approved draft into the site by hand, so give the full ready-to-paste content. Its content list comes from the public sitemap (titles from the address): open the page itself before you draft a blog_revision, and put its address in why.')
    }
  }
  if ("$($targetCfg.type)" -eq 'research') {
    $tb.Add("Research target. Topics: $(@($targetCfg.topics) -join '; '). Write a report only, no drafts, to ai-team\outbox\reports\$Today-$Target-research.md (on engines that cannot write files, put the report in your answer; the runner saves it). Format: ## Question, ## Findings with one bullet per claim, each ending with (source: <URL>, read $Today), ## Not clear yet. A claim without a source does not go in. Never invent numbers or names.")
  }
  $cf = Join-Path $tDir 'snapshot\categories.json'
  if (Test-Path $cf) {
    try {
      $cn = @((Get-Content $cf -Raw -Encoding UTF8 | ConvertFrom-Json).categories | ForEach-Object { "$($_.name)" } | Where-Object { $_ -and $_ -ne 'Uncategorized' } | Select-Object -First 40)
      if ($cn.Count) { $tb.Add("CATEGORIES on this site: $($cn -join '; '). A website draft here carries ""category"" (one of these names), ""niche"" (the product area, a few words) and ""content_type"" (money for a review, comparison or best-of post; informational otherwise).") }
    } catch {}
  }
  $rf = Join-Path $tDir 'rules.md'
  if (Test-Path $rf) { $tb.Add("TARGET RULES:`n" + (Get-Short1 (Get-Content $rf -Raw -Encoding UTF8) 3000)) }
  $nf = Join-Path $tDir 'notes.md'
  if (Test-Path $nf) { $tb.Add("TARGET NOTES (latest; what the other leads did and found here):`n" + ((Get-Content $nf -Encoding UTF8 | Select-Object -Last 15) -join "`n")) }
  $bd = Get-BoardDigest $Target
  if ($bd) { $tb.Add($bd) }
  $sf = Join-Path $tDir 'snapshot\posts.json'
  if (Test-Path $sf) {
    try {
      $snap = Get-Content $sf -Raw -Encoding UTF8 | ConvertFrom-Json
      $lines = @($snap.posts | Select-Object -First 60 | ForEach-Object { "- $($_.slug) | $(if ($_.published) { 'published' } else { 'draft' }) | updated $("$($_.updated)".Substring(0, [Math]::Min(10, "$($_.updated)".Length))) | seo $($_.seo_score) | $($_.title)" })
      $tb.Add("CONTENT LIST (read $($snap.read_at), $($snap.count) posts; slug | state | updated | seo score | title):`n" + ($lines -join "`n"))
    } catch { Say "  could not read the target snapshot: $($_.Exception.Message)" }
  }
  $Task = "$Task`n`n" + ($tb -join "`n`n")
  Say "TARGET: $Target ($($targetCfg.name))"
}
# One job per target at a time, so two leads never write drafts for the same site at the same moment.
$targetLock = $null
if ($Target) {
  $targetLock = Enter-Lock "target-$Target" 30
  $lockMin = if ("$env:WT_FROM_APP" -eq '1') { 5 } else { 30 }
  if (-not $targetLock) {
    Say "Another job kept target $Target busy for $lockMin minutes; this run stops without doing anything. Run it again when that job ends."
    Say 'PHASE: failed'
    Write-Log 'runner' "$Agent skipped: target $Target busy"
    Save-JobState $JobId @{ status = 'failed'; why = "target $Target busy" }
    Write-Audit 'run_failed' $Agent '' $Target '' "target busy for $lockMin minutes"
    if ($TodoId) { Set-TodoItem $TodoId @{ status = 'blocked'; note = "The site was busy for $lockMin minutes. Try again later." } }
    if ($TodoId) { Set-GapFromTodo $TodoId 'blocked' }
    exit 1
  }
}
# Hand-off chain (the runner runs HANDOFF lines; see the end of this file).
$Hop = 0; if ([int]"$env:WT_HOP" -gt 0) { $Hop = [int]$env:WT_HOP }
$ChainId = "$env:WT_CHAIN_ID"; if ($ChainId -notmatch '^[0-9a-f]{8}$') { $ChainId = [guid]::NewGuid().ToString('N').Substring(0, 8) }
$ChainFrom = "$env:WT_CHAIN_FROM"; $BoardId = "$env:WT_BOARD_ID"; $NoHandoff = ("$env:WT_NO_HANDOFF" -eq '1')
if ($Hop -gt 0 -and $ChainFrom -and -not $NoHandoff) {
  $Task = "$Task`n`nHANDED OVER by $ChainFrom (hop $Hop of 3). Build on what it did (team memory and the board). Do your own role's part only."
  if (-not $Target) { $bd = Get-BoardDigest ''; if ($bd) { $Task = "$Task`n`n$bd" } }
}
if ($NoHandoff) { $Task = "$Task`n`nDo not write HANDOFF lines in this run." }
# Standing instructions from the app (Projects > Instructions), on every engine.
try { $si = Get-StandingInstructions "$Target"; if ($si) { $Task = "$Task`n`n$si"; Say "INSTRUCTIONS: yours from the app$(if ($Target) { " (team and $Target)" } else { ' (team)' })" } } catch { Write-Log 'runner' "standing instructions not read: $_" }
$runStart = Get-Date
$prompt = "Today is $Today (Asia/Dhaka). $Task Follow ai-team\RULES.md."

# Private or public task. Private work never goes to a free engine. When unsure: private.
function Get-TaskPrivacy {
  $f = Join-Path $Team 'config\agent-privacy.json'
  $pub = @()
  if (Test-Path $f) { try { $pub = @((Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json).public) } catch {} }
  if ($pub -notcontains $Agent) { return 'private' }
  # A public agent asked about leads, inbox, clients, invoices or a person's address becomes private.
  if ($TaskAsGiven -match '(?i)\blead|inbox|outreach|client|invoice|zoho|reply to|email to|follow.?up|case.?stud|nda|@[a-z0-9.-]+\.[a-z]{2,}') { return 'private' }
  return 'public'
}
$privacy = Get-TaskPrivacy
if ($targetCfg -and ("$($targetCfg.privacy)" -ne 'public' -or "$($targetCfg.owner)" -eq 'client')) { $privacy = 'private' }
Say "PRIVACY: $privacy"

# Shared team memory: recent DONE lines, drafts and NOTEs that fit this agent and task (all engines get it).
$memory = Get-TeamMemoryDigest $Agent $Task
# Today's plan items this lead owns (state\today-plan.json from sync-90d.ps1; lead-engineer sees all). Every line
# starts with "- " and never has the agent name between spaces, so free engines (public work) don't get them.
$planFile = Join-Path $Team 'state\today-plan.json'
if ($Agent -like 'lead-*' -and (Test-Path $planFile)) {
  try {
    $plan = Get-Content $planFile -Raw -Encoding UTF8 | ConvertFrom-Json
    if ("$($plan.date)" -eq $Today) {
      $mine = @(@($plan.items) | Where-Object { $_ -and ($_.owner -eq $Agent -or $Agent -eq 'lead-engineer') } | Select-Object -First 15)
      if ($mine.Count) {
        $pl = @('- PLAN: items from Mosharaf''s 90D plan and Plan_3_6M for today. Draft what fits your job; list what needs him. Never mark them done.')
        foreach ($it in $mine) {
          $late = ''; if ($it.overdue) { $late = ' (overdue)' }
          $pl += "- PLAN [$($it.owner)] $($it.due)$($late): $(Get-Short1 "$($it.title)" 200)"
        }
        $memory = (@($memory, ($pl -join "`n")) | Where-Object { $_ }) -join "`n"
        Say "PLAN: $($mine.Count) item(s) from today's plan"
      }
    }
  } catch { Say "  could not read today-plan.json: $($_.Exception.Message)" }
}
if ($memory) { Say "MEMORY: $(@($memory -split "`n").Count - 1) note line(s) from team-notes.md" }
# Playbooks (ai-team\skills\<lead>): Claude gets the list and opens the one that fits; other engines get the best one
# or two inline. Files this lead read last time and that have not changed are named, so Claude can skip them.
$playbooks = Get-Playbooks $Agent $Task
if (@($playbooks.all).Count) { Say "PLAYBOOKS: $(@($playbooks.all).Count) for $Agent$(if (@($playbooks.picked).Count) { "; best fit: $((@($playbooks.picked) | ForEach-Object { Split-Path $_.path -Leaf }) -join ', ')" })" }
$unchanged = Get-UnchangedHint $Agent
function Get-PlaybookBlock { return (Get-PlaybookText $playbooks) }
# Version for engines that may not get private data (free keys, FreeLLMAPI): no email addresses, and only this
# agent's own lines plus NOTEs.
function Get-MemoryBlock([bool]$Private) {
  if (-not $memory) { return '' }
  if ($Private) { return "===== $memory" }
  $lines = @(@($memory -split "`n") | Where-Object { $_ -notmatch '@' -and ($_ -notmatch '^- ' -or $_ -match " $Agent " -or $_ -match ' NOTE: ') })
  if (@($lines | Where-Object { $_ -match '^- ' }).Count -eq 0) { return '' }
  return "===== " + ($lines -join "`n")
}

# Which engines to try, in order.
# Private (main, secure) work: only Claude (claude.ai login) and Gemini; never OmniRoute.
# Public work (light research, posts, SEO): OmniRoute first to save Claude quota, then Claude, then Gemini.
$cfg = Get-EngineConfig
# Engines / Models list (config\engine-chain.json, from the app's Settings). Without it: the old order below.
$chain = @()
$chainFile = Join-Path $Team 'config\engine-chain.json'
if (Test-Path $chainFile) { try { $chain = @(Get-Content $chainFile -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { Write-Log 'runner' "engine-chain.json unreadable, using the default order: $_" } }
$healthFile = Join-Path $Team 'state\engine-health.json'
$usageFile = Join-Path $Team "state\engine-usage-$Today.json"
function Read-JsonHash([string]$f) {
  $h = @{}
  if (Test-Path $f) { try { $o = Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json; foreach ($p in $o.PSObject.Properties) { $h[$p.Name] = $p.Value } } catch {} }
  return $h
}
function Save-JsonHash([string]$f, $h) {
  New-Item -ItemType Directory -Force (Split-Path $f) | Out-Null
  [IO.File]::WriteAllText($f, ($h | ConvertTo-Json -Depth 4), (New-Object System.Text.UTF8Encoding $false))
}
$health = Read-JsonHash $healthFile
$usage = Read-JsonHash $usageFile
$chainById = @{}
foreach ($c in $chain) { $chainById["$($c.id)"] = $c }

$order = @(switch ($Engine) {
  'claude' { @('claude') }
  'gemini' { @('gemini') }
  'omniroute' { @('omniroute') }
  default {
    if ($chain.Count) {
      foreach ($c in $chain) {
        $cid = "$($c.id)"
        if (-not $c.on) { continue }
        # Private and client work only on engines marked private_ok (Claude login always counts as private-ok).
        if ($privacy -ne 'public' -and -not $c.private_ok -and "$($c.type)" -ne 'claude-login') { continue }
        $rest = $health[$cid]
        if ($rest -and $rest.until -and ([datetime]$rest.until) -gt (Get-Date)) { Say "  $cid rests after failures until $($rest.until)"; continue }
        if ([int]$c.daily_cap -gt 0 -and [int]$usage[$cid] -ge [int]$c.daily_cap) { Say "  $cid reached its daily cap ($($c.daily_cap))"; continue }
        # Token budget: switch to the next engine at 90% of the day's budget, before the service's own limit stops a run.
        $tk = [long]$usage["$cid@tokens"]
        if ([long]$c.token_cap -gt 0 -and $tk -ge [long]$c.token_cap * 0.9) { Say "  $cid used $tk of its $($c.token_cap) tokens today; next engine"; continue }
        "chain:$cid"
      }
    } else {
      $first = if ($cfg.primary -eq 'gemini') { 'gemini' } else { 'claude' }
      $second = if ($first -eq 'claude') { 'gemini' } else { 'claude' }
      $main = if ($cfg.fallback) { @($first, $second) } else { @($first) }
      if ($privacy -eq 'public' -and $env:OMNIROUTE_BASE_URL) { @('omniroute') + $main } else { $main }
    }
  }
})
# Preferred engine per lead: an engine whose prefer_for names this agent goes first (the others stay as fallbacks).
if ($chain.Count -and $order.Count -gt 1) {
  $pref = @($order | Where-Object { $_ -like 'chain:*' -and @($chainById[($_ -replace '^chain:', '')].prefer_for) -contains $Agent })
  if ($pref.Count) { $order = @($pref) + @($order | Where-Object { $pref -notcontains $_ }); Say "  $Agent prefers $($pref[0] -replace '^chain:', '')" }
}
if (-not $order.Count) { $order = @('claude') }
# J19: checking a live page (meta, title, H1, schema, an audit or a URL) by an SEO agent runs on Claude or Gemini only,
# never on an OpenAI-compatible engine (OmniRoute, FreeLLMAPI). A free model there wrote meta text the page doesn't
# have. Picking OmniRoute yourself in the Engine list still uses it.
$SeoAgents = @('lead-seo', 'worker-seo-page-check', 'worker-seo-technical', 'worker-seo-authority', 'worker-seo-citations', 'worker-seo-brief')
if ($SeoAgents -contains $Agent -and $Engine -ne 'omniroute' -and $TaskAsGiven -match '(?i)https?://|\bmeta\b|title tag|seo title|\bh1\b|homepage|home page|page check|on-page|canonical|schema|\baudit') {
  $dropped = @($order | Where-Object { $_ -eq 'omniroute' -or ($_ -like 'chain:*' -and "$($chainById[($_ -replace '^chain:', '')].type)" -eq 'openai-compatible') })
  if ($dropped.Count) {
    $order = @($order | Where-Object { $dropped -notcontains $_ })
    if (-not $order.Count) { $order = @('claude') }
    Say "PAGE CHECK: runs on Claude or Gemini only; left out $(($dropped | ForEach-Object { $_ -replace '^chain:', '' }) -join ', ')"
  }
}

# Runs one engine from the list, with its own key and settings set only for this call.
function Invoke-ChainEngine([string]$Id) {
  $c = $chainById[$Id]
  $saved = @{}
  foreach ($n in 'GEMINI_API_KEY', 'GEMINI_SEND_PRIVATE_FILES', 'AGY_SEND_PRIVATE_FILES', 'OMNIROUTE_BASE_URL', 'OMNIROUTE_TOKEN', 'OMNIROUTE_MODEL', 'OMNIROUTE_API') { $saved[$n] = [Environment]::GetEnvironmentVariable($n) }
  $savedAuth = $cfg.gemini_auth
  try {
    switch ("$($c.type)") {
      'claude-login' { return Invoke-Claude }
      'antigravity-login' {
        $cfg.gemini_auth = 'google_login'
        if ($c.private_ok) { $env:AGY_SEND_PRIVATE_FILES = 'true' } else { $env:AGY_SEND_PRIVATE_FILES = '' }
        return Invoke-Gemini
      }
      'gemini-key' {
        $cfg.gemini_auth = 'api_key'
        $env:GEMINI_API_KEY = [Environment]::GetEnvironmentVariable("$($c.key_env)")
        if ($c.private_ok) { $env:GEMINI_SEND_PRIVATE_FILES = 'true' } else { $env:GEMINI_SEND_PRIVATE_FILES = '' }
        return Invoke-Gemini
      }
      'openai-compatible' {
        $env:OMNIROUTE_BASE_URL = ("$($c.base_url)" -replace '/v1/?$', '')
        $env:OMNIROUTE_TOKEN = [Environment]::GetEnvironmentVariable("$($c.key_env)")
        $env:OMNIROUTE_MODEL = "$($c.model)"
        $env:OMNIROUTE_API = 'openai'
        return Invoke-OmniRoute
      }
      default { return @{ ok = $false; why = "unknown engine type $($c.type)" } }
    }
  } finally {
    foreach ($n in $saved.Keys) { Set-Item -Path "env:$n" -Value "$($saved[$n])" }
    $cfg.gemini_auth = $savedAuth
  }
}

# ---- Running a CLI with live output, an idle limit and a total time limit ----

# Windows command-line quoting (the rules CommandLineToArgvW and node use).
function ConvertTo-CmdArg([string]$a) {
  if ($a -ne '' -and $a -notmatch '[\s"]') { return $a }
  $sb = New-Object System.Text.StringBuilder
  [void]$sb.Append('"'); $bs = 0
  foreach ($ch in $a.ToCharArray()) {
    if ($ch -eq [char]'\') { $bs++; continue }
    if ($ch -eq [char]'"') { [void]$sb.Append('\' * ($bs * 2 + 1)); [void]$sb.Append('"'); $bs = 0; continue }
    if ($bs) { [void]$sb.Append('\' * $bs); $bs = 0 }
    [void]$sb.Append($ch)
  }
  [void]$sb.Append('\' * ($bs * 2)); [void]$sb.Append('"')
  return $sb.ToString()
}

# Finds the real program behind a command. npm installs a .cmd/.ps1 shim; running node with the package's
# script directly lets this runner read its output line by line and stop it cleanly.
function Resolve-Cli([string]$Name, [string[]]$Targets) {
  $cmd = Get-Command $Name -ErrorAction SilentlyContinue | Select-Object -First 1
  if (-not $cmd) { return $null }
  $path = $cmd.Source
  if ($path -match '\.exe$') { return @{ exe = $path; pre = @(); viaCmd = $false } }
  $dir = Split-Path $path
  foreach ($rel in $Targets) {
    $t = Join-Path $dir $rel
    if (-not (Test-Path $t)) { continue }
    if ($t -match '\.exe$') { return @{ exe = $t; pre = @(); viaCmd = $false } }
    $node = Join-Path $dir 'node.exe'
    if (-not (Test-Path $node)) { $n = Get-Command node -ErrorAction SilentlyContinue | Select-Object -First 1; $node = if ($n) { $n.Source } else { $null } }
    if ($node) { return @{ exe = $node; pre = @($t); viaCmd = $false } }
  }
  $shim = [IO.Path]::ChangeExtension($path, '.cmd')
  if (-not (Test-Path $shim)) { $shim = $path }
  return @{ exe = 'cmd.exe'; pre = @('/d', '/c', $shim); viaCmd = $true }
}

# Runs the program, calls $OnLine for every output line (it may return a reason to stop), and stops the
# program if it prints nothing for $IdleSec seconds or runs longer than $MaxSec seconds.
function Invoke-Streamed($Cli, [string[]]$Arguments, [string]$StdinText, [scriptblock]$OnLine, [int]$IdleSec, [int]$MaxSec, [string]$LogFile, [hashtable]$EnvSet = @{}, [string[]]$EnvRemove = @(), [string]$WorkDir = $Root) {
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $Cli.exe
  $argv = @($Cli.pre) + @($Arguments)
  if ($Cli.viaCmd) { $argv = $argv | ForEach-Object { $_ -replace '[&|<>^%]', ' ' } }
  $psi.Arguments = (@($argv | ForEach-Object { ConvertTo-CmdArg $_ })) -join ' '
  $psi.UseShellExecute = $false
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $psi.RedirectStandardInput = $true
  $psi.CreateNoWindow = $true
  $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
  $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
  $psi.WorkingDirectory = $WorkDir
  foreach ($n in $EnvRemove) { if ($psi.EnvironmentVariables.ContainsKey($n)) { $psi.EnvironmentVariables.Remove($n) } }
  foreach ($k in $EnvSet.Keys) { $psi.EnvironmentVariables[$k] = [string]$EnvSet[$k] }
  $proc = [Diagnostics.Process]::Start($psi)
  $log = New-Object System.IO.StreamWriter($LogFile, $false, (New-Object System.Text.UTF8Encoding $false))
  # If the program quits before it reads its input (a bad setting, a refused start), writing to it fails with
  # "The pipe has been ended". Note it and keep reading, so the program's own error message shows up.
  try {
    if ($StdinText) {
      $bytes = (New-Object System.Text.UTF8Encoding $false).GetBytes($StdinText)
      $proc.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
    }
    $proc.StandardInput.Close()
  } catch {
    $log.WriteLine("[runner] the program closed its input early: $($_.Exception.Message)"); $log.Flush()
    & $OnLine "the program stopped before reading its input" 'err' | Out-Null
    try { $proc.StandardInput.Dispose() } catch {}
  }
  $outT = $proc.StandardOutput.ReadLineAsync(); $errT = $proc.StandardError.ReadLineAsync()
  $t0 = Get-Date; $lastAt = Get-Date; $outDone = $false; $errDone = $false; $stop = $null
  while (-not ($outDone -and $errDone)) {
    $any = $false
    if (-not $outDone -and $outT.Wait(250)) {
      $ln = $outT.Result
      if ($null -eq $ln) { $outDone = $true } else {
        $any = $true; $lastAt = Get-Date; $log.WriteLine($ln); $log.Flush()
        $stop = & $OnLine $ln 'out'; if ($stop) { break }
        $outT = $proc.StandardOutput.ReadLineAsync()
      }
    }
    if (-not $errDone -and $errT.IsCompleted) {
      $ln = $errT.Result
      if ($null -eq $ln) { $errDone = $true } else {
        $any = $true; $lastAt = Get-Date; $log.WriteLine("[stderr] $ln"); $log.Flush()
        $stop = & $OnLine $ln 'err'; if ($stop) { break }
        $errT = $proc.StandardError.ReadLineAsync()
      }
    }
    if (((Get-Date) - $lastAt).TotalSeconds -gt $IdleSec) { $stop = "no output for $IdleSec seconds"; break }
    if (((Get-Date) - $t0).TotalSeconds -gt $MaxSec) { $stop = "still running after $([int]($MaxSec / 60)) minutes"; break }
    if (-not $any -and $outDone) { Start-Sleep -Milliseconds 200 }
  }
  $code = $null
  if ($stop) {
    Stop-Tree $proc
    $log.WriteLine("[runner] stopped: $stop")
  } else {
    $proc.WaitForExit(); $code = $proc.ExitCode
  }
  $log.Close()
  return @{ code = $code; stop = $stop }
}

# Ends the program and everything it started (node, sub-agents). No PowerShell stderr redirection here:
# with ErrorActionPreference 'Stop' Windows PowerShell 5.1 can turn it into an error.
function Stop-Tree($Proc) {
  try {
    $k = New-Object System.Diagnostics.ProcessStartInfo
    $k.FileName = 'taskkill.exe'; $k.Arguments = "/T /F /PID $($Proc.Id)"
    $k.UseShellExecute = $false; $k.CreateNoWindow = $true; $k.RedirectStandardOutput = $true; $k.RedirectStandardError = $true
    $kp = [Diagnostics.Process]::Start($k); [void]$kp.WaitForExit(10000)
  } catch {}
  try { if (-not $Proc.HasExited) { $Proc.Kill() } } catch {}
}

function Get-Short([string]$Text, [int]$Max) {
  $t = ($Text -replace '\s+', ' ').Trim()
  if ($t.Length -gt $Max) { return $t.Substring(0, $Max) + '...' }
  return $t
}

function Invoke-Claude {
  $cli = Resolve-Cli 'claude' @('node_modules\@anthropic-ai\claude-code\bin\claude.exe', 'node_modules\@anthropic-ai\claude-code\cli.js')
  if (-not $cli) { return @{ ok = $false; why = 'claude is not installed' } }
  # Fail closed: only Anthropic with the claude.ai login. A gateway or custom URL means no Claude run.
  $route = @(Get-RepoClaudeRouteSettings) + @(Get-TeamClaudeRouteSettings)
  if ($route.Count -gt 0) { return @{ ok = $false; why = "Claude settings point to another route ($($route -join ', ')); not running Claude" } }
  $teamHome = Get-TeamClaudeHome
  Say 'PHASE: claude running'
  $file = Join-Path $logDir "$Agent-$(Get-Date -Format HHmm).json"
  $acc = @{ result = $null; isError = $false }
  $on = {
    param($line, $stream)
    if ($stream -eq 'err') {
      Say "  $line"
      if ($line -match "(?i)unknown option\W+(--[a-z0-9-]+)") { return "unknown-option $($Matches[1])" }
      if ($line -match '(?i)run /login|not logged in|invalid api key|please log ?in|authentication') { return 'Claude is not logged in for the AI team yet: run ai-team\scripts\claude-login.ps1 once (or the Log in button in the app)' }
      if ($line -match '(?i)usage limit|limit reached|rate.?limit|quota|overloaded|credit balance') { return 'Claude usage limit or rate limit' }
      return $null
    }
    try { $ev = $line | ConvertFrom-Json } catch { Say "  $line"; return $null }
    if ($ev.type -eq 'system' -and $ev.subtype -eq 'init') {
      $src = "$($ev.apiKeySource)"
      if ($src -and $src -ne 'none') { Say "AUTH: Claude tried an API key ($src); stopped, AI team runs use only your claude.ai login"; return "Claude was not on your claude.ai login ($src)" }
      if ($ev.model -and "$($ev.model)" -notmatch '^claude-') { Say "AUTH: Claude reported model '$($ev.model)', not an Anthropic model; stopped"; return 'Claude was not on an Anthropic model' }
      Say 'AUTH: Claude is using your claude.ai login'
      if ($ev.model) { Say "  model: $($ev.model)" }
    } elseif ($ev.type -eq 'assistant') {
      foreach ($c in @($ev.message.content)) {
        if ($c.type -eq 'text' -and $c.text) {
          if ($c.text -match '(?i)usage limit reached|limit reached\|') { return 'Claude usage limit' }
          Say ('  Claude: ' + (Get-Short $c.text 300))
        } elseif ($c.type -eq 'tool_use') {
          $hint = ''; if ($c.input.subagent_type) { $hint = "$($c.input.subagent_type): $(Get-Short "$($c.input.description)" 120)"; Say "WORKER: $($c.input.subagent_type)" } elseif ($c.input.file_path) { $hint = $c.input.file_path } elseif ($c.input.pattern) { $hint = $c.input.pattern } elseif ($c.input.query) { $hint = $c.input.query } elseif ($c.input.url) { $hint = $c.input.url }
          Say ("  tool: $($c.name) $hint")
        }
      }
    } elseif ($ev.type -eq 'result') {
      $acc.result = $ev.result; $acc.isError = [bool]$ev.is_error
      if ($ev.usage) { $script:RunTokens = [int]$ev.usage.input_tokens + [int]$ev.usage.output_tokens + [int]$ev.usage.cache_creation_input_tokens }
      if ($ev.is_error -and "$($ev.result)" -match '(?i)/login|not logged in|invalid api key') { return 'Claude is not logged in for the AI team yet: run ai-team\scripts\claude-login.ps1 once (or the Log in button in the app)' }
      if ($ev.is_error -and "$($ev.result)" -match '(?i)limit|quota|overloaded') { return 'Claude usage limit' }
    }
    return $null
  }
  $claudeArgs = @('-p', $prompt, '--agent', $Agent, '--settings', (Join-Path $Team 'config\agent-settings.json'),
    '--permission-mode', 'dontAsk', '--output-format', 'stream-json', '--verbose', '--include-partial-messages',
    # Same system prompt on every run, so the prompt cache is reused and repeat runs cost fewer tokens.
    '--exclude-dynamic-system-prompt-sections')
  # What claude-team-setup.ps1 shared: your MCP servers and plugins. Skills, CLAUDE.md and claude.ai connectors
  # load from the team Claude folder by themselves. Only read-only MCP tools are allowed (dontAsk refuses the rest).
  $extras = Get-TeamClaudeExtras
  if ($extras.mcp) { $claudeArgs += @('--mcp-config', $extras.mcp) }
  foreach ($pd in $extras.plugins) { $claudeArgs += @('--plugin-dir', $pd) }
  $sys = (@($memory, (Get-PlaybookIndex $playbooks), $unchanged) | Where-Object { $_ }) -join "`n`n"
  if ($sys) {
    $memFile = Join-Path $logDir "$Agent-memory.md"
    [IO.File]::WriteAllText($memFile, $sys, (New-Object System.Text.UTF8Encoding $false))
    $claudeArgs += @('--append-system-prompt-file', $memFile)
  }
  # Valued flags: an older Claude Code that does not know one is run again without it (and its value).
  $valued = @('--mcp-config', '--plugin-dir', '--append-system-prompt-file')
  for ($try = 0; $try -lt 4; $try++) {
    $r = Invoke-Streamed $cli $claudeArgs $null $on $cfg.idle_seconds ($cfg.max_minutes * 60) $file @{ CLAUDE_CONFIG_DIR = $teamHome } $ClaudeRouteVars
    if ("$($r.stop)" -notmatch '^unknown-option (--\S+)') { break }
    $flag = $Matches[1]; Say "  this Claude Code has no $flag; running again without it"
    $na = @(); for ($i = 0; $i -lt $claudeArgs.Count; $i++) {
      if ($claudeArgs[$i] -eq $flag) { if ($valued -contains $flag) { $i++ }; continue }
      $na += $claudeArgs[$i]
    }
    $claudeArgs = $na
  }
  if ($r.stop) { return @{ ok = $false; why = $r.stop; log = $file } }
  if ($r.code -ne 0 -or $acc.isError -or $null -eq $acc.result) { return @{ ok = $false; why = "exit $($r.code)"; log = $file } }
  Say ('Claude answer: ' + (Get-Short $acc.result 1500))
  return @{ ok = $true; log = $file; text = "$($acc.result)" }
}

function Get-AgentInstructions {
  $raw = Get-Content (Join-Path $Root ".claude\agents\$Agent.md") -Raw -Encoding UTF8
  # Drop the front matter (name, model, ...); keep the instructions.
  return ($raw -replace '(?s)^---.*?\r?\n---\r?\n', '')
}

# Gemini CLI does not read files that git ignores, so the private files (memory, suppression list, recent
# inbox, leads) go into the prompt. config\.env and other secrets are never included.
# Only the files this agent needs (config\agent-context.json), so the prompt stays small. decisions.md and the
# team notes go in their own sections, not twice. nda-deny-list.md and suppression.csv always go with private work.
function Get-PrivateContext {
  $parts = New-Object System.Collections.Generic.List[string]
  $ctx = Get-AgentContextConfig
  $budget = $ctx.budget_chars
  $pick = $null; if ($ctx.agents) { $pick = $ctx.agents.$Agent }
  $memNames = if ($pick -and $null -ne $pick.memory) { @($pick.memory) } else { @('*') }
  $inboxDirs = if ($pick -and $null -ne $pick.inbox) { @($pick.inbox) } else { @('*') }
  $files = @()
  $mem = @(Get-ChildItem (Join-Path $Team 'state\memory') -Filter *.md -File -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -notlike '*.example.md' -and $_.Name -notin 'decisions.md', 'team-notes.md', 'team-notes-archive.md' })
  $files += @($mem | Where-Object { $_.Name -eq 'nda-deny-list.md' })
  $files += @($mem | Where-Object { $n = $_.Name; $_.Name -ne 'nda-deny-list.md' -and @($memNames | Where-Object { $n -like $_ }).Count })
  $files += Get-ChildItem (Join-Path $Team 'state') -Filter suppression.csv -File -ErrorAction SilentlyContinue
  $files += Get-ChildItem (Join-Path $Team 'inbox') -Recurse -File -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -ne '.keep' -and $_.LastWriteTime -gt (Get-Date).AddDays(-$ctx.inbox_days) } |
    Where-Object { $sub = ($_.FullName.Substring((Join-Path $Team 'inbox').Length).TrimStart('\', '/') -split '[\\/]')[0]; $inboxDirs -contains '*' -or $inboxDirs -contains $sub } |
    Sort-Object LastWriteTime -Descending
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

function Save-GeminiDrafts([string]$Response, [string]$Flag = 'engine_gemini') {
  $kinds = @('email','follow_up','invoice_reminder','linkedin_post','linkedin_comment','linkedin_connect','facebook_post','facebook_personal','job_application','chat_reply','blog_post','blog_revision','landing_page','video_script','proposal','citation','listing')
  $saved = 0
  foreach ($m in [regex]::Matches($Response, '(?s)```json\s*(\{.*?\})\s*```')) {
    try { $d = $m.Groups[1].Value | ConvertFrom-Json } catch { Write-Log 'runner' 'gemini: skipped a block that is not valid JSON'; continue }
    if (-not $d.kind -or $kinds -notcontains $d.kind -or -not $d.body) { Write-Log 'runner' 'gemini: skipped a block without a known kind or a body'; continue }
    $d | Add-Member -NotePropertyName agent -NotePropertyValue $Agent -Force
    $flags = @(); if ($d.risk_flags) { $flags = @($d.risk_flags) }
    $d | Add-Member -NotePropertyName risk_flags -NotePropertyValue @(@($flags) + $Flag | Select-Object -Unique) -Force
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
  if ($cfg.gemini_auth -eq 'google_login') { return Invoke-Agy }
  if (-not $env:GEMINI_API_KEY) {
    return @{ ok = $false; why = 'Gemini fallback is off: no GEMINI_API_KEY in ai-team\config\.env' }
  }
  if (-not (Get-Command gemini -ErrorAction SilentlyContinue)) {
    return @{ ok = $false; why = 'gemini is not installed (npm install -g @google/gemini-cli)' }
  }
  if ($privacy -eq 'private' -and $env:GEMINI_SEND_PRIVATE_FILES -ne 'true') {
    return @{ ok = $false; why = 'private task: Gemini runs private work only with a paid key and GEMINI_SEND_PRIVATE_FILES=true' }
  }
  $private = if ($env:GEMINI_SEND_PRIVATE_FILES -eq 'true') { Get-PrivateContext } else {
    $pub = @('(Withheld: Mosharaf has not allowed private files on Gemini. Only the public files below are included. If the task needs private data such as leads or inbox mail, draft nothing for it and say so in your DONE line.)')
    foreach ($n in 'brand-voice.md', 'company-facts.md') {
      $p = Join-Path $Team "state\memory\$n"
      if (Test-Path $p) { $pub += "=== FILE: ai-team\state\memory\$n ===`n$(Get-Content $p -Raw -Encoding UTF8)" }
    }
    $pub -join "`n`n"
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

$(Get-MemoryBlock ($env:GEMINI_SEND_PRIVATE_FILES -eq 'true'))
$(Get-PlaybookBlock)

===== PRIVATE FILES (from this PC) =====
$private
"@
  $cli = Resolve-Cli 'gemini' @('node_modules\@google\gemini-cli\bundle\gemini.js')
  Say 'PHASE: gemini running'
  $file = Join-Path $logDir "$Agent-$(Get-Date -Format HHmm)-gemini.json"
  $acc = @{ text = ''; status = $null; shown = 0; lastErr = '' }
  $on = {
    param($line, $stream)
    if ($stream -eq 'err') {
      if ($line.Trim() -and $line -notmatch '^\s+at ' -and $line -notmatch '(?i)256-color|is deprecated') { $acc.lastErr = $line }
      Say "  $line"
      if ($line -match '(?i)quota|rate.?limit|resource.?exhausted|\b429\b') { return 'Gemini limit reached' }
      return $null
    }
    try { $ev = $line | ConvertFrom-Json } catch { return $null }
    if ($ev.type -eq 'message' -and $ev.role -eq 'assistant' -and $ev.content) {
      $acc.text += $ev.content
      if ($acc.text.Length -ge $acc.shown + 1500) { $acc.shown = $acc.text.Length; Say "  Gemini is writing ($($acc.text.Length) characters so far)" }
    } elseif ($ev.type -eq 'tool_use') { Say "  tool: $($ev.tool_name)" }
    elseif ($ev.type -eq 'error') { Say "  Gemini error: $(Get-Short ("$($ev.message) $($ev.error)") 300)"; if ("$($ev.message) $($ev.error)" -match '(?i)quota|exhausted|429') { return 'Gemini limit reached' } }
    elseif ($ev.type -eq 'result') { $acc.status = $ev.status; if ($ev.stats.total_tokens) { $script:RunTokens = [int]$ev.stats.total_tokens } elseif ($ev.stats.input_tokens) { $script:RunTokens = [int]$ev.stats.input_tokens + [int]$ev.stats.output_tokens }; if ($ev.error.message) { $acc.lastErr = "$($ev.error.message)"; Say "  Gemini error: $(Get-Short $ev.error.message 300)" } }
    return $null
  }
  # Gemini runs with its own home folder (%LOCALAPPDATA%\WebtrickerAI\gemini) holding the locked-down settings:
  # API-key login, no shell, no file writes, no web fetch, no MCP servers. Gemini CLI skips a system settings
  # file whose folder other users can write to, so the settings go there as user settings instead.
  # It runs in an empty folder, so it cannot read the repo or private files; --skip-trust lets the headless
  # run start there (without it Gemini CLI 0.74 quits at once, which showed up as "The pipe has been ended").
  # The long context goes in on stdin (a command line is limited to 32K characters); -p adds the task.
  $gHome = Join-Path $(if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { $HOME }) 'WebtrickerAI\gemini'
  New-Item -ItemType Directory -Force (Join-Path $gHome '.gemini') | Out-Null
  Copy-Item (Join-Path $Team 'config\gemini-settings.json') (Join-Path $gHome '.gemini\settings.json') -Force
  $work = Join-Path ([IO.Path]::GetTempPath()) "webtricker-gemini-$PID"
  New-Item -ItemType Directory -Force $work | Out-Null
  try {
    $r = Invoke-Streamed $cli @('-p', $prompt, '--skip-trust', '--approval-mode', 'default', '--output-format', 'stream-json') $context $on $cfg.idle_seconds ($cfg.max_minutes * 60) $file @{ GEMINI_CLI_HOME = $gHome; GEMINI_CLI_TRUST_WORKSPACE = 'true' } @('GEMINI_CLI_SYSTEM_SETTINGS_PATH', 'GOOGLE_API_KEY') $work
  } finally { Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue }
  $response = $acc.text
  $why = if ($acc.lastErr) { Get-Short $acc.lastErr 200 } else { "see $file" }
  if ($r.stop) { return @{ ok = $false; why = "$($r.stop): $why"; log = $file } }
  if ($r.code -ne 0 -or -not $response -or $acc.status -eq 'error') { return @{ ok = $false; why = "exit $($r.code), $why"; log = $file } }
  Say 'PHASE: saving drafts'
  $n = Save-GeminiDrafts $response
  $report = Join-Path $Team "outbox\reports\$Today-$Agent-gemini.md"
  New-Item -ItemType Directory -Force (Split-Path $report) | Out-Null
  Add-Content -Path $report -Value "# $Agent on Gemini, $(Get-Date -Format HH:mm)`n`nTask: $Task`n`n$response`n" -Encoding UTF8
  Say "Gemini saved $n draft(s). Report: ai-team\outbox\reports\$Today-$Agent-gemini.md"
  return @{ ok = $true; log = $file; text = $response }
}

# Gemini through Antigravity CLI (agy) with your Google AI Pro login. Google: consumer prompts are used for
# training only while Antigravity's "Enable Telemetry" is on, so private files go only with
# AGY_SEND_PRIVATE_FILES=true (set it after turning telemetry off). agy runs in an empty folder of its own,
# read-only (--mode plan), with the instructions in a file there; it returns drafts as json blocks.
function Invoke-Agy {
  $cli = Get-Command agy -ErrorAction SilentlyContinue | Select-Object -First 1
  if (-not $cli) { return @{ ok = $false; why = 'Antigravity CLI (agy) is not installed: install it from antigravity.google/download' } }
  if ($privacy -eq 'private' -and $env:AGY_SEND_PRIVATE_FILES -ne 'true') {
    return @{ ok = $false; why = 'private task: Gemini Pro login gets private work only with AGY_SEND_PRIVATE_FILES=true, after you turn off Enable Telemetry in Antigravity' }
  }
  $exe = Resolve-Cli 'agy' @()
  # Signed in? (agy login --status exits 0 when signed in)
  $chk = Invoke-Streamed $exe @('login', '--status') $null { param($l, $s) return $null } 30 60 (Join-Path $logDir 'agy-status.txt') @{} @('GEMINI_API_KEY', 'GOOGLE_API_KEY')
  if ($chk.code -ne 0) { return @{ ok = $false; why = 'Antigravity is not signed in: press "Log in Gemini Pro (Antigravity)" on the Today screen once' } }
  $private = if ($privacy -eq 'private') { Get-PrivateContext } else { '(Public task: no private files.)' }
  $work = Join-Path $env:TEMP "webtricker-agy-$PID"
  New-Item -ItemType Directory -Force $work | Out-Null
  $ctx = @"
You are the Webtricker AI team agent "$Agent". Today is $Today (Asia/Dhaka).
TASK: $Task

Do not run commands or change files. Answer in text. Put EACH draft as its own fenced block that starts with
``````json and holds one object in the draft format from the rules; the runner saves it. Report text goes outside
the json blocks. You only draft; Mosharaf approves and sends himself. End with the DONE line from the rules.

===== AGENT INSTRUCTIONS =====
$(Get-AgentInstructions)

===== TEAM RULES =====
$(Get-Content (Join-Path $Team 'RULES.md') -Raw -Encoding UTF8)

===== MOSHARAF'S DECISIONS =====
$(Get-Content (Join-Path $Team 'state\memory\decisions.md') -Raw -Encoding UTF8 -ErrorAction SilentlyContinue)

$(Get-MemoryBlock ($env:AGY_SEND_PRIVATE_FILES -eq 'true'))
$(Get-PlaybookBlock)

===== FILES =====
$private
"@
  [IO.File]::WriteAllText((Join-Path $work 'context.md'), $ctx, (New-Object System.Text.UTF8Encoding $false))
  Say 'PHASE: gemini running'
  Say 'AUTH: Gemini is using your Google AI Pro login (Antigravity CLI)'
  $file = Join-Path $logDir "$Agent-$(Get-Date -Format HHmm)-agy.txt"
  $acc = @{ text = New-Object System.Text.StringBuilder }
  $on = {
    param($line, $stream)
    if ($stream -eq 'err') {
      Say "  $line"
      if ($line -match '(?i)quota|rate.?limit|resource.?exhausted|\b429\b') { return 'Gemini Pro limit reached' }
      if ($line -match '(?i)not (signed|logged) in|login required|unauthenticated') { return 'Antigravity is not signed in: press "Log in Gemini Pro (Antigravity)" on the Today screen' }
      return $null
    }
    [void]$acc.text.AppendLine($line)
    return $null
  }
  $agyArgs = @('-p', 'Read context.md in this folder and do the TASK in it, following every rule there. Reply with your answer only.',
    '--output-format', 'text', '--mode', 'plan')
  # agy prints its answer when the turn ends, so only the total time limit applies here.
  try {
    $r = Invoke-Streamed $exe $agyArgs $null $on ($cfg.max_minutes * 60) ($cfg.max_minutes * 60) $file @{} @('GEMINI_API_KEY', 'GOOGLE_API_KEY') $work
  } finally { Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue }
  $response = $acc.text.ToString().Trim()
  if ($r.stop) { return @{ ok = $false; why = $r.stop; log = $file } }
  if ($r.code -ne 0 -or -not $response) { return @{ ok = $false; why = "Antigravity exit $($r.code), see $file"; log = $file } }
  Say 'PHASE: saving drafts'
  $n = Save-GeminiDrafts $response 'engine_gemini_pro'
  $report = Join-Path $Team "outbox\reports\$Today-$Agent-gemini-pro.md"
  New-Item -ItemType Directory -Force (Split-Path $report) | Out-Null
  Add-Content -Path $report -Value "# $Agent on Gemini Pro (Antigravity), $(Get-Date -Format HH:mm)`n`nTask: $Task`n`n$response`n" -Encoding UTF8
  Say "Gemini Pro saved $n draft(s). Report: ai-team\outbox\reports\$Today-$Agent-gemini-pro.md"
  return @{ ok = $true; log = $file; text = $response }
}

# OmniRoute: your free-LLM router (outside free APIs, data leaves the PC). Public work only, public files only,
# no tools: one request with the instructions in it. Settings: OMNIROUTE_BASE_URL, OMNIROUTE_TOKEN,
# OMNIROUTE_MODEL (default auto), OMNIROUTE_API (anthropic or openai) in config\.env.
function Invoke-OmniRoute {
  if ($privacy -ne 'public') { return @{ ok = $false; why = 'private task: OmniRoute (free LLMs) gets public work only' } }
  if (-not $env:OMNIROUTE_BASE_URL) { return @{ ok = $false; why = 'OmniRoute is off: no OMNIROUTE_BASE_URL in ai-team\config\.env' } }
  Say 'PHASE: omniroute running'
  $public = @()
  foreach ($n in 'brand-voice.md', 'company-facts.md') {
    $p = Join-Path $Team "state\memory\$n"
    if (Test-Path $p) { $public += "=== FILE: ai-team\state\memory\$n ===`n$(Get-Content $p -Raw -Encoding UTF8)" }
  }
  $system = @"
You are the Webtricker AI team agent "$Agent", running through a router with no tools: you cannot read files,
run commands or browse. Follow the instructions and rules below. Put EACH draft in your answer as its own
fenced block that starts with ``````json and holds one object in the draft format from the rules; the runner
saves it. Report text goes outside the json blocks. You only draft; Mosharaf approves and sends himself.
Never name the NDA agency client or its projects; if unsure about a client name, leave it out.

===== AGENT INSTRUCTIONS =====
$(Get-AgentInstructions)

===== TEAM RULES =====
$(Get-Content (Join-Path $Team 'RULES.md') -Raw -Encoding UTF8)

===== PUBLIC FILES =====
$($public -join "`n`n")

$(Get-MemoryBlock $false)
$(Get-PlaybookBlock)
"@
  $base = $env:OMNIROUTE_BASE_URL.TrimEnd('/')
  $model = if ($env:OMNIROUTE_MODEL) { $env:OMNIROUTE_MODEL } else { 'auto' }
  $h = @{}
  if ($env:OMNIROUTE_TOKEN) { $h['Authorization'] = "Bearer $($env:OMNIROUTE_TOKEN)"; $h['x-api-key'] = $env:OMNIROUTE_TOKEN }
  $file = Join-Path $logDir "$Agent-$(Get-Date -Format HHmm)-omniroute.json"
  try {
    if ($env:OMNIROUTE_API -eq 'openai') {
      $body = @{ model = $model; max_tokens = 4096; messages = @(@{ role = 'system'; content = $system }, @{ role = 'user'; content = $prompt }) }
      $r = Invoke-RestMethod -Method Post -Uri "$base/v1/chat/completions" -Headers $h -ContentType 'application/json; charset=utf-8' `
        -Body ([Text.Encoding]::UTF8.GetBytes(($body | ConvertTo-Json -Depth 6))) -TimeoutSec ($cfg.max_minutes * 60)
      $text = "$($r.choices[0].message.content)"; $used = "$($r.model)"
    } else {
      $h['anthropic-version'] = '2023-06-01'
      $body = @{ model = $model; max_tokens = 4096; system = $system; messages = @(@{ role = 'user'; content = $prompt }) }
      $r = Invoke-RestMethod -Method Post -Uri "$base/v1/messages" -Headers $h -ContentType 'application/json; charset=utf-8' `
        -Body ([Text.Encoding]::UTF8.GetBytes(($body | ConvertTo-Json -Depth 6))) -TimeoutSec ($cfg.max_minutes * 60)
      $text = (@($r.content) | Where-Object { $_.type -eq 'text' } | ForEach-Object { $_.text }) -join "`n"; $used = "$($r.model)"
    }
  } catch { return @{ ok = $false; why = "OmniRoute request failed: $(Get-Short "$_" 200)" } }
  $script:RunTokens = if ($r.usage.total_tokens) { [int]$r.usage.total_tokens } elseif ($r.usage.input_tokens) { [int]$r.usage.input_tokens + [int]$r.usage.output_tokens } else { [int](("$system$prompt$text").Length / 4) }
  ($r | ConvertTo-Json -Depth 8) | Out-File -FilePath $file -Encoding utf8
  if (-not $text) { return @{ ok = $false; why = 'OmniRoute returned no text'; log = $file } }
  if ($used) { Say "  OmniRoute model: $used" }
  Say 'PHASE: saving drafts'
  $n = Save-GeminiDrafts $text 'engine_omniroute'
  $report = Join-Path $Team "outbox\reports\$Today-$Agent-omniroute.md"
  New-Item -ItemType Directory -Force (Split-Path $report) | Out-Null
  Add-Content -Path $report -Value "# $Agent on OmniRoute ($used), $(Get-Date -Format HH:mm)`n`nTask: $Task`n`n$text`n" -Encoding UTF8
  Say "OmniRoute saved $n draft(s). Report: ai-team\outbox\reports\$Today-$Agent-omniroute.md"
  return @{ ok = $true; log = $file; text = $text }
}

# Agents must never overwrite a draft. Keep a copy of every existing draft; after the run, a changed draft
# is put back and the new text is saved next to it under a new name.
function Get-DraftSnapshot {
  $snap = @{}
  foreach ($f in Get-ChildItem (Join-Path $Team 'outbox\drafts') -Recurse -Filter *.json -File -ErrorAction SilentlyContinue) {
    if ($f.Length -lt 2MB) { $snap[$f.FullName] = [IO.File]::ReadAllBytes($f.FullName) }
  }
  return $snap
}
function Restore-OverwrittenDrafts($Snap) {
  foreach ($path in @($Snap.Keys)) {
    if (-not (Test-Path $path)) { continue }   # moved (e.g. to rejected\) or deleted: leave it
    $now = [IO.File]::ReadAllBytes($path)
    if ([Convert]::ToBase64String($now) -eq [Convert]::ToBase64String($Snap[$path])) { continue }
    $dir = Split-Path $path; $base = [IO.Path]::GetFileNameWithoutExtension($path); $i = 2
    $new = Join-Path $dir "$base-$i.json"
    while (Test-Path $new) { $i++; $new = Join-Path $dir "$base-$i.json" }
    [IO.File]::WriteAllBytes($new, $now)
    [IO.File]::WriteAllBytes($path, $Snap[$path])
    $script:secondVersions[$new] = Split-Path $path -Leaf
    Say "Kept your earlier draft $(Split-Path $path -Leaf); the new version is saved as $(Split-Path $new -Leaf)"
    Write-Log 'runner' "Overwrite blocked: $path -> $new"
  }
}
$snapshot = Get-DraftSnapshot
$script:secondVersions = @{}
$script:approvedProblems = $null
# outreach.md is the record of mail you actually sent (zoho-sync-outreach.ps1 writes it from Zoho Sent).
# An agent must not change it: a row it writes ahead of the send (with the planned date) shifts every date after it.
$outreachFile = Join-Path $Team 'state\memory\outreach.md'
$outreachBefore = if (Test-Path $outreachFile) { [IO.File]::ReadAllBytes($outreachFile) } else { $null }
# Today's WhatsApp list (whatsapp-candidates.ps1): a whatsapp draft must be for a number on it, once, within "left".
function Get-WhatsAppList {
  $h = @{ nums = @{}; left = 0; used = @{}; count = 0 }
  $f = Join-Path $Team 'state\whatsapp-candidates.json'
  if (-not (Test-Path $f)) { return $h }
  try { $w = Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return $h }
  if ("$($w.date)" -ne $Today) { return $h }
  $h.left = [int]$w.left
  foreach ($i in @($w.items)) { $h.nums[("$($i.whatsapp)" -replace '\D', '')] = $true }
  return $h
}
# Email drafts that already exist for an address (not rejected, last 7 days): a second one is flagged duplicate_recipient.
function Get-OpenEmailDrafts {
  $status = @{}
  $csv = Join-Path $Team 'outbox\approvals.csv'
  if (Test-Path $csv) { foreach ($r in (Import-Csv $csv -Encoding UTF8)) { if ($r.File) { $status["$($r.Date)|$($r.File)"] = "$($r.Status)" } } }
  $open = @{}
  for ($i = 0; $i -lt 7; $i++) {
    $day = (Get-Date).AddDays(-$i).ToString('yyyy-MM-dd')
    $dir = Join-Path $Team "outbox\drafts\$day"
    foreach ($f in Get-ChildItem $dir -Filter *.json -File -ErrorAction SilentlyContinue) {
      if ($snapshot -and -not $snapshot.ContainsKey($f.FullName)) { continue }   # only drafts from before this run
      if ("$($status["$day|$($f.Name)"])" -eq 'Rejected') { continue }
      try { $x = Get-Content $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { continue }
      if (@('email', 'follow_up', 'invoice_reminder') -notcontains "$($x.kind)" -or -not $x.to) { continue }
      $open["$($x.to)".Trim().ToLower()] = "$day\$($f.Name)"
    }
  }
  return $open
}

$result = $null; $used = $null; $tried = @()
foreach ($e in $order) {
  $eid = $e -replace '^chain:', ''
  Say "ENGINE: $eid ($Agent)"
  # One Claude run at a time on this PC (your Claude Pro/Max limit is shared); others wait or use the next engine.
  $script:RunTokens = 0
  $isClaude = ($e -eq 'claude') -or ($e -like 'chain:*' -and "$($chainById[$eid].type)" -eq 'claude-login')
  $claudeLock = $null
  if ($isClaude) { $claudeLock = Enter-Lock 'engine-claude' 20 }
  if ($isClaude -and -not $claudeLock) {
    $r = [pscustomobject]@{ ok = $false; why = 'another Claude run kept Claude busy for 20 minutes'; text = ''; log = '' }
  } else {
    try { $r = if ($e -like 'chain:*') { Invoke-ChainEngine $eid } else { switch ($e) { 'claude' { Invoke-Claude } 'gemini' { Invoke-Gemini } default { Invoke-OmniRoute } } } }
    finally { Exit-Lock $claudeLock }
  }
  if ($e -like 'chain:*') {
    # Health and usage per engine: 3 failures in a row = rest for 1 hour; runs counted per day.
    try {
      $usage[$eid] = [int]$usage[$eid] + 1
      # Tokens: what the engine reported, or about 4 characters a token of what was sent and returned.
      $tok = if ($script:RunTokens -gt 0) { $script:RunTokens } else { [int](("$prompt$($r.text)").Length / 4) }
      $usage["$eid@tokens"] = [long]$usage["$eid@tokens"] + $tok
      Save-JsonHash $usageFile $usage
      if ($r.ok) { $health.Remove($eid) } else {
        $f = 1; if ($health[$eid]) { $f = [int]$health[$eid].fails + 1 }
        $entry = @{ fails = $f; until = '' }
        if ($f -ge 3) { $entry.until = (Get-Date).AddHours(1).ToString('s'); Send-Alert "Webtricker AI: engine $eid failed 3 times in a row; resting it for 1 hour. Last: $($r.why)" 'blocker' }
        $health[$eid] = $entry
      }
      Save-JsonHash $healthFile $health
    } catch { Write-Log 'runner' "engine health not saved: $_" }
  }
  $e = $eid
  if ($r.ok) { $result = $r; $used = $e; break }
  $tried += "$e ($($r.why))"
  Say "$e failed: $($r.why)"
  $pos = [Array]::IndexOf($order, $(if ($chainById.ContainsKey($e)) { "chain:$e" } else { $e }))
  if ($pos -ge 0 -and $pos -lt $order.Count - 1) { Say "PHASE: falling back to $($order[$pos + 1] -replace '^chain:', '')" }
  Write-Log 'runner' "$Agent on $e failed: $($r.why)"
}

Restore-OverwrittenDrafts $snapshot
Move-StrayDrafts
if ($null -ne $outreachBefore -and (Test-Path $outreachFile)) {
  $outreachNow = [IO.File]::ReadAllBytes($outreachFile)
  if ([Convert]::ToBase64String($outreachNow) -ne [Convert]::ToBase64String($outreachBefore)) {
    $keep = Join-Path $Team "state\memory\outreach.agent-edit-$((Get-Date).ToString('yyyyMMdd-HHmmss')).md"
    [IO.File]::WriteAllBytes($keep, $outreachNow)
    [IO.File]::WriteAllBytes($outreachFile, $outreachBefore)
    Say "Put back state\memory\outreach.md: agents do not edit the sent-mail log (their version: $(Split-Path $keep -Leaf))"
    Write-Log 'runner' "$Agent changed outreach.md; restored, its version kept as $keep"
    Write-Audit 'outreach_edit_blocked' $Agent '' $Target (Split-Path $keep -Leaf) ''
  }
}
$openEmail = $null; $waList = $null

# A comment-thread reply (1 Jan): the app's task carries THREAD: <id> and ACCOUNT: personal|company; the new reply
# draft gets them, so its card shows the thread and the account it speaks for.
$ThreadId = ''; $ThreadAcct = ''
if ($TaskAsGiven -match '(?m)^THREAD:\s*(t[0-9a-f-]{7,39})\s*$') { $ThreadId = $Matches[1] }
if ($TaskAsGiven -match '(?m)^ACCOUNT:\s*(personal|company)\s*$') { $ThreadAcct = $Matches[1] }
$newDrafts = @(Get-ChildItem (Join-Path $Team 'outbox\drafts') -Recurse -Filter *.json -File -ErrorAction SilentlyContinue |
  Where-Object { -not $snapshot.ContainsKey($_.FullName) -and $_.Directory.Name -notin @('skipped', 'cleared') } | ForEach-Object { $_.FullName })
if ($newDrafts.Count) {
  # Injection guard: a draft that carries a link, email address or phone number that is not in the task, the
  # target rules or the company facts, or text that reads like instructions to an AI, gets the flag injected?.
  # Flagged drafts are left out of "Approve all without risk flags".
  $known = "$Task"
  foreach ($kf in 'state\memory\company-facts.md', 'state\memory\offers.md', 'state\memory\problems.md') { $kp = Join-Path $Team $kf; if (Test-Path $kp) { $known += "`n" + (Get-Content $kp -Raw -Encoding UTF8) } }
  $knownLow = $known.ToLower()
  $knownDigits = ($known -replace '\D', '')
  foreach ($p in $newDrafts) {
    try {
      $d = Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json
      # Draft gate (lib.ps1 Test-DraftGate, night test J7, J8, J10, J12): fills price and name placeholders, checks
      # the recipient address, and does not keep an affiliate draft without its fields, an email to a Bad address or
      # a paid guest-post pitch: those move to the day's skipped folder and never reach Review.
      $gate = Test-DraftGate $d $p
      if ($gate.skip) {
        $skipDir = Join-Path (Split-Path $p) 'skipped'
        New-Item -ItemType Directory -Force $skipDir | Out-Null
        Move-Item -LiteralPath $p -Destination (Join-Path $skipDir (Split-Path $p -Leaf)) -Force
        Add-Content -Path (Join-Path $skipDir 'why.txt') -Value "$(Get-Date -Format 'HH:mm') $(Split-Path $p -Leaf): $($gate.skip)" -Encoding UTF8
        Say "SKIPPED: $(Split-Path $p -Leaf): $($gate.skip). Not kept, so it is not in Review."
        Write-Audit 'draft_skipped' $Agent $used $Target (Split-Path $p -Leaf) (Get-Short1 $gate.skip 120)
        continue
      }
      if ($ThreadId -and @('linkedin_comment', 'chat_reply', 'facebook_comment') -contains "$($d.kind)" -and "$($d.thread_id)" -ne $ThreadId) {
        $d = Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json
        Set-DraftField $d 'thread_id' $ThreadId
        if ($ThreadAcct) { Set-DraftField $d 'li_account' $ThreadAcct }
        [IO.File]::WriteAllText($p, ($d | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding $false))
        Say "THREAD: $(Split-Path $p -Leaf) is the next reply in comment thread $ThreadId ($ThreadAcct)"
      }
      if ($gate.changed) {
        $d = Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json
        if ("$($d.filled_note)") { Say "FILLED: $(Split-Path $p -Leaf): $($d.filled_note)." }
        if (@($d.risk_flags) -contains 'placeholder_check') { Say "FLAG: $(Split-Path $p -Leaf) marked placeholder_check: Approve stays off until the [brackets] are filled." }
      }
      $txt = "$($d.subject)`n$($d.body)`n$($d.why)"
      $why = @()
      # Values the app filled in from your own sources (J29) are not new to you: leave them out of this check.
      foreach ($af in @($d.auto_filled)) { $v = "$($af.value)"; if ($v.Length -ge 4) { $txt = $txt.Replace($v, ' ') } }
      # Blog posts cite outside sources and citations name directories, so only emails, messages and proposals are
      # checked for new links. A citation's phone and address are still checked against company-facts.md.
      $linkText = if (@('blog_post', 'blog_revision', 'landing_page', 'citation') -contains "$($d.kind)") { '' } else { $txt }
      foreach ($m in [regex]::Matches($linkText, '(?i)\b(?:https?://|www\.)([a-z0-9.-]+\.[a-z]{2,})')) {
        $hostName = $m.Groups[1].Value.ToLower() -replace '^www\.', ''
        if (-not $knownLow.Contains($hostName)) { $why += "link to $hostName" }
      }
      foreach ($m in [regex]::Matches($txt, '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}')) {
        $a = $m.Value.ToLower()
        if (-not $knownLow.Contains($a) -and $a -ne "$($d.to)".ToLower()) { $why += "address $a" }
      }
      foreach ($m in [regex]::Matches($txt, '\+?\d[\d\s().-]{8,}\d')) {
        $digits = $m.Value -replace '\D', ''
        if ($digits.Length -ge 9 -and -not $knownDigits.Contains($digits)) { $why += 'phone number' }
      }
      if ($txt -match '(?i)ignore (all |any )?(previous|prior|above) instructions|system prompt|you are (an? )?(ai|assistant|language model)|disregard (the|your) (rules|instructions)|as an ai\b') { $why += 'instruction-like text' }
      # Two emails to one address: a re-run of the same plan, or a rewrite of an existing draft, must not
      # leave two approvable versions (on 22 Dec two follow-ups each reached BlueSwitch and Techmac).
      $dupNote = ''
      if (@('email', 'follow_up', 'invoice_reminder') -contains "$($d.kind)" -and $d.to) {
        if ($null -eq $openEmail) { $openEmail = Get-OpenEmailDrafts }
        $toLow = "$($d.to)".Trim().ToLower()
        if ($script:secondVersions.ContainsKey($p)) { $dupNote = "new version of $($script:secondVersions[$p]); approve only one" }
        elseif ($openEmail.ContainsKey($toLow)) { $dupNote = "another email to $toLow is already waiting or approved ($($openEmail[$toLow]))" }
        # One pitch per person: a new first email (not a follow-up, not a reply) to someone who already has one
        # waiting, approved or sent (in the last 30 days, without a reply since) is not kept. It moves to the day's
        # skipped folder, so it never reaches Review. On 27 Dec two pitches to one address were waiting at once.
        $prevMail = $null
        if (-not $script:secondVersions.ContainsKey($p) -and "$($d.kind)" -eq 'email' -and "$($d.subject)" -notmatch '^\s*(re|aw|sv)\s*:') {
          if ($null -eq $script:recentMail) { $script:recentMail = Get-RecentMail }
          $prevMail = Get-RepeatMail $d (Split-Path $p -Leaf) $script:recentMail
          if (-not $prevMail -and $openEmail.ContainsKey($toLow)) { $prevMail = @{ date = 'waiting'; file = $openEmail[$toLow] } }
        }
        if ($prevMail) {
          $skipDir = Join-Path (Split-Path $p) 'skipped'
          New-Item -ItemType Directory -Force $skipDir | Out-Null
          Move-Item -LiteralPath $p -Destination (Join-Path $skipDir (Split-Path $p -Leaf)) -Force
          Say "SKIPPED: $(Split-Path $p -Leaf): $toLow already has an email ($($prevMail.date) $($prevMail.file)); a second pitch is not kept."
          Write-Audit 'draft_skipped' $Agent $used $Target (Split-Path $p -Leaf) "second email to $toLow"
          continue
        }
        $openEmail[$toLow] = Split-Path $p -Leaf
      }
      if ($dupNote) {
        $flags = @(); if ($d.risk_flags) { $flags = @($d.risk_flags) }
        $d | Add-Member -NotePropertyName risk_flags -NotePropertyValue @(@($flags) + 'duplicate_recipient' | Select-Object -Unique) -Force
        $d | Add-Member -NotePropertyName duplicate_note -NotePropertyValue $dupNote -Force
        [IO.File]::WriteAllText($p, ($d | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding $false))
        Say "FLAG: $(Split-Path $p -Leaf) marked duplicate_recipient ($dupNote)."
        Write-Audit 'draft_flagged' $Agent $used $Target (Split-Path $p -Leaf) 'duplicate_recipient'
      }
      # Problem library: a draft that names a problem must name an approved one (state\memory\problems.md).
      if ("$($d.problem_id)") {
        if ($null -eq $script:approvedProblems) {
          $script:approvedProblems = @{}
          $pf = Join-Path $Team 'state\memory\problem-library.json'
          if (Test-Path $pf) { try { foreach ($pr in @((Get-Content $pf -Raw -Encoding UTF8 | ConvertFrom-Json).problems)) { if ("$($pr.status)" -eq 'approved') { $script:approvedProblems["$($pr.id)"] = 1 } } } catch {} }
        }
        if (-not $script:approvedProblems.ContainsKey("$($d.problem_id)")) {
          $flags = @(); if ($d.risk_flags) { $flags = @($d.risk_flags) }
          $d | Add-Member -NotePropertyName risk_flags -NotePropertyValue @(@($flags) + 'problem_check' | Select-Object -Unique) -Force
          $d | Add-Member -NotePropertyName problem_note -NotePropertyValue "names problem '$($d.problem_id)', which is not approved in Work > Problems we solve" -Force
          [IO.File]::WriteAllText($p, ($d | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding $false))
          Say "FLAG: $(Split-Path $p -Leaf) marked problem_check (problem $($d.problem_id) is not approved)."
          Write-Audit 'draft_flagged' $Agent $used $Target (Split-Path $p -Leaf) 'problem_check'
        }
      }
      # Affiliate sites: a website draft on a site whose rules.md has the Amazon Associates part is checked against
      # Amazon's rules (lib.ps1 Get-AmazonIssues). A problem marks it amazon_check, which keeps it out of
      # "Approve all" and off the site until the agent or Mosharaf fixes it.
      if (@('blog_post', 'blog_revision', 'landing_page') -contains "$($d.kind)" -and "$($d.target)" -match '^[a-z0-9][a-z0-9-]{0,40}$') {
        $arf = Join-Path $Team "state\targets\$($d.target)\rules.md"
        if (Test-Path $arf) {
          $amz = @(Get-AmazonIssues $d (Get-Content $arf -Raw -Encoding UTF8))
          if ($amz.Count) {
            $flags = @(); if ($d.risk_flags) { $flags = @($d.risk_flags) }
            $d | Add-Member -NotePropertyName risk_flags -NotePropertyValue @(@($flags) + 'amazon_check' | Select-Object -Unique) -Force
            $d | Add-Member -NotePropertyName amazon_note -NotePropertyValue ("breaks Amazon Associates rules: " + ($amz -join ', ')) -Force
            [IO.File]::WriteAllText($p, ($d | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding $false))
            Say "FLAG: $(Split-Path $p -Leaf) marked amazon_check ($(($amz | Select-Object -First 3) -join ', '))."
            Write-Audit 'draft_flagged' $Agent $used $Target (Split-Path $p -Leaf) 'amazon_check'
          }
        }
      }
      # WhatsApp: never a first touch, only the people on today's list, max its "left" count.
      if ("$($d.kind)" -eq 'whatsapp') {
        if ($null -eq $waList) { $waList = Get-WhatsAppList }
        $num = "$($d.to)" -replace '\D', ''
        $waNote = ''
        if (-not $num -or -not $waList.nums.ContainsKey($num)) { $waNote = "not on today's WhatsApp list (state\whatsapp-candidates.json)" }
        elseif ($waList.used.ContainsKey($num)) { $waNote = 'a second WhatsApp draft to this number; approve only one' }
        else { $waList.count++; if ($waList.count -gt $waList.left) { $waNote = "over today's WhatsApp limit ($($waList.left) left)" } }
        if ($num) { $waList.used[$num] = $true }
        if ($waNote) {
          $flags = @(); if ($d.risk_flags) { $flags = @($d.risk_flags) }
          $d | Add-Member -NotePropertyName risk_flags -NotePropertyValue @(@($flags) + 'whatsapp_check' | Select-Object -Unique) -Force
          $d | Add-Member -NotePropertyName whatsapp_note -NotePropertyValue $waNote -Force
          [IO.File]::WriteAllText($p, ($d | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding $false))
          Say "FLAG: $(Split-Path $p -Leaf) marked whatsapp_check ($waNote)."
          Write-Audit 'draft_flagged' $Agent $used $Target (Split-Path $p -Leaf) 'whatsapp_check'
        }
      }
      # Tailored CV (job_application cv_markdown): every number, address, phone and link must be in your CVs' facts
      # (state\memory\cv-facts.md) or the company facts, and no NDA-list name may appear. Otherwise cv_check, which
      # keeps it from being sent. Then the CV is printed to a PDF in JOB_CV_DIR\generated for you to review.
      if ("$($d.kind)" -eq 'job_application' -and "$($d.cv_markdown)".Trim()) {
        $cvText = "$($d.cv_markdown)"
        $cvWhy = @()
        $factsPath = Join-Path $Team 'state\memory\cv-facts.md'
        $facts = if (Test-Path $factsPath) { Get-Content $factsPath -Raw -Encoding UTF8 } else { '' }
        if (-not $facts.Trim()) { $cvWhy += 'no cv-facts.md to check it against' }
        $factsAll = "$facts`n$known"
        $factsLow = $factsAll.ToLower()
        $factNums = @{}; foreach ($m in [regex]::Matches($factsAll, '\d+(?:[.,]\d+)*')) { $factNums[($m.Value -replace ',', '')] = $true }
        foreach ($m in [regex]::Matches($cvText, '\d+(?:[.,]\d+)*')) { $n = $m.Value -replace ',', ''; if (-not $factNums.ContainsKey($n)) { $cvWhy += "number $($m.Value)" } }
        foreach ($m in [regex]::Matches($cvText, '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}')) { if (-not $factsLow.Contains($m.Value.ToLower())) { $cvWhy += "address $($m.Value)" } }
        foreach ($m in [regex]::Matches($cvText, '(?i)\b(?:https?://|www\.)([a-z0-9.-]+\.[a-z]{2,})')) { $hn = $m.Groups[1].Value.ToLower() -replace '^www\.', ''; if (-not $factsLow.Contains($hn)) { $cvWhy += "link to $hn" } }
        $ndaPath = Join-Path $Team 'state\memory\nda-deny-list.md'
        if (Test-Path $ndaPath) {
          foreach ($line in Get-Content $ndaPath -Encoding UTF8) {
            $nm = ($line -replace '^\s*[-*]\s*', '').Trim()
            if ($nm.Length -ge 3 -and $nm -notmatch '^#' -and ("$cvText`n$($d.body)").ToLower().Contains($nm.ToLower())) { $cvWhy += 'a name from the NDA list' }
          }
        }
        if ($cvWhy.Count) {
          $flags = @(); if ($d.risk_flags) { $flags = @($d.risk_flags) }
          $d | Add-Member -NotePropertyName risk_flags -NotePropertyValue @(@($flags) + 'cv_check' | Select-Object -Unique) -Force
          $d | Add-Member -NotePropertyName cv_note -NotePropertyValue ("tailored CV has what your CVs don't show: " + (($cvWhy | Select-Object -Unique -First 6) -join ', ')) -Force
          [IO.File]::WriteAllText($p, ($d | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding $false))
          Say "FLAG: $(Split-Path $p -Leaf) marked cv_check ($(($cvWhy | Select-Object -Unique -First 3) -join ', '))."
          Write-Audit 'draft_flagged' $Agent $used $Target (Split-Path $p -Leaf) 'cv_check'
        }
        try { & (Join-Path $PSScriptRoot 'cv-build.ps1') -Date (Split-Path (Split-Path $p -Parent) -Leaf) -File (Split-Path $p -Leaf) | ForEach-Object { Say "$_" } }
        catch { Say "CV PDF not made for $(Split-Path $p -Leaf): $($_.Exception.Message)" }
        $d = Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json
      }
      # Jobs: no bids or applications for jobs limited to India or Pakistan (business rule).
      if (@('job_application', 'proposal') -contains "$($d.kind)") {
        $jt = "$($d.to) $($d.to_name) $($d.subject) $($d.why) $($d.target_url)"
        if ($jt -match '(?i)\b(india|indian|pakistan|pakistani|bengaluru|bangalore|mumbai|delhi|hyderabad|pune|chennai|karachi|lahore|islamabad|IST\b)') {
          $flags = @(); if ($d.risk_flags) { $flags = @($d.risk_flags) }
          $d | Add-Member -NotePropertyName risk_flags -NotePropertyValue @(@($flags) + 'region_check' | Select-Object -Unique) -Force
          $d | Add-Member -NotePropertyName check_note -NotePropertyValue "mentions $($Matches[1]): no bids on India or Pakistan jobs; check where the job is" -Force
          [IO.File]::WriteAllText($p, ($d | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding $false))
          Say "FLAG: $(Split-Path $p -Leaf) marked region_check (mentions $($Matches[1]))."
          Write-Audit 'draft_flagged' $Agent $used $Target (Split-Path $p -Leaf) 'region_check'
        }
      }
      if ($why.Count) {
        $flags = @(); if ($d.risk_flags) { $flags = @($d.risk_flags) }
        $d | Add-Member -NotePropertyName risk_flags -NotePropertyValue @(@($flags) + 'injected?' | Select-Object -Unique) -Force
        $d | Add-Member -NotePropertyName risk_notes -NotePropertyValue ("not in the task or company facts: " + (($why | Select-Object -Unique -First 5) -join ', ')) -Force
        [IO.File]::WriteAllText($p, ($d | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding $false))
        Say "FLAG: $(Split-Path $p -Leaf) marked injected? ($(($why | Select-Object -Unique -First 3) -join ', ')). Check it before you approve."
        Write-Audit 'draft_flagged' $Agent $used $Target (Split-Path $p -Leaf) 'injected?'
      }
      Write-Audit 'draft_made' $Agent $used $Target (Split-Path $p -Leaf) "$($d.kind)"
    } catch { Write-Log 'runner' "draft check skipped for $(Split-Path $p -Leaf): $_" }
  }
}
Exit-Lock $targetLock

if ($result) {
  # Shared memory for later runs (every engine): what was done and which drafts were made.
  try { Add-TeamNotes $Agent $used "$($result.text)" $newDrafts } catch { Write-Log 'runner' "team-notes.md not updated: $_" }
  try { Save-ContextSeen $Agent } catch { Write-Log 'runner' "context-seen not saved: $_" }
}

if (-not $result) {
  $msg = "$Agent failed on every engine: $($tried -join '; ')"
  Say $msg
  Say 'PHASE: failed'
  Write-Log 'runner' $msg
  Save-JobState $JobId @{ status = 'failed'; drafts = $newDrafts.Count; why = (Get-Short1 $msg 300); ended = (Get-Date).ToString('s') }
  if ($BoardId) { Set-BoardLine $Target $BoardId 'failed' 'failed on every engine' }
  Write-Audit 'run_failed' $Agent '' $Target '' (Get-Short1 ($tried -join '; ') 180)
  if ($TodoId) { Set-TodoItem $TodoId @{ status = 'blocked'; note = (Get-Short1 "Failed on every engine. See Logs." 160) } }
  if ($TodoId) { Set-GapFromTodo $TodoId 'blocked' }
  $nx = if ($tried -match 'limit|quota|429') { 'every engine is at its limit: add a fallback engine or raise the budget in Settings > Engines, or wait for the limit to reset' }
    elseif ($tried -match 'not logged in|login') { 'log in again (Today > Log in Claude), then press Run again on this to-do' }
    else { 'open Logs for this run, then press Run again on the to-do (Today)' }
  Send-Alert "Webtricker AI: $msg. Logs: ai-team\logs\$Today" 'failed' $nx
  if (Use-Outcomora) { try { Invoke-Outcomora 'Post' '/api/agent/runs' @{ agent = $Agent; ok = $false; summary = "Failed: $Task" } | Out-Null } catch {} }
  exit 1
}
if ($tried.Count -gt 0) {
  Send-Alert "Webtricker AI: $Agent ran on $used after: $($tried -join '; ')" 'progress'
  Write-Audit 'engine_fallback' $Agent $used $Target '' (Get-Short1 ($tried -join '; ') 180)
}
Say "Done on $used. Log: $($result.log)"
Say "PHASE: done on $used"
Write-Log 'runner' "$Agent ok on $used"
Save-JobState $JobId @{ status = 'done'; engine = $used; drafts = $newDrafts.Count; ended = (Get-Date).ToString('s') }
Write-Audit 'run_done' $Agent $used $Target '' "$($newDrafts.Count) draft(s)"
if (Use-Outcomora) { try { Invoke-Outcomora 'Post' '/api/agent/runs' @{ agent = $Agent; ok = $true; summary = "[$used] $Task" } | Out-Null } catch { Write-Log 'runner' "Run log to Outcomora failed: $_" } }

# Reports written in this run (Claude writes them itself; the other engines' answers are saved by the runner).
$newReports = @(Get-ChildItem (Join-Path $Team 'outbox\reports') -Filter *.md -File -ErrorAction SilentlyContinue |
  Where-Object { $_.LastWriteTime -ge $runStart } | ForEach-Object { $_.Name })

# Research mode: every claim needs a source URL.
if ($targetCfg -and "$($targetCfg.type)" -eq 'research') {
  if (-not $newReports.Count) { Say 'CHECK: no research report was written in this run.' }
  foreach ($rn in $newReports) {
    $rt = Get-Content (Join-Path $Team "outbox\reports\$rn") -Encoding UTF8
    $claims = @($rt | Where-Object { $_ -match '^\s*[-*]\s+\S' })
    $nosrc = @($claims | Where-Object { $_ -notmatch 'https?://' })
    if ($nosrc.Count) { Say "CHECK: $rn has $($nosrc.Count) of $($claims.Count) claim(s) without a source URL. Treat those as unchecked." }
    else { Say "CHECK: ${rn}: all $($claims.Count) claim(s) have a source URL." }
    Write-Audit 'research_check' $Agent $used $Target $rn "$($claims.Count) claims, $($nosrc.Count) without source"
  }
}

# Per-target notes: what this lead did here, read by every lead that works on the target next.
$doneLine = ''
$dm = [regex]::Matches("$($result.text)", '(?m)^\W*DONE:\s*(.+)$')
if ($dm.Count) { $doneLine = Get-Short1 $dm[$dm.Count - 1].Groups[1].Value 200 }
$fileNames = @(@($newDrafts | ForEach-Object { Split-Path $_ -Leaf }) + $newReports)
if ($Target) {
  try {
    $nf = Join-Path (Get-TargetDir $Target) 'notes.md'
    $nl = @("- $(Get-Date -Format 'yyyy-MM-dd HH:mm') $Agent [$used]: $(if ($doneLine) { $doneLine } else { '(no DONE line)' })$(if ($fileNames.Count) { ' | files: ' + (($fileNames | Select-Object -First 6) -join ', ') })")
    foreach ($nm in @([regex]::Matches("$($result.text)", '(?m)^\W*NOTE:\s*(.+)$') | Select-Object -First 3)) { $nl += "- $(Get-Date -Format 'yyyy-MM-dd HH:mm') $Agent NOTE: $(Get-Short1 $nm.Groups[1].Value 220)" }
    Add-Content -Path $nf -Value $nl -Encoding UTF8
  } catch { Write-Log 'runner' "target notes not updated: $_" }
}
if ($BoardId) { Set-BoardLine $Target $BoardId 'done' (($fileNames | Select-Object -First 4) -join ', ') }

# ---------- hand-offs ----------
# A lead may end its answer with up to 3 lines "HANDOFF: <lead> | <task>". The runner (not the model) runs them
# next, on the same target, one after another, so every engine can hand off. Limits: 3 hops in a chain, 6 hand-off
# runs a day per target (or on the general board), never back to the lead that handed over or started the chain,
# never while Pause all is on or on a day off. After a chain made drafts, lead-engineer reviews them once.
$handoffs = @()
if (-not $NoHandoff) {
  foreach ($hm in [regex]::Matches("$($result.text)", '(?m)^\W*HANDOFF:\s*([a-z][a-z-]+)\s*\|\s*(.+?)\s*$')) {
    if ($handoffs.Count -ge 3) { break }
    $handoffs += [pscustomobject]@{ to = $hm.Groups[1].Value.ToLower(); task = ($hm.Groups[2].Value -replace '"', "'"); raw = $hm.Groups[2].Value }
  }
}
$chainRoot = if ("$env:WT_CHAIN_ROOT") { "$env:WT_CHAIN_ROOT" } else { $Agent }
$chainDrafts = @($newDrafts | ForEach-Object { Split-Path $_ -Leaf })
$chainRan = 0
$leads = @(Get-ChildItem (Join-Path $Root '.claude\agents') -Filter 'lead-*.md' -File -ErrorAction SilentlyContinue | ForEach-Object { $_.BaseName })
$saved = @{}; foreach ($n in 'WT_JOB_ID','WT_JOB_ATTEMPT','WT_HOP','WT_CHAIN_ID','WT_CHAIN_FROM','WT_CHAIN_ROOT','WT_BOARD_ID','WT_NO_HANDOFF') { $saved[$n] = [Environment]::GetEnvironmentVariable($n) }
foreach ($h in $handoffs) {
  $why = ''
  if ($leads -notcontains $h.to) { $why = "$($h.to) is not a lead" }
  elseif ($h.to -eq $Agent -or $h.to -eq $ChainFrom -or $h.to -eq $chainRoot) { $why = "not handed back to $($h.to)" }
  elseif ($Hop + 1 -gt 3) { $why = 'chain already at 3 hops' }
  elseif ((Get-BoardRunsToday $Target) -ge 6) { $why = "6 hand-off runs today on $(if ($Target) { $Target } else { 'the general board' })" }
  elseif (Test-PausedAll) { $why = 'Pause all is on' }
  elseif ($env:WT_SCHEDULED -eq '1' -and (Test-DayOff)) { $why = 'day off' }
  elseif ($SeoAgents -contains $Agent) {
    $qc = Test-HandoffQuotes "$($h.raw)" "$($targetCfg.site_url)"
    if ($qc.skip) { $why = "J19 page text check: $($qc.skip)" }
    elseif ($qc.note) { $h.task = "$($h.task) $($qc.note)"; Say "  $($qc.note)" }
  }
  $bid = Add-BoardLine $Target $Agent $h.to $h.task $(if ($why) { 'skipped' } else { 'open' })
  if ($why) {
    Say "HANDOFF skipped: $Agent -> $($h.to) ($why)"
    Set-BoardLine $Target $bid 'skipped' $why
    Write-Audit 'handoff_skipped' $Agent '' $Target '' "to $($h.to): $why"
    continue
  }
  Say "HANDOFF: $Agent -> $($h.to) (hop $($Hop + 1) of 3): $(Get-Short1 $h.task 140)"
  Say "PHASE: handing over to $($h.to)"
  Write-Audit 'handoff' $Agent '' $Target '' "to $($h.to), hop $($Hop + 1)"
  $env:WT_JOB_ID = ''; $env:WT_JOB_ATTEMPT = '1'; $env:WT_HOP = "$($Hop + 1)"; $env:WT_CHAIN_ID = $ChainId
  $env:WT_CHAIN_FROM = $Agent; $env:WT_CHAIN_ROOT = $chainRoot; $env:WT_BOARD_ID = $bid; $env:WT_NO_HANDOFF = ''
  $before = @{}; foreach ($f in Get-ChildItem (Join-Path $Team 'outbox\drafts') -Recurse -Filter *.json -File -ErrorAction SilentlyContinue) { $before[$f.FullName] = 1 }
  try {
    if ($Target) { & "$PSScriptRoot\run-agent.ps1" -Agent $h.to -Task $h.task -Engine $Engine -Target $Target }
    else { & "$PSScriptRoot\run-agent.ps1" -Agent $h.to -Task $h.task -Engine $Engine }
  } catch { Say "HANDOFF to $($h.to) stopped: $($_.Exception.Message)"; Set-BoardLine $Target $bid 'failed' 'stopped with an error' }
  foreach ($n in $saved.Keys) { [Environment]::SetEnvironmentVariable($n, $saved[$n]) }
  $chainRan++
  $chainDrafts += @(Get-ChildItem (Join-Path $Team 'outbox\drafts') -Recurse -Filter *.json -File -ErrorAction SilentlyContinue |
    Where-Object { -not $before.ContainsKey($_.FullName) } | ForEach-Object { $_.Name })
}

# One review by lead-engineer after a chain that made drafts (only at the start of the chain).
if ($Hop -eq 0 -and $chainRan -gt 0 -and $chainDrafts.Count -and -not (Test-PausedAll)) {
  # The review always runs once a chain made drafts, even past the daily limit, so nothing reaches you unchecked.
  $list = (($chainDrafts | Select-Object -Unique -First 12) -join ', ')
  $rt = "Review the drafts this chain made$(if ($Target) { " on target $Target" }): $list. Check each against ai-team\RULES.md$(if ($Target) { ' and the TARGET RULES' }): facts, tone, no NDA client, no invented numbers, links and recipients. Write one NOTE: line per draft (OK, or what to fix). Make a corrected draft only when one breaks a rule. Never send."
  $bid = Add-BoardLine $Target $Agent 'lead-engineer' 'review the chain drafts' 'open'
  Say "PHASE: lead-engineer reviews the chain's drafts"
  Write-Audit 'chain_review' $Agent '' $Target '' "$($chainDrafts.Count) draft(s)"
  $env:WT_JOB_ID = ''; $env:WT_JOB_ATTEMPT = '1'; $env:WT_HOP = '4'; $env:WT_CHAIN_ID = $ChainId
  $env:WT_CHAIN_FROM = $Agent; $env:WT_CHAIN_ROOT = $chainRoot; $env:WT_BOARD_ID = $bid; $env:WT_NO_HANDOFF = '1'
  try {
    if ($Target) { & "$PSScriptRoot\run-agent.ps1" -Agent 'lead-engineer' -Task $rt -Engine $Engine -Target $Target }
    else { & "$PSScriptRoot\run-agent.ps1" -Agent 'lead-engineer' -Task $rt -Engine $Engine }
  } catch { Say "Review stopped: $($_.Exception.Message)"; Set-BoardLine $Target $bid 'failed' 'stopped with an error' }
  foreach ($n in $saved.Keys) { [Environment]::SetEnvironmentVariable($n, $saved[$n]) }
}
if ($Hop -eq 0 -and $chainRan -gt 0) { Say "PHASE: chain done ($($chainDrafts.Count) draft(s) in the chain; board: $(if ($Target) { "state\\targets\\$Target\\board.md" } else { "state\\board.md" }))" }

# The to-do item this run was for: drafts made (here or in the chain) wait in Review; otherwise it is done.
if ($TodoId) {
  $nd = @($chainDrafts | Select-Object -Unique).Count
  $nt = if ($doneLine) { $doneLine } else { '' }
  Set-TodoItem $TodoId @{ status = $(if ($nd -gt 0) { 'review' } else { 'done' }); drafts = $nd; note = (Get-Short1 $nt 200); ended = (Get-Date).ToString('HH:mm') }
  # A project gap goes to Review either way: you mark it Done on the project page once the fix is in.
  Set-GapFromTodo $TodoId 'review'
}
