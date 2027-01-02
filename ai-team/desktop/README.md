# Webtricker AI Team desktop app (ai-team/desktop)

A small Windows app (Tauri 2) for commanding the AI team from your PC. It runs the same
`ai-team\scripts\*.ps1` files you already have, on your machine only.

**Agents draft and queue. They never send.** No agent, plan or schedule can send email, post, comment, connect,
apply, pay, push or deploy. What acts is yours to press: **Approve & send via Zoho** sends that one email; Approve on a
Facebook Page or LinkedIn post posts it (Facebook from this PC, LinkedIn through Outcomora); Approve on a website post
publishes it where you ticked "Publish after my Approve"; **Upload** sends a finished video; **Open the PR** opens a
draft PR. Everything else stays a draft for you.

## What it does
- **Today (opens first):** drafts waiting for you, ones waiting over 24 hours (a yellow note reminds you),
  approved emails not yet in Zoho, today's run log, setup checks (.env, Zoho key, Gemini, Telegram, private
  files), **Approve all without risk flags** (one press, with a confirm), and **Record a decision**: writes
  `- yyyy-MM-dd: decision. Why: why.` to `state\memory\decisions.md`; every agent follows it from the next run.
  The numbers refresh every minute by themselves.
- **Auto Zoho drafts:** about a minute after you approve emails, the app runs `zoho-make-drafts` by itself
  (Settings > Automation to turn off). That only saves Zoho drafts; you still press Send.
- **Command:** pick an agent (`.claude\agents\*.md`), type a task, press Run agent (Ctrl+Enter).
  It calls `run-agent.ps1 -Agent <agent> -Task "<task>"`, which runs `claude -p --agent ...` with
  `ai-team\config\agent-settings.json`, so the agent has the same limits as scheduled runs.
  The agent's answer shows in the Output panel when the run ends.
- **Opens on Command.** Tabs: Today, Command, Work, Review (the drafts), Projects, Team, Logs, Settings. Buttons have one color per kind of
  action: green approve, red stop or reject, blue scripts and links, violet attach, amber anything that touches
  Zoho, rose voice, indigo runs and logins, teal save.
