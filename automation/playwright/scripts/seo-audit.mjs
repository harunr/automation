// SEO audit: node scripts/seo-audit.mjs https://example.com [--max-links=25]
// Loads the page in a real browser (so JS-rendered content is seen), checks on-page SEO,
// robots.txt, sitemap.xml, and a sample of internal links. Writes JSON + Markdown to /seo/reports.
import { chromium } from 'playwright';
import { mkdirSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
const REPORT_DIR = join(__dirname, '..', '..', '..', 'seo', 'reports');

const args = process.argv.slice(2);
const url = args.find((a) => /^https?:\/\//.test(a));
const maxLinks = Number((args.find((a) => a.startsWith('--max-links=')) || '--max-links=25').split('=')[1]);
if (!url) {
  console.error('Usage: node scripts/seo-audit.mjs https://example.com [--max-links=25]');
  process.exit(1);
}

const origin = new URL(url).origin;
const findings = [];
const add = (severity, area, message, fix) => findings.push({ severity, area, message, fix });

async function head(u) {
  try {
    const r = await fetch(u, { method: 'GET', redirect: 'follow', signal: AbortSignal.timeout(15000) });
    return { status: r.status, text: r.ok ? await r.text() : '' };
  } catch (e) {
    return { status: 0, text: '', error: e.message };
  }
}

const browser = await chromium.launch();
const page = await (await browser.newContext({ userAgent: 'Mozilla/5.0 (SEO-Audit-Bot)' })).newPage();
const t0 = Date.now();
const resp = await page.goto(url, { waitUntil: 'load', timeout: 45000 });
const loadMs = Date.now() - t0;

const data = await page.evaluate(() => {
  const q = (s) => document.querySelector(s);
  const attr = (s, a) => q(s)?.getAttribute(a) || '';
  const headings = [...document.querySelectorAll('h1,h2,h3,h4,h5,h6')].map((h) => ({
    level: Number(h.tagName[1]),
    text: h.textContent.trim().slice(0, 100),
  }));
  const imgs = [...document.querySelectorAll('img')];
  const links = [...document.querySelectorAll('a[href]')].map((a) => a.href);
  const jsonld = [...document.querySelectorAll('script[type="application/ld+json"]')].map((s) => {
    try { return JSON.parse(s.textContent)['@type'] || 'unknown'; } catch { return 'INVALID_JSON'; }
  });
  return {
    title: document.title,
    description: attr('meta[name="description"]', 'content'),
    canonical: attr('link[rel="canonical"]', 'href'),
    robotsMeta: attr('meta[name="robots"]', 'content'),
    viewport: attr('meta[name="viewport"]', 'content'),
    lang: document.documentElement.lang,
    og: {
      title: attr('meta[property="og:title"]', 'content'),
      description: attr('meta[property="og:description"]', 'content'),
      image: attr('meta[property="og:image"]', 'content'),
    },
    twitterCard: attr('meta[name="twitter:card"]', 'content'),
    headings,
    imgCount: imgs.length,
    imgsMissingAlt: imgs.filter((i) => !i.hasAttribute('alt')).length,
    imgsNoLazy: imgs.filter((i) => i.loading !== 'lazy').length,
    links,
    jsonld,
    wordCount: document.body.innerText.split(/\s+/).filter(Boolean).length,
  };
});

// ---- Title / description
if (!data.title) add('high', 'title', 'Missing <title>.', 'Add a unique title of 30-60 characters with the primary keyword.');
else if (data.title.length < 30 || data.title.length > 60)
  add('medium', 'title', `Title length is ${data.title.length} chars.`, 'Aim for 30-60 characters so it is not truncated in results.');
if (!data.description) add('high', 'meta', 'Missing meta description.', 'Add a unique 70-160 character description.');
else if (data.description.length < 70 || data.description.length > 160)
  add('low', 'meta', `Meta description length is ${data.description.length} chars.`, 'Aim for 70-160 characters.');

// ---- Canonical / indexability
if (!data.canonical) add('medium', 'canonical', 'No canonical link.', 'Add <link rel="canonical"> pointing to the preferred URL.');
if (/noindex/i.test(data.robotsMeta)) add('high', 'indexing', `Meta robots contains noindex (${data.robotsMeta}).`, 'Remove noindex if this page should rank.');

// ---- Headings
const h1s = data.headings.filter((h) => h.level === 1);
if (h1s.length === 0) add('high', 'headings', 'No H1 found.', 'Add exactly one H1 describing the page.');
if (h1s.length > 1) add('medium', 'headings', `${h1s.length} H1 tags found.`, 'Use a single H1; demote others to H2.');
for (let i = 1; i < data.headings.length; i++) {
  if (data.headings[i].level - data.headings[i - 1].level > 1) {
    add('low', 'headings', `Heading level skips from H${data.headings[i - 1].level} to H${data.headings[i].level} ("${data.headings[i].text}").`, 'Keep heading levels sequential.');
    break;
  }
}

// ---- Images, mobile, social, schema, language
if (data.imgsMissingAlt) add('medium', 'images', `${data.imgsMissingAlt} of ${data.imgCount} images have no alt attribute.`, 'Add descriptive alt text (alt="" for purely decorative images).');
if (!data.viewport) add('high', 'mobile', 'No viewport meta tag.', 'Add <meta name="viewport" content="width=device-width, initial-scale=1">.');
if (!data.lang) add('low', 'lang', 'No lang attribute on <html>.', 'Add lang="en" (or the correct language).');
if (!data.og.title || !data.og.image) add('low', 'social', 'Open Graph title/image incomplete.', 'Add og:title, og:description, og:image for better sharing previews.');
if (!data.twitterCard) add('low', 'social', 'No twitter:card tag.', 'Add <meta name="twitter:card" content="summary_large_image">.');
if (!data.jsonld.length) add('low', 'schema', 'No JSON-LD structured data.', 'Add relevant schema (Organization, WebSite, Product, Article, BreadcrumbList).');
if (data.jsonld.includes('INVALID_JSON')) add('medium', 'schema', 'A JSON-LD block has invalid JSON.', 'Fix the syntax and validate with the Rich Results Test.');
if (data.wordCount < 300) add('low', 'content', `Only ${data.wordCount} words of visible text.`, 'Thin content may struggle to rank; expand where it makes sense.');
if (loadMs > 4000) add('medium', 'speed', `Page load event took ${loadMs} ms.`, 'Check images, render-blocking JS/CSS, caching and hosting. Run PageSpeed Insights.');
if (new URL(url).protocol !== 'https:') add('high', 'https', 'Page is not served over HTTPS.', 'Install a certificate and 301 redirect HTTP to HTTPS.');

// ---- robots.txt / sitemap
const robots = await head(`${origin}/robots.txt`);
if (robots.status !== 200) add('medium', 'robots.txt', `robots.txt returned ${robots.status || 'no response'}.`, 'Add a robots.txt that references your sitemap.');
else {
  if (/^\s*Disallow:\s*\/\s*$/im.test(robots.text)) add('high', 'robots.txt', 'robots.txt blocks the whole site (Disallow: /).', 'Remove this unless the site is intentionally hidden.');
  if (!/sitemap:/i.test(robots.text)) add('low', 'robots.txt', 'robots.txt does not reference a sitemap.', 'Add a Sitemap: line.');
}
const sitemap = await head(`${origin}/sitemap.xml`);
const sitemapAlt = sitemap.status === 200 ? sitemap : await head(`${origin}/sitemap_index.xml`);
if (sitemapAlt.status !== 200) add('medium', 'sitemap', 'No sitemap.xml or sitemap_index.xml found.', 'Generate a sitemap (Yoast/RankMath for WordPress, built-in for Shopify/Webflow) and submit it in Search Console.');

// ---- Internal link sample
const internal = [...new Set(data.links.filter((l) => l.startsWith(origin)).map((l) => l.split('#')[0]))].slice(0, maxLinks);
const broken = [];
for (const l of internal) {
  const r = await head(l);
  if (r.status === 0 || r.status >= 400) broken.push({ url: l, status: r.status });
}
if (broken.length) add('high', 'links', `${broken.length} broken internal link(s) in a sample of ${internal.length}: ${broken.map((b) => `${b.url} (${b.status})`).join(', ')}`, 'Fix or 301 redirect these URLs.');

await browser.close();

// ---- Output
const order = { high: 0, medium: 1, low: 2 };
findings.sort((a, b) => order[a.severity] - order[b.severity]);
const stamp = new Date().toISOString().slice(0, 10);
const slug = new URL(url).hostname.replace(/[^a-z0-9]/gi, '-');
mkdirSync(REPORT_DIR, { recursive: true });
const summary = { url, status: resp?.status(), loadMs, title: data.title, h1: h1s.map((h) => h.text), wordCount: data.wordCount, findings };
writeFileSync(join(REPORT_DIR, `${slug}-${stamp}.json`), JSON.stringify(summary, null, 2));

let md = `# SEO Audit: ${url}\n\nDate: ${stamp} | HTTP ${resp?.status()} | Load: ${loadMs} ms | Words: ${data.wordCount}\n\n`;
md += `Findings: ${findings.filter((f) => f.severity === 'high').length} high, ${findings.filter((f) => f.severity === 'medium').length} medium, ${findings.filter((f) => f.severity === 'low').length} low\n\n`;
md += '| Severity | Area | Issue | Fix |\n|---|---|---|---|\n';
for (const f of findings) md += `| ${f.severity} | ${f.area} | ${f.message} | ${f.fix} |\n`;
if (!findings.length) md += '| - | - | No issues found by automated checks | - |\n';
writeFileSync(join(REPORT_DIR, `${slug}-${stamp}.md`), md);

console.log(md);
console.log(`Saved to seo/reports/${slug}-${stamp}.md`);
