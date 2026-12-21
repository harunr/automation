# Shares parts of YOUR Claude Code setup with AI team Claude runs, as chosen in ai-team\config\claude-extras.json:
#  - your personal CLAUDE.md (imported, so edits carry over)
#  - your personal skills (~\.claude\skills, linked with junctions, so edits carry over)
#  - your installed plugins (loaded with --plugin-dir on each run)
#  - your user MCP servers from ~\.claude.json (copied to an MCP file outside the repo; may hold tokens)
#  - your claude.ai connectors (they come with the claude.ai login; on or off)
# Then it starts Claude once with that setup (stopped before any model reply), lists the MCP tools it sees and
# allows only the ones whose names read like read-only tools. Runs use --permission-mode dontAsk, so every
# tool that is not allowed is refused: nothing can send, post, create, delete or pay.
#
# It NEVER reads or copies your ~\.claude\settings.json, so the env block there (OmniRoute gateway URL, token,
# model) never reaches the AI team. Everything it writes goes to %LOCALAPPDATA%\WebtrickerAI\claude.
param([string]$PersonalDir = '', [switch]$NoProbe)
. "$PSScriptRoot\lib.ps1"
[Console]::OutputEncoding = [Text.Encoding]::UTF8

$teamHome = Get-TeamClaudeHome
$personal = if ($PersonalDir) { $PersonalDir } else { Join-Path $env:USERPROFILE '.claude' }
$personalJson = if ($PersonalDir) { Join-Path $PersonalDir '.claude.json' } else { Join-Path $env:USERPROFILE '.claude.json' }
$report = New-Object System.Collections.Generic.List[string]
function Note([string]$t) { Write-Host $t; $report.Add($t) }

# ---- choices ----
$cfgFile = Join-Path $Team 'config\claude-extras.json'
if (-not (Test-Path $cfgFile)) {
  Copy-Item (Join-Path $Team 'config\claude-extras.example.json') $cfgFile
  Note "Created ai-team\config\claude-extras.json with the defaults (CLAUDE.md, all skills, connectors on, read-only tools)."
}
$cfg = Get-Content $cfgFile -Raw -Encoding UTF8 | ConvertFrom-Json
function Get-List($v) { if ($null -eq $v) { return @() }; if ($v -is [string]) { return @($v) }; return @($v) }
function Test-Picked($v, [string]$name) { $l = Get-List $v; return ($l -contains 'all' -or $l -contains '*' -or $l -contains $name) }

# Links and files this script made last time (so it only ever removes its own).
$stateFile = Join-Path $teamHome 'webtricker-links.json'
$made = @()
if (Test-Path $stateFile) { try { $made = @((Get-Content $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json).links) } catch {} }

# ---- 1. CLAUDE.md ----
$teamMd = Join-Path $teamHome 'CLAUDE.md'
$pMd = Join-Path $personal 'CLAUDE.md'
$mdText = "# AI team Claude runs (written by claude-team-setup.ps1)`r`n# ai-team\RULES.md wins over anything below: draft only, never send, post, pay, push or deploy.`r`n"
if ($cfg.user_claude_md -and (Test-Path $pMd)) {
  $mdText += "@$($pMd -replace '\\', '/')`r`n"
  Note "CLAUDE.md: your personal CLAUDE.md is imported."
} else { Note "CLAUDE.md: not shared (user_claude_md false or no $pMd). The repo's CLAUDE.md still loads." }
[IO.File]::WriteAllText($teamMd, $mdText, (New-Object System.Text.UTF8Encoding $false))

# ---- 2. skills (junctions) ----
$teamSkills = Join-Path $teamHome 'skills'
New-Item -ItemType Directory -Force $teamSkills | Out-Null
$keepLinks = @()
foreach ($old in $made) {
  # Remove only our own junctions, and only the link itself (never the folder it points to).
  if (-not (Test-Path $old)) { continue }
  $it = Get-Item $old -Force
  if ($it.Attributes -band [IO.FileAttributes]::ReparsePoint) { [IO.Directory]::Delete($old, $false) }
}
$pSkills = Join-Path $personal 'skills'
$skillNames = @()
if (Test-Path $pSkills) {
  foreach ($d in Get-ChildItem $pSkills -Directory -Force) {
    if ($d.Name -eq 'synced') { continue }   # claude.ai skills: the team folder syncs its own copy
    if (-not (Test-Picked $cfg.skills $d.Name)) { continue }
    if (-not (Test-Path (Join-Path $d.FullName 'SKILL.md'))) { continue }
    $link = Join-Path $teamSkills $d.Name
    if (Test-Path $link) { Note "  skill $($d.Name): a folder with that name is already in the team folder, left as is"; continue }
    New-Item -ItemType Junction -Path $link -Target $d.FullName | Out-Null
    $keepLinks += $link; $skillNames += $d.Name
  }
}
Note "Skills linked: $(if ($skillNames.Count) { $skillNames -join ', ' } else { 'none' }). Project skills in .claude\skills load too."

