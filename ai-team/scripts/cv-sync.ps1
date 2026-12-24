# Copies your base CVs (the PDF and Word files directly in JOB_CV_DIR, like D:\cv) into ai-team\state\cv\base, which
# git ignores, so the leads can read them. Generated CVs (JOB_CV_DIR\generated) are not copied. Reads only JOB_CV_DIR.
. "$PSScriptRoot\lib.ps1"
Import-Env
$dir = Get-CvDir
if (-not $dir) { Write-Host 'JOB_CV_DIR is not set in config\.env (or the folder is not there). Nothing to copy.'; exit 0 }
$dest = Join-Path $Team 'state\cv\base'
New-Item -ItemType Directory -Force $dest | Out-Null
$keep = @{}
$n = 0
foreach ($f in Get-ChildItem -LiteralPath $dir -File | Where-Object { Test-CvFile $_ }) {
  $safe = ($f.Name -replace '[^A-Za-z0-9._() -]', '_')
  $keep[$safe] = $true
  $to = Join-Path $dest $safe
  if (-not (Test-Path -LiteralPath $to) -or (Get-Item -LiteralPath $to).LastWriteTime -lt $f.LastWriteTime) { Copy-Item -LiteralPath $f.FullName $to -Force; $n++ }
}
foreach ($old in Get-ChildItem -LiteralPath $dest -File) { if (-not $keep.ContainsKey($old.Name)) { Remove-Item -LiteralPath $old.FullName -Force } }
$facts = Join-Path $Team 'state\memory\cv-facts.md'
$newest = @(Get-ChildItem -LiteralPath $dest -File | Sort-Object LastWriteTime -Descending)[0]
$stale = (-not (Test-Path $facts)) -or ($newest -and (Get-Item $facts).LastWriteTime -lt $newest.LastWriteTime)
Write-Host "Base CVs: $($keep.Count) in $dir ($n copied or updated)."
if ($stale) { Write-Host 'cv-facts.md is missing or older than your CVs: the next job run writes it first, for you to check once.' }
