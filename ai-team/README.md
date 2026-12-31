# Webtricker AI team (ai-team/)

One Lead Engineer agent routes work to nine lead agents (19 workers under them). Agents **draft**; nothing leaves
the PC until you press Approve. Agents themselves never send, post, comment, apply, push or deploy. After your
Approve, some scripts do act for you: one email from Zoho (Approve and send), a Facebook Page post, a LinkedIn post
(through Outcomora), a WordPress or webtricker.com publish where you ticked "Publish after my Approve", a YouTube
upload when you press Upload, and a GitHub PR when you press Open the PR. LinkedIn requests and comments, Easy Apply,
personal Facebook posts, sign-ups and site job applications stay yours.

The app lives in `D:\automation` on your PC (a clone of `harunr/automation`); every command below runs from there.

**Email repeat guards (as the code works today):** 3 days (no second Zoho draft or send to the same address,
`zoho-make-drafts.ps1` and `zoho-send-one.ps1`), 4 days (agents draft no new email to someone mailed in that time,
`RULES.md`), 7 days (the app refuses to approve a second email to the same person), 30 days (the `already_mailed`
flag on a first email to someone already emailed, with no reply since).

Full manual: "Webtricker AI Automation Team: Setup Guide" (Claude Doc).

## What is where
- `.claude/agents/` (repo root): 10 leads and 19 workers. `lead-engineer` routes and reviews; collections, communication,
  data-ads, developer, ecommerce, growth, marketing, seo and video do the work.
- `ai-team/RULES.md`: hard rules and the draft format every agent follows.
- `ai-team/config/agent-settings.json`: what scheduled agent runs may do. Used only by `run-agent.ps1`,
  so your own Claude Code sessions in this repo are not restricted by it.
- `ai-team/config/schedule.json`: which agents run in each daily and weekly run.
- `ai-team/scripts/`: runner, Zoho, Outcomora and Task Scheduler scripts (PowerShell).
- `ai-team/state/`: shared memory. Real files are git-ignored; only `*.example.*` templates are committed.
- `ai-team/inbox`, `outbox`, `logs`: created on first run, git-ignored (lead data never goes to GitHub).
- `ai-team/desktop/`: the desktop app (command box, draft approvals, logs). See its README.

