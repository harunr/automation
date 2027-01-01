# Sends APPROVED website drafts (kind blog_post / blog_revision) to their target as UNPUBLISHED drafts, with the
# category you set on the card (J25: matched by name, or added where the WordPress user may).
# A new post you approved is then published only when the target allows 'publish' (Settings > Targets, agent-api
# and WordPress sites) and the site itself has publishing on; the site allows 2 a day. Revisions are never applied here.
# Never deletes or sends anything else. A target in mode dry-run only logs what it would send.
# Marks sent rows Status=InSite (or Published) in outbox\approvals.csv. No argument needed.
. "$PSScriptRoot\lib.ps1"
Import-Env
$csv = Join-Path $Team 'outbox\approvals.csv'
if (-not (Test-Path $csv)) { Write-Host 'No approvals.csv yet.'; return }
$rows = @(Import-Csv $csv -Encoding UTF8)
$kinds = @('blog_post', 'blog_revision', 'landing_page')
$sent = 0; $dry = 0; $failed = 0; $published = 0
# Pages published in this run; verify-live.ps1 reads each one back at the end (status, canonical, noindex).
$verify = New-Object System.Collections.Generic.List[object]

function Read-Draft($Row) {
  $f = Join-Path $Team "outbox\drafts\$($Row.Date)\$($Row.File)"
  if (-not (Test-Path $f)) { return $null }
  return (Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json)
}
function Get-Payload($D) {
  $p = [ordered]@{ agent = "$($D.agent)"; title = "$($D.subject)"; content = "$($D.body)"; note = "$($D.why)" }
  if ($D.slug) { $p.slug = "$($D.slug)" }
  if ($D.seo_title) { $p.seoTitle = "$($D.seo_title)" }
  if ($D.seo_description) { $p.seoDescription = "$($D.seo_description)" }
  if ($D.focus_keyword) { $p.focusKeyword = "$($D.focus_keyword)" }
  if ($D.excerpt) { $p.excerp = "$($D.excerpt)" }
  return $p
}
# J25: the card's category as a WordPress category id: an existing one with the same name (any case), else a new one
# (only where the app password's user may add categories: Editor or Administrator). 0 when neither works.
function Get-WpCategoryId($T, [hashtable]$H, [string]$Name, [string]$Id) {
  $name = ("$Name" -replace '\s+', ' ').Trim()
  if (-not $name) { return 0 }
  $want = $name.ToLower()
  try {
    $found = Invoke-RestMethod -Method Get -Uri "$($T.site_url)/wp-json/wp/v2/categories?per_page=100&hide_empty=false&search=$([uri]::EscapeDataString($name))&_fields=id,name" -Headers $H -TimeoutSec 60
    foreach ($c in @($found)) { if ([System.Net.WebUtility]::HtmlDecode("$($c.name)").Trim().ToLower() -eq $want) { return [int]$c.id } }
  } catch { Write-Host "  category lookup failed: $($_.Exception.Message)" }
  try {
    $new = Send-Json 'Post' "$($T.site_url)/wp-json/wp/v2/categories" $H ([ordered]@{ name = $name })
    if ($new.id) { Write-Host "  new category on the site: $name"; Write-Audit 'site_category_added' '' 'wordpress' $Id '' $name; return [int]$new.id }
  } catch {
    $code = try { [int]$_.Exception.Response.StatusCode } catch { 0 }
    Write-Host "  category '$name' is not on the site and could not be added ($code$(if ($code -eq 403) { ': this user may not add categories; add it in WordPress, or use an Editor or Administrator app password' })). The post goes without it."
  }
  return 0
}
# J28: Rank Math's focus keyword (and SEO title and description) on the new WordPress post: the draft's focus_keyword,
# else its niche. Tries Rank Math's own REST route first, then the post's meta (only works where the site exposes
# those fields). Returns a short note for the run's output.
function Set-RankMathMeta($T, [hashtable]$H, [int]$PostId, $D) {
  $kw = ("$($D.focus_keyword)".Trim(), "$($D.niche)".Trim() | Where-Object { $_ } | Select-Object -First 1)
  if (-not $PostId -or -not $kw) { return '' }
  $meta = [ordered]@{ rank_math_focus_keyword = "$kw" }
  if ("$($D.seo_title)".Trim()) { $meta.rank_math_title = "$($D.seo_title)".Trim() }
  if ("$($D.seo_description)".Trim()) { $meta.rank_math_description = "$($D.seo_description)".Trim() }
  try {
    Send-Json 'Post' "$($T.site_url)/wp-json/rankmath/v1/updateMeta" $H ([ordered]@{ objectType = 'post'; objectID = $PostId; meta = $meta }) | Out-Null
    return "Rank Math focus keyword set: $kw"
  } catch {}
  try {
    $back = Send-Json 'Post' "$($T.site_url)/wp-json/wp/v2/posts/$PostId" $H ([ordered]@{ meta = $meta })
    if ("$($back.meta.rank_math_focus_keyword)" -eq "$kw") { return "Rank Math focus keyword set: $kw" }
  } catch {}
  return "Rank Math focus keyword NOT set (the site's Rank Math doesn't take it over the REST API): set '$kw' on the draft in WordPress"
}
function Send-Json([string]$Method, [string]$Uri, [hashtable]$Headers, $Body) {
  $json = $Body | ConvertTo-Json -Depth 6
  return Invoke-RestMethod -Method $Method -Uri $Uri -Headers $Headers -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($json)) -TimeoutSec 60
}

