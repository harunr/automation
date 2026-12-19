param([Parameter(Mandatory)][string]$Agent, [Parameter(Mandatory)][string]$Task)
. "$PSScriptRoot\lib.ps1"
Import-Env
New-Item -ItemType Directory -Force (Join-Path $Team "outbox\drafts\$Today") | Out-Null
$logDir = Join-Path $Team "logs\$Today"
New-Item -ItemType Directory -Force $logDir | Out-Null
Set-Location $Root
$prompt = "Today is $Today (Asia/Dhaka). $Task Follow ai-team\RULES.md."
# Windows PowerShell 5.1 turns a native command's stderr into errors; with 'Stop' that would abort the run.
$prevPref = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
$out = & claude -p $prompt --agent $Agent --settings (Join-Path $Team "config\agent-settings.json") --permission-mode dontAsk --output-format json 2>&1
$code = $LASTEXITCODE
$ErrorActionPreference = $prevPref
$file = Join-Path $logDir "$Agent-$(Get-Date -Format HHmm).json"
$out | Out-File -FilePath $file -Encoding utf8
if ($code -ne 0) {
  Write-Log 'runner' "$Agent FAILED (exit $code), see $file"
  Send-Alert "Webtricker AI: $Agent failed. Log: $file"
  if (Use-Outcomora) { try { Invoke-Outcomora 'Post' '/api/agent/runs' @{ agent = $Agent; ok = $false; summary = "Failed: $Task" } | Out-Null } catch {} }
  exit 1
}
Write-Log 'runner' "$Agent ok"
if (Use-Outcomora) { try { Invoke-Outcomora 'Post' '/api/agent/runs' @{ agent = $Agent; ok = $true; summary = $Task } | Out-Null } catch { Write-Log 'runner' "Run log to Outcomora failed: $_" } }