## 1. Fill in your private files (20 min)
Copy each template and fill it in. These copies are git-ignored and stay on your PC.
```powershell
cd <this repo>\ai-team\state\memory
Get-ChildItem *.example.md | ForEach-Object { Copy-Item $_ ($_.Name -replace '\.example','') }
Copy-Item ..\suppression.example.csv ..\suppression.csv
Copy-Item ..\..\config\.env.example ..\..\config\.env
```
Fill `nda-deny-list.md` first. Then `company-facts.md` (your Upwork record and the jobs phone number),
`offers.md` (the offer ladder from Outcomora's Automation 90D tab), `case-studies.md`, `targets.md`.

## 2. Zoho key for this PC (15 min)
The Zoho drafts made from Claude chat use Claude's own Zoho connector. These scripts need their own key.
1. Zoho API Console, add a **Self Client**.
2. Generate a code with scopes:
   `ZohoMail.messages.CREATE,ZohoMail.messages.READ,ZohoMail.accounts.READ,ZohoMail.folders.READ`
3. Exchange it for a refresh token (shown on the Self Client page). Put client id, secret and refresh
   token in `ai-team\config\.env`.
4. `powershell -ExecutionPolicy Bypass -File ai-team\scripts\zoho-test.ps1`
   It saves one test draft to yourself and prints your accountId (put it in `ZOHO_ACCOUNT_ID`).

## 2b. Claude login for the AI team (5 min, once)
AI team runs use their own Claude Code folder (`%LOCALAPPDATA%\WebtrickerAI\claude`), so the env block in your
personal `~\.claude\settings.json` (a gateway such as OmniRoute, tokens, model) never applies to them and your
private files only go to Anthropic. Log in there once with your claude.ai account:
```powershell
powershell -ExecutionPolicy Bypass -File ai-team\scripts\claude-login.ps1
```
Type `/login`, sign in, then `/exit` (or press **Log in Claude for the AI team** on the app's Today screen).
Runs refuse Claude, and fall back to Gemini, if the repo's own Claude settings point to another route or Claude
reports an API key or a non-Anthropic model.

## 2c. Your Claude Code skills, MCP, connectors and memory in AI team runs (5 min)
AI team Claude runs use their own Claude folder, so they do not see your personal Claude Code setup until you
share parts of it. Pick what to share in `config\claude-extras.json` (copied from `claude-extras.example.json`
on first run), then run:
```powershell
powershell -ExecutionPolicy Bypass -File ai-team\scripts\claude-team-setup.ps1
```
(or Scripts > `claude-team-setup` in the app). It:
- imports your personal `CLAUDE.md` and links your personal skills (`~\.claude\skills`, edits carry over);
- loads the plugins you list (`"plugins": ["marketing", "small-business"]`) and the user MCP servers you list
  from `~\.claude.json` (`"mcp_servers": ["name"]`), copied to `%LOCALAPPDATA%\WebtrickerAI\claude`, never into the repo;
- keeps your claude.ai connectors on (`"connectors": true`): they come with the same claude.ai login;
- starts Claude once, lists every MCP tool and allows only read-only ones (search, list, get, read). Runs use
  `dontAsk`, so send, post, create, update, delete and pay tools are refused. The list is in
  `logs\<date>\claude-team-setup.md`; add a tool to `allow_tools` or `block_tools` and run it again.
It never reads `~\.claude\settings.json`, so the OmniRoute env block there never reaches AI team runs.
Run it again after you add a skill folder, plugin, MCP server or connector.

**Shared memory for every engine:** after each run, `run-agent.ps1` adds one line to
`state\memory\team-notes.md` (the DONE line and the drafts made) plus any `NOTE:` lines the agent wrote. The next
run of any engine (Claude, Gemini, FreeLLMAPI) gets the recent lines that fit it, so it does not redo work.
Gemini and FreeLLMAPI get only the files each agent needs (`config\agent-context.json`), and FreeLLMAPI and a free
Gemini key get notes without email addresses. You can add your own line, e.g.
`- 2026-12-21 11:00 mosharaf NOTE: no follow-ups to Retention Control until January`.

## 3. First agent test (week 1)
```powershell
.\ai-team\scripts\zoho-fetch-inbox.ps1
.\ai-team\scripts\run-agent.ps1 -Agent lead-communication -Task "Triage today's inbox and draft replies."
```
Read `ai-team\outbox\reports\<today>-inbox.md` and the drafts in `ai-team\outbox\drafts\<today>\`.
Edit `.claude\agents\lead-communication.md` until 3 runs in a row need no edits.

## 4. Approval queue
- Until Outcomora's agent API is deployed: leave `OUTCOMORA_URL` empty. Drafts go to
  `ai-team\outbox\approvals.csv`. Set Status to `Approved` or `Rejected` in Excel and save.
  `zoho-make-drafts.ps1` turns Approved emails into Zoho **drafts**. You send from Zoho.
- After the Outcomora PR is merged and deployed: set `OUTCOMORA_URL` and `AGENT_TOKEN`
  (the same value as `AGENT_TOKEN` in Outcomora's environment). Approve on the Automation 90D tab.

## 4a. Approve, reject and undo

- **When you approve an email** (Settings > Approvals): either it becomes a Zoho draft that you send (the default), or the app sends it from your Zoho 10 seconds after you press **Approve and send**. Undo stops it. Only that one email is sent. The daily cap (`MAX_SENDS_PER_DAY`, default 6), the suppression list and the one-email-per-person check still apply. Posts, job applications and website drafts are never sent or published by the app.
- **Reject** asks what should change (Wrong person, Facts are wrong, Tone is off, Too long, Not now, or your own words). The reason stays on the draft and goes into team memory as a NOTE, so that lead reads it on its next runs.
- **Undo** puts an approved or rejected draft back in Waiting for you, unless it is already in Zoho Drafts or sent.
- On Command, every finished run has **Run again** (the same agent or script, task and files) and **Copy output**.

## 4b. Outreach log stays current by itself
`ai-team\scripts\zoho-sync-outreach.ps1` reads your Zoho **Sent** folder (read only: it never sends, drafts,
moves or deletes) and adds new rows to `state\memory\outreach.md`: date (Dhaka) | name | email | step | status.
Step counts up per address; a mail with "close the loop" or "last email" gets `sent, closed`. Rows you already
wrote by hand (same date and address) are not added again. It runs before the morning and night runs, and from
the desktop app's Scripts list. Mail to your own domains is skipped; add other addresses or `@domain` lines to
`state\outreach-skip.txt` to skip them too. First run looks back 7 days (`-Days 14` for more).
```powershell
.\ai-team\scripts\zoho-sync-outreach.ps1
```

## 4d. Sent mail, bounces, replies and follow-ups (daily mail check)

Every morning and night `scripts\zoho-check.ps1` reads your Zoho **Inbox, Sent and Drafts** (read only: it never
sends, moves, marks or deletes mail) and matches them with the leads you emailed:

- A draft whose mail is already in Zoho Sent turns **Sent** and leaves the Approved list. A leftover pending version
  of the same mail is rejected.
- A bounce notice in the Inbox puts the address on `state\suppression.csv` and marks the lead **Dropped** in
  Leads_Final. No agent drafts to it again, and its waiting drafts are rejected.
- A reply from a lead stops its follow-ups: waiting follow-ups to that person are rejected (answer the reply).
- A Zoho draft to someone you have already emailed since is listed as "delete this Zoho draft" (the app never
  deletes it for you).
- **Work tab > Follow-ups and mail check** shows who is due their next email, who is coming up, replies and bounces.
  **Check Zoho now** runs it at once. **Drop a lead** (or **Drop lead** on a draft) is for a lead who declined or is
  a bad lead.
- Approving a second email to the same person within 7 days, or to someone Zoho Sent shows you already emailed, is
  refused with the reason. Reject the other version first if the new one is better.
- "I posted it", "I applied", "I sent it" on a draft also mark that draft Sent.

Run it by hand:

```powershell
cd D:\automation
powershell -ExecutionPolicy Bypass -File ai-team\scripts\zoho-sync-outreach.ps1
powershell -ExecutionPolicy Bypass -File ai-team\scripts\zoho-check.ps1
```

## 4e. Today's to-do (Morning, Midday, Evening) and the end of day

Every scheduled run starts by building today's to-do (`scripts\todo-build.ps1`, saved in `state\todo\<date>.json`):
- one item for each agent job of a run that is due today, in that run's session
- one item for each item in today's plan (Outcomora 90D, Plan_3_6M), in its lead's session, with P1 (overdue or due today), P2 (due within 3 days, or a job waiting on you) or P3
- open P1 work the night run carried over from yesterday

`config\todo-rules.json` sets the sessions, which lead's items go to which session, the priorities and how many items a session works (3).

After its own agent jobs, the morning, midday and evening run each work that session's waiting plan items with their lead, P1 first (`scripts\todo-work.ps1`). Leads research, plan and draft only. An item with drafts moves to Ready for review, an item with no drafts to Done, and a failed one to Blocked with the reason.

On Today you see the three columns. **Start now** or **Try again** runs one item with its lead, **Review** opens its drafts, and **Mark done** is for work you did yourself. A plan item you mark Done on the plan list counts as done here too.

The 23:00 night run also sends the **Review backlog digest** (`scripts\backlog-digest.ps1`, read only): how many
drafts wait for you, how many over 24 hours and over 7 days, and approved drafts not out yet, by kind. It goes to
Telegram (alert kind "summary") and `outbox\reports\<date>-backlog.md`; Scripts > backlog-digest runs it at once.

The 23:00 night run saves the end-of-day summary (done, still open, blocked, and each blocker) and carries open P1 items to tomorrow (`scripts\todo-eod.ps1`). Nothing is sent by any of these.

## 4c. Your Google Sheets tracker and Outcomora get the same updates
- **Outcomora:** each outreach sync sends that day's sent-mail count to the Automation 90D KPIs
  (`/api/agent/metrics`), and the night run sends the full KPI row. Needs `OUTCOMORA_URL` and `AGENT_TOKEN`.
- **Tracker (Google Sheet):** `push-tracker.ps1` keeps the tracker up to date by itself after the morning, midday,
  evening and night runs (and right after you press **Done** on a Plan_3_6M item):
  - its own three tabs ("AI Outreach Log", "AI Decisions", "AI Daily KPIs") get new rows at the bottom, as before;
  - your own tabs get updated by the rules in `config\tracker-rules.json`, but only after you approve each tab once
    in the app (**Settings > Tracker**): Outreach_Log (one row per email you send), Leads_Final (Contacted?, Replied?,
    Status, Next action, found by Email), Send_Queue (Sent?, Status by Email and Email#), Replies_To_Handle (a row per
    reply from someone you emailed), Applications and Content_Calendar and LinkedIn_Requests (drafts you approved),
    Weekly_KPI (each finished day's numbers added to that week's ACTUAL row) and Plan_3_6M (Done?).
  - Safety: rows are found by key columns and never deleted; the header row and formula cells are never written; only
    the listed columns change; only events from the day you approved a tab are sent (no back-fill); at most 200
    changes per call; every changed cell goes to the **AI Change Log** tab with its old value, and **Undo** in
    Settings > Tracker puts a batch back (cells changed since are left alone, added rows stay).
  - **Read the sheet's columns** (`tracker-schema.ps1`) reads tab names and headers only and shows which columns
    each rule needs; a missing column is skipped.

### 5c. Tracker script setup and redeploy
Once: in the tracker sheet open Extensions > Apps Script, paste all of `ai-team\integrations\tracker-append.gs`,
Save, set the script property `TRACKER_SECRET` (and `TRACKER_SHEET_ID` if the script is not bound to the sheet),
Deploy > New deployment > Web app (Execute as: Me, Who has access: Anyone), then put `TRACKER_WEBHOOK_URL` and
`TRACKER_WEBHOOK_SECRET` in `config\.env`.
After a new version of the file: paste it over the old code, Save, then Deploy > Manage deployments > pencil (Edit)
> Version: **New version** > Deploy. The web app URL stays the same, so `.env` does not change.
Optional script property `TRACKER_EDIT_TABS` (comma list) narrows which tabs the script may update.

## 5. Schedule
`powershell -ExecutionPolicy Bypass -File ai-team\scripts\register-tasks.ps1`
Saturday to Thursday (Friday off): 07:30 morning, 13:00 midday, 19:30 evening, 23:00 night.
Sunday 09:30 weekly SEO/content/growth, Saturday 18:00 scorecard. Keep the PC awake then.
Pause one agent: add its name to `ai-team\config\paused.txt` (or press Pause in Outcomora).

## 6. Desktop app (optional, recommended)
`ai-team\desktop\` is a small Windows app: a command box to run any agent with a task, buttons for
the daily runs and scripts, a Drafts list with Approve / Reject (writes `outbox\approvals.csv`), and
logs. Agents never send; the scripts listed at the top act only after your Approve. Claude Code runs agents first; if it fails (usage limit or error),
`run-agent.ps1` reruns the task on Gemini CLI (one-time setup: `npm install -g @google/gemini-cli`
and `GEMINI_API_KEY` in `config\.env`; no key = no fallback). Change the order in the app's Settings (`config\engines.json`). Build steps: `ai-team\desktop\README.md` (Rust + C++ Build Tools once, then
`npm install` and `npm run dev` in `ai-team\desktop`).

**Voice commands (desktop app):** add `GROQ_API_KEY=` (free key from console.groq.com) to `config\.env`.
FreeLLMAPI is tried first if `OMNIROUTE_BASE_URL` points at it, then Groq. Press Speak (Ctrl+M) on the Command
tab, talk, press Stop, check the text, then Run agent. Details: `ai-team\desktop\README.md`.

## 5a. Change the schedule from the app

Settings > Schedule lists every run with its time, its days and an on/off switch. Press **Save schedule**, then **Save to Task Scheduler**: that runs `scripts\register-tasks.ps1` as you (no admin) with the new times and days, and disables the runs you switched off. A run that is switched off is also skipped when Task Scheduler starts it; **Run now** in the app still runs it. The defaults live in `config\todo-rules.json` ("runs") and your changes in `config\schedule-local.json` (git-ignored, so `git pull` never clashes with them). Today's to-do puts each run's jobs in the session of its time.

Settings > Connections shows whether Zoho, the tracker, Outcomora, Telegram, voice and the Claude login are set up, and which key is missing. Values are never shown. The Logs tab lists every run, approval and change with how long each run took, and you can search and load older entries.

## 5b. Leave it running (reliability)
- **Pause all** (red button, top right of the app): stops the run going now, clears the queue, and every scheduled
  run is skipped until you press **Resume all**. It writes a `*` line into `config\paused.txt`; every script checks
  it first. Agent pauses stay as they were.
- **Days off and quiet hours** (Settings > Reliability, saved in `config\hours.json`): no scheduled run starts on
  a day off (Friday by default). Phone alerts that come in quiet hours (default 23:30 to 07:00) wait and arrive as
  one message when they end.
- **Phone alerts** (Telegram, your own chat only, `TELEGRAM_BOT_TOKEN` and `TELEGRAM_CHAT_ID` in `.env`): only
  what needs you: a blocker (login expired, key missing, engine resting), a job that failed on every engine, a PC
  restart that cut a job off, and a run that made drafts. The same alert is not repeated for 6 hours. Routine
  notes are off unless you tick them.
- **One job per target, one Claude run at a time**: a second job on the same site waits (up to 30 minutes);
  a second Claude run waits up to 20 minutes, then uses the next engine. The lock files in `state\locks\` free
  themselves if a run crashes.
- **Audit log** (`logs\audit.csv`, Logs tab > Audit log): one row per run start/end, draft made, flag, approve or
  reject, Zoho draft, email sent on your press, site push, Pause all. Never keys or message bodies.
- **Injection guard**: after a run, a draft that carries a link (emails and messages only), an email address or a
  phone number that is not in the task, target rules or company facts, or text that reads like instructions to an
  AI, gets the flag `injected?`. "Approve all without risk flags" leaves it out; read it before you approve.
- **Restart recovery**: Settings > Reliability > Start with Windows opens the app minimized at sign-in. Each time
  the app opens it runs `scripts\recover.ps1`: jobs a restart cut off are marked `interrupted`; one that had made
  no drafts runs once more; one that made drafts or pushed to a site never runs again. After a restart you get one
  alert. Missed scheduled runs start by themselves (Task Scheduler catch-up). Windows waits at the sign-in screen
  after an update restart, so work continues once you sign in.
- **Self-test** (Today tab, runs when the app opens): power plan sleep and wake timers, Windows Update active
  hours, scheduled tasks, disk space, git branch, Pause all. Read only: it changes no Windows setting.

## 5b2. Add any site (onboarding)
Settings > Targets > Add a site: type the address (a live site, a client site, or a local XAMPP site like
`http://localhost/works/...`), pick own or client, press **Check site**. `scripts\target-inspect.ps1` reads public
pages only (no login, nothing changed) and works out the stack (WordPress, WooCommerce, Next.js, Nuxt, Shopify,
Webflow, Framer, Wix, Squarespace, Laravel), whether the WordPress REST API and application passwords or the Webtricker
agent draft API are there, the sitemap and robots.txt. It saves a proposal in `state\targets\_proposals\<id>.json`:
the adapter (agent-api, wordpress, or read-only for audits and ready-to-paste drafts), what it may do (read, draft,
revise only), privacy (client sites are always private), leads and website schedules, and the steps that are yours
(for example making a WordPress application password). lead-engineer then reads the proposal and the site and says
what to change. Nothing is switched on until you press **Approve setup**: that adds the entry to
`config\targets.json` in dry-run (old file kept as `targets.json.bak`) and starts `state\targets\<id>\rules.md`.
Live mode stays your own edit. Website plans run for every site whose `schedule` lists them, each with the lead its
`leads` names (`schedule.json` uses `"target": "*"`). Turn a plan on or off later with the **New post Tue + Thu** and
**Refresh Wed** boxes on the site's row in Settings > Targets. A site with no write access (read-only, for example a
headless Next.js site) can run them too: its drafts stay in Review for you to copy into the site, and its content list
comes from the public sitemap (**Read post lists**).

**Items you submit yourself:** where the app cannot submit for you (LinkedIn requests and comments, job sites, bids,
directory listings, store listings, chat replies, personal Facebook, a website with no write access, and LinkedIn or
Facebook posts while their publishing is off), an approved item shows **Copy text**, **Copy title** and **Open the
page**. Submit it yourself, then press its I did it button (I sent it, I submitted it, I put it on the site and so on):
that logs it as done in the Work tab and the tracker, and the button shows (logged).

## 5b2a. Affiliate sites (abestfive.com, abestever.com, buybestforyou.com)
One command checks all three and saves a setup proposal for each (public pages only, nothing changed on the sites):
```powershell
cd D:\automation
powershell -ExecutionPolicy Bypass -File ai-team\scripts\affiliate-onboard.ps1
```
It runs `target-inspect.ps1 -Profile affiliate`: new posts go to **lead-ecommerce** (buying guides and comparisons,
products and specs only from pages it read, an affiliate disclosure line, no invented prices or ratings), refresh and
audits to **lead-seo**, fixes to lead-developer. Press **Approve setup** for each site in Settings > Targets: the site
starts in dry-run, its project gets the **SEO growth** playbook and type own (a playbook you already chose stays), and
its rules file starts from `state\targets\rules.affiliate.example.md`, with the site's Amazon tracking ID already
filled in (abestfive `yourchoiced_abestfive-20`, abestever `yourchoiced_abestever-20`, buybestforyou
`yourchoiced_buybest-20`; another site: `target-inspect.ps1 -Profile affiliate -AmazonTag <id>`). Fill in each site's
niches and topics to avoid there. Then add each site's WordPress Application Password in Settings > Keys (names in the
proposal). Sites approved before this change: run **affiliate-rules-update** in Scripts once; it adds the new Amazon
part with each site's tracking ID to their rules.md and keeps a backup.

