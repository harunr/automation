# Build plan: AI team agents that work on any target (sites, projects, research)

webtricker.com is the first target built end to end. The core is generic.

Status: plan only, nothing built. Written 22 Dec 2026 from the code on main
(harunr/automation 3270071, Webtricker/webtricker-v2 55b93b7). Start building only on Mosharaf's yes.

## 0. Goal and fixed rules

Goal: one central command. From the Webtricker AI Team app (Command box or schedule) Mosharaf gives any lead a
job on any **target**: one of his own sites, a client site, a project (repo), or a research topic. Each lead
works on its own like a team member with its role (marketing writes, SEO audits and refreshes, developer specs
and fixes, growth researches and proposes). Agents prepare everything up to the last step; Mosharaf checks and
publishes or sends. Work keeps going when one engine or account runs out (fallback). webtricker.com is the first
target built end to end; adding the next site is a form in the app, not new code, as long as its type has an
adapter.

Rules that do not change:
- Agents draft only. Nothing publishes, deletes, deploys or pushes to main. Mosharaf publishes in the admin and
  runs `deploy.sh` himself.
- webtricker-v2: new branch from origin/main, draft PR, merge only on his yes. No server commands or DB
  writes/deletes by Claude. Never name or show the NDA agency client. No AggregateRating or self-made Review
  schema. No invented numbers, names or testimonials.
- Secrets live only in `/etc/webtricker.env` (VPS) and `ai-team\config\.env` (PC). Never in chat, screenshots,
  code or commits.

## 0b. Build phases (order agreed 22 Dec 2026; each phase is its own draft PR, merged only on his yes)

His feedback on 22 Dec comes first, because it makes the app usable every day:

| Phase | What | Status |
|---|---|---|
| 1 | Targets: any site, project, research; website drafts pushed unpublished after approval (Part B core) | draft PR #14 (+ webtricker-v2 #118) |
| 2 | Command as chat history: the Task box clears when a run starts; left sidebar of sessions (first command + date, newest first, kept after restart); each session keeps every command, its live progress and final result as a scrollable thread; several commands in one session run one after another by themselves | next |
| 3 | Home at a glance: what each lead and worker did today, what waits on him (approvals, logins, keys), what failed, next scheduled runs; one place to start the day | |
| 4 | Email approvals: agents draft the day's mails in the app; Approve = Zoho draft (unsent, as today); a separate per-mail **Approve & send via Zoho** button that sends only that mail, only when he presses it, after a confirm that shows recipient and subject. Agents never send on their own. | |
| 5 | Engines / Models screen and fallback chain (Part C, C1-C9) | |
| 6 | Reliability and safety P1 (Part E: Pause all, phone alerts, usage caps, job queue and target locks, audit log, self-test, restart recovery, injection guard, days off) | |
| 7 | Team coordination (1c): HANDOFF runner, per-target board, research mode | |
| 8 | Part E P2 (keys in Credential Manager, backup, update notice, stale drafts, log housekeeping) and the operating guide update | |

## 1. What exists today (checked in code)

webtricker.com (webtricker-v2):
- Blog posts are MongoDB documents (`src/models/Posts.ts`, `postType: "blog"`), with `published` (default
  `false`), `title`, `slug`, `content` (HTML), `excerp`, `description`, `seoTitle` (max 60), `seoDescription`
  (max 160), `focusKeyword`, `canonicalUrl`, `ogImage`, `thumnail`, `tags`, `category`, `seoScore`,
  `contentModifiedAt`.
- Admin API: `GET/POST /api/blogs`, `GET/PUT/DELETE /api/blogs/[slug]`. Auth is the `accessToken` cookie (JWT),
  `verifyAdmin` in `src/utils/validator.ts` allows roles admin, superAdmin, editor. All three can publish.
  There is no draft-only role and no revision field.
- Publishing a post calls `notifyIndexNow` (`src/lib/indexnow.ts`).
- Admin editor: `src/app/(private pages)/settings/blogs/` (list `AdminBlogsContainer.tsx`, form `BlogForm.tsx`,
  edit `[slug]/components/EditBlogPage.tsx`).
- Helpers to reuse: `src/lib/security/rateLimit.ts`, `sanitize.ts`, `guard.ts`.

