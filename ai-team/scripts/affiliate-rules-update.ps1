# Brings the rules.md of affiliate sites approved before the Amazon rules (PR #89) up to date, so you need not copy
# the "Amazon Associates" part by hand. For each affiliate site (runs Affiliate daily or sends new posts to
# lead-ecommerce) whose rules.md has no "## Amazon Associates" part, it keeps a copy as rules.md.bak-<time>, then adds
# the Amazon Associates, Other programs and Site parts from state\targets\rules.affiliate.example.md with the site's
# tracking ID filled in. A rules.md that already has the part is left as it is. Only files on this PC change.
#   powershell -ExecutionPolicy Bypass -File ai-team\scripts\affiliate-rules-update.ps1
param([string[]]$Sites = @())
. "$PSScriptRoot\lib.ps1"
$Tags = @{ abestfive = 'yourchoiced_abestfive-20'; abestever = 'yourchoiced_abestever-20'; buybestforyou = 'yourchoiced_buybest-20' }
$Sites = @($Sites | ForEach-Object { "$_" -split '[,;\s]+' } | Where-Object { $_ })
$tpl = Join-Path $Team 'state\targets\rules.affiliate.example.md'
if (-not (Test-Path $tpl)) { Write-Host 'state\targets\rules.affiliate.example.md is missing: run git pull first.'; exit 1 }
$tplText = Get-Content $tpl -Raw -Encoding UTF8
$start = $tplText.IndexOf('## Amazon Associates')
$cut = $tplText.IndexOf("`n## Content", $start)
$amazonPart = if ($cut -gt 0) { $tplText.Substring($start, $cut - $start).TrimEnd() } else { $tplText.Substring($start).TrimEnd() }
$otherStart = $tplText.IndexOf('## Other programs')
$restPart = if ($otherStart -gt 0) { $tplText.Substring($otherStart).TrimEnd() } else { '' }
$ids = @(Get-TargetIds | Where-Object {
  $t = Get-Target $_
  $t -and "$($t.type)" -eq 'site' -and (@($t.schedule) -contains 'affiliate_daily' -or "$($t.leads.new_post)" -eq 'lead-ecommerce')
})
if ($Sites.Count) { $ids = @($ids | Where-Object { $Sites -contains $_ }) }
if (-not $ids.Count) { Write-Host 'No affiliate site found in config\targets.json.'; exit 0 }
foreach ($id in $ids) {
  $rf = Join-Path $Team "state\targets\$id\rules.md"
  if (-not (Test-Path $rf)) { Write-Host "${id}: no rules.md yet (Approve setup makes it from the new template)."; continue }
  $text = Get-Content $rf -Raw -Encoding UTF8
  if ($text -match '(?m)^##\s*Amazon Associates') { Write-Host "${id}: already has the Amazon Associates part, left as it is."; continue }
  $tag = if ($Tags.ContainsKey($id)) { $Tags[$id] } else { '' }
  if (-not $tag) { Write-Host "${id}: no tracking ID known for this site; the part is added with <your tracking id> to fill in." }
  $add = $amazonPart
  if ($tag) { $add = $add.Replace('<your tracking id>', $tag) }
  if ($restPart -and $text -notmatch '(?m)^##\s*Other programs') { $add += "`r`n`r`n" + $restPart }
  Copy-Item -LiteralPath $rf -Destination "$rf.bak-$((Get-Date).ToString('yyyyMMdd-HHmmss'))"
  [IO.File]::WriteAllText($rf, $text.TrimEnd() + "`r`n`r`n" + $add + "`r`n", (New-Object System.Text.UTF8Encoding $false))
  Write-Log 'affiliate' "$id rules.md: Amazon Associates part added"
  Write-Host "${id}: Amazon Associates part added$(if ($tag) { " with tracking ID $tag" }) (old file kept as rules.md.bak-...)."
}
