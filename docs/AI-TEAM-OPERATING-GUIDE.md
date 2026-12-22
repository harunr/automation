---
title: "Webtricker AI Team: Operating Guide"
subtitle: "প্রতিদিন app চালানোর নিয়ম · Version 3 · 22 Dec 2026 (PR #13 থেকে #23, main 793d201)"
---

# ১. এক নজরে

Webtricker AI Team একটা Windows desktop app (Tauri)। এটা `D:\automation`-এর `ai-team\scripts\*.ps1` চালায়, আর ৮টা lead agent ও ১০টা worker agent দিয়ে কাজ করায়।

**পাঁচটা নিয়ম, কখনো বদলায় না:**

1. **Agent শুধু draft করে।** Agent বা schedule কখনো email send, post, comment, connect, job apply, pay, push বা deploy করে না। একটাই ব্যতিক্রম, যেটা তুমি চেয়েছিলে: Drafts-এ প্রতিটা email-এর পাশে **Approve & send via Zoho**। তুমি নিজে চাপলে আর confirm করলে শুধু ওই একটা mail যায় (দিনে সর্বোচ্চ ৬টা)।
2. **তুমি approve করো।** Drafts tab-এ (বা Outcomora-র Automation 90D tab-এ) Approve / Reject।
3. **তুমি নিজে send করো।** Approved email Zoho-তে **draft** হয়ে যায়; Zoho খুলে date দেখে তুমি Send চাপো।
4. **Secret কখনো chat বা screenshot-এ না।** Key, token, password থাকে `ai-team\config\.env`-এ, অথবা Windows Credential Manager-এ (Settings > Keys)। App `.env` থেকে শুধু দেখে value আছে কিনা, value পড়ে না।
5. **Website-এ শুধু unpublished draft যায়।** Approve করা blog post বা revision site-এ draft হয়ে বসে (target `live` mode-এ থাকলে)। Publish তুমি নিজে করো।

**যা নিজে থেকে হয়, তোমাকে জিজ্ঞেস করে না:** Google Sheets tracker update (প্রতিটা tab একবার approve করার পর), Today's plan sync, Zoho inbox আনা, Sent mail log, Zoho draft বানানো, KPI, backup। তোমার yes লাগে শুধু যেখানে কিছু বাইরে যায়: email send, post, apply, site-এ publish, merge বা deploy।

**এখনকার অবস্থা (22 Dec, রাত):** App main `793d201` থেকে build আর install হয়েছে, tracker-এর নতুন Apps Script deploy হয়েছে। বাকি: (১) Settings > Tracker-এ একবার **Read the sheet's columns** আর **Approve all** (৭b), (২) webtricker.com-এ site draft চাইলে `WEBTRICKER_AGENT_TOKEN` বসিয়ে webtricker-v2 deploy (১৩)।

**Business rules (RULES.md, সব agent মানে):** India বা Pakistan-এর job-এ bid না · Canada-য় cold email না · দিনে সর্বোচ্চ ৬টা Zoho email · শুক্রবার off (শুক্রবারের তারিখে draft হয় না) · NDA agency client-এর নাম বা project কোথাও না (`state\memory\nda-deny-list.md`) · বানানো number, testimonial, review না।

# ২. প্রতিদিনের রুটিন

Task Scheduler নিজে চালায় (শনি থেকে বৃহস্পতি, শুক্রবার off)। PC তখন জেগে থাকতে হবে।

| সময় (Dhaka) | কী চলে (নিজে) | তোমার কাজ |
|---|---|---|
| 07:30 Morning | sync-90d → Zoho inbox আনা → Sent mail log করা → Communication, Collections, Marketing → Engineer review → Zoho drafts → tracker | Today tab খোলো, plan দেখো, drafts approve করো |
| 13:00 Midday | নতুন inbox → Communication → Engineer review → Zoho drafts → tracker | নতুন reply drafts approve |
| 19:30 Evening | Growth: আজকের job application drafts → Engineer review → tracker | Job drafts দেখো, নিজে apply করো |
| 23:00 Night | Sent mail log → Data-Ads: KPI → Engineer: ৫ লাইনের day summary → Outcomora KPI + tracker | Summary পড়ো (২ মিনিট) |
| 23:30 প্রতিদিন | Backup (`D:\automation-backups\<date>.zip`) | কিছু না |
| মঙ্গল, বৃহস্পতি 10:00 | Website: নতুন post draft (approve করা site target-এ) | Draft দেখো, approve করলে site-এ unpublished draft |
| বুধ 10:00 | Website: পুরনো একটা post refresh draft | একই |
| রবি 09:30 | SEO report, content calendar, growth memo | সপ্তাহের plan দেখো |
| শনি 18:00 | Weekly outreach scorecard | Scorecard দেখো |

