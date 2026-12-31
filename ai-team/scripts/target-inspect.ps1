# Site onboarding, step 1: looks at a site's PUBLIC pages (no login, no key, nothing is changed on the site) and
# writes a setup proposal to state\targets\_proposals\<id>.json: which stack it runs on, how the team can reach it,
# and a ready targets.json entry (dry-run, read/draft only) with the leads and schedules that fit. Nothing is
# switched on until you press Approve setup in the app (Settings > Targets).
#   powershell -ExecutionPolicy Bypass -File ai-team\scripts\target-inspect.ps1 -Url https://markupmarvel.com -Owner own
# -Profile affiliate: an own affiliate or review site. New posts go to lead-ecommerce (buying guides and comparisons),
# refresh and audit to lead-seo, and the proposal also sets the project's playbook to SEO growth when you approve it.
# -AmazonTag yoursite-20: the site's Amazon Associates tracking ID; Approve setup writes it into the site's rules.md.
param(
  [Parameter(Mandatory)][string]$Url,
  [ValidateSet('own', 'client')][string]$Owner = 'own',
  [string]$Id = '',
  [string]$Name = '',
  [ValidateSet('', 'affiliate')][string]$Profile = '',
  [string]$AmazonTag = ''
)
. "$PSScriptRoot\lib.ps1"
try { Import-Env } catch {}
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$Url = $Url.Trim().TrimEnd('/')
if ($Url -notmatch '^https?://') { $Url = "https://$Url" }
try { $u = [Uri]$Url } catch { throw "Not a web address: $Url" }
if ($u.Scheme -notin 'http', 'https' -or -not $u.Host) { throw "Give the site's address, like https://example.com (a local XAMPP site like http://localhost/... works too)" }
$base = "$($u.Scheme)://$($u.Authority)$($u.AbsolutePath.TrimEnd('/'))"
if (-not $Id -and $u.Host -match '^(localhost|127\.0\.0\.1)$') { $Id = ('local-' + (($u.AbsolutePath.Trim('/') -split '/')[-1])).ToLower() -replace '[^a-z0-9-]', '-' -replace '-+$', '' }
if (-not $Id) { $Id = (($u.Host -replace '^www\.', '') -replace '\.[a-z]{2,}(\.[a-z]{2})?$', '' -replace '[^a-z0-9-]', '-').ToLower().Trim('-') }
if ($Id -notmatch '^[a-z0-9][a-z0-9-]{0,40}$') { throw "Could not make a short id from $($u.Host); pass -Id like markupmarvel" }
if (-not $Name) { $Name = $u.Host -replace '^www\.', '' }
Write-Host "INSPECT: $base (id $Id, $Owner site). Public pages only; nothing is changed."

function Get-Page([string]$Path, [int]$Max = 400000) {
  try {
    $r = Invoke-WebRequest -Uri ($base + $Path) -UseBasicParsing -TimeoutSec 20 -MaximumRedirection 5 -UserAgent 'WebtrickerAI-site-check/1.0' -Headers @{ Accept = 'text/html,application/json,*/*' }
    $c = if ($r.Content -is [byte[]]) { [Text.Encoding]::UTF8.GetString($r.Content) } else { "$($r.Content)" }; if ($c.Length -gt $Max) { $c = $c.Substring(0, $Max) }
    return [pscustomobject]@{ ok = $true; code = [int]$r.StatusCode; headers = $r.Headers; body = $c }
  } catch {
    $code = 0; try { $code = [int]$_.Exception.Response.StatusCode } catch {}
    return [pscustomobject]@{ ok = $false; code = $code; headers = @{}; body = '' }
  }
}
function Get-Hdr($resp, [string]$name) { try { return "$($resp.headers[$name])" } catch { return '' } }

$signals = New-Object System.Collections.Generic.List[string]
$front = Get-Page '/'
if (-not $front.ok) { throw "The home page did not load (HTTP $($front.code)). Check the address." }
$html = $front.body
$server = Get-Hdr $front 'Server'; $powered = Get-Hdr $front 'X-Powered-By'
if ($server) { $signals.Add("server: $server") }
if ($powered) { $signals.Add("x-powered-by: $powered") }
$title = ''; $m = [regex]::Match($html, '(?is)<title[^>]*>(.*?)</title>'); if ($m.Success) { $title = ([Net.WebUtility]::HtmlDecode($m.Groups[1].Value) -replace '\s+', ' ').Trim() }
$lang = ''; $m = [regex]::Match($html, '(?i)<html[^>]*\blang="([a-zA-Z-]+)"'); if ($m.Success) { $lang = $m.Groups[1].Value }
$generator = ''; $m = [regex]::Match($html, '(?i)<meta[^>]+name="generator"[^>]+content="([^"]+)"'); if ($m.Success) { $generator = $m.Groups[1].Value; $signals.Add("generator: $generator") }

