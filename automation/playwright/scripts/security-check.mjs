// Passive security check: node scripts/security-check.mjs https://your-site.com --confirm-owner
// Only for sites you own or have written permission to test.
// Does passive checks only: response headers, TLS redirect, and whether well-known
// sensitive paths are publicly reachable. No exploitation, no brute force, no fuzzing.
import { mkdirSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
const REPORT_DIR = join(__dirname, '..', '..', '..', 'security', 'reports');

const args = process.argv.slice(2);
const url = args.find((a) => /^https?:\/\//.test(a));
if (!url || !args.includes('--confirm-owner')) {
  console.error('Usage: node scripts/security-check.mjs https://your-site.com --confirm-owner');
  console.error('The --confirm-owner flag confirms you own this site or have written permission to test it.');
  process.exit(1);
}

const origin = new URL(url).origin;
const findings = [];
const add = (severity, area, message, fix) => findings.push({ severity, area, message, fix });
const get = async (u, opts = {}) => {
  try {
    return await fetch(u, { redirect: 'manual', signal: AbortSignal.timeout(15000), ...opts });
  } catch {
    return null;
  }
};

// ---- Headers
const res = await get(url, { redirect: 'follow' });
if (!res) {
  console.error('Could not reach the site.');
  process.exit(1);
}
const h = res.headers;
const needs = [
  ['strict-transport-security', 'high', 'Add HSTS: Strict-Transport-Security: max-age=31536000; includeSubDomains (only once HTTPS works everywhere).'],
  ['content-security-policy', 'medium', 'Add a Content-Security-Policy; start in report-only mode and tighten.'],
  ['x-content-type-options', 'medium', 'Add X-Content-Type-Options: nosniff.'],
  ['referrer-policy', 'low', 'Add Referrer-Policy: strict-origin-when-cross-origin.'],
  ['permissions-policy', 'low', 'Add a Permissions-Policy limiting camera, microphone, geolocation.'],
];
for (const [name, sev, fix] of needs) if (!h.get(name)) add(sev, 'headers', `Missing ${name} header.`, fix);
if (!h.get('x-frame-options') && !/frame-ancestors/i.test(h.get('content-security-policy') || ''))
  add('medium', 'headers', 'No clickjacking protection (X-Frame-Options or CSP frame-ancestors).', 'Add X-Frame-Options: SAMEORIGIN or CSP frame-ancestors.');
if (h.get('server') && /\d/.test(h.get('server'))) add('low', 'disclosure', `Server header reveals version: ${h.get('server')}`, 'Hide version info (ServerTokens Prod / server_tokens off).');
if (h.get('x-powered-by')) add('low', 'disclosure', `X-Powered-By reveals: ${h.get('x-powered-by')}`, 'Remove the header (expose_php=Off for PHP).');
const cookies = h.getSetCookie?.() || [];
for (const c of cookies) {
  const n = c.split('=')[0];
  if (!/;\s*secure/i.test(c)) add('medium', 'cookies', `Cookie "${n}" lacks Secure flag.`, 'Set Secure on cookies served over HTTPS.');
  if (!/;\s*httponly/i.test(c) && /sess|auth|token|login/i.test(n)) add('medium', 'cookies', `Session-like cookie "${n}" lacks HttpOnly.`, 'Set HttpOnly.');
}

// ---- HTTP -> HTTPS redirect
if (origin.startsWith('https://')) {
  const plain = await get(origin.replace('https://', 'http://') + '/');
  const loc = plain?.headers.get('location') || '';
  if (!plain || ![301, 302, 307, 308].includes(plain.status) || !loc.startsWith('https://'))
    add('high', 'tls', 'HTTP does not redirect to HTTPS.', 'Force HTTPS with a 301 redirect at server/CDN level.');
}

// ---- Exposed sensitive paths (read-only GET requests)
const paths = [
  ['/.env', /APP_|DB_|SECRET|PASSWORD|KEY=/i, 'critical'],
  ['/.git/HEAD', /^ref:/, 'critical'],
  ['/.git/config', /\[core\]/, 'critical'],
  ['/wp-config.php.bak', /DB_PASSWORD|DB_NAME/, 'critical'],
  ['/wp-config.php~', /DB_PASSWORD|DB_NAME/, 'critical'],
  ['/backup.zip', null, 'high'],
  ['/backup.sql', null, 'high'],
  ['/phpinfo.php', /phpinfo\(\)|PHP Version/i, 'high'],
  ['/storage/logs/laravel.log', /Stack trace|laravel/i, 'critical'],
  ['/telescope', /telescope/i, 'high'],
  ['/debug.log', null, 'medium'],
  ['/wp-content/debug.log', null, 'high'],
  ['/wp-json/wp/v2/users', /"slug"/, 'medium'],
  ['/xmlrpc.php', /XML-RPC server accepts POST/i, 'medium'],
  ['/readme.html', /WordPress/i, 'low'],
  ['/wp-content/uploads/', /Index of/i, 'medium'],
];
for (const [p, pattern, sev] of paths) {
  const r = await get(origin + p);
  if (!r || r.status !== 200) continue;
  const text = (await r.text()).slice(0, 4000);
  if (pattern && !pattern.test(text)) continue;
  if (!pattern && /text\/html/.test(r.headers.get('content-type') || '')) continue; // likely a soft 404
  add(sev === 'critical' ? 'critical' : sev, 'exposure', `${p} is publicly reachable (HTTP 200).`,
    p.includes('users') ? 'Restrict REST user enumeration (disable or require auth for /wp/v2/users).'
    : p.includes('xmlrpc') ? 'Disable XML-RPC unless needed (block at server level).'
    : 'Remove or block this path at the web server and rotate any secrets it may have exposed.');
}

// ---- Output
const order = { critical: 0, high: 1, medium: 2, low: 3 };
findings.sort((a, b) => order[a.severity] - order[b.severity]);
const stamp = new Date().toISOString().slice(0, 10);
const slug = new URL(url).hostname.replace(/[^a-z0-9]/gi, '-');
mkdirSync(REPORT_DIR, { recursive: true });
let md = `# Passive Security Check: ${url}\n\nDate: ${stamp} | HTTP ${res.status}\n\nScope: response headers, HTTPS redirect, cookies, publicly reachable sensitive paths. This is NOT a penetration test.\n\n`;
md += '| Severity | Area | Issue | Fix |\n|---|---|---|---|\n';
for (const f of findings) md += `| ${f.severity} | ${f.area} | ${f.message} | ${f.fix} |\n`;
if (!findings.length) md += '| - | - | No issues found by these passive checks | - |\n';
writeFileSync(join(REPORT_DIR, `${slug}-${stamp}.md`), md);
writeFileSync(join(REPORT_DIR, `${slug}-${stamp}.json`), JSON.stringify({ url, findings }, null, 2));
console.log(md);
console.log(`Saved to security/reports/${slug}-${stamp}.md`);
