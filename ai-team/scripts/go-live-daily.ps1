# Morning run: the go-live check of every service (read only). You get an alert for a service that stopped working
# since yesterday, and 7 days before a key or token runs out (Facebook Page token and the like; Outcomora warns
# about LinkedIn itself). Nothing is posted or sent.
. "$PSScriptRoot\lib.ps1"
if (Test-PausedAll) { return }
& "$PSScriptRoot\go-live.ps1" -Daily
