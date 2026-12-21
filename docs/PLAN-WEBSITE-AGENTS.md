# Build plan: AI team agents that work on websites (webtricker.com first)

Status: plan only, nothing built. Written 22 Dec 2026 from the code on main
(harunr/automation 3270071, Webtricker/webtricker-v2 55b93b7). Start building only on Mosharaf's yes.

## 0. Goal and fixed rules

Goal: from the Webtricker AI Team app (Command box or schedule), the agents write new blog posts and refresh
older posts on webtricker.com themselves. Mosharaf only checks and publishes. Work keeps going when one engine
or account runs out (fallback). Later the same pattern is used for MarkupMarvel and client sites.

Rules that do not change:
- Agents draft only. Nothing publishes, deletes, deploys or pushes to main. Mosharaf publishes in the admin and
  runs `deploy.sh` himself.
- webtricker-v2: new branch from origin/main, draft PR, merge only on his yes. No server commands or DB
  writes/deletes by Claude. Never name or show the NDA agency client. No AggregateRating or self-made Review
  schema. No invented numbers, names or testimonials.
- Secrets live only in `/etc/webtricker.env` (VPS) and `ai-team\config\.env` (PC). Never in chat, screenshots,
  code or commits.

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

## 2. Part A: webtricker-v2 agent draft API (PR 1, repo Webtricker/webtricker-v2)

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

B1. Project config `ai-team\config\projects.json` (new, committed, no secrets)
```json
{
  "webtricker": {
    "name": "webtricker.com",
    "site_url": "https://webtricker.com",
    "agent_api": "https://webtricker.com/api/agent/blogs",
    "token_env": "WEBTRICKER_AGENT_TOKEN",
    "repo": "Webtricker/webtricker-v2",
    "rules_file": "ai-team/state/memory/site-webtricker.md",
    "owners": { "new_post": "lead-marketing", "refresh": "lead-seo", "audit": "lead-seo" },
    "public": true
  }
}
```
`site-webtricker.md` (private, git-ignored, from a committed `.example`): tone, banned names (NDA), no
AggregateRating/Review schema, no invented numbers, internal-link targets, CTA, categories and tag ids.

B2. Draft kinds (`ai-team\RULES.md`)
- `blog_post` (exists): add fields `project`, `slug`, `seo_title` (<=60), `seo_description` (<=160),
  `focus_keyword`, `excerpt`, `faq` (list of q/a), `category_id`, `tag_ids`, `content_html`.
- `blog_revision` (new): `project`, `slug` (existing post), the changed fields only, and `why`.
- Validator in `run-agent.ps1` save step: lengths, required fields, no `<script>`, NDA deny-list check, no
  `AggregateRating`/`"@type":"Review"`. A failing draft gets `risk_flags: ["invalid"]` and cannot be approved.

B3. Read tool for agents: `ai-team\scripts\site-snapshot.ps1 -Project webtricker`
- Calls `GET /api/agent/blogs?status=all` and writes `ai-team\inbox\sites\webtricker\posts.json` plus one
  `.html` per post fetched on request. Runs before content runs, so every engine (also text-only ones) gets
  the post list and the post to refresh inside its prompt or files.

B4. Push script `ai-team\scripts\push-website-drafts.ps1`
- Reads Approved rows in `approvals.csv` with `kind` blog_post or blog_revision, POSTs or PUTs to the
  project's `agent_api` with the token from `.env`, marks the row `In site` with the returned slug and admin URL.
  Never retries a 4xx; logs status only, never the token. Added to the app's SCRIPTS allowlist.
- Optional, like Zoho: Settings > Automation "After I approve website drafts, send them to the site as
  unpublished drafts".

B5. Agents
- `lead-marketing.md`: section "Website posts": write `blog_post` drafts for a project from the content
  calendar, using `site-webtricker.md`; hand variants to worker-marketing-writer on Claude runs.
- `lead-seo.md`: section "Refresh older posts": pick from `posts.json` by age and seoScore, check the live page
  with worker-seo-page-check, write `blog_revision` (title, meta, headings, FAQ, internal links), and one
  report line per post.
- Remove from both any wording that says they only write reports.

B6. Drafts tab UI (needs one rebuild)
- Preview for blog drafts: rendered HTML, SEO title/meta counters, FAQ list, and for revisions a before/after
  view (before from `posts.json`).
