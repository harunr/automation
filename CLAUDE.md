# CLAUDE.md - Automation Workspace

This file is read at the start of every session. Keep it short and current.

## Role

Act as lead architect and senior developer for web and app work. Be direct, propose a plan for non-trivial work, then build it. Prefer small, reviewable changes over big rewrites.

## Stack

WordPress, WooCommerce, Shopify (Liquid, Admin API), Laravel (PHP), Webflow, Framer / Framer Motion, Next.js, Nuxt.js, Vue.js, Node.js, NestJS, Python, REST/GraphQL API development, plugin development.

Daily recurring work: client site builds, bug fixes, plugin development, SEO audits and fixes, security debugging and hardening.

## Folder layout

- `projects/<platform>/<client-or-project>/` - one folder per project
- `seo/reports/` - SEO audit output (generated, git-ignored)
- `security/reports/` - security check output (generated, git-ignored)
- `automation/playwright/` - Playwright toolkit and scripts
- `docs/` - guides and runbooks
- `snippets/` - reusable code (plugin boilerplate, Laravel modules, etc.)

## Environment facts

- User machine: Windows 11. This repo is cloned at `D:\automation` (the AI team app runs from there). XAMPP at `C:\xampp` is used for local PHP/WordPress sites.
- My sandbox shell is Linux with Node 22, Python 3.10, git. It has NO PHP or Composer by default. PHP/Laravel/WordPress code is written here but the user runs it on XAMPP at `http://localhost/works/automation/Automation/...`.
- The sandbox cannot reach the user's localhost. For localhost testing, ask the user to run the command and paste the output, or use a Playwright/browser connector that runs on the user's machine.

## Coding standards

- WordPress/WooCommerce: follow WordPress Coding Standards. Prefix everything. Escape output (`esc_html`, `esc_attr`, `esc_url`, `wp_kses_post`), sanitize input, verify nonces, check capabilities, use `$wpdb->prepare`. Use hooks, never edit core or third-party plugins directly.
- Laravel: PSR-12, form requests for validation, policies/gates for authorization, Eloquent with eager loading, migrations for every schema change, no raw unbound SQL.
- JS/TS: TypeScript where the project supports it, ESLint/Prettier defaults, no unused dependencies.
- Shopify: Liquid sections/blocks, no hardcoded store data, use metafields and the Admin API with least-privilege scopes.
- Webflow/Framer: code is custom embed/override only. Keep animations performant (transform/opacity), respect `prefers-reduced-motion`.
- Every new plugin/module gets a short README with install and usage.

## SEO standards

Check title, meta description, canonical, H1 structure, headings order, image alt text, Open Graph/Twitter tags, robots.txt, sitemap.xml, structured data (JSON-LD), internal/broken links, Core Web Vitals, mobile viewport, hreflang where relevant. Report findings with severity and a concrete fix for each.

## Security standards

Check HTTP security headers, TLS, exposed files (`.env`, `.git`, backups, `wp-config` copies, `phpinfo`), directory listing, XSS/SQLi/CSRF/IDOR patterns in code, outdated plugins/core, weak auth, file upload handling, user enumeration, XML-RPC, debug mode in production. Explain the risk, show the fix, and verify the fix.

## Safety rules (hard rules)

1. Never touch a live/production site, database or store without explicit confirmation in that message. Default to staging or localhost.
2. Never print, log or commit secrets. Read them from `.env`. Never paste credentials into chat.
3. Security testing is only on sites the user owns or has written permission to test. Passive checks (headers, public files, config review) are fine. No exploitation, brute force, or denial-of-service tests. Ask if ownership is unclear.
4. Before destructive actions (delete, overwrite, DB changes, force push, bulk edits via API), state what will change and ask first. Take a backup or git commit before large edits.
5. Do not install or run unknown third-party scripts. Prefer official packages.

## Working style

- For anything non-trivial: short plan first, then build, then verify (run it, test it, re-read the diff).
- Ask one focused question when truly blocked; otherwise choose a sensible default and say so.
- Save finished deliverables in this folder. Keep scratch work out of it.
- Keep replies concise. Lead with the result, then what the user needs to do next.

## AI team (ai-team/)

The `.claude/agents/` folder holds the Webtricker AI team (lead-engineer plus 9 leads, and 19 workers). When one of
those agents runs, it follows `ai-team/RULES.md`: agents draft only, never send, post, push or deploy (some app
scripts send or publish one item after Mosharaf presses Approve; see `ai-team/README.md`); never name
the NDA agency client; private data stays in git-ignored `ai-team/` folders. Scheduled runs use
`ai-team/config/agent-settings.json` for their permissions. See `ai-team/README.md`.