AI team app (harunr/automation):
- Agents write draft JSON files to `ai-team\outbox\drafts\<date>\` (format in `ai-team\RULES.md`;
  `kind: blog_post` and `channel: website` already exist). Drafts tab approves into `outbox\approvals.csv`.
- Nothing sends a draft to any website. lead-seo writes reports and fix specs only.
- Engines (`ai-team\scripts\run-agent.ps1`):
  - Claude (claude.ai login, own config dir): reads files, web search/fetch, edits only outbox/logs/memory,
    uses workers. No shell, no push, no deploy (`config\agent-settings.json`).
  - Gemini API key and Antigravity (`agy`, Gemini Pro login, `gemini_auth: google_login`): text only, run in an
    empty temp folder; the runner turns json blocks into draft files. Antigravity is untested on his PC.
  - FreeLLMAPI (`OMNIROUTE_*`): text only, public work only.
- Key point for this plan: the write to the website is done by a PowerShell script after his approval, not by a
  model. So every engine can produce website drafts, and fallback keeps working.

## 1b. The core: targets (sites, projects, research)

A **target** is anything the team works on. Stored in `ai-team\config\targets.json` (committed, no secrets),
edited from a new **Targets** tab in the app (Add / Edit / Pause). Keys and passwords never go in this file:
the target names an env variable, and the value lives only in `ai-team\config\.env`.

```json
{
  "webtricker": {
    "name": "webtricker.com",
    "type": "site",
    "adapter": "agent-api",
    "site_url": "https://webtricker.com",
    "api_url": "https://webtricker.com/api/agent/blogs",
    "key_env": "WEBTRICKER_AGENT_TOKEN",
    "repo": "Webtricker/webtricker-v2",
    "privacy": "public",
    "owner": "own",
    "rules_file": "ai-team/state/targets/webtricker/rules.md",
    "leads": { "new_post": "lead-marketing", "refresh": "lead-seo", "audit": "lead-seo", "fix": "lead-developer" },
    "schedule": [ { "job": "new_post", "days": "TUE,THU", "at": "10:00" }, { "job": "refresh", "days": "WED", "at": "10:00" } ]
  },
  "client-example": {
    "name": "Client WordPress site",
    "type": "site",
    "adapter": "wordpress",
    "site_url": "https://example-client.com",
    "user_env": "CLIENTX_WP_USER",
    "key_env": "CLIENTX_WP_APP_PASSWORD",
    "privacy": "private",
    "owner": "client"
  },
  "outcomora-research": {
    "name": "Outcomora market research",
    "type": "research",
    "adapter": "none",
    "privacy": "public",
    "topics": ["executive OKR tools pricing", "AI agent dashboards"]
  }
}
```

Types and adapters (what the push step can do after his approval; every adapter creates drafts only):

| Type / adapter | What agents can prepare | How it lands | He does |
|---|---|---|---|
| site / `agent-api` (custom Next.js, e.g. webtricker.com) | new posts, revisions of old posts | unpublished draft / pending revision via the site's agent API (Part A) | Publish in admin |
| site / `wordpress` | posts, page text, SEO fields | REST API `status=draft` with a Contributor user + Application Password (Contributors cannot publish) | Publish in WP |
| site / `shopify` | blog articles, product copy | Admin API with least-privilege scopes, article `published=false`, product copy as a draft note | Publish in Shopify |
| site / `webflow` | CMS items | CMS API `isDraft: true` | Publish in Webflow |
| project / `pr` (any repo: MDX, Laravel, theme code) | spec, code fix, content files | v1: task spec + patch file in outbox; v2: script opens a branch and draft PR | Review, merge, deploy |
| site / `read-only` (any URL, any site without access) | audit, content plan, copy to paste | report + drafts in the app only | Paste or forward |
| research / `none` | research report with sources | `outbox\reports\<date>-<target>-research.md` | Read |

Any website works on day one as `read-only` (audit, plan, ready-to-paste drafts). Write access comes from
picking an adapter and putting the key in `.env`.

How the leads use targets:
- Command tab gets a **Target** box next to Agent (default: none). The task sent to the lead names the target,
  and `run-agent.ps1` adds the target's rules file, its recent notes and (for sites) its content snapshot.
  Text-only engines get the same, inside the prompt.
- Every draft JSON gets `"target": "<id>"`. Drafts tab and Team tab filter by target.
- Per-target memory: `ai-team\state\targets\<id>\` (git-ignored): `rules.md` (from a committed
  `rules.example.md`), `notes.md` (same NOTE: lines as team-notes, per target), `snapshot\` (content list).
- Research mode: lead-growth or lead-seo with a research target writes a report where every claim has a source
  URL and a date read; no drafts. Research targets are public unless marked private.
- Privacy: `owner: client` or `privacy: private` makes every job on that target private (Claude login and paid
  Gemini only, never FreeLLMAPI or a free key). Client targets get their own NDA list in `rules.md`.
- Independence: each lead keeps working on its own targets on schedule; lead-engineer reviews all drafts before
  he sees them, as today. Scheduled jobs come from each target's `schedule` list, so `register-tasks.ps1` makes
  one Windows task per target job (folder `WebtrickerAI\Targets`).

## 1c. Every role on every target, and the team works together

All eight leads work on any target, each in its own role, not only marketing and SEO:

| Lead (workers) | On a site target | On a project or research target |
|---|---|---|
| lead-engineer (checker) | routes multi-role jobs, reviews every draft, writes the day summary per target | same; splits a big ask into lead jobs |
| lead-seo (page-check, brief) | audit, briefs, revisions of old posts, schema/meta fix specs | keyword and AI-search research with sources |
| lead-marketing (writer) | new posts, page copy, social posts that promote the target's pages | campaign plans, post series |
| lead-developer (spec) | fix specs and patches for issues SEO or data found | specs, patches, later draft PRs |
| lead-data-ads (counter) | traffic/KPI reading from exports, weekly scorecard per target | numbers behind research, comparisons |
| lead-growth (jobscout) | offers, pricing, landing-page ideas, proposals for that client | market and competitor research, proposals |
| lead-collections (research, followups) | outreach emails that point to the target's new pages; client invoice reminders | prospect lists from research (drafts only) |
| lead-communication (triage) | replies to that client's mail and chats | summaries of mail about the project |

How they coordinate:
1. **lead-engineer routes.** A job given to lead-engineer with a target (for example "Launch a new white-label
   service page on webtricker.com") is split into lead jobs. On Claude runs it hands them over with the Agent tool
   (already allowed for every lead in `agent-settings.json`); each lead hands narrow jobs to its own workers.
2. **Hand-offs between leads.** Any lead may end its answer with up to 3 lines
   `HANDOFF: <lead> | <task>`. `run-agent.ps1` saves them to the target's board and runs them next, same target,
   one after another, then lead-engineer reviews. Limits: a chain stops after 3 hops or 6 runs a day per target,
   never hands back to the lead that started it, and Friday stays off. This works on every engine, because the
   runner (not the model) does the hand-off, so text-only engines join in too.
3. **Shared board per target.** `ai-team\state\targets\<id>\board.md`: one line per job
   `- <date> | <from> -> <to> | <task> | open/done | <draft or report file>`. Every lead reads it before work and
   marks its own job done. The Team tab and a new Board view in the Targets tab show it.
4. **Shared memory per target.** `notes.md` and `snapshot\` (section 1b) are read by every lead on that target,
   so SEO's audit feeds marketing's post, marketing's post feeds collections' outreach email, and data's numbers
   feed growth's proposal.
5. **One review gate.** Whatever chain ran, drafts reach Mosharaf only after lead-engineer (and
   worker-engineer-checker) checked them against RULES.md and the target's rules.

Example chain (one Command, lead-engineer, target webtricker):
`Plan and draft a new post about white-label Next.js builds for agencies, and an outreach email that links to it.`
→ lead-seo brief (worker-seo-brief) → lead-marketing post draft (worker-marketing-writer) → lead-collections
step-1 email draft pointing to the post → lead-engineer review → Drafts tab: 1 blog_post + emails, all draft-only.

## 2. Part A: webtricker-v2 agent draft API (first `agent-api` target) (PR 1, repo Webtricker/webtricker-v2)

Branch: `claude/agent-draft-api` from origin/main. Draft PR, his review, his merge, his deploy.

A1. Auth helper `src/lib/security/agentAuth.ts`
- `verifyAgent(req)`: reads `Authorization: Bearer <token>`, compares with `process.env.WEBTRICKER_AGENT_TOKEN`
  using `crypto.timingSafeEqual`. Missing env = every agent call returns 503 "agent API off".
- Rate limit with the existing `rateLimit.ts` (for example 60 calls an hour per token).
- Never accepts the admin cookie, and the admin routes never accept this token.

A2. Model change `src/models/Posts.ts` (no migration needed, Mongoose fields are optional)
- `source: { type: String, enum: ['human', 'ai-team'], default: 'human' }`
- `pendingRevision: { title, content, excerp, description, seoTitle, seoDescription, focusKeyword, faq,
  note, agent, createdAt }` (optional subdocument).
- `agentNote: String` (why the agent made it, shown in admin).

A3. Routes `src/app/api/agent/blogs/...`
- `GET /api/agent/blogs?status=all|published|draft&limit=` : list title, slug, published, seoScore,
  contentModifiedAt, updatedAt, word count. Read only.
- `GET /api/agent/blogs/[slug]` : one post, content included.
- `POST /api/agent/blogs` : create. Server forces `published=false`, `source='ai-team'`, `postType='blog'`,
  `featured=false`. Sanitizes `content` with `sanitize.ts`. Slug collision gets `-2`. Returns slug and the admin
  edit URL. No IndexNow call.
- `PUT /api/agent/blogs/[slug]` :
  - post unpublished and `source='ai-team'`: update fields in place (still forced unpublished);
  - post published (or made by a human): write `pendingRevision` only. Live content never changes.
- No DELETE, no publish flag, no category/tag creation (only existing ids), no media upload in v1
  (thumbnail as an existing URL or empty).
- Every call writes an `ActivityLog` entry (model exists) with agent name and slug.

A4. Admin UI
- `AdminBlogsContainer.tsx`: "AI draft" badge when `source='ai-team'` and unpublished; "Revision waiting"
  badge when `pendingRevision` exists; filter "AI drafts".
- `EditBlogPage.tsx`: when `pendingRevision` exists, a panel with a side-by-side diff (title, SEO fields,
  content) and two buttons: **Apply revision** (copies fields into the post, clears `pendingRevision`, sets
  `contentModifiedAt`; publish state unchanged) and **Discard**. Both use the normal admin cookie route.
- Publishing stays the existing Published toggle, only by an admin.

A5. Checks
- `pnpm build` and `pnpm lint` pass.
- Tests in `src/tests` (or a small script): no token = 401; wrong token = 401; POST with `published:true` is
  saved unpublished; PUT on a published post leaves `content` unchanged and fills `pendingRevision`; DELETE
  route does not exist (405); admin cookie on `/api/agent/*` = 401.

## 3. Part B: AI team app changes (PR 2, repo harunr/automation)

Branch: `claude/website-drafts`.

B1. Targets config `ai-team\config\targets.json` (from section 1b) and the **Targets** tab (add, edit, pause,
"Test access" button that calls the adapter's read endpoint). First entry shown below in its short form.
```json
{
  "webtricker": {
    "name": "webtricker.com",
    "site_url": "https://webtricker.com",
    "agent_api": "https://webtricker.com/api/agent/blogs",
    "token_env": "WEBTRICKER_AGENT_TOKEN",
    "repo": "Webtricker/webtricker-v2",
    "rules_file": "ai-team/state/targets/webtricker/rules.md",
    "owners": { "new_post": "lead-marketing", "refresh": "lead-seo", "audit": "lead-seo" },
    "public": true
  }
}
```
`state\targets\webtricker\rules.md` (private, git-ignored, from a committed `rules.example.md`): tone, banned names (NDA), no
AggregateRating/Review schema, no invented numbers, internal-link targets, CTA, categories and tag ids.

B2. Draft kinds (`ai-team\RULES.md`)
- `blog_post` (exists): add fields `project`, `slug`, `seo_title` (<=60), `seo_description` (<=160),
  `focus_keyword`, `excerpt`, `faq` (list of q/a), `category_id`, `tag_ids`, `content_html`.
- `blog_revision` (new): `project`, `slug` (existing post), the changed fields only, and `why`.
- Validator in `run-agent.ps1` save step: lengths, required fields, no `<script>`, NDA deny-list check, no
  `AggregateRating`/`"@type":"Review"`. A failing draft gets `risk_flags: ["invalid"]` and cannot be approved.

B3. Read tool for agents: `ai-team\scripts\target-snapshot.ps1 -Target webtricker`
- Calls `GET /api/agent/blogs?status=all` and writes `ai-team\state\targets\webtricker\snapshot\posts.json` plus one
  `.html` per post fetched on request. Runs before content runs, so every engine (also text-only ones) gets
  the post list and the post to refresh inside its prompt or files.

B4. Push script `ai-team\scripts\push-target-drafts.ps1` (one script, one adapter function per type; v1 ships `agent-api` and `wordpress`)
- Reads Approved rows in `approvals.csv` with `kind` blog_post or blog_revision, POSTs or PUTs to the
  target's `api_url` with the token from `.env`, marks the row `In site` with the returned slug and admin URL.
  Never retries a 4xx; logs status only, never the token. Added to the app's SCRIPTS allowlist.
- Optional, like Zoho: Settings > Automation "After I approve website drafts, send them to the site as
  unpublished drafts".

B5. Agents
- `lead-marketing.md`: section "Website posts": write `blog_post` drafts for a project from the content
  calendar, using the target's `rules.md`; hand variants to worker-marketing-writer on Claude runs.
- `lead-seo.md`: section "Refresh older posts": pick from `posts.json` by age and seoScore, check the live page
  with worker-seo-page-check, write `blog_revision` (title, meta, headings, FAQ, internal links), and one
  report line per post.
- Remove from both any wording that says they only write reports.

B6. Drafts tab UI (needs one rebuild)
- Preview for blog drafts: rendered HTML, SEO title/meta counters, FAQ list, and for revisions a before/after
  view (before from `posts.json`).
- Status `In site` with an "Open in admin" link. Filter by target.

B7. Schedule (from each target's `schedule` list; webtricker.com below)
- Tue and Thu 10:00 `website_new_post`: target-snapshot → lead-marketing "Draft one webtricker.com blog post from
  this week's content calendar." → lead-engineer review → push-drafts.
- Wed 10:00 `website_refresh`: target-snapshot → lead-seo "Refresh one older webtricker.com post." → lead-engineer
  review → push-drafts.
- Sunday 09:30 SEO report stays. `register-tasks.ps1` gets the two new tasks (Friday stays off).

B8. Command box examples (for the guide)
- lead-marketing: `Draft a webtricker.com blog post on white-label web development for agencies.`
- lead-seo: `Refresh the oldest webtricker.com blog post: title, meta, headings, FAQ.`
- lead-seo: `List 3 webtricker.com posts that need a refresh and why.`
- lead-engineer: `Check today's website drafts against the site rules before I approve.`

## 4. Part C: engine fallback (PR 2 or PR 3, harunr/automation)

Order after this work:
- Public work: FreeLLMAPI → Claude → Gemini Pro (Antigravity) → Gemini key 1 → Gemini key 2.
- Private work: Claude → Gemini key (only with `GEMINI_SEND_PRIVATE_FILES=true`) → Antigravity (only with
  `AGY_SEND_PRIVATE_FILES=true`). Private work never goes to FreeLLMAPI or a free key.

C1. `engines.json` becomes a list: `["omniroute","claude","agy","gemini","gemini2"]` with per-engine on/off,
  edited in Settings > AI engine (drag order or up/down buttons).
C2. Second Gemini key: `GEMINI_API_KEY_2` in `.env`; `Invoke-Gemini` takes the key name; a 429 or quota error
  moves to the next key.
C3. Antigravity test: press "Log in Gemini Pro (Antigravity)", run one public lead-marketing task with Engine
  "Gemini Pro only" (new Engine box option), check the draft is saved. Fix what fails.
C4. Paid Claude API key (optional, last resort): engine `claude-api` using `ANTHROPIC_API_KEY` in the AI team
  config dir only, off by default, with a monthly cap note in Settings.
C5. A second claude.ai login is not added unless Claude's terms allow it for this use.
C6. Output panel and Logs show every hop: "Claude: usage limit → Gemini Pro".
C7. **Engines / Models screen (Settings), so he can add engines without code.** `config\engines.json` becomes a
  list of engine entries (git-ignored; keys stay in `.env`, the entry only names the env variable):
```json
[
  { "id": "claude",     "type": "claude-login",      "on": true,  "private_ok": true },
  { "id": "freellmapi", "type": "openai-compatible", "on": true,  "private_ok": false,
    "base_url": "http://127.0.0.1:31415/v1", "key_env": "OMNIROUTE_TOKEN", "model": "auto" },
  { "id": "agy",        "type": "antigravity-login", "on": true,  "private_ok": false },
  { "id": "gemini1",    "type": "gemini-key",        "on": true,  "private_ok": false, "key_env": "GEMINI_API_KEY" },
  { "id": "gemini2",    "type": "gemini-key",        "on": false, "private_ok": false, "key_env": "GEMINI_API_KEY_2" },
  { "id": "openrouter", "type": "openai-compatible", "on": false, "private_ok": false,
    "base_url": "https://openrouter.ai/api/v1", "key_env": "OPENROUTER_API_KEY", "model": "<free model id>" }
]
```
  - Screen: list with on/off, up/down order (separately for public and private work), **Add engine** (type,
    name, base URL, which `.env` variable holds the key, model), **Test** (one tiny call, shows up/down and
    the reply time), and a "can use tools" / "text only" label per type.
  - `openai-compatible` covers FreeLLMAPI, OpenRouter, Groq, NVIDIA NIM, a local Ollama or LM Studio, and any
    other service that speaks `/v1/chat/completions`. The app never shows or stores the key itself; he types
    `NAME=value` into `.env`, the screen only checks that the variable is set.
  - `private_ok` is off by default for every free or unknown engine, so private and client work never goes there
    (his rule). Only engines he marks private_ok (Claude login, a paid key) get private jobs.
  - `run-agent.ps1` walks the list in order; a usage limit, 429, quota error, timeout or "no output" moves to the
    next engine, and the Output panel shows each hop.

C8. **Claude Pro now, Max later, no code change.** AI team Claude runs use the Claude Code command-line tool
  (CLI) with his claude.ai login, in the AI team's own folder (`%LOCALAPPDATA%\WebtrickerAI\claude`). The
  plan's limits follow whatever plan that login has. After he upgrades to Max: run `claude-login.ps1` (or the
  Today button), `/logout`, `/login` once; nothing else changes. Plainly: the Claude Code CLI must stay installed
  on the PC, because the claude.ai login only works through it (the Claude desktop or web app is not needed).
  Setup checks gain "Claude Code CLI installed and logged in" with the install command shown if missing:
```powershell
npm install -g @anthropic-ai/claude-code
claude --version
```

C9. **What each engine type can do (shown in the screen):** `claude-login` reads files, web search/fetch, uses
  workers, writes drafts itself. `claude-api` the same, paid per use. `antigravity-login`, `gemini-key`,
  `openai-compatible`: text only; the runner turns their answer into drafts, hand-offs and reports, so they still
  take part in every job, just without workers and without browsing.


## 5. Part D: next targets (MarkupMarvel, client sites, research)

- Each new site is one entry in `targets.json` added from the Targets tab; the adapter table in 1b says what it can do.
- Two adapters:
  - `api` (webtricker.com style): site exposes the agent draft API from Part A. Copy the A1-A4 code as a small
    module per site.
  - `pr` (content in the repo, e.g. MDX or WordPress theme files): lead-developer writes a task spec; a future
    script opens a branch and draft PR from approved drafts. Not in v1.
  - WordPress client sites: a WordPress user with the Contributor role and an Application Password; the push
    script creates posts with `status=draft` through the REST API. Contributors cannot publish.
- Client sites are private by default (Claude and paid Gemini only), and each has its own rules file and NDA
  list.
- Research: add a `research` target with topics; leads answer with sourced reports.

## 5b. Part E: reliability and safety (switch it on, walk away)

Goal: he starts the app, leaves, and work keeps going; anything that needs him reaches his phone; nothing
risky ever happens without him. P1 = build with the first target, P2 = right after.

| # | Item | How | Check |
|---|---|---|---|
| E1 (P1) | Keep awake (setup check) | His PC already has sleep set to Never. Setup only reads the power plan (`powercfg /query`) and warns if sleep or "Allow wake timers" changes; `register-tasks.ps1` sets WakeToRun on every task. The app does not change power settings. | Self-test shows sleep Never in green. |
| E2 (P1) | Auto-start and crash recovery | App adds itself to Windows startup (toggle). Every job gets a state file `state\jobs\<id>.json` (queued, running, done, failed) with the process id. On start the app marks running jobs whose process is gone as `interrupted`; a job that had made drafts is never rerun by itself, one that made nothing is retried once. | Kill the app mid-run, reopen: the job shows `interrupted`, no duplicate drafts. |
| E3 (P1) | Kill switch | **Pause all** button (top bar, red): writes `*` to `config\paused.txt`, stops the running job, skips every schedule and hand-off. **Resume** is manual only. Scheduled runs check it first. | Press Pause all during a chain: run stops, next scheduled run logs "paused", nothing new in Drafts. |
| E4 (P1) | Health watchdog | Runner writes `state\heartbeat.json` every 30 s while a job runs. App flags a job with no output for N s (exists) and an engine that failed 3 times in a row (turned off for 1 hour, shown in red on the Engines screen). | Point an engine at a wrong URL: after 3 failures it is skipped and shown red. |
| E5 (P1) | Phone alerts, only what needs him | Telegram to his own chat only (bot token and chat id already in `.env.example`); no email, since the app never sends mail. Alert types: blocker (login expired, key missing, target access failed), job failed after all engines, drafts waiting more than 24 h, morning summary line. Never routine progress. Settings: which alert types, quiet hours. | Expire a token on purpose: one Telegram message, not one per retry. |
| E6 (P1) | Usage caps and backoff | Engines screen per engine: daily run cap and optional monthly cap; 429 or quota errors back off (1, 5, 15 min) then fall through the list; usage today shown per engine. Claude usage limit message = Claude paused until the time it names. | Set a cap of 1 run on an engine: second job uses the next engine. |
| E7 (P1) | Job queue and locks | One queue for Command, schedules and hand-offs; at most 1 Claude job and 2 text-engine jobs at once (Settings); a per-target lock so two leads never write drafts or push to the same target at the same moment. | Start two jobs on the same target: the second waits, both finish. |
| E8 (P1) | Audit log | `logs\audit.csv`: time, job id, lead, engine, target, action (draft made, pushed to site, hand-off, approval, push result), file. App: Logs > Audit view with filters. Never contains keys or message bodies. | Run the 1c example chain: every step is a row. |
| E9 (P2) | Secrets out of plain text | Settings > Keys saves secrets in Windows Credential Manager through the app (Rust `keyring`), the runner passes them to scripts as environment variables for that run only; `.env` stays as fallback for anything not moved. Screen shows set / not set, never the value. Logs mask any 20+ character token-looking string. | Move one key, delete it from `.env`, the job still works; grep logs for it finds nothing. |
| E10 (P1) | Per-target permissions | Each target in `targets.json` has `"allow": ["read","draft","revise"]`. `publish`, `delete`, `send`, `deploy`, `merge` are not valid values at all, so they cannot be turned on. Push script refuses an action the target does not allow. | Remove `revise` from a target: a revision draft is refused at push, with a clear message. |
| E11 (P1) | Dry run | New targets start in `"mode": "dry-run"`: agents work and drafts appear, the push step only shows what it would send. He switches to `live` in the Targets tab after checking a few. | New target: approved draft shows "dry run, not sent to site". |
| E12 (P2) | Daily backup | 23:30 job zips `state\` (board, memory, targets, today-plan), `config\` (without `.env`) and `outbox\approvals.csv` to `D:\automation-backups\<date>.zip`, keeps 30 days; Settings > Restore picks a date. | Delete a board file, restore yesterday: it is back. |
| E13 (P1) | Self-test on start | Status screen on open: Claude CLI installed and logged in, each engine Test, each target access test, Zoho key, tracker, Outcomora token, disk space, power settings, git branch is main and up to date. Green / yellow / red with the one fix for each. | Rename `.env`: self-test shows red with the fix. |

| E19 (P1) | Restart recovery (Windows Update) | (1) App starts at Windows sign-in (Startup toggle, on by default) and opens to the tray. (2) Every Task Scheduler task gets "Run task as soon as possible after a scheduled start is missed" (`StartWhenAvailable`) plus WakeToRun, so a run missed during a restart happens right after. (3) On start the app reads `state\jobs\*.json`: jobs that were running are resumed from their last checkpoint (the step list of a chain, e.g. "seo brief done, marketing next") or marked `interrupted`; a step that already made drafts or pushed to a site is never run again. (4) One Telegram alert: "PC restarted at <time>; resumed: <jobs>; missed runs started: <runs>". (5) Setup shows his Windows Update active hours (read from the registry, read only) and suggests setting them to his work hours or pausing updates; the app never changes Windows settings itself. | Restart Windows mid-chain: after sign-in the app opens, the chain continues from the next step, one alert arrives, no duplicate drafts. |

Note on E19: after a Windows Update restart Windows waits at the sign-in screen, and the app and the Claude
login live in his user account, so work continues once he signs in. Two options he can choose himself, both
with a security trade-off: Task Scheduler "Run whether user is logged on or not" (Windows stores his password
for the task), or Windows automatic sign-in. The plan does not turn on either; the setup screen explains them.

Further recommendations (added):
- E14 (P1) **Prompt-injection guard.** Pages, mails and files an agent reads are data. The validator flags drafts
  that contain new links, email addresses, phone numbers or instructions not in the task or target rules, and
  marks them `risk_flags: ["injected?"]` so they cannot be bulk-approved.
- E15 (P2) **Update notice.** Self-test compares the local main with GitHub; if behind, the app shows "Update
  ready" with the exact commands (`git switch main`, `git pull`, and whether a rebuild is needed).
- E16 (P2) **Old drafts.** Drafts older than 7 days are marked stale and excluded from "Approve all"; time-bound
  ones (follow-ups, job posts) older than their `send_after` window get flagged.
- E17 (P2) **Log housekeeping.** Logs older than 60 days are zipped into the backup and removed from `logs\`.
- E18 (P1) **Friday and quiet hours.** One setting for days off and quiet hours used by schedules, hand-offs and
  alerts alike (Friday off is already the rule).

His rules stay as they are: agents only draft; he approves, sends, publishes, merges and deploys; never name or
show the NDA agency client; no invented numbers; no AggregateRating or self-made Review schema.

## 6. Numbered tasks (build order)

1. webtricker-v2: A1 auth helper + env check.
2. webtricker-v2: A2 model fields.
3. webtricker-v2: A3 four agent routes + activity log.
4. webtricker-v2: A4 admin badges, filter, revision panel.
5. webtricker-v2: A5 tests, `pnpm build`, `pnpm lint`, draft PR, stop for his review.
6. automation: 1b targets.json, `state\targets\<id>\` memory, Target box on Command, `target` field on drafts,
   run-agent.ps1 adds target rules/notes/snapshot to every engine's prompt.
6b. automation: Targets tab (add/edit/pause/Test access) + per-target schedule in register-tasks.ps1.
6c. automation: research mode (sourced report format, lead-growth and lead-seo instructions).
6d. automation: 1c coordination: HANDOFF lines in run-agent.ps1 (limits: 3 hops, 6 runs a day per target),
    per-target board.md + Board view, every lead's instructions get a "Working on a target" section and
    the role table, lead-engineer gets the routing rules.
7. automation: B2 draft fields + validator.
8. automation: B3 target-snapshot.ps1.
9. automation: B4 push-target-drafts.ps1 with `agent-api` and `wordpress` adapters + allowlist + optional auto push.
10. automation: B5 lead-marketing / lead-seo instructions.
11. automation: B6 Drafts tab preview + In site status.
12. automation: B7 schedule + register-tasks.
13. automation: C1-C3, C6-C9 engine list, Engines/Models screen (add, order, test), openai-compatible type,
    second Gemini key, Antigravity test path, Claude CLI setup check.
13b. automation: Part E P1 items (E1-E8, E10, E11, E13, E14, E18, E19), then P2 (E9, E12, E15-E17).
14. Docs: update the operating guide (website section, new engines) and README.
15. Rust tests + `node --check` + jsdom smoke test, draft PR, stop for his review.

## 7. Mosharaf's setup steps (once, after both PRs are merged)

Make a long random token on your PC (it is shown only in your own window):
```powershell
$b = New-Object byte[] 48
[Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($b)
[Convert]::ToBase64String($b)
```
Put it in both places yourself. On the VPS (you run this, as you do for deploys):
```bash
sudo nano /etc/webtricker.env        # add: WEBTRICKER_AGENT_TOKEN=<token>
```
On the PC, in `D:\automation\ai-team\config\.env`:
```
WEBTRICKER_AGENT_TOKEN=<same token>
GEMINI_API_KEY_2=<optional second key>
```
Deploy the website PR (restarts the app, which loads the new env):
```powershell
cd <your webtricker-v2 checkout>
git switch main
git pull
& "C:\Program Files\Git\bin\bash.exe" deploy/deploy.sh origin/main
```
Update the app and rebuild once (Drafts tab changes):
```powershell
cd D:\automation
git switch main
git pull
cd ai-team\desktop
npm install
npx tauri build
```
Install the new installer from `src-tauri\target\release\bundle\nsis\` over the old app, then:
```powershell
cd D:\automation
powershell -ExecutionPolicy Bypass -File ai-team\scripts\register-tasks.ps1
powershell -ExecutionPolicy Bypass -File ai-team\scripts\target-snapshot.ps1 -Project webtricker
```

## 8. Verification checklist

- [ ] `target-snapshot` lists webtricker.com posts (published and drafts).
- [ ] Command: lead-marketing new-post task on Auto makes one `blog_post` draft; Drafts tab preview looks right.
- [ ] Approve → `push-target-drafts` → admin shows the post with "AI draft" badge, unpublished, not on /blog.
- [ ] lead-seo refresh task makes a `blog_revision`; after approve, admin shows "Revision waiting"; live page
      unchanged until Apply revision.
- [ ] Apply revision updates the post; Discard clears it; publish state unchanged in both.
- [ ] Agent API with no token or a wrong token returns 401; DELETE not available.
- [ ] Same new-post task with Engine "Gemini only" and "FreeLLMAPI only" also makes a valid draft.
- [ ] Antigravity login test passes or the failure is written down.
- [ ] Add an `openai-compatible` engine from the screen (e.g. OpenRouter free model), Test shows "up", a public
      job runs on it; a private job skips it.
- [ ] Turn Claude off in the list: a public job falls through to the next engine with no error dialog.
- [ ] No NDA name, AggregateRating or Review schema in any draft (validator flags a planted test).
- [ ] Logs never contain the token.
- [ ] Targets tab: add a `read-only` target for any URL; lead-seo audit on it works with no keys.
- [ ] Add a `research` target; lead-growth report has a source URL for every claim.
- [ ] A `client` target job never runs on FreeLLMAPI or a free Gemini key.
- [ ] Drafts and Team tabs filter by target.
- [ ] The example chain in 1c runs from one Command: board shows 3 hand-offs, all done, drafts reviewed by
      lead-engineer, nothing sent or published.
- [ ] A hand-off loop is stopped at 3 hops; the same chain on Engine "Gemini only" still hands off.

## 9. Risks and how the plan handles them

- Token leak = someone can create unpublished drafts. Mitigation: drafts only, no publish/delete, rate limit,
  activity log; rotate the token in both places.
- Bad HTML in content: sanitized server side; preview in the app; you read before publishing.
- Thin or duplicate AI posts hurting SEO: one post at a time, lead-engineer review, your approval, topic list
  from the content calendar, refresh beats new when a post already covers the topic.
- Text-only engines write weaker posts (no web research, no workers): the Drafts tab shows the engine; you can
  reject and rerun on Claude.
- Free engines and private data: website posts are public work; client sites are private by default.
- Agents handing work in circles or burning quota: hop and daily limits, board shows every hand-off,
  Pause per lead or per target.
- Mongo schema drift: new fields are optional; old posts keep working.
- His approval in two places (app and admin) is intended: the app approval sends an unpublished draft, the admin
  Published toggle is the only publish.

## 10. Not in v1

Images (upload/generation), scheduling a publish time, service pages and portfolio items, the `pr` adapter's
automatic branch/PR (v1 writes spec + patch only), Shopify and Webflow adapters (table rows ready, code later). Each can follow once webtricker.com runs smoothly for a week.