"tracker" মানে `push-tracker`: approve করা tab-গুলোতে ঠিক row-এর ঠিক column নিজে update হয় (৭b)।

**সকালের ১০ মিনিট (তোমার দিক):**

1. App খোলো → **Today** tab। একদম উপরে **Today's progress**: আজকের কত % Done, সাথে ৭ বা ৩০ দিনের graph। তার নিচে **Today at a glance**, তারপর **Today's plan** card-এ: Needs you, Overdue, Today in the 90D plan, Scheduled in the next 24 hours, Coming up (Plan_3_6M, next 14 days)।
2. Plan পুরনো মনে হলে **Refresh plan** চাপো (sync-90d চলে, শুধু পড়ে)।
3. কোনো item-এর বাঁয়ের lead button চাপলে Command খোলে, ওই lead আর item task হিসেবে বসানো থাকে। Run agent চাপো। কাজ হয়ে গেলে ডানের **Done** চাপো (Plan_3_6M item হলে tracker-এর Done? cell নিজে বদলায়)।
4. **Drafts** tab → প্রতিটা draft পড়ো → Approve / Reject। Risk flag নেই এমন সব একবারে: **Approve all without risk flags**।
5. প্রায় ১ মিনিট পর app নিজে `zoho-make-drafts` চালায় (Settings > Automation থেকে বন্ধ করা যায়)। তারপর **Zoho → Drafts** খোলো, তারিখ দেখো, নিজে **Send**।

**Zoho scheduled send:** তোমার account তারিখ month-first পড়ে (MM/dd/yyyy)। Schedule করার পর Outbox-এ বছর আর মাস ঠিক আছে কিনা একবার দেখে নিও।

# ৩. প্রতিটা tab

**উপরে ডানে লাল Pause all:** এখন যা চলছে থামায়, queue খালি করে, পরের সব scheduled run skip করে। আবার চালাতে **Resume all**। Pause থাকলে উপরে হলুদ লেখা দেখায়।

**Command (app এখানেই খোলে):** চ্যাটের মতো। বাঁয়ে **History**: প্রতিটা session (প্রথম command আর তারিখ), নতুনটা উপরে, কখনো নিজে মোছে না। Agent বাছো, Engine (Auto রাখো), দরকার হলে **Target** (কোন site বা project), Task লেখো বা Speak, **Run agent** (Ctrl+Enter)। Run চাপলেই Task box খালি হয়। চলার মধ্যে আরও command দিলে button হয় **Add to queue**, একটার পর একটা নিজে চলে, প্রতিটার result session-এ থাকে। **Stop** চলমান run থামায় আর queue বাতিল করে। উপরের এক লাইনের strip: কয়টা approve বাকি, আজ কয়টা হলো, কয়টা fail, পরের run কখন।

**Today:** **Today's progress** (আজকের % Done আর ৭/৩০ দিনের graph) · **Today at a glance**: Waiting on you · Done today · Failed today · Next scheduled runs (ছুটির দিন বাদ)। তারপর Today's plan card · drafts-এর সংখ্যা · **Record a decision** · Setup checks · **Self-test (this PC)**: sleep setting, wake timers, Windows Update active hours, scheduled tasks, disk, git branch, GitHub-এ update আছে কিনা, শেষ backup কবে। App খুললেই self-test চলে, কিছু বদলায় না। লম্বা list-গুলো (at a glance, plan, decisions, checks, drafts, targets, tracker) একটা নির্দিষ্ট height-এ থাকে, ভেতরে scroll হয়, তাই page লম্বা হয় না।