The affiliate rules follow Amazon's Associates Operating Agreement and Program Policies: the Amazon disclosure line on
every post, plain tagged links (`https://www.amazon.com/dp/<ASIN>?tag=<id>`, no shorteners or redirects), no typed
prices, no Amazon images, star ratings or review quotes, no price tracking, no links in emails nobody opted into, PDFs
or print. lead-ecommerce never fetches Amazon shopping pages (Amazon does not allow automated reading): product ideas and
ASINs come from files you save in `ai-team\inbox\ecommerce\<site>\` (Associates reports, trend lists you copied,
Helium 10 or Jungle Scout exports). lead-seo refreshes bring old posts in line (old tracking IDs, typed prices,
shortened links). A site that was approved before this change keeps its own rules.md: copy the new "Amazon
Associates" part from the template into it.

**Amazon check:** every blog post, revision or landing page an agent drafts for an affiliate site is checked before it
reaches Review. Missing disclosure, a typed price, a stock or deal claim, an Amazon image, a star rating or review
count, rating schema, a shortened or redirect link, or an Amazon link without this site's tracking ID marks it
`amazon_check`, with the reason under the draft. So does an affiliate link of another network (Impact, CJ, Awin,
ShareASale and others, or a link with a ref or aff parameter) to a shop that rules.md does not list under **Other
programs**. To use a vendor or brand program, add a line there like
`- Program: Anker (Impact) | domain: anker.sjv.io | button: Check price at Anker`; its links then pass, on their own
button after the Amazon one. Such a draft is left out of **Approve all** and is never pushed to the
site, even if approved: reject it with the reason and the lead writes it again.

**Affiliate daily (10:30, Saturday to Thursday):** an affiliate site approved from a proposal runs the
`affiliate_daily` plan in place of the two weekly website plans: lead-ecommerce drafts one new buying guide or
comparison, lead-seo refreshes one older post, and lead-engineer reviews them. The sites take turns (one site a day by
day of the year), so each of the three gets a new post and a refresh every three days. To run every site every day,
set `"rotate": false` on the plan's jobs in `config\schedule.json`. A site approved before this change keeps its old
plans: tick **Affiliate daily** on its row in Settings > Targets (and untick the two weekly ones). Press **Save to
Task Scheduler** in Settings > Schedule once so the new run is registered. It shows on Today only when an active site
runs it, and every draft still waits for your Approve.

**Affiliate numbers:** in Associates Central > Reports, pick the date range and download the Tracking ID summary (and
the Earnings report if you want top products) as CSV into `ai-team\inbox\ecommerce\associates\`. The Saturday run (or
**affiliate-report** in Scripts) adds them up per tracking ID, matches each ID to its site through rules.md, and writes
`outbox\reports\<date>-affiliate-numbers.md`: clicks, items ordered and shipped, earnings and conversion per site,
old tracking IDs apart, top products, and IDs with clicks but no orders. lead-seo uses it to pick posts to refresh.
Nothing is read from Amazon by the app; the numbers are only what you downloaded. With `OUTCOMORA_URL` and
`AGENT_TOKEN` set, the same numbers go to Outcomora's Automation 90D page as the **Affiliate sites** card.

**After the hosting move:** run **affiliate-audit** in Scripts once the three sites are live on the new server. lead-seo
audits each affiliate site (reads only): site health, a keep / merge / rewrite / remove decision for every post, the
tracking IDs and link types in use, Amazon rule problems, and SEO and AEO. It writes
`outbox\reports\<date>-<site>-affiliate-audit.md` and the site's gaps, which the project page turns into daily work.

**WebP for website images:** `IMAGE_FORMAT=webp` in `config\.env` saves blog, revision and landing page images as WebP
(social posts and video thumbnails stay PNG/JPG, which LinkedIn, Facebook and YouTube take). It uses `cwebp` (on PATH or
`CWEBP_PATH`; `winget install Google.Libwebp`), else Edge or Chrome on this PC; `IMAGE_WEBP_QUALITY` 1-100, default 85.
If no converter works, the image stays PNG and the run says so.

## 5b2b. Standing instructions (your command center)
Tell the team what to do the way you tell Claude in chat, and it keeps doing it on every scheduled run, with Claude,
Gemini or Antigravity, without you opening Claude:
- **Projects > Instructions for the whole team** (top of the Projects tab): applies to every run.
- **Instructions for this project** (on each project page): applies to every run on that project or site.
Saved to `state\memory\instructions.md` and `state\targets\<id>\instructions.md`; each save keeps the old text in
`instructions-history\` (last 20; pick one under Earlier versions and press Save to use it again). The runner adds
them to the task (the run log shows `INSTRUCTIONS:`). They work inside RULES.md: they cannot lift a hard rule, the
NDA list, a site's allowed actions or your Approve.

## 5b3. Projects (a site with a goal, from audit to report)

The Projects tab shows each target (config\targets.json) as a project: its goal, playbook, stage (Intake, Audit, Plan, Daily work, Measure, Report), gap list, the leads on it and the next draft to approve. The goal, playbook, type, category, stage and gaps are saved in `config\projects.json`.
**Category** is the kind of work: WordPress, WooCommerce, Shopify, Next.js, headless, React, Vue/Nuxt, Laravel, PHP,
Node.js, Webflow, Framer, a site builder, a web app, SaaS, a mobile app, an API, other software, or SEO only. Approving a
site's setup fills it from what the site check found (you can change it in Project details), and every task the leads
get for the project names it. An app, API or software project can be added without a site address: it skips the site
check and starts at the audit.

- **Add project:** give a short name, the website, own or client, a playbook and the goal. Intake reads the site, read only, and makes a setup proposal. You approve it in Settings > Targets before any work.
- **Run the audit:** the playbook's lead reads the site, read only, and writes `outbox\reports\<date>-<project>-gaps.md` with one gap per line (`- [P1] gap | days | lead-name`). **Import gaps from the audit** adds them to the gap list. You can also add, re-prioritise and tick gaps yourself.
- **Start** on a gap runs its lead on that gap. It drafts only, and every change comes to Review first.
- **Pause project** stops its scheduled runs (`"paused": true` in targets.json).

## 5b4. SEO growth playbook (a project, step by step)
For a project with the **SEO growth** playbook (Projects tab, project page):
1. **Audit:** press Run the audit. The SEO lead gives its three sub-agents (worker-seo-technical: on-page and
   technical; worker-seo-authority: backlinks, brand listings, AI-search presence; worker-seo-citations: directories
   and profiles with the submit page and listing text) the site and writes three reports: `<date>-<project>-scope.md`,
   `-gaps.md` and `-plan.md` (30/60/90 days). Read them from the step card. Read only; nothing on the site changes.
2. **Plan:** press Import gaps from the audit, check them, then **Approve the plan** (Approval 1). The project moves to
   Daily work.
3. **Daily work:** each day the next 2 waiting gaps (P1 first, `project_gaps_per_day` in `config\todo-rules.json`) go on
   the to-do in their lead's session. The lead drafts the fix (post rewrites, citation drafts, a spec for the
   developer); the gap shows Running, then Ready for review. You mark it Done once the fix is in.
4. **Measure** (weekly) and **Report** (monthly): buttons on those steps; the lead reads only your exports.
**Needs setup (once per project):** save exports in `ai-team\inbox\seo\<project>\` (Open the folder on the project
page). Search Console > Performance > Export > CSV, unzipped (its `Dates.csv` draws the Clicks from search chart);
GA4 and Bing Webmaster exports; Ahrefs or Semrush is optional. Without an export the report says "needs setup"
instead of a number. Citations: you create directory accounts, do CAPTCHAs and submit; a citation draft has the submit
page and the listing text, and **I submitted it** logs it as SEO work.
**Citations (project page > Citations):** your business details (name, street, city, postcode, phone, exactly as on
your site) and your listing link on each directory (`config\citation-directories.json`). Every Sunday
`citations-check.ps1` opens each listing that can be read without a sign-in and checks it shows those details
(Google Business Profile, Bing, Apple, LinkedIn, Crunchbase and Yelp need a sign-in or block reading: check them by
hand). A listing that differs or is gone shows in the daily SEO check and becomes a lead-seo to-do: it drafts a
citation with the corrected text; signing in and editing the profile stay yours. **Backlink pitches (Sunday):** lead-seo
finds up to 3 real link chances per site project (resource pages, write-for-us pages, broken links) and drafts one short
email each, to the address the site itself publishes, for your Approve; the list is in `<date>-<project>-pitches.md`.
**Daily SEO check (every site project, before the midday run):** `scripts\seo-daily.ps1` reads Search Console
(this week against the week before, by site, page and query), Google's index status for up to 10 pages a day
(`GSC_INSPECT_PER_DAY`, each page once a week, into `Index.csv`) and the live pages (status, title, description,
canonical, noindex, H1, JSON-LD, robots.txt, sitemap, llms.txt). Read only. Report: `outbox\reports\<date>-<project>-seo-daily.md`,
also **Read the last SEO check** on the project page (**Check SEO now** runs it at once). A finding that is new since
the day before and high or medium goes on the to-do for lead-seo (3 a project a day at most), who drafts the fix for
your Review.

## 5b5. Growth and marketing playbooks, client hunt and market research
- **Client hunt (daily, midday run):** lead-growth's new worker-growth-clienthunter looks for agencies that outsource
  and public posts asking for our services (read only, no India or Pakistan, Canada marked "no cold email"), writes
  `outbox\reports\<date>-client-hunt.csv` and drafts replies for the top 3. Work tab > Client hunt > **Found by the
  team** lists them: Open the post, do the bid or DM yourself, then **Bid or DM** logs it. **Find prospects now** runs it
  at once.
- **Problems we solve (Work tab):** the problem and solution library: each problem with who has it, how it shows,
  what we do, the offer and the proof. Approved ones are written to `state\memory\problems.md`, which lead-marketing,
  lead-collections, lead-growth, lead-communication and lead-seo read: posts, blog ideas, landing page ideas, client
  hunt replies and white-label emails each name one (`problem_id` in the draft, shown on the Review card). A draft that
  names a problem you have not approved is flagged `problem_check`. It starts with the five AI-built-site problems you
  described (not pixel perfect, made-up content, unfinished sign-in and security, generic look, the last 20 to 30
  percent); offer and proof are empty until you fill them in, and the leads make no proof claim without one. The
  Sunday market research adds up to 3 ideas under **Ideas from research**: Add opens one in the form, Drop hides it.
- **Job leads before the evening run:** `job-alerts.ps1` reads job alert emails in Zoho from the last 3 days
  (LinkedIn, Indeed, Glassdoor, Wellfound, plus `JOB_ALERT_SENDERS`) and the public feeds in `config\job-feeds.json`
  (We Work Remotely RSS, Remote OK, title keywords), and writes `inbox\leads\jobs-<date>-alerts.txt` for lead-growth.
  Turn on LinkedIn job alerts to your Zoho address to feed it. `JOB_ALERTS_SOURCE=none` turns the mail part off. A job
  applied to on a site or form gets an **Apply pack** on its Review card: Open the job, Copy the cover letter, Open the
  CV, and the screening answers to copy; the ones only you know say "Mosharaf to fill". You submit it yourself.
- **WordPress publish after your Approve:** tick "Publish after my Approve" on a WordPress target (Settings >
  Targets) and an approved new post goes up published (2 a day per site); without the tick, or for a revision, it
  stays a draft in WordPress. Uses the site's Application Password (`user_env` / `key_env`).
- **Live check after publish:** after a post goes up published (WordPress or webtricker.com),
  `push-target-drafts.ps1` reads the live page back with `scripts\verify-live.ps1`: HTTP 200, a canonical tag that
  points at the same page (www, http/https and a trailing slash count as the same), no redirect to another page and no
  noindex (meta robots or X-Robots-Tag). It tries 3 times, 40 seconds apart, for the site cache. Results go to
  `logs\<date>\site.log`, `logs\audit.csv` (live_check) and `state\live-checks.jsonl`; a failure sends a Telegram
  alert with the next step. Read only. Check a page published anywhere else (for example by hand) with
  `powershell -ExecutionPolicy Bypass -File ai-team\scripts\verify-live.ps1 -Url <address>`.
- **Any other Next.js site:** `snippets/nextjs-agent-api/` is a copy-in kit with the same agent API as
  webtricker.com (drafts, pending revisions, publish after Approve, 2 a day). See its README.
- **Weekly results scorecard (Saturday, and Count now on the Work tab):** `scorecard.ps1` counts, from the logs and
  not by AI, emails sent, replies, calls or meetings booked, clients won, posts published, job applications and
  LinkedIn requests, this week and the 90-day plan so far (from `PLAN_START`, default 2026-12-01), against the weekly
  targets in `state\memory\targets.md`. It shows on the Work tab ("This week's results", with I booked a call and
  I won a client buttons), goes to Outcomora's Automation page (agent "scorecard") and to Telegram; lead-data-ads
  then adds the best and worst channel and one change to try.
- **Failure alerts on your phone:** every failure alert says what failed and the next step, goes to Telegram
  (`TELEGRAM_BOT_TOKEN`, `TELEGRAM_CHAT_ID`) and shows on Outcomora's Automation page as agent "alerts". It covers
  lead runs that failed on every engine, a failed step in a scheduled run, site pushes, Facebook posts, images,
  ElevenLabs, YouTube and Facebook video uploads and the phone sync. `run-watch.ps1` (in the 15-minute Remote task)
  also alerts when a scheduled run did not start within 45 minutes, is stuck for 3 hours, or its Task Scheduler task
  ended with an error. Each problem is alerted once; quiet hours hold alerts until they end.
- **Phone and web control while the app is closed:** `register-tasks.ps1` adds a Remote task (every 15 minutes, it
  never wakes the PC) that runs `remote-sync.ps1 -Apply`: your Approve or Reject on Outcomora's Review queue takes
  effect on the PC, then the same steps an Approve starts in the app run: Zoho drafts for emails (never a send), site
  drafts or publish where you turned it on, Facebook Page posts and video folders. With the app open it works as
  before (every 5 minutes). Images, the video card's Make voiceover and Upload stay on the PC.
- **Video pipeline (Mystery 99, youtube.com/@Rohosso99):** lead-video writes one English story video a day in the
  evening run (not Friday) as a `video_script` draft: the next episode of a series in `config\video-series.json`
  (Thousand and One Nights, Vikram and Betal, unknown facts, sci-fi), with cinematic scenes, shot prompts, ElevenLabs
  voiceover text, YouTube title, description, chapters, tags and a thumbnail idea. Only original stories or
  public-domain tales in our own words. Approve makes the production folder `outbox\video\<date>-<slug>\`
  (`video-pack.ps1`: script.md, shots.txt, voiceover.txt, youtube.json, facebook.txt, thumbnail). Make voiceover runs
  ElevenLabs on your press (`elevenlabs-tts.ps1`), you build the video and save it there as `video.mp4`, and Upload to
  YouTube sends it (`video-upload.ps1`, resumable upload, thumbnail, playlist, marked as AI-made and not for kids,
  2 a day), and to your Facebook Page when `VIDEO_FB_ENABLED=true`. Connect once with `gsc-auth.ps1 -For youtube`.
- **Images for posts and pages:** blog posts, landing pages, LinkedIn and Facebook drafts can carry an "images" list
  (prompt from the content, SEO file name, alt text up to 125 characters, title, placement, aspect). The draft card
  shows each one, lets you add your own instruction for the images and has Make images now. `image-render.ps1` makes
  them with Gemini (`GEMINI_IMAGE_KEY` or `GEMINI_API_KEY`) or your own image API (`IMAGE_ENGINE=openai-compatible`),
  10 a day by default, into `outbox\images\<date>\` with `IMAGES.md` saying which file goes where. After Approve:
  WordPress gets the featured image uploaded with its alt text and title, Facebook posts go up as photo posts, and
  LinkedIn and other sites take the file from the folder by hand.
- **Token budget and preferred engine per lead (Settings > Engines):** each engine row has a runs-a-day cap, a
  thousand-tokens-a-day budget and "prefer for" (leads that try it first, for example lead-seo on Gemini and
  lead-communication on Claude). At 90% of the token budget the next engine in the list takes over, so a run never
  starts on an engine that is about to hit its limit. Tokens come from what the engine reports (Claude, Gemini CLI,
  OpenAI-compatible APIs), or about 4 characters a token when it reports nothing. Private and client work still
  goes only to Claude or engines marked Private OK.
- **Landing and authority pages:** lead-seo drafts kind `landing_page` (page_type landing, service, authority,
  resource or comparison), at most one a week per project. After your Approve it goes to a WordPress site as a
  **draft page**, or to an agent-api site that has `pages_url` in targets.json (webtricker.com after its PR #120 is
  merged and deployed: `https://www.webtricker.com/api/agent/pages`), where it waits in Settings > Services as an AI
  draft with a Publish button. Other sites: copy it from the Drafts tab. The app never publishes a page.