# ---- 3. plugins ----
# Plugins can sit in three places in your Claude folder: installed from a marketplace (installed_plugins.json),
# synced from your claude.ai account (plugins\synced\<account>\<folder>), or cached (plugins\cache\...).
# The name to use in claude-extras.json is the plugin's own name (its .claude-plugin\plugin.json "name").
$pluginsOut = Join-Path $teamHome 'webtricker-plugins.txt'
$pluginPaths = @(); $pluginNames = @()
function Test-PathSafe([string]$p) { try { return [bool](Test-Path -LiteralPath $p) } catch { return $false } }
function Get-PluginName([string]$dir) {
  $pj = Join-Path $dir '.claude-plugin\plugin.json'
  if (-not (Test-PathSafe $pj)) { return $null }
  try { return "$((Get-Content -LiteralPath $pj -Raw -Encoding UTF8 | ConvertFrom-Json).name)" } catch { return $null }
}
$found = [ordered]@{}   # plugin name -> folder (first one found wins)
$inst = Join-Path $personal 'plugins\installed_plugins.json'
if (Test-PathSafe $inst) {
  try {
    $ij = Get-Content -LiteralPath $inst -Raw -Encoding UTF8 | ConvertFrom-Json
    $pluginMap = if ($ij.plugins) { $ij.plugins } else { $ij }
    foreach ($prop in $pluginMap.PSObject.Properties) {
      $entry = @($prop.Value) | Where-Object { $_.installPath -and (Test-PathSafe $_.installPath) } | Select-Object -Last 1
      $nm = ($prop.Name -split '@')[0]
      if ($entry -and -not $found.Contains($nm)) { $found[$nm] = $entry.installPath }
    }
  } catch { Note "  could not read installed_plugins.json: $(Get-Short1 "$_" 150)" }
}
foreach ($sub in 'plugins\synced', 'plugins\cache') {
  $base = Join-Path $personal $sub
  if (-not (Test-PathSafe $base)) { continue }
  # synced: <account>\<plugin>; cache: <marketplace>\<plugin>\<version>
  $dirs = @(Get-ChildItem -LiteralPath $base -Directory -Force -ErrorAction SilentlyContinue | ForEach-Object {
    Get-ChildItem -LiteralPath $_.FullName -Directory -Force -ErrorAction SilentlyContinue })
  if ($sub -eq 'plugins\cache') { $dirs = @($dirs | ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -Directory -Force -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | Select-Object -Last 1 }) }
  foreach ($d in $dirs) {
    if (-not $d -or $d.Name -like '.*') { continue }
    $nm = Get-PluginName $d.FullName
    if (-not $nm) { $nm = $d.Name }
    if (-not $found.Contains($nm)) { $found[$nm] = $d.FullName }
  }
}
foreach ($want in (Get-List $cfg.plugins)) {
  $hit = @($found.Keys | Where-Object { $want -in 'all', '*' -or $_ -eq $want })
  if (-not $hit.Count) { Note "  plugin $want`: not found in your Claude folder"; continue }
  foreach ($nm in $hit) {
    $dir = $found[$nm]
    if ($pluginPaths -contains $dir) { continue }
    $hooks = Test-PathSafe (Join-Path $dir 'hooks\hooks.json')
    $pluginPaths += $dir; $pluginNames += $(if ($hooks) { "$nm (has hooks: they run on AI team runs too)" } else { $nm })
  }
}
Set-Content -Path $pluginsOut -Value $pluginPaths -Encoding UTF8
Note "Plugins: $(if ($pluginNames.Count) { $pluginNames -join ', ' } else { 'none' })."
if ((Get-List $cfg.plugins).Count -and $pluginNames.Count -lt (Get-List $cfg.plugins).Count) {
  Note "  Plugin names in your Claude folder: $(if ($found.Count) { @($found.Keys) -join ', ' } else { 'none found' }). Use these names in claude-extras.json."
}

