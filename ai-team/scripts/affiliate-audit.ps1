# One full audit of each affiliate site, for after a move to new hosting or a big change (run it yourself from
# Scripts; nothing runs it on a schedule). lead-seo reads each site's public pages and its post list, and writes
# outbox\reports\<today>-<site>-affiliate-audit.md and gap lines for the site's project. Reads only: nothing is
# changed on the sites. The fixes come later as drafts that wait for your Approve.
#   powershell -ExecutionPolicy Bypass -File ai-team\scripts\affiliate-audit.ps1
#   powershell -ExecutionPolicy Bypass -File ai-team\scripts\affiliate-audit.ps1 -Sites abestfive
param([string[]]$Sites = @())
. "$PSScriptRoot\lib.ps1"
Import-Env
$Sites = @($Sites | ForEach-Object { "$_" -split '[,;\s]+' } | Where-Object { $_ })
# Affiliate sites: those that run Affiliate daily or whose new posts go to lead-ecommerce.
$ids = @(Get-TargetIds | Where-Object {
  $t = Get-Target $_
  $t -and -not $t.paused -and "$($t.type)" -eq 'site' -and (@($t.schedule) -contains 'affiliate_daily' -or "$($t.leads.new_post)" -eq 'lead-ecommerce')
})
if ($Sites.Count) { $ids = @($ids | Where-Object { $Sites -contains $_ }) }
if (-not $ids.Count) { Write-Host 'No affiliate site found in config\targets.json (approve the sites in Settings > Targets first).'; exit 0 }
try { & "$PSScriptRoot\target-snapshot.ps1" } catch { Write-Log 'affiliate' "target-snapshot failed before the audit: $_" }
foreach ($id in $ids) {
  $task = @"
Affiliate site audit of target $id after a hosting move. Read only: open the home page, the main category pages, the
20 posts with the most Search Console impressions (ai-team\inbox\seo\$id\Pages.csv; if missing, the 20 newest in the
content list) and the footer. Check against the TARGET RULES (Amazon Associates part):
1. Site works: pages load over https, no broken layout, sitemap and robots.txt, canonical tags, no noindex by mistake.
2. Content: for every post in the content list, KEEP, MERGE (into which post), REWRITE or REMOVE with a 301 to which URL,
   with one reason each (thin, duplicate, off-niche, outdated). Use Search Console numbers where they exist.
3. Amazon links: tracking IDs seen in links (this site's own ID, old IDs, missing tag), shortened or redirect links,
   links to products the page says are discontinued.
4. Amazon rules: disclosure line on each post and in the footer, typed prices, Amazon product images, star ratings or
   review quotes, AggregateRating or Review schema.
5. SEO and AEO: titles, meta descriptions, H1, internal links, FAQ blocks, author and about pages, speed basics.
Write ai-team\outbox\reports\$Today-$id-affiliate-audit.md with a section per point and a table of posts
(slug | decision | reason). Then write ai-team\outbox\reports\$Today-$id-gaps.md, one gap per line, exactly
"- [P1] <gap> | <days> | <lead-name>" (lead-seo for content and SEO fixes, lead-ecommerce for new posts and niches,
lead-developer for theme or plugin code). Never invent a number; write "needs setup: <source>" where data is missing.
"@
  Write-Host "== $id"
  & "$PSScriptRoot\run-agent.ps1" -Agent lead-seo -Task $task -Target $id
}
Write-Host "Done: $($ids.Count) site(s). Reports are in outbox\reports; the gaps show on each site's project page."