- **Facebook Page posts after your Approve:** `fb-publish.ps1` posts each approved facebook_post to your Page through
  Meta's Graph API about 2 minutes after Approve (and after the midday and evening runs), 2 a day at most
  (`FB_DAILY_MAX`), with its image as a photo post when it has one. Off until you set `FB_PUBLISH_ENABLED=true`,
  `FB_PAGE_ID` and `FB_PAGE_TOKEN` (a Page token with pages_manage_posts; steps in the setup checklist). Only your Page:
  Meta's API cannot post to personal profiles or groups, so those stay drafts you post yourself.
- **LinkedIn morning pack (daily, morning run):** lead-growth drafts up to 10 connection notes (200 characters, the
  free-account limit) and 5 comments, from LinkedIn links you paste in Work > **LinkedIn today** and from the client hunt.
  LinkedIn does not allow sending these automatically, so you approve each in Review, then in LinkedIn today press
  **Copy** and **Open**, paste it yourself and press **I sent the request** or **I posted the comment**. People you
  already connected with are skipped. **Make the pack now** runs it at once.
- **Market research (weekly, Sunday run):** lead-marketing's worker-marketing-research reads current sources on the
  problems businesses hit with sites built by AI tools and no-code builders and writes
  `outbox\reports\<date>-market-research.md` with sourced findings and up to 3 offer ideas. An offer becomes real only
  when you add it to `state\memory\offers.md`.