**Drafts:** `ai-team\outbox\drafts\<date>\`-এর সব JSON draft। Filter: lead, status (Pending / Approved / Rejected / In Zoho / Sent / On site / All), সময়। Email-এ দুটো button: **Approve (to Zoho Drafts)** = Zoho-তে draft হয়, তুমি Zoho থেকে send করো; **Approve & send via Zoho** = confirm-এর পর শুধু ওই mail এখনই যায়। Website draft-এর preview দেখায় (title, SEO title, description)। Flag থাকলে (risk, `injected?`, `stale` = ৭ দিনের পুরনো, `send date passed`) **Approve all without risk flags** সেটা বাদ দেয়, নিজে পড়ে approve করো।

**Logs:** `ai-team\logs\<date>\`-এর সব log। কোনো run fail করলে প্রথমে এখানে দেখো। **Audit log**: team যা করেছে প্রতিটা ধাপ এক লাইনে (run, draft, flag, approve, Zoho draft, send, site push, hand-off, Pause all, backup), filter করা যায়। Key বা mail-এর লেখা এখানে থাকে না।

**Team:** প্রতিটা lead-এর জন্য আলাদা view: কাজ, Public না Private, model, workers, তার drafts (৩০ দিন), ৭ দিনের runs আর reports (click করে পড়া যায়)। Button: **Give a task**, **Open drafts**, **Pause / Resume**।

**Settings:** **Reliability** (ছুটির দিন, quiet hours, কোন alert phone-এ যাবে, Start with Windows) · **Backups** (folder, Back up now, Restore) · **Keys** (Credential Manager) · **Engines / Models** (order, on/off, Private OK, daily cap, Test, নতুন engine যোগ) · **Targets** (Add a site, site আর project, Board) · **Tracker** (Google Sheets: tab approve, change list, Undo) · Automation folder (`D:\automation`) · Stuck/Stop সময় · auto Zoho drafts · Gemini mode · Approvals (এই app-এ, নাকি Outcomora-য়)।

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

**Engine = Auto রাখো।** Order ঠিক করো Settings > **Engines / Models**-এ: উপরেরটা আগে চলে, fail করলে, daily cap ছুঁলে বা usage limit হলে পরেরটা। কোনো engine পরপর ৩ বার fail করলে ১ ঘণ্টা বিশ্রাম নেয়, phone-এ একবার alert যায়। নতুন free model (OpenRouter, Groq, NVIDIA, Ollama…) যোগ করো Add form দিয়ে: নাম, base URL, `.env`-এর variable-এর নাম, model। Key নিজে কখনো এখানে লিখবে না। Private আর client কাজ যায় শুধু **Private OK** দেওয়া engine-এ আর Claude login-এ। একসাথে একটাই Claude run চলে। Default order: Public কাজ: FreeLLMAPI → Claude → Gemini। Private কাজ: Claude → Gemini। Public agent-এর task-এ leads, inbox, client, invoice বা email address থাকলে সেটা private হয়ে যায়। Status bar-এ Public/Private আর engine দেখায়।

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
| push-tracker | Tracker update: AI tab-গুলোতে নতুন row, আর Settings > Tracker-এ approve করা tab-গুলোতে ঠিক row-এর ঠিক column (কখনো row delete করে না, সব বদল Undo করা যায়) |
| tracker-schema | Tracker-এর tab আর column-এর নাম পড়ে (শুধু পড়ে) |
| claude-team-setup | তোমার skills, plugins, MCP, CLAUDE.md AI team Claude run-এ share (শুধু read-only tools) |

**Task Scheduler:** `\WebtrickerAI\` folder-এ ৯টা task: Morning, Midday, Evening, Night, SundaySEO, Scorecard, WebsiteNewPost, WebsiteRefresh, Backup। সব থামাতে app-এর **Pause all** চাপো (বা ওগুলো Disable করো)। কোনটা কখন চলেছে দেখতে:

```powershell
Get-ScheduledTask -TaskPath "\WebtrickerAI\" | Get-ScheduledTaskInfo | Select-Object TaskName, LastRunTime, LastTaskResult, NextRunTime | Format-Table -AutoSize
```

`LastTaskResult` 0 মানে ঠিক চলেছে। `-TaskName "WebtrickerAI*"` দিয়ে খুঁজলে পাবে না, `-TaskPath` লাগে। আবার register করতে:

```powershell
cd D:\automation
powershell -ExecutionPolicy Bypass -File ai-team\scripts\register-tasks.ps1
```

**একটা agent pause:** Team tab-এ Pause, অথবা `ai-team\config\paused.txt`-এ তার নাম লেখো।

# ৭. Today's plan আর plan-owners.json

`sync-90d.ps1` দুই জায়গা থেকে পড়ে: Outcomora (`GET /api/agent/today`, `AGENT_TOKEN` দিয়ে) আর tracker-এর **Plan_3_6M** tab (Apps Script-এর read action দিয়ে)। ফল যায় `state\today-plan.json`-এ। পড়া কিছু বদলায় না।

**Done বাটন:** প্রতিটা item-এর পাশে **Done**। চাপলে app-এ done হয় (`state\done.json`), আর Plan_3_6M item হলে tracker-এর Done? cell-ও নিজে update হয় (Plan_3_6M tab approve করা থাকলে)। 90D task Outcomora-তে আলাদা করে tick করতে হয়। ভুল হলে Undo।

**Today's progress:** Today tab-এর উপরে আজকের কত % Done (আজকের বা overdue plan item, তোমার অপেক্ষায় থাকা job, আজকের drafts; Done = Done চাপা বা approve/reject করা), সাথে 7 বা 30 দিনের graph।

**কোন item কোন lead-এর:** `ai-team\config\plan-owners.json`।

- `source_owner`: 90D queue-এর jobs (`90d_job`) সবসময় **lead-growth**-এর। তবে agent নিজে বানালে সেই agent-এরই থাকে।
- `rules`: item-এর title, category বা platform-এ যে rule-এর শব্দ প্রথমে মেলে, সেই lead। কিছু না মিললে lead-engineer।

নতুন শব্দ যোগ করতে file edit করো, save করো, তারপর **Refresh plan**। App rebuild লাগে না।

Lead run হলে সে নিজের plan items team memory-তে পায় (Claude আর private engines-এ)। lead-engineer সব items দেখে।

# ৭b. Tracker নিজে থেকে update (Settings > Tracker)

Tracker: "Webtricker Tracker Dec2026-Feb2027 v6" (Google Sheets)। App কথা বলে tracker-এর ভেতরের Apps Script web app-এর সাথে (`ai-team\integrations\tracker-append.gs`), `.env`-এর `TRACKER_WEBHOOK_URL` আর `TRACKER_WEBHOOK_SECRET` দিয়ে।

**একবারের setup (script deploy হয়ে গেছে, এখন শুধু এটুকু):**

1. **Read the sheet's columns** চাপো (শুধু পড়ে)।
2. প্রতিটা tab-এর card-এ দেখো কোন column লিখবে। **Approve** একবার চাপো (বা "Approve all")। সেদিন থেকে tab-টা নিজে update হয়, আর জিজ্ঞেস করে না।
3. প্রতিটা morning, midday, evening আর night run-এর পর `push-tracker` চলে: পাঠানো email → Outreach_Log, Leads_Final, Send_Queue; reply → Leads_Final, Replies_To_Handle; approve করা job application → Applications; post → Content_Calendar; LinkedIn connect → LinkedIn_Requests; দিনের KPI → Weekly_KPI-র ACTUAL row; Done → Plan_3_6M।
4. Row কখনো delete হয় না, header আর formula cell বদলায় না, approve-এর আগের কিছু পাঠায় না। প্রতিটা বদল tracker-এর **AI Change Log** tab-এ পুরনো value সহ থাকে, আর Settings > Tracker-এর list থেকে **Undo** করা যায়।
5. নতুন `tracker-append.gs` এলে: নিচের command code-টা clipboard-এ নেয়। Apps Script-এ পুরনো code মুছে paste > Save > Deploy > Manage deployments > pencil (Edit) > Version: New version > Deploy। URL একই থাকে, `.env` বদলাতে হয় না।

```powershell
Get-Content D:\automation\ai-team\integrations\tracker-append.gs -Raw | Set-Clipboard
```

**কোন event কোন tab-এ (config\tracker-rules.json):**

| Event | Tab | কী বদলায় |
|---|---|---|
| তুমি Zoho থেকে email পাঠালে | Outreach_Log | নতুন row: Lead ID, Email, Touch #, Sent date, Next action, Next date (৪ দিন পর) |
| | Leads_Final (Email দিয়ে খোঁজে) | Status = Already contacted, Contacted? = Yes (date), Next action |
| | Send_Queue (Email + Email#) | Status = sent, Sent? = Yes (date) |
| যাকে mail করেছ তার reply এলে | Leads_Final | Replied? = Yes (date), Next action |
| | Replies_To_Handle | নতুন row (address প্রতি একটা), My reply status = To reply |
| | Outreach_Log | শেষ touch-এর row-এ Reply |
| Job application draft approve | Applications | নতুন row, Status = Draft approved (apply yourself) |
| LinkedIn/Facebook post approve | Content_Calendar | নতুন row, Status = Approved draft |
| LinkedIn connect note approve | LinkedIn_Requests | নতুন row |
| রাতের KPI (দিন শেষ হলে) | Weekly_KPI | সেই সপ্তাহের ACTUAL row-এ যোগ হয় |
| Today-তে Done (Plan_3_6M item) | Plan_3_6M | Done? = Done (date) |

Leads_Final-এ না থাকা নতুন lead হলে Outreach_Log-এ Lead ID হয় `NEW নাম (email)`। Sheet-এ কোনো column না পেলে সেটা বাদ দেয় (card-এ "Missing" দেখায়)। Settings > Tracker-এর **Update tracker now** দিয়ে এখনই পাঠানো যায়; না চাপলেও পরের run-এর পর যায়।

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

# ১০. Targets: যেকোনো site, project বা research

`ai-team\config\targets.json` (copy করো `targets.example.json` থেকে; git-ignored, client-এর নাম PC-তেই থাকে)। প্রতিটা target-এ: type (site / project / research), adapter (agent-api = webtricker.com, wordpress, read-only), privacy, `allow` (শুধু read, draft, revise হতে পারে; publish/send/delete/deploy কখনো না), mode (`dry-run` দিয়ে শুরু; কয়েকটা দেখে নিয়ে `live`)।

- **নতুন site যোগ করা (যেকোনো site):** Settings > Targets > Add a site-এ address দাও (live site, client site, বা XAMPP-এর `http://localhost/...`), own বা client বাছো, **Check site** চাপো। Agent শুধু public page পড়ে stack বের করে (WordPress, WooCommerce, Next.js, Shopify, Webflow, Framer, Wix ইত্যাদি), কোন access আছে দেখে, আর একটা setup প্রস্তাব করে: adapter, কী করতে পারবে, privacy, কোন lead, কোন schedule, আর তোমার কী করতে হবে। lead-engineer প্রস্তাবটা দেখে মত দেয়। **Approve setup** না চাপা পর্যন্ত কিছু চালু হয় না; approve করলেও dry-run-এ শুরু হয়।
- Command-এ **Target** বাছলে agent ওই site-এর rules, notes, board আর post list পায়।
- Approve করা website draft পাঠাতে: Settings > Targets > **Send approved website drafts** (dry-run-এ শুধু দেখায় কী যেত)।
- Post list নতুন করে পড়তে: **Read post lists**।
- webtricker.com-এর জন্য VPS-এ `/etc/webtricker.env` আর PC-র `config\.env`-এ একই `WEBTRICKER_AGENT_TOKEN` (৩২ অক্ষরের বেশি) লাগবে, আর webtricker-v2 PR #118 deploy।
- Research target: শুধু report, প্রতিটা তথ্যের সাথে source link আর তারিখ। Source ছাড়া কয়টা আছে runner output-এ বলে দেয়।