$is = @{}
$is.wordpress = ($html -match '/wp-content/|/wp-includes/|wp-json') -or ($generator -match 'WordPress')
# A store needs real store markup (WooCommerce's plugin files, cart or body classes), not the word in a page's text:
# an agency page that offers WooCommerce work is not a store.
$is.woocommerce = ($html -match '/wp-content/plugins/woocommerce/|wc-ajax=|wc-block-|woocommerce-cart|class="[^"]*\bwoocommerce(-page|-no-js)?\b')
$is.nextjs = ($html -match '/_next/static|__NEXT_DATA__|next-router') -or ($powered -match 'Next\.js')
# Headless: Next.js renders the pages and WordPress is only the CMS (its media or API on the same or another host).
$cmsHost = ''
$hm = [regex]::Match($html, '(?i)https?://([a-z0-9.-]+)/(wp-content|wp-json)/')
if ($hm.Success) { $cmsHost = $hm.Groups[1].Value.ToLower() }
$is.headless = $is.nextjs -and ($is.wordpress -or [bool]$cmsHost)
$is.nuxt = ($html -match '__NUXT__|/_nuxt/')
$is.shopify = ($html -match 'cdn\.shopify\.com|Shopify\.theme|myshopify\.com') -or [bool](Get-Hdr $front 'X-ShopId')
$is.webflow = ($html -match 'data-wf-site|webflow\.com') -or ($generator -match 'Webflow')
$is.framer = ($html -match 'framerusercontent\.com|framer\.com/m/') -or ($generator -match 'Framer')
$is.wix = ($html -match 'wixstatic\.com|_wixCssImports') -or ($generator -match 'Wix')
$is.squarespace = ($html -match 'squarespace\.com|static1\.squarespace') -or ($generator -match 'Squarespace')
$is.laravel = ((Get-Hdr $front 'Set-Cookie') -match 'laravel_session|XSRF-TOKEN')
foreach ($k in $is.Keys) { if ($is[$k]) { $signals.Add("looks like $k") } }
if ($is.headless) { $signals.Add("headless: Next.js renders the pages; WordPress is the CMS$(if ($cmsHost) { " at $cmsHost" })") }
$cdn = if (Get-Hdr $front 'CF-RAY') { 'Cloudflare' } elseif (Get-Hdr $front 'X-Vercel-Id') { 'Vercel' } elseif (Get-Hdr $front 'X-Nf-Request-Id') { 'Netlify' } else { '' }
if ($cdn) { $signals.Add("served through $cdn") }

# How the team could reach it.
$wp = [ordered]@{ rest = $false; posts_public = 0; app_passwords = $false }
if ($is.wordpress -and -not $is.headless) {
  $root = Get-Page '/wp-json/'
  if ($root.ok -and $root.body.TrimStart().StartsWith('{')) {
    try {
      $j = $root.body | ConvertFrom-Json
      $wp.rest = @($j.namespaces) -contains 'wp/v2'
      $wp.app_passwords = [bool]$j.authentication.'application-passwords'
    } catch {}
  }
  $p = Get-Page '/wp-json/wp/v2/posts?per_page=1&_fields=id'
  if ($p.ok) { $t = Get-Hdr $p 'X-WP-Total'; if ($t) { $wp.posts_public = [int]$t } }
  $signals.Add("WordPress REST API: $(if ($wp.rest) { 'on' } else { 'off or blocked' }); application passwords: $(if ($wp.app_passwords) { 'available' } else { 'not seen' }); public posts: $($wp.posts_public)")
}
$agentApi = 'none'
$a = Get-Page '/api/agent/blogs'
if ($a.code -eq 401) { $agentApi = 'ready' } elseif ($a.code -eq 503) { $agentApi = 'installed, token not set on the server' }
if ($agentApi -ne 'none') { $signals.Add("Webtricker agent draft API: $agentApi") }
$shopProducts = 0
if ($is.shopify) { $sp = Get-Page '/products.json?limit=1'; if ($sp.ok) { $shopProducts = 1; $signals.Add('Shopify public product feed: on') } }
$robots = Get-Page '/robots.txt' 20000
$sitemapUrls = 0
foreach ($sm in '/sitemap.xml', '/sitemap_index.xml', '/wp-sitemap.xml') {
  $s = Get-Page $sm 2000000
  if ($s.ok -and $s.body -match '<(urlset|sitemapindex)') { $sitemapUrls = ([regex]::Matches($s.body, '<loc>')).Count; $signals.Add("sitemap: $sm ($sitemapUrls entries)"); break }
}
$rss = ($html -match 'application/rss\+xml')

