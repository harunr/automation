# Webtricker AI team (ai-team/)

One Lead Engineer agent routes work to seven lead agents. Agents **draft**; you approve; you press send.
Nothing here sends email, posts, comments, applies, pushes or deploys.

Full manual: "Webtricker AI Automation Team: Setup Guide" (Claude Doc).

## What is where
- `.claude/agents/` (repo root): the 8 agents. `lead-engineer` routes; the 7 leads do the work.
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

## 4c. Your Google Sheets tracker and Outcomora get the same updates
- **Outcomora:** each outreach sync sends that day's sent-mail count to the Automation 90D KPIs
  (`/api/agent/metrics`), and the night run sends the full KPI row. Needs `OUTCOMORA_URL` and `AGENT_TOKEN`.
- **Tracker (Google Sheet):** `push-tracker.ps1` adds new outreach rows, decisions and daily KPIs to three tabs
  it creates in your tracker ("AI Outreach Log", "AI Decisions", "AI Daily KPIs"). Append only; your other tabs
  are not touched. Setup, once: paste `ai-team\integrations\tracker-append.gs` into the tracker
  (Extensions > Apps Script), set the script property `TRACKER_SECRET`, deploy it as a Web app (Execute as: Me,
  Who has access: Anyone), then put `TRACKER_WEBHOOK_URL` and `TRACKER_WEBHOOK_SECRET` in `config\.env`.
  Runs after the morning and night runs.

## 5. Schedule
`powershell -ExecutionPolicy Bypass -File ai-team\scripts\register-tasks.ps1`
Saturday to Thursday (Friday off): 07:30 morning, 13:00 midday, 19:30 evening, 23:00 night.
Sunday 09:30 weekly SEO/content/growth, Saturday 18:00 scorecard. Keep the PC awake then.
Pause one agent: add its name to `ai-team\config\paused.txt` (or press Pause in Outcomora).

## 6. Desktop app (optional, recommended)
`ai-team\desktop\` is a small Windows app: a command box to run any agent with a task, buttons for
the daily runs and scripts, a Drafts list with Approve / Reject (writes `outbox\approvals.csv`), and
logs. It never sends. Claude Code runs agents first; if it fails (usage limit or error),
`run-agent.ps1` reruns the task on Gemini CLI (one-time setup: `npm install -g @google/gemini-cli`
and `GEMINI_API_KEY` in `config\.env`; no key = no fallback). Change the order in the app's Settings (`config\engines.json`). Build steps: `ai-team\desktop\README.md` (Rust + C++ Build Tools once, then
`npm install` and `npm run dev` in `ai-team\desktop`).

**Voice commands (desktop app):** add `GROQ_API_KEY=` (free key from console.groq.com) to `config\.env`.
FreeLLMAPI is tried first if `OMNIROUTE_BASE_URL` points at it, then Groq. Press Speak (Ctrl+M) on the Command
tab, talk, press Stop, check the text, then Run agent. Details: `ai-team\desktop\README.md`.

## Not tested yet
These PowerShell scripts were written without a Windows machine to run them on. Run `zoho-test.ps1`
and one manual `run-agent.ps1` first and fix any error before registering the schedule.
