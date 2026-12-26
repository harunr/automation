# Daily SEO check for every site project (read only; changes nothing on any site). Runs before the midday session.
#  1. Search Console (gsc-pull.ps1 -Daily): clicks and impressions this week against last week, pages and queries that
#     dropped, and Google's index status for up to 10 pages a day.
#  2. The live site: home page and the newest pages from its post list: HTTP status, title, meta description,
#     canonical, noindex, H1 count, JSON-LD that does not parse; robots.txt, sitemap and llms.txt.
# Writes state\seo\<project>\daily.json (the latest) and daily-<date>.json, and a short report
# outbox\reports\<today>-<project>-seo-daily.md. A finding that was not there yesterday is marked new; todo-build.ps1
# turns new high and medium findings into to-do items for lead-seo (3 a project a day at most).
# Every number in the report comes from Search Console or the page itself; nothing is estimated.
param([string]$Project = '', [switch]$NoGsc)
. "$PSScriptRoot\lib.ps1"
Import-Env
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
function Say([string]$Text) { [Console]::Out.WriteLine($Text) }

# Thresholds: a drop counts only on enough traffic, so a quiet week of 3 clicks is no alarm.
$T = @{ site_drop_pct = 30; site_min_clicks = 20; site_min_impr = 300; page_drop_pct = 50; page_min_clicks = 5
  pos_worse = 3.0; page_min_impr = 100; query_min_impr = 50; max_list = 5; pages_live = 5 }

if (-not $NoGsc) {
  try { & "$PSScriptRoot\gsc-pull.ps1" -Project $Project -Daily } catch { Say "Search Console not read: $_"; Write-Log 'seo' "gsc-pull -Daily failed: $_" }
}

