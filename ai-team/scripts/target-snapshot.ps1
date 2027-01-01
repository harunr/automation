# Reads each target's content list (read only; a read-only site from its public sitemap) into state\targets\<id>\snapshot\posts.json, so every engine
# (also text-only ones) gets the post list in its prompt. -Target <id> for one target; no argument = all active.
param([string]$Target = '')
. "$PSScriptRoot\lib.ps1"
Import-Env

function Get-WpAuth($T) {
  $u = [Environment]::GetEnvironmentVariable("$($T.user_env)"); $p = [Environment]::GetEnvironmentVariable("$($T.key_env)")
  if (-not $u -or -not $p) { return $null }
  return 'Basic ' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("${u}:$p"))
}

function Get-Xml([string]$Url) {
  try {
    $r = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 30 -MaximumRedirection 3 -UserAgent 'WebtrickerAI-site-check/1.0'
    $c = if ($r.Content -is [byte[]]) { [Text.Encoding]::UTF8.GetString($r.Content) } else { "$($r.Content)" }
    if ($c -match '<(urlset|sitemapindex)') { return $c }
  } catch {}
  return ''
}
function Get-SitemapPosts([string]$Site) {
  $site = $Site.TrimEnd('/'); $siteHost = ([Uri]$site).Host
  $xml = ''
  foreach ($p in '/sitemap.xml', '/sitemap_index.xml', '/wp-sitemap.xml') { $xml = Get-Xml "$site$p"; if ($xml) { break } }
  if (-not $xml) { return @() }
  $entries = New-Object System.Collections.Generic.List[object]
  $add = {
    param($x)
    foreach ($m in [regex]::Matches($x, '(?is)<url>(.*?)</url>')) {
      $loc = [regex]::Match($m.Groups[1].Value, '(?is)<loc>\s*(.*?)\s*</loc>').Groups[1].Value.Trim()
      $mod = [regex]::Match($m.Groups[1].Value, '(?is)<lastmod>\s*(.*?)\s*</lastmod>').Groups[1].Value.Trim()
      if ($loc -match '^https?://' -and ([Uri]$loc).Host -eq $siteHost) { $entries.Add([pscustomobject]@{ loc = $loc; mod = $mod }) }
    }
  }
  if ($xml -match '<sitemapindex') {
    # One level of child sitemaps on the same host, post/blog ones first, 10 at most.
    $kids = @([regex]::Matches($xml, '(?is)<loc>\s*(.*?)\s*</loc>') | ForEach-Object { $_.Groups[1].Value.Trim() } |
      Where-Object { $_ -match '^https?://' -and ([Uri]$_).Host -eq $siteHost } |
      Sort-Object { if ($_ -match 'post|blog|article|news') { 0 } else { 1 } } | Select-Object -First 10)
    foreach ($k in $kids) { $cx = Get-Xml $k; if ($cx) { & $add $cx } }
  } else { & $add $xml }
  $blog = @($entries | Where-Object { ([Uri]$_.loc).AbsolutePath -match '/(blog|blogs|post|posts|article|articles|news|insights)/[^/]+' })
  $list = if ($blog.Count) { $blog } else { @($entries | Where-Object { ([Uri]$_.loc).AbsolutePath.Trim('/') }) }
  return @($list | Select-Object -First 200 | ForEach-Object {
    $slug = (([Uri]$_.loc).AbsolutePath.TrimEnd('/') -split '/')[-1]
    $title = (Get-Culture).TextInfo.ToTitleCase((($slug -replace '\.[a-z]{2,5}$', '') -replace '[-_]+', ' '))
    [ordered]@{ title = $title; slug = $slug; published = $true; updated = $_.mod; url = $_.loc; source = 'sitemap' } })
}