# Strong signals first: Next.js headers or its build files beat WordPress strings in the HTML (a headless site carries
# its CMS's media URLs). A store is a store only on Shopify's own signals or WooCommerce markup on a WordPress page.
$stack = if ($is.shopify) { 'shopify' } elseif ($is.headless) { 'headless-nextjs' } elseif ($is.nextjs) { 'nextjs' } elseif ($is.wordpress) { if ($is.woocommerce) { 'wordpress-woocommerce' } else { 'wordpress' } } elseif ($is.nuxt) { 'nuxt' } elseif ($is.webflow) { 'webflow' } elseif ($is.framer) { 'framer' } elseif ($is.wix) { 'wix' } elseif ($is.squarespace) { 'squarespace' } elseif ($is.laravel) { 'laravel' } else { 'unknown' }

# The proposal: only read and draft; publish, send, delete and deploy can never be allowed.
$envBase = ($Id -replace '-', '_').ToUpper()
$entry = [ordered]@{ name = $Name; type = 'site'; site_url = $base; privacy = $(if ($Owner -eq 'own') { 'public' } else { 'private' }); owner = $Owner; mode = 'dry-run' }
$steps = New-Object System.Collections.Generic.List[string]
$notes = New-Object System.Collections.Generic.List[string]
if ($agentApi -ne 'none') {
  $entry.adapter = 'agent-api'; $entry.api_url = "$base/api/agent/blogs"; $entry.key_env = "${envBase}_AGENT_TOKEN"
  $entry.allow = @('read', 'draft', 'revise')
  $steps.Add("Make a token (32+ characters), put $($entry.key_env)=<token> in config\.env (or Settings > Keys) and the same token as WEBTRICKER_AGENT_TOKEN in the site's server env, then deploy.")
  $notes.Add('The site has the Webtricker agent draft API: new posts and revisions arrive as unpublished drafts; you publish.')
} elseif ($stack -like 'wordpress*' -and $wp.rest) {
  $entry.adapter = 'wordpress'; $entry.user_env = "${envBase}_WP_USER"; $entry.key_env = "${envBase}_WP_APP_PASSWORD"
  $entry.allow = @('read', 'draft')
  $steps.Add("In WordPress: Users > your user (an Editor is enough) > Application Passwords > add 'Webtricker AI'. Put ${envBase}_WP_USER=<user name> and ${envBase}_WP_APP_PASSWORD=<that password> in config\.env (or Settings > Keys).")
  if (-not $wp.app_passwords) { $notes.Add('Application passwords were not seen in the REST index: a security plugin may block them, or the site is not on HTTPS. Check before switching to live.') }
  $notes.Add('WordPress gets every approved post as a NEW draft post (a revision becomes a separate draft titled "Revision: ..."); you publish.')
} else {
  $entry.adapter = 'read-only'; $entry.allow = @('read', 'draft')
  $why = switch ($stack) {
    'shopify' { 'Shopify: blog writes need an Admin API app token (not built yet), so drafts stay in the app for you to paste.' }
    'nextjs' { 'Next.js without the agent draft API: drafts stay in the app. To get site drafts, add the agent API (as on webtricker.com) to its repo.' }
    'headless-nextjs' { "Headless: Next.js renders the site$(if ($cdn) { " on $cdn" }) and WordPress$(if ($cmsHost) { " ($cmsHost)" }) is the CMS. With no agent draft API, drafts stay in the app. For site drafts, add the agent API to the Next.js repo (as on webtricker.com), or turn on the WordPress REST API with an application password on the CMS." }
    'unknown' { 'The stack was not recognised: audits and ready-to-paste drafts only.' }
    default { "$stack has no draft API the team can use yet: audits and ready-to-paste drafts only." }
  }
  $notes.Add($why)
}
$entry.leads = [ordered]@{ new_post = 'lead-marketing'; refresh = 'lead-seo'; audit = 'lead-seo'; fix = 'lead-developer' }
if ($stack -eq 'shopify' -or $stack -eq 'wordpress-woocommerce') { $entry.leads.offers = 'lead-ecommerce'; $notes.Add('Store: lead-ecommerce drafts listings, product research and store fixes; it reads sales numbers only from exports you save in ai-team\inbox\ecommerce\<id>\.') }
if ($Profile -eq 'affiliate') {
  $entry.leads = [ordered]@{ new_post = 'lead-ecommerce'; refresh = 'lead-seo'; audit = 'lead-seo'; fix = 'lead-developer'; offers = 'lead-ecommerce' }
  $notes.Add('Affiliate site: lead-ecommerce drafts the new posts (buying guides, comparisons), lead-seo refreshes and audits. Its rules file starts from rules.affiliate.example.md (affiliate disclosure, no invented prices, specs or ratings). The project gets the SEO growth playbook when you approve.')
}
if ($Owner -eq 'client') { $entry.leads.replies = 'lead-communication'; $notes.Add('Client site: private, so only Claude login and Private OK engines work on it. Add the client''s own NDA list to its rules.md.') }
$entry.schedule = @()
if (@('agent-api', 'wordpress') -contains $entry.adapter) { $entry.schedule = @('website_new_post', 'website_refresh') }
# An affiliate site gets the daily affiliate plan (a new post and a refresh, sites in turn) in place of the weekly two.
if ($Profile -eq 'affiliate') { $entry.schedule = @('affiliate_daily'); $notes.Add('Schedule: Affiliate daily (10:30, Sat to Thu): one new post by lead-ecommerce and one refresh by lead-seo a day, the affiliate sites in turn. Each draft waits for your Approve.') }
$notes.Add('Starts in dry-run: approved drafts only show what would be sent. Switch mode to live in targets.json after checking a few.')
if ($sitemapUrls -eq 0) { $notes.Add('No sitemap found: lead-seo should flag it in the first audit.') }
if (-not $robots.ok) { $notes.Add('No robots.txt found.') }
$steps.Add("Read $($entry.name)'s post list once it is approved: Settings > Targets > Read post lists. Then fill in state\targets\$Id\rules.md (voice, call to action, topics to avoid).")

