# Onboards Mosharaf's own affiliate sites in one go: runs target-inspect.ps1 -Profile affiliate for each one. It reads
# their public pages only (no login, nothing changed on the sites) and saves a setup proposal for each in
# state\targets\_proposals\. Nothing is switched on until you press Approve setup for each site in Settings > Targets;
# then the site starts in dry-run, its project gets the SEO growth playbook, new posts go to lead-ecommerce and
# refresh and audits to lead-seo.
#   powershell -ExecutionPolicy Bypass -File ai-team\scripts\affiliate-onboard.ps1
#   powershell -ExecutionPolicy Bypass -File ai-team\scripts\affiliate-onboard.ps1 -Sites https://abestfive.com
# Each site's Amazon Associates tracking ID goes into its proposal, and Approve setup writes it into its rules.md.
param([string[]]$Sites = @('https://abestfive.com', 'https://abestever.com', 'https://buybestforyou.com'))
$Tags = @{ 'abestfive.com' = 'yourchoiced_abestfive-20'; 'abestever.com' = 'yourchoiced_abestever-20'; 'buybestforyou.com' = 'yourchoiced_buybest-20' }
# -File passes a comma list as one text, so split it here.
$Sites = @($Sites | ForEach-Object { "$_" -split '[,;\s]+' } | Where-Object { $_ })
$ok = 0; $bad = 0
foreach ($s in $Sites) {
  Write-Host "== $s"
  $hostName = ''; try { $hostName = ([Uri]$(if ($s -match '^https?://') { $s } else { "https://$s" })).Host -replace '^www\.', '' } catch {}
  $tag = if ($Tags.ContainsKey($hostName)) { $Tags[$hostName] } else { '' }
  try { & "$PSScriptRoot\target-inspect.ps1" -Url $s -Owner own -Profile affiliate -AmazonTag $tag; $ok++ }
  catch { $bad++; Write-Host "Could not check ${s}: $($_.Exception.Message)" }
}
Write-Host "Done: $ok proposal(s) saved, $bad failed. Next: Settings > Targets > Approve setup for each site, then put each WordPress Application Password in Settings > Keys (names in the proposal)."
