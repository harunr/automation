# After each run: makes the image of every waiting LinkedIn, Facebook Page and personal Facebook post from today
# and yesterday, so the image is on the card (PC and phone) while you review it and goes out with the post.
# Does nothing without an image engine (see image-render.ps1); the daily image limit still applies.
. "$PSScriptRoot\lib.ps1"
if (Test-PausedAll) { return }
& "$PSScriptRoot\image-render.ps1" -Social