- **Today's plan (Today tab, top card):** your todo list for the day from two places, read only:
  Outcomora's Automation 90D tab (today's plan tasks, open earlier ones, jobs waiting on you, schedules due in 24
  hours, through `GET /api/agent/today` with `AGENT_TOKEN`) and the **Plan_3_6M** tab of your tracker (milestones
  due in 14 days or overdue, through the tracker Apps Script's read action). Each item shows the lead that owns it
  (rules in `config\plan-owners.json`, edit them freely); its button opens Command with that lead and the item as the
  task. `scripts\sync-90d.ps1` does the reading, every morning before the agents (schedule.json) and when you press
  **Refresh plan**; it saves `state\today-plan.json`. When a lead runs, it also gets its own plan items in its team
  memory (Claude and private engines only). Reading changes nothing. **Done** on an item marks it done in the app
  (`state\done.json`); on a Plan_3_6M item it also queues the tracker's Done? cell, which `push-tracker` writes if you
  approved that tab. A 90D task is not ticked in Outcomora by this (tick it there). Long lists on every tab keep a fixed
  height and scroll inside.
- **Today's progress (Today tab, top):** % of today's items done (plan items due today or overdue, jobs waiting on you,
  and today's drafts; done = marked Done or decided) with a 7 or 30 day bar graph. Saved per day in `state\progress\`.
- **Settings > Tracker:** one card per tracker tab with what each rule writes and whether its columns exist (press
  **Read the sheet's columns** first). **Approve** once per tab; after that updates run by themselves. The change list
  shows each batch with **Undo**.
- **Team tab:** one view per lead (engineer, collections, communication, data-ads, developer, ecommerce, growth,
  marketing, seo, video): what it does, Public or Private, its model, its workers, its drafts (waiting, approved, in Zoho, rejected,
  last 30 days), its runs and reports from the last 7 days (click one to read it), **Give a task** (opens Command with
  that lead or worker picked), **Open drafts** (Drafts tab filtered to that lead and its workers) and Pause / Resume.
  The Drafts tab also has a lead filter.
- **Workers:** each lead has 1 or 2 workers in `.claude\agents\worker-<lead>-<job>.md` for one narrow job each
  (for example worker-collections-research reads a prospect's own website, worker-seo-page-check checks one URL).
  On a Claude run the lead hands them jobs with the Agent tool and writes the drafts itself; workers never draft,
  send or post. The Output panel shows "handed a job to <worker>". Gemini and FreeLLMAPI runs have no workers: the
  lead does the work itself. You can also run a worker alone from Command (Workers group in the Agent box); it then
  saves its answer to `outbox\reports\<today>-<worker>.md`. `config\agent-settings.json` allows only these
  workers and leads as subagents and blocks the built-in ones; `config\agent-privacy.json` marks the marketing and
  SEO workers public, the rest private.
- **Attachments:** on the Command tab, **Attach file** (PDF, Excel, Word, CSV, text, pictures, 25 MB each),
  **Add link**, **Ctrl+V** in the Task box to paste a screenshot, or drop files on the Task box. Each file is
  copied to `ai-team\inbox\attachments\<date>\` (git-ignored) and shows as a chip under the box; × removes it.
  When you press Run agent, the task names the files and links, and the agent opens them. Excel and Word files also
  get text copies (`.csv` per sheet, `.txt`) made on your PC by `scripts\attachment-to-text.ps1`, because Claude
  reads PDF, pictures, CSV and text but not .xlsx or .docx. Old .xls and .doc files can't be read: save them as
  .xlsx, .docx, CSV or PDF. Only Claude can open files, so a run with files on **Auto** uses Claude; Gemini only and
  OmniRoute only refuse files. Links work on every engine as text; Claude can open them.
- **Voice commands:** on the Command tab, press **Speak** (or Ctrl+M) and say the task in Bangla, English or
  both. Press **Stop** (or Ctrl+M) when you finish; Esc cancels. Whisper turns it into text and puts it in the
  Task box. **Nothing runs by itself:** you check or edit the text, then press Run agent. The box beside Speak
  picks the language: Auto, Bangla, English, or **Bangla → English text** (you speak Bangla, the task is
  written in English, handy for the Gemini and FreeLLMAPI engines). `scripts\transcribe.ps1` does the speech
  to text: it reads the keys from `config\.env` (the app never sees them), tries **FreeLLMAPI**
  (`OMNIROUTE_BASE_URL` + `OMNIROUTE_TOKEN`, its `/v1/audio/transcriptions`) first, then **Groq** directly
  (`GROQ_API_KEY`). Your recording goes to that provider and is deleted from the PC after; `logs\<date>\voice.log`
  keeps only the engine and the length, never the words. The first time, Windows or the app may ask to allow
  the microphone: press Allow. If it stays blocked: Windows Settings > Privacy & security > Microphone, turn on
  **Microphone access** and **Let desktop apps access your microphone**.
- **Live status:** while a run is going, the Output panel shows what the agent is doing as it happens
  (its messages, the files it reads, the tools it uses), a timer, the phase (Claude working, falling back to
  Gemini, saving drafts, done or failed) and "no output for N s". **Stop** ends the whole run, Claude or
  Gemini included. A run that prints nothing for 120 seconds, hits a Claude usage limit or runs over
  20 minutes counts as failed, so Auto mode moves to the other engine. Change both numbers in Settings.
- **Private vs public work:** `ai-team\config\agent-privacy.json` marks agents public (lead-marketing,
  lead-seo) or private (all others; unknown = private). A public agent's task that mentions leads, inbox, clients,
  invoices or an email address becomes private. Private work runs only on Claude (claude.ai login) and Gemini,
  and on Gemini only with `GEMINI_SEND_PRIVATE_FILES=true`. Public work goes to **OmniRoute first** (your
  free-LLM router; set `OMNIROUTE_BASE_URL`, `OMNIROUTE_TOKEN`, `OMNIROUTE_MODEL`, `OMNIROUTE_API` in
  `config\.env`), then Claude, then Gemini. OmniRoute gets only the agent instructions, `RULES.md`,
  `brand-voice.md` and `company-facts.md`, no tools. The status bar shows Public or Private task and the engine.
- **Claude login:** AI team runs use only your claude.ai login, through their own Claude folder
  (`%LOCALAPPDATA%\WebtrickerAI\claude`), never the gateway in your personal Claude settings. Log in once
  with the Today screen's **Log in Claude for the AI team** button. The status bar shows "Claude: claude.ai login".
- **Engines (Claude first, Gemini as fallback):** if a Claude Code run fails (usage limit or error),
  `run-agent.ps1` runs the same task on Gemini CLI (`gemini -p`) and the Output panel shows which engine
  ran. Settings > AI engine picks which runs first and whether to fall back; it writes
  `ai-team\config\engines.json` (git-ignored). Scheduled runs use the same setting. The Engine box above
  the task lets you force one engine for a single run (handy for testing Gemini).
  On Gemini, the agent gets its `.claude\agents\<agent>.md` instructions and `RULES.md` in the prompt
  (plus your memory files and recent inbox only if `GEMINI_SEND_PRIVATE_FILES=true`), and runs in an empty temp folder with `config\gemini-settings.json` as its settings (copied to `%LOCALAPPDATA%\WebtrickerAI\gemini`): no shell, no
  file writes, no web fetch, no MCP servers. It returns drafts as json blocks; the runner saves them to
  `outbox\drafts\` with the flag `engine_gemini`, and its report goes to `outbox\reports\<date>-<agent>-gemini.md`.
- **Runs and scripts:** run a daily/weekly plan (`run-plan.ps1`) now, or one script:
  `zoho-fetch-inbox`, `zoho-sync-outreach` (logs mail you sent into `outreach.md`, reads only), `push-drafts`, `zoho-make-drafts` (approved emails become Zoho **drafts**),
  `zoho-test`, `push-metrics`, `push-tracker` (new rows to your Google Sheets tracker), `claude-team-setup` (shares your Claude Code
  skills, plugins, MCP servers and CLAUDE.md with AI team Claude runs; see `ai-team\README.md` 2c). Only these; there is no free-form shell.
- **Pause / Resume** an agent (edits `ai-team\config\paused.txt`).
- **Drafts:** every JSON draft in `ai-team\outbox\drafts\<date>\`. Approve / Reject / Back to pending
  writes the Status column of `ai-team\outbox\approvals.csv`, the same file `push-drafts.ps1` and
  `zoho-make-drafts.ps1` use. After approving, press **Make Zoho drafts from approved**, then open
  Zoho, check each draft and its date, and press Send yourself.
  If `OUTCOMORA_URL` is filled in `ai-team\config\.env`, you approve on Outcomora's Automation 90D tab
  instead and this app only lists the drafts.
- **Logs:** everything in `ai-team\logs\<date>\`.
- **Settings:** the automation folder (default `D:\automation`).

It reads `config\.env` only to check whether `OUTCOMORA_URL` has a value. It never shows or copies secrets.

## Night test fixes (31 Dec 2026)
- **Output next to the button:** a script you start outside the Command tab (Run go-live check, Back up now, Test an
  engine, Restore, Approve & send via Zoho) shows its output in a box right under that button, with **Close**. The run
  still goes into the Command session and History.
- **Self-test** no longer stays on "Checking..." after the result shows.
- **Session title:** a session that a script or automatic run started takes the words of the first agent task you give it.
- **Command tab:** the Agent list starts on **Auto**, which picks the lead from the task's words (lead-engineer when
  nothing matches; the run says which lead it picked). The task box and Run agent are on top with the result right
  under them; lead and worker buttons, quick tasks, project and engine are folded under one line you click to open.
  `node ai-team/desktop/ui/route.test.js` tests the Auto pick.
- **Earlier versions** of the instructions show the first words of each version, not only the date.
- **"I sent it" on a chat reply** opens the Work tab's **Bid or DM (client hunt)** log, filled from the draft, and the
  Review card says which log it goes to.
- **Review:** the status filters stay at the top while you scroll.
- **Checks before Approve (J7, J8, J10, J12):** a message with an empty `[placeholder]` keeps Approve and send off;
  the runner first fills `[price]` and `[your name]` from `config\pricing.json` and `[Name]` from the lead's name.
  Every email address is checked when the draft is made (format, MX record, throwaway domain, role address such as
  info@): Bad is not kept, Risky shows on the card. Affiliate and ecommerce website or listing drafts show their site,
  category, niche and content type (money/review or informational); one missing any of them is not kept and can't
  be approved. A guest-post or link pitch to a site that asks for a fee is not kept and is listed in
  `outbox\reports\<date>-paid-skipped.md` as "Paid, skipped". Drafts that are not kept are in that day's
  `skipped` folder with `why.txt`.
- **Approve & draft / Approve & publish (J15, J16):** where an official API takes the item, Approve comes as two
  buttons, like Zoho's. Website posts (WordPress, or a custom site's receive endpoint, see
  `ai-team/integrations/receive-endpoint-spec.md`): unpublished draft on the site, or live (only where Settings >
  Targets has Publish after my Approve on). Facebook Page posts: an unpublished Page post, or live. YouTube videos:
  private, or your usual privacy, when you press Upload. Email keeps Approve (to Zoho Drafts) and Approve & send.
  LinkedIn posts go live through Outcomora with LINKEDIN_PUBLISH_ENABLED as before. LinkedIn notes, comments and
  replies, bids, chat replies and citations have no API: **Approve, copy & open** copies the text and opens the page;
  you send it and press the "I did it" button. Shopify listings wait for a store's Admin API token.
- **Code on this PC (J17, Projects tab):** for each repo in `config\repo-jobs.json` (copy `repo-jobs.example.json`):
  **New branch** (claude/<name> from origin/main, only on a clean tree), **Put it on the branch** (the files of an
  approved pull_request draft, committed), **Run pre-merge check** (the repo's checks such as `pnpm build`, then: clean
  tree, ahead of main, merges without a conflict), **Approve & merge** (only after a passing check of the same commit;
  merges into main and pushes main) and **Approve & deploy** (the repo's deploy command, from main). `repo-run.ps1`
  runs only allowlisted programs and first words (git, pnpm, npm, yarn, shopify theme check/push --unpublished/publish,
  read-only and cache WP-CLI commands, composer, php artisan, a .sh script inside the repo through Git Bash).
- **Rejected drafts (J9):** Undo shows how many days are left; after 7 days the draft leaves Review (moved to that
  day's `cleared` folder, not deleted; approvals.csv keeps the row).

## Two mailboxes (J18, 1 Jan 2027)
The mail check (`zoho-check.ps1`, Today > **Check both mailboxes now**, and the daily run) and the sent sync
(`zoho-sync-outreach.ps1`) read **mosharaf@webtricker.com** and **hello@webtricker.com**. Read only: they never send,
move or delete mail. For each mailbox they read Inbox, Spam and Drafts, and Sent for the tracker. A reply is matched to
the outreach it answers, counted, listed on Today (new ones first, with the mailbox it came to), sent to Telegram as a
summary alert, and holds that lead's follow-ups. A reply found in Spam is marked "in Spam: move it to Inbox in Zoho".

How the second mailbox is found, in this order:
1. `ZOHO_REFRESH_TOKEN_2` in `config\.env` (Settings > Keys), made while signed in to Zoho as hello@webtricker.com,
   with the same client ID and secret and the scopes `ZohoMail.accounts.READ,ZohoMail.folders.READ,ZohoMail.messages.READ`.
   `ZOHO_ACCOUNT_ID_2` is optional (found by address).
2. An account the main key can read that has that address.
3. An alias of the main account (then both addresses share one inbox, and replies to hello@ are still found).

If none works, the go-live check shows a "Second mailbox (hello@)" warning. Each readable mailbox gets its own
"Mailbox <address>" line in the go-live check. `ZOHO_ADDRESS_2=none` turns the second mailbox off.

## Fixes from the 1 Jan retest (J19 to J21)
- **Page text is checked (J19):** an SEO agent checking a live page (a URL, meta, title, H1, schema, an audit) runs on
  Claude or Gemini only; OpenAI-compatible engines such as OmniRoute are left out (the run says "PAGE CHECK"). Picking
  OmniRoute yourself in the Engine list still uses it. A hand-off from an SEO agent about a page's text must carry
  `SOURCE: <url> "<exact text>"`; the runner fetches the page and hands over only when the text is on it (otherwise
  the board shows the hand-off as skipped, with why). When the page can't be read, the hand-off goes with a note to
  check the text first.
- **Delete an earlier version (J20):** Projects > Instructions: pick an earlier version, then **Delete this version**
  (asks first). The current instructions are not in that list, so they can't be deleted there.
- **No duplicate drafts (J21):** a blog_post, landing_page, listing, facebook_post, video_script or linkedin_post draft
  with the same kind, site and slug or title as one from the last 30 days is not kept (it goes to that day's `skipped`
  folder with why). Drafts you rejected don't count, so a new try after a Reject is kept.

## Work tab: 12 buttons, and comment threads (1 Jan 2027)
- **I did it** has 12 buttons in 3 rows of 4. New: **Sent a proposal or quote** (client-hunt row, the pipeline's
  proposal step, a follow-up date 3 days on, the quote in Notes), **Got a link placed** (a free guest post or
  backlink: SEO_Client_Work row of type Link placed) and **Got a reply** (WhatsApp, LinkedIn and other replies the app
  can't see: with their email, the next mail check holds their email follow-ups and the tracker marks them replied).
  Cold emails need no button: the app counts them from Zoho. The scorecard counts proposals, links placed and
  comment replies (per account) too; `targets.md` lines such as "- Proposals sent: 5" set their weekly targets.
- **Comment threads:** on an approved LinkedIn comment or chat reply, **They replied**: paste their reply, keep or
  change the link, and pick the account (Mosharaf's profile or the Webtricker company page). The lead drafts your next
  reply into Review ("I" for your profile, "we" for the page); its card shows the whole thread. Approve, copy & open
  copies it and opens the comment; you paste it and press **I replied**, which counts it as a comment reply for that
  account. For a comment you made outside the app, use Got a reply (LinkedIn or Facebook, with what they said), then
  **Draft my next reply**. The app never posts to LinkedIn itself. Threads are kept in `state\comment-threads\`.

## Category, niche and type on the card (J24, 1 Jan 2027)
An affiliate site's website draft (abestfive, abestever, buybestforyou) needs a category, a niche and a type (money
or informational) before Approve turns on. The Review card now has the three fields: category offers the site's
WordPress categories (read with Settings > Targets > Read post lists) and the ones used on earlier drafts, niche offers
earlier niches, both take free text. Save, and Approve & draft turns on; Approve & publish still needs Publish after
my Approve for that target. Drafting: the task names the site's categories, the runner sets the type from a title
that plainly says review, vs or best (or how to, what is), and a draft still missing one is kept with Approve off
instead of being dropped.

## Nothing goes out half-written (J29, J30, 1 Jan 2027)
- **Held on every path:** a draft with a placeholder in [square], {curly} or (round) brackets (round only when it
  reads like one, such as "(your price)", "(link)", "(TBD)" or "(YOUR NAME)"), sample text (lorem ipsum, Your Name,
  XYZ Company, TBD, $XX) or a message that states a price with no amount can't be approved, copied, made a Zoho draft,
  sent, pushed to a site, posted on Facebook, sent to Outcomora or approved from the phone. Each send and publish
  script checks again right before it goes, so an older approved draft is held too (its card says "Held").
  Code (pull_request) and video scripts keep their brackets.
- **Filled for you:** a forgotten price, estimate or quote comes from `config\pricing.json` (your rule, $20 an hour
  at least) or a matching line on webtricker.com's pricing and service pages; a portfolio, code or GitHub link from
  your public GitHub repos (no forks, and never a repo with a word from `state\memory\nda-deny-list.md`); website
  and company from `config\fill-sources.json` (copy `fill-sources.example.json`). The card lists each fill with its
  source and highlights it in the text; check it before you approve. Anything it can't fill keeps Approve off.

## Finding things (simpler app, 2 Jan 2027)
- **Find or command** (top bar, or Ctrl+K): type where to go or what you want. It finds a tab, a Settings card (Keys, Targets, Schedule...), a draft by name, email or subject, a project, a lead to give a task, or a script. If nothing fits, it offers your words as a task for the team and fills the Command box. It never runs, approves or sends anything by itself: you still press the button.
- **Alt+1 to Alt+8** open the tabs in their order: Today, Command, Work, Review, Projects, Team, Logs, Settings.
- **Review** has three buttons, Waiting for you, Done and All. Under Done, a small list picks Approved, In Zoho, Sent, On site, Published or Rejected. Type (Emails, Website, Social, Jobs, Video, Code, Other) and Find narrow the list.
- **Today**: the numbers (drafts to approve, waiting over 24 hours, approved not in Zoho) open Review on those items.

## Code on this PC and stuck runs (night test, 2 Jan 2027)
- git in the app never waits on a prompt. If GitHub isn't signed in, the step stops with: run `git credential-manager github login` in PowerShell, then press the button again. fetch, pull and push stop after 2 to 3 minutes.
- Approve & deploy stays off until Approve & merge of a branch that passed the pre-merge check; it deploys only that commit of main.
- A project whose path isn't a git repo on this PC shows as Not on this PC, with no buttons.
- A run that prints nothing in its first 3 minutes is stopped as stuck, so the queue moves on. A run started here waits at most 5 minutes for a site another job is using, and says which job (agent, PID, since when) has it. Closing the app stops its run.
- `test-scripts.ps1` also flags a function that has a program's name (like `Git`), because it would call itself.

## Script check (after the 2f23a37 build break)
`ai-team\scripts\test-scripts.ps1` checks every .ps1 the way Windows PowerShell 5.1 reads a file with no byte-order
mark: every byte must be plain ASCII, and every file must parse. Exit code 1 on any problem. Write a euro sign, pound
sign, taka sign or en dash as `\u20AC`, `\u00A3`, `\u09F3`, `\u2013` inside a regex, or `[char]0x20AC` elsewhere.

## Build and run on Windows (first time, about 20 minutes)
1. Install the Tauri prerequisites once:
   - Microsoft C++ Build Tools: "Desktop development with C++".
   - Rust: https://rustup.rs (default options).
   - Node.js LTS (you probably have it).
   - WebView2 is already on Windows 11.
2. Get this branch and start the app in dev mode:
   ```powershell
   cd D:\automation
   git fetch origin
   git checkout claude/ai-team-desktop   # after merge: git checkout main; git pull
   cd ai-team\desktop
   npm install
   npm run dev
   ```
   The first build compiles Rust and takes a few minutes. Later starts are fast.
3. Build an installer you can pin to the taskbar:
   ```powershell
   npm run build
   ```
   The installer is in `ai-team\desktop\src-tauri\target\release\bundle\nsis\`. Install it, then open
   Settings in the app and check the folder is `D:\automation`.

For the Gemini fallback, once: `npm install -g @google/gemini-cli`, then put a Google AI Studio key in
`ai-team\config\.env` as `GEMINI_API_KEY`. With no key the fallback stays off. ("Sign in with Google"
no longer works for Gemini CLI on a personal Gemini Pro account; Google points those users to Antigravity,
which has no command-line mode.) Private files (memory, leads, inbox) go to Gemini only with
`GEMINI_SEND_PRIVATE_FILES=true`; keep it `false` on a free key, because Google may use free-tier prompts.

The app needs README steps 1 and 2 done first (private files, `config\.env`, Zoho key). Without
`config\.env` every script stops at `Import-Env`, and the app shows a yellow note saying so.

## Files
- `ui/`: the window (plain HTML, CSS, JS; no build step).
- `src-tauri/src/lib.rs`: the commands the window may call (allowlisted scripts, drafts, logs).
- `src-tauri/capabilities/default.json`: Tauri permissions (core events only).

## Not tested yet
Built and unit-tested on Linux (Rust tests for path checks, `.env` check and the approvals.csv format).
Not yet run on Windows. If `npm run dev` or a button fails, send the error text.

## Targets: any site, project or research (draft only)
Copy `ai-team\config\targets.example.json` to `targets.json` (git-ignored, so client names stay on the PC). Each
target names its type (site, project, research), adapter (`agent-api` for webtricker.com, `wordpress`, `read-only`,
`none`), what agents may do (`read`, `draft`, `revise` only) and the `.env` variable that holds its key. Rules per
target go in `state\targets\<id>\rules.md` (from `state\targets\rules.example.md`).
- **Command > Target** picks one; the runner adds its rules, notes and post list to the task (all engines). A private or
  client target makes the run private (Claude login / paid Gemini only).
- **Settings > Targets**: list, key set or missing, **Read post lists** (`target-snapshot`), **Send approved website
  drafts** (`push-target-drafts`). A target in `mode: dry-run` (the default) only logs what it would send; set
  `"mode": "live"` after you check a few. Sites get UNPUBLISHED drafts only; you publish on the site.
- Drafts tab shows website drafts rendered in a sandboxed frame, with the slug and SEO title/description lengths.
- Schedule: `WebsiteNewPost` (Tue, Thu 10:00) and `WebsiteRefresh` (Wed 10:00) run on the `webtricker` target; run
  `register-tasks.ps1` again to add them. Agents hand work to each other with `HANDOFF:` lines (see RULES.md).

## Command history (chat-style)
- The Task box clears as soon as you press Run agent (typed or spoken).
- Every command joins one queue: press Run agent again while something runs and it waits its turn ("Add to queue");
  plans and scripts join the same queue. Stop ends the running one and cancels the ones waiting.
- Each command, its live progress and its result stay in the open **session** (right), and every session is listed in
  **History** (left), newest first, titled by its first command. **New session** starts a fresh one. Sessions are saved
  in `ai-team\state\sessions\` and come back after a restart; a run the app was doing when it closed shows as
  "Interrupted" and is never rerun by itself.

## Today at a glance
Top of the Today tab, and one line above the Command history (click it to open Today). Updates every minute:
- **Waiting on you:** drafts to approve (per lead), approved emails not in Zoho yet, approved website drafts not
  sent to their site, job applications waiting in Outcomora 90D, and any setup check that fails. Click a line to go there.
- **Done today:** each finished run (time, lead, engine, its DONE line, drafts made), from `state\memory\team-notes.md`.
- **Failed today:** runs that failed on every engine and scripts that failed, from `logs\<date>\runner.log`.
- **Next scheduled runs:** the next five from the Task Scheduler times (Friday off).

## Email approvals
Agents draft the day's emails in the app (Drafts tab). For each email you choose:
- **Approve (to Zoho Drafts):** about a minute later the app saves it in Zoho **Drafts**. Nothing is sent; you open
  Zoho, check the date and press Send there.
- **Approve & send via Zoho:** after a confirm that shows the recipient and subject, the app sends **that one email**
  now from your Zoho account (`scripts\zoho-send-one.ps1`). It refuses a draft with no single valid recipient, one on
  the suppression list, one already sent or already in Zoho Drafts, and anything over the daily cap
  (`MAX_SENDS_PER_DAY` in `.env`, default 6). Sent mails are listed in `state\sent-<date>.txt` and the draft shows
  **Sent**. Agents and scheduled runs can't reach this; only your press on that draft does.
Zoho drafts can't carry a send time, so "scheduled" sends stay in your hands: send from Zoho Drafts at the time you
want, or press Approve & send then.

## Engines / Models (Settings)
One list decides which engine runs first for **Auto** runs (scheduled runs too), saved in `config\engine-chain.json`
(git-ignored). Types: **Claude login** (your Pro or Max login through the Claude Code CLI; uses tools and workers),
**Gemini Pro login** (Antigravity), **Gemini API key** (add a second key as another engine, e.g. `GEMINI_API_KEY_2`),
and **OpenAI-compatible** (FreeLLMAPI, OpenRouter, Groq, NVIDIA NIM, a local Ollama or LM Studio: base URL, the `.env`
variable that holds its key, and the model name). Only Claude can open files, browse and use workers; the others write
text and the runner turns it into drafts.
- Order with the arrows, switch an engine off, set a daily cap, press **Test** (one tiny call, shows UP or DOWN).
- When one fails, hits its cap or a usage limit, the next one takes over; 3 failures in a row rest it for an hour (and
  you get a Telegram alert). Counts are in `state\engine-usage-<date>.json` and `state\engine-health.json`.
- Private and client work only goes to engines with **Private OK** (Claude login always; OpenAI-compatible never).
- Moving from Claude Pro to Max needs no change here: log in again once (Today > Log in Claude for the AI team).
  The Claude Code CLI must stay installed (`npm install -g @anthropic-ai/claude-code`); you never need to open it.
Without a saved list the app keeps the old order (FreeLLMAPI for public work, then Claude, then Gemini).

## Plans run once a day
`run-plan.ps1` records each plan's run in `state\plan-runs.json`. A second run of the same plan on the same day is
skipped (a second run makes second drafts for the same people). The app asks before it runs a plan again
(`-Force`). Self-test shows today's plans, the last result of each scheduled task, whether the double-email
guard is in, and which parts (engine fallback, hand-off, site check, tracker update, backup) have never run on this PC.

## Work tab: "I did it"

You send, post and apply yourself. After you do, press the matching button on the Work tab (or **I applied / I posted
it / I sent the request / I sent the bid** on an approved draft): Sent a WhatsApp, Applied to a job, Published a post,
Sent a LinkedIn request, Bid or DM (client hunt), SEO task done, Client work done.

- Each press adds a line to `state\work-log.jsonl` (the Work tab's counts) and queues one tracker event in
  `state\tracker-queue.jsonl`. `push-tracker.ps1` sends it by the rules in `config\tracker-rules.json`:
  WhatsApp to Outreach_Log (Channel = WhatsApp), jobs to Applications (Status "Applied <date> (you)"), posts to
  Content_Calendar, requests to LinkedIn_Requests, bids and DMs to Client_Hunt, SEO and client work to SEO_Client_Work.
  The Dashboard tab's formulas count those rows.
- A press on a draft finds the same row the approved draft wrote (same company and role, or same hook), so it is
  updated, not added twice.
- **Remove** takes a press back. Before the next tracker update it is simply dropped; after it, undo that batch in
  Settings > Tracker.
- Approve SEO_Client_Work and Client_Hunt once in Settings > Tracker. They need the new `tracker-append.gs`
  (Extensions > Apps Script: paste, Save, Deploy > Manage deployments > Edit > New version).

## Import leads (Work tab)

**Choose CSV and import** takes a Lead Studio CSV export (or any CSV with Company, Email, Website, Country columns;
Phone and WhatsApp columns are kept) and runs `scripts\leads-import.ps1` on it. It only adds new leads:

- Skipped: the same email or company domain twice in the file, leads imported before (`state\leads\leads.csv`),
  addresses or domains in `state\suppression.csv`, people already in `outreach.md`, and leads already in Leads_Final
  by email or website domain (read through the tracker web app).
- Added on Hold: Canada (no cold email there) and personal addresses (gmail and similar).
- New rows get an ID like `L261223-01`, Status "New (app import)", Next action "Mail 1" and Date added, and go to
  Leads_Final at the next tracker update (rule `lead-added`, mode `append_only`: a lead already there is never changed).
- A report of every row is saved in `state\leads\import-<time>.csv`; the Work tab shows the last import's counts.

## WhatsApp second touch (Work tab and Drafts)

WhatsApp is never the first touch, and you send every message yourself from WhatsApp.

- `scripts\whatsapp-candidates.ps1` (first step of the morning plan, or Work tab > Work out today's list) writes
  `state\whatsapp-candidates.json`: leads whose email 1 went out 3+ days ago (outreach.md), with no reply in
  `inbox\mail`, a published WhatsApp number (the WhatsApp column of Leads_Final or of an imported list, never a plain
  phone number), not in Canada, India, Pakistan or Bangladesh, not suppressed, not messaged on WhatsApp before.
  At most 3 a day, minus the ones you logged today; none on days off.
- lead-collections drafts kind `whatsapp` only for that list. The runner flags any other WhatsApp draft
  `whatsapp_check` (not on the list, a second one to the same number, or over the day's limit).
- On a WhatsApp draft: **Open in WhatsApp** opens `https://wa.me/<number>?text=...` with the text filled in; nothing is
  sent until you press Send in WhatsApp. Then **I sent it** logs it (Outreach_Log, Channel = WhatsApp, next date +3 days).

## Jobs (Work tab)

- **Add jobs you found**: paste links or titles; they are saved as `inbox\leads\jobs-<today>-<time>.txt`, which
  lead-growth reads as today's job list.
- **Find jobs now** (and the evening plan): lead-growth searches public job boards (read only) for remote roles that
  fit, writes `outbox\reports\<today>-jobs.csv`, then drafts applications. It never applies, signs up or logs in.
- **Applications (last 14 days)**: each job_application draft with Open (the job page, after you confirm),
  I applied (logs it: Applications tab, Status "Applied <date> (you)") and Skip (rejects the draft).
- Drafts that mention India or Pakistan (or their main cities, or IST) are flagged `region_check`.

## SEO, client work and client hunt (Work tab)

- **SEO and client work this week**: your SEO task done / Client work done presses (with hours), plus every website
  draft the team put on a site as an unpublished draft. push-tracker adds one SEO_Client_Work row per site draft
  (event `site_draft`: Type SEO for your own sites, Client work when the target's owner is client; Status
  "Draft on site (unpublished, publish it yourself)").
- **Client hunt**: your Bid or DM presses this week; any with a Next date of today or earlier shows first as a
  follow-up due. Each press is a Client_Hunt row.

## Targets vs actual (Work tab)

The tracker's **Dashboard** tab counts your work tabs (Outreach_Log, Applications, Content_Calendar,
LinkedIn_Requests, Client_Hunt, SEO_Client_Work, Leads_Final) for today, this week and this month against the TARGET
rows in Weekly_KPI. `scripts\read-dashboard.ps1` reads it (read only) after every tracker update in the morning,
midday, evening and night plans, saves `state\dashboard.json` and writes `outbox\reports\<today>-targets.md`.

The Work tab's first card shows that table; a measure behind its week target is red. **Update and read the tracker**
sends what you logged and reads the numbers again. Targets come only from Weekly_KPI; the app never makes one up.

## Phone and submit after your Approve

Each item still needs your Approve, one at a time. Nothing is posted, sent or published before it.

- **Phone list and Run now:** Outcomora's Phone remote card shows today's to-do as Now, Next, Ready for review, Blocked
  and Done. Run now on a waiting item starts it in this app's queue at the next sync (about every 5 minutes).
- **Approve from the phone** (Settings > Approvals = this app): the last 7 days' waiting drafts also show on
  Outcomora's Review queue. Approve or Reject there starts a 2-minute Undo. After that, this app applies it with its own
  buttons (Approve, Approve and send in send mode, Reject with your reason), once, if the draft is still waiting here.
- **Website posts:** 2 minutes after you approve a blog draft (Undo on the draft stops it), it goes to its site as an
  unpublished draft. For a site with its own agent API, tick **Publish after my Approve** in Settings > Targets to have
  a new post published as well (the site must have `WEBTRICKER_AGENT_PUBLISH=true`, and it allows 2 a day). Revisions
  always wait for you in the site's admin.
- **LinkedIn posts:** approve them on Outcomora's Review queue. With `LINKEDIN_AUTO_PUBLISH=true` and
  `LINKEDIN_PUBLISH_ENABLED=true` in Vercel, Outcomora posts one 2 minutes after your Approve (Undo stops it), 2 a day at
  most. A post approved only in this app is not posted for you, because only Outcomora holds the LinkedIn connection.
- **Job applications:** when the job asks for applications by email, the draft has that address in To and works like
  any email (Zoho Drafts, or Approve and send, under the daily cap of 6), with a CV attached (see below). A job applied for on its own site stays yours:
  accounts, terms and declarations there are never done by the app.

Every step is in the audit log (site_push, site_publish, email_sent, linkedin_published, remote_command).

## Search Console for the SEO lead (read only)

Once set up, every Sunday's SEO run first reads Search Console and saves Dates.csv (90 days), Queries.csv and
Pages.csv (28 days) into `ai-team\inbox\seo\<project>\`. The Projects page draws Clicks from search from it.

1. Google Cloud console: make a project, enable **Google Search Console API**, set up the OAuth consent screen
   (External), then press **Publish app** so it is In production: a Testing app's sign-in stops working after 7 days.
   Then Credentials > Create credentials > OAuth client ID > **Desktop app**. At sign-in Google says the app is not
   verified, because it is your own: Advanced > Go to (your app's name).
2. Put its client ID and secret in `config\.env` as `GSC_CLIENT_ID` and `GSC_CLIENT_SECRET`.
3. Run `scripts\gsc-auth.ps1` once, sign in with the Google account that sees your sites, allow
   "View Search Console data". It saves the refresh token in Windows Credential Manager.
4. Read now: Settings > Scripts > gsc-pull, or `scripts\gsc-pull.ps1`.

Projects are the ones on the Projects page: those you added there and every site in Settings > Targets. A project uses
the Search Console site that matches its address (domain property first), or the one you pick on its page under
Project details > Search Console site (the list is filled by the first gsc-pull run). Read Search Console now on that
page runs gsc-pull.

## A CV made for each job

Your base CVs live outside this repo (it is public), in the folder `JOB_CV_DIR` names (like `D:\cv`). The evening
job run copies them into `ai-team\state\cv\base` (git-ignored), and lead-growth writes `state\memory\cv-facts.md`
from them once: check that file one time, because every tailored CV is built only from it.

For each job application the lead writes a CV for that job (`cv_markdown`). The runner checks every number, address,
link and phone in it against cv-facts.md, and that no NDA-list name is in it (otherwise `cv_check`, which keeps it from
being sent), then prints it to a PDF in `JOB_CV_DIR\generated`. The draft card shows the CV with Open the CV (PDF), so
you approve the email and the CV together. Only that exact PDF is attached (its SHA-256 is checked at send). A job with
no tailored CV gets `JOB_CV_FILE`, your default CV. The employer sees the file as `JOB_CV_ATTACH_NAME`.
PDF, .doc and .docx files are git-ignored everywhere in this repo.

