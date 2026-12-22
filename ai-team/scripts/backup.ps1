# Daily backup (Task Scheduler 23:30, or Settings > Backups > Back up now). Zips the team's own files to
# <backup folder>\<date>.zip and keeps the newest 30. Never includes config\.env or any key.
# Backup folder: config\backup.json {"dir": "..."}; default: automation-backups next to the repo (D:\automation-backups).
# Also moves log folders older than 60 days into <backup folder>\logs-<yyyy-MM>.zip.
. "$PSScriptRoot\lib.ps1"
try { Import-Env } catch {}
function Get-BackupDir {
  $d = Join-Path (Split-Path $Root -Parent) 'automation-backups'
  $f = Join-Path $Team 'config\backup.json'
  if (Test-Path $f) { try { $j = Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json; if ("$($j.dir)".Trim()) { $d = "$($j.dir)".Trim() } } catch {} }
  New-Item -ItemType Directory -Force $d | Out-Null
  return $d
}
try {
  $dest = Get-BackupDir
  $stage = Join-Path ([IO.Path]::GetTempPath()) ("wt-backup-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
  New-Item -ItemType Directory -Force $stage | Out-Null
  $since = (Get-Date).AddDays(-30)
  # state\ (memory, boards, notes, targets, sessions, jobs, today plan) and config\ without .env or key files.
  foreach ($part in 'state', 'config') {
    $src = Join-Path $Team $part
    if (-not (Test-Path $src)) { continue }
    foreach ($f in Get-ChildItem $src -Recurse -File -ErrorAction SilentlyContinue) {
      if ($f.Name -like '.env*' -or $f.Extension -in '.pem', '.key' -or $f.FullName -match '\\locks\\') { continue }
      $rel = $f.FullName.Substring($Team.Length).TrimStart('\', '/')
      $to = Join-Path $stage $rel
      New-Item -ItemType Directory -Force (Split-Path $to) | Out-Null
      Copy-Item -LiteralPath $f.FullName -Destination $to
    }
  }
  # Approvals and the last 30 days of drafts and reports.
  $ap = Join-Path $Team 'outbox\approvals.csv'
  if (Test-Path $ap) { New-Item -ItemType Directory -Force (Join-Path $stage 'outbox') | Out-Null; Copy-Item $ap (Join-Path $stage 'outbox\approvals.csv') }
  foreach ($part in 'outbox\drafts', 'outbox\reports') {
    $src = Join-Path $Team $part
    foreach ($f in Get-ChildItem $src -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $since }) {
      $rel = $f.FullName.Substring($Team.Length).TrimStart('\', '/')
      $to = Join-Path $stage $rel
      New-Item -ItemType Directory -Force (Split-Path $to) | Out-Null
      Copy-Item -LiteralPath $f.FullName -Destination $to
    }
  }
  $zip = Join-Path $dest "$Today.zip"
  if (Test-Path $zip) { Remove-Item $zip -Force }
  Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $zip -CompressionLevel Optimal
  Remove-Item $stage -Recurse -Force
  $size = [math]::Round((Get-Item $zip).Length / 1MB, 1)

  # Keep the newest 30 daily backups (only files named like 2026-12-22.zip are ever removed).
  $old = @(Get-ChildItem $dest -Filter '*.zip' -File | Where-Object { $_.Name -match '^\d{4}-\d{2}-\d{2}\.zip$' } | Sort-Object Name -Descending | Select-Object -Skip 30)
  foreach ($o in $old) { Remove-Item $o.FullName -Force }

  # Logs older than 60 days go into a monthly zip in the backup folder, then leave logs\.
  $moved = 0
  $cut = (Get-Date).AddDays(-60).ToString('yyyy-MM-dd')
  foreach ($d in Get-ChildItem (Join-Path $Team 'logs') -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^\d{4}-\d{2}-\d{2}$' -and $_.Name -lt $cut }) {
    $lz = Join-Path $dest "logs-$($d.Name.Substring(0, 7)).zip"
    Compress-Archive -Path $d.FullName -DestinationPath $lz -Update
    if (Test-Path $lz) { Remove-Item $d.FullName -Recurse -Force; $moved++ }
  }
  Write-Log 'runner' "Backup saved: $zip ($size MB); removed $($old.Count) old backup(s); archived $moved old log folder(s)"
  Write-Audit 'backup' '' '' '' "$Today.zip" "$size MB, kept 30, $moved log folder(s) archived"
  Write-Host "Backup saved: $zip ($size MB). Old backups removed: $($old.Count). Old log folders archived: $moved."
} catch {
  Write-Log 'runner' "Backup failed: $_"
  Send-Alert "Webtricker AI: the daily backup failed: $($_.Exception.Message)" 'blocker'
  throw
}
