# Checks a page that was just published: reads the live URL back (read only, changes nothing on the site).
# Pass = HTTP 200, the page's <link rel="canonical"> points at the same page (http/https, www and a trailing slash
# do not count as different), and no noindex in a robots meta tag or the X-Robots-Tag header.
# Tries 3 times by default (a site can serve its cache for a minute after publishing). Writes logs\<date>\site.log,
# an audit.csv row (live_check), state\live-checks.jsonl, and sends a Telegram alert when the page fails.
# push-target-drafts.ps1 runs it after every publish. Run it by hand for a page published anywhere else:
#   powershell -ExecutionPolicy Bypass -File ai-team\scripts\verify-live.ps1 -Url https://www.webtricker.com/blog/<slug>
param(
  [Parameter(Mandatory = $true)][string]$Url,
  [string]$Target = '',
  [string]$File = '',
  [int]$Tries = 3,
  [int]$WaitSeconds = 40,
  [switch]$NoAlert
)
. "$PSScriptRoot\lib.ps1"
Import-Env
function Say([string]$t) { [Console]::Out.WriteLine($t) }

if ($Url -notmatch '^https?://[^\s/]+') { Say "FAIL not a web address: $Url"; exit 2 }
if ($Tries -lt 1) { $Tries = 1 }

# Same page = same host (without www.) and the same path (without a trailing slash), any scheme, no query or #.
function Get-PageKey([string]$U) {
  try { $x = [Uri]$U } catch { return '' }
  if (-not $x.IsAbsoluteUri) { return '' }
  $h = $x.Host.ToLowerInvariant() -replace '^www\.', ''
  $p = [Uri]::UnescapeDataString($x.AbsolutePath).TrimEnd('/')
  if (-not $p) { $p = '/' }
  return "$h$p"
}
function Get-Canonical([string]$Html) {
  foreach ($m in [regex]::Matches($Html, '<link\b[^>]*>', 'IgnoreCase')) {
    $tag = $m.Value
    if ($tag -notmatch '\brel\s*=\s*["'']?[^"''>]*\bcanonical\b') { continue }
    $hm = [regex]::Match($tag, '\bhref\s*=\s*(?:"([^"]*)"|''([^'']*)''|([^\s>]+))', 'IgnoreCase')
    if ($hm.Success) { return (@($hm.Groups[1].Value, $hm.Groups[2].Value, $hm.Groups[3].Value) | Where-Object { $_ } | Select-Object -First 1) }
  }
  return ''
}
function Test-NoindexMeta([string]$Html) {
  foreach ($m in [regex]::Matches($Html, '<meta\b[^>]*>', 'IgnoreCase')) {
    $tag = $m.Value
    if ($tag -notmatch '\bname\s*=\s*["'']?(robots|googlebot|bingbot)\b') { continue }
    if ($tag -match '\bcontent\s*=\s*["'']?[^"''>]*\b(noindex|none)\b') { return $true }
  }
  return $false
}

function Invoke-LiveCheck([string]$U) {
  $r = [ordered]@{ ok = $false; status = 0; canonical = ''; noindex = $false; why = '' }
  try {
    $res = Invoke-WebRequest -Uri $U -UseBasicParsing -TimeoutSec 30 -MaximumRedirection 5 -Headers @{ 'Cache-Control' = 'no-cache'; 'User-Agent' = 'WebtrickerAI-LiveCheck/1.0' }
    $r.status = [int]$res.StatusCode
    $html = "$($res.Content)"
    $xr = "$($res.Headers['X-Robots-Tag'])"
    # Where the request ended after redirects (Windows PowerShell 5.1 and PowerShell 7 keep it in different places).
    $final = try { if ($res.BaseResponse.ResponseUri) { "$($res.BaseResponse.ResponseUri)" } else { "$($res.BaseResponse.RequestMessage.RequestUri)" } } catch { '' }
    if (-not $final) { $final = $U }
  } catch {
    $code = try { [int]$_.Exception.Response.StatusCode } catch { 0 }
    $r.status = $code
    $r.why = if ($code) { "HTTP $code" } else { "no answer ($($_.Exception.Message))" }
    return $r
  }
  if ($r.status -ne 200) { $r.why = "HTTP $($r.status)"; return $r }
  $r.canonical = Get-Canonical $html
  $r.noindex = (Test-NoindexMeta $html) -or ($xr -match '\b(noindex|none)\b')
  $why = @()
  if ((Get-PageKey $final) -ne (Get-PageKey $U)) { $why += "redirects to $final" }
  if (-not $r.canonical) { $why += 'no canonical tag' }
  else {
    $abs = try { ([Uri]::new([Uri]$final, $r.canonical)).AbsoluteUri } catch { $r.canonical }
    if ((Get-PageKey $abs) -ne (Get-PageKey $final)) { $why += "canonical points elsewhere ($($r.canonical))" }
  }
  if ($r.noindex) { $why += 'page says noindex' }
  $r.why = $why -join '; '
  $r.ok = -not $why.Count
  return $r
}

$r = $null
for ($i = 1; $i -le $Tries; $i++) {
  $r = Invoke-LiveCheck $Url
  if ($r.ok) { break }
  if ($i -lt $Tries) { Say "  try $i of ${Tries}: $($r.why); trying again in $WaitSeconds s"; Start-Sleep -Seconds $WaitSeconds }
}

$line = [ordered]@{ time = (Get-Date).ToString('s'); url = $Url; target = $Target; file = $File; ok = [bool]$r.ok; status = $r.status; canonical = "$($r.canonical)"; noindex = [bool]$r.noindex; why = "$($r.why)" }
try {
  $f = Join-Path $Team 'state\live-checks.jsonl'
  New-Item -ItemType Directory -Force (Split-Path $f) | Out-Null
  Add-Content -Path $f -Value ($line | ConvertTo-Json -Compress) -Encoding UTF8
} catch { Write-Log 'site' "live-checks.jsonl not written: $_" }

if ($r.ok) {
  Say "PASS $Url (HTTP 200, canonical ok, indexable)"
  Write-Log 'site' "live check PASS $Url"
  Write-Audit 'live_check' '' '' $Target $File "pass $Url"
  exit 0
}
Say "FAIL $Url : $($r.why)"
Write-Log 'site' "live check FAIL $Url : $($r.why)"
Write-Audit 'live_check' '' '' $Target $File "fail $Url : $($r.why)"
if (-not $NoAlert) {
  Send-Alert "Webtricker AI: the published page $Url failed its live check: $($r.why)." 'failed' 'open the page; fix the canonical or noindex setting in the site (or the post), then run verify-live.ps1 -Url again'
}
exit 1