$ids = if ($Target) { @($Target) } else { Get-TargetIds }
if (-not $ids.Count) { Write-Host 'No targets. Copy config\targets.example.json to config\targets.json first.'; return }
foreach ($id in $ids) {
  $t = Get-Target $id
  if (-not $t) { Write-Host "${id}: not in targets.json"; continue }
  if ($t.paused -and -not $Target) { continue }
  if (-not (Test-TargetAllows $t 'read')) { Write-Host "${id}: read not allowed, skipped"; continue }
  $dir = Join-Path (Get-TargetDir $id) 'snapshot'
  New-Item -ItemType Directory -Force $dir | Out-Null
  try {
    $posts = $null
    switch ("$($t.adapter)") {
      'agent-api' {
        $key = [Environment]::GetEnvironmentVariable("$($t.key_env)")
        if (-not $key) { Write-Host "${id}: $($t.key_env) is not set in config\.env"; continue }
        $r = Invoke-RestMethod -Method Get -Uri "$($t.api_url)?status=all&limit=200" -Headers @{ Authorization = "Bearer $key" } -TimeoutSec 60
        $posts = @($r.posts | ForEach-Object { [ordered]@{ title = $_.title; slug = $_.slug; published = [bool]$_.published; source = $_.source;
          revision_waiting = [bool]$_.hasPendingRevision; seo_score = $_.seoScore; seo_title = $_.seoTitle; seo_description = $_.seoDescription;
          focus_keyword = $_.focusKeyword; updated = $_.updatedAt; modified = $_.contentModifiedAt; url = "$($t.site_url)/blog/$($_.slug)" } })
      }
      'wordpress' {
        $auth = Get-WpAuth $t
        if (-not $auth) { Write-Host "${id}: $($t.user_env) / $($t.key_env) are not set in config\.env"; continue }
        $r = Invoke-RestMethod -Method Get -Uri "$($t.site_url)/wp-json/wp/v2/posts?per_page=100&status=publish,draft,pending&context=edit&_fields=id,slug,status,title,modified,link" -Headers @{ Authorization = $auth } -TimeoutSec 60
        $posts = @($r | ForEach-Object { [ordered]@{ id = $_.id; title = "$($_.title.raw)"; slug = $_.slug; published = ($_.status -eq 'publish'); updated = $_.modified; url = $_.link } })
        # The site's categories (J24): the Review card offers them for "category", and the task names them.
        # J25: Windows PowerShell passes a JSON array down a pipe as ONE object, so the answer is kept in a variable
        # first (that gave one "category" holding every name). Up to 5 pages of 100.
        try {
          $cats = @()
          for ($pg = 1; $pg -le 5; $pg++) {
            $cr = Invoke-RestMethod -Method Get -Uri "$($t.site_url)/wp-json/wp/v2/categories?per_page=100&page=$pg&hide_empty=false&_fields=id,name,slug,count" -Headers @{ Authorization = $auth } -TimeoutSec 60
            $batch = @($cr)
            foreach ($c in $batch) { if ($c.id) { $cats += [ordered]@{ id = $c.id; name = [System.Net.WebUtility]::HtmlDecode("$($c.name)"); slug = "$($c.slug)"; count = $c.count } } }
            if ($batch.Count -lt 100) { break }
          }
          $co = [ordered]@{ target = $id; read_at = (Get-Date).ToString('s'); categories = $cats }
          [IO.File]::WriteAllText((Join-Path $dir 'categories.json'), ($co | ConvertTo-Json -Depth 4), (New-Object System.Text.UTF8Encoding $false))
          Write-Host "${id}: $($cats.Count) categories"
        } catch { Write-Host "${id}: categories not read: $($_.Exception.Message)" }
      }
      'read-only' {
        # No API: the public sitemap gives the page list (blog pages when the site has them). Titles come from the
        # address; the agent opens a page itself before it drafts a refresh.
        if ("$($t.type)" -ne 'site' -or "$($t.site_url)" -notmatch '^https?://') { Write-Host "${id}: no site address, skipped"; continue }
        $posts = @(Get-SitemapPosts "$($t.site_url)")
        if (-not $posts.Count) { Write-Host "${id}: no sitemap found (tried /sitemap.xml, /sitemap_index.xml, /wp-sitemap.xml)"; continue }
      }
      default { Write-Host "${id}: adapter $($t.adapter) has no snapshot (research)"; continue }
    }
    $out = [ordered]@{ target = $id; read_at = (Get-Date).ToString('s'); count = $posts.Count; posts = $posts }
    [IO.File]::WriteAllText((Join-Path $dir 'posts.json'), ($out | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding $false))
    Write-Host "${id}: ok: $($posts.Count) post(s)"
    Write-Log 'targets' "snapshot ${id}: $($posts.Count) posts"
  } catch {
    $code = try { [int]$_.Exception.Response.StatusCode } catch { 0 }
    Write-Host "${id}: failed ($code): $($_.Exception.Message)"
    Write-Log 'targets' "snapshot ${id} failed ($code)"
  }
}
