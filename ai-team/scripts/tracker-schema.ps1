# Reads your Google Sheets tracker's tab names and header rows (action "schema" of tracker-append.gs; changes
# nothing) and saves them to ai-team\state\tracker-schema.json. The app (Settings > Tracker) shows, for each rule in
# config\tracker-rules.json, which columns it would write and whether they exist, so you can approve each tab once.
. "$PSScriptRoot\lib.ps1"
Import-Env
function Say([string]$Text) { [Console]::Out.WriteLine($Text) }
if (-not $env:TRACKER_WEBHOOK_URL -or -not $env:TRACKER_WEBHOOK_SECRET) {
  Say 'Tracker is not set up: add TRACKER_WEBHOOK_URL and TRACKER_WEBHOOK_SECRET to config\.env (see ai-team\integrations\tracker-append.gs).'
  exit 1
}
$body = @{ secret = $env:TRACKER_WEBHOOK_SECRET; action = 'schema' } | ConvertTo-Json
try {
  $r = Invoke-RestMethod -Method Post -Uri $env:TRACKER_WEBHOOK_URL -ContentType 'application/json; charset=utf-8' `
    -Body ([Text.Encoding]::UTF8.GetBytes($body)) -TimeoutSec 60
} catch { Say "Could not reach the tracker: $(Get-Short1 "$($_.Exception.Message)" 200)"; exit 1 }
if (-not $r.ok -or $null -eq $r.tabs) {
  Say "The tracker did not answer with its tabs ($($r.error)). Paste the new tracker-append.gs and deploy a new version (README 5c)."
  exit 2
}
$out = [ordered]@{ read_at = (Get-Date).ToString('yyyy-MM-dd HH:mm'); tabs = @($r.tabs) }
$dir = Join-Path $Team 'state'; New-Item -ItemType Directory -Force $dir | Out-Null
[IO.File]::WriteAllText((Join-Path $dir 'tracker-schema.json'), ($out | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding $false))

$rules = @()
try { $rules = @((Get-Content (Join-Path $Team 'config\tracker-rules.json') -Raw -Encoding UTF8 | ConvertFrom-Json).rules) } catch {}
$byTab = @{}; foreach ($t in @($r.tabs)) { $byTab["$($t.tab)"] = $t }
Say "Tracker has $(@($r.tabs).Count) tab(s). Column check for each rule:"
foreach ($rule in $rules) {
  $t = $byTab["$($rule.tab)"]
  if (-not $t) { Say "  $($rule.tab): tab not found ($($rule.id))"; continue }
  $head = @($t.header | ForEach-Object { "$_".Trim() })
  $cols = @(); foreach ($o in @($rule.match, $rule.set)) { if ($o) { $cols += @($o.PSObject.Properties.Name) } }
  $missing = @($cols | Select-Object -Unique | Where-Object { $head -notcontains $_ })
  $note = if ($missing.Count) { "missing: $($missing -join ', ')" } else { 'all columns found' }
  if (-not $t.editable) { $note += '; not editable (EDIT_TABS in the script)' }
  Say "  $($rule.tab) ($($rule.id)): $note"
}
Say 'Saved to ai-team\state\tracker-schema.json. Approve each tab in Settings > Tracker.'
Write-Log 'tracker' "schema read: $(@($r.tabs).Count) tabs"
