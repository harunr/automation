# Builds the desktop app from the newest main and keeps each good build, so you can go back to one in a minute
# (rollback.ps1). Run it yourself in PowerShell; it takes a few minutes.
#   1. git pull on main (stops if you have changed files in the folder, so nothing of yours is overwritten)
#   2. npx tauri build in ai-team\desktop
#   3. on success: copies the installer to <the folder above D:\automation>\automation-releases\<date>-<commit>\ and
#      tags that commit on this PC only (app-<date>-<commit>; never pushed). The newest 5 builds are kept.
# It does not install: run the installer it prints, as you do today.
param([switch]$NoPull)
. "$PSScriptRoot\lib.ps1"
function Say([string]$t) { [Console]::Out.WriteLine($t) }
Set-Location $Root
$dirty = @(git status --porcelain --untracked-files=no 2>$null)
if (-not $NoPull) {
  if ($dirty.Count) { Say "You have changed files in $Root ($($dirty.Count)). Commit or undo them first, then run this again:"; $dirty | Select-Object -First 10 | ForEach-Object { Say "  $_" }; exit 1 }
  $b = (git rev-parse --abbrev-ref HEAD 2>$null)
  if ($b -ne 'main') { Say "This folder is on $b, not main. Go back first: git switch main"; exit 1 }
  git pull --ff-only
  if ($LASTEXITCODE -ne 0) { Say 'git pull failed: see the lines above.'; exit 1 }
}
# Check the scripts as Windows PowerShell 5.1 reads them, in a fresh PowerShell (this one loaded the old lib.ps1),
# before spending minutes on a build (2 Jan 2027, after the 2f23a37 break).
$ps = [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
foreach ($t in 'test-scripts.ps1', 'test-gate.ps1') {
  & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot $t)
  if ($LASTEXITCODE -ne 0) { Say "$t found a problem (lines above), so nothing was built. Your installed app is unchanged."; exit 1 }
}
$sha = (git rev-parse --short HEAD).Trim()
Set-Location (Join-Path $Team 'desktop')
Say "Building the app at commit $sha ..."
npx tauri build
if ($LASTEXITCODE -ne 0) { Say 'The build failed: nothing was saved. Your installed app is unchanged.'; exit 1 }
$inst = Get-ChildItem (Join-Path $Team 'desktop\src-tauri\target\release\bundle\nsis') -Filter *.exe -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
if (-not $inst) { Say 'Built, but no installer was found in src-tauri\target\release\bundle\nsis.'; exit 1 }
$name = (Get-Date).ToString('yyyy-MM-dd-HHmm') + "-$sha"
$rel = Join-Path (Split-Path $Root -Parent) 'automation-releases'
$dest = Join-Path $rel $name
New-Item -ItemType Directory -Force $dest | Out-Null
Copy-Item $inst.FullName (Join-Path $dest $inst.Name)
Set-Content -Path (Join-Path $dest 'commit.txt') -Value $sha -Encoding ASCII
Set-Location $Root
git tag -f "app-$name" $sha | Out-Null
# Keep the newest 5 builds (folders and their local tags).
$all = @(Get-ChildItem $rel -Directory | Where-Object { $_.Name -match '^\d{4}-\d{2}-\d{2}-\d{4}-[0-9a-f]{7,}$' } | Sort-Object Name -Descending)
foreach ($old in @($all | Select-Object -Skip 5)) { Remove-Item $old.FullName -Recurse -Force; git tag -d "app-$($old.Name)" 2>$null | Out-Null }
Write-Audit 'app_built' '' '' '' $inst.Name "build $name kept in automation-releases"
Say "Done. Installer: $(Join-Path $dest $inst.Name)"
Say 'Run it to install. To go back to an earlier build later: rollback.ps1 (it lists them).'