- **Business growth** and **Marketing** playbooks on the Projects tab work like SEO growth: audit (scope, gaps,
  plan), Approve the plan, daily gaps on the to-do, weekly measure, monthly report. worker-marketing-ads writes ad test
  plans with a budget proposal; launching ads and every spend stay yours.
- **Needs setup:** revenue, clients and pipeline figures in `ai-team\inbox\growth\<project>\` (growth targets start
  from them); LinkedIn or Facebook Page insights exports in `ai-team\inbox\marketing\<project>\`. Web research needs a
  Claude run; on a run that cannot search the web the lead says so and stops instead of guessing.

## 5b6. Ecommerce lead (Amazon and Shopify)
The new **lead-ecommerce** has three sub-agents: worker-ecommerce-products (niche and product research, supplier
shortlist), worker-ecommerce-store (a Shopify test store or a store audit, with a product CSV ready to import) and
worker-ecommerce-listings (Amazon and Shopify listings, ad test plans). Projects with the **Store launch** (Shopify) or
**Amazon selling** playbook now belong to it, with the same audit, Approve the plan, daily gaps, weekly measure (orders,
revenue, stock, days of stock) and monthly report. It drafts listings (kind listing), supplier quote requests and
reports; **I put it live** on an approved listing logs it as client work. Buying stock, paying suppliers, ad spend,
seller accounts, identity checks and brand registry stay yours or the client's.
**Needs setup (per project, in `ai-team\inbox\ecommerce\<project>\`):** Shopify orders export (draws **Sales by
week** on the project page) and products export; Amazon Seller Central Business Reports and inventory; Helium 10 or
Jungle Scout (paid) for Amazon sales estimates, without which the research gives no unit or revenue figures. A Shopify
Admin API key and Amazon SP-API registration would make it automatic later; neither is set up yet.

## 5b7. Web build playbook (spec, PRs, previews)
For a project with the **Web build** playbook, set **GitHub repo** (owner/name) and **Local folder of the repo** (a git
clone on this PC) under Project details.
1. **Spec:** Run the audit. lead-developer and worker-developer-spec read the code and the client's ask (files in
   `ai-team\inbox\dev\<project>\`) and write the spec (scope), the build tasks (gaps) and the milestones (plan).
   Import the tasks and press **Approve the plan**.
2. **Daily work:** each task becomes a **pull_request** draft in Review: the PR title and description, the branch
   `claude/<slug>`, the files it changes (written whole under `ai-team\outbox\code\<project>\<slug>\files\`) and the
   checks to run. Approve it, then **Open the PR**: the app makes the branch from origin/main in a separate worktree
   (your own working copy is not touched), commits, pushes the branch with your git sign-in and opens a draft PR with
   the GitHub CLI. Paths outside the repo, `.git` and secrets files (`.env`, keys) are refused.
3. **Preview and merge:** the host's preview link (Vercel, Netlify) shows on the PR; **PR #n on GitHub** opens it.
   **Merge** merges it on GitHub after you confirm. A repo that deploys from main goes live then; any other
   production deploy stays yours.
**Needs setup (once):** Git for Windows signed in to GitHub, and the GitHub CLI (`winget install GitHub.cli`, then
`gh auth login`). Without gh the branch is still pushed and the app gives you the link to open the PR yourself.

## 5b8. Phone remote (Outcomora)
With `OUTCOMORA_URL` and `AGENT_TOKEN` in `config\.env`, the app runs `scripts\remote-sync.ps1` about every 5 minutes
(and each session run does at its end). It sends today's to-do (Morning, Midday, Evening) and the day, week and month %
to Outcomora, and takes what you typed in Outcomora's **Phone remote** card (Automation page, owner only): **Add to
today's to-do** puts it on today's to-do for its lead's session; **Run it now** also starts it in the app's queue. Each
shows its status back on the phone (running, ready for review, done, failed). A phone item only ever becomes a lead's task
that drafts: it never runs a script, sends or posts, and Pause all stops it. Approvals on the phone work as before when
Settings > Approvals is set to Outcomora.
**Needs setup:** the Outcomora side is its own PR (harunr/outcomora, Phone remote). Merging it deploys Outcomora on
Vercel; until then remote-sync finds no commands and the app goes on as before.

## 5c. Leads work together (hand-offs and boards)
Give one lead a job on a target (for example lead-engineer: "Plan and draft a post about white-label Next.js
builds for agencies, and an outreach email that links to it"). Any lead may end its answer with up to 3 lines
`HANDOFF: <lead> | <task>`; the runner runs them next on the same target, one after another, on whatever engine is
up, then lead-engineer reviews the chain's drafts once. Limits: 3 hops, 6 hand-off runs a day per target, never back
to the lead that handed over or started the chain, nothing while Pause all is on, no scheduled chain on a day off.
Every hand-off is a line on the target's board (`state\targets\<id>\board.md`; runs without a target:
`state\board.md`), and every run adds its DONE and NOTE lines to the target's `notes.md`, so the next lead builds on
it. App: Settings > Targets > Board. Research targets get a sourced report only; the runner counts claims without
a source URL and shows it in the output.

## 5d. Backups, keys and updates
- `scripts\backup.ps1` runs nightly at 23:30 (registered by `register-tasks.ps1`) and from Settings > Backups. It zips
  state, config without `.env` or key files, approvals and the last 30 days of drafts and reports to
  `D:\automation-backups\<date>.zip` (folder: Settings > Backups, saved in `config\backup.json`), keeps 30, and moves
  log folders older than 60 days into monthly zips there.
- `scripts\restore-backup.ps1 -Date <yyyy-MM-dd>` (Settings > Backups > Restore) saves a before-restore copy first,
  writes the backup's files back, deletes nothing and never touches `.env`. It refuses while a job runs.
- Settings > Keys saves a key in Windows Credential Manager (`WebtrickerAI:<NAME>`) through `scripts\key-store.ps1`;
  `config\keys-stored.txt` lists the names only. Runs use a stored key when `.env` has no value for that name, so
  delete the `.env` line after saving. Logs replace any key value with `***NAME***`.
- Self-test shows "Update ready" with the exact commands when GitHub's main is ahead (it only fetches), and when the
  last backup is more than 2 days old.
- Drafts waiting 7 days or more show the flag `stale`; drafts whose `send_after` day is over 3 days past show
  `send date passed`. Both are left out of "Approve all without risk flags".

## Not tested yet
These PowerShell scripts were written without a Windows machine to run them on. Run `zoho-test.ps1`
and one manual `run-agent.ps1` first and fix any error before registering the schedule.
