# One tiny check that an engine from config\engine-chain.json is up. Sends no task and no private data.
param([Parameter(Mandatory)][string]$Id)
. "$PSScriptRoot\lib.ps1"
Import-Env
$f = Join-Path $Team 'config\engine-chain.json'
if (-not (Test-Path $f)) { throw 'No engine list saved yet. Save it in Settings > Engines first.' }
$c = @(Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json) | Where-Object { $_.id -eq $Id } | Select-Object -First 1
if (-not $c) { throw "Engine $Id is not in the list." }
$t0 = Get-Date
try {
  switch ("$($c.type)") {
    'claude-login' {
      $cli = Get-Command claude -ErrorAction SilentlyContinue | Select-Object -First 1
      if (-not $cli) { throw 'Claude Code CLI not found: npm install -g @anthropic-ai/claude-code' }
      $v = & $cli.Source --version 2>&1 | Select-Object -First 1
      Write-Host "UP: Claude Code CLI $v. The login itself is checked on the Today screen (Claude login for the AI team)."
    }
    'antigravity-login' {
      $cli = Get-Command agy -ErrorAction SilentlyContinue | Select-Object -First 1
      if (-not $cli) { throw 'Antigravity CLI (agy) not found: install it from antigravity.google/download' }
      & $cli.Source login --status *> $null
      if ($LASTEXITCODE -ne 0) { throw 'agy is installed but not signed in: press Log in Gemini Pro on the Today screen.' }
      Write-Host 'UP: Antigravity CLI is signed in.'
    }
    'gemini-key' {
      $key = [Environment]::GetEnvironmentVariable("$($c.key_env)")
      if (-not $key) { throw "$($c.key_env) is not set in config\.env" }
      $r = Invoke-RestMethod -Method Get -Uri 'https://generativelanguage.googleapis.com/v1beta/models?pageSize=5' -Headers @{ 'x-goog-api-key' = $key } -TimeoutSec 30
      Write-Host "UP: Gemini key works ($(@($r.models).Count) models listed)."
    }
    'openai-compatible' {
      $base = ("$($c.base_url)" -replace '/v1/?$', '').TrimEnd('/')
      $h = @{}; $key = if ($c.key_env) { [Environment]::GetEnvironmentVariable("$($c.key_env)") } else { '' }
      if ($c.key_env -and -not $key) { throw "$($c.key_env) is not set in config\.env" }
      if ($key) { $h.Authorization = "Bearer $key" }
      $r = Invoke-RestMethod -Method Get -Uri "$base/v1/models" -Headers $h -TimeoutSec 30
      $ids = @($r.data | ForEach-Object { $_.id })
      $has = if ($c.model -and $c.model -ne 'auto') { if ($ids -contains $c.model) { " Model $($c.model) is listed." } else { " Model $($c.model) is NOT in its list; check the name." } } else { '' }
      Write-Host "UP: $($ids.Count) models listed.$has"
    }
    default { throw "Unknown engine type $($c.type)" }
  }
  Write-Host "($([int]((Get-Date) - $t0).TotalMilliseconds) ms)"
} catch {
  Write-Host "DOWN: $($_.Exception.Message)"
  exit 1
}