# ---- 4. user MCP servers ----
$mcpOut = Join-Path $teamHome 'webtricker-mcp.json'
$servers = [ordered]@{}
if ((Get-List $cfg.mcp_servers).Count -and (Test-Path $personalJson)) {
  # Only the mcpServers part of ~\.claude.json is used. Windows PowerShell's ConvertFrom-Json refuses a file whose
  # project paths differ only in letter case, so the mcpServers part is cut out first with a case-sensitive parser.
  $raw = Get-Content $personalJson -Raw -Encoding UTF8
  $mcpJson = $null
  try { $mcpJson = ($raw | ConvertFrom-Json).mcpServers } catch {
    Add-Type -AssemblyName System.Web.Extensions
    $ser = New-Object System.Web.Script.Serialization.JavaScriptSerializer
    $ser.MaxJsonLength = [int]::MaxValue
    $d = $ser.DeserializeObject($raw)
    if ($d.ContainsKey('mcpServers')) { $mcpJson = $ser.Serialize($d['mcpServers']) | ConvertFrom-Json }
  }
  if ($mcpJson) {
    foreach ($prop in $mcpJson.PSObject.Properties) {
      if (-not (Test-Picked $cfg.mcp_servers $prop.Name)) { continue }
      $bad = @()
      if ($prop.Value.env) { $bad = @($prop.Value.env.PSObject.Properties.Name | Where-Object { $ClaudeRouteVars -contains $_ }) }
      if ($bad.Count) { Note "  MCP $($prop.Name): skipped, it sets $($bad -join ', ')"; continue }
      $servers[$prop.Name] = $prop.Value
    }
  }
}
if ($servers.Count) {
  [IO.File]::WriteAllText($mcpOut, (@{ mcpServers = $servers } | ConvertTo-Json -Depth 20), (New-Object System.Text.UTF8Encoding $false))
} elseif (Test-Path $mcpOut) { Remove-Item $mcpOut -Force }
Note "MCP servers: $(if ($servers.Count) { @($servers.Keys) -join ', ' } else { 'none' }). (A project .mcp.json in the repo would load too; keep secrets out of it, the repo is public.)"

# ---- 5. settings for the team folder: connectors on/off, allowed tools ----
$setFile = Join-Path $teamHome 'settings.json'
$set = [ordered]@{}
if (Test-Path $setFile) {
  try {
    $old = Get-Content $setFile -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($p in $old.PSObject.Properties) { if ($p.Name -notin 'env', 'apiKeyHelper') { $set[$p.Name] = $p.Value } }
  } catch {}
}
$set['disableClaudeAiConnectors'] = -not [bool]$cfg.connectors
$oldAllow = @(); $oldPerm = $null
if ($set.Contains('permissions')) { $oldPerm = $set['permissions']; if ($oldPerm.allow) { $oldAllow = @($oldPerm.allow) } }

function Write-TeamSettings($allow) {
  $set['_managed_by'] = 'claude-team-setup.ps1: permissions.allow is rewritten on each run; add tools in claude-extras.json'
  $perm = [ordered]@{}
  if ($oldPerm) { foreach ($p in $oldPerm.PSObject.Properties) { if ($p.Name -ne 'allow') { $perm[$p.Name] = $p.Value } } }
  $perm['allow'] = @($allow | Where-Object { $_ } | Select-Object -Unique)
  $set['permissions'] = $perm
  [IO.File]::WriteAllText($setFile, ($set | ConvertTo-Json -Depth 20), (New-Object System.Text.UTF8Encoding $false))
}
Write-TeamSettings (@(Get-List $cfg.allow_tools) + @($oldAllow | Where-Object { $_ -like 'mcp__*' }))
Note "claude.ai connectors: $(if ($cfg.connectors) { 'on' } else { 'off' })."

@{ links = $keepLinks } | ConvertTo-Json | Set-Content -Path $stateFile -Encoding UTF8

if ($NoProbe) { Note 'Skipped the tool check (-NoProbe). Allowed tools left as they were.'; return }

# ---- 6. start Claude once, read the tool list, allow read-only MCP tools ----
$route = @(Get-RepoClaudeRouteSettings) + @(Get-TeamClaudeRouteSettings)
if ($route.Count) { Note "Stopped: Claude settings point to another route ($($route -join ', '))."; exit 1 }
$claude = Get-Command claude -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $claude) { Note 'Claude Code is not installed, so the tool check was skipped.'; exit 1 }
$exe = $claude.Source
$pre = @()
if ($exe -notmatch '\.exe$') {
  $cand = Join-Path (Split-Path $exe) 'node_modules\@anthropic-ai\claude-code\bin\claude.exe'
  if (Test-Path $cand) { $exe = $cand } else { $pre = @('/d', '/c', [IO.Path]::ChangeExtension($claude.Source, '.cmd')); $exe = 'cmd.exe' }
}
$args2 = @('-p', 'Reply with the single word OK.', '--output-format', 'stream-json', '--verbose', '--max-turns', '1',
  '--permission-mode', 'dontAsk', '--settings', (Join-Path $Team 'config\agent-settings.json'))
