// Screenshot helper: node scripts/screenshot.mjs https://example.com
// Captures desktop and mobile full-page screenshots to /seo/reports for visual QA.
import { chromium, devices } from 'playwright';
import { mkdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
const OUT = join(__dirname, '..', '..', '..', 'seo', 'reports');
const url = process.argv.slice(2).find((a) => /^https?:\/\//.test(a));
if (!url) {
  console.error('Usage: node scripts/screenshot.mjs https://example.com');
  process.exit(1);
}
mkdirSync(OUT, { recursive: true });
const slug = new URL(url).hostname.replace(/[^a-z0-9]/gi, '-');
const browser = await chromium.launch();

for (const [label, ctxOpts] of [
  ['desktop', { viewport: { width: 1440, height: 900 } }],
  ['mobile', { ...devices['iPhone 13'] }],
]) {
  const ctx = await browser.newContext(ctxOpts);
  const page = await ctx.newPage();
  await page.goto(url, { waitUntil: 'networkidle', timeout: 45000 }).catch(() => {});
  const file = join(OUT, `${slug}-${label}.png`);
  await page.screenshot({ path: file, fullPage: true });
  console.log(`Saved ${file}`);
  await ctx.close();
}
await browser.close();