# ১১. Leads একসাথে কাজ করে (hand-off আর board)

একটা lead-কে target সহ কাজ দাও (যেমন lead-engineer: "white-label Next.js নিয়ে একটা post আর সেই post-এর link দিয়ে outreach email")। প্রতিটা lead তার অংশ করে, শেষে `HANDOFF: <lead> | <task>` লিখে পরের lead-কে দেয়। Runner সেগুলো একটার পর একটা চালায়, শেষে lead-engineer সব draft একবার review করে। যেকোনো engine-এ কাজ করে।

- সীমা: একটা chain-এ ৩ hop, একটা target-এ দিনে ৬টা hand-off run, যে দিয়েছে তাকে ফেরত দেওয়া যায় না, Pause all-এ বা ছুটির দিনের scheduled run-এ কিছু চলে না।
- **Board** (Settings > Targets > Board): কে কাকে দিল, কী কাজ, done/failed/skipped, কোন file। নিচে target-এর notes: প্রতিটা run কী করল।
- পুরো chain একটা run, তাই Stop বা Pause all চাপলে পুরো chain থামে।

# ১২. চালু রেখে চলে যাও (reliability)

- **Pause all / Resume all:** উপরে ডানে।
- **ছুটির দিন আর quiet hours** (Settings > Reliability): ছুটির দিনে কোনো scheduled run শুরু হয় না (default শুক্রবার)। Quiet hours-এ (default রাত ১১:৩০ থেকে সকাল ৭টা) alert জমে, শেষে এক মেসেজে আসে।
- **Phone alert (Telegram):** শুধু যখন তোমাকে কিছু করতে হবে: login বা key সমস্যা, সব engine-এ fail, restart-এ কাজ কেটে যাওয়া, run-এ approve করার draft হয়েছে। একই alert ৬ ঘণ্টায় একবারের বেশি না।
- **Start with Windows** (Settings > Reliability): sign-in-এর পর app নিজে খোলে (minimized), restart-এ কেটে যাওয়া কাজ খোঁজে। Draft না বানিয়ে কেটে যাওয়া কাজ একবার আবার চলে; draft বানিয়ে ফেলা বা site-এ push করা কাজ কখনো আবার চলে না। Update restart-এর পর Windows sign-in screen-এ অপেক্ষা করে; sign in করলেই আবার চলে।
- **Backup:** প্রতি রাত ১১:৩০-এ `D:\automation-backups\<date>.zip` (state, `.env` ছাড়া config, approvals, ৩০ দিনের drafts ও reports), ৩০টা রাখে। ৬০ দিনের পুরনো logs মাসিক zip-এ যায়। **Restore** আগে এখনকার সব কিছুর একটা "before-restore" backup নেয়, কোনো file মোছে না, `.env` ছোঁয় না।
- **Keys in Credential Manager** (Settings > Keys): key paste করে Save; app কোনো copy রাখে না। তারপর `.env` থেকে ওই লাইনটা নিজে মুছে দাও। Log-এ কোনো key-র value কখনো লেখা হয় না।
- **Injection guard:** কোনো draft-এ task-এ ছিল না এমন link, email address বা phone number থাকলে, বা AI-কে নির্দেশ দেওয়ার মতো লেখা থাকলে, `injected?` flag বসে। নিজে পড়ে সিদ্ধান্ত নাও।