$x = Get-TeamClaudeExtras
if ($x.mcp) { $args2 += @('--mcp-config', $x.mcp) }
foreach ($p in $x.plugins) { $args2 += @('--plugin-dir', $p) }
$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = $exe
$psi.Arguments = (@($pre + $args2) | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } }) -join ' '
$psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.RedirectStandardInput = $true
$psi.CreateNoWindow = $true; $psi.StandardOutputEncoding = [Text.Encoding]::UTF8; $psi.WorkingDirectory = $Root
foreach ($n in $ClaudeRouteVars) { if ($psi.EnvironmentVariables.ContainsKey($n)) { $psi.EnvironmentVariables.Remove($n) } }
$psi.EnvironmentVariables['CLAUDE_CONFIG_DIR'] = $teamHome
# claude.ai connectors connect in the background, so at start many show "pending" with no tools yet. Start Claude
# up to 3 times, 20 seconds apart, while any are pending, and add up the tools seen across the tries.
function Invoke-Probe {
  $proc = [Diagnostics.Process]::Start($psi)
  $proc.StandardInput.Close()
  $ini = $null; $t0 = Get-Date
  $rd = $proc.StandardOutput.ReadLineAsync()
  while (((Get-Date) - $t0).TotalSeconds -lt 120) {
    if (-not $rd.Wait(500)) { continue }
    $ln = $rd.Result
    if ($null -eq $ln) { break }
    $ev = $null; try { $ev = $ln | ConvertFrom-Json } catch {}
    if ($ev -and $ev.type -eq 'system' -and $ev.subtype -eq 'init') { $ini = $ev; break }
    $rd = $proc.StandardOutput.ReadLineAsync()
  }
  # Stop before the model answers: the list is all we need, and no usage is spent on a reply.
  try { & taskkill.exe /T /F /PID $proc.Id 2>&1 | Out-Null } catch {}
  try { if (-not $proc.HasExited) { $proc.Kill() } } catch {}
  if (-not $ini) { $script:probeErr = ''; try { $script:probeErr = $proc.StandardError.ReadToEnd() } catch {} }
  return $ini
}
$init = $null
$seenTools = New-Object System.Collections.Generic.HashSet[string]
$serverState = [ordered]@{}   # server name -> best status seen (connected wins)
for ($try = 1; $try -le 3; $try++) {
  Write-Host "Starting Claude to list the tools it can see (try $try of 3, about 10 to 40 seconds)..."
  $one = Invoke-Probe
  if (-not $one) { break }
  if (-not $init) { $init = $one }
  if ("$($one.apiKeySource)" -and "$($one.apiKeySource)" -ne 'none') { $init = $one; break }
  foreach ($t in @($one.tools)) { if ("$t" -like 'mcp__*') { [void]$seenTools.Add("$t") } }
  foreach ($sv in @($one.mcp_servers)) {
    if (-not $serverState.Contains($sv.name) -or $sv.status -eq 'connected') { $serverState[$sv.name] = "$($sv.status)" }
  }
  $stillPending = @($serverState.Keys | Where-Object { $serverState[$_] -eq 'pending' })
  if (-not $stillPending.Count -or $try -eq 3) { break }
  Write-Host "  $($stillPending.Count) connector(s) still connecting; trying again in 20 seconds."
  Start-Sleep -Seconds 20
}
if (-not $init) {
  Note "Claude did not start (no init event). $((Get-Short1 $script:probeErr 300))"
  Note 'If it says you are not logged in: run ai-team\scripts\claude-login.ps1 once.'
  exit 1
}
if ("$($init.apiKeySource)" -and "$($init.apiKeySource)" -ne 'none') { Note "Stopped: Claude used an API key ($($init.apiKeySource)), not your claude.ai login."; exit 1 }

