# Affiliate numbers from your Amazon Associates reports (reads only; nothing is sent or changed).
# In Associates Central, open Reports, pick the date range, and download the Tracking ID summary (and, if you like,
# the Earnings or Orders report) as CSV or TSV into ai-team\inbox\ecommerce\associates\. This script reads the newest
# file of each kind, adds the numbers up per tracking ID, and matches each ID to a site through the "tracking ID:" line
# in that site's state\targets\<id>\rules.md. IDs that match no site (old posts, old sites) are listed apart.
# Writes outbox\reports\<today>-affiliate-numbers.md (read by lead-seo and lead-ecommerce) and
# state\affiliate-numbers.json. The Saturday run calls it after the scorecard.
#   powershell -ExecutionPolicy Bypass -File ai-team\scripts\affiliate-report.ps1
. "$PSScriptRoot\lib.ps1"
$dir = Join-Path $Team 'inbox\ecommerce\associates'
New-Item -ItemType Directory -Force $dir | Out-Null

# One Associates report file: skips the title line(s) above the header, splits on tab or comma (quotes kept),
# and returns the rows as hashtables keyed by the header names.
function Read-AssociatesFile([string]$Path) {
  $lines = @(Get-Content -LiteralPath $Path -Encoding UTF8 | Where-Object { "$_".Trim() })
  $hi = -1
  for ($i = 0; $i -lt [Math]::Min($lines.Count, 10); $i++) { if ($lines[$i] -match '(?i)tracking\s*id|\btag\b|\basin\b') { $hi = $i; break } }
  if ($hi -lt 0) { return @() }
  $sep = if ($lines[$hi] -match "`t") { "`t" } else { ',' }
  $title = if ($hi -gt 0) { ($lines[0..($hi - 1)] -join ' ').Trim('"', ' ') } else { '' }
  $rows = @($lines[$hi..($lines.Count - 1)] | ConvertFrom-Csv -Delimiter $sep)
  return [pscustomobject]@{ title = $title; rows = $rows }
}
# The first column whose header matches one of the patterns, or ''.
function Find-Col($Row, [string[]]$Patterns) {
  if (-not $Row) { return '' }
  foreach ($pt in $Patterns) { foreach ($n in $Row.PSObject.Properties.Name) { if ("$n" -match $pt) { return "$n" } } }
  return ''
}
function To-Num($V) {
  $s = "$V" -replace '[^\d.\-]', ''
  $n = 0.0; if ([double]::TryParse($s, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$n)) { return $n }
  return 0.0
}

# Tracking ID -> site id, from each site's rules.md.
$siteOf = @{}
$tRoot = Join-Path $Team 'state\targets'
if (Test-Path $tRoot) {
  foreach ($rf in Get-ChildItem $tRoot -Directory | ForEach-Object { Join-Path $_.FullName 'rules.md' } | Where-Object { Test-Path $_ }) {
    $txt = Get-Content $rf -Raw -Encoding UTF8
    if ($txt -match 'tracking ID:\s*([A-Za-z0-9_.-]+-\d{2})\b') { $siteOf[$Matches[1]] = Split-Path (Split-Path $rf -Parent) -Leaf }
  }
}

