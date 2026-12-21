---
title: "Webtricker AI Team: Operating Guide"
subtitle: "প্রতিদিন app চালানোর নিয়ম · Version 1 · 22 Dec 2026"
---

# ১. এক নজরে

Webtricker AI Team একটা Windows desktop app (Tauri)। এটা `D:\automation`-এর `ai-team\scripts\*.ps1` চালায়, আর ৮টা lead agent ও ১০টা worker agent দিয়ে কাজ করায়।

**চারটা নিয়ম, কখনো বদলায় না:**

1. **Agent শুধু draft করে।** Email send, post, comment, connect, job apply, pay, push বা deploy, কোনোটাই app করে না। App-এ এমন কোনো button নেই।
2. **তুমি approve করো।** Drafts tab-এ (বা Outcomora-র Automation 90D tab-এ) Approve / Reject।
3. **তুমি নিজে send করো।** Approved email Zoho-তে **draft** হয়ে যায়; Zoho খুলে date দেখে তুমি Send চাপো।
4. **Secret কখনো chat বা screenshot-এ না।** Key, token, password শুধু `ai-team\config\.env`-এ থাকে। App `.env` থেকে শুধু দেখে value আছে কিনা, value পড়ে না।

**Business rules (RULES.md, সব agent মানে):** India বা Pakistan-এর job-এ bid না · Canada-য় cold email না · দিনে সর্বোচ্চ ৬টা Zoho email · শুক্রবার off (শুক্রবারের তারিখে draft হয় না) · NDA agency client-এর নাম বা project কোথাও না (`state\memory\nda-deny-list.md`) · বানানো number, testimonial, review না।

# ২. প্রতিদিনের রুটিন

Task Scheduler নিজে চালায় (শনি থেকে বৃহস্পতি, শুক্রবার off)। PC তখন জেগে থাকতে হবে।

| সময় (Dhaka) | কী চলে (নিজে) | তোমার কাজ |
|---|---|---|
| 07:30 Morning | sync-90d → Zoho inbox আনা → Sent mail log করা → Communication, Collections, Marketing → Engineer review → Zoho drafts → tracker | Today tab খোলো, plan দেখো, drafts approve করো |
| 13:00 Midday | নতুন inbox → Communication → Engineer review | নতুন reply drafts approve |
| 19:30 Evening | Growth: আজকের job application drafts → Engineer review | Job drafts দেখো, নিজে apply করো |
| 23:00 Night | Sent mail log → Data-Ads: KPI → Engineer: ৫ লাইনের day summary → Outcomora KPI + tracker | Summary পড়ো (২ মিনিট) |
| রবি 09:30 | SEO report, content calendar, growth memo | সপ্তাহের plan দেখো |
| শনি 18:00 | Weekly outreach scorecard | Scorecard দেখো |

**সকালের ১০ মিনিট (তোমার দিক):**

1. App খোলো → **Today** tab। উপরের **Today's plan** card-এ: Needs you, Overdue, Today in the 90D plan, Scheduled in the next 24 hours, Coming up (Plan_3_6M, next 14 days)।
2. Plan পুরনো মনে হলে **Refresh plan** চাপো (sync-90d চলে, শুধু পড়ে)।
3. কোনো item-এর button চাপলে Command খোলে, ওই lead আর item task হিসেবে বসানো থাকে। Run agent চাপো।
4. **Drafts** tab → প্রতিটা draft পড়ো → Approve / Reject। Risk flag নেই এমন সব একবারে: **Approve all without risk flags**।
5. প্রায় ১ মিনিট পর app নিজে `zoho-make-drafts` চালায় (Settings > Automation থেকে বন্ধ করা যায়)। তারপর **Zoho → Drafts** খোলো, তারিখ দেখো, নিজে **Send**।

**Zoho scheduled send:** তোমার account তারিখ month-first পড়ে (MM/dd/yyyy)। Schedule করার পর Outbox-এ বছর আর মাস ঠিক আছে কিনা একবার দেখে নিও।

# ৩. প্রতিটা tab

