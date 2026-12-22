# Run once in PowerShell as yourself (not as Administrator). Registers the schedule in Task Scheduler.
# Friday is off, so the daily runs are set for Saturday to Thursday.
$team = Split-Path $PSScriptRoot -Parent
$ps = "powershell -NoProfile -ExecutionPolicy Bypass -File `"$team\scripts\run-plan.ps1`" -Plan"
$days = 'SUN,MON,TUE,WED,THU,SAT'
schtasks /Create /F /TN "WebtrickerAI\Morning"   /SC WEEKLY /D $days /ST 07:30 /TR "$ps morning"
schtasks /Create /F /TN "WebtrickerAI\Midday"    /SC WEEKLY /D $days /ST 13:00 /TR "$ps midday"
schtasks /Create /F /TN "WebtrickerAI\Evening"   /SC WEEKLY /D $days /ST 19:30 /TR "$ps evening"
schtasks /Create /F /TN "WebtrickerAI\Night"     /SC WEEKLY /D $days /ST 23:00 /TR "$ps night"
schtasks /Create /F /TN "WebtrickerAI\SundaySEO" /SC WEEKLY /D SUN /ST 09:30 /TR "$ps weekly_sunday"
schtasks /Create /F /TN "WebtrickerAI\Scorecard" /SC WEEKLY /D SAT /ST 18:00 /TR "$ps weekly_saturday"
# Website targets (config\targets.json): new post Tue + Thu, refresh an older post Wed. Drafts only.
schtasks /Create /F /TN "WebtrickerAI\WebsiteNewPost" /SC WEEKLY /D TUE,THU /ST 10:00 /TR "$ps website_new_post"
schtasks /Create /F /TN "WebtrickerAI\WebsiteRefresh" /SC WEEKLY /D WED /ST 10:00 /TR "$ps website_refresh"
# Nightly backup of the team's own files (never config\.env), every day including Friday.
$bk = "powershell -NoProfile -ExecutionPolicy Bypass -File `"$team\scripts\backup.ps1`""
schtasks /Create /F /TN "WebtrickerAI\Backup" /SC DAILY /ST 23:30 /TR "$bk"
# Laptop-friendly: run on battery, and catch up a run that was missed while the PC was off or asleep.
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
  -ExecutionTimeLimit (New-TimeSpan -Hours 3) -MultipleInstances IgnoreNew -WakeToRun
foreach ($n in 'Morning', 'Midday', 'Evening', 'Night', 'SundaySEO', 'Scorecard', 'WebsiteNewPost', 'WebsiteRefresh', 'Backup') {
  try { Set-ScheduledTask -TaskPath '\WebtrickerAI\' -TaskName $n -Settings $settings | Out-Null }
  catch { Write-Host "Could not set catch-up settings on $n : $_" }
}
Write-Host "Done. Open Task Scheduler > WebtrickerAI to check. To stop everything, disable those tasks."
