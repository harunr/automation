# Restart recovery. The desktop app runs this each time it opens (and it opens at Windows sign-in when
# "Start with Windows" is on). It never reruns a job that made drafts or pushed to a site.
# 1. Jobs in state\jobs\ still marked running whose process is gone become "interrupted".
# 2. An interrupted job that made nothing is run once more (unless Pause all is on or today is a day off).
# 3. After a PC restart: one Telegram alert with what was cut off and what was started again.
# Missed scheduled runs need nothing here: Task Scheduler starts them by itself (StartWhenAvailable).
param([switch]$NoRetry)
. "$PSScriptRoot\lib.ps1"
try { Import-Env } catch { Write-Host "No config\.env yet: $($_.Exception.Message)"; exit 0 }

$dir = Join-Path $Team 'state\jobs'
New-Item -ItemType Directory -Force $dir | Out-Null
$interrupted = @(); $retried = @()
foreach ($f in Get-ChildItem $dir -Filter *.json -File -ErrorAction SilentlyContinue) {
  try { $j = Get-Content $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { continue }
  if ($j.status -ne 'running') { continue }
  $alive = $false
  if ($j.pid) {
    $p = Get-Process -Id ([int]$j.pid) -ErrorAction SilentlyContinue
    # Same process only if it is PowerShell and started before the job did (a reused id after restart is not).
    if ($p -and $p.ProcessName -match 'powershell|pwsh') { try { $alive = ($p.StartTime -le ([datetime]$j.started).AddMinutes(1)) } catch { $alive = $true } }
  }
  if ($alive) { continue }
  # Drafts made by this job (files newer than its start in today's or its start day's draft folder).
  $made = 0
  try {
    $since = [datetime]$j.started
    $made = @(Get-ChildItem (Join-Path $Team 'outbox\drafts') -Recurse -Filter *.json -File -ErrorAction SilentlyContinue |
      Where-Object { $_.CreationTime -ge $since -and $_.CreationTime -le ([datetime]$j.updated).AddMinutes(30) }).Count
  } catch {}
  Save-JobState $j.id @{ status = 'interrupted'; drafts = [Math]::Max([int]$j.drafts, $made); ended = (Get-Date).ToString('s') }
  Write-Audit 'run_interrupted' "$($j.agent)" '' "$($j.target)" '' "process gone; drafts $made"
  Write-Log 'runner' "Job $($j.id) ($($j.agent)) was cut off; marked interrupted"
  $interrupted += "$($j.agent)$(if ($j.target) { " on $($j.target)" })"
  $canRetry = (-not $NoRetry) -and ($made -eq 0) -and ([int]$j.attempt -lt 2) -and $j.task -and (-not (Test-PausedAll)) -and (-not (Test-DayOff))
  if ($canRetry) {
    $newId = "$($j.id)-r2"
    if ($newId.Length -gt 40) { $newId = $newId.Substring($newId.Length - 40) }
    $args2 = @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', (Join-Path $PSScriptRoot 'run-agent.ps1'),
      '-Agent', "$($j.agent)", '-Task', ("$($j.task)" -replace '"', "'" -replace '[\r\n]+', ' '))
    if ($j.target) { $args2 += @('-Target', "$($j.target)") }
    $env:WT_JOB_ID = $newId; $env:WT_JOB_ATTEMPT = '2'; $env:WT_FROM_APP = ''
    Start-Process -FilePath 'powershell.exe' -ArgumentList ($args2 | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -WindowStyle Hidden
    $env:WT_JOB_ID = ''; $env:WT_JOB_ATTEMPT = ''
    Save-JobState $j.id @{ retried_as = $newId }
    Write-Audit 'run_retried' "$($j.agent)" '' "$($j.target)" '' "as $newId"
    $retried += "$($j.agent)"
  }
}

# Keep 14 days of finished job files.
Get-ChildItem $dir -Filter *.json -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-14) } |
  ForEach-Object { try { $j = Get-Content $_.FullName -Raw | ConvertFrom-Json; if ($j.status -ne 'running') { Remove-Item $_.FullName -Force } } catch {} }

# PC restarted since the last check?
$bootFile = Join-Path $Team 'state\last-boot.txt'
$boot = ''
try { $boot = (Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).LastBootUpTime.ToString('s') } catch {}
$lastBoot = if (Test-Path $bootFile) { (Get-Content $bootFile -Raw).Trim() } else { '' }
if ($boot -and $boot -ne $lastBoot) {
  Set-Content -Path $bootFile -Value $boot -Encoding ASCII
  if ($lastBoot -and ($interrupted.Count -or $retried.Count)) {
    $t = "Webtricker AI: PC restarted at $(([datetime]$boot).ToString('HH:mm, d MMM')). Cut off: $(if ($interrupted.Count) { $interrupted -join ', ' } else { 'nothing' }). Started again: $(if ($retried.Count) { $retried -join ', ' } else { 'nothing' }). Missed scheduled runs start by themselves."
    Send-Alert $t 'restart'
  }
  Write-Audit 'pc_restart' '' '' '' '' "boot $boot"
}
Send-HeldAlerts
Write-Host "Recovery check done. Interrupted: $($interrupted.Count). Started again: $($retried.Count)."