**Command (app এখানেই খোলে):** Agent বাছো (Leads বা Workers group), Engine (Auto / Claude only / Gemini only / OmniRoute only), Task লেখো, **Run agent** (Ctrl+Enter)। Output panel-এ live দেখায়: agent কী করছে, কোন file পড়ছে, timer, কোন engine। Worker-কে কাজ দিলে লেখা আসে "handed a job to worker-…"। **Stop** পুরো run থামায়। নিচে Runs and scripts: daily/weekly run এখনই চালানো, আর allowlisted scripts।

**Today:** Today's plan card · Waiting for you (pending drafts, ২৪ ঘণ্টার বেশি পুরনোগুলোতে হলুদ note, approved কিন্তু Zoho-তে যায়নি এমনগুলো) · Today's runs · **Record a decision** · Setup checks (.env, Zoho key, Gemini, Telegram, private files)। Number প্রতি মিনিটে নিজে refresh হয়।

**Drafts:** `ai-team\outbox\drafts\<date>\`-এর সব JSON draft। Filter: lead, status (Pending / Approved / Rejected / In Zoho / All), সময় (Today / 7 / 30 days)। Approve / Reject / Back to pending লেখে `outbox\approvals.csv`-এ। **Make Zoho drafts from approved** button-ও এখানে।

**Logs:** `ai-team\logs\<date>\`-এর সব log। কোনো run fail করলে প্রথমে এখানে দেখো।

**Team:** প্রতিটা lead-এর জন্য আলাদা view: কাজ, Public না Private, model, workers, তার drafts (৩০ দিন), ৭ দিনের runs আর reports (click করে পড়া যায়)। Button: **Give a task**, **Open drafts**, **Pause / Resume**।

**Settings:** Automation folder (`D:\automation`) · AI engine (Claude Code first / Gemini CLI first, fail হলে অন্যটা) · Stuck after N seconds, Stop after N minutes · Automation (approve-এর পর auto Zoho drafts) · Gemini (API key বা Antigravity Pro login) · Approvals (এই app-এ, নাকি Outcomora-য়)।

# ৪. Leads আর workers: কাকে কী বলবে

`lead-engineer` সব কাজ ঠিক lead-এর কাছে পাঠায় আর drafts review করে। বুঝতে না পারলে lead-engineer-কে দাও।

| Lead | কাজ | Workers | Privacy |
|---|---|---|---|
| lead-engineer | Routing, সব drafts review, summary | worker-engineer-checker (drafts RULES.md মানছে কিনা) | Private |
| lead-collections | Cold email sequence, follow-ups, invoice reminder | worker-collections-research (prospect-এর site থেকে ১টা সত্যি observation), worker-collections-followups (আজ কার follow-up due) | Private |
| lead-communication | Inbox আর chat triage, reply drafts | worker-communication-triage (reply today / later / FYI / spam) | Private |
| lead-data-ads | Daily KPI, weekly scorecard, ad/analytics export পড়া | worker-data-ads-counter (outreach আর draft গোনা) | Private |
| lead-developer | Task spec, branch-এ fix, draft PR | worker-developer-spec (একটা bug → numbered spec) | Private |
| lead-growth | 90-day plan, offers, pricing, proposals, Upwork bids, **job applications** | worker-growth-jobscout (আজকের job list fit score) | Private |
| lead-marketing | LinkedIn, Facebook, blog content | worker-marketing-writer (একটা post-এর ২-৩টা variant) | Public |
| lead-seo | webtricker.com, markupmarvel.com, outcomora.com-এর SEO/AEO/GEO audit, brief, fix spec | worker-seo-page-check (একটা URL), worker-seo-brief (একটা question-এর brief) | Public |

**Example tasks (Command-এ copy করে চালানো যায়):**

- lead-collections: `Draft step 2 follow-ups for everyone due today. Skip anyone in suppression.csv.`
- lead-collections: `Research these 3 agencies and draft step 1 emails: <URLs>.`
- lead-communication: `Triage today's inbox and draft replies for anything that needs an answer today.`
- lead-growth: `Score today's job list and draft applications for the top 3. No India or Pakistan.`
- lead-growth: `Draft a proposal for <client> from the attached brief.` (PDF attach করো)
- lead-marketing: `Draft 3 LinkedIn posts for this week from the content calendar.`
- lead-seo: `Check https://webtricker.com/services on-page SEO and write a fix spec.`
- lead-data-ads: `Write this week's outreach scorecard.`
- lead-developer: `Write a numbered task spec for this bug: <bug>.`
- lead-engineer: `Review today's drafts and tell me which ones break RULES.md.`

