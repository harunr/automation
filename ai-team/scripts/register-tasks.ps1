# Run once in PowerShell as yourself (not as Administrator), or press Save to Task Scheduler in Settings > Schedule.
# Registers the schedule in Task Scheduler from config\todo-rules.json "runs" (time, days, on/off).
# A run that is off is disabled there. Friday is a day off by default, so the daily runs are set for Saturday to Thursday.
. "$PSScriptRoot\lib.ps1"
$team = $Team
$ps = "powershell -NoProfile -ExecutionPolicy Bypass -File `"$team\scripts\run-plan.ps1`" -Plan"
$names = [ordered]@{ morning = 'Morning'; midday = 'Midday'; evening = 'Evening'; night = 'Night'; weekly_sunday = 'SundaySEO'
  weekly_saturday = 'Scorecard'; website_new_post = 'WebsiteNewPost'; website_refresh = 'WebsiteRefresh'; affiliate_daily = 'AffiliateDaily' }
$defaults = @{ morning = @('07:30', 'SUN,MON,TUE,WED,THU,SAT'); midday = @('13:00', 'SUN,MON,TUE,WED,THU,SAT'); evening = @('19:30', 'SUN,MON,TUE,WED,THU,SAT')
  night = @('23:00', 'SUN,MON,TUE,WED,THU,SAT'); weekly_sunday = @('09:30', 'SUN'); weekly_saturday = @('18:00', 'SAT')
  website_new_post = @('10:00', 'TUE,THU'); website_refresh = @('10:00', 'WED'); affiliate_daily = @('10:30', 'SUN,MON,TUE,WED,THU,SAT') }
$runs = @((Get-TodoRules).runs)
foreach ($plan in $names.Keys) {
  $tn = "WebtrickerAI\$($names[$plan])"
  $r = @($runs | Where-Object { $_.plan -eq $plan })[0]
  $time = $defaults[$plan][0]; $days = $defaults[$plan][1]; $on = $true
  if ($r) {
    if ("$($r.time)" -match '^([01]\d|2[0-3]):[0-5]\d$') { $time = "$($r.time)" }
    $d = @($r.days | Where-Object { "$_" -match '^(Sun|Mon|Tue|Wed|Thu|Fri|Sat)$' } | ForEach-Object { "$_".ToUpper() })
    if ($d.Count) { $days = $d -join ',' }
    if ($r.on -eq $false) { $on = $false }
  }
  schtasks /Create /F /TN $tn /SC WEEKLY /D $days /ST $time /TR "$ps $plan" | Out-Null
  if ($on) { schtasks /Change /TN $tn /ENABLE | Out-Null; Write-Host "$($names[$plan]): $days at $time" }
  else { schtasks /Change /TN $tn /DISABLE | Out-Null; Write-Host "$($names[$plan]): off" }
}
# Nightly backup of the team's own files (never config\.env), every day including Friday.
$bk = "powershell -NoProfile -ExecutionPolicy Bypass -File `"$team\scripts\backup.ps1`""
schtasks /Create /F /TN "WebtrickerAI\Backup" /SC DAILY /ST 23:30 /TR "$bk" | Out-Null
# Phone remote: every 15 minutes, your Approve / Reject on Outcomora takes effect here even while the app is closed
# (needs OUTCOMORA_URL and AGENT_TOKEN; without them it ends at once). The PC must be on.
$rm = "powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$team\scripts\remote-sync.ps1`" -Quiet -Apply"
schtasks /Create /F /TN "WebtrickerAI\Remote" /SC MINUTE /MO 15 /TR "$rm" | Out-Null
Write-Host 'Remote: every 15 minutes (phone approvals while the app is closed)'
# Laptop-friendly: run on battery, and catch up a run that was missed while the PC was off or asleep.
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
  -ExecutionTimeLimit (New-TimeSpan -Hours 3) -MultipleInstances IgnoreNew -WakeToRun
# The Remote task runs often, so it never wakes the PC and never catches up missed runs.
try { Set-ScheduledTask -TaskPath '\WebtrickerAI\' -TaskName 'Remote' -Settings (New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 30) -MultipleInstances IgnoreNew) | Out-Null } catch { Write-Host "Could not set Remote settings: $_" }
foreach ($n in @($names.Values) + 'Backup') {
  try { Set-ScheduledTask -TaskPath '\WebtrickerAI\' -TaskName $n -Settings $settings | Out-Null }
  catch { Write-Host "Could not set catch-up settings on $n : $_" }
}
Write-Log 'runner' 'Schedule saved in Task Scheduler (register-tasks.ps1)'
Write-Host "Done. Open Task Scheduler > WebtrickerAI to check. To stop everything, use Pause all in the app."