function Read-Csv1([string]$Path) { if (Test-Path $Path) { try { return @(Import-Csv $Path -Encoding UTF8) } catch {} }; return @() }
function Num($v) { $x = 0.0; [void][double]::TryParse(("$v" -replace '[%,]', ''), [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$x); return $x }
function Pct([double]$Now, [double]$Before) { if ($Before -le 0) { return 0 }; return [Math]::Round(($Now - $Before) / $Before * 100) }
function Get-Page([string]$Url, [int]$Max = 1500000) {
  try {
    $r = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 30 -MaximumRedirection 5 -UserAgent 'WebtrickerAI-site-check/1.0'
    $c = if ($r.Content -is [byte[]]) { [Text.Encoding]::UTF8.GetString($r.Content) } else { "$($r.Content)" }
    if ($c.Length -gt $Max) { $c = $c.Substring(0, $Max) }
    return [pscustomobject]@{ code = [int]$r.StatusCode; body = $c }
  } catch {
    $code = 0; try { $code = [int]$_.Exception.Response.StatusCode } catch {}
    return [pscustomobject]@{ code = $code; body = '' }
  }
}
function Get-Slug([string]$Text) { $s = ($Text.ToLower() -replace '[^a-z0-9]+', '-').Trim('-'); if ($s.Length -gt 40) { $s = $s.Substring(0, 40).TrimEnd('-') }; return $s }

# The same project list as the Projects page: projects.json plus every site in targets.json (SEO playbooks only).
$list = [ordered]@{}
$projects = Get-Projects
if ($projects) { foreach ($pp in $projects.PSObject.Properties) { if ($pp.Name -notlike '_*') { $list[$pp.Name] = $pp.Value } } }
foreach ($tid in Get-TargetIds) {
  $tg = Get-Target $tid
  if ($tg -and "$($tg.site_url)" -and -not $list.Contains($tid)) { $list[$tid] = [pscustomobject]@{ url = "$($tg.site_url)" } }
}
$skipBooks = @('Store launch', 'Amazon selling', 'Client hunt', 'Business growth', 'Marketing', 'Web build', 'Research')
$checked = 0
foreach ($id in @($list.Keys)) {
  $m = $list[$id]
  if ($id -notmatch '^[a-z0-9][a-z0-9-]{0,40}$' -or ($Project -and $id -ne $Project) -or $skipBooks -contains "$($m.playbook)") { continue }
  $tg = Get-Target $id
  if ($tg -and $tg.paused) { continue }
  $site = "$($m.url)"; if (-not $site -and $tg) { $site = "$($tg.site_url)" }
  $site = $site.TrimEnd('/')
  $findings = New-Object System.Collections.Generic.List[object]
  # id = what kind of finding on which page, so the same problem keeps its id when its numbers change from day to day.
  function Add-Finding([string]$Key, [string]$Area, [string]$Severity, [string]$Text, [string]$Url = '') {
    $hx = -join ([Security.Cryptography.MD5]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes("$Url")) | Select-Object -First 4 | ForEach-Object { $_.ToString('x2') })
    $findings.Add([pscustomobject][ordered]@{ id = "$Key-$hx"; area = $Area; severity = $Severity; text = $Text; url = $Url; new = $true })
  }
  $dir = Join-Path $Team "inbox\seo\$id"
  $sum = [ordered]@{}

  # 1. Search Console: the site this week against last week (Dates.csv has one row a day).
  $dates = @(Read-Csv1 (Join-Path $dir 'Dates.csv') | Sort-Object Date -Descending)
  if ($dates.Count -ge 14) {
    $wk = @($dates | Select-Object -First 7); $pw = @($dates | Select-Object -Skip 7 -First 7)
    $c1 = ($wk | ForEach-Object { Num $_.Clicks } | Measure-Object -Sum).Sum; $c0 = ($pw | ForEach-Object { Num $_.Clicks } | Measure-Object -Sum).Sum
    $i1 = ($wk | ForEach-Object { Num $_.Impressions } | Measure-Object -Sum).Sum; $i0 = ($pw | ForEach-Object { Num $_.Impressions } | Measure-Object -Sum).Sum
    $sum.clicks_7d = [int]$c1; $sum.clicks_prev7d = [int]$c0; $sum.impressions_7d = [int]$i1; $sum.impressions_prev7d = [int]$i0
    $sum.week_ending = "$($wk[0].Date)"
    if ($c0 -ge $T.site_min_clicks -and (Pct $c1 $c0) -le -$T.site_drop_pct) { Add-Finding 'site-clicks' 'search' 'high' "Clicks from Google fell $(-(Pct $c1 $c0))% this week ($([int]$c1) against $([int]$c0) the week before)." }
    if ($i0 -ge $T.site_min_impr -and (Pct $i1 $i0) -le -$T.site_drop_pct) { Add-Finding 'site-impressions' 'search' 'medium' "Impressions fell $(-(Pct $i1 $i0))% this week ($([int]$i1) against $([int]$i0))." }
  } elseif (Test-Path (Join-Path $dir 'Dates.csv')) { $sum.note = 'Fewer than 14 days of Search Console data yet.' }

  # Pages and queries that dropped (this week against the 7 days before).
  foreach ($kind in @(@{ name = 'page'; file = 'Pages'; col = 'Top pages'; min = $T.page_min_impr }, @{ name = 'query'; file = 'Queries'; col = 'Top queries'; min = $T.query_min_impr })) {
    $now = @{}; foreach ($r in Read-Csv1 (Join-Path $dir "$($kind.file)-7d.csv")) { $now["$($r.($kind.col))"] = $r }
    $prev = @(Read-Csv1 (Join-Path $dir "$($kind.file)-prev7d.csv"))
    $drops = @()
    foreach ($p in $prev) {
      $key = "$($p.($kind.col))"; if (-not $key) { continue }
      $n = $now[$key]
      $pc = Num $p.Clicks; $nc = if ($n) { Num $n.Clicks } else { 0 }
      $pp0 = Num $p.Position; $np = if ($n) { Num $n.Position } else { 0 }
      if ($kind.name -eq 'page' -and $pc -ge $T.page_min_clicks -and (Pct $nc $pc) -le -$T.page_drop_pct) {
        $drops += [pscustomobject]@{ k = $key; w = $pc - $nc; t = "Clicks fell from $([int]$pc) to $([int]$nc)" }
      } elseif ($n -and (Num $p.Impressions) -ge $kind.min -and $pp0 -gt 0 -and ($np - $pp0) -ge $T.pos_worse) {
        $drops += [pscustomobject]@{ k = $key; w = $np - $pp0; t = "Average position went from $('{0:0.#}' -f $pp0) to $('{0:0.#}' -f $np)" }
      }
    }
    foreach ($d in @($drops | Sort-Object w -Descending | Select-Object -First $T.max_list)) {
      if ($kind.name -eq 'page') { Add-Finding 'page-drop' 'search' 'medium' "$($d.t) on this page this week." $d.k } else { Add-Finding "query-$(Get-Slug $d.k)" 'search' 'low' "$($d.t) for the query `"$($d.k)`" this week." }
    }
  }

  # Google's index status (Index.csv from the URL Inspection API).
  $idx = @(Read-Csv1 (Join-Path $dir 'Index.csv'))
  if ($idx.Count) {
    $sum.index_checked = $idx.Count; $sum.index_pass = @($idx | Where-Object { $_.Verdict -eq 'PASS' }).Count
    foreach ($r in @($idx | Where-Object { $_.Verdict -and $_.Verdict -ne 'PASS' } | Select-Object -First $T.max_list)) {
      $sev = if ($r.URL -eq "$site/") { 'high' } else { 'medium' }
      Add-Finding 'not-indexed' 'index' $sev "Google says: $(if ($r.Coverage) { $r.Coverage } else { $r.Verdict })$(if ($r.Robots -and $r.Robots -ne 'ALLOWED') { ", robots.txt $($r.Robots)" })." $r.URL
    }
  }

  # Listings (citations-check.ps1, weekly): a listing that shows other details or is gone. Only a check from the last 8 days.
  $ccf = Join-Path $Team "state\seo\$id\citations-check.json"
  if (Test-Path $ccf) {
    try {
      $cc = Get-Content $ccf -Raw -Encoding UTF8 | ConvertFrom-Json
      if ("$($cc.date)" -ge (Get-Date).AddDays(-8).ToString('yyyy-MM-dd')) {
        foreach ($r in @($cc.results | Where-Object { $_ -and @('details differ', 'listing gone') -contains "$($_.status)" })) {
          $what = if ("$($r.status)" -eq 'listing gone') { 'The listing page is gone.' } else { "The listing does not show your $(@($r.missing) -join ', ') as set in Citations." }
          Add-Finding "citation-$($r.dir)" 'citations' 'medium' "$($r.name): $what" "$($r.url)"
        }
        $sum.citations_ok = @($cc.results | Where-Object { "$($_.status)" -eq 'ok' }).Count
        $sum.citations_missing = @($cc.results | Where-Object { "$($_.status)" -eq 'no listing' }).Count
      }
    } catch {}
  }

  # 2. The live site.
  if ($site -match '^https?://') {
    $urls = New-Object System.Collections.Generic.List[string]; $urls.Add("$site/")
    $sf = Join-Path (Get-TargetDir $id) 'snapshot\posts.json'
    if (Test-Path $sf) {
      try {
        $snap = Get-Content $sf -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($p in @($snap.posts | Where-Object { $_ -and $_.published -ne $false -and "$($_.url)" -match '^https?://' } | Sort-Object { "$($_.updated)" } -Descending | Select-Object -First $T.pages_live)) { $urls.Add("$($p.url)") }
      } catch {}
    }
    $siteHost = ([Uri]$site).Host -replace '^www\.', ''
    $live = 0
    foreach ($u in @($urls | Select-Object -Unique)) {
      $pg = Get-Page $u
      $live++
      if ($pg.code -ne 200) { Add-Finding 'http-status' 'live' $(if ($u -eq "$site/") { 'high' } else { 'medium' }) $(if ($pg.code -eq 0) { 'The page did not load (no answer from the server).' } else { "The page answered HTTP $($pg.code)." }) $u; continue }
      $h = $pg.body
      $title = ([regex]::Match($h, '(?is)<title[^>]*>(.*?)</title>').Groups[1].Value -replace '\s+', ' ').Trim()
      if (-not $title) { Add-Finding 'no-title' 'live' 'medium' 'No title tag.' $u } elseif ($title.Length -gt 65) { Add-Finding 'long-title' 'live' 'low' "Title is $($title.Length) characters (Google shows about 60)." $u }
      if ($h -notmatch '(?is)<meta[^>]+name=["'']description["''][^>]+content=["''][^"'']+') { if ($h -notmatch '(?is)<meta[^>]+content=["''][^"'']+["''][^>]+name=["'']description') { Add-Finding 'no-description' 'live' 'low' 'No meta description.' $u } }
      if ($h -match '(?is)<meta[^>]+name=["'']robots["''][^>]+content=["''][^"'']*noindex') { Add-Finding 'noindex' 'live' 'high' 'The page tells search engines not to index it (noindex).' $u }
      $h1 = ([regex]::Matches($h, '(?is)<h1[\s>]')).Count
      if ($h1 -eq 0) { Add-Finding 'no-h1' 'live' 'low' 'No H1 heading.' $u } elseif ($h1 -gt 1) { Add-Finding 'many-h1' 'live' 'low' "$h1 H1 headings (one is usual)." $u }
      $can = [regex]::Match($h, '(?is)<link[^>]+rel=["'']canonical["''][^>]+href=["'']([^"'']+)').Groups[1].Value
      if ($can -match '^https?://') { $ch = ([Uri]$can).Host -replace '^www\.', ''; if ($ch -ne $siteHost) { Add-Finding 'canonical-host' 'live' 'high' "The canonical points to another site ($ch)." $u } }
      foreach ($j in [regex]::Matches($h, '(?is)<script[^>]+application/ld\+json[^>]*>(.*?)</script>')) {
        try { $null = $j.Groups[1].Value | ConvertFrom-Json -ErrorAction Stop } catch { Add-Finding 'jsonld' 'live' 'medium' 'A JSON-LD block does not parse, so Google ignores that structured data.' $u; break }
      }
    }
    $sum.pages_checked_live = $live
    $rb = Get-Page "$site/robots.txt" 50000
    if ($rb.code -ne 200) { Add-Finding 'robots-status' 'live' 'medium' "robots.txt answered HTTP $($rb.code)." "$site/robots.txt" }
    elseif ($rb.body -match '(?im)^\s*disallow:\s*/\s*$' -and $rb.body -match '(?im)^\s*user-agent:\s*\*') { Add-Finding 'robots-block' 'live' 'high' 'robots.txt may block the whole site (Disallow: / for all crawlers). Check it.' "$site/robots.txt" }
    $smOk = $false
    foreach ($smp in '/sitemap.xml', '/sitemap_index.xml', '/wp-sitemap.xml') { $sm = Get-Page "$site$smp" 3000000; if ($sm.code -eq 200 -and $sm.body -match '<(urlset|sitemapindex)') { $smOk = $true; $sum.sitemap = $smp; $sum.sitemap_entries = ([regex]::Matches($sm.body, '<loc>')).Count; break } }
    if (-not $smOk) { Add-Finding 'no-sitemap' 'live' 'medium' 'No sitemap found at /sitemap.xml, /sitemap_index.xml or /wp-sitemap.xml.' $site }
    $ll = Get-Page "$site/llms.txt" 200000
    $sum.llms_txt = ($ll.code -eq 200 -and $ll.body.Trim().Length -gt 0)
    if (-not $sum.llms_txt) { Add-Finding 'no-llms' 'live' 'low' 'No llms.txt (a short file that tells AI assistants what the site is about).' "$site/llms.txt" }
  }

  # New against yesterday's check.
  $sdir = Join-Path $Team "state\seo\$id"
  New-Item -ItemType Directory -Force $sdir | Out-Null
  $prevFile = Get-ChildItem $sdir -Filter 'daily-*.json' -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne "daily-$Today.json" } | Sort-Object Name -Descending | Select-Object -First 1
  $seen = @{}
  if ($prevFile) { try { foreach ($f in @((Get-Content $prevFile.FullName -Raw -Encoding UTF8 | ConvertFrom-Json).findings)) { $seen["$($f.id)"] = 1 } } catch {} }
  foreach ($f in $findings) { if ($seen.ContainsKey($f.id)) { $f.new = $false } }
  $rank = @{ high = 0; medium = 1; low = 2 }
  $sorted = @($findings | Sort-Object @{ e = { $rank[$_.severity] } }, @{ e = { -not $_.new } })
  $out = [ordered]@{ project = $id; site = $site; date = $Today; checked_at = (Get-Date).ToString('s'); summary = $sum; findings = $sorted }
  $json = $out | ConvertTo-Json -Depth 6
  [IO.File]::WriteAllText((Join-Path $sdir "daily-$Today.json"), $json, (New-Object Text.UTF8Encoding $false))
  [IO.File]::WriteAllText((Join-Path $sdir 'daily.json'), $json, (New-Object Text.UTF8Encoding $false))
  Get-ChildItem $sdir -Filter 'daily-*.json' | Sort-Object Name -Descending | Select-Object -Skip 30 | Remove-Item -Force -ErrorAction SilentlyContinue

  $newN = @($sorted | Where-Object { $_.new }).Count
  $md = New-Object System.Collections.Generic.List[string]
  $md.Add("# Daily SEO check: $id ($Today)"); $md.Add('')
  if ($sum.Contains('clicks_7d')) { $md.Add("Search Console, 7 days to $($sum.week_ending): $($sum.clicks_7d) clicks (week before $($sum.clicks_prev7d)), $($sum.impressions_7d) impressions (week before $($sum.impressions_prev7d)).") }
  elseif ($sum.note) { $md.Add($sum.note) } else { $md.Add('No Search Console data for this project (connect it or pick its Search Console site on the project page).') }
  if ($sum.Contains('index_checked')) { $md.Add("Index status: $($sum.index_pass) of $($sum.index_checked) checked pages indexed.") }
  if ($sum.Contains('citations_ok')) { $md.Add("Listings: $($sum.citations_ok) match, $($sum.citations_missing) directories without a listing (Project > Citations).") }
  if ($sum.Contains('pages_checked_live')) { $md.Add("Live pages checked: $($sum.pages_checked_live). Sitemap: $(if ($sum.sitemap) { "$($sum.sitemap), $($sum.sitemap_entries) entries" } else { 'not found' }). llms.txt: $(if ($sum.llms_txt) { 'yes' } else { 'no' }).") }
  $md.Add('')
  if ($sorted.Count) {
    $md.Add("## Findings ($($sorted.Count), $newN new since the last check)")
    foreach ($f in $sorted) { $md.Add("- [$($f.severity)$(if ($f.new) { ', new' })] $($f.area): $($f.text)$(if ($f.url) { " $($f.url)" })") }
  } else { $md.Add('Nothing found today.') }
  $rdir = Join-Path $Team 'outbox\reports'; New-Item -ItemType Directory -Force $rdir | Out-Null
  [IO.File]::WriteAllText((Join-Path $rdir "$Today-$id-seo-daily.md"), ($md -join "`n"), (New-Object Text.UTF8Encoding $false))
  Write-Audit 'seo_daily' 'lead-seo' '' $id "$Today-$id-seo-daily.md" "$($sorted.Count) findings, $newN new"
  Say "${id}: $($sorted.Count) finding(s), $newN new. Report: outbox\reports\$Today-$id-seo-daily.md"
  $checked++
}
if (-not $checked) { Say 'No site project to check: add one on the Projects page.' }