$proposal = [ordered]@{
  id = $Id; url = $base; owner = $Owner; status = 'proposed'; inspected_at = (Get-Date).ToString('s')
  facts = [ordered]@{ stack = $stack; title = $title; language = $lang; cdn = $cdn; generator = $generator; wordpress = $wp; agent_api = $agentApi
    cms_host = $cmsHost; shopify_products_public = [bool]$shopProducts; sitemap_entries = $sitemapUrls; robots_txt = $robots.ok; rss = $rss; signals = @($signals) }
  entry = $entry; setup_steps = @($steps); notes = @($notes)
}
if ($Profile -eq 'affiliate') {
  $proposal.profile = 'affiliate'; $proposal.project = [ordered]@{ playbook = 'SEO growth'; kind = 'own' }
  $AmazonTag = $AmazonTag.Trim()
  if ($AmazonTag -match '^[A-Za-z0-9_.-]{1,60}-\d{2}$') { $proposal.affiliate = [ordered]@{ amazon_tag = $AmazonTag } }
  elseif ($AmazonTag) { Write-Host "Skipped -AmazonTag ${AmazonTag}: an Amazon tracking ID ends in -20 or similar; fill it in rules.md." }
}
$dir = Join-Path $Team 'state\targets\_proposals'
New-Item -ItemType Directory -Force $dir | Out-Null
$file = Join-Path $dir "$Id.json"
[IO.File]::WriteAllText($file, ($proposal | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding $false))
Write-Audit 'target_inspected' '' '' $Id '' "$stack, adapter $($entry.adapter)"
Write-Host "STACK: $stack$(if ($cdn) { " via $cdn" })"
foreach ($s in $signals) { Write-Host "  - $s" }
Write-Host "PROPOSAL: adapter $($entry.adapter), may $(@($entry.allow) -join ', '), $($entry.privacy), dry-run, schedules: $(if (@($entry.schedule).Count) { @($entry.schedule) -join ', ' } else { 'none (no write access)' })"
foreach ($n in $notes) { Write-Host "  NOTE: $n" }
foreach ($s in $steps) { Write-Host "  YOU: $s" }
Write-Host "Saved: state\targets\_proposals\$Id.json. Nothing is switched on until you press Approve setup in Settings > Targets."
