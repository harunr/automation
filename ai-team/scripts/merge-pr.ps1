# Merges one pull request that open-pr.ps1 opened, only when you press Merge in the app. Uses the GitHub CLI (gh).
# A repo that deploys from main (Vercel, Netlify) goes live after the merge; the app asks you first.
param([Parameter(Mandatory)][string]$Date, [Parameter(Mandatory)][string]$File)
. "$PSScriptRoot\lib.ps1"
Import-Env
function Say([string]$Text) { [Console]::Out.WriteLine($Text) }
if ($Date -notmatch '^\d{4}-\d{2}-\d{2}$' -or $File -notmatch '^[A-Za-z0-9._-]+\.json$') { Say 'STOPPED: bad draft reference'; exit 1 }
$sp = Join-Path $Team 'state\prs.json'
$st = $null; if (Test-Path $sp) { try { $st = Get-Content $sp -Raw -Encoding UTF8 | ConvertFrom-Json } catch {} }
$p = if ($st) { $st."$Date|$File" } else { $null }
if (-not $p -or -not [int]$p.number) { Say 'STOPPED: no open PR for this draft (open it first, or merge it on GitHub)'; exit 1 }
if (-not (Get-Command gh -ErrorAction SilentlyContinue)) { Say "STOPPED: GitHub CLI (gh) is not installed. Merge it on GitHub: $($p.url)"; exit 1 }
$repo = "$($p.repo)"; $n = [int]$p.number
if ($repo -notmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$') { Say 'STOPPED: bad repo'; exit 1 }
$info = & gh pr view $n -R $repo --json state,isDraft,mergeable 2>$null | ConvertFrom-Json
if (-not $info) { Say "STOPPED: could not read PR #$n on $repo"; exit 1 }
if ($info.state -ne 'OPEN') { Say "STOPPED: PR #$n is $($info.state)"; exit 1 }
if ($info.isDraft) { & gh pr ready $n -R $repo 2>&1 | Out-Null }
$out = & gh pr merge $n -R $repo --merge 2>&1
if ($LASTEXITCODE -ne 0) { Say "STOPPED: GitHub did not merge PR #${n}: $((@($out) | Select-Object -Last 1))"; Write-Audit 'pr_merge_failed' 'lead-developer' '' "$($p.project)" $File "$repo #$n"; exit 1 }
$p.merged = (Get-Date).ToString('s')
[IO.File]::WriteAllText($sp, ($st | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding $false))
Write-Audit 'pr_merge' 'lead-developer' '' "$($p.project)" $File "$repo #$n"
Say "DONE: merged PR #$n on $repo"