$files = @(Get-ChildItem $dir -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.csv', '.tsv', '.txt' } | Sort-Object LastWriteTime -Descending)
$out = New-Object System.Collections.Generic.List[string]
$out.Add("# Affiliate numbers ($Today)")
$out.Add('')
if (-not $files.Count) {
  $out.Add("needs setup: Amazon Associates reports. Download the Tracking ID summary as CSV from Associates Central > Reports into ai-team\inbox\ecommerce\associates\.")
  $json = [ordered]@{ date = $Today; source = ''; period = ''; sites = @(); other_ids = @(); top_products = @() }
} else {
  $byTag = @{}; $products = @{}; $used = @(); $period = ''
  foreach ($f in $files) {
    $r = $null; try { $r = Read-AssociatesFile $f.FullName } catch { Write-Log 'affiliate' "$($f.Name) not read: $_"; continue }
    if (-not $r -or -not @($r.rows).Count) { continue }
    $first = @($r.rows)[0]
    $cTag = Find-Col $first @('(?i)^tracking\s*id$', '(?i)tracking\s*id', '(?i)^tag$')
    $cAsin = Find-Col $first @('(?i)^asin$')
    $kind = if ($cTag -and -not $cAsin) { 'summary' } elseif ($cAsin) { 'items' } else { '' }
    if (-not $kind -or ($used -contains $kind)) { continue }   # newest file of each kind only
    $used += $kind; if (-not $period -and $r.title) { $period = $r.title }
    $cClicks = Find-Col $first @('(?i)^clicks$', '(?i)clicks')
    $cOrd = Find-Col $first @('(?i)items\s*ordered|ordered\s*items|^qty$|quantity')
    $cShip = Find-Col $first @('(?i)items\s*shipped|shipped\s*items')
    $cEarn = Find-Col $first @('(?i)total\s*earnings|ad\s*fees|^earnings|bounty|commission')
    $cName = Find-Col $first @('(?i)^name$|product|title')
    foreach ($row in @($r.rows)) {
      $tag = if ($cTag) { "$($row.$cTag)".Trim() } else { '' }
      if ($kind -eq 'summary') {
        if (-not $tag -or $tag -match '(?i)^total') { continue }
        if (-not $byTag.ContainsKey($tag)) { $byTag[$tag] = @{ clicks = 0.0; ordered = 0.0; shipped = 0.0; earnings = 0.0 } }
        if ($cClicks) { $byTag[$tag].clicks += To-Num $row.$cClicks }
        if ($cOrd) { $byTag[$tag].ordered += To-Num $row.$cOrd }
        if ($cShip) { $byTag[$tag].shipped += To-Num $row.$cShip }
        if ($cEarn) { $byTag[$tag].earnings += To-Num $row.$cEarn }
      } else {
        $asin = "$($row.$cAsin)".Trim(); if (-not $asin) { continue }
        $k = "$asin|$tag"
        if (-not $products.ContainsKey($k)) { $products[$k] = @{ asin = $asin; tag = $tag; name = $(if ($cName) { Get-Short1 "$($row.$cName)" 70 } else { '' }); items = 0.0; earnings = 0.0 } }
        if ($cOrd) { $products[$k].items += To-Num $row.$cOrd } elseif ($cShip) { $products[$k].items += To-Num $row.$cShip }
        if ($cEarn) { $products[$k].earnings += To-Num $row.$cEarn }
      }
    }
  }
  $sites = @(); $other = @()
  foreach ($tag in ($byTag.Keys | Sort-Object)) {
    $v = $byTag[$tag]
    $conv = if ($v.clicks -gt 0) { [Math]::Round(100 * $v.ordered / $v.clicks, 2) } else { 0 }
    $o = [ordered]@{ site = $(if ($siteOf.ContainsKey($tag)) { $siteOf[$tag] } else { '' }); tracking_id = $tag; clicks = [int]$v.clicks; items_ordered = [int]$v.ordered; items_shipped = [int]$v.shipped; earnings_usd = [Math]::Round($v.earnings, 2); conversion_pct = $conv }
    if ($o.site) { $sites += $o } else { $other += $o }
  }
  $top = @($products.Values | Sort-Object { -$_.earnings }, { -$_.items } | Select-Object -First 10)
  $out.Add("Source: $(@($files | Select-Object -First 3 | ForEach-Object { $_.Name }) -join ', ')$(if ($period) { " ($period)" })")
  $out.Add('')
  $out.Add('| Site | Tracking ID | Clicks | Items ordered | Items shipped | Earnings (USD) | Conversion |')
  $out.Add('|---|---|---|---|---|---|---|')
  foreach ($o in $sites) { $out.Add("| $($o.site) | $($o.tracking_id) | $($o.clicks) | $($o.items_ordered) | $($o.items_shipped) | $($o.earnings_usd) | $($o.conversion_pct)% |") }
  if (-not $sites.Count) { $out.Add('| (no site matched: check the "tracking ID:" line in each site''s rules.md) | | | | | | |') }
  if ($other.Count) {
    $out.Add(''); $out.Add('Other tracking IDs (no site rules.md names them; likely old posts or old sites):')
    foreach ($o in $other) { $out.Add("- $($o.tracking_id): $($o.clicks) clicks, $($o.items_ordered) ordered, USD $($o.earnings_usd)") }
  }
  if ($top.Count) {
    $out.Add(''); $out.Add('Top products in the period:')
    foreach ($t in $top) { $out.Add("- $($t.asin) ($($t.tag)) $($t.name): $([int]$t.items) items, USD $([Math]::Round($t.earnings, 2))") }
  }
  $clickNoOrder = @($sites + $other | Where-Object { $_.clicks -ge 20 -and $_.items_ordered -eq 0 })
  if ($clickNoOrder.Count) {
    $out.Add(''); $out.Add('Clicks but no orders (check visitor countries in GA4, OneLink stores, old products and link placement):')
    foreach ($o in $clickNoOrder) { $out.Add("- $($o.tracking_id) $(if ($o.site) { "($($o.site))" }): $($o.clicks) clicks") }
  }
  $json = [ordered]@{ date = $Today; source = ($files | Select-Object -First 1).Name; period = $period; sites = $sites; other_ids = $other; top_products = $top }
}
$rep = Join-Path $Team "outbox\reports\$Today-affiliate-numbers.md"
New-Item -ItemType Directory -Force (Split-Path $rep -Parent) | Out-Null
[IO.File]::WriteAllText($rep, ($out -join "`r`n") + "`r`n", (New-Object System.Text.UTF8Encoding $false))
[IO.File]::WriteAllText((Join-Path $Team 'state\affiliate-numbers.json'), ($json | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding $false))
Write-Log 'affiliate' "affiliate numbers written ($(@($json.sites).Count) site(s))"
# Outcomora's Automation 90D page shows them as Affiliate sites (numbers only; needs OUTCOMORA_URL and AGENT_TOKEN).
if ($files.Count -and (Use-Outcomora)) {
  try { Invoke-Outcomora 'Post' '/api/agent/affiliate' $json | Out-Null; Write-Host 'Sent to Outcomora (Automation 90D > Affiliate sites).' }
  catch { $code = try { [int]$_.Exception.Response.StatusCode } catch { 0 }; Write-Log 'affiliate' "affiliate numbers to Outcomora failed ($code): $($_.Exception.Message)"; Write-Host "Outcomora did not take the numbers ($code); they are still in the report." }
}
Write-Host ($out -join "`n")