**Worker একা চালানো:** Command-এ Agent box-এর Workers group থেকে বাছো। উত্তর যায় `outbox\reports\<today>-<worker>.md`-এ। Worker কখনো draft বা send করে না।

**Workers শুধু Claude run-এ কাজ করে।** Gemini বা FreeLLMAPI run-এ lead নিজেই কাজটা করে।

# ৫. Engines: কোনটা কখন চলে

| Engine | কখন | কী লাগে |
|---|---|---|
| **Claude** (claude.ai login, Claude Pro) | Private কাজ সবসময় এখানে; file attach থাকলেও এখানে | একবার `claude-login.ps1` (বা Today-র **Log in Claude for the AI team**) |
| **FreeLLMAPI** (তোমার local free router) | শুধু public কাজ (marketing, SEO) আগে এখানে যায় | FreeLLMAPI চালু থাকতে হবে; `.env`-এ `OMNIROUTE_BASE_URL=http://127.0.0.1:31415`, `OMNIROUTE_TOKEN`, `OMNIROUTE_API=openai` |
| **Gemini** | Claude fail করলে (usage limit বা error) | `GEMINI_API_KEY`; free key-তে `GEMINI_SEND_PRIVATE_FILES=false` রাখো |

**Engine = Auto রাখো।** Public কাজ: FreeLLMAPI → Claude → Gemini। Private কাজ: Claude → Gemini। Public agent-এর task-এ leads, inbox, client, invoice বা email address থাকলে সেটা private হয়ে যায়। Status bar-এ Public/Private আর engine দেখায়।

AI team-এর Claude run চলে নিজের folder থেকে (`%LOCALAPPDATA%\WebtrickerAI\claude`)। তাই তোমার personal `~\.claude\settings.json`-এর OmniRoute gateway AI team-এ লাগে না। ওই file যেমন আছে তেমন থাকুক।

# ৬. Scripts আর schedule

App-এর Scripts list-এ শুধু এগুলো (কোনো free-form shell নেই):

| Script | কাজ |
|---|---|
| sync-90d | Outcomora 90D + tracker Plan_3_6M থেকে আজকের plan আনে (শুধু পড়ে) |
| zoho-fetch-inbox | নতুন Zoho mail `ai-team\inbox`-এ আনে |
| zoho-sync-outreach | তোমার Zoho Sent পড়ে `outreach.md`-এ log করে (শুধু পড়ে) |
| push-drafts | আজকের drafts approval queue-তে দেয় |
| zoho-make-drafts | Approved email → Zoho **draft** (send করে না) |
| zoho-test | Zoho key test: নিজেকে একটা test draft |
| push-metrics | আজকের KPI Outcomora-য় |
| push-tracker | Tracker-এ নতুন row: AI Outreach Log, AI Decisions, AI Daily KPIs (append only) |
| claude-team-setup | তোমার skills, plugins, MCP, CLAUDE.md AI team Claude run-এ share (শুধু read-only tools) |

**Task Scheduler:** `WebtrickerAI` folder-এ ৬টা task: Morning, Midday, Evening, Night, SundaySEO, Scorecard। সব থামাতে ওগুলো Disable করো। আবার register করতে:

```powershell
cd D:\automation
powershell -ExecutionPolicy Bypass -File ai-team\scripts\register-tasks.ps1
```

**একটা agent pause:** Team tab-এ Pause, অথবা `ai-team\config\paused.txt`-এ তার নাম লেখো।

# ৭. Today's plan আর plan-owners.json

