# Weekly citations check (read only; changes nothing on any site). For each project with state\seo\<project>\citations.json
# (Project > Citations in the app): opens every listing page you gave whose directory can be read without a sign-in,
# and checks that it shows the business name, city, postcode and phone you set there. Writes
# state\seo\<project>\citations-check.json; the daily SEO check turns problems into to-do items for lead-seo, who drafts
# the corrected listing text. Editing a profile, signing in and opening accounts stay Mosharaf's.
param([string]$Project = '')
. "$PSScriptRoot\lib.ps1"
Import-Env
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$dirs = @{}
try { foreach ($d in @((Get-Content (Join-Path $Team 'config\citation-directories.json') -Raw -Encoding UTF8 | ConvertFrom-Json).directories)) { $dirs["$($d.id)"] = $d } } catch {}
function Norm([string]$s) { return (($s.ToLower() -replace '&amp;', '&') -replace '[^a-z0-9]+', ' ').Trim() }
$root = Join-Path $Team 'state\seo'
$n = 0
foreach ($pd in @(Get-ChildItem $root -Directory -ErrorAction SilentlyContinue)) {
  $id = $pd.Name
  if ($id -notmatch '^[a-z0-9][a-z0-9-]{0,40}$' -or ($Project -and $id -ne $Project)) { continue }
  $cf = Join-Path $pd.FullName 'citations.json'
  if (-not (Test-Path $cf)) { continue }
  try { $c = Get-Content $cf -Raw -Encoding UTF8 | ConvertFrom-Json } catch { Write-Host "${id}: citations.json not readable"; continue }
  $nap = $c.nap
  $results = New-Object System.Collections.Generic.List[object]
  foreach ($dp in $dirs.Keys) {
    $d = $dirs[$dp]
    $url = "$($c.listings.$dp.url)"
    $r = [ordered]@{ dir = $dp; name = "$($d.name)"; url = $url; status = ''; missing = @() }
    if (-not $url) { $r.status = 'no listing' }
    elseif ("$($d.check)" -ne 'page') { $r.status = 'check by hand' }
    else {
      try {
        $resp = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 30 -MaximumRedirection 5 -UserAgent 'Mozilla/5.0 (WebtrickerAI listing check)'
        $body = if ($resp.Content -is [byte[]]) { [Text.Encoding]::UTF8.GetString($resp.Content) } else { "$($resp.Content)" }
        $text = Norm ([regex]::Replace($body, '(?is)<script.*?</script>|<style.*?</style>', ' '))
        $digits = $body -replace '\D', ''
        $miss = @()
        if ("$($nap.name)" -and -not $text.Contains((Norm "$($nap.name)"))) { $miss += 'name' }
        if ("$($nap.city)" -and -not $text.Contains((Norm "$($nap.city)"))) { $miss += 'city' }
        if ("$($nap.postcode)" -and -not $text.Contains((Norm "$($nap.postcode)"))) { $miss += 'postcode' }
        $ph = "$($nap.phone)" -replace '\D', ''
        if ($ph.Length -ge 7 -and -not $digits.Contains($ph.Substring($ph.Length - 7))) { $miss += 'phone' }
        if (-not $text.Contains((Norm "$($nap.name)").Split(' ')[0]) -and $text.Length -lt 500) { $r.status = 'cannot read (page needs a browser)' }
        elseif ($miss.Count) { $r.status = 'details differ'; $r.missing = $miss }
        else { $r.status = 'ok' }
      } catch {
        $code = 0; try { $code = [int]$_.Exception.Response.StatusCode } catch {}
        $r.status = if ($code -eq 404 -or $code -eq 410) { 'listing gone' } elseif ($code -in 401, 403, 429, 999) { 'cannot read (blocked)' } else { "cannot read (HTTP $code)" }
      }
    }
    $results.Add([pscustomobject]$r)
  }
  $out = [ordered]@{ project = $id; date = $Today; checked_at = (Get-Date).ToString('s'); results = $results }
  [IO.File]::WriteAllText((Join-Path $pd.FullName 'citations-check.json'), ($out | ConvertTo-Json -Depth 5), (New-Object Text.UTF8Encoding $false))
  $ok = @($results | Where-Object { $_.status -eq 'ok' }).Count; $bad = @($results | Where-Object { $_.status -in 'details differ', 'listing gone' }).Count
  Write-Host "${id}: $ok listing(s) ok, $bad to fix, $(@($results | Where-Object { $_.status -eq 'no listing' }).Count) without a listing."
  Write-Audit 'citations_check' 'lead-seo' '' $id 'citations-check.json' "$ok ok, $bad to fix"
  $n++
}
if (-not $n) { Write-Host 'No project has citations set up yet: open a project, then Citations, and add your listing links.' }
