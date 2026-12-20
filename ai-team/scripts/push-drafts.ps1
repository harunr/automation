# Sends today's new drafts to the Outcomora approval queue, or to outbox\approvals.csv if Outcomora isn't set up.
. "$PSScriptRoot\lib.ps1"
Import-Env
Move-StrayDrafts
$dir = Join-Path $Team "outbox\drafts\$Today"
if (-not (Test-Path $dir)) { return }
$files = Get-ChildItem $dir -Filter *.json | Where-Object { -not (Test-Path ($_.FullName + '.pushed')) }
if (-not $files) { return }
$items = @()
foreach ($f in $files) {
  $d = Get-Content $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
  if ($d.to -and (Test-Suppressed $d.to)) { Write-Log 'push' "Suppressed, not queued: $($f.Name)"; New-Item ($f.FullName + '.pushed') | Out-Null; continue }
  $d | Add-Member -NotePropertyName source_file -NotePropertyValue $f.Name -Force
  $items += $d
}
if (Use-OutcomoraApprovals) {
  $r = Invoke-Outcomora 'Post' '/api/agent/drafts' @{ drafts = $items }
  Write-Log 'push' "Outcomora accepted $($r.created) new, $($r.duplicates) duplicates"
} else {
  $csv = Join-Path $Team 'outbox\approvals.csv'
  $rows = foreach ($d in $items) {
    [pscustomobject]@{ Id = [guid]::NewGuid().ToString().Substring(0,8); Date = $Today; Agent = $d.agent; Kind = $d.kind
      Channel = $d.channel; To = $d.to; Subject = $d.subject; Body = $d.body; Why = $d.why
      Flags = ($d.risk_flags -join ';'); Status = 'Pending'; File = $d.source_file }
  }
  $rows | Export-Csv $csv -NoTypeInformation -Append -Encoding UTF8
  Write-Log 'push' "Added $($rows.Count) rows to approvals.csv"
}
foreach ($f in $files) { if (-not (Test-Path ($f.FullName + '.pushed'))) { New-Item ($f.FullName + '.pushed') | Out-Null } }
