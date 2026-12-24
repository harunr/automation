# Phone remote (Outcomora's Automation page). Needs OUTCOMORA_URL and AGENT_TOKEN in config\.env; without them it
# does nothing. The app runs it about every 5 minutes and the session runs run it after their work.
#  1. Sends today's to-do (titles, leads, sessions, status) and the day, week and month % to Outcomora.
#  2. Tells Outcomora how each to-do you sent from the phone is going (running, ready for review, done, failed).
#  3. Takes the to-dos and run-now asks you sent from the phone and puts them on today's to-do (source remote).
#     A remote item is only ever a lead's task that drafts: nothing here sends, posts or runs a script.
# Last line: REMOTE: {"on":..,"pulled":..,"run_now":[ids],"reported":..}
param([switch]$Quiet)
. "$PSScriptRoot\lib.ps1"
Import-Env
function Done([hashtable]$R) { [Console]::Out.WriteLine('REMOTE: ' + ($R | ConvertTo-Json -Compress -Depth 4)); exit 0 }
if (-not (Use-Outcomora)) { Done @{ on = $false; pulled = 0; run_now = @(); reported = 0 } }
$rules = Get-TodoRules
$res = @{ on = $true; pulled = 0; run_now = @(); reported = 0; error = '' }

# Phone "Run now" on a to-do item: which command asked for which item (status goes back to that command).
$runFile = Join-Path $Team 'state\remote-run-items.json'
$runMap = @{}
if (Test-Path $runFile) { try { (Get-Content $runFile -Raw -Encoding UTF8 | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $runMap[$_.Name] = "$($_.Value)" } } catch {} }

# 3 first, so what you sent shows in the list we send back.
try {
  $got = Invoke-Outcomora 'Get' '/api/agent/commands'
  $cmds = @($got.commands | Where-Object { $_ })
  if ($cmds.Count) {
    $lk = Enter-Lock 'todo' 1
    try {
      $t = Read-Todo
      if (-not $t) { & "$PSScriptRoot\todo-build.ps1" -Quiet; $t = Read-Todo }
      if (-not $t) { $t = [pscustomobject]@{ date = $Today; built = ''; items = @(); eod = $null; updated = '' } }
      $list = New-Object System.Collections.Generic.List[object]
      foreach ($i in @($t.items)) { if ($i) { $list.Add($i) } }
      $now = (Get-Date).ToString('HH:mm')
      $ses = if ($now -lt '12:00') { 'morning' } elseif ($now -lt '16:30') { 'midday' } else { 'evening' }
      foreach ($c in $cmds) {
        $cid = "$($c.id)"
        if ($cid -notmatch '^rc-[a-z0-9-]{4,40}$') { continue }
        # Run now on an item already on today's to-do (the phone's Next or Blocked list).
        if ("$($c.kind)" -eq 'run_item') {
          $iid = "$($c.item_id)"
          $it = if ($iid -match '^[a-z0-9-]{3,80}$') { @($list | Where-Object { "$($_.id)" -eq $iid })[0] } else { $null }
          if ($it -and @('pending', 'blocked') -contains "$($it.status)" -and "$($it.source)" -ne 'schedule' -and "$($it.target)" -ne '*') {
            $runMap[$cid] = $iid
            if ("$($it.status)" -eq 'blocked') { $it.status = 'pending' }
            $res.run_now += $iid; $res.pulled++
            Write-Audit 'remote_command' "$($it.lead)" '' '' '' "run now: $(Get-Short1 "$($it.title)" 120)"
          } else {
            try { Invoke-Outcomora 'Post' "/api/agent/commands/$cid/status" @{ status = 'failed'; note = 'Not waiting on today''s to-do any more.' } | Out-Null } catch {}
          }
          continue
        }
        if (@($list | Where-Object { "$($_.key)" -eq "remote|$cid" }).Count) { continue }
        $text = (Get-Short1 ("$($c.text)" -replace '[\r\n\t]+', ' ') 1000)
        $lead = if ("$($c.lead)" -match '^lead-[a-z-]{2,30}$' -and (Test-Path (Join-Path $Root ".claude\agents\$($c.lead).md"))) { "$($c.lead)" } else { 'lead-engineer' }
        $run = "$($c.kind)" -eq 'run'
        $task = "From Mosharaf's phone (Outcomora), $(if ($run) { 'run now' } else { "today's to-do" }): $text. Do the part you can as research, plans and drafts; every send, post, submit or merge comes to Mosharaf's Review first. Never pay, sign up or accept terms. If something only Mosharaf can do blocks it, say so in a NOTE: line. End with the DONE line."
        $list.Add([pscustomobject][ordered]@{ id = $cid; title = (Get-Short1 $text 160); detail = 'Sent from your phone'; lead = $lead; session = $ses
          priority = $(if ($run) { 'P1' } else { 'P2' }); status = 'pending'; source = 'remote'; key = "remote|$cid"; done_key = ''; task = (Get-Short1 $task 1500); target = ''
          at = ''; note = ''; drafts = 0; run_now = $run; updated = (Get-Date).ToString('s') })
        $res.pulled++
        if ($run) { $res.run_now += $cid }
        Write-Audit 'remote_command' $lead '' '' '' "$(if ($run) { 'run now' } else { 'to-do' }): $(Get-Short1 $text 120)"
      }
      $t.items = [object[]]$list.ToArray()
      Save-Todo $t
    } finally { Exit-Lock $lk }
  }
} catch { $res.error = "commands: $($_.Exception.Message)"; Write-Log 'remote' $res.error }

