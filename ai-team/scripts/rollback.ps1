# Goes back to an earlier good build of the app (one that build-app.ps1 kept), when a new build misbehaves.
#   no arguments      lists the kept builds, newest first
#   -To <name>        puts the code (scripts, agents) back to that build's commit and starts that build's installer
#   -Latest           back to the newest main (git switch main; git pull), then build-app.ps1 for a new build
# Your data (config, state, outbox, logs) is not touched. Stops if you have changed files in the folder.
param([string]$To = '', [switch]$Latest)
. "$PSScriptRoot\lib.ps1"
function Say([string]$t) { [Console]::Out.WriteLine($t) }
Set-Location $Root
$rel = Join-Path (Split-Path $Root -Parent) 'automation-releases'
$builds = @(if (Test-Path $rel) { Get-ChildItem $rel -Directory | Where-Object { $_.Name -match '^\d{4}-\d{2}-\d{2}-\d{4}-[0-9a-f]{7,}$' } | Sort-Object Name -Descending })
if ($Latest) {
  git switch main; if ($LASTEXITCODE -ne 0) { Say 'Could not switch to main: see the lines above.'; exit 1 }
  git pull --ff-only
  Say 'Back on the newest main. Build it with build-app.ps1 when you want the newest app.'
  exit 0
}
if (-not $To) {
  if (-not $builds.Count) { Say "No kept builds yet in $rel. build-app.ps1 keeps one each time it builds."; exit 0 }
  $cur = (git rev-parse --short HEAD).Trim()
  Say 'Kept builds (newest first):'
  foreach ($b in $builds) { $c = ($b.Name -split '-')[-1]; Say ("  {0}{1}" -f $b.Name, $(if ($cur -like "$c*" -or $c -like "$cur*") { '   <- the code is at this one now' } else { '' })) }
  Say 'Go back to one: rollback.ps1 -To <name>'
  exit 0
}
$b = $builds | Where-Object { $_.Name -eq $To } | Select-Object -First 1
if (-not $b) { Say "No kept build named $To. Run rollback.ps1 to list them."; exit 1 }
$dirty = @(git status --porcelain --untracked-files=no 2>$null)
if ($dirty.Count) { Say "You have changed files in $Root ($($dirty.Count)). Commit or undo them first:"; $dirty | Select-Object -First 10 | ForEach-Object { Say "  $_" }; exit 1 }
$sha = (Get-Content (Join-Path $b.FullName 'commit.txt') -Raw).Trim()
if ($sha -notmatch '^[0-9a-f]{7,40}$') { Say 'That build has no valid commit.txt.'; exit 1 }
git checkout --detach $sha
if ($LASTEXITCODE -ne 0) { Say 'Could not put the code back: see the lines above.'; exit 1 }
$inst = Get-ChildItem $b.FullName -Filter *.exe | Select-Object -First 1
Write-Audit 'app_rollback' '' '' '' "$($b.Name)" "code at $sha"
Say "The code is back at $sha (build $($b.Name)). To come back to the newest later: cd $Root; git switch main; git pull (an older build may not have rollback.ps1 yet)."
if ($inst) { Say "Starting its installer: $($inst.Name)"; Start-Process $inst.FullName } else { Say 'No installer in that folder: build it with build-app.ps1 -NoPull.' }
