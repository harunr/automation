# Work in a repo on this PC from the app (night test J17): git, Shopify CLI and WP-CLI, allowlisted commands only.
# Steps:
#   branch  -Project p -Branch slug   new branch claude/<slug> from origin/<main>; needs a clean working tree
#   apply   -Project p -Date d -File f   copies an approved pull_request draft's files into that branch and commits
#   check   -Project p                 pre-merge check on the current claude/ branch: the project's checks (build,
#                                      tests), a clean tree, commits ahead of main, no conflict with main
#   merge   -Project p -Approved       merges the checked branch into main and pushes main (your Approve in the app)
#   deploy  -Project p -Approved       runs the project's deploy command from main (your Approve in the app)
# Projects and their commands are in config\repo-jobs.json. Nothing touches main, pushes main or deploys without
# -Approved, which only the app's Approve buttons pass, and merge needs a passing check of the same commit.
param(
  [Parameter(Mandatory)][ValidateSet('branch', 'apply', 'check', 'merge', 'deploy')][string]$Step,
  [Parameter(Mandatory)][string]$Project,
  [string]$Branch = '',
  [string]$Date = '',
  [string]$File = '',
  [switch]$Approved
)
. "$PSScriptRoot\lib.ps1"
Import-Env
function Say([string]$Text) { [Console]::Out.WriteLine($Text) }
function Stop-Run([string]$Why) { Say "STOPPED: $Why"; Write-Audit 'repo_stopped' 'lead-developer' '' $Project '' "$Step`: $Why"; exit 1 }

if ($Project -notmatch '^[a-z0-9][a-z0-9-]{0,40}$') { Stop-Run 'bad project name' }
$cfgPath = Join-Path $Team 'config\repo-jobs.json'
if (-not (Test-Path $cfgPath)) { Stop-Run 'config\repo-jobs.json is missing: copy repo-jobs.example.json to repo-jobs.json and set your repos' }
$cfg = Get-Content $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
$p = $cfg.projects.$Project
if (-not $p) { Stop-Run "no project '$Project' in config\repo-jobs.json" }
$repo = "$($p.path)"
if (-not $repo -or -not (Test-Path (Join-Path $repo '.git'))) { Stop-Run "$repo is not a git repo" }
$main = if ("$($p.main)" -match '^[A-Za-z0-9._/-]{1,60}$') { "$($p.main)" } else { 'main' }
$checkFile = Join-Path $Team "state\repo-checks\$Project.json"
# Written after an approved merge: main at that commit passed the pre-merge check, so Approve & deploy may run it.
$deployFile = Join-Path $Team "state\repo-checks\$Project.deploy.json"