# A tool is read-only if no word of its name is an action word. Unknown verbs pass only if they read; when in
# doubt it is blocked. Names: mcp__<server>__<tool>.
$actionWords = @('send','create','update','delete','del','remove','rm','post','publish','share','trash','write','edit','add',
  'move','reply','forward','schedule','draft','drafts','insert','append','upsert','merge','cancel','approve','submit','invite',
  'upload','import','set','clear','archive','pin','unpin','comment','react','reaction','label','tag','assign','complete',
  'transition','run','execute','exec','trigger','deploy','apply','pause','resume','restore','reset','rebase','confirm','pay',
  'payment','checkout','charge','refund','convert','enrich','generate','save','manage','mark','purchase','buy','book',
  'subscribe','unsubscribe','sync','connect','disconnect','request','copy','duplicate','start','stop','autofill','resize',
  'use','login','logout','authorize','grant','revoke','rename','install','enable','disable','mutation','commit','push','fire',
  'notify','talk','ask','answer','record','skip','invoke','log','feedback','survey','watch','unwatch','claim','open','take',
  'select','choose','deselect','switch','transfer','accept','decline','reject','respond','fill','bulk','spend','order')
function Get-Words([string]$s) {
  $s = [regex]::Replace($s, '([a-z0-9])([A-Z])', '$1 $2')
  return @(($s.ToLower() -split '[^a-z0-9]+') | Where-Object { $_ })
}
$blockTools = Get-List $cfg.block_tools
$blockServers = Get-List $cfg.block_servers
$allowed = New-Object System.Collections.Generic.List[string]; $blocked = New-Object System.Collections.Generic.List[string]
$mcpTools = @($seenTools)
foreach ($t in $mcpTools) {
  $parts = "$t" -split '__'
  $server = ($parts[1..($parts.Count - 2)] -join '__'); $tool = $parts[-1]
  $isRead = -not (@(Get-Words $tool) | Where-Object { $actionWords -contains $_ })
  if ($blockTools -contains $t -or $blockServers -contains $server -or -not $cfg.allow_read_tools -or -not $isRead) { $blocked.Add($t) } else { $allowed.Add($t) }
}
# Servers still loading at start: keep their earlier allowed tools until the next check sees them.
$pending = @($serverState.Keys | Where-Object { $serverState[$_] -ne 'connected' })
# Keep an earlier-allowed tool only when its server was not connected in any try (so its tools could not be
# seen now), and only if it still passes the same read-only check and your block lists.
$connected = @($serverState.Keys | Where-Object { $serverState[$_] -eq 'connected' } | ForEach-Object { $_ -replace '[^A-Za-z0-9_-]', '_' })
$keepOld = @($oldAllow | Where-Object {
  $t = "$_"
  if ($t -notlike 'mcp__*' -or $mcpTools -contains $t -or $blockTools -contains $t) { return $false }
  $parts = $t -split '__'
  if ($parts.Count -lt 3) { return $false }
  $server = ($parts[1..($parts.Count - 2)] -join '__')
  if ($connected -contains $server -or $blockServers -contains $server -or -not $cfg.allow_read_tools) { return $false }
  return -not (@(Get-Words $parts[-1]) | Where-Object { $actionWords -contains $_ })
})
Write-TeamSettings (@($allowed) + @(Get-List $cfg.allow_tools) + $keepOld)

Note ''
Note "Model: $($init.model). Login: claude.ai (no API key)."
Note "MCP servers seen: $(@($serverState.Keys | ForEach-Object { "$_ ($($serverState[$_]))" }) -join ', ')"
if ($pending.Count) { Note "Still not connected after the tries: $($pending -join ', '). Their tools allowed in earlier runs are kept; run this again later to refresh them (or reconnect them on claude.ai)." }
$sk = if ($init.skills) { @($init.skills) } else { @($init.slash_commands) }
Note "Skills and commands Claude sees: $($sk -join ', ')"
Note "Allowed (read-only) MCP tools: $($allowed.Count) seen now + $($keepOld.Count) kept from earlier runs = $(@(@($allowed) + $keepOld | Select-Object -Unique).Count). Blocked (actions, or blocked by you): $($blocked.Count)."
$out = Join-Path $Team "logs\$Today"
New-Item -ItemType Directory -Force $out | Out-Null
$rep = Join-Path $out 'claude-team-setup.md'
$body = @("# Claude team setup, $(Get-Date -Format 'yyyy-MM-dd HH:mm')", '') + $report + @('', '## Allowed MCP tools (seen this run)') + @($allowed | ForEach-Object { "- $_" }) +
  @('', '## Allowed MCP tools kept from earlier runs (their connector was not seen this time)') + @($keepOld | ForEach-Object { "- $_" }) +
  @('', '## Blocked MCP tools (dontAsk refuses them)') + @($blocked | ForEach-Object { "- $_" })
Set-Content -Path $rep -Value $body -Encoding UTF8
Write-Host "Full list: ai-team\logs\$Today\claude-team-setup.md. To allow a blocked tool, add its exact name to allow_tools in claude-extras.json and run this again."
