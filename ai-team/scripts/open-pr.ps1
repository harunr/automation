# Opens a draft pull request from one APPROVED pull_request draft (lead-developer). The app runs it only when you
# press Open the PR. It copies the draft's files into a fresh branch claude/<slug> made from origin/main, in a
# separate worktree (your own working folder is not touched), commits, pushes that branch and opens a DRAFT PR with
# the GitHub CLI (gh). It never pushes to main, never merges and never deploys. Result: state\prs.json.
param([Parameter(Mandatory)][string]$Date, [Parameter(Mandatory)][string]$File)
. "$PSScriptRoot\lib.ps1"
Import-Env
function Say([string]$Text) { [Console]::Out.WriteLine($Text) }
$script:pj = ''
function Stop-Pr([string]$Why) { Say "STOPPED: $Why"; Write-Audit 'pr_blocked' 'lead-developer' '' $script:pj $File $Why; exit 1 }
function Invoke-Git([string]$Dir, [string[]]$GitArgs) {
  $out = & git -C $Dir @GitArgs 2>&1
  if ($LASTEXITCODE -ne 0) { throw "git $($GitArgs[0]) failed: $((@($out) | Select-Object -Last 3) -join ' ')" }
  return $out
}
if ($Date -notmatch '^\d{4}-\d{2}-\d{2}$' -or $File -notmatch '^[A-Za-z0-9._-]+\.json$') { Stop-Pr 'bad draft reference' }
$csv = Join-Path $Team 'outbox\approvals.csv'
$row = if (Test-Path $csv) { @(Import-Csv $csv -Encoding UTF8 | Where-Object { $_.File -eq $File -and $_.Date -eq $Date })[0] } else { $null }
if (-not $row -or $row.Status -ne 'Approved') { Stop-Pr 'approve the draft in Review first' }
$df = Join-Path $Team "outbox\drafts\$Date\$File"
try { $d = Get-Content $df -Raw -Encoding UTF8 | ConvertFrom-Json } catch { Stop-Pr 'the draft file is missing or not valid JSON' }
if ("$($d.kind)" -ne 'pull_request') { Stop-Pr 'not a pull_request draft' }
$script:pj = "$($d.target)"
$prj = $null; $all = Get-Projects; if ($all -and $script:pj -match '^[a-z0-9][a-z0-9-]{0,40}$') { $prj = $all.($script:pj) }
if (-not $prj) { Stop-Pr "project '$($script:pj)' is not on the Projects tab" }
$repo = "$($prj.repo)"; $rp = "$($prj.repo_path)"
if ($repo -notmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$') { Stop-Pr 'set the GitHub repo (owner/name) under Project details' }
if (-not $rp -or -not (Test-Path (Join-Path $rp '.git'))) { Stop-Pr 'set the local folder of the repo under Project details (a git clone on this PC)' }
$branch = "$($d.branch)"
if ($branch -notmatch '^claude/[a-z0-9][a-z0-9-]{1,60}$') { Stop-Pr 'the draft branch must look like claude/<slug>' }
$codeDir = Join-Path $Root "$($d.code_dir)"
$codeRoot = [IO.Path]::GetFullPath((Join-Path $Team 'outbox\code'))
$codeFull = [IO.Path]::GetFullPath($codeDir)
if (-not $codeFull.StartsWith($codeRoot, [StringComparison]::OrdinalIgnoreCase) -or -not (Test-Path (Join-Path $codeFull 'files'))) { Stop-Pr 'code_dir must be a folder under ai-team\outbox\code with a files folder' }
$bad = '(^|[\\/])\.\.([\\/]|$)|^[\\/]|:|(^|[\\/])\.git([\\/]|$)|(^|[\\/])\.env|\.pem$|\.key$|(^|[\\/])id_rsa'
$files = @($d.files | ForEach-Object { "$_" } | Where-Object { $_ })
$dels = @($d.delete | ForEach-Object { "$_" } | Where-Object { $_ })
if (-not $files.Count -and -not $dels.Count) { Stop-Pr 'the draft lists no files' }
foreach ($f in $files + $dels) { if ($f -match $bad -or $f.Length -gt 200) { Stop-Pr "refused path $f (outside the repo, .git, or a secrets file)" } }
foreach ($f in $files) { if (-not (Test-Path -LiteralPath (Join-Path $codeFull "files\$f"))) { Stop-Pr "missing file in the draft folder: $f" } }
if (-not (Get-Command git -ErrorAction SilentlyContinue)) { Stop-Pr 'git is not installed on this PC' }
$wt = Join-Path $Team "state\worktrees\$($script:pj)-$(($branch -replace '^claude/', ''))"
$lk = Enter-Lock "pr-$($script:pj)" 5
try {
  Say "PHASE: preparing $branch in $repo"
  Invoke-Git $rp @('fetch', '-q', 'origin', 'main') | Out-Null
  if (Test-Path $wt) { & git -C $rp worktree remove --force $wt 2>&1 | Out-Null; Remove-Item -Recurse -Force $wt -ErrorAction SilentlyContinue }
  # Same branch again (review fixes): build on the pushed branch; otherwise start from origin/main.
  & git -C $rp fetch -q origin $branch 2>&1 | Out-Null
  $base = if ($LASTEXITCODE -eq 0) { "origin/$branch" } else { 'origin/main' }
  Invoke-Git $rp @('worktree', 'add', '-q', '-B', $branch, $wt, $base) | Out-Null
  foreach ($f in $files) {
    $dst = Join-Path $wt $f
    New-Item -ItemType Directory -Force (Split-Path $dst) | Out-Null
    Copy-Item -LiteralPath (Join-Path $codeFull "files\$f") -Destination $dst -Force
  }
  foreach ($f in $dels) { if (Test-Path -LiteralPath (Join-Path $wt $f)) { Invoke-Git $wt @('rm', '-q', '--', $f) | Out-Null } }
  Invoke-Git $wt @('add', '-A') | Out-Null
  & git -C $wt diff --cached --quiet
  if ($LASTEXITCODE -eq 0) { Stop-Pr 'the files are the same as the branch already has; nothing to commit' }
  $msg = Join-Path $wt '.git-pr-message.txt'
  [IO.File]::WriteAllText($msg, "$($d.subject)`n`n$($d.body)`n", (New-Object System.Text.UTF8Encoding $false))
  Invoke-Git $wt @('commit', '-q', '-F', $msg) | Out-Null
  Remove-Item $msg -Force -ErrorAction SilentlyContinue
  Say "PHASE: pushing $branch"
  Invoke-Git $wt @('push', '-q', '-u', 'origin', $branch) | Out-Null
  $url = "https://github.com/$repo/compare/main...$($branch)?expand=1"; $num = 0
  if (Get-Command gh -ErrorAction SilentlyContinue) {
    $existing = & gh pr list -R $repo --head $branch --state open --json number,url 2>$null | ConvertFrom-Json
    if ($existing -and @($existing).Count) { $num = [int]@($existing)[0].number; $url = "$(@($existing)[0].url)"; Say "Pushed to the open PR #$num." }
    else {
      $bf = Join-Path $Team "state\worktrees\pr-body-$($script:pj).md"
      [IO.File]::WriteAllText($bf, "$($d.body)`n`nChecks to run: $(@($d.checks) -join '; ')`n", (New-Object System.Text.UTF8Encoding $false))
      $out = & gh pr create -R $repo --draft --base main --head $branch --title "$($d.subject)" --body-file $bf 2>&1
      Remove-Item $bf -Force -ErrorAction SilentlyContinue
      if ($LASTEXITCODE -eq 0 -and "$out" -match '/pull/(\d+)') { $num = [int]$Matches[1]; $url = (@($out) | Where-Object { "$_" -match '^https://' } | Select-Object -Last 1) }
      else { Say "gh could not open the PR ($((@($out) | Select-Object -Last 1))). The branch is pushed: open the PR from the link." }
    }
  } else { Say 'GitHub CLI (gh) is not installed or not signed in: the branch is pushed; open the PR from the link.' }
  $sp = Join-Path $Team 'state\prs.json'
  $st = [ordered]@{}
  if (Test-Path $sp) { try { (Get-Content $sp -Raw -Encoding UTF8 | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $st[$_.Name] = $_.Value } } catch {} }
  $st["$Date|$File"] = [ordered]@{ project = $script:pj; repo = $repo; branch = $branch; number = $num; url = "$url"; opened = (Get-Date).ToString('s'); merged = '' }
  [IO.File]::WriteAllText($sp, ($st | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding $false))
  Write-Audit 'pr_open' 'lead-developer' '' $script:pj $File "$repo $branch $(if ($num) { "#$num" } else { 'branch only' })"
  Say "DONE: $(if ($num) { "draft PR #$num" } else { 'branch pushed' }) $url"
} catch { Stop-Pr "$($_.Exception.Message)" }
finally {
  if (Test-Path $wt) { & git -C $rp worktree remove --force $wt 2>&1 | Out-Null }
  Exit-Lock $lk
}