# ১৩. App update করা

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

**এখন পর্যন্ত (Version 3):** PR #13 থেকে #23 main-এ merge হয়েছে (`793d201`)। তুমি app build আর install করেছ, tracker script deploy করেছ। নতুন PC-তে বা নতুন করে সব বসাতে:

```powershell
cd D:\automation
git switch main
git pull
cd ai-team\desktop
npm install
npx tauri build
Get-ChildItem src-tauri\target\release\bundle\nsis\*.exe | Sort-Object LastWriteTime | Select-Object -Last 1 | ForEach-Object { Start-Process $_.FullName }
cd D:\automation
powershell -ExecutionPolicy Bypass -File ai-team\scripts\register-tasks.ps1
if (-not (Test-Path ai-team\config\targets.json)) { Copy-Item ai-team\config\targets.example.json ai-team\config\targets.json }
```

তারপর: app খুলে Today-তে Self-test দেখো → Settings > Reliability-তে Start with Windows → Settings > Backups > Back up now → Settings > Tracker > Read the sheet's columns > Approve all।

**webtricker.com-এ site draft চালু করা (PR #118, merge হয়েছে, deploy বাকি):**

1. PC-তে একটা নতুন token বানাও। এই command token-টা শুধু clipboard-এ রাখে, screen-এ দেখায় না:

```powershell
$b = New-Object byte[] 32; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($b); ([BitConverter]::ToString($b) -replace '-','').ToLower() | Set-Clipboard
```

2. `D:\automation\ai-team\config\.env`-এ একটা লাইন যোগ করো: `WEBTRICKER_AGENT_TOKEN=` তারপর paste।

```powershell
notepad D:\automation\ai-team\config\.env
```

3. VPS-এ SSH করে `/etc/webtricker.env`-এ একই লাইন যোগ করো (একই token):

```bash
sudo nano /etc/webtricker.env
```

4. PC-র Git Bash থেকে webtricker-v2 folder-এ deploy:

```bash
bash deploy/deploy.sh origin/main
```

5. App-এ Settings > Targets > **Read post lists**। webtricker target `dry-run`-এ থাকে; কয়েকটা draft ঠিক দেখলে `targets.json`-এ `"mode": "live"` করো। Token কখনো chat বা screenshot-এ দিও না।

# ১৪. সমস্যা হলে (আজ পর্যন্ত যা দেখা গেছে)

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
| "Pause all is on, so nothing runs" | Pause all চাপা আছে | উপরে ডানে **Resume all** |
| Run-এ লেখা "WAIT: another job is using target-…" | একই site-এ আরেকটা job চলছে | কিছু করতে হবে না; ৩০ মিনিট পর্যন্ত অপেক্ষা করে |
| Draft-এ `injected?` flag | অচেনা link, address বা phone | Draft পড়ো; ঠিক থাকলে নিজে Approve, না হলে Reject |
| Self-test: "Update ready" | GitHub-এ নতুন main | লেখা commandগুলো চালাও (rebuild লাগলে সেটাও লেখা থাকে) |
| Self-test: Scheduled runs নেই | `register-tasks.ps1` চালানো হয়নি | নিচের Quick card-এর register-tasks command |
| Tracker run-এ "did not take updates" বা "did not answer with its tabs" | Apps Script-এ নতুন version deploy হয়নি | ৭b-র ধাপ ৫: paste > Save > Manage deployments > Edit > New version > Deploy |
| "Waiting for your one-time approval (Settings > Tracker)" | Tab এখনো approve করা হয়নি | Settings > Tracker > Approve (বা Approve all) |
| Tracker-এ ভুল update | Rule বা data ভুল | Settings > Tracker > Changes made > ওই batch-এর **Undo**; তারপর আমাকে জানাও |
| Today-তে item আবার overdue দেখায় | Item-টা source-এ done হয়নি | Plan_3_6M item-এ Done চাপো; 90D task Outcomora-তে tick করো |
| Key সমস্যা Credential Manager-এ সরানোর পর | নাম ভুল, বা `.env`-এ খালি লাইন রয়ে গেছে | Settings > Keys-এ নাম দেখো ("in Credential Manager" লেখা থাকতে হবে) |

Script হাতে চালানোর নিয়ম:

```powershell
cd D:\automation
powershell -ExecutionPolicy Bypass -File ai-team\scripts\<script>.ps1
```

Error হলে পুরো error text বা screenshot পাঠাও। Screenshot-এ `.env` বা কোনো token যেন না থাকে।

# ১৫. Safety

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

# Schedule (once, and again after an update that adds a task: Backup, website runs)
cd D:\automation
powershell -ExecutionPolicy Bypass -File ai-team\scripts\register-tasks.ps1

# Backup now / restore one day
powershell -ExecutionPolicy Bypass -File ai-team\scripts\backup.ps1
powershell -ExecutionPolicy Bypass -File ai-team\scripts\restore-backup.ps1 -Date 2026-12-21

# Self-test (read only)
powershell -ExecutionPolicy Bypass -File ai-team\scripts\self-test.ps1

# Tracker: read columns, update now, copy the sheet script
powershell -ExecutionPolicy Bypass -File ai-team\scripts\tracker-schema.ps1
powershell -ExecutionPolicy Bypass -File ai-team\scripts\push-tracker.ps1
Get-Content D:\automation\ai-team\integrations\tracker-append.gs -Raw | Set-Clipboard

# Scheduled tasks: last and next run
Get-ScheduledTask -TaskPath "\WebtrickerAI\" | Get-ScheduledTaskInfo | Select-Object TaskName, LastRunTime, LastTaskResult, NextRunTime | Format-Table -AutoSize
```

**প্রতিদিন:** সকালে Today → progress আর at a glance → plan-এর কাজ শেষ হলে Done → Drafts approve (Zoho draft, বা নিজে চাপলে Approve & send) → website draft থাকলে site-এ গিয়ে নিজে publish · সন্ধ্যায় job drafts দেখে নিজে apply · রাতে summary পড়ো · শুক্রবার off · বাইরে গেলে কিছু চাপতে হবে না; থামাতে চাইলে Pause all।