# 2. status of what you sent from the phone (only changes are sent)
$t = Read-Todo
$sentFile = Join-Path $Team 'state\remote-reported.json'
$sent = @{}
if (Test-Path $sentFile) { try { (Get-Content $sentFile -Raw -Encoding UTF8 | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $sent[$_.Name] = "$($_.Value)" } } catch {} }
if ($t) {
  $pairs = @()
  foreach ($i in @($t.items | Where-Object { $_ -and "$($_.key)" -like 'remote|*' })) { $pairs += ,@("$($i.key)".Substring(7), $i) }
  foreach ($k in @($runMap.Keys)) { $it = @($t.items | Where-Object { $_ -and "$($_.id)" -eq $runMap[$k] })[0]; if ($it) { $pairs += ,@($k, $it) } }
  foreach ($pr in $pairs) {
    $cid = $pr[0]; $i = $pr[1]
    $st = switch ("$($i.status)") { 'running' { 'running' } 'review' { 'review' } 'done' { 'done' } 'blocked' { 'failed' } default { '' } }
    if (-not $st -or $sent[$cid] -eq $st) { continue }
    try {
      Invoke-Outcomora 'Post' "/api/agent/commands/$cid/status" @{ status = $st; note = (Get-Short1 "$($i.note)" 300) } | Out-Null
      $sent[$cid] = $st; $res.reported++
    } catch { Write-Log 'remote' "status of $cid not sent: $($_.Exception.Message)" }
  }
  [IO.File]::WriteAllText($sentFile, ($sent | ConvertTo-Json -Depth 3), (New-Object System.Text.UTF8Encoding $false))
}
# Keep the last 50 run-now asks.
$keep = [ordered]@{}; foreach ($k in @($runMap.Keys | Select-Object -Last 50)) { $keep[$k] = $runMap[$k] }
[IO.File]::WriteAllText($runFile, ($keep | ConvertTo-Json -Depth 3), (New-Object System.Text.UTF8Encoding $false))

# 1. today's to-do and the %
function Get-DayCount([string]$Date) {
  $d = Read-Todo $Date
  if (-not $d) { return @(0, 0) }
  $all = @($d.items | Where-Object { $_ })
  return @(@($all | Where-Object { @('done', 'review') -contains "$($_.status)" }).Count, $all.Count)
}
try {
  $dayC = Get-DayCount $Today
  $wk = @(0, 0); $mo = @(0, 0)
  $now = Get-Date
  $monday = $now.Date.AddDays(-((([int]$now.DayOfWeek) + 6) % 7))
  for ($d = $now.Date.AddDays(1 - $now.Day); $d -le $now.Date; $d = $d.AddDays(1)) {
    $c = Get-DayCount $d.ToString('yyyy-MM-dd')
    $mo[0] += $c[0]; $mo[1] += $c[1]
  }
  for ($d = $monday; $d -le $now.Date; $d = $d.AddDays(1)) {
    $c = Get-DayCount $d.ToString('yyyy-MM-dd')
    $wk[0] += $c[0]; $wk[1] += $c[1]
  }
  $items = @()
  if ($t) {
    $items = @($t.items | Where-Object { $_ } | Select-Object -First 80 | ForEach-Object {
      [ordered]@{ id = "$($_.id)"; title = "$($_.title)"; lead = "$($_.lead)"; session = "$($_.session)"; priority = "$($_.priority)"; status = "$($_.status)"; source = "$($_.source)"; note = (Get-Short1 "$($_.note)" 200); detail = (Get-Short1 "$($_.detail)" 160); at = "$($_.at)" } })
  }
  Invoke-Outcomora 'Post' '/api/agent/todo' @{ date = $Today; items = $items; today = @{ done = $dayC[0]; total = $dayC[1] }; week = @{ done = $wk[0]; total = $wk[1] }; month = @{ done = $mo[0]; total = $mo[1] } } | Out-Null
} catch { $res.error = (@($res.error, "to-do: $($_.Exception.Message)") | Where-Object { $_ }) -join '; '; Write-Log 'remote' "to-do not sent: $($_.Exception.Message)" }
if (-not $Quiet -and $res.pulled) { [Console]::Out.WriteLine("Phone remote: $($res.pulled) new item(s) from your phone.") }
Done $res
