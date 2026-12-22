# Restores the team's files from one daily backup (Settings > Backups > Restore, or by hand):
#   powershell -ExecutionPolicy Bypass -File ai-team\scripts\restore-backup.ps1 -Date 2026-12-21
# First it saves today's files as <date>-before-restore-<time>.zip, so a restore can be undone the same way.
# Files from the backup are written back; files that are not in the backup are left as they are (nothing is deleted).
# config\.env is never in a backup and never touched. It will not run while a job is running.
param([Parameter(Mandatory)][string]$Date, [ValidateSet('all', 'state', 'config', 'outbox')][string]$Part = 'all')
. "$PSScriptRoot\lib.ps1"
try { Import-Env } catch {}
if ($Date -notmatch '^\d{4}-\d{2}-\d{2}(-before-restore-\d{4})?$') { throw 'Give the backup date like 2026-12-21.' }
$dest = Join-Path (Split-Path $Root -Parent) 'automation-backups'
$bf = Join-Path $Team 'config\backup.json'
if (Test-Path $bf) { try { $j = Get-Content $bf -Raw -Encoding UTF8 | ConvertFrom-Json; if ("$($j.dir)".Trim()) { $dest = "$($j.dir)".Trim() } } catch {} }
$zip = Join-Path $dest "$Date.zip"
if (-not (Test-Path $zip)) { throw "No backup $Date.zip in $dest." }
foreach ($f in Get-ChildItem (Join-Path $Team 'state\jobs') -Filter *.json -File -ErrorAction SilentlyContinue) {
  try { $jb = Get-Content $f.FullName -Raw | ConvertFrom-Json } catch { continue }
  if ($jb.status -eq 'running' -and (Get-Process -Id ([int]$jb.pid) -ErrorAction SilentlyContinue)) { throw "A job is running ($($jb.agent)). Wait for it or press Pause all, then restore." }
}
# Unpack first (today's backup is about to be rewritten by the safety copy below).
$stage = Join-Path ([IO.Path]::GetTempPath()) ("wt-restore-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
Expand-Archive -Path $zip -DestinationPath $stage -Force
# Safety copy of what is there now.
& "$PSScriptRoot\backup.ps1" | Out-Null
$now = Join-Path $dest "$Today.zip"
$safe = Join-Path $dest "$Today-before-restore-$(Get-Date -Format HHmm).zip"
if (Test-Path $now) { Copy-Item $now $safe -Force }
$n = 0
foreach ($f in Get-ChildItem $stage -Recurse -File) {
  $rel = $f.FullName.Substring($stage.Length).TrimStart('\', '/')
  $top = ($rel -split '[\\/]')[0]
  if ($Part -ne 'all' -and $top -ne $Part) { continue }
  if ($f.Name -like '.env*' -or $top -notin 'state', 'config', 'outbox' -or $rel -match '\.\.') { continue }
  $to = Join-Path $Team $rel
  New-Item -ItemType Directory -Force (Split-Path $to) | Out-Null
  Copy-Item -LiteralPath $f.FullName -Destination $to -Force
  $n++
}
Remove-Item $stage -Recurse -Force
Write-Log 'runner' "Restored $n file(s) from $Date.zip ($Part); safety copy $(Split-Path $safe -Leaf)"
Write-Audit 'restore' '' '' '' "$Date.zip" "$n file(s), $Part, safety copy $(Split-Path $safe -Leaf)"
Write-Host "Restored $n file(s) from $Date.zip. What was there before is saved as $(Split-Path $safe -Leaf)."