`sync-90d.ps1` দুই জায়গা থেকে পড়ে: Outcomora (`GET /api/agent/today`, `AGENT_TOKEN` দিয়ে) আর tracker-এর **Plan_3_6M** tab (Apps Script-এর read action দিয়ে)। ফল যায় `state\today-plan.json`-এ। Outcomora বা tracker-এ কিছু done mark বা বদল করে না।

**কোন item কোন lead-এর:** `ai-team\config\plan-owners.json`।

- `source_owner`: 90D queue-এর jobs (`90d_job`) সবসময় **lead-growth**-এর। তবে agent নিজে বানালে সেই agent-এরই থাকে।
- `rules`: item-এর title, category বা platform-এ যে rule-এর শব্দ প্রথমে মেলে, সেই lead। কিছু না মিললে lead-engineer।

নতুন শব্দ যোগ করতে file edit করো, save করো, তারপর **Refresh plan**। App rebuild লাগে না।

Lead run হলে সে নিজের plan items team memory-তে পায় (Claude আর private engines-এ)। lead-engineer সব items দেখে।

# ৮. Decisions, notes, memory

**Record a decision (Today tab):** Decision আর Why লেখো। এটা `state\memory\decisions.md`-এ যায়: `- yyyy-MM-dd: decision. Why: why.`। পরের run থেকে সব agent মানে; নতুন decision পুরনোটাকে override করে। Tracker-এর AI Decisions tab-এও যায়।

Example: `No follow-ups to Retention Control until January. Why: they asked to wait.`

**Team notes:** প্রতিটা run শেষে `state\memory\team-notes.md`-এ একটা লাইন যোগ হয়, যাতে পরের run একই কাজ আবার না করে। তুমি নিজেও লাইন লিখতে পারো:

`- 2026-12-22 11:00 mosharaf NOTE: no follow-ups to Retention Control until January`

