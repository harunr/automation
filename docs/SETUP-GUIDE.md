# Setup Guide: Your Automated Web Dev Workspace

Last updated: 2026-12-09

This guide covers what is already set up, what you need to do on your Windows machine, and how to add browser control so I can work more independently.

## 1. What is already done

Everything below is in your Automation folder.

| Item | Purpose |
|---|---|
| `CLAUDE.md` | Your stack, coding standards, SEO/security checklists and safety rules. I read it every session. Edit it any time. |
| `projects/` | One subfolder per platform: wordpress, woocommerce, shopify, laravel, webflow, framer, nextjs |
| `seo/reports/`, `security/reports/` | Where audit reports are saved |
| `automation/playwright/` | Playwright toolkit: SEO audit, passive security check, screenshot scripts |
| `.env.example` | Template for API keys. Copy to `.env`, never commit it |
| `.gitignore` | Keeps secrets, `node_modules`, `vendor` and reports out of git |

### What I tested and what I could not

- **security-check.mjs: tested.** I ran it against a local test server with a planted `.env` file. It refused to run without `--confirm-owner`, and it flagged the exposed `.env` plus the missing headers.
- **seo-audit.mjs and screenshot.mjs: syntax-checked only.** My sandbox cannot download npm packages or browsers (the registry is blocked), so I could not install Playwright and run them. They should work after the install in step 3, but treat the first run as a test and tell me about any error.
- **Plugin and connector directory search: returned nothing.** This may only mean the library had not loaded. Check the Plugins/Connectors screen in the app yourself (step 6).

## 2. What I can and cannot do on my own

I can write and edit code in this folder, run Node and Python in my sandbox, produce documents, run scheduled tasks and split work across helper agents.

I cannot reach your `localhost`, run PHP or Composer (not installed in my sandbox), or control a browser unless you connect a browser tool. Anything on your XAMPP you run yourself, then paste me the output or error.

## 3. Install Playwright on your machine (about 10 minutes)

1. Install Node.js LTS from https://nodejs.org (tick "Add to PATH").
2. Open PowerShell and run:

```powershell
cd "C:\xampp\htdocs\works\automation\Automation\automation\playwright"
npm install
npx playwright install chromium
```

3. Test it on a site you own:

```powershell
node scripts/seo-audit.mjs https://your-site.com
node scripts/security-check.mjs https://your-site.com --confirm-owner
node scripts/screenshot.mjs https://your-site.com
```

Reports appear in `seo/reports/` and `security/reports/`. Ask me to read them and fix the issues.

If a script errors, paste the message to me and I will fix the script.

## 4. Give me real browser control (the main upgrade)

My sandbox cannot open a browser. To let me click, fill forms, log in and inspect pages, connect one of these. Each option runs on your machine, so check what is available in your app version.

**Option A: Playwright MCP server (recommended for developers)**
Microsoft publishes an official `@playwright/mcp` package. It lets me drive a real browser: navigate, click, type, take screenshots, read the page. You add it to the app's MCP server settings with a command like `npx @playwright/mcp@latest`. The exact place to add it depends on your app version. Check the connector or developer settings, and the official docs at https://claude.com/docs/third-party/claude-desktop/overview. Your deployment is labelled as a third-party setup, so an administrator policy may control which MCP servers are allowed. If the option is missing or blocked, that is the likely reason.

**Option B: A Chrome browser extension from Anthropic (if offered for your app)**
It lets me work inside your own Chrome with your logged-in sessions. That is convenient for Webflow, Shopify admin and Framer, which need logins. It is also higher risk, because I would act as you in those accounts. Only use it with accounts you trust me on, and keep an eye on what I do.

**Option C: Use the scripts above**
No connector needed. You run the Playwright scripts, I read the reports and fix things. This is the safest start and already works for SEO and security audits.

My recommendation: start with Option C this week, add Option A once you are comfortable, and use Option B only for logged-in dashboard work.

## 5. Local development tools (for Laravel and WordPress)

Since PHP does not run in my sandbox, make sure your machine has:

1. **XAMPP** with Apache and MySQL (you already have this). Check PHP is 8.1 or newer for Laravel 10 and 11.
2. **Composer**: https://getcomposer.org/download/
3. **Git for Windows**: https://git-scm.com/download/win. Then run `git init` in the Automation folder so every change I make can be reviewed and undone.
4. **WP-CLI** (optional but very useful for WordPress): https://wp-cli.org
5. **Shopify CLI** and **Laravel installer** when you start those projects:

```powershell
npm install -g @shopify/cli
composer global require laravel/installer
```

**Webflow and Framer:** these are hosted visual tools with no local code. I can write custom embed code, CSS, JS and Framer code components or overrides for you to paste in, and (with a browser connector) help operate the editor.

## 6. Connectors and plugins to add

Open the Plugins/Connectors area in the app and add what you use. Suggested order:

1. **GitHub**: repos, issues, pull requests, code review.
2. **Your task tracker** (Asana, Jira, Linear, Trello, whichever you use).
3. **Google Drive / Gmail / Calendar**: client briefs, proposals, reminders.
4. **Slack**: notifications and client or team channels.
5. **SEO data**: Google Search Console and Google Analytics, if a connector exists. Otherwise export CSVs into `seo/` and I will analyse them.

For Shopify, Webflow and WordPress, if no connector exists, I can still use their REST APIs from scripts using tokens in your `.env` file.

## 7. Credentials and safety

- Copy `.env.example` to `.env` and fill it in on your machine only. Never paste keys into chat.
- Create **fine-grained, read-only tokens** first (GitHub, Shopify, Webflow). Widen only when needed.
- Use **staging sites and localhost** for anything that changes data. Take a backup before I run bulk changes on a real store or database.
- Run security checks **only on sites you own or have written permission to test**. My scripts are passive: headers, exposed files, cookies. They are not penetration tests.
- Commit to git before large edits so you can roll back.

## 8. Day-to-day playbook: what to ask me

| Task | What you say |
|---|---|
| New WordPress plugin | "Create a WooCommerce plugin that does X. Put it in projects/woocommerce/..." |
| Laravel feature | "Add a CRUD module for X with validation, policy and tests." |
| Bug fix | "This error happens on localhost: [paste]. Find and fix it in projects/..." |
| SEO audit | "I ran the SEO script for site X. Read the latest report and fix the high items." |
| SEO content | "Write meta titles and descriptions for these 20 URLs." |
| Security review | "Review this plugin folder for XSS, SQLi, CSRF and capability checks. Fix what you find." |
| Hardening | "Here is the security report. Give me .htaccess/Nginx header fixes and verify after." |
| Framer/Webflow animation | "Write a scroll-reveal animation component for Framer that respects reduced motion." |
| Recurring job | "Every Monday 9am, remind me to run SEO and security checks for my client sites." |

## 9. Suggested first-week plan

1. Day 1: install Node, Playwright, Git (steps 3 and 5). Run the three scripts on one of your own sites.
2. Day 2: send me the reports. Have me fix issues on a staging copy.
3. Day 3: add GitHub and your task tracker (step 6).
4. Day 4: try Playwright MCP (step 4, Option A) on a staging site.
5. Day 5: create custom skills for your most repeated work (your plugin boilerplate, Laravel module template, client report format), and add scheduled tasks.

## 10. Limits to keep in mind

- I do not run when this app is closed, except for scheduled tasks while the app is available.
- I can make mistakes. Review code before it goes live, especially security fixes and anything touching payments or customer data.
- Automated SEO and security scripts find common issues, not all issues. For client-critical or compliance work, use a full professional assessment.
