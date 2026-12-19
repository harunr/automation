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
Write-Host "Done. Open Task Scheduler > WebtrickerAI to check. To stop everything, disable those tasks."