**Private files** (`state\memory\`): `nda-deny-list.md`, `company-facts.md`, `offers.md`, `case-studies.md`, `targets.md`, `brand-voice.md`, `outreach.md`, `suppression.csv`। এগুলো git-ignored, GitHub-এ যায় না। Facts বদলালে এখানে ঠিক করো।

# ৯. Attach আর voice

**Attach (Command tab):** **Attach file** (PDF, Excel, Word, CSV, text, ছবি, ২৫ MB পর্যন্ত), **Add link**, Task box-এ **Ctrl+V** দিয়ে screenshot, বা file drag-drop। File যায় `ai-team\inbox\attachments\<date>\`-এ। Excel/Word-এর text copy নিজে তৈরি হয়। পুরনো .xls / .doc পড়া যায় না, .xlsx / .docx / PDF করে দাও। File থাকলে Auto engine Claude নেয়।

**Voice:** **Speak** (Ctrl+M) চাপো, Bangla বা English বা দুটো মিলিয়ে বলো, **Stop** (Ctrl+M)। Esc চাপলে বাতিল। Text Task box-এ আসে। **নিজে কিছু চলে না:** text দেখো, ঠিক করো, তারপর Run agent। Language box: Auto, বাংলা, English, বা **বাংলা → English text** (Gemini/FreeLLMAPI-এর জন্য ভালো)। আগে FreeLLMAPI, তারপর Groq (`GROQ_API_KEY`)। Recording PC-তে থাকে না; log-এ শুধু engine আর length থাকে।

Mic blocked হলে: Windows Settings > Privacy & security > Microphone → **Microphone access** আর **Let desktop apps access your microphone** on করো।

# ১০. App update করা

**শুধু script বা config বদলালে (বেশিরভাগ সময়):**

```powershell
cd D:\automation
git switch main
git pull
```

**App-এর UI বা Rust বদলালে (.exe নতুন করে বানাতে হবে):**

```powershell
cd D:\automation
git switch main
git pull
cd ai-team\desktop
npm install
npx tauri build
```

Installer: `ai-team\desktop\src-tauri\target\release\bundle\nsis\Webtricker AI Team_0.1.0_x64-setup.exe`। Install করো, Settings-এ folder `D:\automation` আছে কিনা দেখো।

Build-এর আগে অবশ্যই `git switch main`, নাহলে পুরনো branch থেকে .exe বানাবে। PowerShell-এ `cd /d` না, `cd D:\automation` লেখো।

কোন change-এ rebuild লাগবে, আমি প্রতিটা PR-এর পরে বলে দেব।

# ১১. সমস্যা হলে (আজ পর্যন্ত যা দেখা গেছে)

| যা দেখবে | কারণ | কী করবে |
|---|---|---|
| `Argument types do not match` (PowerShell 5.1) | পুরনো sync-90d | `git pull` (main-এ fixed) |
| `New-Item : The given path's format is not supported` | পুরনো sync-90d | `git pull` (main-এ fixed) |
| Plan_3_6M পড়ে না, tracker-এ নতুন code কাজ করে না | Apps Script নতুন version deploy হয়নি | Apps Script > Deploy > Manage deployments > Edit > Version: New version > Deploy। Script property `TRACKER_SHEET_ID` আছে কিনা দেখো |
| Outcomora থেকে 401 / unauthorized | `.env`-এর `AGENT_TOKEN` আর Vercel-এর `AGENT_TOKEN` এক না | দুটো একই value করো; Vercel env বদলালে Redeploy |
| Public run Claude-এ চলে গেল / voice ধীর | FreeLLMAPI বন্ধ | FreeLLMAPI চালু করো, browser-এ `http://127.0.0.1:31415` খোলে কিনা দেখো; 404 হলে base URL-এর শেষে `/v1` দাও |
| "Claude not logged in" | AI team-এর Claude login নেই বা expire | `claude-login.ps1` → `/login` → `/exit` |
| Claude usage limit | Claude Pro limit | নিজে Gemini-তে যায়; Settings-এ fallback on আছে কিনা দেখো |
| Zoho error | Refresh token বা scope | `zoho-test` চালাও; নতুন Self Client code লাগলে ৪টা scope দিয়ে বানাও |
| App-এ হলুদ note: config\.env নেই | `.env` নেই | `.env.example` copy করে `.env` বানাও |
| Run "stuck" | ১২০ সেকেন্ড কোনো output নেই | Auto-তে অন্য engine-এ যায়; বারবার হলে Logs দেখো |

Script হাতে চালানোর নিয়ম:

```powershell
cd D:\automation
powershell -ExecutionPolicy Bypass -File ai-team\scripts\<script>.ps1
```

Error হলে পুরো error text বা screenshot পাঠাও। Screenshot-এ `.env` বা কোনো token যেন না থাকে।

# ১২. Safety

- Key, token, password, client secret কখনো chat-এ paste করো না, screenshot-এও না। ভুলে চলে গেলে সাথে সাথে rotate বা revoke করো, তারপর `.env` update করো।
- `.env` কখনো commit হয় না (git-ignored)। Leads, inbox, invoices, client names GitHub-এ যায় না।
- Private data কখনো free API-তে যায় না (FreeLLMAPI বা free Gemini key)।
- Agent কোনো কিছু send, post বা apply করতে চাইলে সেটা bug। থামাও, আমাকে জানাও।
- Draft-এ NDA agency-র নাম দেখলে Reject করো, আর `nda-deny-list.md`-এ নামটা আছে কিনা দেখো।
- Payment বা bank details বদলের কথা কোনো mail-এ এলে draft approve করো না; আগে নিজে যাচাই করো।

# Quick card

```powershell
# Update (script/config)
cd D:\automation
git switch main
git pull

# Today's plan refresh
powershell -ExecutionPolicy Bypass -File ai-team\scripts\sync-90d.ps1

# Approved emails -> Zoho drafts
powershell -ExecutionPolicy Bypass -File ai-team\scripts\zoho-make-drafts.ps1

# Claude login for the AI team
powershell -ExecutionPolicy Bypass -File ai-team\scripts\claude-login.ps1

# Rebuild the app (only when told)
cd D:\automation\ai-team\desktop
npm install
npx tauri build
```

**প্রতিদিন:** সকালে Today → plan → Drafts approve → Zoho-তে নিজে Send · সন্ধ্যায় job drafts দেখে নিজে apply · রাতে summary পড়ো · শুক্রবার off।