# WordPress publishes after your Approve: at most 2 a day per site (state\targets\<id>\published-<date>.txt counts them).
function Get-WpPublishedToday([string]$Id) { $f = Join-Path (Get-TargetDir $Id) "published-$Today.txt"; if (Test-Path $f) { return @(Get-Content $f).Count }; return 0 }
function Add-WpPublished([string]$Id) { Add-Content -Path (Join-Path (Get-TargetDir $Id) "published-$Today.txt") -Value (Get-Date).ToString('s') }
# Images the approved drafts still need are made first (image-render.ps1; skipped when no image engine is set).
if (@($rows | Where-Object { $_.Status -eq 'Approved' -and $kinds -contains $_.Kind }).Count) { & "$PSScriptRoot\image-render.ps1" | Out-Null; $rows = @(Import-Csv $csv -Encoding UTF8) }
# WordPress: uploads one image to the media library with its alt text and title; returns the media id or 0.
function Send-WpImage($T, [hashtable]$H, $Im) {
  $f = Join-Path $Team "outbox\images\$($Im.file)"
  if (-not "$($Im.file)" -or -not (Test-Path $f)) { return 0 }
  $name = [IO.Path]::GetFileName($f)
  $type = if ($name -match '\.jpe?g$') { 'image/jpeg' } elseif ($name -match '\.webp$') { 'image/webp' } else { 'image/png' }
  $hh = @{} + $H; $hh['Content-Disposition'] = "attachment; filename=""$name"""
  $m = Invoke-RestMethod -Method Post -Uri "$($T.site_url)/wp-json/wp/v2/media" -Headers $hh -ContentType $type -Body ([IO.File]::ReadAllBytes($f)) -TimeoutSec 120
  if ($m.id) { try { Send-Json 'Post' "$($T.site_url)/wp-json/wp/v2/media/$($m.id)" $H ([ordered]@{ alt_text = "$($Im.alt)"; title = "$($Im.title)" }) | Out-Null } catch {} }
  return [int]$m.id
}
foreach ($r in $rows) {
  if ($r.Status -ne 'Approved' -or $kinds -notcontains $r.Kind) { continue }
  $d = Read-Draft $r
  if (-not $d) { Write-Host "$($r.File): draft file missing, skipped"; continue }
  # J29: checked again right before it goes to the site, so an older approved draft can't slip through.
  $held = Test-OutputGate $d
  if ($held) { Write-Host "$($r.File): held, not sent to the site: $held"; Write-Audit 'site_push_held' $r.Agent '' "$($d.target)" $r.File (Get-Short1 $held 160); continue }
  $id = "$($d.target)"; $t = Get-Target $id
  if (-not $t) { Write-Host "$($r.File): target '$id' is not in targets.json, skipped"; continue }
  if ($t.paused) { Write-Host "$($r.File): target $id is paused, skipped"; continue }
  $action = if ($r.Kind -eq 'blog_revision') { 'revise' } else { 'draft' }
  if (-not (Test-TargetAllows $t $action)) { Write-Host "$($r.File): target $id does not allow '$action', skipped"; Write-Log 'targets' "refused $action on $id ($($r.File))"; continue }
  if (@($d.risk_flags) -contains 'invalid') { Write-Host "$($r.File): marked invalid by the checker, skipped"; continue }
  if (@($d.risk_flags) -contains 'amazon_check') { Write-Host "$($r.File): breaks Amazon Associates rules ($($d.amazon_note)); skipped. Reject it with that reason in Review so the lead writes it again"; continue }
  if (@('agent-api', 'wordpress') -notcontains "$($t.adapter)") { Write-Host "$($r.File): $id has no write access (adapter $($t.adapter)); copy the approved draft from the Drafts tab and paste it into the site yourself"; continue }
  if ($r.Kind -eq 'landing_page' -and "$($t.adapter)" -eq 'agent-api' -and "$($t.pages_url)" -notmatch '^https?://') { Write-Host "$($r.File): $id takes no pages through its API yet (no pages_url); copy the approved page from the Drafts tab and build it in the site yourself"; continue }
  $payload = Get-Payload $d
  if ($r.Kind -eq 'blog_revision' -and -not $d.slug) { Write-Host "$($r.File): revision has no slug, skipped"; continue }

  if ("$($t.mode)" -ne 'live') {
    Write-Host "DRY RUN $id ${action}: '$($payload.title)'$(if ($d.slug) { " ($($d.slug))" }) - not sent. It is on Practice: switch it to Live in Settings > Targets to send."
    Write-Log 'targets' "dry-run $action $id $($r.File)"; $dry++; continue
  }
  $wpDone = $false
  try {
    switch ("$($t.adapter)") {
      'agent-api' {
        $key = [Environment]::GetEnvironmentVariable("$($t.key_env)")
        if (-not $key) { throw "$($t.key_env) is not set in config\.env" }
        $h = @{ Authorization = "Bearer $key" }
        if ($r.Kind -eq 'landing_page') {
          # Pages go to the site's pages endpoint (pages_url in targets.json, e.g. .../api/agent/pages), always unpublished.
          if ("$($t.pages_url)" -notmatch '^https?://') { throw "this site has no pages endpoint (pages_url in targets.json); copy the page from the Drafts tab instead" }
          $pp = Get-Payload $d; $pp.pageType = "$($d.page_type)"
          $res = Send-Json 'Post' "$($t.pages_url)" $h $pp
          $where = if ($res.adminPath) { "$($t.site_url)$($res.adminPath)" } else { "$($t.site_url)" }
          break
        }
        $res = if ($action -eq 'draft') { Send-Json 'Post' "$($t.api_url)" $h $payload } else { Send-Json 'Put' "$($t.api_url)/$($d.slug)" $h $payload }
        $where = if ($res.adminPath) { "$($t.site_url)$($res.adminPath)" } else { "$($t.site_url)" }
      }
      'wordpress' {
        $u = [Environment]::GetEnvironmentVariable("$($t.user_env)"); $pw = [Environment]::GetEnvironmentVariable("$($t.key_env)")
        if (-not $u -or -not $pw) { throw "$($t.user_env) / $($t.key_env) are not set in config\.env" }
        $h = @{ Authorization = 'Basic ' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("${u}:$pw")) }
        # WordPress: always a NEW post with status draft. A revision becomes a separate draft titled "Revision: ...".
        $title = if ($action -eq 'revise') { "Revision: $($payload.title) ($($d.slug))" } else { $payload.title }
        # Featured image: the draft's first image that is not marked inline, uploaded with its alt text and title.
        $feat = 0
        $fi = @($d.images | Where-Object { $_.file -and "$($_.placement)" -ne 'inline' }) | Select-Object -First 1
        if ($fi -and $action -eq 'draft') { try { $feat = Send-WpImage $t $h $fi } catch { Write-Host "$($r.File): image upload failed ($($_.Exception.Message)); the image stays in outbox\images" } }
        if ($r.Kind -eq 'landing_page') {
          # A landing or authority page is always a draft PAGE in WordPress; you publish it there after a look.
          $pg = [ordered]@{ title = $title; content = $payload.content; status = 'draft' }
          if ($feat) { $pg.featured_media = $feat }
          if ($d.slug) { $pg.slug = "$($d.slug)" }
          $res = Send-Json 'Post' "$($t.site_url)/wp-json/wp/v2/pages" $h $pg
          $where = "$($t.site_url)/wp-admin/post.php?post=$($res.id)&action=edit"
          break
        }
        # Publish after your Approve (Settings > Targets): a new post goes up published, 2 a day at most; a revision
        # always stays a separate draft for you.
        # Approve & draft (J16, publish_mode draft) never publishes; Approve & publish and a plain Approve do, as before.
        $wpPublish = $action -eq 'draft' -and $r.Kind -eq 'blog_post' -and "$($d.publish_mode)" -ne 'draft' -and (Test-TargetAllows $t 'publish') -and (Get-WpPublishedToday $id) -lt 2
        $wpBody = [ordered]@{ title = $title; content = $payload.content; excerpt = "$($payload.excerp)"; status = $(if ($wpPublish) { 'publish' } else { 'draft' }) }
        if ($d.slug -and $action -eq 'draft') { $wpBody.slug = "$($d.slug)" }
        if ($feat) { $wpBody.featured_media = $feat }
        if ("$($d.category)".Trim() -and $action -eq 'draft') {
          $cid = Get-WpCategoryId $t $h "$($d.category)" $id
          if ($cid) { $wpBody.categories = @($cid) }
        }
        $res = Send-Json 'Post' "$($t.site_url)/wp-json/wp/v2/posts" $h $wpBody
        $where = "$($t.site_url)/wp-admin/post.php?post=$($res.id)&action=edit"
        if ($action -eq 'draft' -and $res.id) { $rm = Set-RankMathMeta $t $h ([int]$res.id) $d; if ($rm) { Write-Host "  $rm" } }
        if ($wpPublish -and "$($res.status)" -eq 'publish') {
          $wpDone = $true; $published++; Add-WpPublished $id
          Write-Audit 'site_publish' $r.Agent 'wordpress' $id $r.File "published $($res.link) after your Approve"
          if ("$($res.link)" -match '^https?://') { $verify.Add([pscustomobject]@{ url = "$($res.link)"; target = $id; file = $r.File }) }
        }
      }
      default { throw "adapter $($t.adapter) cannot receive drafts (read-only or research)" }
    }
    $r.Status = if ($wpDone) { 'Published' } else { 'InSite' }; $sent++
    Write-Host "SENT $id ${action}: '$($payload.title)' -> $where $(if ($wpDone) { '(published after your Approve)' } else { '(unpublished)' })"
    Write-Log 'targets' "sent $action $id $($r.File)"
    Write-Audit 'site_push' $r.Agent $t.adapter $id $r.File "$action, unpublished"
    # Publish after your Approve: only a new post, only where you allowed it for this target.
    if ($action -eq 'draft' -and $r.Kind -eq 'blog_post' -and "$($d.publish_mode)" -ne 'draft' -and "$($t.adapter)" -eq 'agent-api' -and (Test-TargetAllows $t 'publish') -and "$($res.slug)" -match '^[a-z0-9-]{1,120}$') {
      try {
        $pub = Send-Json 'Post' "$($t.api_url)/$($res.slug)/publish" $h ([ordered]@{ agent = "$($d.agent)"; approval_ref = "$($r.Date)|$($r.File)" })
        if ($pub.published) {
          $r.Status = 'Published'; $published++
          Write-Host "PUBLISHED $id '$($payload.title)' -> $($t.site_url)/blog/$($res.slug)"
          Write-Audit 'site_publish' $r.Agent $t.adapter $id $r.File "published /blog/$($res.slug) after your Approve"
          $live = if ("$($pub.url)" -match '^https?://') { "$($pub.url)" } else { "$(("$($t.site_url)").TrimEnd('/'))/blog/$($res.slug)" }
          $verify.Add([pscustomobject]@{ url = $live; target = $id; file = $r.File })
        }
      } catch {
        $code = try { [int]$_.Exception.Response.StatusCode } catch { 0 }
        $why = switch ($code) { 403 { 'publishing is off on the site (WEBTRICKER_AGENT_PUBLISH)' } 429 { 'the site''s daily limit of 2 is reached' } default { "HTTP $code" } }
        Write-Host "NOT PUBLISHED $id '$($payload.title)': $why. It is on the site as an unpublished draft."
        Write-Audit 'site_publish_failed' $r.Agent $t.adapter $id $r.File $why
      }
    }
  } catch {
    $failed++
    $code = try { [int]$_.Exception.Response.StatusCode } catch { 0 }
    Write-Host "FAILED $id ${action} $($r.File) ($code): $($_.Exception.Message)"
    Write-Log 'targets' "failed $action $id $($r.File) ($code)"
    Write-Audit 'site_push_failed' $r.Agent "$($t.adapter)" $id $r.File "$action, HTTP $code"
  }
}
if ($sent) { $rows | Export-Csv $csv -NoTypeInformation -Encoding UTF8 }
# Live check of every page published in this run (read only). A failure is logged and alerted by verify-live.ps1.
$liveFailed = 0
foreach ($v in $verify) {
  try { & "$PSScriptRoot\verify-live.ps1" -Url $v.url -Target $v.target -File $v.file; if ($LASTEXITCODE -ne 0) { $liveFailed++ } }
  catch { $liveFailed++; Write-Host "Live check of $($v.url) could not run: $($_.Exception.Message)"; Write-Log 'site' "live check could not run for $($v.url): $_" }
}
if ($verify.Count) { Write-Host "Live check: $($verify.Count - $liveFailed) of $($verify.Count) published page(s) passed." }
Write-Host "Done: $sent sent to the site, $published of them published after your Approve, $dry dry run, $failed failed."
if ($failed) { Send-Alert "Webtricker AI: $failed website draft(s) failed to reach their site. See logs\$Today\targets.log." 'failed' 'check the site is up and its key in Settings > Keys; the drafts stay Approved and go on the next run' }
