# End of day (the night run calls it last): saves the summary into today's to-do (done, still open, blocked, in
# Review, and each blocker) and carries open P1 work to tomorrow's to-do. Sends nothing.
. "$PSScriptRoot\lib.ps1"
Import-Env
function Say([string]$Text) { [Console]::Out.WriteLine($Text) }
$rules = Get-TodoRules
$lk = Enter-Lock 'todo' 1
try {
  $t = Read-Todo
  if (-not $t) { Say 'No to-do today, so no end-of-day summary.'; exit 0 }
  $all = @($t.items | Where-Object { $_ })
  $done = @($all | Where-Object { $_.status -eq 'done' }).Count
  $review = @($all | Where-Object { $_.status -eq 'review' }).Count
  $blocked = @($all | Where-Object { $_.status -eq 'blocked' })
  $open = @($all | Where-Object { @('pending', 'running') -contains $_.status }).Count
  $eod = [ordered]@{ saved = (Get-Date).ToString('s'); done = $done; review = $review; open = $open; blocked = $blocked.Count; total = $all.Count
    blockers = [object[]]@($blocked | ForEach-Object { [ordered]@{ id = $_.id; title = $_.title; lead = $_.lead; note = $_.note } }) }
  Set-TodoField $t 'eod' ([pscustomobject]$eod)
  Save-Todo $t
  # Carry open P1 work (not done, not in Review) to tomorrow.
  $carryP = @($rules.carry_priorities); if (-not $carryP.Count) { $carryP = @('P1') }
  $carry = @($all | Where-Object { $carryP -contains "$($_.priority)" -and @('pending', 'running', 'blocked') -contains $_.status -and "$($_.source)" -ne 'schedule' })
  $tomorrow = (Get-Date).AddDays(1).ToString('yyyy-MM-dd')
  if ($carry.Count) {
    $n = Read-Todo $tomorrow
    if (-not $n) { $n = [pscustomobject]@{ date = $tomorrow; built = ''; items = @(); eod = $null; updated = '' } }
    $list = New-Object System.Collections.Generic.List[object]
    foreach ($i in @($n.items)) { if ($i) { $list.Add($i) } }
    $ids = @{}; foreach ($i in $list) { $ids["$($i.id)"] = 1 }
    foreach ($c in $carry) {
      if ($ids.ContainsKey("$($c.id)")) { continue }
      $list.Add([pscustomobject][ordered]@{ id = "$($c.id)"; title = "$($c.title)"; detail = "$($c.detail)"; lead = "$($c.lead)"; session = "$($c.session)"; priority = "$($c.priority)"
        status = 'pending'; source = 'carry'; key = "$($c.key)"; done_key = "$($c.done_key)"; task = "$($c.task)"; target = "$($c.target)"; at = ''; note = "Carried from $Today$(if ($c.note) { ': ' + $c.note })"; drafts = 0; updated = (Get-Date).ToString('s') })
    }
    $n.items = [object[]]$list.ToArray()
    Save-Todo $n $tomorrow
  }
  Write-Log 'todo' "end of day: done $done, review $review, open $open, blocked $($blocked.Count), carried $($carry.Count)"
  Write-Audit 'end_of_day' '' '' '' '' "done $done, review $review, open $open, blocked $($blocked.Count), carried $($carry.Count)"
  Say "End of day: $done done, $review in Review, $open still open, $($blocked.Count) blocked. $($carry.Count) P1 item(s) carried to $tomorrow."
} finally { Exit-Lock $lk }
