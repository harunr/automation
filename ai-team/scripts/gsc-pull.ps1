# Reads Search Console for your SEO projects (read only) and writes, per project, into ai-team\inbox\seo\<project>\
# the same files a Search Console export gives: Dates.csv (last 90 days by day), Queries.csv and Pages.csv (last 28
# days, top 1,000). The Projects page draws Clicks from search from Dates.csv, and lead-seo reads all three.
# Needs gsc-auth.ps1 done once. A project's property: gsc_site in projects.json if set (like sc-domain:webtricker.com),
# otherwise the one in your Search Console list that matches the project's site address.
param([string]$Project = '')
. "$PSScriptRoot\lib.ps1"
Import-Env
if (-not $env:GSC_CLIENT_ID -or -not $env:GSC_CLIENT_SECRET -or -not $env:GSC_REFRESH_TOKEN) {
  Write-Host 'Search Console is not connected yet: put GSC_CLIENT_ID and GSC_CLIENT_SECRET in config\.env, then run gsc-auth.ps1 once.'
  exit 0
}
$tokenUrl = if ($env:GSC_TOKEN_URL) { $env:GSC_TOKEN_URL } else { 'https://oauth2.googleapis.com/token' }
$tok = (Invoke-RestMethod -Method Post -Uri $tokenUrl -Body @{ client_id = $env:GSC_CLIENT_ID
  client_secret = $env:GSC_CLIENT_SECRET; refresh_token = $env:GSC_REFRESH_TOKEN; grant_type = 'refresh_token' }).access_token
if (-not $tok) { throw 'Google did not give an access token. Run gsc-auth.ps1 again.' }
$api = if ($env:GSC_API_BASE) { $env:GSC_API_BASE.TrimEnd('/') } else { 'https://www.googleapis.com/webmasters/v3' }
$h = @{ Authorization = "Bearer $tok" }
$sites = @((Invoke-RestMethod -Uri "$api/sites" -Headers $h).siteEntry | Where-Object { $_ -and "$($_.permissionLevel)" -ne 'siteUnverifiedUser' } | ForEach-Object { "$($_.siteUrl)" })
Write-Host "Search Console shows $($sites.Count) site(s) for this Google account."

function Get-Host1([string]$Url) { try { return ([uri]$Url).Host.ToLower() -replace '^www\.', '' } catch { return '' } }
function Find-Property($Meta, [string]$Id) {
  if ("$($Meta.gsc_site)" -and $sites -contains "$($Meta.gsc_site)") { return "$($Meta.gsc_site)" }
  $url = "$($Meta.url)"
  if (-not $url) { $t = Get-Target $Id; if ($t) { $url = "$($t.site_url)" } }
  $hst = Get-Host1 $url
  if (-not $hst) { return $null }
  $dom = @($sites | Where-Object { $_ -eq "sc-domain:$hst" })[0]
  if ($dom) { return $dom }
  return @($sites | Where-Object { $_ -match '^https?://' -and (Get-Host1 $_) -eq $hst } | Sort-Object Length)[0]
}
function Get-Rows([string]$Prop, [string]$Dim, [int]$Days, [int]$Limit) {
  $end = (Get-Date).Date.AddDays(-2); $start = $end.AddDays(1 - $Days)
  $b = @{ startDate = $start.ToString('yyyy-MM-dd'); endDate = $end.ToString('yyyy-MM-dd'); dimensions = @($Dim); rowLimit = $Limit; dataState = 'final' } | ConvertTo-Json
  $u = "$api/sites/$([uri]::EscapeDataString($Prop))/searchAnalytics/query"
  return @((Invoke-RestMethod -Method Post -Uri $u -Headers $h -ContentType 'application/json' -Body $b -TimeoutSec 120).rows | Where-Object { $_ })
}
function Save-Rows($Rows, [string]$First, [string]$Path) {
  $out = foreach ($r in $Rows) {
    [pscustomobject][ordered]@{ $First = "$(@($r.keys)[0])"; Clicks = [int]$r.clicks; Impressions = [int]$r.impressions
      CTR = ('{0:0.##}%' -f ([double]$r.ctr * 100)); Position = ('{0:0.##}' -f [double]$r.position) }
  }
  if (-not $out) { $out = @() }
  $tmp = "$Path.tmp"
  if (@($out).Count) { $out | Export-Csv $tmp -NoTypeInformation -Encoding UTF8 } else { Set-Content $tmp "`"$First`",`"Clicks`",`"Impressions`",`"CTR`",`"Position`"" -Encoding UTF8 }
  Move-Item $tmp $Path -Force
}

$projects = Get-Projects
if (-not $projects) { Write-Host 'No projects yet (config\projects.json).'; exit 0 }
$done = 0; $none = @()
foreach ($pp in $projects.PSObject.Properties) {
  $id = $pp.Name; $m = $pp.Value
  if ($id -notmatch '^[a-z0-9][a-z0-9-]{0,40}$' -or ($Project -and $id -ne $Project)) { continue }
  if (@('Store launch', 'Amazon selling', 'Client hunt', 'Business growth', 'Marketing', 'Web build', 'Research') -contains "$($m.playbook)") { continue }
  $prop = Find-Property $m $id
  if (-not $prop) { $none += $id; continue }
  $dir = Join-Path $Team "inbox\seo\$id"
  New-Item -ItemType Directory -Force $dir | Out-Null
  try {
    Save-Rows (Get-Rows $prop 'date' 90 25000) 'Date' (Join-Path $dir 'Dates.csv')
    Save-Rows (Get-Rows $prop 'query' 28 1000) 'Top queries' (Join-Path $dir 'Queries.csv')
    Save-Rows (Get-Rows $prop 'page' 28 1000) 'Top pages' (Join-Path $dir 'Pages.csv')
    $done++
    Write-Host "$id ($prop): Dates.csv, Queries.csv and Pages.csv saved."
    Write-Audit 'gsc_pull' 'lead-seo' 'google' $id 'Dates.csv' "read $prop"
  } catch {
    $code = try { [int]$_.Exception.Response.StatusCode } catch { 0 }
    Write-Host "$id ($prop): not read (HTTP $code). $($_.Exception.Message)"
    Write-Log 'gsc' "$id $prop failed ($code)"
  }
}
if ($none.Count) { Write-Host "No Search Console property matches: $($none -join ', '). Add the site in Search Console, or set gsc_site for it in config\projects.json." }
Write-Host "Done: $done project(s) read from Search Console."
