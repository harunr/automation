# Sends today's KPI file (from lead-data-ads) to Outcomora's Automation 90D tab.
. "$PSScriptRoot\lib.ps1"
Import-Env
$f = Join-Path $Team "outbox\reports\$Today-kpi.json"
if (-not (Test-Path $f) -or -not (Use-Outcomora)) { return }
$k = Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json
Invoke-Outcomora 'Post' '/api/agent/metrics' $k | Out-Null
Write-Log 'push' 'KPIs sent to Outcomora'
