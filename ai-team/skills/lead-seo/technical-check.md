# Technical SEO check of a site
Use when: technical, crawl, index, sitemap, robots, canonical, redirect, 404, hreflang, core web vitals, schema errors
About: site-level problems that stop pages from being found, with the fix and where to make it.

1. robots.txt: nothing important blocked; the sitemap line present.
2. sitemap.xml: loads, lists only live 200 pages with canonical URLs, lastmod real.
3. Index: from Search Console data (ai-team\inbox\seo\<project>\) pages crawled but not indexed, and why.
4. Canonicals and redirects: one version of each URL (https, www or not, trailing slash); no chains.
5. Broken links and 404s found in the crawl or the reports.
6. Each finding: severity, the exact fix, and whether it is content (draft) or code (HANDOFF to lead-developer).