- Status `In site` with an "Open in admin" link. Filter by project.

B7. Schedule (`config\schedule.json`)
- Tue and Thu 10:00 `website_new_post`: site-snapshot → lead-marketing "Draft one webtricker.com blog post from
  this week's content calendar." → lead-engineer review → push-drafts.
- Wed 10:00 `website_refresh`: site-snapshot → lead-seo "Refresh one older webtricker.com post." → lead-engineer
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

## 5. Part D: reusable project pattern (MarkupMarvel and client sites next)

- One entry per site in `projects.json`: name, site_url, agent_api (or `"mode": "pr"` for repo-based content
  such as MDX), token_env, repo, rules_file, owners, public/private.
- Two adapters:
  - `api` (webtricker.com style): site exposes the agent draft API from Part A. Copy the A1-A4 code as a small
    module per site.
  - `pr` (content in the repo, e.g. MDX or WordPress theme files): lead-developer writes a task spec; a future
    script opens a branch and draft PR from approved drafts. Not in v1.
  - WordPress client sites: a WordPress user with the Contributor role and an Application Password; the push
    script creates posts with `status=draft` through the REST API. Contributors cannot publish.
- Client sites are private by default (Claude and paid Gemini only), and each has its own rules file and NDA
  list.
- App: a project picker on Command and Drafts; Team tab shows per-project drafts.

## 6. Numbered tasks (build order)

1. webtricker-v2: A1 auth helper + env check.
2. webtricker-v2: A2 model fields.
3. webtricker-v2: A3 four agent routes + activity log.
4. webtricker-v2: A4 admin badges, filter, revision panel.
5. webtricker-v2: A5 tests, `pnpm build`, `pnpm lint`, draft PR, stop for his review.
6. automation: B1 projects.json + site rules example.
7. automation: B2 draft fields + validator.
8. automation: B3 site-snapshot.ps1.
9. automation: B4 push-website-drafts.ps1 + allowlist + optional auto push.
10. automation: B5 lead-marketing / lead-seo instructions.
11. automation: B6 Drafts tab preview + In site status.
12. automation: B7 schedule + register-tasks.
13. automation: C1-C3, C6 engine chain, second Gemini key, Antigravity test path.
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
powershell -ExecutionPolicy Bypass -File ai-team\scripts\site-snapshot.ps1 -Project webtricker
```

## 8. Verification checklist

- [ ] `site-snapshot` lists webtricker.com posts (published and drafts).
- [ ] Command: lead-marketing new-post task on Auto makes one `blog_post` draft; Drafts tab preview looks right.
- [ ] Approve → `push-website-drafts` → admin shows the post with "AI draft" badge, unpublished, not on /blog.
- [ ] lead-seo refresh task makes a `blog_revision`; after approve, admin shows "Revision waiting"; live page
      unchanged until Apply revision.
- [ ] Apply revision updates the post; Discard clears it; publish state unchanged in both.
- [ ] Agent API with no token or a wrong token returns 401; DELETE not available.
- [ ] Same new-post task with Engine "Gemini only" and "FreeLLMAPI only" also makes a valid draft.
- [ ] Antigravity login test passes or the failure is written down.
- [ ] No NDA name, AggregateRating or Review schema in any draft (validator flags a planted test).
- [ ] Logs never contain the token.

## 9. Risks and how the plan handles them

- Token leak = someone can create unpublished drafts. Mitigation: drafts only, no publish/delete, rate limit,
  activity log; rotate the token in both places.
- Bad HTML in content: sanitized server side; preview in the app; you read before publishing.
- Thin or duplicate AI posts hurting SEO: one post at a time, lead-engineer review, your approval, topic list
  from the content calendar, refresh beats new when a post already covers the topic.
- Text-only engines write weaker posts (no web research, no workers): the Drafts tab shows the engine; you can
  reject and rerun on Claude.
- Free engines and private data: website posts are public work; client sites are private by default.
- Mongo schema drift: new fields are optional; old posts keep working.
- His approval in two places (app and admin) is intended: the app approval sends an unpublished draft, the admin
  Published toggle is the only publish.

## 10. Not in v1

Images (upload/generation), scheduling a publish time, service pages and portfolio items, the `pr` adapter,
WordPress client sites. Each can follow once webtricker.com runs smoothly for a week.