# ---------- the allowlist ----------
# Program -> the first words it may start with. Anything else is refused before it runs. No shell, so ; | & > and
# $( ) are plain text, and an argument with them is refused anyway.
$Allow = @{
  'pnpm'     = @('install', 'build', 'test', 'lint', 'run', 'typecheck')
  'npm'      = @('ci', 'install', 'test', 'run')
  'yarn'     = @('install', 'build', 'test', 'lint', 'run')
  'shopify'  = @('theme check', 'theme push', 'theme publish', 'theme list', 'theme package')
  'wp'       = @('core verify-checksums', 'core version', 'plugin list', 'plugin verify-checksums', 'theme list', 'cache flush', 'rewrite flush', 'option get', 'db check')
  'composer' = @('install', 'validate', 'test', 'run-script')
  'php'      = @('artisan test', 'artisan route:list', 'artisan config:cache', 'artisan view:cache', 'vendor/bin/phpunit', '-l')
  'bash'     = @()   # a .sh script inside the repo, run with Git Bash
}
function Test-Allowed([object[]]$Cmd) {
  if (-not $Cmd -or $Cmd.Count -lt 1) { return 'empty command' }
  $exe = "$($Cmd[0])".ToLower()
  if (-not $Allow.ContainsKey($exe)) { return "$exe is not an allowed program" }
  $rest = @($Cmd | Select-Object -Skip 1 | ForEach-Object { "$_" })
  foreach ($a in $rest) { if ($a -match '[;&|<>`]|\$\(|\r|\n') { return "argument '$a' has a shell character" } }
  if ($exe -eq 'bash') {
    if (-not $rest.Count -or $rest[0] -notmatch '^[A-Za-z0-9._/-]+\.sh$' -or $rest[0] -match '\.\.') { return 'bash runs only a .sh script inside the repo' }
    if (-not (Test-Path (Join-Path $repo $rest[0]))) { return "$($rest[0]) is not in the repo" }
    return ''
  }
  $head = ($rest -join ' ')
  if (-not (@($Allow[$exe]) | Where-Object { $head -eq $_ -or $head.StartsWith("$_ ") })) { return "$exe $head is not on the allowlist" }
  # A Shopify theme goes up unpublished; making a theme live is its own Approve (theme publish runs only as deploy).
  if ($exe -eq 'shopify' -and $head.StartsWith('theme push') -and $head -notmatch '--unpublished|--development') { return 'shopify theme push needs --unpublished (or --development)' }
  return ''
}
function Invoke-Allowed([object[]]$Cmd, [string]$What) {
  $why = Test-Allowed $Cmd
  if ($why) { Stop-Run "$What refused: $why" }
  $exe = "$($Cmd[0])"
  if ($exe -eq 'bash') { $exe = if ($env:GIT_BASH -and (Test-Path $env:GIT_BASH)) { $env:GIT_BASH } else { 'C:\Program Files\Git\bin\bash.exe' } }
  $args2 = @($Cmd | Select-Object -Skip 1 | ForEach-Object { "$_" })
  Say "RUN: $($Cmd -join ' ')"
  # Windows PowerShell turns a program's stderr lines into errors; with 'Stop' (lib.ps1) the first one would end
  # the run. Here they are just output, and the exit code decides.
  $ErrorActionPreference = 'Continue'
  Push-Location $repo
  try {
    if ($p.env) { foreach ($e in $p.env.PSObject.Properties) { if ($e.Name -match '^[A-Z][A-Z0-9_]{1,60}$') { Set-Item -Path "env:$($e.Name)" -Value "$($e.Value)" } } }
    & $exe @args2 2>&1 | ForEach-Object { Say "  $_" }
    return $LASTEXITCODE
  } finally { Pop-Location }
}
# git runs by the full path of git.exe. A function named Git would call itself (PowerShell finds functions before
# programs, and names are not case sensitive), which was the K9 "call depth overflow" on 2 Jan 2027.
# It never waits on a prompt: no terminal prompt, no Git Credential Manager window, and a time limit per call.
$GitExe = (Get-Command git -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
$env:GIT_TERMINAL_PROMPT = '0'; $env:GCM_INTERACTIVE = 'never'
function ConvertTo-WinArg([string]$A) {
  if ($A -ne '' -and $A -notmatch '[\s"]') { return $A }
  $sb = New-Object System.Text.StringBuilder; [void]$sb.Append('"'); $bs = 0
  foreach ($ch in $A.ToCharArray()) {
    if ($ch -eq [char]92) { $bs++; continue }
    if ($ch -eq [char]34) { [void]$sb.Append(('\' * ($bs * 2 + 1)) + '"'); $bs = 0; continue }
    [void]$sb.Append(('\' * $bs) + $ch); $bs = 0
  }
  [void]$sb.Append(('\' * ($bs * 2)) + '"'); return $sb.ToString()
}
function Invoke-Git([string[]]$GitArgs, [int]$TimeoutSec = 90) {
  if (-not $GitExe) { Stop-Run 'git is not installed or not on PATH. Install Git for Windows, then open the app again.' }
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $GitExe
  $psi.Arguments = (@($GitArgs | ForEach-Object { ConvertTo-WinArg "$_" }) -join ' ')
  $psi.WorkingDirectory = $repo
  $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
  $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.RedirectStandardInput = $true
  $psi.EnvironmentVariables['GIT_TERMINAL_PROMPT'] = '0'; $psi.EnvironmentVariables['GCM_INTERACTIVE'] = 'never'
  $pr = [System.Diagnostics.Process]::Start($psi)
  $pr.StandardInput.Close()
  $so = $pr.StandardOutput.ReadToEndAsync(); $se = $pr.StandardError.ReadToEndAsync()
  if (-not $pr.WaitForExit($TimeoutSec * 1000)) {
    try { $pr.Kill() } catch {}
    return @{ code = 124; out = @("git $($GitArgs[0]) did not finish in $TimeoutSec seconds and was stopped") }
  }
  $pr.WaitForExit()
  $lines = @((("$($so.Result)" -split "`r?`n") + ("$($se.Result)" -split "`r?`n")) | Where-Object { "$_".Trim() })
  return @{ code = $pr.ExitCode; out = $lines }
}
# Why a fetch or push failed, in words he can act on. A missing GitHub sign-in shows up as a prompt git was not
# allowed to show, or as Git Credential Manager's "Value cannot be null".
function Get-GitWhy($R) {
  $all = (@($R.out) -join ' ')
  if ($all -match 'could not read (Username|Password)|terminal prompts disabled|Authentication failed|Value cannot be null|cannot prompt|Invalid username or password|credential|did not finish in') {
    return "git needs a GitHub sign-in on this PC. In PowerShell run: git credential-manager github login  (then press the button again). git said: $(@($R.out) | Select-Object -Last 1)"
  }
  return "$(@($R.out) | Select-Object -Last 1)"
}
function Get-Head { return ((Invoke-Git @('rev-parse', 'HEAD')).out | Select-Object -First 1) }
function Get-CurrentBranch { return ((Invoke-Git @('rev-parse', '--abbrev-ref', 'HEAD')).out | Select-Object -First 1) }
function Test-Clean { return -not @((Invoke-Git @('status', '--porcelain')).out | Where-Object { "$_".Trim() }).Count }

switch ($Step) {
  'branch' {
    if ($Branch -notmatch '^[a-z0-9][a-z0-9-]{1,50}$') { Stop-Run 'branch name: lower-case words joined by hyphens' }
    if (-not (Test-Clean)) { Stop-Run "$repo has changes that are not committed; commit or stash them first (nothing was changed)" }
    $f = Invoke-Git @('fetch', 'origin', $main) 120; if ($f.code) { Stop-Run "git fetch failed: $(Get-GitWhy $f)" }
    $b = Invoke-Git @('switch', '-c', "claude/$Branch", "origin/$main"); if ($b.code) { Stop-Run "could not make the branch: $($b.out | Select-Object -Last 1)" }
    Write-Audit 'repo_branch' 'lead-developer' '' $Project '' "claude/$Branch from origin/$main"
    Say "DONE: on the new branch claude/$Branch in $repo (from origin/$main). Nothing pushed."
  }
  'apply' {
    if ($Date -notmatch '^\d{4}-\d{2}-\d{2}$' -or $File -notmatch '^[A-Za-z0-9._-]+\.json$') { Stop-Run 'bad draft reference' }
    $cur = Get-CurrentBranch
    if ($cur -notlike 'claude/*') { Stop-Run "the repo is on $cur; make a claude/ branch first (step branch)" }
    $d = Get-Content (Join-Path $Team "outbox\drafts\$Date\$File") -Raw -Encoding UTF8 | ConvertFrom-Json
    if ("$($d.kind)" -ne 'pull_request') { Stop-Run 'only a pull_request draft can be applied' }
    $csv = Join-Path $Team 'outbox\approvals.csv'
    $row = @(Import-Csv $csv -Encoding UTF8) | Where-Object { $_.File -eq $File -and $_.Date -eq $Date } | Select-Object -Last 1
    if (-not $row -or $row.Status -ne 'Approved') { Stop-Run 'approve the draft in Review first' }
    $src = Join-Path $Team "..\$($d.code_dir)\files"
    if ("$($d.code_dir)" -notmatch '^ai-team\\outbox\\code\\[A-Za-z0-9._\\-]+$' -or -not (Test-Path $src)) { Stop-Run "the draft's code folder is missing ($($d.code_dir))" }
    $srcFull = (Resolve-Path $src).Path
    $n = 0
    foreach ($f in Get-ChildItem $srcFull -Recurse -File) {
      $rel = $f.FullName.Substring($srcFull.Length).TrimStart('\', '/')
      if ($rel -match '(^|[\\/])\.\.([\\/]|$)|^\.git([\\/]|$)') { Stop-Run "refused path $rel" }
      $to = Join-Path $repo $rel
      New-Item -ItemType Directory -Force (Split-Path $to) | Out-Null
      Copy-Item -LiteralPath $f.FullName -Destination $to -Force; $n++
    }
    foreach ($del in @($d.delete)) {
      $rel = "$del".Trim()
      if (-not $rel) { continue }
      if ($rel -match '(^|[\\/])\.\.([\\/]|$)|^[A-Za-z]:|^[\\/]|^\.git') { Stop-Run "refused delete path $rel" }
      $g = Invoke-Git @('rm', '-q', '--', $rel); if ($g.code) { Say "  not deleted (not in git): $rel" }
    }
    $a = Invoke-Git @('add', '-A'); if ($a.code) { Stop-Run 'git add failed' }
    $msg = (Get-Short1 "$($d.subject)" 70); if (-not $msg) { $msg = 'Changes from the AI team' }
    $c = Invoke-Git @('commit', '-q', '-m', $msg, '-m', "From draft $Date $File, approved in the Webtricker AI team app."); if ($c.code) { Stop-Run "git commit failed: $($c.out | Select-Object -Last 1)" }
    Write-Audit 'repo_apply' 'lead-developer' '' $Project $File "$n file(s) on $cur"
    Say "DONE: $n file(s) from the draft committed on $cur. Next: Run pre-merge check."
  }
  'check' {
    $cur = Get-CurrentBranch
    if ($cur -notlike 'claude/*') { Stop-Run "the repo is on $cur; the check runs on a claude/ branch" }
    $results = New-Object System.Collections.Generic.List[object]
    $f = Invoke-Git @('fetch', 'origin', $main) 120; if ($f.code) { Stop-Run "git fetch failed: $(Get-GitWhy $f)" }
    $ahead = [int](((Invoke-Git @('rev-list', '--count', "origin/$main..HEAD")).out | Select-Object -First 1) -as [int])
    $results.Add([pscustomobject]@{ name = "commits ahead of $main"; ok = ($ahead -gt 0); note = "$ahead" })
    $mt = Invoke-Git @('merge-tree', '--write-tree', "origin/$main", 'HEAD')
    $results.Add([pscustomobject]@{ name = "merges into $main without a conflict"; ok = ($mt.code -eq 0); note = $(if ($mt.code) { 'conflict (or git older than 2.38)' } else { 'ok' }) })
    foreach ($cmd in @($p.checks)) {
      $c = @($cmd)
      $code = Invoke-Allowed $c 'check'
      $results.Add([pscustomobject]@{ name = ($c -join ' '); ok = ($code -eq 0); note = "exit $code" })
    }
    $results.Add([pscustomobject]@{ name = 'working tree clean after the checks'; ok = (Test-Clean); note = '' })
    $ok = -not @($results | Where-Object { -not $_.ok }).Count
    $state = [ordered]@{ project = $Project; branch = $cur; sha = (Get-Head); ok = $ok; at = (Get-Date).ToString('s'); results = $results }
    New-Item -ItemType Directory -Force (Split-Path $checkFile) | Out-Null
    [IO.File]::WriteAllText($checkFile, ($state | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding $false))
    foreach ($r in $results) { Say ("{0} {1}: {2}" -f $(if ($r.ok) { 'PASS' } else { 'FAIL' }), $r.name, $r.note) }
    Write-Audit 'repo_check' 'lead-developer' '' $Project '' "$cur $(if ($ok) { 'passed' } else { 'failed' })"
    if ($ok) { Say "READY: $cur passed the pre-merge check. Approve & merge in the app merges it into $main." } else { Say "NOT READY: fix what failed, then run the check again."; exit 1 }
  }
  'merge' {
    if (-not $Approved) { Stop-Run 'merge runs only from the Approve & merge button' }
    if (-not (Test-Path $checkFile)) { Stop-Run 'no pre-merge check yet' }
    $ck = Get-Content $checkFile -Raw -Encoding UTF8 | ConvertFrom-Json
    $cur = Get-CurrentBranch
    if (-not $ck.ok) { Stop-Run 'the last pre-merge check failed' }
    if ("$($ck.branch)" -ne $cur -or "$($ck.sha)" -ne (Get-Head)) { Stop-Run 'the branch changed after the check; run the check again' }
    if (((Get-Date) - [datetime]"$($ck.at)").TotalHours -gt 24) { Stop-Run 'the check is over 24 hours old; run it again' }
    if (-not (Test-Clean)) { Stop-Run 'the working tree has changes' }
    $s = Invoke-Git @('push', '-u', 'origin', $cur) 180; if ($s.code) { Stop-Run "could not push $cur`: $(Get-GitWhy $s)" }
    $s = Invoke-Git @('switch', $main); if ($s.code) { Stop-Run "could not switch to $main" }
    $s = Invoke-Git @('pull', '--ff-only', 'origin', $main) 120; if ($s.code) { Stop-Run "$main could not fast-forward; nothing merged. $(Get-GitWhy $s)" }
    $s = Invoke-Git @('merge', '--no-ff', '-m', "Merge $cur (approved in the Webtricker AI team app)", $cur)
    if ($s.code) { Invoke-Git @('merge', '--abort') | Out-Null; Stop-Run "merge stopped (conflict?); $main is as it was" }
    $s = Invoke-Git @('push', 'origin', $main) 180; if ($s.code) { Stop-Run "merged here but could not push $main`: $(Get-GitWhy $s)" }
    Write-Audit 'repo_merge' 'lead-developer' '' $Project '' "$cur into $main after your Approve"
    Remove-Item $checkFile -Force -ErrorAction SilentlyContinue
    $dep = [ordered]@{ project = $Project; branch = $cur; sha = (Get-Head); ok = $true; at = (Get-Date).ToString('s') }
    [IO.File]::WriteAllText($deployFile, ($dep | ConvertTo-Json -Depth 3), (New-Object System.Text.UTF8Encoding $false))
    Say "DONE: $cur merged into $main and pushed. Deploy is a separate Approve."
  }
  'deploy' {
    if (-not $Approved) { Stop-Run 'deploy runs only from the Approve & deploy button' }
    if (-not $p.deploy) { Stop-Run 'this project has no deploy command in config\repo-jobs.json' }
    # Only a main that came from an approved merge after a passing pre-merge check (night test, 2 Jan 2027).
    if (-not (Test-Path $deployFile)) { Stop-Run 'nothing to deploy yet: deploy runs after Approve & merge of a checked branch' }
    $dk = Get-Content $deployFile -Raw -Encoding UTF8 | ConvertFrom-Json
    $cur = Get-CurrentBranch
    if ($cur -ne $main) { Stop-Run "the repo is on $cur; deploy runs from $main" }
    if ("$($dk.sha)" -ne (Get-Head)) { Stop-Run "$main changed after the approved merge; run a new branch, check and merge first" }
    $f = Invoke-Git @('fetch', 'origin', $main) 120; if ($f.code) { Stop-Run "git fetch failed: $(Get-GitWhy $f)" }
    $behind = ((Invoke-Git @('rev-list', '--count', "HEAD..origin/$main")).out | Select-Object -First 1)
    $aheadN = ((Invoke-Git @('rev-list', '--count', "origin/$main..HEAD")).out | Select-Object -First 1)
    if ("$behind" -ne '0' -or "$aheadN" -ne '0') { Stop-Run "$main here is not the same as origin/$main; pull or push first" }
    $code = Invoke-Allowed @($p.deploy) 'deploy'
    Write-Audit 'repo_deploy' 'lead-developer' '' $Project '' "exit $code after your Approve"
    if ($code -eq 0) { Remove-Item $deployFile -Force -ErrorAction SilentlyContinue; Say "DONE: deployed $Project from $main." } else { Say "FAILED: the deploy command ended with exit $code."; exit 1 }
  }
}
