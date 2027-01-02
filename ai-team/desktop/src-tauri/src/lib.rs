//! Webtricker AI Team desktop app (local only).
//!
//! What this app can do:
//! - run one of the existing ai-team PowerShell scripts (fixed allowlist) or one agent with a task,
//! - list agent drafts in ai-team\outbox\drafts and mark them Approved / Rejected / Pending in
//!   ai-team\outbox\approvals.csv (the same file push-drafts.ps1 and zoho-make-drafts.ps1 use),
//! - show run logs, pause or resume an agent (ai-team\config\paused.txt), Pause all (a * line there),
//! - days off, quiet hours and alert kinds (config\hours.json), the audit log (logs\audit.csv), a read-only
//!   self-test of this PC, and Start with Windows (one HKCU Run value),
//! - choose the first AI engine and the fallback (ai-team\config\engines.json: Claude or Gemini CLI),
//! - turn a voice recording into task text (scripts\transcribe.ps1 reads the keys, not this app),
//! - show each lead with its workers, runs, reports and draft counts (Team tab),
//! - save attached or pasted files into ai-team\inbox\attachments\<date>\ and name them in the task.
//!
//! What it can never do: send email, post, comment, connect, apply, pay, push or deploy. There is no
//! command for any of that, no free-form shell, and it never reads secret values from config\.env
//! (it only checks whether keys are filled in). A key you type in Settings > Keys goes straight to
//! scripts\key-store.ps1 on standard input and into Windows Credential Manager; the app keeps no copy.

use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::fs;
use std::io::{BufRead, BufReader, Read};
use std::path::{Component, Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::{Arc, Mutex};
use std::thread;
use tauri::{AppHandle, Emitter, Manager, State};

/// Scripts the app may run, with the fixed arguments each one accepts.
/// None of these send anything: zoho-make-drafts.ps1 only saves Zoho drafts (mode 'draft'), and
/// zoho-sync-outreach.ps1 only reads the Sent folder and writes the local outreach log.
const SCRIPTS: &[(&str, &str)] = &[
    ("zoho-fetch-inbox", "Fetch new Zoho mail into ai-team\\inbox"),
    ("zoho-sync-outreach", "Log mail you sent from Zoho into outreach.md (reads Sent only)"),
    ("zoho-check", "Daily mail check, read only: Inbox, Spam and Drafts of both mailboxes (mosharaf@ and hello@): bounces, replies, the follow-up list; new replies go to Telegram"),
    ("drafts-mark-sent", "Mark drafts you already sent from Zoho as Sent, reject leftover versions and drafts to suppressed addresses (this PC only)"),
    ("push-drafts", "Queue today's drafts for approval (Outcomora or approvals.csv)"),
    ("zoho-make-drafts", "Turn Approved emails into Zoho drafts (never sends)"),
    ("zoho-test", "Zoho key test: saves one test draft to yourself"),
    ("push-metrics", "Push today's KPIs to Outcomora"),
    ("push-tracker", "Update your Google Sheets tracker: AI tabs, plus the tabs you approved in Settings > Tracker (never deletes rows)"),
    ("tracker-schema", "Read your tracker's tab names and column headers for Settings > Tracker (reads only)"),
    ("sync-90d", "Refresh today's plan from Outcomora 90D and the Plan_3_6M tab (reads only)"),
    ("todo-build", "Build today's to-do: scheduled jobs, today's plan and carried P1 work, split into Morning, Midday and Evening (this PC only)"),
    ("todo-work", "Work the current session's waiting to-do items now, P1 first (the leads draft only; nothing is sent)"),
    ("register-tasks", "Save Settings > Schedule in Windows Task Scheduler (as you, no admin): times, days, and runs you switched off"),
    ("todo-eod", "Save today's end-of-day summary and carry open P1 work to tomorrow (the night run does this at 23:00)"),
    ("target-snapshot", "Read each target's post list into state\\targets (reads only)"),
    ("push-target-drafts", "Send APPROVED website drafts to their site as UNPUBLISHED drafts (dry-run targets only log)"),
    ("whatsapp-candidates", "Work out today's WhatsApp list: email 1 sent 3+ days ago, no reply, a published WhatsApp number, max 3 (reads only)"),
    ("read-dashboard", "Read the tracker's Dashboard tab (work vs target, day, week, month) into the Work tab (reads only)"),
    ("cv-sync", "Copy your base CVs from JOB_CV_DIR so the jobs lead can read them (the evening run does this first)"),
    ("gsc-pull", "Read Search Console clicks, queries and pages for your SEO projects into their folders (reads only; needs gsc-auth.ps1 once)"),
    ("affiliate-report", "Affiliate numbers per site from the Amazon Associates reports you saved in inbox\\ecommerce\\associates (reads only; the Saturday run does this)"),
    ("affiliate-rules-update", "Add the Amazon Associates rules, with each site's tracking ID, to affiliate sites approved before them (keeps a backup of rules.md; only files on this PC)"),
    ("affiliate-audit", "Full audit of each affiliate site after a hosting move: content keep or remove, Amazon links and rules, SEO (reads only; lead-seo writes the report and gaps)"),
    ("scorecard", "Count this week's results: emails, replies, calls, clients, posts, job applications against your targets"),
    ("video-pack", "Make the production folders of approved video scripts (script, shots, voiceover text, YouTube details)"),
    ("elevenlabs-tts", "Make a video's voiceover with ElevenLabs (needs ELEVENLABS_API_KEY and ELEVENLABS_VOICE_ID)"),
    ("video-upload", "Upload one finished, approved video to YouTube (and your Facebook Page when turned on)"),
    ("image-render", "Make the images approved posts and pages ask for (design card by default; Gemini or your image API when you turn them on)"),
    ("go-live", "Go-live check: one safe, read-only test of each service (Zoho, Outcomora and LinkedIn, Facebook, Google, YouTube, images, ElevenLabs, Telegram, your sites)"),
    ("pipeline", "Update the lead pipeline (emailed, replied, call, proposal, won) and add the next-step drafts to today's to-do"),
    ("go-live-daily", "Morning go-live check: alerts for a service that stopped working and for a key that runs out within 7 days"),
    ("go-live-samples", "Go-live check with samples: also one test image, one short voice sample and one Telegram message to you (nothing public)"),
    ("social-images", "Make the images of today's waiting LinkedIn and Facebook posts, so you see them while you review"),
    ("fb-publish", "Publish approved Facebook Page posts (needs FB_PUBLISH_ENABLED, FB_PAGE_ID and FB_PAGE_TOKEN)"),
    ("citations-check", "Check your directory listings against your business name, city, postcode and phone (reads only)"),
    ("seo-daily", "Daily SEO check of every site project: Search Console this week against last week, index status, live pages (reads only)"),
    ("backup", "Back up the team's files now (state, config without keys, approvals, recent drafts and reports)"),
    ("backlog-digest", "Review backlog digest: drafts waiting for you (over 24 hours, over 7 days) and approved ones not out yet (reads only; the night run sends it to Telegram)"),
    ("claude-team-setup", "Share your Claude Code skills, plugins, MCP servers and CLAUDE.md with AI team Claude runs (read-only tools only)"),
];
const PLANS: &[&str] = &[
    "morning", "midday", "evening", "night", "weekly_sunday", "weekly_saturday", "website_new_post", "website_refresh",
    "affiliate_daily",
];
const STATUSES: &[&str] = &["Pending", "Approved", "Rejected"];
const CSV_HEADERS: &[&str] = &[
    "Id", "Date", "Agent", "Kind", "Channel", "To", "Subject", "Body", "Why", "Flags", "Status", "File",
];
const MAX_TASK_CHARS: usize = 2000;
const SELF_TEST_SECS: u64 = 120;

#[derive(Default)]
struct AppState {
    root: Mutex<Option<PathBuf>>,
    running: Arc<Mutex<Option<RunningJob>>>,
}

struct RunningJob {
    id: u64,
    child: Child,
    /// state\\jobs\\<job_id>.json for run-agent runs (WT_JOB_ID), so Stop can mark it stopped.
    job_id: Option<String>,
}

#[derive(Serialize, Deserialize, Default)]
struct Settings {
    root: Option<String>,
}

#[derive(Serialize)]
struct Info {
    root: String,
    root_ok: bool,
    today: String,
    outcomora_mode: bool,
    /// OUTCOMORA_URL and AGENT_TOKEN are both set: the phone sync runs (LinkedIn posts are posted from Outcomora).
    remote_ready: bool,
    env_found: bool,
    agents: Vec<String>,
    paused: Vec<String>,
    plans: Vec<String>,
    scripts: Vec<ScriptInfo>,
    running: Option<u64>,
    engines: Engines,
    gemini_key: bool,
    /// The mic button works: FreeLLMAPI (OMNIROUTE_BASE_URL) or GROQ_API_KEY is filled in.
    voice_ready: bool,
    /// JOB_CV_FILE is filled in (the CV that goes with job applications by email).
    cv_set: bool,
    /// Facebook Page publishing after Approve is on (FB_PUBLISH_ENABLED=true, FB_PAGE_ID and FB_PAGE_TOKEN set).
    fb_ready: bool,
    /// An image engine is set (GEMINI_IMAGE_KEY or GEMINI_API_KEY, or IMAGE_API_BASE and IMAGE_API_KEY), and IMAGE_ENGINE is not none.
    image_ready: bool,
}

/// ai-team\config\engines.json, read by run-agent.ps1 (Get-EngineConfig in lib.ps1).
#[derive(Serialize, Deserialize, Clone)]
struct Engines {
    primary: String,
    fallback: bool,
    /// A run that prints nothing this long counts as stuck; auto mode then tries the other engine.
    #[serde(default = "default_idle")]
    idle_seconds: u32,
    /// A run longer than this is stopped.
    #[serde(default = "default_max")]
    max_minutes: u32,
    /// "app" = approve in this app (outbox\\approvals.csv); "outcomora" = on Outcomora's Automation 90D tab.
    #[serde(default = "default_approvals")]
    approvals: String,
    /// "api_key" = Gemini CLI with GEMINI_API_KEY; "google_login" = Antigravity CLI (agy) with the Google AI Pro login.
    #[serde(default = "default_gemini_auth")]
    gemini_auth: String,
}

fn default_gemini_auth() -> String {
    "api_key".into()
}

fn default_approvals() -> String {
    "app".into()
}

fn default_idle() -> u32 {
    120
}
fn default_max() -> u32 {
    20
}

impl Default for Engines {
    fn default() -> Self {
        Engines {
            primary: "claude".into(),
            fallback: true,
            idle_seconds: default_idle(),
            max_minutes: default_max(),
            approvals: default_approvals(),
            gemini_auth: default_gemini_auth(),
        }
    }
}

fn read_engines(team: &Path) -> Engines {
    fs::read_to_string(team.join("config").join("engines.json"))
        .ok()
        .and_then(|s| serde_json::from_str::<Engines>(s.trim_start_matches('\u{feff}')).ok())
        .filter(|e| e.primary == "claude" || e.primary == "gemini")
        .unwrap_or_default()
}

#[derive(Serialize)]
struct ScriptInfo {
    name: String,
    label: String,
}

#[derive(Serialize, Clone)]
struct RunLine {
    id: u64,
    stream: String,
    line: String,
}

#[derive(Serialize, Clone)]
struct RunDone {
    id: u64,
    code: Option<i32>,
    label: String,
    agent_log: Option<String>,
}

#[derive(Serialize)]
struct Draft {
    date: String,
    file: String,
    agent: String,
    kind: String,
    channel: String,
    to: String,
    to_name: String,
    subject: String,
    body: String,
    why: String,
    risk_flags: Vec<String>,
    send_after: String,
    status: String,
    queued: bool,
    error: Option<String>,
    target: String,
    slug: String,
    seo_title: String,
    seo_description: String,
    /// What the runner noticed (duplicate_note, whatsapp_note, risk_notes), shown under the draft.
    note: String,
    target_url: String,
    /// Why you rejected it (Reject > reason), if you gave one.
    reject_reason: String,
    /// pull_request drafts: the branch, the repo paths it changes or deletes, and the checks to run.
    branch: String,
    files: Vec<String>,
    checks: Vec<String>,
    /// job_application: the CV tailored to this job (Markdown) and its PDF in JOB_CV_DIR\\generated.
    cv_markdown: String,
    cv_pdf: String,
    /// The library problem this post, page or email is about (state\\memory\\problems.md).
    problem_id: String,
    /// job_application on a site or form: likely screening questions with answers ([{ "q", "a" }]).
    answers: Vec<serde_json::Value>,
    /// Images the post or page asks for: prompt, file_name, alt, title, placement, aspect and, once made, file.
    images: Vec<serde_json::Value>,
    /// Your own instruction for this draft's images (added to every prompt).
    image_note: String,
    /// video_script: series, episode, scenes, length, format, folder and links once uploaded.
    video: serde_json::Value,
    /// Affiliate and ecommerce drafts (J8): the category, niche and content type (money or informational).
    category: String,
    niche: String,
    content_type: String,
    /// The recipient address check (J10): Valid, Risky or Bad, and why.
    email_check: String,
    email_check_note: String,
    /// Backlink pitches (J12): free, paid or unknown placement.
    placement: String,
    /// Why Approve is off for this draft (J7, J8, J10, J12); empty when it can be approved.
    blockers: Vec<String>,
    /// A rejected draft: days left to press Undo before it is cleared from Review (J9).
    restore_days_left: Option<i64>,
    /// Approve & draft or Approve & publish (J16): "draft", "publish" or empty (a plain Approve, as before).
    publish_mode: String,
    /// A reply in a comment thread (1 Jan): the thread record's id, the LinkedIn account it speaks for
    /// ("personal" = Mosharaf, "company" = the Webtricker page) and the earlier messages, oldest first.
    thread_id: String,
    li_account: String,
    thread: Vec<serde_json::Value>,
    /// Placeholders the app filled from your sources (J29): {placeholder, value, source}, for you to check.
    auto_filled: Vec<serde_json::Value>,
}

#[derive(Serialize)]
struct LogFile {
    name: String,
    size: u64,
}

// ---------- paths and settings ----------

fn settings_path(app: &AppHandle) -> Option<PathBuf> {
    app.path().app_config_dir().ok().map(|d| d.join("settings.json"))
}

fn looks_like_repo(p: &Path) -> bool {
    p.join("ai-team").join("RULES.md").is_file()
}

fn default_root() -> PathBuf {
    if let Ok(v) = std::env::var("WEBTRICKER_AUTOMATION_ROOT") {
        let p = PathBuf::from(v);
        if looks_like_repo(&p) {
            return p;
        }
    }
    // Dev builds: src-tauri sits at <repo>\ai-team\desktop\src-tauri.
    let dev = Path::new(env!("CARGO_MANIFEST_DIR")).join("..").join("..").join("..");
    if looks_like_repo(&dev) {
        if let Ok(c) = dev.canonicalize() {
            return strip_verbatim(c);
        }
    }
    PathBuf::from(r"D:\automation")
}

/// Windows canonicalize() returns \\?\D:\...; PowerShell -File does not like that prefix.
fn strip_verbatim(p: PathBuf) -> PathBuf {
    let s = p.to_string_lossy().to_string();
    match s.strip_prefix(r"\\?\") {
        Some(rest) => PathBuf::from(rest),
        None => p,
    }
}

fn root(app: &AppHandle, state: &State<AppState>) -> PathBuf {
    let mut guard = state.root.lock().unwrap();
    if let Some(r) = guard.as_ref() {
        return r.clone();
    }
    let saved = settings_path(app)
        .and_then(|p| fs::read_to_string(p).ok())
        .and_then(|s| serde_json::from_str::<Settings>(&s).ok())
        .and_then(|s| s.root)
        .map(PathBuf::from)
        .filter(|p| looks_like_repo(p));
    let r = saved.unwrap_or_else(default_root);
    *guard = Some(r.clone());
    r
}

fn team(app: &AppHandle, state: &State<AppState>) -> PathBuf {
    root(app, state).join("ai-team")
}

fn today() -> String {
    chrono::Local::now().format("%Y-%m-%d").to_string()
}

fn valid_date(s: &str) -> bool {
    chrono::NaiveDate::parse_from_str(s, "%Y-%m-%d").is_ok() && s.len() == 10
}

/// A single file name with no folders, no "..", nothing absolute.
fn safe_name(s: &str) -> bool {
    let p = Path::new(s);
    !s.is_empty()
        && p.components().count() == 1
        && matches!(p.components().next(), Some(Component::Normal(_)))
        && !s.contains('/')
        && !s.contains('\\')
}

fn list_agents(root: &Path) -> Vec<String> {
    let mut v: Vec<String> = fs::read_dir(root.join(".claude").join("agents"))
        .map(|rd| {
            rd.filter_map(|e| e.ok())
                .filter_map(|e| {
                    let n = e.file_name().to_string_lossy().to_string();
                    n.strip_suffix(".md").map(|s| s.to_string())
                })
                .collect()
        })
        .unwrap_or_default();
    v.sort();
    v
}

fn read_paused(team: &Path) -> Vec<String> {
    fs::read_to_string(team.join("config").join("paused.txt"))
        .unwrap_or_default()
        .lines()
        .map(|l| l.trim().to_string())
        .filter(|l| !l.is_empty() && !l.starts_with('#'))
        .collect()
}

/// Names (never values) of keys saved in Windows Credential Manager with Settings > Keys (config\keys-stored.txt).
fn stored_key_names(team: &Path) -> Vec<String> {
    fs::read_to_string(team.join("config").join("keys-stored.txt"))
        .unwrap_or_default()
        .lines()
        .map(|l| l.trim().to_string())
        .filter(|l| env_name_ok(l))
        .collect()
}

fn env_name_ok(n: &str) -> bool {
    (2..=61).contains(&n.len()) && n.starts_with(|c: char| c.is_ascii_uppercase()) && n.chars().all(|c| c.is_ascii_uppercase() || c.is_ascii_digit() || c == '_')
}

/// Only checks whether a key has a value (in config\.env, or saved in Credential Manager). Never returns or logs the value.
fn env_has_value(team: &Path, key: &str) -> (bool, bool) {
    let stored = stored_key_names(team).iter().any(|k| k == key);
    let Ok(text) = fs::read_to_string(team.join("config").join(".env")) else {
        return (false, stored);
    };
    let has = text.lines().any(|line| {
        let line = line.trim();
        if line.starts_with('#') {
            return false;
        }
        match line.split_once('=') {
            Some((k, v)) => k.trim() == key && !v.trim().is_empty(),
            None => false,
        }
    });
    (true, has || stored)
}

// ---------- info and settings commands ----------

#[tauri::command]
fn get_info(app: AppHandle, state: State<AppState>) -> Info {
    let r = root(&app, &state);
    let t = r.join("ai-team");
    // Same test as Use-Outcomora in lib.ps1: both values must be filled.
    let (env_found, url) = env_has_value(&t, "OUTCOMORA_URL");
    let remote_ready = url && env_has_value(&t, "AGENT_TOKEN").1;
    let outcomora = remote_ready && read_engines(&t).approvals == "outcomora";
    let gemini_key = env_has_value(&t, "GEMINI_API_KEY").1;
    let running = state.running.lock().unwrap().as_ref().map(|j| j.id);
    Info {
        root: r.to_string_lossy().to_string(),
        root_ok: looks_like_repo(&r),
        today: today(),
        outcomora_mode: outcomora,
        remote_ready,
        env_found,
        agents: list_agents(&r),
        paused: read_paused(&t),
        plans: PLANS.iter().map(|s| s.to_string()).collect(),
        scripts: SCRIPTS
            .iter()
            .map(|(n, l)| ScriptInfo { name: n.to_string(), label: l.to_string() })
            .collect(),
        running,
        engines: read_engines(&t),
        gemini_key,
        voice_ready: voice_ready(&t),
        cv_set: env_has_value(&t, "JOB_CV_FILE").1,
        // The design card (Claude, then Gemini text, then FreeLLMAPI write it; Edge draws it) needs no key, so images
        // are ready unless they are turned off.
        image_ready: env_value(&t, "IMAGE_ENGINE").as_deref() != Some("none"),
        fb_ready: env_value(&t, "FB_PUBLISH_ENABLED").as_deref() == Some("true") && env_has_value(&t, "FB_PAGE_ID").1 && env_has_value(&t, "FB_PAGE_TOKEN").1,
    }
}

#[tauri::command]
#[allow(clippy::too_many_arguments)] // Tauri passes each setting as its own argument.
fn set_engines(
    app: AppHandle,
    state: State<AppState>,
    primary: String,
    fallback: bool,
    idle_seconds: Option<u32>,
    max_minutes: Option<u32>,
    approvals: Option<String>,
    gemini_auth: Option<String>,
) -> Result<Engines, String> {
    if primary != "claude" && primary != "gemini" {
        return Err(format!("Unknown engine: {primary}"));
    }
    let t = team(&app, &state);
    let old = read_engines(&t);
    let e = Engines {
        primary,
        fallback,
        idle_seconds: idle_seconds.unwrap_or(old.idle_seconds).clamp(30, 1800),
        max_minutes: max_minutes.unwrap_or(old.max_minutes).clamp(2, 120),
        approvals: match approvals.as_deref() {
            Some("outcomora") => "outcomora".into(),
            Some("app") => "app".into(),
            _ => old.approvals,
        },
        gemini_auth: match gemini_auth.as_deref() {
            Some("google_login") => "google_login".into(),
            Some("api_key") => "api_key".into(),
            _ => old.gemini_auth,
        },
    };
    fs::write(t.join("config").join("engines.json"), serde_json::to_string_pretty(&e).unwrap()).map_err(|e| e.to_string())?;
    Ok(read_engines(&t))
}

#[tauri::command]
fn set_root(app: AppHandle, state: State<AppState>, path: String) -> Result<String, String> {
    let p = PathBuf::from(path.trim());
    if !looks_like_repo(&p) {
        return Err(format!("{} has no ai-team\\RULES.md. Pick the folder you cloned the automation repo into.", p.display()));
    }
    if let Some(sp) = settings_path(&app) {
        if let Some(dir) = sp.parent() {
            fs::create_dir_all(dir).map_err(|e| e.to_string())?;
        }
        let s = Settings { root: Some(p.to_string_lossy().to_string()) };
        fs::write(&sp, serde_json::to_string_pretty(&s).unwrap()).map_err(|e| e.to_string())?;
    }
    *state.root.lock().unwrap() = Some(p.clone());
    Ok(p.to_string_lossy().to_string())
}

#[tauri::command]
fn set_paused(app: AppHandle, state: State<AppState>, agent: String, paused: bool) -> Result<Vec<String>, String> {
    let r = root(&app, &state);
    if !list_agents(&r).contains(&agent) {
        return Err(format!("Unknown agent: {agent}"));
    }
    let t = r.join("ai-team");
    let file = t.join("config").join("paused.txt");
    let mut list = read_paused(&t);
    list.retain(|a| a != &agent);
    if paused {
        list.push(agent);
    }
    let mut text = list.join("\r\n");
    if !text.is_empty() {
        text.push_str("\r\n");
    }
    fs::write(&file, text).map_err(|e| e.to_string())?;
    Ok(read_paused(&t))
}

// ---------- running scripts and agents ----------

fn next_id() -> u64 {
    use std::sync::atomic::{AtomicU64, Ordering};
    static N: AtomicU64 = AtomicU64::new(1);
    N.fetch_add(1, Ordering::SeqCst)
}

/// Builds: powershell -NoProfile -ExecutionPolicy Bypass -File <script> <args...>
/// Arguments are passed as separate argv entries, never through a shell string.
fn powershell(root: &Path, script: &str, args: &[String]) -> Command {
    let exe = if cfg!(windows) { "powershell.exe" } else { "pwsh" };
    let mut c = Command::new(exe);
    c.arg("-NoProfile")
        .arg("-NonInteractive")
        .arg("-ExecutionPolicy")
        .arg("Bypass")
        .arg("-File")
        .arg(root.join("ai-team").join("scripts").join(format!("{script}.ps1")))
        .args(args)
        .current_dir(root)
        // git never waits on a sign-in prompt nobody can see (night test K9, 2 Jan 2027), and the scripts know the
        // run came from this window (a run here waits 5 minutes at most for a busy site).
        .env("GIT_TERMINAL_PROMPT", "0")
        .env("GCM_INTERACTIVE", "never")
        .env("WT_FROM_APP", "1")
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NO_WINDOW: u32 = 0x0800_0000;
        c.creation_flags(CREATE_NO_WINDOW);
    }
    c
}

fn pump<R: Read + Send + 'static>(app: AppHandle, id: u64, stream: &'static str, r: R, lines: Arc<std::sync::atomic::AtomicU64>) -> thread::JoinHandle<()> {
    thread::spawn(move || {
        let mut reader = BufReader::new(r);
        let mut buf = Vec::new();
        loop {
            buf.clear();
            match reader.read_until(b'\n', &mut buf) {
                Ok(0) | Err(_) => break,
                Ok(_) => {
                    let line = String::from_utf8_lossy(&buf).trim_end().to_string();
                    lines.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
                    let _ = app.emit("run-line", RunLine { id, stream: stream.to_string(), line });
                }
            }
        }
    })
}

/// Newest log file run-agent.ps1 wrote for this agent today: logs\<today>\<agent>-HHmm.json
fn newest_agent_log(team: &Path, agent: &str) -> Option<String> {
    let dir = team.join("logs").join(today());
    let mut best: Option<(std::time::SystemTime, PathBuf)> = None;
    for e in fs::read_dir(&dir).ok()?.filter_map(|e| e.ok()) {
        let name = e.file_name().to_string_lossy().to_string();
        if name.starts_with(&format!("{agent}-")) && name.ends_with(".json") {
            let m = e.metadata().ok()?.modified().ok()?;
            if best.as_ref().map(|(t, _)| m > *t).unwrap_or(true) {
                best = Some((m, e.path()));
            }
        }
    }
    best.map(|(_, p)| p.file_name().unwrap().to_string_lossy().to_string())
}

fn start(app: AppHandle, state: &State<AppState>, script: &str, args: Vec<String>, label: String, agent: Option<String>) -> Result<u64, String> {
    let r = root(&app, state);
    if !looks_like_repo(&r) {
        return Err("The automation folder is not set. Open Settings and pick it.".into());
    }
    if paused_all(&r.join("ai-team")) && !["backup", "restore-backup"].contains(&script) {
        return Err("Pause all is on, so nothing runs. Press Resume all (top right) first.".into());
    }
    let mut slot = state.running.lock().unwrap();
    if slot.is_some() {
        return Err("Another run is still going. Wait for it or press Stop.".into());
    }
    let id = next_id();
    let mut cmd = powershell(&r, script, &args);
    // run-agent writes state\jobs\<WT_JOB_ID>.json; the app keeps the id so Stop and Pause all can mark it.
    let job_id = if script == "run-agent" { Some(new_job_id()) } else { None };
    cmd.env("WT_JOB_ID", job_id.clone().unwrap_or_default()).env("WT_JOB_ATTEMPT", "1");
    let mut child = cmd.spawn().map_err(|e| format!("Could not start PowerShell: {e}"))?;
    let out = child.stdout.take().unwrap();
    let err = child.stderr.take().unwrap();
    let lines = Arc::new(std::sync::atomic::AtomicU64::new(0));
    let h1 = pump(app.clone(), id, "out", out, lines.clone());
    let h2 = pump(app.clone(), id, "err", err, lines.clone());
    *slot = Some(RunningJob { id, child, job_id });
    drop(slot);

    let running = state.running.clone();
    let team_dir = r.join("ai-team");
    // Start watchdog (night test, 2 Jan 2027): a run that prints nothing at all in its first 3 minutes is stuck
    // before it began (PowerShell, a lock, a prompt), so it is stopped and the queue moves on.
    {
        let (running, app, team_dir, lines) = (running.clone(), app.clone(), team_dir.clone(), lines.clone());
        thread::spawn(move || {
            for _ in 0..START_TIMEOUT_SECS {
                thread::sleep(std::time::Duration::from_secs(1));
                if lines.load(std::sync::atomic::Ordering::Relaxed) > 0 { return; }
                if running.lock().unwrap().as_ref().map(|j| j.id != id).unwrap_or(true) { return; }
            }
            if running.lock().unwrap().as_ref().map(|j| j.id == id).unwrap_or(false) {
                let _ = app.emit("run-line", RunLine { id, stream: "err".into(), line: format!("STOPPED: this run printed nothing in {} minutes, so it was stuck before it started. Nothing was changed. Press Run again, or check Logs.", START_TIMEOUT_SECS / 60) });
                kill_job(&running, &team_dir, "failed", "did not start in 3 minutes");
            }
        });
    }
    thread::spawn(move || {
        let _ = h1.join();
        let _ = h2.join();
        // Output pipes are closed; wait for the process itself.
        let code = loop {
            let mut g = running.lock().unwrap();
            match g.as_mut() {
                Some(job) if job.id == id => match job.child.try_wait() {
                    Ok(Some(status)) => {
                        *g = None;
                        break status.code();
                    }
                    Ok(None) => {}
                    Err(_) => {
                        *g = None;
                        break None;
                    }
                },
                _ => break None, // stopped by the user
            }
            drop(g);
            thread::sleep(std::time::Duration::from_millis(200));
        };
        let agent_log = agent.and_then(|a| newest_agent_log(&team_dir, &a));
        let _ = app.emit("run-done", RunDone { id, code, label, agent_log });
    });
    Ok(id)
}

/// Runs one agent with a task through run-agent.ps1: Claude Code (claude -p --agent, agent-settings.json),
/// with Gemini CLI as fallback per engines.json. engine = auto | claude | gemini.
#[tauri::command]
fn run_agent(
    app: AppHandle,
    state: State<AppState>,
    agent: String,
    task: String,
    engine: Option<String>,
    attachments: Option<Vec<String>>,
    links: Option<Vec<String>>,
    target: Option<String>,
    todo: Option<String>,
) -> Result<u64, String> {
    let mut engine = engine.unwrap_or_else(|| "auto".into());
    if !["auto", "claude", "gemini", "omniroute"].contains(&engine.as_str()) {
        return Err(format!("Unknown engine: {engine}"));
    }
    let r = root(&app, &state);
    if !list_agents(&r).contains(&agent) {
        return Err(format!("Unknown agent: {agent}"));
    }
    // One line, no double quotes: PowerShell -File argument parsing breaks on embedded quotes.
    let task: String = task
        .chars()
        .map(|c| match c {
            '"' => '\'',
            '\r' | '\n' | '\t' => ' ',
            c if c.is_control() => ' ',
            c => c,
        })
        .collect::<String>()
        .trim()
        .to_string();
    if task.is_empty() {
        return Err("Type a task first.".into());
    }
    if task.chars().count() > MAX_TASK_CHARS {
        return Err(format!("Task is too long (max {MAX_TASK_CHARS} characters)."));
    }
    let files = attachments.unwrap_or_default();
    let links = links.unwrap_or_default();
    if files.len() > 20 || links.len() > MAX_LINKS {
        return Err(format!("Too many attachments (20 files and {MAX_LINKS} links at most)."));
    }
    if let Some(f) = files.iter().find(|f| !attachment_ok(&r, f)) {
        return Err(format!("This attached file is missing: {f}. Attach it again."));
    }
    if let Some(l) = links.iter().find(|l| !link_ok(l)) {
        return Err(format!("This link can't be used: {l}"));
    }
    // Only Claude Code can open files. Gemini and FreeLLMAPI get the prompt text alone.
    if !files.is_empty() {
        match engine.as_str() {
            "auto" => engine = "claude".into(),
            "claude" => {}
            _ => return Err("Gemini and FreeLLMAPI can't open attached files. Pick Auto or Claude only.".into()),
        }
    }
    let label = format!("{agent}: {task}");
    let task = format!("{task}{}", attachment_text(&files, &links));
    let mut args = vec!["-Agent".into(), agent.clone(), "-Task".into(), task, "-Engine".into(), engine];
    let target = target.unwrap_or_default();
    if !target.is_empty() {
        if !target_id_ok(&target) || !list_targets_in(&team(&app, &state)).iter().any(|t| t.id == target) {
            return Err(format!("Unknown target: {target}. Add it to ai-team\\config\\targets.json."));
        }
        args.push("-Target".into());
        args.push(target);
    }
    let todo = todo.unwrap_or_default();
    if !todo.is_empty() {
        if !todo_id_ok(&todo) {
            return Err("Bad to-do item.".into());
        }
        args.push("-Todo".into());
        args.push(todo);
    }
    start(app, &state, "run-agent", args, label, Some(agent))
}

#[tauri::command]
fn run_plan(app: AppHandle, state: State<AppState>, plan: String, force: Option<bool>) -> Result<u64, String> {
    if !PLANS.contains(&plan.as_str()) {
        return Err(format!("Unknown plan: {plan}"));
    }
    // -Manual: you pressed Run now, so a run you switched off in Settings > Schedule still runs.
    let mut args = vec!["-Plan".to_string(), plan.clone(), "-Manual".to_string()];
    if force.unwrap_or(false) {
        args.push("-Force".into());
    }
    start(app, &state, "run-plan", args, format!("Plan: {plan}"), None)
}

/// Plans that already ran today (state\plan-runs.json, written by run-plan.ps1): plan -> status, started, ended.
#[tauri::command]
fn plan_runs_today(app: AppHandle, state: State<AppState>) -> serde_json::Value {
    let v = read_json_bom(&team(&app, &state).join("state").join("plan-runs.json"));
    v.get(today()).cloned().filter(|x| x.is_object()).unwrap_or_else(|| serde_json::json!({}))
}

#[tauri::command]
fn run_script(app: AppHandle, state: State<AppState>, name: String) -> Result<u64, String> {
    if !SCRIPTS.iter().any(|(n, _)| *n == name) {
        return Err(format!("Not an allowed script: {name}"));
    }
    start(app, &state, &name, vec![], format!("Script: {name}"), None)
}

#[tauri::command]
fn stop_run(app: AppHandle, state: State<AppState>) -> Result<(), String> {
    let t = team(&app, &state);
    stop_current(&state, &t, "stopped");
    Ok(())
}

/// Stops the app's own run (if any) and marks its job file, so a restart check never runs it again.
fn stop_current(state: &State<AppState>, t: &Path, status: &str) {
    kill_job(&state.running, t, status, "by you in the app");
}

/// Stops the app's run: marks its job, then kills the whole tree (PowerShell and the claude / gemini / node
/// processes it started).
fn kill_job(running: &Arc<Mutex<Option<RunningJob>>>, t: &Path, status: &str, note: &str) {
    let mut g = running.lock().unwrap();
    if let Some(mut job) = g.take() {
        if let Some(jid) = &job.job_id {
            mark_job(t, jid, status);
            write_audit(t, &[("Job", jid.as_str()), ("Action", &format!("run_{status}")), ("Note", note)]);
        }
        #[cfg(windows)]
        {
            use std::os::windows::process::CommandExt;
            let _ = Command::new("taskkill")
                .args(["/T", "/F", "/PID", &job.child.id().to_string()])
                .creation_flags(0x0800_0000)
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .status();
        }
        let _ = job.child.kill();
        let _ = job.child.wait();
    }
}

/// Seconds a run may print nothing at all after it starts before the app stops it.
const START_TIMEOUT_SECS: u64 = 180;

// ---------- drafts and approvals.csv ----------

fn approvals_path(team: &Path) -> PathBuf {
    team.join("outbox").join("approvals.csv")
}

/// Reads approvals.csv (Export-Csv writes UTF-8 with a BOM). Returns header and rows as maps.
fn read_approvals(path: &Path) -> Result<Vec<BTreeMap<String, String>>, String> {
    let Ok(bytes) = fs::read(path) else { return Ok(vec![]) };
    let text = String::from_utf8_lossy(&bytes);
    let text = text.trim_start_matches('\u{feff}');
    let mut rdr = csv::ReaderBuilder::new().flexible(true).from_reader(text.as_bytes());
    let headers = rdr.headers().map_err(|e| e.to_string())?.clone();
    let mut rows = vec![];
    for rec in rdr.records() {
        let rec = rec.map_err(|e| format!("approvals.csv: {e}"))?;
        let mut m = BTreeMap::new();
        for (i, h) in headers.iter().enumerate() {
            m.insert(h.to_string(), rec.get(i).unwrap_or("").to_string());
        }
        rows.push(m);
    }
    Ok(rows)
}

/// Writes approvals.csv the way Windows PowerShell's Export-Csv -Encoding UTF8 does: BOM, all fields quoted.
fn write_approvals(path: &Path, rows: &[BTreeMap<String, String>]) -> Result<(), String> {
    if let Some(dir) = path.parent() {
        fs::create_dir_all(dir).map_err(|e| e.to_string())?;
    }
    let mut w = csv::WriterBuilder::new().quote_style(csv::QuoteStyle::Always).from_writer(vec![]);
    w.write_record(CSV_HEADERS).map_err(|e| e.to_string())?;
    for r in rows {
        let rec: Vec<&str> = CSV_HEADERS.iter().map(|h| r.get(*h).map(|s| s.as_str()).unwrap_or("")).collect();
        w.write_record(&rec).map_err(|e| e.to_string())?;
    }
    let mut out = vec![0xEF, 0xBB, 0xBF];
    out.extend(w.into_inner().map_err(|e| e.to_string())?);
    // Write to a temp file first so a crash never leaves a half-written approvals.csv.
    let tmp = path.with_extension("csv.tmp");
    fs::write(&tmp, out).map_err(|e| format!("Could not write approvals.csv (is it open in Excel?): {e}"))?;
    fs::rename(&tmp, path).map_err(|e| format!("Could not replace approvals.csv (is it open in Excel?): {e}"))
}

/// Drafts belong in outbox\\drafts\\<date>\\. An agent that wrote a .json straight into outbox\\drafts\\ gets it
/// moved into the folder of the day the file was written (new name if taken). Nothing is deleted.
fn move_stray_drafts(base: &Path) {
    let Ok(rd) = fs::read_dir(base) else { return };
    for e in rd.filter_map(|e| e.ok()) {
        let path = e.path();
        if !path.is_file() || path.extension().and_then(|x| x.to_str()) != Some("json") {
            continue;
        }
        let date = e
            .metadata()
            .and_then(|m| m.modified())
            .map(|t| chrono::DateTime::<chrono::Local>::from(t).format("%Y-%m-%d").to_string())
            .unwrap_or_else(|_| today());
        let dir = base.join(&date);
        if fs::create_dir_all(&dir).is_err() {
            continue;
        }
        let stem = path.file_stem().unwrap_or_default().to_string_lossy().to_string();
        let mut target = dir.join(format!("{stem}.json"));
        let mut i = 2;
        while target.exists() {
            target = dir.join(format!("{stem}-{i}.json"));
            i += 1;
        }
        let _ = fs::rename(&path, &target);
    }
}

fn jstr(v: &serde_json::Value, k: &str) -> String {
    match v.get(k) {
        Some(serde_json::Value::String(s)) => s.clone(),
        Some(serde_json::Value::Null) | None => String::new(),
        Some(other) => other.to_string(),
    }
}

/// "stale" for a draft waiting 7 days or more; "send date passed" when its send_after day is over 3 days ago
/// (a follow-up or a job post that late usually needs a new draft).
fn stale_flags(date: &str, send_after: &str, today: chrono::NaiveDate) -> Vec<String> {
    let mut f = vec![];
    if let Ok(d) = chrono::NaiveDate::parse_from_str(date, "%Y-%m-%d") {
        if (today - d).num_days() >= 7 {
            f.push("stale".to_string());
        }
    }
    let day = send_after.get(..10).unwrap_or("");
    if let Ok(d) = chrono::NaiveDate::parse_from_str(day, "%Y-%m-%d") {
        if (today - d).num_days() > 3 {
            f.push("send date passed".to_string());
        }
    }
    f
}

#[tauri::command]
fn list_drafts(app: AppHandle, state: State<AppState>, days: Option<u32>) -> Result<Vec<Draft>, String> {
    let t = team(&app, &state);
    let days = days.unwrap_or(7).clamp(1, 60) as i64;
    let rows = read_approvals(&approvals_path(&t))?;
    let status_of = |date: &str, file: &str| -> Option<String> {
        rows.iter()
            .rev()
            .find(|r| r.get("File").map(|f| f == file).unwrap_or(false) && r.get("Date").map(|d| d == date).unwrap_or(true))
            .and_then(|r| r.get("Status").cloned())
    };
    let base = t.join("outbox").join("drafts");
    move_stray_drafts(&base);
    clear_old_rejected(&t, &rows, chrono::Local::now());
    let mut out = vec![];
    let now = chrono::Local::now().date_naive();
    for i in 0..days {
        let date = (now - chrono::Duration::days(i)).format("%Y-%m-%d").to_string();
        let dir = base.join(&date);
        let Ok(rd) = fs::read_dir(&dir) else { continue };
        let mut files: Vec<_> = rd
            .filter_map(|e| e.ok())
            .map(|e| e.file_name().to_string_lossy().to_string())
            .filter(|n| n.ends_with(".json"))
            .collect();
        files.sort();
        for file in files {
            let path = dir.join(&file);
            let queued = dir.join(format!("{file}.pushed")).exists();
            let status = status_of(&date, &file).unwrap_or_else(|| "Pending".into());
            let text = fs::read_to_string(&path).unwrap_or_default();
            let text = text.trim_start_matches('\u{feff}');
            match serde_json::from_str::<serde_json::Value>(text) {
                Ok(v) => { let gate = draft_blockers(&t, &v); let (ec, ec_note) = email_check_of(&v); out.push(Draft {
                    // Old drafts are flagged (not saved in the file), so "Approve all without risk flags" skips them.
                    // A draft that can't be approved yet (J7, J8, J10, J12) carries that check's flag too.
                    risk_flags: {
                        let mut f: Vec<String> = v
                            .get("risk_flags")
                            .and_then(|f| f.as_array())
                            .map(|a| a.iter().filter_map(|x| x.as_str().map(|s| s.to_string())).collect())
                            .unwrap_or_default();
                        if status == "Pending" {
                            f.extend(stale_flags(&date, &jstr(&v, "send_after"), now));
                        }
                        for (flag, _) in &gate { if !f.contains(flag) { f.push(flag.clone()); } }
                        if ec == "Risky" && !f.iter().any(|x| x == "email_risky") { f.push("email_risky".into()); }
                        f
                    },
                    category: jstr(&v, "category").chars().take(80).collect(),
                    niche: jstr(&v, "niche").chars().take(80).collect(),
                    content_type: content_type_norm(&jstr(&v, "content_type")).unwrap_or("").to_string(),
                    email_check: ec,
                    email_check_note: ec_note,
                    placement: jstr(&v, "placement").to_lowercase(),
                    blockers: gate.iter().map(|(_, n)| n.clone()).collect(),
                    restore_days_left: if status == "Rejected" { Some(restore_days_left(&v, &path, chrono::Local::now())) } else { None },
                    publish_mode: { let m = jstr(&v, "publish_mode"); if m == "draft" || m == "publish" { m } else { String::new() } },
                    thread_id: { let x = jstr(&v, "thread_id"); if thread_id_ok(&x) { x } else { String::new() } },
                    li_account: li_account_norm(&jstr(&v, "li_account")).to_string(),
                    thread: comment_thread(&t, &v, 0),
                    auto_filled: v.get("auto_filled").and_then(|a| a.as_array()).map(|a| a.iter().take(12).map(|x| serde_json::json!({
                        "placeholder": clip(&jstr(x, "placeholder"), 60), "value": clip(&jstr(x, "value"), 300), "source": clip(&jstr(x, "source"), 300) })).collect()).unwrap_or_default(),
                    date: date.clone(),
                    file,
                    agent: jstr(&v, "agent"),
                    kind: jstr(&v, "kind"),
                    channel: jstr(&v, "channel"),
                    to: jstr(&v, "to"),
                    to_name: jstr(&v, "to_name"),
                    subject: jstr(&v, "subject"),
                    body: jstr(&v, "body"),
                    why: jstr(&v, "why"),
                    send_after: jstr(&v, "send_after"),
                    status,
                    queued,
                    error: None,
                    target: jstr(&v, "target"),
                    slug: jstr(&v, "slug"),
                    seo_title: jstr(&v, "seo_title"),
                    seo_description: jstr(&v, "seo_description"),
                    note: ["duplicate_note", "whatsapp_note", "check_note", "risk_notes", "cv_note", "problem_note", "amazon_note", "filled_note"].iter().map(|k| jstr(&v, k)).filter(|x| !x.is_empty()).collect::<Vec<_>>().join("; "),
                    target_url: jstr(&v, "target_url"),
                    reject_reason: jstr(&v, "reject_reason"),
                    branch: jstr(&v, "branch"),
                    files: str_list(&v, "files").into_iter().chain(str_list(&v, "delete").into_iter().map(|x| format!("{x} (delete)"))).take(60).collect(),
                    checks: str_list(&v, "checks").into_iter().take(10).collect(),
                    cv_markdown: jstr(&v, "cv_markdown").chars().take(20000).collect(),
                    cv_pdf: jstr(&v, "cv_pdf"),
                    problem_id: { let p = jstr(&v, "problem_id"); if problem_id_ok(&p) { p } else { String::new() } },
                    answers: v.get("answers").and_then(|a| a.as_array()).map(|a| a.iter().take(12).filter_map(|x| {
                        let q: String = jstr(x, "q").chars().take(300).collect();
                        let an: String = jstr(x, "a").chars().take(1500).collect();
                        if q.is_empty() { None } else { Some(serde_json::json!({ "q": q, "a": an })) }
                    }).collect()).unwrap_or_default(),
                    images: draft_images(&v),
                    image_note: jstr(&v, "image_note").chars().take(500).collect(),
                    video: draft_video(&v),
                }) },
                Err(e) => out.push(Draft {
                    date: date.clone(),
                    file,
                    agent: String::new(),
                    kind: String::new(),
                    channel: String::new(),
                    to: String::new(),
                    to_name: String::new(),
                    subject: String::new(),
                    body: String::new(),
                    why: String::new(),
                    risk_flags: vec![],
                    send_after: String::new(),
                    status,
                    queued,
                    error: Some(format!("Not valid JSON: {e}")),
                    target: String::new(),
                    slug: String::new(),
                    seo_title: String::new(),
                    seo_description: String::new(),
                    note: String::new(),
                    target_url: String::new(),
                    reject_reason: String::new(),
                    branch: String::new(),
                    files: vec![],
                    checks: vec![],
                    cv_markdown: String::new(),
                    cv_pdf: String::new(),
                    problem_id: String::new(),
                    answers: vec![],
                    images: vec![],
                    image_note: String::new(),
                    video: serde_json::Value::Null,
                    category: String::new(),
                    niche: String::new(),
                    content_type: String::new(),
                    email_check: String::new(),
                    email_check_note: String::new(),
                    placement: String::new(),
                    blockers: vec![],
                    restore_days_left: None,
                    publish_mode: String::new(),
                    thread_id: String::new(),
                    li_account: String::new(),
                    thread: vec![],
                    auto_filled: vec![],
                }),
            }
        }
    }
    mark_repeat_mail(&t, &rows, &mut out, now);
    Ok(out)
}

const REPEAT_MAIL_DAYS: i64 = 30;

/// Each address that got an email from you in the last 30 days, with the newest date and draft file: approvals.csv
/// (Sent or In Zoho), the app's daily sent logs and outreach.md (your Zoho Sent, from zoho-sync-outreach).
fn recent_mail(t: &Path, rows: &[BTreeMap<String, String>], today: chrono::NaiveDate) -> BTreeMap<String, (String, String)> {
    let cut = (today - chrono::Duration::days(REPEAT_MAIL_DAYS)).format("%Y-%m-%d").to_string();
    let mut m: BTreeMap<String, (String, String)> = BTreeMap::new();
    let mut add = |addr: &str, date: &str, file: &str| {
        let a = addr.trim().to_lowercase();
        if !a.contains('@') || date < cut.as_str() { return; }
        let e = m.entry(a).or_insert((String::new(), String::new()));
        if date >= e.0.as_str() { *e = (date.to_string(), file.to_string()); }
    };
    for r in rows {
        let st = r.get("Status").map(|s| s.as_str()).unwrap_or("");
        if st == "Sent" || st == "InZoho" {
            add(r.get("To").map(|s| s.as_str()).unwrap_or(""), r.get("Date").map(|s| s.as_str()).unwrap_or(""), r.get("File").map(|s| s.as_str()).unwrap_or(""));
        }
    }
    for i in 0..=REPEAT_MAIL_DAYS {
        let day = (today - chrono::Duration::days(i)).format("%Y-%m-%d").to_string();
        let Ok(txt) = fs::read_to_string(t.join("state").join(format!("sent-{day}.txt"))) else { continue };
        for line in txt.lines() {
            let parts: Vec<&str> = line.trim_start_matches('\u{feff}').split_whitespace().collect();
            if parts.len() >= 2 { add(parts[1], &day, parts.get(2).copied().unwrap_or("")); }
        }
    }
    if let Ok(txt) = fs::read_to_string(t.join("state").join("memory").join("outreach.md")) {
        for line in txt.lines() {
            let l = line.trim();
            if !l.starts_with('|') { continue; }
            let c: Vec<&str> = l.trim_matches('|').split('|').map(|x| x.trim()).collect();
            if c.len() >= 3 && c[0].len() == 10 && c[0].as_bytes()[4] == b'-' && c[2].contains('@') { add(c[2], c[0], ""); }
        }
    }
    m
}

/// The newest reply date of each address that replied to you (state\zoho-check.json, from the daily mail check).
fn replied_dates(t: &Path) -> BTreeMap<String, String> {
    let mut m = BTreeMap::new();
    let Ok(txt) = fs::read_to_string(t.join("state").join("zoho-check.json")) else { return m };
    let Ok(v) = serde_json::from_str::<serde_json::Value>(txt.trim_start_matches('\u{feff}')) else { return m };
    for r in v.get("replied").and_then(|x| x.as_array()).cloned().unwrap_or_default() {
        let e = jstr(&r, "email").trim().to_lowercase();
        let d = jstr(&r, "date");
        if !e.is_empty() && d.len() >= 10 { m.insert(e, d[..10].to_string()); }
    }
    m
}

/// A first email (kind email, not a reply) to someone who already got one in the last 30 days, or two waiting
/// drafts to one address: flagged on the card, so you never send two pitches to the same person. A follow-up,
/// an invoice reminder and a reply to someone who wrote back are left alone.
fn mark_repeat_mail(t: &Path, rows: &[BTreeMap<String, String>], out: &mut [Draft], today: chrono::NaiveDate) {
    let recent = recent_mail(t, rows, today);
    let replied = replied_dates(t);
    let first_touch = |d: &Draft| -> bool {
        let subj = d.subject.trim_start().to_lowercase();
        d.kind == "email" && d.to.contains('@') && !subj.starts_with("re:") && !subj.starts_with("aw:")
    };
    let mut open: BTreeMap<String, Vec<usize>> = BTreeMap::new();
    for (i, d) in out.iter().enumerate() {
        if (d.status == "Pending" || d.status == "Approved") && first_touch(d) { open.entry(d.to.trim().to_lowercase()).or_default().push(i); }
    }
    for i in 0..out.len() {
        if out[i].status != "Pending" || !first_touch(&out[i]) { continue; }
        let addr = out[i].to.trim().to_lowercase();
        let mut notes = vec![];
        let mut flags = vec![];
        if let Some((date, file)) = recent.get(&addr) {
            let answered = replied.get(&addr).map(|r| r.as_str() >= date.as_str()).unwrap_or(false);
            if file != &out[i].file && !answered {
                notes.push(format!("{addr} already got an email from you on {date}{}; sending this one makes two", if file.is_empty() { String::new() } else { format!(" ({file})") }));
                flags.push("already_mailed".to_string());
            }
        }
        if let Some(others) = open.get(&addr) {
            let names: Vec<String> = others.iter().filter(|&&j| j != i).map(|&j| format!("{} {}", out[j].date, out[j].file)).collect();
            if !names.is_empty() {
                notes.push(format!("another draft to {addr} is waiting ({}); send only one and reject the rest", names.join(", ")));
                flags.push("same_address_waiting".to_string());
            }
        }
        if flags.is_empty() { continue; }
        let d = &mut out[i];
        for f in flags { if !d.risk_flags.contains(&f) { d.risk_flags.push(f); } }
        let extra = notes.join("; ");
        d.note = if d.note.is_empty() { extra } else { format!("{}; {extra}", d.note) };
    }
}

// ---------- checks that keep Approve off (night test J7, J8, J9, J10, J12) ----------

/// Drafts that go to a person as a message: they must not carry an empty [placeholder] (J7).
const MESSAGE_KINDS: &[&str] = &["email", "follow_up", "invoice_reminder", "whatsapp", "chat_reply", "proposal", "job_application", "linkedin_connect", "linkedin_comment"];
/// The affiliate sites (J8); any other site whose rules.md has the Amazon Associates part counts too.
const AFFILIATE_SITES: &[&str] = &["abestfive", "abestever", "buybestforyou"];
const AFFILIATE_KINDS: &[&str] = &["blog_post", "blog_revision", "landing_page", "listing"];
/// Days a rejected draft can still be brought back with Undo (J9).
const REJECTED_KEEP_DAYS: i64 = 7;

/// [Name], [price], [company]... left in the text. A markdown link "[text](url)", "[1]" and a checkbox "[ ]" are not
/// placeholders.
fn placeholders(text: &str) -> Vec<String> {
    // J29, the same rules as lib.ps1 Get-Placeholders: [square] unless a link's text, a number or a shortcode
    // (= or a leading /); {curly} and {{curly}} unless code (: ; = quotes); (round) only when it reads like one.
    let c: Vec<char> = text.chars().collect();
    let mut out: Vec<String> = vec![];
    let mut push = |p: String| { if !out.contains(&p) { out.push(p); } };
    let mut i = 0;
    while i < c.len() {
        let (open, close) = match c[i] { '[' => ('[', ']'), '{' => ('{', '}'), '(' => ('(', ')'), _ => { i += 1; continue; } };
        let mut s = i + 1;
        if open == '{' && c.get(s) == Some(&'{') { s += 1; }
        let mut j = s;
        while j < c.len() && j - s <= 40 && c[j] != close && c[j] != open && c[j] != '\n' { j += 1; }
        if j < c.len() && c[j] == close && j > s {
            let inner: String = c[s..j].iter().collect();
            let t = inner.trim();
            let letters = t.chars().any(|x| x.is_alphabetic()) && t.chars().count() >= 2;
            let ok = letters && match open {
                '[' => c.get(j + 1) != Some(&'(') && !t.contains('=') && !t.starts_with('/'),
                '{' => !t.contains([':', ';', '=', '"', '\'', '(']),
                _ => round_placeholder(t),
            };
            if ok { push(format!("{open}{t}{close}")); }
            i = if open == '{' && c.get(j + 1) == Some(&'}') { j + 2 } else { j + 1 };
            continue;
        }
        i += 1;
    }
    out
}

/// A (round) placeholder: "(insert ...)", "(your price)", "(link)", "(TBD)", or ALL CAPS words such as (YOUR NAME).
fn round_placeholder(t: &str) -> bool {
    let l = t.trim().to_lowercase();
    if ["insert ", "add ", "enter ", "put ", "fill in", "replace with"].iter().any(|p| l.starts_with(p)) { return true; }
    if ["tbd", "tba", "todo"].contains(&l.as_str()) || (l.len() >= 2 && l.chars().all(|x| x == 'x')) { return true; }
    let rest = ["your ", "our ", "my ", "the ", "client's ", "clients ", "client ", "their ", "his ", "her "].iter().find_map(|p| l.strip_prefix(p)).unwrap_or(&l);
    const WORDS: &[&str] = &["first name", "last name", "full name", "name", "company", "company name", "business name", "price", "pricing", "rate", "hourly rate", "amount", "budget", "quote", "estimate", "cost", "fee", "link", "url", "website", "portfolio", "portfolio link", "github link", "calendar link", "booking link", "date", "deadline", "email", "email address", "phone", "phone number", "number", "title", "job title", "role", "city", "country"];
    if WORDS.contains(&rest) { return true; }
    let tt = t.trim();
    tt.chars().count() >= 5 && (tt.contains(' ') || tt.contains('_')) && tt.chars().all(|x| x.is_ascii_uppercase() || x == ' ' || x == '_')
        && tt.starts_with(|x: char| x.is_ascii_uppercase()) && tt.ends_with(|x: char| x.is_ascii_uppercase())
}

/// Whole-word match (letters and digits as word characters).
fn has_word(hay: &str, w: &str) -> bool {
    let mut from = 0;
    while let Some(p) = hay[from..].find(w) {
        let a = from + p; let b = a + w.len();
        let before = hay[..a].chars().last().map(|x| x.is_alphanumeric()).unwrap_or(false);
        let after = hay[b..].chars().next().map(|x| x.is_alphanumeric()).unwrap_or(false);
        if !before && !after { return true; }
        from = a + w.len().max(1);
        if from >= hay.len() { break; }
    }
    false
}

/// Sample text left in (J29): lorem ipsum, example.com, "Your Name", "XYZ Company", TBD, $XX.
fn sample_text(text: &str) -> Vec<String> {
    let low = text.to_lowercase();
    let mut out = vec![];
    for w in ["lorem ipsum", "dolor sit amet", "example.com", "example.org", "example.net"] { if low.contains(w) { out.push(w.to_string()); } }
    for w in ["Your Name", "Your Company", "Your Business", "Company Name", "John Doe", "Jane Doe", "TBD", "TBA", "TODO"] { if has_word(text, w) { out.push(w.to_string()); } }
    for a in ["XYZ", "ABC"] { for b in ["Company", "Corp", "Corporation", "Inc", "Ltd", "Agency", "LLC"] { let w = format!("{a} {b}"); if has_word(text, &w) { out.push(w); } } }
    let cs: Vec<char> = text.chars().collect();
    for i in 0..cs.len() {
        if cs[i] == '$' {
            let mut j = i + 1; if cs.get(j) == Some(&' ') { j += 1; }
            let mut n = 0; while cs.get(j + n) == Some(&'X') { n += 1; }
            if n >= 1 && !cs.get(j + n).map(|x| x.is_alphanumeric()).unwrap_or(false) { out.push(cs[i..j + n].iter().collect()); break; }
        }
    }
    out.dedup();
    out
}

/// A message that states a price ("our rate is", "the quote would be") but gives no amount (J29).
fn price_missing(text: &str) -> bool {
    let low = text.to_lowercase();
    let words: Vec<String> = low.split(|c: char| !c.is_alphanumeric()).filter(|w| !w.is_empty()).map(|w| w.to_string()).collect();
    const DET: &[&str] = &["our", "my", "the", "your", "a", "an"];
    const NOUN: &[&str] = &["rate", "rates", "price", "prices", "pricing", "quote", "quotes", "estimate", "estimates", "cost", "costs", "fee", "fees", "budget", "budgets"];
    let mut states = false;
    for i in 0..words.len() {
        if !DET.contains(&words[i].as_str()) { continue; }
        let mut k = i + 1;
        if words.get(k).map(|w| w == "hourly").unwrap_or(false) { k += 1; }
        if !words.get(k).map(|w| NOUN.contains(&w.as_str())).unwrap_or(false) { continue; }
        let v1 = words.get(k + 1).map(|s| s.as_str()).unwrap_or("");
        let v2 = words.get(k + 2).map(|s| s.as_str()).unwrap_or("");
        if ["is", "are", "comes", "of"].contains(&v1) || ((v1 == "would" || v1 == "will") && v2 == "be") || (["starts", "starting"].contains(&v1) && v2 == "at") { states = true; break; }
    }
    if !states { return false; }
    let cs: Vec<char> = low.chars().collect();
    for i in 0..cs.len() {
        if "$€£৳".contains(cs[i]) {
            let mut j = i + 1; if cs.get(j) == Some(&' ') { j += 1; }
            if cs.get(j).map(|x| x.is_ascii_digit()).unwrap_or(false) { return false; }
        }
    }
    for (n, w) in words.iter().enumerate() {
        if n > 0 && words[n - 1].chars().all(|x| x.is_ascii_digit()) && ["usd", "aud", "cad", "eur", "gbp", "bdt", "tk", "taka", "dollar", "dollars", "euro", "euros", "pound", "pounds"].contains(&w.as_str()) { return false; }
        if w.len() > 3 && w.chars().take_while(|x| x.is_ascii_digit()).count() > 0 && ["usd", "aud", "bdt", "tk"].iter().any(|c| w.ends_with(c)) { return false; }
    }
    true
}
/// Kinds that are code or a video script: their brackets are not placeholders.
const NO_BRACKET_KINDS: &[&str] = &["pull_request", "video_script"];
/// Kinds where a stated price must carry an amount.
const PRICE_KINDS: &[&str] = &["email", "follow_up", "proposal", "chat_reply", "whatsapp", "invoice_reminder", "linkedin_comment", "job_application"];

/// "money" for a money or review post, "informational" for an informational one; None for anything else.
fn content_type_norm(s: &str) -> Option<&'static str> {
    match s.trim().to_lowercase().replace(['-', '_'], " ").as_str() {
        "money" | "review" | "money/review" | "money review" | "commercial" => Some("money"),
        "informational" | "info" | "information" => Some("informational"),
        _ => None,
    }
}

/// An affiliate or ecommerce content draft (J8): a website or listing draft by the ecommerce lead, or for an
/// affiliate site.
fn is_affiliate_draft(t: &Path, v: &serde_json::Value) -> bool {
    if !AFFILIATE_KINDS.contains(&jstr(v, "kind").as_str()) { return false; }
    let agent = jstr(v, "agent");
    if agent == "lead-ecommerce" || agent.starts_with("worker-ecommerce") { return true; }
    let target = jstr(v, "target");
    if AFFILIATE_SITES.contains(&target.as_str()) { return true; }
    target_id_ok(&target) && fs::read_to_string(t.join("state").join("targets").join(&target).join("rules.md"))
        .map(|r| r.lines().any(|l| l.trim_start().starts_with("##") && l.contains("Amazon Associates"))).unwrap_or(false)
}

const DISPOSABLE_DOMAINS: &[&str] = &["mailinator.com", "guerrillamail.com", "10minutemail.com", "tempmail.com", "temp-mail.org", "yopmail.com",
    "trashmail.com", "getnada.com", "sharklasers.com", "dispostable.com", "maildrop.cc", "throwawaymail.com", "fakeinbox.com", "mailnesia.com",
    "mintemail.com", "emailondeck.com", "moakt.com", "tempail.com", "mohmal.com", "burnermail.io", "spamgourmet.com", "mytemp.email"];
const ROLE_PARTS: &[&str] = &["info", "admin", "sales", "support", "contact", "hello", "office", "team", "noreply", "no-reply", "enquiries",
    "inquiries", "enquiry", "marketing", "help", "billing", "accounts", "webmaster", "postmaster", "hr", "jobs", "careers", "press", "media", "mail"];

/// The part of the address check that needs no network (J10): format, disposable domain, role address. The runner
/// (run-agent.ps1) adds the MX lookup when the draft is made and saves its answer in the draft as email_check.
fn address_check_local(addr: &str) -> (String, String) {
    let a = addr.trim().to_lowercase();
    let parts: Vec<&str> = a.split('@').collect();
    let ok_chars = |s: &str, extra: &str| !s.is_empty() && s.chars().all(|c| c.is_ascii_alphanumeric() || extra.contains(c));
    let good = parts.len() == 2 && ok_chars(parts[0], ".+_-'") && ok_chars(parts[1], ".-")
        && parts[1].contains('.') && !parts[1].starts_with('.') && !parts[1].ends_with('.') && !parts[1].contains("..")
        && !parts[0].starts_with('.') && !parts[0].ends_with('.') && parts[1].rsplit('.').next().map(|tld| tld.len() >= 2 && tld.chars().all(|c| c.is_ascii_alphabetic())).unwrap_or(false);
    if !good { return ("Bad".into(), format!("{addr} is not a valid email address")); }
    if DISPOSABLE_DOMAINS.contains(&parts[1]) { return ("Bad".into(), format!("{} is a throwaway mail domain", parts[1])); }
    if ROLE_PARTS.contains(&parts[0]) { return ("Risky".into(), format!("{a} is a shared role address; a named person replies more often")); }
    ("Valid".into(), String::new())
}

/// The address check of a mail draft: the runner's answer when the draft has one, otherwise the local part.
fn email_check_of(v: &serde_json::Value) -> (String, String) {
    let kind = jstr(v, "kind");
    let to = jstr(v, "to");
    if !(EMAIL_KINDS.contains(&kind.as_str()) || (kind == "job_application" && to.contains('@'))) || to.trim().is_empty() { return (String::new(), String::new()); }
    let (local, local_note) = address_check_local(&to);
    let saved = jstr(v, "email_check");
    let saved = match saved.as_str() { "Valid" | "Risky" | "Bad" => saved, _ => String::new() };
    // The worse of the two counts: a saved Valid never hides a bad format.
    let rank = |l: &str| match l { "Bad" => 2, "Risky" => 1, _ => 0 };
    if !saved.is_empty() && rank(&saved) >= rank(&local) { return (saved, jstr(v, "email_check_note").chars().take(200).collect()); }
    (local, local_note)
}

/// Why this draft can't be approved yet, as (flag, note) pairs. Empty = it can be approved.
fn draft_blockers(t: &Path, v: &serde_json::Value) -> Vec<(String, String)> {
    let mut out = vec![];
    let kind = jstr(v, "kind");
    // J29: every kind but code and video scripts, on every path (Approve, copy & open, send, publish).
    if !NO_BRACKET_KINDS.contains(&kind.as_str()) {
        let all = ["subject", "body", "seo_title", "seo_description", "excerpt"].iter().map(|k| jstr(v, k)).collect::<Vec<_>>().join("\n");
        let p = placeholders(&all);
        if !p.is_empty() { out.push(("placeholder_check".to_string(), format!("fill {} in the text first", p.join(", ")))); }
        let sm = sample_text(&all);
        if !sm.is_empty() { out.push(("sample_text".to_string(), format!("replace the sample text ({})", sm.join(", ")))); }
        if p.is_empty() && PRICE_KINDS.contains(&kind.as_str()) && price_missing(&format!("{}\n{}", jstr(v, "subject"), jstr(v, "body"))) {
            out.push(("price_missing".to_string(), "it talks about a price but gives none: add the amount".to_string()));
        }
    }
    if is_affiliate_draft(t, v) {
        let mut miss = vec![];
        if jstr(v, "target").trim().is_empty() { miss.push("site"); }
        if jstr(v, "category").trim().is_empty() { miss.push("category"); }
        if jstr(v, "niche").trim().is_empty() { miss.push("niche"); }
        if content_type_norm(&jstr(v, "content_type")).is_none() { miss.push("content type (money or informational)"); }
        if !miss.is_empty() { out.push(("meta_check".to_string(), format!("missing {}", miss.join(", ")))); }
    }
    let (ec, note) = email_check_of(v);
    if ec == "Bad" { out.push(("email_bad".to_string(), if note.is_empty() { "the address can't take mail".to_string() } else { note })); }
    if jstr(v, "placement").trim().eq_ignore_ascii_case("paid") {
        out.push(("paid_skipped".to_string(), "Paid, skipped: the site asks for a fee, and guest posts are free placements only".to_string()));
    }
    out
}

/// Days left to press Undo on a rejected draft: from rejected_at, or the file's last change for older rejections.
fn restore_days_left(v: &serde_json::Value, path: &Path, now: chrono::DateTime<chrono::Local>) -> i64 {
    let at = chrono::DateTime::parse_from_rfc3339(&jstr(v, "rejected_at")).ok().map(|d| d.with_timezone(&chrono::Local))
        .or_else(|| fs::metadata(path).and_then(|m| m.modified()).ok().map(chrono::DateTime::<chrono::Local>::from));
    match at { Some(a) => (REJECTED_KEEP_DAYS - (now - a).num_days()).max(0), None => REJECTED_KEEP_DAYS }
}

/// Rejected drafts older than REJECTED_KEEP_DAYS leave Review (J9): moved, not deleted, to that day's
/// outbox\drafts\<date>\cleared\ folder. approvals.csv keeps their Rejected row.
fn clear_old_rejected(t: &Path, rows: &[BTreeMap<String, String>], now: chrono::DateTime<chrono::Local>) {
    for r in rows {
        if r.get("Status").map(|s| s != "Rejected").unwrap_or(true) { continue; }
        let (Some(date), Some(file)) = (r.get("Date"), r.get("File")) else { continue };
        if !valid_date(date) || !safe_name(file) || !file.ends_with(".json") { continue; }
        let dir = t.join("outbox").join("drafts").join(date);
        let p = dir.join(file);
        let Ok(text) = fs::read_to_string(&p) else { continue };
        let v: serde_json::Value = serde_json::from_str(text.trim_start_matches('\u{feff}')).unwrap_or(serde_json::Value::Null);
        if restore_days_left(&v, &p, now) > 0 { continue; }
        let cleared = dir.join("cleared");
        if fs::create_dir_all(&cleared).is_err() { continue; }
        if fs::rename(&p, cleared.join(file)).is_ok() {
            let _ = fs::rename(dir.join(format!("{file}.pushed")), cleared.join(format!("{file}.pushed")));
            write_audit(t, &[("Agent", &jstr(&v, "agent")), ("Action", "draft_cleared"), ("File", file), ("Note", "rejected over 7 days ago; moved to the day's cleared folder")]);
        }
    }
}

// ---------- code on this PC (night test J17): git, Shopify CLI and WP-CLI through repo-run.ps1 ----------
// config\repo-jobs.json lists the repos and their commands; repo-run.ps1 runs only allowlisted programs, on a
// claude/ branch. Merge and deploy need your Approve here, and merge a passing pre-merge check of the same commit.

fn repo_jobs_cfg(t: &Path) -> serde_json::Value { read_json_bom(&t.join("config").join("repo-jobs.json")) }

fn repo_check_state(t: &Path, id: &str) -> serde_json::Value {
    if !target_id_ok(id) { return serde_json::Value::Null; }
    read_json_bom(&t.join("state").join("repo-checks").join(format!("{id}.json")))
}

/// Written by repo-run.ps1 after an approved merge of a checked branch: main at that commit may be deployed.
fn repo_deploy_state(t: &Path, id: &str) -> serde_json::Value {
    if !target_id_ok(id) { return serde_json::Value::Null; }
    read_json_bom(&t.join("state").join("repo-checks").join(format!("{id}.deploy.json")))
}

/// The project's folder is a git repo on this PC (a sample path from the example file is not).
fn repo_path_is_git(path: &str) -> bool {
    let p = path.trim();
    !p.is_empty() && Path::new(p).join(".git").exists()
}

/// The arguments for one repo-run.ps1 step, or why it can't run.
fn repo_step_args(cfg: &serde_json::Value, check: &serde_json::Value, deploy_ok: &serde_json::Value, project: &str, step: &str, branch: &str, date: &str, file: &str) -> Result<Vec<String>, String> {
    if !target_id_ok(project) { return Err("Bad project name.".into()); }
    let p = cfg.get("projects").and_then(|x| x.get(project)).ok_or("That project is not in config\\repo-jobs.json.")?;
    if jstr(p, "path").trim().is_empty() { return Err("That project has no path in config\\repo-jobs.json.".into()); }
    let mut a = vec!["-Step".to_string(), step.to_string(), "-Project".to_string(), project.to_string()];
    match step {
        "branch" => {
            let ok = branch.len() >= 2 && branch.len() <= 51 && branch.chars().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-') && !branch.starts_with('-');
            if !ok { return Err("Branch name: lower-case words joined by hyphens.".into()); }
            a.extend(["-Branch".to_string(), branch.to_string()]);
        }
        "apply" => {
            if !valid_date(date) || !safe_name(file) || !file.ends_with(".json") { return Err("Bad draft reference.".into()); }
            a.extend(["-Date".to_string(), date.to_string(), "-File".to_string(), file.to_string()]);
        }
        "check" => {}
        "merge" => {
            if check.get("ok").and_then(|x| x.as_bool()) != Some(true) { return Err("Run the pre-merge check first; merge needs a passing check.".into()); }
            a.push("-Approved".into());
        }
        "deploy" => {
            if p.get("deploy").and_then(|x| x.as_array()).map(|x| x.is_empty()).unwrap_or(true) { return Err("That project has no deploy command.".into()); }
            if deploy_ok.get("ok").and_then(|x| x.as_bool()) != Some(true) { return Err("Nothing to deploy yet: deploy runs after Approve & merge of a branch that passed the pre-merge check.".into()); }
            a.push("-Approved".into());
        }
        _ => return Err("Unknown step.".into()),
    }
    Ok(a)
}

#[tauri::command]
fn repo_jobs(app: AppHandle, state: State<AppState>) -> Vec<serde_json::Value> {
    let t = team(&app, &state);
    let cfg = repo_jobs_cfg(&t);
    let Some(m) = cfg.get("projects").and_then(|x| x.as_object()) else { return vec![] };
    m.iter().filter(|(id, _)| target_id_ok(id)).map(|(id, p)| { let main = jstr(p, "main"); let main = if main.is_empty() { "main".to_string() } else { main }; serde_json::json!({
        "id": id, "name": jstr(p, "name"), "path": jstr(p, "path"), "main": main,
        "checks": p.get("checks").cloned().unwrap_or(serde_json::json!([])),
        "deploy": p.get("deploy").cloned().unwrap_or(serde_json::Value::Null),
        "check": repo_check_state(&t, id),
        "deploy_ready": repo_deploy_state(&t, id),
        "repo_ok": repo_path_is_git(&jstr(p, "path")),
    }) }).collect()
}

#[tauri::command]
fn repo_step(app: AppHandle, state: State<AppState>, project: String, step: String, branch: Option<String>, date: Option<String>, file: Option<String>) -> Result<u64, String> {
    let t = team(&app, &state);
    let cfg = repo_jobs_cfg(&t);
    let path = cfg.get("projects").and_then(|x| x.get(&project)).map(|p| jstr(p, "path")).unwrap_or_default();
    if !repo_path_is_git(&path) { return Err(format!("{path} is not a git repo on this PC. Fix its path in config\\repo-jobs.json.")); }
    let args = repo_step_args(&cfg, &repo_check_state(&t, &project), &repo_deploy_state(&t, &project), &project, &step, branch.as_deref().unwrap_or(""), date.as_deref().unwrap_or(""), file.as_deref().unwrap_or(""))?;
    if step == "merge" || step == "deploy" {
        write_audit(&t, &[("Agent", "lead-developer"), ("Action", &format!("repo_{step}_approved")), ("Target", &project), ("Note", "you pressed Approve in the app")]);
    }
    let label = format!("Code {project}: {step}{}", branch.map(|b| format!(" claude/{b}")).unwrap_or_default());
    start(app, &state, "repo-run", args, label, None)
}

/// Kinds that take Approve & draft or Approve & publish (J16): a website post (WordPress, or the site's own receive
/// endpoint), a Facebook Page post and a YouTube video. Mail keeps its own two buttons (Zoho Drafts or send).
const PUBLISH_MODE_KINDS: &[&str] = &["blog_post", "facebook_post", "video_script"];

/// Saves which of the two Approve buttons was pressed, just before the Approve itself. The scripts that act on an
/// approved draft read it: "draft" puts it on the platform unpublished (WordPress draft, unpublished Page post,
/// private video); "publish" lets it go live where the target allows publishing (Settings > Targets).
#[tauri::command]
fn set_publish_mode(app: AppHandle, state: State<AppState>, date: String, file: String, mode: String) -> Result<(), String> {
    if !valid_date(&date) || !safe_name(&file) || !file.ends_with(".json") { return Err("Bad draft reference.".into()); }
    if mode != "draft" && mode != "publish" { return Err("Mode is draft or publish.".into()); }
    let t = team(&app, &state);
    let p = t.join("outbox").join("drafts").join(&date).join(&file);
    let text = fs::read_to_string(&p).map_err(|e| format!("Draft not found: {e}"))?;
    let mut v: serde_json::Value = serde_json::from_str(text.trim_start_matches('\u{feff}')).map_err(|e| format!("Draft is not valid JSON: {e}"))?;
    if !PUBLISH_MODE_KINDS.contains(&jstr(&v, "kind").as_str()) { return Err("This kind of draft has no draft or publish choice.".into()); }
    if let Some(o) = v.as_object_mut() { o.insert("publish_mode".into(), serde_json::json!(mode)); }
    write_json_atomic(&p, &v)?;
    write_audit(&t, &[("Agent", &jstr(&v, "agent")), ("Action", "publish_mode"), ("File", &file), ("Note", &format!("{mode}, by you in the app"))]);
    Ok(())
}

// ---------- J24: category, niche and content type, set on the Review card ----------
/// One short label: no control characters, at most 80 characters.
fn meta_text(s: &str) -> String {
    s.chars().map(|c| if c.is_control() { ' ' } else { c }).collect::<String>().split_whitespace().collect::<Vec<_>>().join(" ").chars().take(80).collect()
}
/// Sets a website or listing draft's category, niche and content type (money or informational) from the card. The
/// Approve gate reads them again at once; Approve & publish still needs Publish after my Approve for that target.
#[tauri::command]
fn set_draft_meta(app: AppHandle, state: State<AppState>, date: String, file: String, category: String, niche: String, kind: String) -> Result<(), String> {
    if !valid_date(&date) || !safe_name(&file) || !file.ends_with(".json") { return Err("Bad draft reference.".into()); }
    let t = team(&app, &state);
    let rows = read_approvals(&approvals_path(&t))?;
    let st = rows.iter().rev().find(|r| r.get("File").map(|f| f == &file).unwrap_or(false) && r.get("Date").map(|d| d == &date).unwrap_or(true)).and_then(|r| r.get("Status").cloned()).unwrap_or_else(|| "Pending".into());
    if !["Pending", "Rejected", "Approved"].contains(&st.as_str()) { return Err(format!("This draft is already {st}: change it on the site.")); }
    let p = t.join("outbox").join("drafts").join(&date).join(&file);
    let text = fs::read_to_string(&p).map_err(|e| format!("Draft not found: {e}"))?;
    let mut v: serde_json::Value = serde_json::from_str(text.trim_start_matches('\u{feff}')).map_err(|e| format!("Draft is not valid JSON: {e}"))?;
    let (c, n) = (meta_text(&category), meta_text(&niche));
    let ct = if kind.trim().is_empty() { "" } else { content_type_norm(&kind).ok_or("Type is money or informational.")? };
    if let Some(o) = v.as_object_mut() {
        o.insert("category".into(), serde_json::json!(c));
        o.insert("niche".into(), serde_json::json!(n));
        o.insert("content_type".into(), serde_json::json!(ct));
        if !c.is_empty() && !n.is_empty() && !ct.is_empty() {
            if let Some(f) = o.get_mut("risk_flags").and_then(|f| f.as_array_mut()) { f.retain(|x| !matches!(x.as_str(), Some("meta_check") | Some("meta_filled"))); }
        }
        o.insert("meta_set_by".into(), serde_json::json!(format!("you in the app, {}", chrono::Local::now().format("%Y-%m-%d %H:%M"))));
    }
    write_json_atomic(&p, &v)?;
    write_audit(&t, &[("Agent", &jstr(&v, "agent")), ("Action", "draft_meta"), ("File", &file), ("Note", &format!("category {c}, niche {n}, type {ct}"))]);
    Ok(())
}
/// The target's WordPress categories (from the last content-list read) for the card's category picker.
#[tauri::command]
fn target_categories(app: AppHandle, state: State<AppState>, id: String) -> Vec<String> {
    if !target_id_ok(&id) { return vec![]; }
    let t = team(&app, &state);
    let v = read_json_bom(&t.join("state").join("targets").join(&id).join("snapshot").join("categories.json"));
    v.get("categories").and_then(|a| a.as_array()).map(|a| a.iter().map(|c| meta_text(&jstr(c, "name"))).filter(|n| !n.is_empty() && n != "Uncategorized").take(100).collect()).unwrap_or_default()
}

/// Marks a draft Approved / Rejected / Pending in approvals.csv. Approving only makes the draft eligible
/// for zoho-make-drafts.ps1, which saves a Zoho DRAFT. Mosharaf still opens Zoho and presses Send.
const EMAIL_KINDS: &[&str] = &["email", "follow_up", "invoice_reminder"];

/// An email the app may put in Zoho Drafts or send after your Approve: the email kinds, and a job application whose
/// job asks for applications by email (one address, no region_check / injected? / invalid flag). Other job
/// applications stay drafts for you to submit on the job's site.
fn is_mail_draft(kind: &str, to: &str, flags: &[String]) -> bool {
    let to = to.trim();
    let one = !to.is_empty() && !to.contains([',', ';', ' ']) && to.split('@').count() == 2
        && to.split('@').nth(1).map(|d| d.contains('.') && !d.starts_with('.') && !d.ends_with('.')).unwrap_or(false)
        && !to.starts_with('@');
    if EMAIL_KINDS.contains(&kind) {
        return !to.is_empty();
    }
    kind == "job_application" && one && !flags.iter().any(|f| ["region_check", "injected?", "invalid", "cv_check"].contains(&f.as_str()))
}

/// Address -> dates you sent mail to it (state\memory\outreach.md, written from Zoho Sent).
fn outreach_sent(t: &Path) -> BTreeMap<String, Vec<String>> {
    let mut m: BTreeMap<String, Vec<String>> = BTreeMap::new();
    let Ok(text) = fs::read_to_string(t.join("state").join("memory").join("outreach.md")) else { return m };
    for line in text.lines() {
        let cells: Vec<&str> = line.trim().trim_matches('|').split('|').map(|c| c.trim()).collect();
        if cells.len() >= 3 && valid_date(cells[0]) && cells[2].contains('@') {
            m.entry(cells[2].to_lowercase()).or_default().push(cells[0].to_string());
        }
    }
    m
}

/// Why approving this email would make a second one to the same person, if it would.
fn duplicate_email(rows: &[BTreeMap<String, String>], file: &str, to: &str, date: &str, sent: &BTreeMap<String, Vec<String>>) -> Option<String> {
    let to = to.trim().to_lowercase();
    if to.is_empty() || !valid_date(date) {
        return None;
    }
    let d0 = chrono::NaiveDate::parse_from_str(date, "%Y-%m-%d").ok()?;
    let near = |d: &str| chrono::NaiveDate::parse_from_str(d, "%Y-%m-%d").map(|x| (x - d0).num_days().abs() <= 7).unwrap_or(false);
    if let Some(days) = sent.get(&to) {
        if let Some(d) = days.iter().filter(|d| d.as_str() >= date).min() {
            return Some(format!("You already emailed {to} on {d} (Zoho Sent). Reject this draft instead."));
        }
    }
    for r in rows {
        let same = r.get("To").map(|x| x.trim().to_lowercase() == to).unwrap_or(false);
        let other = r.get("File").map(|f| f != file).unwrap_or(true);
        let st = r.get("Status").map(|s| s.as_str()).unwrap_or("");
        let kind = r.get("Kind").map(|s| s.as_str()).unwrap_or("");
        if same && other && (EMAIL_KINDS.contains(&kind) || kind == "job_application") && ["Approved", "InZoho", "Sent"].contains(&st) && near(r.get("Date").map(|s| s.as_str()).unwrap_or("")) {
            let what = match st { "Sent" => "was sent", "InZoho" => "is in Zoho Drafts", _ => "is approved" };
            return Some(format!(
                "Another email to {to} {what} ({}, {}). Approve only one: reject that one first if this is the better version.",
                r.get("Date").cloned().unwrap_or_default(),
                r.get("File").cloned().unwrap_or_default()
            ));
        }
    }
    None
}

#[tauri::command]
fn set_draft_status(app: AppHandle, state: State<AppState>, date: String, file: String, status: String, reason: Option<String>) -> Result<(), String> {
    if !valid_date(&date) || !safe_name(&file) || !file.ends_with(".json") {
        return Err("Bad draft reference.".into());
    }
    // A reason only goes with Reject: one line, short, no control characters.
    let reason: String = reason.unwrap_or_default().chars().map(|c| if c.is_control() { ' ' } else { c }).collect::<String>().trim().chars().take(200).collect();
    if !reason.is_empty() && status != "Rejected" {
        return Err("A reason only goes with Reject.".into());
    }
    if !STATUSES.contains(&status.as_str()) {
        return Err(format!("Unknown status: {status}"));
    }
    let t = team(&app, &state);
    if env_has_value(&t, "OUTCOMORA_URL").1 && env_has_value(&t, "AGENT_TOKEN").1 && read_engines(&t).approvals == "outcomora" {
        return Err("Settings say you approve on Outcomora's Automation 90D tab. Switch Settings > Approvals to this app to approve here.".into());
    }
    let dir = t.join("outbox").join("drafts").join(&date);
    let draft_path = dir.join(&file);
    let text = fs::read_to_string(&draft_path).map_err(|e| format!("Draft not found: {e}"))?;
    let v: serde_json::Value =
        serde_json::from_str(text.trim_start_matches('\u{feff}')).map_err(|e| format!("Draft is not valid JSON: {e}"))?;

    let csv_path = approvals_path(&t);
    let mut rows = read_approvals(&csv_path)?;
    // One email per person per step: no second approval when another email to the same address is already
    // approved, in Zoho Drafts or sent (on 22 Dec two follow-ups each reached BlueSwitch and Techmac).
    if status == "Approved" && is_mail_draft(&jstr(&v, "kind"), &jstr(&v, "to"), &str_list(&v, "risk_flags")) {
        if let Some(why) = duplicate_email(&rows, &file, &jstr(&v, "to"), &date, &outreach_sent(&t)) {
            return Err(why);
        }
    }
    // Approve stays off while a check below fails (J7 placeholders, J8 affiliate fields, J10 bad address, J12 paid).
    if status == "Approved" {
        let gate = draft_blockers(&t, &v);
        if !gate.is_empty() {
            return Err(format!("Not approved: {}.", gate.iter().map(|(_, n)| n.as_str()).collect::<Vec<_>>().join("; ")));
        }
    }
    let mut found = false;
    for r in rows.iter_mut() {
        let same_file = r.get("File").map(|f| f == &file).unwrap_or(false);
        let same_date = r.get("Date").map(|d| d == &date).unwrap_or(true);
        if same_file && same_date {
            // Rows already turned into Zoho drafts stay as they are.
            if r.get("Status").map(|s| s == "InZoho").unwrap_or(false) {
                return Err("This one is already in Zoho Drafts.".into());
            }
            r.insert("Status".into(), status.clone());
            found = true;
        }
    }
    if !found {
        let flags = v
            .get("risk_flags")
            .and_then(|f| f.as_array())
            .map(|a| a.iter().filter_map(|x| x.as_str()).collect::<Vec<_>>().join(";"))
            .unwrap_or_default();
        let id = format!("{:08x}", (chrono::Utc::now().timestamp_nanos_opt().unwrap_or(0) as u64) & 0xffff_ffff);
        let mut m = BTreeMap::new();
        for (k, val) in [
            ("Id", id),
            ("Date", date.clone()),
            ("Agent", jstr(&v, "agent")),
            ("Kind", jstr(&v, "kind")),
            ("Channel", jstr(&v, "channel")),
            ("To", jstr(&v, "to")),
            ("Subject", jstr(&v, "subject")),
            ("Body", jstr(&v, "body")),
            ("Why", jstr(&v, "why")),
            ("Flags", flags),
            ("Status", status.clone()),
            ("File", file.clone()),
        ] {
            m.insert(k.to_string(), val);
        }
        rows.push(m);
    }
    write_approvals(&csv_path, &rows)?;
    let note = if reason.is_empty() { "by you in the app".to_string() } else { format!("by you in the app: {reason}") };
    write_audit(&t, &[("Agent", &jstr(&v, "agent")), ("Action", &format!("draft_{}", status.to_lowercase())), ("File", &file), ("Note", &note)]);
    // The reason stays on the draft (Review shows it) and goes into team memory as a NOTE, so the lead does better next time.
    if status == "Rejected" || status == "Pending" {
        let mut d = v.clone();
        if let Some(o) = d.as_object_mut() {
            if reason.is_empty() { o.remove("reject_reason"); } else { o.insert("reject_reason".into(), serde_json::json!(reason)); }
            // When it was rejected (J9): Undo stays possible for REJECTED_KEEP_DAYS, then it is cleared from Review.
            if status == "Rejected" { o.insert("rejected_at".into(), serde_json::json!(chrono::Local::now().to_rfc3339())); } else { o.remove("rejected_at"); }
            let _ = write_json_atomic(&draft_path, &d);
        }
    }
    if !reason.is_empty() {
        let agent = jstr(&v, "agent");
        let agent = if agent.is_empty() { "lead-engineer".to_string() } else { agent };
        let to = jstr(&v, "to");
        let subj: String = jstr(&v, "subject").chars().take(60).collect();
        let what = format!("{}{}{}", jstr(&v, "kind"), if to.is_empty() { String::new() } else { format!(" to {to}") }, if subj.is_empty() { String::new() } else { format!(" \"{subj}\"") });
        let line = format!("- {} {agent} NOTE: Mosharaf rejected {what}: {reason}. Avoid this next time.", chrono::Local::now().format("%Y-%m-%d %H:%M"));
        let line: String = line.chars().map(|c| if c == '\n' || c == '\r' { ' ' } else { c }).collect();
        let nf = t.join("state").join("memory").join("team-notes.md");
        let _ = fs::create_dir_all(nf.parent().unwrap());
        use std::io::Write;
        if let Ok(mut f) = fs::OpenOptions::new().create(true).append(true).open(&nf) {
            let _ = writeln!(f, "{line}");
        }
    }
    // Mark as queued so push-drafts.ps1 does not add a second row for the same draft.
    let marker = dir.join(format!("{file}.pushed"));
    if !marker.exists() {
        let _ = fs::write(marker, "");
    }
    Ok(())
}

// ---------- Claude login for the AI team ----------

/// %LOCALAPPDATA%\\WebtrickerAI\\claude: the AI team's own Claude Code config folder (see lib.ps1).
fn team_claude_home() -> Option<PathBuf> {
    std::env::var_os("LOCALAPPDATA").map(|d| PathBuf::from(d).join("WebtrickerAI").join("claude"))
}

/// True when that folder holds a login. Only checks that the file exists; never reads it.
fn team_claude_logged_in() -> bool {
    team_claude_home().map(|h| h.join(".credentials.json").is_file()).unwrap_or(false)
}

/// Opens a PowerShell window that runs ai-team\\scripts\\claude-login.ps1, where you type /login once.
#[tauri::command]
fn open_claude_login(app: AppHandle, state: State<AppState>) -> Result<(), String> {
    let script = team(&app, &state).join("scripts").join("claude-login.ps1");
    if !script.is_file() {
        return Err("claude-login.ps1 is missing. Run git pull in your automation folder.".into());
    }
    #[cfg(windows)]
    {
        Command::new("cmd")
            .args(["/c", "start", "", "powershell", "-NoExit", "-ExecutionPolicy", "Bypass", "-File"])
            .arg(&script)
            .spawn()
            .map_err(|e| format!("Could not open PowerShell: {e}"))?;
        Ok(())
    }
    #[cfg(not(windows))]
    {
        let _ = script;
        Err("This opens a Windows PowerShell window; run claude-login.ps1 on your PC.".into())
    }
}

/// Opens a PowerShell window running `agy login`: one-time Google sign-in for Gemini Pro through Antigravity CLI.
#[tauri::command]
fn open_agy_login() -> Result<(), String> {
    #[cfg(windows)]
    {
        Command::new("cmd")
            .args(["/c", "start", "", "powershell", "-NoExit", "-Command", "agy login; agy login --status; if ($LASTEXITCODE -eq 0) { 'Signed in. You can close this window.' }"])
            .spawn()
            .map_err(|e| format!("Could not open PowerShell: {e}"))?;
        Ok(())
    }
    #[cfg(not(windows))]
    Err("Run agy login on your PC.".into())
}

// ---------- decisions ----------

fn dhaka_today() -> String {
    let off = chrono::FixedOffset::east_opt(6 * 3600).unwrap();
    chrono::Utc::now().with_timezone(&off).format("%Y-%m-%d").to_string()
}

/// One line of text, trimmed, no trailing full stop (the line format adds its own).
fn clean_line(s: &str) -> String {
    let one: String = s.chars().map(|c| if c.is_control() { ' ' } else { c }).collect();
    let one = one.split_whitespace().collect::<Vec<_>>().join(" ");
    one.trim().trim_end_matches('.').trim().to_string()
}

fn decision_line(date: &str, decision: &str, why: &str) -> Result<String, String> {
    let d = clean_line(decision);
    let w = clean_line(why);
    if d.is_empty() {
        return Err("Write the decision first.".into());
    }
    if d.chars().count() > 400 || w.chars().count() > 400 {
        return Err("Keep the decision and the why under 400 characters each.".into());
    }
    Ok(if w.is_empty() { format!("- {date}: {d}.") } else { format!("- {date}: {d}. Why: {w}.") })
}

/// Appends "- YYYY-MM-DD: <decision>. Why: <why>." to ai-team\state\memory\decisions.md (Dhaka date).
/// Every agent reads that file before it works (RULES.md).
#[tauri::command]
fn save_decision(app: AppHandle, state: State<AppState>, decision: String, why: String) -> Result<String, String> {
    let line = decision_line(&dhaka_today(), &decision, &why)?;
    let dir = team(&app, &state).join("state").join("memory");
    fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    let file = dir.join("decisions.md");
    let mut text = fs::read_to_string(&file).unwrap_or_else(|_| "# Decisions and why (Lead Engineer keeps this)\n".into());
    if !text.ends_with('\n') {
        text.push('\n');
    }
    text.push_str(&line);
    text.push('\n');
    fs::write(&file, text).map_err(|e| format!("Could not write decisions.md: {e}"))?;
    Ok(line)
}

#[tauri::command]
fn list_decisions(app: AppHandle, state: State<AppState>) -> Vec<String> {
    let file = team(&app, &state).join("state").join("memory").join("decisions.md");
    let text = fs::read_to_string(file).unwrap_or_default();
    let lines: Vec<String> = text.lines().filter(|l| l.trim_start().starts_with("- ")).map(|l| l.trim().to_string()).collect();
    lines.into_iter().rev().take(15).collect()
}

// ---------- today overview ----------

#[derive(Serialize)]
struct Overview {
    pending: usize,
    waiting_24h: usize,
    approved_not_in_zoho: usize,
    oldest_pending_hours: Option<u64>,
    runner_tail: Vec<String>,
    checks: Vec<Check>,
}

#[derive(Serialize)]
struct Check {
    name: String,
    ok: bool,
    note: String,
}

#[tauri::command]
fn overview(app: AppHandle, state: State<AppState>) -> Result<Overview, String> {
    let drafts = list_drafts(app.clone(), state.clone(), Some(30))?;
    let t = team(&app, &state);
    let now = std::time::SystemTime::now();
    let mut pending = 0;
    let mut waiting = 0;
    let mut approved = 0;
    let mut oldest: Option<u64> = None;
    for d in &drafts {
        // Only emails go to Zoho; an approved post, job application or connection note waits for you, not Zoho.
        if d.status == "Approved" && ["email", "follow_up", "invoice_reminder"].contains(&d.kind.as_str()) {
            approved += 1;
        }
        if d.status != "Pending" || d.error.is_some() {
            continue;
        }
        pending += 1;
        let path = t.join("outbox").join("drafts").join(&d.date).join(&d.file);
        let age_h = fs::metadata(&path)
            .and_then(|m| m.modified())
            .ok()
            .and_then(|m| now.duration_since(m).ok())
            .map(|a| a.as_secs() / 3600)
            .unwrap_or(0);
        if age_h >= 24 {
            waiting += 1;
        }
        oldest = Some(oldest.map_or(age_h, |o: u64| o.max(age_h)));
    }
    let runner = fs::read_to_string(t.join("logs").join(today()).join("runner.log")).unwrap_or_default();
    let lines: Vec<&str> = runner.lines().collect();
    let runner_tail = lines[lines.len().saturating_sub(12)..].iter().map(|s| s.to_string()).collect();
    let (env_found, _) = env_has_value(&t, "ZOHO_REFRESH_TOKEN");
    let mut checks = vec![Check {
        name: "config\\.env".into(),
        ok: env_found,
        note: if env_found { "found".into() } else { "missing: copy config\\.env.example to config\\.env".into() },
    }];
    for (key, name, ok_note, bad_note) in [
        ("ZOHO_REFRESH_TOKEN", "Zoho key", "set", "not set: inbox fetch, outreach sync and Zoho drafts are off"),
        ("ZOHO_ACCOUNT_ID", "Zoho account id", "set", "not set: run zoho-test once and copy the id it prints"),
        ("GEMINI_API_KEY", "Gemini API key", "set", "not set (only needed in API key mode)"),
        ("OMNIROUTE_BASE_URL", "OmniRoute for public work", "on", "off: no OMNIROUTE_BASE_URL"),
        ("TELEGRAM_BOT_TOKEN", "Telegram alerts", "on", "off: no TELEGRAM_BOT_TOKEN"),
    ] {
        let ok = env_has_value(&t, key).1;
        checks.push(Check { name: name.into(), ok, note: if ok { ok_note.into() } else { bad_note.into() } });
    }
    let vr = voice_ready(&t);
    checks.push(Check {
        name: "Voice commands".into(),
        ok: vr,
        note: if vr { "on (mic button on the Command tab)".into() } else { "off: add GROQ_API_KEY to config\\.env".into() },
    });
    let gauth = read_engines(&t).gemini_auth;
    checks.push(Check {
        name: "Gemini mode".into(),
        ok: true,
        note: if gauth == "google_login" { "your Google AI Pro login, through Antigravity CLI (agy)".into() } else { "API key (Gemini CLI)".into() },
    });
    let cli = claude_cli_found();
    checks.push(Check {
        name: "Claude Code CLI".into(),
        ok: cli,
        note: if cli { "installed (your Claude Pro/Max login runs through it; you never need to open it)".into() } else { "not found: run npm install -g @anthropic-ai/claude-code, then Log in Claude below".into() },
    });
    let logged = team_claude_logged_in();
    checks.push(Check {
        name: "Claude login for the AI team".into(),
        ok: logged,
        note: if logged { "done (your claude.ai login, no gateway)".into() } else { "not yet: press Log in Claude below, once".into() },
    });
    for (f, name) in [("nda-deny-list.md", "NDA deny list"), ("company-facts.md", "Company facts"), ("offers.md", "Offers")] {
        let ok = t.join("state").join("memory").join(f).is_file();
        checks.push(Check {
            name: name.into(),
            ok,
            note: if ok { "filled".into() } else { format!("missing: state\\memory\\{f} (README step 1)") },
        });
    }
    Ok(Overview { pending, waiting_24h: waiting, approved_not_in_zoho: approved, oldest_pending_hours: oldest, runner_tail, checks })
}

// ---------- logs ----------

#[tauri::command]
fn list_logs(app: AppHandle, state: State<AppState>, date: Option<String>) -> Result<Vec<LogFile>, String> {
    let date = date.unwrap_or_else(today);
    if !valid_date(&date) {
        return Err("Bad date.".into());
    }
    let dir = team(&app, &state).join("logs").join(&date);
    let mut v: Vec<LogFile> = fs::read_dir(&dir)
        .map(|rd| {
            rd.filter_map(|e| e.ok())
                .filter_map(|e| {
                    let size = e.metadata().ok()?.len();
                    Some(LogFile { name: e.file_name().to_string_lossy().to_string(), size })
                })
                .collect()
        })
        .unwrap_or_default();
    v.sort_by(|a, b| a.name.cmp(&b.name));
    Ok(v)
}

#[tauri::command]
fn read_log(app: AppHandle, state: State<AppState>, date: String, name: String) -> Result<String, String> {
    if !valid_date(&date) || !safe_name(&name) {
        return Err("Bad log reference.".into());
    }
    let path = team(&app, &state).join("logs").join(&date).join(&name);
    let bytes = fs::read(&path).map_err(|e| e.to_string())?;
    let text = String::from_utf8_lossy(&bytes).trim_start_matches('\u{feff}').to_string();
    // Big logs: show the last 200 KB.
    const MAX: usize = 200_000;
    if text.len() > MAX {
        let mut cut = text.len() - MAX;
        while !text.is_char_boundary(cut) {
            cut += 1;
        }
        return Ok(format!("... (showing the end of the file)\n{}", &text[cut..]));
    }
    Ok(text)
}

// ---------- team (one view per lead, with its workers) ----------

#[derive(Serialize, Clone)]
struct AgentCard {
    name: String,
    description: String,
    model: String,
    public: bool,
    paused: bool,
}

#[derive(Serialize)]
struct RunRef {
    date: String,
    name: String,
    agent: String,
    size: u64,
}

#[derive(Serialize)]
struct LeadCard {
    lead: AgentCard,
    workers: Vec<AgentCard>,
    runs: Vec<RunRef>,
    reports: Vec<String>,
    pending: usize,
    approved: usize,
    rejected: usize,
    in_zoho: usize,
}

/// description: and model: from an agent file's front matter (between the first two --- lines).
fn agent_front(root: &Path, name: &str) -> (String, String) {
    let text = fs::read_to_string(root.join(".claude").join("agents").join(format!("{name}.md"))).unwrap_or_default();
    let mut lines = text.lines();
    let (mut desc, mut model) = (String::new(), String::new());
    if lines.next().map(str::trim) == Some("---") {
        for l in lines {
            let l = l.trim();
            if l == "---" {
                break;
            }
            if let Some(v) = l.strip_prefix("description:") {
                desc = v.trim().trim_matches('"').to_string();
            } else if let Some(v) = l.strip_prefix("model:") {
                model = v.trim().to_string();
            }
        }
    }
    (desc, model)
}

fn public_agents(team: &Path) -> Vec<String> {
    fs::read_to_string(team.join("config").join("agent-privacy.json"))
        .ok()
        .and_then(|s| serde_json::from_str::<serde_json::Value>(&s).ok())
        .and_then(|v| v.get("public").and_then(|p| p.as_array()).cloned())
        .map(|a| a.iter().filter_map(|x| x.as_str().map(String::from)).collect())
        .unwrap_or_default()
}

/// lead-seo -> seo; its workers are named worker-seo-<job>.
fn lead_short(lead: &str) -> &str {
    lead.strip_prefix("lead-").unwrap_or(lead)
}

fn workers_of<'a>(agents: &'a [String], lead: &str) -> Vec<&'a String> {
    let prefix = format!("worker-{}-", lead_short(lead));
    agents.iter().filter(|a| a.starts_with(&prefix)).collect()
}

/// A run log run-agent.ps1 wrote for this agent: <agent>-HHmm.json (maybe with a -2 suffix).
fn is_run_log(file: &str, agent: &str) -> bool {
    file.strip_prefix(agent)
        .and_then(|r| r.strip_prefix('-'))
        .map(|r| r.ends_with(".json") && r.chars().next().is_some_and(|c| c.is_ascii_digit()))
        .unwrap_or(false)
}

#[tauri::command]
fn team_overview(app: AppHandle, state: State<AppState>, days: Option<u32>) -> Result<Vec<LeadCard>, String> {
    let r = root(&app, &state);
    let t = r.join("ai-team");
    let agents = list_agents(&r);
    let paused = read_paused(&t);
    let public = public_agents(&t);
    let drafts = list_drafts(app.clone(), state.clone(), Some(30)).unwrap_or_default();
    let days = days.unwrap_or(7).clamp(1, 60) as i64;
    let today = chrono::Local::now().date_naive();
    let dates: Vec<String> = (0..days).map(|i| (today - chrono::Duration::days(i)).format("%Y-%m-%d").to_string()).collect();
    let mut reports_all: Vec<String> = fs::read_dir(t.join("outbox").join("reports"))
        .map(|rd| rd.filter_map(|e| e.ok()).map(|e| e.file_name().to_string_lossy().to_string()).collect())
        .unwrap_or_default();
    reports_all.sort_by(|a, b| b.cmp(a));
    let card = |name: &str| {
        let (description, model) = agent_front(&r, name);
        AgentCard {
            name: name.to_string(),
            description,
            model,
            public: public.iter().any(|p| p == name),
            paused: paused.iter().any(|p| p == name),
        }
    };
    let mut out = Vec::new();
    for lead in agents.iter().filter(|a| a.starts_with("lead-")) {
        let workers = workers_of(&agents, lead);
        let mut members: Vec<&str> = vec![lead.as_str()];
        members.extend(workers.iter().map(|w| w.as_str()));
        let mut runs = Vec::new();
        for date in &dates {
            let Ok(rd) = fs::read_dir(t.join("logs").join(date)) else { continue };
            for e in rd.filter_map(|e| e.ok()) {
                let file = e.file_name().to_string_lossy().to_string();
                if let Some(agent) = members.iter().find(|m| is_run_log(&file, m)) {
                    let size = e.metadata().map(|m| m.len()).unwrap_or(0);
                    runs.push(RunRef { date: date.clone(), name: file, agent: agent.to_string(), size });
                }
            }
        }
        runs.sort_by(|a, b| (&b.date, &b.name).cmp(&(&a.date, &a.name)));
        runs.truncate(20);
        let short = lead_short(lead);
        let reports: Vec<String> = reports_all
            .iter()
            .filter(|f| {
                let stem = f.trim_end_matches(".md");
                stem.ends_with(&format!("-{short}"))
                    || f.contains(&format!("-{short}-"))
                    || members.iter().any(|m| f.contains(m))
            })
            .take(12)
            .cloned()
            .collect();
        let mine = drafts.iter().filter(|d| members.contains(&d.agent.as_str()));
        let (mut pending, mut approved, mut rejected, mut in_zoho) = (0, 0, 0, 0);
        for d in mine {
            match d.status.as_str() {
                "Pending" => pending += 1,
                "Approved" => approved += 1,
                "Rejected" => rejected += 1,
                "InZoho" => in_zoho += 1,
                _ => {}
            }
        }
        out.push(LeadCard {
            lead: card(lead),
            workers: workers.iter().map(|w| card(w)).collect(),
            runs,
            reports,
            pending,
            approved,
            rejected,
            in_zoho,
        });
    }
    Ok(out)
}

/// Today's plan as sync-90d.ps1 saved it (ai-team\state\today-plan.json), or null before the first sync.
#[tauri::command]
fn today_plan(app: AppHandle, state: State<AppState>) -> Result<serde_json::Value, String> {
    let path = team(&app, &state).join("state").join("today-plan.json");
    let Ok(bytes) = fs::read(&path) else { return Ok(serde_json::Value::Null) };
    let text = String::from_utf8_lossy(&bytes);
    serde_json::from_str(text.trim_start_matches('\u{feff}')).map_err(|e| format!("today-plan.json is not valid: {e}"))
}


// ---------- Today at a glance (read only): team-notes DONE lines and runner.log failures for one day ----------

#[derive(Serialize, Default)]
struct GlanceDone {
    time: String,
    agent: String,
    engine: String,
    text: String,
    drafts: String,
}

#[derive(Serialize, Default)]
struct GlanceFail {
    time: String,
    text: String,
}

#[derive(Serialize, Default)]
struct Glance {
    date: String,
    done: Vec<GlanceDone>,
    failed: Vec<GlanceFail>,
}

/// One team-notes line: "- 2026-12-22 09:41 lead-seo [claude]: DONE: ... | drafts: ...".
fn parse_done_line(line: &str, date: &str) -> Option<GlanceDone> {
    let rest = line.strip_prefix("- ")?.strip_prefix(date)?.trim_start();
    let (time, rest) = rest.split_once(' ')?;
    let (agent, rest) = rest.split_once(' ')?;
    let rest = rest.strip_prefix('[')?;
    let (engine, rest) = rest.split_once("]: DONE: ")?;
    let (text, drafts) = match rest.split_once(" | drafts: ") {
        Some((t, d)) => (t, d),
        None => (rest, ""),
    };
    Some(GlanceDone { time: time.into(), agent: agent.into(), engine: engine.into(), text: text.into(), drafts: drafts.into() })
}

/// runner.log lines that mean something failed: "HH:MM:SS <agent> failed on every engine: ..." or "<script> failed: ...".
fn parse_fail_line(line: &str) -> Option<GlanceFail> {
    let (time, text) = line.split_once(' ')?;
    if !(text.contains("failed on every engine") || text.contains(".ps1 failed")) {
        return None;
    }
    Some(GlanceFail { time: time.chars().take(5).collect(), text: text.chars().take(300).collect() })
}

#[tauri::command]
fn day_glance(app: AppHandle, state: State<AppState>, date: Option<String>) -> Result<Glance, String> {
    let t = team(&app, &state);
    let date = date.unwrap_or_else(|| chrono::Local::now().format("%Y-%m-%d").to_string());
    if !valid_date(&date) {
        return Err("Bad date.".into());
    }
    let notes = fs::read(t.join("state").join("memory").join("team-notes.md")).unwrap_or_default();
    let notes = String::from_utf8_lossy(&notes);
    let done: Vec<GlanceDone> = notes.lines().filter_map(|l| parse_done_line(l.trim_end(), &date)).collect();
    let log = fs::read(t.join("logs").join(&date).join("runner.log")).unwrap_or_default();
    let log = String::from_utf8_lossy(&log);
    let failed: Vec<GlanceFail> = log.lines().filter_map(parse_fail_line).collect();
    Ok(Glance { date, done, failed })
}

// ---------- Command history (state\sessions\<id>.json, one file per chat-style session) ----------

fn session_id_ok(id: &str) -> bool {
    !id.is_empty() && id.len() <= 64 && id.chars().all(|c| c.is_ascii_alphanumeric() || c == '-')
}

fn sessions_dir(t: &Path) -> PathBuf {
    t.join("state").join("sessions")
}

#[derive(Serialize)]
struct SessionHead {
    id: String,
    title: String,
    created: String,
    updated: String,
    count: usize,
    running: bool,
}

#[tauri::command]
fn list_sessions(app: AppHandle, state: State<AppState>) -> Result<Vec<SessionHead>, String> {
    let dir = sessions_dir(&team(&app, &state));
    let Ok(rd) = fs::read_dir(&dir) else { return Ok(vec![]) };
    let mut out = vec![];
    for e in rd.filter_map(|e| e.ok()) {
        let name = e.file_name().to_string_lossy().to_string();
        let Some(id) = name.strip_suffix(".json") else { continue };
        if !session_id_ok(id) {
            continue;
        }
        let Ok(bytes) = fs::read(e.path()) else { continue };
        let Ok(v) = serde_json::from_slice::<serde_json::Value>(&bytes) else { continue };
        let items = v.get("items").and_then(|i| i.as_array());
        out.push(SessionHead {
            id: id.to_string(),
            title: jstr(&v, "title"),
            created: jstr(&v, "created"),
            updated: jstr(&v, "updated"),
            count: items.map(|i| i.len()).unwrap_or(0),
            running: items
                .map(|i| i.iter().any(|x| matches!(x.get("status").and_then(|s| s.as_str()), Some("running") | Some("queued"))))
                .unwrap_or(false),
        });
    }
    out.sort_by(|a, b| b.updated.cmp(&a.updated));
    out.truncate(300);
    Ok(out)
}

#[tauri::command]
fn load_session(app: AppHandle, state: State<AppState>, id: String) -> Result<serde_json::Value, String> {
    if !session_id_ok(&id) {
        return Err("Bad session id.".into());
    }
    let path = sessions_dir(&team(&app, &state)).join(format!("{id}.json"));
    let bytes = fs::read(&path).map_err(|e| format!("Session not found: {e}"))?;
    serde_json::from_slice(&bytes).map_err(|e| format!("Session file is not valid: {e}"))
}

#[tauri::command]
fn save_session(app: AppHandle, state: State<AppState>, id: String, data: serde_json::Value) -> Result<(), String> {
    if !session_id_ok(&id) || !data.is_object() {
        return Err("Bad session.".into());
    }
    let text = serde_json::to_string(&data).map_err(|e| e.to_string())?;
    if text.len() > 3_000_000 {
        return Err("This session is too long to save. Start a new session.".into());
    }
    let dir = sessions_dir(&team(&app, &state));
    fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    let tmp = dir.join(format!("{id}.json.tmp"));
    fs::write(&tmp, text).map_err(|e| e.to_string())?;
    fs::rename(&tmp, dir.join(format!("{id}.json"))).map_err(|e| e.to_string())
}

#[tauri::command]
fn delete_session(app: AppHandle, state: State<AppState>, id: String) -> Result<(), String> {
    if !session_id_ok(&id) {
        return Err("Bad session id.".into());
    }
    let path = sessions_dir(&team(&app, &state)).join(format!("{id}.json"));
    if path.exists() {
        fs::remove_file(&path).map_err(|e| e.to_string())?;
    }
    Ok(())
}

/// Sends ONE email draft from Zoho. Only the per-draft "Approve & send via Zoho" button calls this, after
/// Mosharaf confirms; agents, plans and schedules have no way to reach it. zoho-send-one.ps1 checks the recipient,
/// the suppression list, that it was not sent or put in Zoho Drafts before, and the daily cap.
#[tauri::command]
fn send_draft_now(app: AppHandle, state: State<AppState>, date: String, file: String) -> Result<u64, String> {
    if !valid_date(&date) || !safe_name(&file) || !file.ends_with(".json") {
        return Err("Bad draft reference.".into());
    }
    let t = team(&app, &state);
    let text = fs::read_to_string(t.join("outbox").join("drafts").join(&date).join(&file)).map_err(|e| format!("Draft not found: {e}"))?;
    let v: serde_json::Value = serde_json::from_str(text.trim_start_matches('\u{feff}')).map_err(|e| format!("Draft is not valid JSON: {e}"))?;
    if !is_mail_draft(&jstr(&v, "kind"), &jstr(&v, "to"), &str_list(&v, "risk_flags")) {
        return Err("Only email drafts (and job applications the job takes by email) can be sent from here.".into());
    }
    let gate = draft_blockers(&t, &v);
    if !gate.is_empty() {
        return Err(format!("Not sent: {}.", gate.iter().map(|(_, n)| n.as_str()).collect::<Vec<_>>().join("; ")));
    }
    let to = jstr(&v, "to");
    let label = format!("Send via Zoho to {to}: {}", jstr(&v, "subject"));
    start(app, &state, "zoho-send-one", vec!["-Date".into(), date, "-File".into(), file], label, None)
}

// ---------- Engines / Models list (config\engine-chain.json, git-ignored; keys stay in .env) ----------

const ENGINE_TYPES: &[&str] = &["claude-login", "antigravity-login", "gemini-key", "openai-compatible"];

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
struct EngineEntry {
    id: String,
    #[serde(rename = "type")]
    kind: String,
    #[serde(default = "yes")]
    on: bool,
    /// Private and client work may use this engine. Off for every free or unknown engine.
    #[serde(default)]
    private_ok: bool,
    #[serde(default)]
    base_url: String,
    #[serde(default)]
    key_env: String,
    #[serde(default)]
    model: String,
    /// Runs a day on this engine (0 = no cap).
    #[serde(default)]
    daily_cap: u32,
    /// Tokens a day on this engine (0 = no budget). The runner moves on at 90% of it.
    #[serde(default)]
    token_cap: u64,
    /// Agents that try this engine first (for example lead-seo); the rest of the list stays as fallback.
    #[serde(default)]
    prefer_for: Vec<String>,
}
fn yes() -> bool {
    true
}

#[derive(Serialize)]
struct EngineView {
    #[serde(flatten)]
    e: EngineEntry,
    key_set: bool,
    tools: bool,
    runs_today: u32,
    tokens_today: u64,
    resting_until: String,
}

fn engine_entry_ok(e: &EngineEntry) -> Result<(), String> {
    if !(1..=32).contains(&e.id.len()) || !e.id.chars().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-') {
        return Err(format!("Engine name '{}': use 1-32 lowercase letters, digits or -.", e.id));
    }
    if !ENGINE_TYPES.contains(&e.kind.as_str()) {
        return Err(format!("Unknown engine type: {}", e.kind));
    }
    if !e.key_env.is_empty()
        && !(e.key_env.len() <= 40
            && e.key_env.chars().next().is_some_and(|c| c.is_ascii_uppercase())
            && e.key_env.chars().all(|c| c.is_ascii_uppercase() || c.is_ascii_digit() || c == '_'))
    {
        return Err(format!("Key variable '{}': use the .env name, like OPENROUTER_API_KEY.", e.key_env));
    }
    if e.kind == "openai-compatible" {
        if !(e.base_url.starts_with("https://") || e.base_url.starts_with("http://127.0.0.1") || e.base_url.starts_with("http://localhost")) {
            return Err("Base URL must start with https:// (or http://127.0.0.1 / http://localhost for a local router).".into());
        }
        if e.model.is_empty() || e.model.len() > 120 || e.model.chars().any(|c| c.is_control() || c == '"') {
            return Err("Give the model name the service uses.".into());
        }
    }
    if e.prefer_for.len() > 20
        || e.prefer_for.iter().any(|a| !(a.starts_with("lead-") || a.starts_with("worker-")) || a.len() > 40 || !a.chars().all(|c| c.is_ascii_lowercase() || c == '-'))
    {
        return Err("Prefer for: list agent names such as lead-seo, lead-marketing.".into());
    }
        if e.kind == "gemini-key" && e.key_env.is_empty() {
        return Err("A Gemini key engine needs the .env variable that holds the key.".into());
    }
    Ok(())
}

fn default_chain(t: &Path) -> Vec<EngineEntry> {
    let mut v = vec![EngineEntry { id: "claude".into(), kind: "claude-login".into(), on: true, private_ok: true, base_url: String::new(), key_env: String::new(), model: String::new(), daily_cap: 0, token_cap: 0, prefer_for: vec![] }];
    if env_has_value(t, "OMNIROUTE_BASE_URL").1 {
        v.push(EngineEntry { id: "freellmapi".into(), kind: "openai-compatible".into(), on: true, private_ok: false, base_url: "http://127.0.0.1:31415/v1".into(), key_env: "OMNIROUTE_TOKEN".into(), model: "auto".into(), daily_cap: 0, token_cap: 0, prefer_for: vec![] });
    }
    v.push(EngineEntry { id: "antigravity".into(), kind: "antigravity-login".into(), on: read_engines(t).gemini_auth == "google_login", private_ok: false, base_url: String::new(), key_env: String::new(), model: String::new(), daily_cap: 0, token_cap: 0, prefer_for: vec![] });
    v.push(EngineEntry { id: "gemini1".into(), kind: "gemini-key".into(), on: env_has_value(t, "GEMINI_API_KEY").1, private_ok: false, base_url: String::new(), key_env: "GEMINI_API_KEY".into(), model: String::new(), daily_cap: 0, token_cap: 0, prefer_for: vec![] });
    v
}

fn read_chain(t: &Path) -> (Vec<EngineEntry>, bool) {
    match fs::read_to_string(t.join("config").join("engine-chain.json")) {
        Ok(s) => match serde_json::from_str::<Vec<EngineEntry>>(s.trim_start_matches('\u{feff}')) {
            Ok(v) => (v.into_iter().filter(|e| engine_entry_ok(e).is_ok()).collect(), true),
            Err(_) => (default_chain(t), false),
        },
        Err(_) => (default_chain(t), false),
    }
}

fn json_file(p: &Path) -> serde_json::Value {
    fs::read(p).ok().and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or(serde_json::Value::Null)
}

/// The engine list as the runner will use it, with key set / missing, today's runs and any rest after failures.
#[tauri::command]
fn get_engine_chain(app: AppHandle, state: State<AppState>) -> Result<serde_json::Value, String> {
    let t = team(&app, &state);
    let (chain, saved) = read_chain(&t);
    let usage = json_file(&t.join("state").join(format!("engine-usage-{}.json", today())));
    let health = json_file(&t.join("state").join("engine-health.json"));
    let views: Vec<EngineView> = chain
        .into_iter()
        .map(|e| EngineView {
            key_set: e.key_env.is_empty() || env_has_value(&t, &e.key_env).1,
            tools: e.kind == "claude-login",
            runs_today: usage.get(&e.id).and_then(|v| v.as_u64()).unwrap_or(0) as u32,
            tokens_today: usage.get(format!("{}@tokens", e.id)).and_then(|v| v.as_u64()).unwrap_or(0),
            resting_until: health.get(&e.id).map(|h| jstr(h, "until")).unwrap_or_default(),
            e,
        })
        .collect();
    Ok(serde_json::json!({ "saved": saved, "engines": views, "claude_cli": claude_cli_found() }))
}

#[tauri::command]
fn set_engine_chain(app: AppHandle, state: State<AppState>, engines: Vec<EngineEntry>) -> Result<(), String> {
    if engines.is_empty() || engines.len() > 20 {
        return Err("Keep 1 to 20 engines.".into());
    }
    let mut seen = std::collections::HashSet::new();
    for e in &engines {
        engine_entry_ok(e)?;
        if !seen.insert(e.id.clone()) {
            return Err(format!("Two engines are named {}.", e.id));
        }
    }
    let t = team(&app, &state);
    let text = serde_json::to_string_pretty(&engines).map_err(|e| e.to_string())?;
    fs::write(t.join("config").join("engine-chain.json"), text).map_err(|e| e.to_string())
}

/// One tiny call to check an engine is up (engine-test.ps1). Never sends private data.
#[tauri::command]
fn test_engine(app: AppHandle, state: State<AppState>, id: String) -> Result<u64, String> {
    let t = team(&app, &state);
    if !read_chain(&t).0.iter().any(|e| e.id == id) {
        return Err(format!("Unknown engine: {id}. Save the list first."));
    }
    start(app, &state, "engine-test", vec!["-Id".into(), id.clone()], format!("Test engine {id}"), None)
}

/// Claude Code CLI on PATH (the claude.ai Pro/Max login works only through it).
fn claude_cli_found() -> bool {
    let Some(path) = std::env::var_os("PATH") else { return false };
    let mut dirs: Vec<PathBuf> = std::env::split_paths(&path).collect();
    if let Some(appdata) = std::env::var_os("APPDATA") {
        dirs.push(PathBuf::from(appdata).join("npm"));
    }
    if let Some(home) = std::env::var_os("USERPROFILE").or_else(|| std::env::var_os("HOME")) {
        dirs.push(PathBuf::from(&home).join(".local").join("bin"));
    }
    dirs.iter().any(|d| ["claude", "claude.cmd", "claude.exe"].iter().any(|n| d.join(n).is_file()))
}

/// A target from config\targets.json, without any secret (the file holds only env variable names).
#[derive(Serialize, Clone)]
struct TargetInfo {
    id: String,
    name: String,
    kind: String,
    adapter: String,
    site_url: String,
    privacy: String,
    mode: String,
    allow: Vec<String>,
    paused: bool,
    key_set: bool,
    posts: Option<u64>,
    snapshot_at: String,
    /// own or client (from onboarding), and which lead does what there.
    owner: String,
    leads: serde_json::Value,
    /// Website plans that run for this site (website_new_post, website_refresh), as run-plan.ps1 reads them.
    schedule: Vec<String>,
}

fn target_id_ok(id: &str) -> bool {
    !id.is_empty() && id.len() <= 41 && id.chars().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-') && !id.starts_with('-')
}

fn list_targets_in(t: &Path) -> Vec<TargetInfo> {
    let Ok(bytes) = fs::read(t.join("config").join("targets.json")) else { return vec![] };
    let text = String::from_utf8_lossy(&bytes);
    let Ok(v) = serde_json::from_str::<serde_json::Value>(text.trim_start_matches('\u{feff}')) else { return vec![] };
    let Some(obj) = v.as_object() else { return vec![] };
    let mut out = vec![];
    for (id, cfg) in obj {
        if id.starts_with('_') || !target_id_ok(id) || !cfg.is_object() {
            continue;
        }
        let key_env = jstr(cfg, "key_env");
        let key_set = !key_env.is_empty() && env_has_value(t, &key_env).1;
        let snap = t.join("state").join("targets").join(id).join("snapshot").join("posts.json");
        let (posts, snapshot_at) = fs::read(&snap)
            .ok()
            .and_then(|b| serde_json::from_str::<serde_json::Value>(String::from_utf8_lossy(&b).trim_start_matches('\u{feff}')).ok())
            .map(|s| (s.get("count").and_then(|c| c.as_u64()), jstr(&s, "read_at")))
            .unwrap_or((None, String::new()));
        out.push(TargetInfo {
            id: id.clone(),
            name: jstr(cfg, "name"),
            kind: jstr(cfg, "type"),
            adapter: jstr(cfg, "adapter"),
            site_url: jstr(cfg, "site_url"),
            privacy: jstr(cfg, "privacy"),
            mode: if jstr(cfg, "mode") == "live" { "live".into() } else { "dry-run".into() },
            // "publish" only on the site's own agent API, and only when you turned it on in the app (set_target_publish).
            allow: cfg
                .get("allow")
                .and_then(|a| a.as_array())
                .map(|a| a.iter().filter_map(|x| x.as_str())
                    .filter(|x| ["read", "draft", "revise"].contains(x) || (*x == "publish" && ["agent-api", "wordpress"].contains(&jstr(cfg, "adapter").as_str())))
                    .map(|x| x.to_string()).collect())
                .unwrap_or_default(),
            paused: cfg.get("paused").and_then(|p| p.as_bool()).unwrap_or(false),
            key_set,
            posts,
            snapshot_at,
            owner: jstr(cfg, "owner"),
            leads: cfg.get("leads").cloned().filter(|x| x.is_object()).unwrap_or_else(|| serde_json::json!({})),
            schedule: target_schedule(cfg),
        });
    }
    out
}

/// Targets for the Command box and the Targets card (read only; edit config\targets.json to change them).
#[tauri::command]
fn list_targets(app: AppHandle, state: State<AppState>) -> Result<Vec<TargetInfo>, String> {
    Ok(list_targets_in(&team(&app, &state)))
}

/// One report from ai-team\outbox\reports (read-only).
#[tauri::command]
fn read_report(app: AppHandle, state: State<AppState>, name: String) -> Result<String, String> {
    if !safe_name(&name) {
        return Err("Bad report name.".into());
    }
    let path = team(&app, &state).join("outbox").join("reports").join(&name);
    let bytes = fs::read(&path).map_err(|e| e.to_string())?;
    let text = String::from_utf8_lossy(&bytes).trim_start_matches('\u{feff}').to_string();
    const MAX: usize = 200_000;
    if text.len() > MAX {
        let mut cut = MAX;
        while !text.is_char_boundary(cut) {
            cut -= 1;
        }
        return Ok(format!("{}\n... (cut, open the file for the rest)", &text[..cut]));
    }
    Ok(text)
}

// ---------- attachments ----------

/// Files you attach on the Command tab are copied here (git-ignored), one folder per day.
const ATTACH_DIR: &str = "ai-team/inbox/attachments";
const MAX_ATTACH_BYTES: usize = 25 * 1024 * 1024;
const ATTACH_EXT: &[&str] = &[
    "pdf", "xlsx", "xls", "csv", "txt", "md", "json", "docx", "doc", "png", "jpg", "jpeg", "gif", "webp",
];
const MAX_LINKS: usize = 10;

#[derive(Serialize)]
struct SavedAttachment {
    /// The copy of your file, as a path from the automation folder (ai-team/inbox/attachments/...).
    path: String,
    /// Text copies made from Excel or Word files, which agents read instead.
    extra: Vec<String>,
    note: Option<String>,
}

/// "My Report (final).PDF" -> ("My-Report-final-", "pdf"). Keeps it a plain one-part file name.
fn attachment_name(name: &str) -> Option<(String, String)> {
    let base = name.rsplit(['/', '\\']).next().unwrap_or("").trim();
    let (stem, ext) = base.rsplit_once('.')?;
    let ext = ext.to_ascii_lowercase();
    if !ATTACH_EXT.contains(&ext.as_str()) {
        return None;
    }
    let mut stem: String = stem
        .chars()
        .map(|c| if c.is_ascii_alphanumeric() || c == '-' || c == '_' { c } else { '-' })
        .collect();
    stem.truncate(60);
    let stem = stem.trim_matches('-').to_string();
    Some((if stem.is_empty() { "file".into() } else { stem }, ext))
}

/// A path the app saved: ai-team/inbox/attachments/<date>/<file>, nothing else.
fn attachment_ok(root: &Path, rel: &str) -> bool {
    let Some(rest) = rel.strip_prefix(ATTACH_DIR).and_then(|r| r.strip_prefix('/')) else {
        return false;
    };
    let mut parts = rest.split('/');
    let (Some(date), Some(file), None) = (parts.next(), parts.next(), parts.next()) else {
        return false;
    };
    valid_date(date) && safe_name(file) && root.join(ATTACH_DIR).join(date).join(file).is_file()
}

fn link_ok(s: &str) -> bool {
    (s.starts_with("https://") || s.starts_with("http://"))
        && s.len() <= 500
        && !s.chars().any(|c| c.is_whitespace() || c.is_control() || c == '"' || c == '\'' || c == '`')
}

/// Shown to the agent as part of the task.
fn attachment_text(files: &[String], links: &[String]) -> String {
    let mut s = String::new();
    if !files.is_empty() {
        let shown: Vec<String> =
            files.iter().map(|f| if cfg!(windows) { f.replace('/', "\\") } else { f.clone() }).collect();
        s.push_str(" Attached files (open each with the Read tool and use them): ");
        s.push_str(&shown.join(", "));
        s.push('.');
    }
    if !links.is_empty() {
        s.push_str(" Links to read: ");
        s.push_str(&links.join(" "));
        s.push('.');
    }
    s
}

/// Saves one attached or pasted file into ai-team\inbox\attachments\<today>\. Excel and Word files also
/// get text copies (scripts\attachment-to-text.ps1) so the agent can read them.
#[tauri::command]
async fn save_attachment(app: AppHandle, state: State<'_, AppState>, name: String, data: String) -> Result<SavedAttachment, String> {
    let r = root(&app, &state);
    if !looks_like_repo(&r) {
        return Err("The automation folder is not set. Open Settings and pick it.".into());
    }
    let (stem, ext) = attachment_name(&name)
        .ok_or("This file type can't be attached. Use PDF, Excel, Word, CSV, text or a picture.")?;
    if data.len() > MAX_ATTACH_BYTES / 3 * 4 + 16 {
        return Err("The file is over 25 MB.".into());
    }
    let bytes = b64_decode(&data)?;
    if bytes.is_empty() {
        return Err("The file is empty.".into());
    }
    tauri::async_runtime::spawn_blocking(move || {
        let date = today();
        let dir = r.join(ATTACH_DIR).join(&date);
        fs::create_dir_all(&dir).map_err(|e| format!("Could not save the file: {e}"))?;
        let stamp = chrono::Local::now().format("%H%M%S").to_string();
        let mut file = format!("{stamp}-{stem}.{ext}");
        let mut n = 2;
        while dir.join(&file).exists() {
            file = format!("{stamp}-{stem}-{n}.{ext}");
            n += 1;
        }
        let full = dir.join(&file);
        fs::write(&full, &bytes).map_err(|e| format!("Could not save the file: {e}"))?;
        let rel = |f: &str| format!("{ATTACH_DIR}/{date}/{f}");
        let mut extra = Vec::new();
        let mut note = None;
        if ["xlsx", "xls", "docx", "doc"].contains(&ext.as_str()) {
            let args = vec!["-Path".to_string(), full.to_string_lossy().to_string()];
            match powershell(&r, "attachment-to-text", &args).output() {
                Ok(out) => {
                    for line in String::from_utf8_lossy(&out.stdout).lines() {
                        if let Some(p) = line.trim().strip_prefix("OUT: ") {
                            if let Some(f) = Path::new(p.trim()).file_name() {
                                let f = f.to_string_lossy().to_string();
                                if safe_name(&f) && dir.join(&f).is_file() {
                                    extra.push(rel(&f));
                                }
                            }
                        } else if let Some(n) = line.trim().strip_prefix("NOTE: ") {
                            note = Some(n.to_string());
                        }
                    }
                    if !out.status.success() {
                        let err = String::from_utf8_lossy(&out.stderr).trim().chars().take(300).collect::<String>();
                        note = Some(if err.is_empty() { "Could not turn it into text.".into() } else { err });
                    }
                }
                Err(e) => note = Some(format!("Could not turn it into text: {e}")),
            }
        }
        Ok(SavedAttachment { path: rel(&file), extra, note })
    })
    .await
    .map_err(|e| format!("Saving stopped: {e}"))?
}

// ---------- voice ----------

/// Biggest recording the app accepts (Groq's limit is 25 MB; a minute of speech is about 0.5 MB).
const MAX_VOICE_BYTES: usize = 20 * 1024 * 1024;

fn voice_ready(team: &Path) -> bool {
    env_has_value(team, "OMNIROUTE_BASE_URL").1 || env_has_value(team, "GROQ_API_KEY").1
}

/// "audio/webm;codecs=opus" -> ("audio/webm", "webm"). Only the types MediaRecorder makes.
fn voice_type(mime: &str) -> Option<(&'static str, &'static str)> {
    match mime.split(';').next().unwrap_or("").trim().to_ascii_lowercase().as_str() {
        "audio/webm" | "video/webm" => Some(("audio/webm", "webm")),
        "audio/ogg" => Some(("audio/ogg", "ogg")),
        "audio/mp4" | "audio/m4a" | "audio/x-m4a" => Some(("audio/mp4", "m4a")),
        "audio/wav" | "audio/x-wav" | "audio/wave" => Some(("audio/wav", "wav")),
        _ => None,
    }
}

/// The images list of a draft, cleaned for the UI (at most 4, text fields cut, file only as <date>/<name>.<ext>).
fn draft_images(v: &serde_json::Value) -> Vec<serde_json::Value> {
    v.get("images").and_then(|a| a.as_array()).map(|a| a.iter().take(4).filter_map(|x| {
        let cut = |k: &str, n: usize| jstr(x, k).chars().take(n).collect::<String>();
        let prompt = cut("prompt", 1500);
        let file = jstr(x, "file");
        if prompt.is_empty() && file.is_empty() { return None; }
        Some(serde_json::json!({ "prompt": prompt, "file_name": cut("file_name", 80), "alt": cut("alt", 200), "title": cut("title", 120),
            "placement": cut("placement", 20), "aspect": cut("aspect", 8), "file": if image_rel_ok(&file) { file } else { String::new() } }))
    }).collect()).unwrap_or_default()
}

/// The video part of a video_script draft for the card (Null for every other kind).
fn draft_video(v: &serde_json::Value) -> serde_json::Value {
    if jstr(v, "kind") != "video_script" {
        return serde_json::Value::Null;
    }
    let scenes = v.get("scenes").and_then(|s| s.as_array()).cloned().unwrap_or_default();
    let seconds: u64 = scenes.iter().map(|s| s.get("seconds").and_then(|x| x.as_u64()).unwrap_or(30)).sum();
    let yt = v.get("youtube").cloned().unwrap_or(serde_json::Value::Null);
    let id = jstr(v, "video_id");
    serde_json::json!({
        "series": jstr(v, "series").chars().take(40).collect::<String>(),
        "episode": v.get("episode").cloned().unwrap_or(serde_json::Value::Null),
        "scenes": scenes.len(), "seconds": seconds,
        "format": jstr(v, "format"), "source": jstr(v, "source").chars().take(200).collect::<String>(),
        "tags": str_list(&yt, "tags").into_iter().take(20).collect::<Vec<_>>(),
        "description": jstr(&yt, "description").chars().take(5000).collect::<String>(),
        "voiceover": jstr(v, "voiceover").chars().take(20000).collect::<String>(),
        "thumbnail_text": jstr(v, "thumbnail_text").chars().take(60).collect::<String>(),
        "folder": video_folder_rel(&jstr(v, "video_folder")).unwrap_or_default(),
        "video_url": if !id.is_empty() && id.chars().all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_') { format!("https://youtu.be/{id}") } else { String::new() },
        "fb_video": !jstr(v, "fb_video_id").is_empty(),
    })
}

/// outbox\video\<date>-<slug> as written by video-pack.ps1, or None.
fn video_folder_rel(f: &str) -> Option<String> {
    let rest = f.strip_prefix("outbox\\video\\").or_else(|| f.strip_prefix("outbox/video/"))?;
    let ok = rest.len() > 11 && rest.len() <= 70 && valid_date(&rest[..10]) && rest[10..].starts_with('-')
        && rest.chars().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-');
    if ok { Some(rest.to_string()) } else { None }
}

fn video_dir(t: &Path, date: &str, file: &str) -> Result<PathBuf, String> {
    if !valid_date(date) || !safe_name(file) || !file.ends_with(".json") {
        return Err("Bad draft reference.".into());
    }
    let v = read_json_bom(&t.join("outbox").join("drafts").join(date).join(file));
    let rel = video_folder_rel(&jstr(&v, "video_folder")).ok_or("No video folder yet: approve the script (or press Make video pack) first.")?;
    Ok(t.join("outbox").join("video").join(rel))
}

/// What is in a video's folder: the pack files, the voiceover and the finished video.
#[tauri::command]
fn video_status(app: AppHandle, state: State<AppState>, date: String, file: String) -> Result<serde_json::Value, String> {
    let dir = video_dir(&team(&app, &state), &date, &file)?;
    let mut names: Vec<String> = fs::read_dir(&dir).map(|r| r.filter_map(|e| e.ok()).map(|e| e.file_name().to_string_lossy().to_string()).collect()).unwrap_or_default();
    names.sort();
    let video = names.iter().find(|n| n.as_str() == "video.mp4").or_else(|| names.iter().find(|n| n.ends_with(".mp4") || n.ends_with(".mov"))).cloned().unwrap_or_default();
    Ok(serde_json::json!({ "folder": dir.to_string_lossy(), "files": names, "voiceover": names.iter().any(|n| n == "voiceover.mp3"), "video": video }))
}

#[tauri::command]
fn make_video_pack(app: AppHandle, state: State<AppState>, date: String, file: String) -> Result<u64, String> {
    if !valid_date(&date) || !safe_name(&file) || !file.ends_with(".json") {
        return Err("Bad draft reference.".into());
    }
    start(app, &state, "video-pack", vec!["-Date".into(), date, "-File".into(), file.clone()], format!("Video pack for {file}"), None)
}

/// ElevenLabs voiceover for one video (elevenlabs-tts.ps1); you press it, so it is your call to spend credits.
#[tauri::command]
fn make_voiceover(app: AppHandle, state: State<AppState>, date: String, file: String) -> Result<u64, String> {
    let t = team(&app, &state);
    let dir = video_dir(&t, &date, &file)?;
    if !env_has_value(&t, "ELEVENLABS_API_KEY").1 || !env_has_value(&t, "ELEVENLABS_VOICE_ID").1 {
        return Err("Set ELEVENLABS_API_KEY and ELEVENLABS_VOICE_ID in Settings > Keys first.".into());
    }
    start(app, &state, "elevenlabs-tts", vec!["-Folder".into(), dir.to_string_lossy().to_string()], format!("Voiceover for {file}"), None)
}

/// Uploads the finished video of an APPROVED script (video-upload.ps1). Your press is the go-ahead for this upload.
#[tauri::command]
fn upload_video(app: AppHandle, state: State<AppState>, date: String, file: String) -> Result<u64, String> {
    let t = team(&app, &state);
    let _ = video_dir(&t, &date, &file)?;
    start(app, &state, "video-upload", vec!["-Date".into(), date, "-File".into(), file.clone()], format!("Upload video {file}"), None)
}

#[tauri::command]
fn open_video_folder(app: AppHandle, state: State<AppState>, date: String, file: String) -> Result<String, String> {
    let dir = video_dir(&team(&app, &state), &date, &file)?;
    fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    #[cfg(windows)]
    { let _ = std::process::Command::new("explorer.exe").arg(&dir).spawn(); }
    Ok(dir.to_string_lossy().to_string())
}

/// outbox\images file reference: <yyyy-mm-dd>/<lower-case-name>.png|jpg|webp.
fn image_rel_ok(f: &str) -> bool {
    let Some((d, n)) = f.split_once('/') else { return false };
    valid_date(d) && !n.is_empty() && n.len() <= 90 && n.chars().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-' || c == '.')
        && !n.starts_with('.') && !n.contains("..") && [".png", ".jpg", ".webp"].iter().any(|e| n.ends_with(e))
}

/// Plain base64 encoder (standard alphabet with padding).
fn b64_encode(b: &[u8]) -> String {
    const A: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut s = String::with_capacity(b.len().div_ceil(3) * 4);
    for c in b.chunks(3) {
        let n = (c[0] as u32) << 16 | (*c.get(1).unwrap_or(&0) as u32) << 8 | *c.get(2).unwrap_or(&0) as u32;
        for i in 0..4 {
            if i <= c.len() { s.push(A[(n >> (18 - 6 * i) & 63) as usize] as char) } else { s.push('=') }
        }
    }
    s
}

/// Your own instruction for a draft's images (one line, at most 300 characters). Empty clears it.
#[tauri::command]
fn set_draft_image_note(app: AppHandle, state: State<AppState>, date: String, file: String, note: String) -> Result<(), String> {
    if !valid_date(&date) || !safe_name(&file) || !file.ends_with(".json") {
        return Err("Bad draft reference.".into());
    }
    let note: String = note.chars().map(|c| if c.is_control() { ' ' } else { c }).collect::<String>().trim().chars().take(300).collect();
    let t = team(&app, &state);
    let p = t.join("outbox").join("drafts").join(&date).join(&file);
    let mut v = read_json_bom(&p);
    let o = v.as_object_mut().ok_or("Draft not found.")?;
    o.insert("image_note".into(), serde_json::Value::String(note));
    // A new instruction makes new images: the old files stay in the folder, the draft asks again.
    if let Some(a) = o.get_mut("images").and_then(|a| a.as_array_mut()) {
        for im in a.iter_mut() {
            if let Some(m) = im.as_object_mut() { m.remove("file"); }
        }
    }
    write_json_atomic(&p, &v)
}

/// Makes the images of one draft now (image-render.ps1), so you can look before you approve.
#[tauri::command]
fn make_draft_images(app: AppHandle, state: State<AppState>, date: String, file: String) -> Result<u64, String> {
    if !valid_date(&date) || !safe_name(&file) || !file.ends_with(".json") {
        return Err("Bad draft reference.".into());
    }
    start(app, &state, "image-render", vec!["-Date".into(), date, "-File".into(), file.clone()], format!("Images for {file}"), None)
}

/// One made image as a data URL for the draft card (at most 8 MB).
#[tauri::command]
fn image_preview(app: AppHandle, state: State<AppState>, file: String) -> Result<String, String> {
    if !image_rel_ok(&file) {
        return Err("Bad image reference.".into());
    }
    let p = team(&app, &state).join("outbox").join("images").join(file.replace('/', std::path::MAIN_SEPARATOR_STR));
    let b = fs::read(&p).map_err(|_| "The image is not in outbox\\images any more.".to_string())?;
    if b.len() > 8 * 1024 * 1024 {
        return Err("The image is too large to preview.".into());
    }
    let mime = if file.ends_with(".jpg") { "image/jpeg" } else if file.ends_with(".webp") { "image/webp" } else { "image/png" };
    Ok(format!("data:{mime};base64,{}", b64_encode(&b)))
}

/// Opens outbox\images\<date> (with IMAGES.md, which says which file goes where) in Explorer.
#[tauri::command]
fn open_images_folder(app: AppHandle, state: State<AppState>, date: String) -> Result<String, String> {
    if !valid_date(&date) {
        return Err("Bad date.".into());
    }
    let dir = team(&app, &state).join("outbox").join("images").join(&date);
    fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    #[cfg(windows)]
    { let _ = std::process::Command::new("explorer.exe").arg(&dir).spawn(); }
    Ok(dir.to_string_lossy().to_string())
}

/// Plain base64 decoder (standard alphabet, padding optional, whitespace skipped), so no extra crate.
fn b64_decode(s: &str) -> Result<Vec<u8>, String> {
    fn val(c: u8) -> Option<u32> {
        match c {
            b'A'..=b'Z' => Some((c - b'A') as u32),
            b'a'..=b'z' => Some((c - b'a' + 26) as u32),
            b'0'..=b'9' => Some((c - b'0' + 52) as u32),
            b'+' => Some(62),
            b'/' => Some(63),
            _ => None,
        }
    }
    let mut out = Vec::with_capacity(s.len() * 3 / 4);
    let (mut acc, mut bits) = (0u32, 0u32);
    let mut pad = false;
    for &c in s.as_bytes() {
        if c.is_ascii_whitespace() {
            continue;
        }
        if c == b'=' {
            pad = true;
            continue;
        }
        if pad {
            return Err("Bad audio data (text after padding).".into());
        }
        let v = val(c).ok_or("Bad audio data (not base64).")?;
        acc = (acc << 6) | v;
        bits += 6;
        if bits >= 8 {
            bits -= 8;
            out.push((acc >> bits) as u8);
            acc &= (1 << bits) - 1;
        }
    }
    Ok(out)
}

#[derive(Serialize)]
struct VoiceText {
    text: String,
    engine: String,
}

/// Turns one recording into text. Runs scripts\transcribe.ps1, which reads the keys from config\.env,
/// sends the audio to FreeLLMAPI or Groq (Whisper) and writes the text to a temp file.
/// The text only goes into the task box; nothing runs until you press Run agent.
#[tauri::command]
async fn transcribe_voice(
    app: AppHandle,
    state: State<'_, AppState>,
    audio: String,
    mime: String,
    language: String,
) -> Result<VoiceText, String> {
    let r = root(&app, &state);
    if !looks_like_repo(&r) {
        return Err("The automation folder is not set. Open Settings and pick it.".into());
    }
    if !["auto", "bn", "en", "to-en"].contains(&language.as_str()) {
        return Err("Unknown voice language.".into());
    }
    let (mime, ext) = voice_type(&mime).ok_or("This recording type is not supported.")?;
    if audio.len() > MAX_VOICE_BYTES / 3 * 4 + 16 {
        return Err("The recording is too long. Keep it under a few minutes.".into());
    }
    let bytes = b64_decode(&audio)?;
    if bytes.len() < 800 {
        return Err("The recording is empty. Check the microphone and try again.".into());
    }
    tauri::async_runtime::spawn_blocking(move || {
        let dir = std::env::temp_dir().join("WebtrickerAI-voice");
        fs::create_dir_all(&dir).map_err(|e| format!("Could not save the recording: {e}"))?;
        let stem = format!("voice-{}-{}", std::process::id(), next_id());
        let audio_path = dir.join(format!("{stem}.{ext}"));
        let text_path = dir.join(format!("{stem}.txt"));
        fs::write(&audio_path, &bytes).map_err(|e| format!("Could not save the recording: {e}"))?;
        let args = vec![
            "-AudioFile".to_string(),
            audio_path.to_string_lossy().to_string(),
            "-OutFile".to_string(),
            text_path.to_string_lossy().to_string(),
            "-Language".to_string(),
            language,
            "-Mime".to_string(),
            mime.to_string(),
        ];
        let result = powershell(&r, "transcribe", &args).output();
        let text = fs::read(&text_path).ok();
        // The recording and its text are not kept.
        let _ = fs::remove_file(&audio_path);
        let _ = fs::remove_file(&text_path);
        let out = result.map_err(|e| format!("Could not start PowerShell: {e}"))?;
        if !out.status.success() {
            let err = String::from_utf8_lossy(&out.stderr);
            let msg: Vec<&str> = err.lines().map(str::trim).filter(|l| !l.is_empty()).collect();
            let msg: String = msg.join(" ").chars().take(500).collect();
            return Err(if msg.is_empty() { "Speech to text failed. See today's voice.log in Logs.".into() } else { msg });
        }
        let engine = String::from_utf8_lossy(&out.stdout)
            .lines()
            .find_map(|l| l.trim().strip_prefix("ENGINE: ").map(|s| s.trim().to_string()))
            .unwrap_or_else(|| "Whisper".into());
        let text = text
            .map(|b| String::from_utf8_lossy(&b).trim_start_matches('\u{feff}').trim().to_string())
            .unwrap_or_default();
        if text.is_empty() {
            return Err("It heard no words. Speak a little closer to the mic and try again.".into());
        }
        Ok(VoiceText { text, engine })
    })
    .await
    .map_err(|e| format!("Speech to text stopped: {e}"))?
}



// ---------- board: jobs handed between leads (state\targets\<id>\board.md, or state\board.md) ----------

#[derive(Serialize, Debug, PartialEq)]
struct BoardLine {
    when: String,
    id: String,
    from: String,
    to: String,
    task: String,
    status: String,
    files: String,
}

#[derive(Serialize)]
struct BoardView {
    target: String,
    lines: Vec<BoardLine>,
    notes: Vec<String>,
}

/// - <date time> | #<id> | <from> -> <to> | <task> | <status> | <files>   (the format run-agent.ps1 writes)
fn parse_board_line(line: &str) -> Option<BoardLine> {
    let rest = line.strip_prefix("- ")?;
    let parts: Vec<&str> = rest.split(" | ").collect();
    if parts.len() < 6 {
        return None;
    }
    let id = parts[1].trim().strip_prefix('#')?.to_string();
    let (from, to) = parts[2].split_once(" -> ")?;
    let n = parts.len();
    // The task may hold " | " only if a script changed; the last two fields are status and files.
    let status = parts[n - 2].trim().to_string();
    if !["open", "done", "failed", "skipped"].contains(&status.as_str()) {
        return None;
    }
    Some(BoardLine {
        when: parts[0].trim().to_string(),
        id,
        from: from.trim().to_string(),
        to: to.trim().to_string(),
        task: parts[3..n - 2].join(" / ").trim().to_string(),
        status,
        files: parts[n - 1].trim().to_string(),
    })
}

fn read_board_in(t: &Path, target: &str) -> BoardView {
    let dir = if target.is_empty() { t.join("state") } else { t.join("state").join("targets").join(target) };
    let text = fs::read_to_string(dir.join("board.md")).unwrap_or_default();
    let mut lines: Vec<BoardLine> = text.lines().filter_map(parse_board_line).collect();
    let n = lines.len();
    if n > 200 {
        lines.drain(0..n - 200);
    }
    lines.reverse(); // newest first
    let notes_text = if target.is_empty() { String::new() } else { fs::read_to_string(dir.join("notes.md")).unwrap_or_default() };
    let all: Vec<String> = notes_text.lines().filter(|l| l.starts_with("- ")).map(|l| l.to_string()).collect();
    let notes = all[all.len().saturating_sub(20)..].iter().rev().cloned().collect();
    BoardView { target: target.to_string(), lines, notes }
}

#[tauri::command]
fn read_board(app: AppHandle, state: State<AppState>, target: Option<String>) -> Result<BoardView, String> {
    let t = team(&app, &state);
    let target = target.unwrap_or_default();
    if !target.is_empty() && !target_id_ok(&target) {
        return Err("Bad target name.".into());
    }
    Ok(read_board_in(&t, &target))
}


// ---------- backups (scripts\backup.ps1, restore-backup.ps1) and keys in Windows Credential Manager ----------

fn backup_dir(app: &AppHandle, state: &State<AppState>) -> PathBuf {
    let r = root(app, state);
    let t = r.join("ai-team");
    let v = json_file(&t.join("config").join("backup.json"));
    if let Some(d) = v.get("dir").and_then(|d| d.as_str()).map(|d| d.trim()).filter(|d| !d.is_empty()) {
        return PathBuf::from(d);
    }
    r.parent().map(|p| p.join("automation-backups")).unwrap_or_else(|| r.join("automation-backups"))
}

fn backup_name_ok(n: &str) -> bool {
    let stem = n.strip_suffix(".zip").unwrap_or("");
    let (date, rest) = stem.split_at(stem.len().min(10));
    valid_date(date) && (rest.is_empty() || (rest.len() == 20 && rest.starts_with("-before-restore-") && rest[16..].chars().all(|c| c.is_ascii_digit())))
}

#[derive(Serialize)]
struct BackupInfo {
    name: String,
    size_kb: u64,
}

#[derive(Serialize)]
struct Backups {
    dir: String,
    list: Vec<BackupInfo>,
}

#[tauri::command]
fn list_backups(app: AppHandle, state: State<AppState>) -> Backups {
    let dir = backup_dir(&app, &state);
    let mut list: Vec<BackupInfo> = fs::read_dir(&dir)
        .map(|rd| {
            rd.filter_map(|e| e.ok())
                .filter_map(|e| {
                    let name = e.file_name().to_string_lossy().to_string();
                    backup_name_ok(&name).then(|| BackupInfo { size_kb: e.metadata().map(|m| m.len() / 1024).unwrap_or(0), name })
                })
                .collect()
        })
        .unwrap_or_default();
    list.sort_by(|a, b| b.name.cmp(&a.name));
    Backups { dir: dir.to_string_lossy().to_string(), list }
}

#[tauri::command]
fn set_backup_dir(app: AppHandle, state: State<AppState>, dir: String) -> Result<String, String> {
    let d = dir.trim();
    let p = PathBuf::from(d);
    if !d.is_empty() && (!p.is_absolute() || p.components().any(|c| matches!(c, Component::ParentDir))) {
        return Err("Give a full folder path, like D:\\automation-backups.".into());
    }
    let t = team(&app, &state);
    fs::write(t.join("config").join("backup.json"), serde_json::to_vec_pretty(&serde_json::json!({ "dir": d })).unwrap())
        .map_err(|e| e.to_string())?;
    Ok(backup_dir(&app, &state).to_string_lossy().to_string())
}

/// Restores one backup (restore-backup.ps1 makes a safety copy first and never touches config\.env).
#[tauri::command]
fn restore_backup(app: AppHandle, state: State<AppState>, name: String) -> Result<u64, String> {
    if !backup_name_ok(&name) {
        return Err("Pick a backup from the list.".into());
    }
    let date = name.trim_end_matches(".zip").to_string();
    start(app, &state, "restore-backup", vec!["-Date".into(), date.clone()], format!("Restore backup {date}"), None)
}

#[derive(Serialize)]
struct KeyInfo {
    name: String,
    in_env: bool,
    in_store: bool,
}

/// Key names (never values): from config\.env.example and config\.env, plus names saved in Credential Manager.
#[tauri::command]
fn list_keys(app: AppHandle, state: State<AppState>) -> Vec<KeyInfo> {
    let t = team(&app, &state);
    let mut names: Vec<String> = vec![];
    for f in [".env.example", ".env"] {
        for line in fs::read_to_string(t.join("config").join(f)).unwrap_or_default().lines() {
            let l = line.trim().trim_start_matches('#').trim();
            if let Some((k, _)) = l.split_once('=') {
                let k = k.trim();
                if env_name_ok(k) && (k.contains("KEY") || k.contains("TOKEN") || k.contains("SECRET") || k.contains("PASSWORD")) && !names.iter().any(|n| n == k) {
                    names.push(k.to_string());
                }
            }
        }
    }
    let stored = stored_key_names(&t);
    for k in &stored {
        if !names.contains(k) {
            names.push(k.clone());
        }
    }
    let env_text = fs::read_to_string(t.join("config").join(".env")).unwrap_or_default();
    names
        .into_iter()
        .map(|n| {
            let in_env = env_text.lines().any(|l| {
                let l = l.trim();
                !l.starts_with('#') && l.split_once('=').map(|(k, v)| k.trim() == n && !v.trim().is_empty()).unwrap_or(false)
            });
            KeyInfo { in_store: stored.contains(&n), in_env, name: n }
        })
        .collect()
}

/// Saves a key you typed into Windows Credential Manager through key-store.ps1. The value goes to the script on
/// standard input only, never as an argument; the app does not keep or log it.
#[tauri::command]
async fn save_key(app: AppHandle, state: State<'_, AppState>, name: String, value: Option<String>, remove: Option<bool>) -> Result<String, String> {
    if !env_name_ok(&name) {
        return Err("A key name is capital letters, digits and _ only, like GEMINI_API_KEY.".into());
    }
    let remove = remove.unwrap_or(false);
    let value = value.unwrap_or_default();
    if !remove && (value.trim().is_empty() || value.contains('\n') || value.len() > 8192) {
        return Err("Paste the key as one line.".into());
    }
    let r = root(&app, &state);
    if !looks_like_repo(&r) {
        return Err("The automation folder is not set.".into());
    }
    tauri::async_runtime::spawn_blocking(move || {
        let mut args = vec!["-Name".to_string(), name];
        if remove {
            args.push("-Remove".into());
        }
        let mut cmd = powershell(&r, "key-store", &args);
        cmd.stdin(Stdio::piped());
        let mut child = cmd.spawn().map_err(|e| format!("Could not start PowerShell: {e}"))?;
        if let Some(mut si) = child.stdin.take() {
            use std::io::Write;
            let _ = si.write_all(value.trim().as_bytes());
        }
        let out = child.wait_with_output().map_err(|e| e.to_string())?;
        let text = String::from_utf8_lossy(&out.stdout).trim().to_string();
        if out.status.success() {
            Ok(text)
        } else {
            let err = String::from_utf8_lossy(&out.stderr);
            Err(err.lines().find(|l| !l.trim().is_empty()).unwrap_or("The key was not saved.").chars().take(300).collect())
        }
    })
    .await
    .map_err(|e| e.to_string())?
}


// ---------- site onboarding: check a site (target-inspect.ps1), then approve its proposed setup ----------

fn web_url_ok(u: &str) -> bool {
    (u.starts_with("https://") || u.starts_with("http://")) && u.len() <= 300 && !u.chars().any(|c| c.is_whitespace() || c == '"' || c.is_control())
}

/// Checks a site's public pages and writes a setup proposal (state\targets\_proposals\<id>.json). Changes nothing on the site.
#[tauri::command]
fn inspect_site(app: AppHandle, state: State<AppState>, url: String, owner: String, id: Option<String>) -> Result<u64, String> {
    let url = url.trim().to_string();
    let url = if url.contains("://") { url } else { format!("https://{url}") };
    if !web_url_ok(&url) {
        return Err("Give the site's address, like https://markupmarvel.com".into());
    }
    if !["own", "client"].contains(&owner.as_str()) {
        return Err("Pick own site or client site.".into());
    }
    let mut args = vec!["-Url".to_string(), url.clone(), "-Owner".into(), owner];
    if let Some(id) = id.map(|i| i.trim().to_string()).filter(|i| !i.is_empty()) {
        if !target_id_ok(&id) {
            return Err("A short name is lowercase letters, digits and -, like markupmarvel.".into());
        }
        args.push("-Id".into());
        args.push(id);
    }
    start(app, &state, "target-inspect", args, format!("Check site {url}"), None)
}

fn proposals_dir(t: &Path) -> PathBuf {
    t.join("state").join("targets").join("_proposals")
}

#[tauri::command]
fn list_proposals(app: AppHandle, state: State<AppState>) -> Vec<serde_json::Value> {
    let dir = proposals_dir(&team(&app, &state));
    let mut out: Vec<serde_json::Value> = fs::read_dir(&dir)
        .map(|rd| {
            rd.filter_map(|e| e.ok())
                .filter(|e| e.file_name().to_string_lossy().ends_with(".json"))
                .map(|e| json_file(&e.path()))
                .filter(|v| v.get("status").and_then(|s| s.as_str()) == Some("proposed") && target_id_ok(&jstr(v, "id")))
                .collect()
        })
        .unwrap_or_default();
    out.sort_by(|a, b| jstr(b, "inspected_at").cmp(&jstr(a, "inspected_at")));
    out
}

const SITE_PLANS: &[&str] = &["website_new_post", "website_refresh", "affiliate_daily"];
/// What a site with no "schedule" key runs (affiliate_daily is only for sites that list it).
const DEFAULT_SITE_PLANS: &[&str] = &["website_new_post", "website_refresh"];

/// Checks a proposed targets.json entry and returns the cleaned one: only read/draft/revise, dry-run, known adapters.
fn clean_target_entry(e: &serde_json::Value, schedule: &[String]) -> Result<serde_json::Value, String> {
    let s = |k: &str| e.get(k).and_then(|v| v.as_str()).unwrap_or("").trim().to_string();
    let adapter = s("adapter");
    if !["agent-api", "wordpress", "read-only"].contains(&adapter.as_str()) {
        return Err(format!("Unknown adapter: {adapter}"));
    }
    let site_url = s("site_url");
    if !web_url_ok(&site_url) {
        return Err("The proposal has no valid site address.".into());
    }
    let privacy = if s("privacy") == "public" && s("owner") == "own" { "public" } else { "private" };
    let owner = if s("owner") == "client" { "client" } else { "own" };
    let allowed = if adapter == "agent-api" { vec!["read", "draft", "revise"] } else { vec!["read", "draft"] };
    let allow: Vec<String> = e
        .get("allow")
        .and_then(|a| a.as_array())
        .map(|a| a.iter().filter_map(|x| x.as_str()).filter(|x| allowed.contains(x)).map(|x| x.to_string()).collect())
        .unwrap_or_default();
    if allow.is_empty() {
        return Err("The proposal allows nothing.".into());
    }
    let mut out = serde_json::json!({
        "name": s("name").chars().take(80).collect::<String>(),
        "type": "site",
        "adapter": adapter,
        "site_url": site_url,
        "privacy": privacy,
        "owner": owner,
        "mode": "dry-run",
        "allow": allow,
    });
    for k in ["key_env", "user_env"] {
        let v = s(k);
        if !v.is_empty() {
            if !env_name_ok(&v) {
                return Err(format!("Bad variable name: {v}"));
            }
            out[k] = serde_json::Value::String(v);
        }
    }
    let api = s("api_url");
    if !api.is_empty() {
        if !web_url_ok(&api) || !api.starts_with(site_url.as_str()) {
            return Err("The API address has to be on the same site.".into());
        }
        out["api_url"] = serde_json::Value::String(api);
    }
    // Landing and service page drafts go to pages_url (agent-api sites that have one, such as webtricker.com).
    let pages = s("pages_url");
    if !pages.is_empty() {
        if !web_url_ok(&pages) || !pages.starts_with(site_url.as_str()) {
            return Err("The pages API address has to be on the same site.".into());
        }
        out["pages_url"] = serde_json::Value::String(pages);
    }
    let mut leads = serde_json::Map::new();
    if let Some(m) = e.get("leads").and_then(|l| l.as_object()) {
        for (k, v) in m {
            let v = v.as_str().unwrap_or("");
            let key_ok = !k.is_empty() && k.len() <= 20 && k.chars().all(|c| c.is_ascii_lowercase() || c == '_');
            let lead_ok = v.starts_with("lead-") && v.len() <= 30 && v.chars().all(|c| c.is_ascii_lowercase() || c == '-');
            if key_ok && lead_ok {
                leads.insert(k.clone(), serde_json::Value::String(v.to_string()));
            }
        }
    }
    out["leads"] = serde_json::Value::Object(leads);
    // A read-only site can have the plans too: its drafts stay in the app for you to copy (push-target-drafts skips it).
    let sched: Vec<String> = schedule.iter().filter(|p| SITE_PLANS.contains(&p.as_str())).cloned().collect();
    out["schedule"] = serde_json::json!(sched);
    Ok(out)
}

/// Approve setup: adds the proposed entry to config\targets.json (dry-run; a copy of the old file is kept as
/// targets.json.bak) and starts state\targets\<id>\rules.md from rules.example.md. Live mode stays your own edit.
#[tauri::command]
fn approve_proposal(app: AppHandle, state: State<AppState>, id: String, schedule: Vec<String>, replace: Option<bool>) -> Result<String, String> {
    if !target_id_ok(&id) {
        return Err("Bad target name.".into());
    }
    let t = team(&app, &state);
    let pfile = proposals_dir(&t).join(format!("{id}.json"));
    let mut prop = json_file(&pfile);
    if prop.get("status").and_then(|s| s.as_str()) != Some("proposed") {
        return Err("This proposal is gone or already handled. Check the site again.".into());
    }
    let entry = clean_target_entry(prop.get("entry").unwrap_or(&serde_json::Value::Null), &schedule)?;
    let tfile = t.join("config").join("targets.json");
    let mut all = if tfile.exists() {
        let bytes = fs::read(&tfile).map_err(|e| e.to_string())?;
        let text = String::from_utf8_lossy(&bytes);
        let v: serde_json::Value = serde_json::from_str(text.trim_start_matches('\u{feff}')).map_err(|e| format!("config\\targets.json is not valid JSON ({e}); fix it first."))?;
        let _ = fs::write(t.join("config").join("targets.json.bak"), &bytes);
        v
    } else {
        serde_json::json!({ "_note": "Sites, projects and research topics. Keys never go here: name the .env variable. Add sites with Settings > Targets > Add a site." })
    };
    let Some(obj) = all.as_object_mut() else { return Err("config\\targets.json has to be a JSON object.".into()) };
    if obj.contains_key(&id) && !replace.unwrap_or(false) {
        return Err(format!("{id} is already in targets.json. Approve again with Replace to overwrite it."));
    }
    obj.insert(id.clone(), entry.clone());
    let tmp = tfile.with_extension("json.tmp");
    fs::write(&tmp, serde_json::to_vec_pretty(&all).map_err(|e| e.to_string())?).map_err(|e| e.to_string())?;
    fs::rename(&tmp, &tfile).map_err(|e| e.to_string())?;
    let tdir = t.join("state").join("targets").join(&id);
    let _ = fs::create_dir_all(&tdir);
    let rules = tdir.join("rules.md");
    if !rules.exists() {
        // An affiliate site (target-inspect.ps1 -Profile affiliate) starts from its own rules template.
        let tpl = if jstr(&prop, "profile") == "affiliate" && t.join("state").join("targets").join("rules.affiliate.example.md").exists() { "rules.affiliate.example.md" } else { "rules.example.md" };
        let mut text = fs::read_to_string(t.join("state").join("targets").join(tpl)).unwrap_or_else(|_| "# Target rules\n".into());
        text = text.replace("# Target rules (copy to state\\targets\\<id>\\rules.md and edit; that copy stays on this PC)", &format!("# Rules for {} ({id})", jstr(&entry, "name")));
        if jstr(&entry, "owner") == "client" {
            text.push_str("- Client site: never name this client in Webtricker posts; keep its data private. Client's own NDA list: <fill in>.\n");
        }
        let tag = prop.get("affiliate").map(|a| jstr(a, "amazon_tag")).unwrap_or_default();
        text = fill_amazon_tag(&text, &tag);
        let _ = fs::write(&rules, text);
    }
    prop["status"] = serde_json::Value::String("approved".into());
    let _ = fs::write(&pfile, serde_json::to_vec_pretty(&prop).unwrap_or_default());
    write_audit(&t, &[("Target", id.as_str()), ("Action", "target_approved"), ("Note", &format!("{} dry-run, by you in the app", jstr(&entry, "adapter")))]);
    // A proposal can name the project's playbook and type (target-inspect.ps1 -Profile affiliate: SEO growth, own).
    // They fill a new project entry, or only the fields an existing one has not set; your own choices stay.
    if prop.get("project").map(|x| x.is_object()).unwrap_or(false) {
        let pp = projects_path(&t);
        let mut pv = read_json_bom(&pp);
        if apply_proposal_project(&mut pv, &id, &prop) { let _ = write_json_atomic(&pp, &pv); }
    }
    // The project's category from what intake found, unless you already picked one.
    let stack = prop.get("facts").map(|f| jstr(f, "stack")).unwrap_or_default();
    if !stack.is_empty() {
        let pp = projects_path(&t);
        let mut pv = read_json_bom(&pp);
        if let Some(e) = pv.get_mut(&id).and_then(|x| x.as_object_mut()) {
            if !e.contains_key("category") {
                e.insert("category".into(), serde_json::json!(category_from_stack(&stack)));
                let _ = write_json_atomic(&pp, &pv);
            }
        }
    }
    Ok(format!("{id} added in dry-run. Rules file: state\\targets\\{id}\\rules.md"))
}

/// Writes an affiliate site's Amazon tracking ID into its rules text, in place of the template's placeholder.
/// Only a tag shaped like an Amazon tracking ID (letters, digits, _ . -, ending in -NN) is used; anything else
/// leaves the placeholder for Mosharaf to fill in.
fn fill_amazon_tag(text: &str, tag: &str) -> String {
    let t = tag.trim();
    let ok = t.len() <= 64 && t.len() > 3 && {
        let (head, tail) = t.split_at(t.len() - 3);
        tail.starts_with('-') && tail[1..].chars().all(|c| c.is_ascii_digit())
            && !head.is_empty() && head.chars().all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '.' || c == '-')
    };
    if ok { text.replace("<your tracking id>", t) } else { text.to_string() }
}

/// Fills a project entry (config\\projects.json) from a proposal's "project" part: playbook and type, only where the
/// entry has none yet. Returns true when something changed.
fn apply_proposal_project(pv: &mut serde_json::Value, id: &str, prop: &serde_json::Value) -> bool {
    let Some(pj) = prop.get("project").and_then(|x| x.as_object()) else { return false };
    if !pv.is_object() { *pv = serde_json::json!({}); }
    let Some(all) = pv.as_object_mut() else { return false };
    let e = all.entry(id.to_string()).or_insert_with(|| serde_json::json!({}));
    let Some(e) = e.as_object_mut() else { return false };
    let mut changed = false;
    let book = pj.get("playbook").and_then(|x| x.as_str()).unwrap_or("");
    if PLAYBOOKS.contains(&book) && !e.contains_key("playbook") { e.insert("playbook".into(), serde_json::json!(book)); changed = true; }
    let kind = pj.get("kind").and_then(|x| x.as_str()).unwrap_or("");
    if ["own", "client"].contains(&kind) && !e.contains_key("kind") { e.insert("kind".into(), serde_json::json!(kind)); changed = true; }
    changed
}

#[tauri::command]
fn discard_proposal(app: AppHandle, state: State<AppState>, id: String) -> Result<(), String> {
    if !target_id_ok(&id) {
        return Err("Bad target name.".into());
    }
    let t = team(&app, &state);
    let pfile = proposals_dir(&t).join(format!("{id}.json"));
    let mut prop = json_file(&pfile);
    if !prop.is_object() {
        return Ok(());
    }
    prop["status"] = serde_json::Value::String("discarded".into());
    fs::write(&pfile, serde_json::to_vec_pretty(&prop).unwrap_or_default()).map_err(|e| e.to_string())
}

// ---------- Google Sheets tracker: one-time approval per tab, change log, undo ----------

fn read_json_bom(p: &Path) -> serde_json::Value {
    fs::read(p)
        .ok()
        .and_then(|b| serde_json::from_str(String::from_utf8_lossy(&b).trim_start_matches('\u{feff}')).ok())
        .unwrap_or(serde_json::Value::Null)
}

fn write_json_atomic(p: &Path, v: &serde_json::Value) -> Result<(), String> {
    if let Some(d) = p.parent() {
        let _ = fs::create_dir_all(d);
    }
    let tmp = p.with_extension("json.tmp");
    fs::write(&tmp, serde_json::to_vec_pretty(v).map_err(|e| e.to_string())?).map_err(|e| e.to_string())?;
    fs::rename(&tmp, p).map_err(|e| e.to_string())
}

// ---------- Standing instructions (Projects): what Mosharaf wants done, read by every run ----------
// One file for the whole team (state\memory\instructions.md) and one per project (state\targets\<id>\instructions.md).
// run-agent.ps1 adds them to every run's task on every engine, under RULES.md: they never lift a hard rule or an
// approval. Each save keeps the old text in instructions-history\ (the last 20), so a change can be undone.
const MAX_INSTRUCTIONS: usize = 4000;
const INSTRUCTION_VERSIONS: usize = 20;

/// The file for "" (the whole team) or a project id; None for a bad id.
fn instructions_path(t: &Path, id: &str) -> Option<PathBuf> {
    if id.is_empty() { return Some(t.join("state").join("memory").join("instructions.md")); }
    if !target_id_ok(id) { return None; }
    Some(t.join("state").join("targets").join(id).join("instructions.md"))
}

fn clean_instructions(text: &str) -> Result<String, String> {
    let s: String = text.replace("\r\n", "\n").chars().map(|c| if c.is_control() && c != '\n' && c != '\t' { ' ' } else { c }).collect();
    let s = s.lines().map(|l| l.trim_end()).collect::<Vec<_>>().join("\n").trim().to_string();
    if s.chars().count() > MAX_INSTRUCTIONS { return Err(format!("Instructions are {} characters at most.", MAX_INSTRUCTIONS)); }
    Ok(s)
}

/// The first words of an old version (J6), so the Earlier versions list tells them apart: one line, 60 characters.
fn version_preview(text: &str) -> String {
    let flat = text.split_whitespace().collect::<Vec<_>>().join(" ");
    if flat.chars().count() <= 60 { return flat; }
    let cut: String = flat.chars().take(60).collect();
    let cut = match cut.rfind(' ') { Some(i) if i > 30 => cut[..i].to_string(), _ => cut };
    format!("{cut}…")
}

/// Old versions, newest first, keeping the last INSTRUCTION_VERSIONS.
fn instruction_versions(dir: &Path) -> Vec<String> {
    let mut v: Vec<String> = fs::read_dir(dir).map(|r| r.filter_map(|e| e.ok()).map(|e| e.file_name().to_string_lossy().to_string())
        .filter(|n| n.len() == 18 && n.ends_with(".md") && n[..15].chars().all(|c| c.is_ascii_digit() || c == '-')).collect()).unwrap_or_default();
    v.sort_by(|a, b| b.cmp(a));
    v
}

#[tauri::command]
fn get_instructions(app: AppHandle, state: State<AppState>, id: String) -> Result<serde_json::Value, String> {
    let t = team(&app, &state);
    let p = instructions_path(&t, &id).ok_or("Bad project name.")?;
    let text = fs::read_to_string(&p).unwrap_or_default();
    let hist = p.parent().map(|d| d.join("instructions-history")).unwrap_or_default();
    let versions: Vec<serde_json::Value> = instruction_versions(&hist).into_iter().map(|n| {
        let s = &n[..15];
        let preview = version_preview(&fs::read_to_string(hist.join(&n)).unwrap_or_default());
        serde_json::json!({ "version": n, "at": format!("{}-{}-{} {}:{}", &s[0..4], &s[4..6], &s[6..8], &s[9..11], &s[11..13]), "preview": preview })
    }).collect();
    let updated = fs::metadata(&p).and_then(|m| m.modified()).ok().map(|m| chrono::DateTime::<chrono::Local>::from(m).format("%Y-%m-%d %H:%M").to_string()).unwrap_or_default();
    Ok(serde_json::json!({ "id": id, "text": text, "updated": updated, "versions": versions }))
}

#[tauri::command]
fn save_instructions(app: AppHandle, state: State<AppState>, id: String, text: String) -> Result<(), String> {
    let t = team(&app, &state);
    let p = instructions_path(&t, &id).ok_or("Bad project name.")?;
    let new = clean_instructions(&text)?;
    let old = fs::read_to_string(&p).unwrap_or_default();
    if old.trim() == new { return Ok(()); }
    let dir = p.parent().ok_or("Bad path.")?.to_path_buf();
    fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    if !old.trim().is_empty() {
        let hist = dir.join("instructions-history");
        let _ = fs::create_dir_all(&hist);
        let _ = fs::write(hist.join(format!("{}.md", chrono::Local::now().format("%Y%m%d-%H%M%S"))), &old);
        for n in instruction_versions(&hist).into_iter().skip(INSTRUCTION_VERSIONS) { let _ = fs::remove_file(hist.join(n)); }
    }
    let tmp = p.with_extension("md.tmp");
    fs::write(&tmp, &new).map_err(|e| e.to_string())?;
    fs::rename(&tmp, &p).map_err(|e| e.to_string())?;
    let who = if id.is_empty() { "whole team".to_string() } else { id.clone() };
    write_audit(&t, &[("Action", "instructions_saved"), ("Target", id.as_str()), ("Note", &format!("{who}, {} characters", new.chars().count()))]);
    Ok(())
}

/// The text of one old version, to put back in the box (Save then makes it current again).
#[tauri::command]
fn read_instructions_version(app: AppHandle, state: State<AppState>, id: String, version: String) -> Result<String, String> {
    let t = team(&app, &state);
    let p = instructions_path(&t, &id).ok_or("Bad project name.")?;
    if !(version.len() == 18 && version.ends_with(".md") && version[..15].chars().all(|c| c.is_ascii_digit() || c == '-')) { return Err("Bad version.".into()); }
    fs::read_to_string(p.parent().ok_or("Bad path.")?.join("instructions-history").join(version)).map_err(|_| "That version is gone.".to_string())
}

fn version_name_ok(v: &str) -> bool { v.len() == 18 && v.ends_with(".md") && v[..15].chars().all(|c| c.is_ascii_digit() || c == '-') }

/// Deletes one old version (J20). Only files in instructions-history\ can go: the live instructions.md is never
/// touched here, so the version every run reads can't be deleted. The UI asks first.
#[tauri::command]
fn delete_instructions_version(app: AppHandle, state: State<AppState>, id: String, version: String) -> Result<(), String> {
    let t = team(&app, &state);
    let p = instructions_path(&t, &id).ok_or("Bad project name.")?;
    if !version_name_ok(&version) { return Err("Bad version.".into()); }
    let f = p.parent().ok_or("Bad path.")?.join("instructions-history").join(&version);
    if !f.is_file() { return Err("That version is gone.".into()); }
    fs::remove_file(&f).map_err(|e| e.to_string())?;
    write_audit(&t, &[("Action", "instructions_version_deleted"), ("Target", id.as_str()), ("Note", version.as_str())]);
    Ok(())
}

/// Tabs that config\tracker-rules.json writes to.
fn tracker_rule_tabs(t: &Path) -> Vec<String> {
    let rules = read_json_bom(&t.join("config").join("tracker-rules.json"));
    let mut tabs: Vec<String> = rules
        .get("rules")
        .and_then(|r| r.as_array())
        .map(|a| a.iter().filter_map(|r| r.get("tab").and_then(|x| x.as_str()).map(|s| s.to_string())).collect())
        .unwrap_or_default();
    tabs.sort();
    tabs.dedup();
    tabs
}

fn batch_id_ok(s: &str) -> bool {
    (6..=40).contains(&s.len()) && s.chars().all(|c| c.is_ascii_alphanumeric() || c == '-')
}

/// Rules, the sheet's columns (from tracker-schema.ps1), your approvals and the last change batches.
#[tauri::command]
fn tracker_map(app: AppHandle, state: State<AppState>) -> serde_json::Value {
    let t = team(&app, &state);
    let s = t.join("state");
    let mut batches: Vec<serde_json::Value> = vec![];
    if let Ok(text) = fs::read_to_string(s.join("tracker-batches.jsonl")) {
        for line in text.lines() {
            let Ok(v) = serde_json::from_str::<serde_json::Value>(line.trim_start_matches('\u{feff}')) else { continue };
            let id = jstr(&v, "batch");
            if v.get("undone_at").is_some() {
                if let Some(b) = batches.iter_mut().rev().find(|b| jstr(b, "batch") == id) {
                    b["undone"] = v.clone();
                }
            } else if !id.is_empty() {
                batches.push(v);
            }
        }
    }
    let keep = batches.len().saturating_sub(40);
    let batches: Vec<_> = batches.into_iter().skip(keep).rev().collect();
    serde_json::json!({
        "rules": read_json_bom(&t.join("config").join("tracker-rules.json")),
        "schema": read_json_bom(&s.join("tracker-schema.json")),
        "approval": read_json_bom(&s.join("tracker-approval.json")),
        "batches": batches,
    })
}

/// Approves (or takes back) one tab for automatic updates. Only events from today on are sent to it.
#[tauri::command]
fn set_tracker_approval(app: AppHandle, state: State<AppState>, tab: String, approved: bool) -> Result<(), String> {
    let t = team(&app, &state);
    if !tracker_rule_tabs(&t).contains(&tab) {
        return Err(format!("{tab} is not a tab in config\\tracker-rules.json."));
    }
    let p = t.join("state").join("tracker-approval.json");
    let mut v = read_json_bom(&p);
    if !v.is_object() {
        v = serde_json::json!({ "_note": "Tabs you approved in Settings > Tracker. push-tracker.ps1 updates only these, and only with events from 'from' on." });
    }
    if !v.get("tabs").map(|x| x.is_object()).unwrap_or(false) {
        v["tabs"] = serde_json::json!({});
    }
    let now = chrono::Local::now().format("%Y-%m-%d %H:%M").to_string();
    let keep_from = v["tabs"].get(&tab).filter(|x| x.get("approved").and_then(|a| a.as_bool()).unwrap_or(false)).map(|x| jstr(x, "from"));
    v["tabs"][&tab] = serde_json::json!({
        "approved": approved,
        "from": if approved { keep_from.filter(|f| valid_date(f)).unwrap_or_else(today) } else { String::new() },
        "at": now,
    });
    write_json_atomic(&p, &v)?;
    write_audit(&t, &[("Target", "tracker"), ("Action", if approved { "tracker_tab_approved" } else { "tracker_tab_off" }), ("File", tab.as_str()), ("Note", "by you in the app")]);
    Ok(())
}

/// Puts back the old values of one change batch (runs push-tracker.ps1 -Undo).
#[tauri::command]
fn tracker_undo(app: AppHandle, state: State<AppState>, batch: String) -> Result<u64, String> {
    if !batch_id_ok(&batch) {
        return Err("Bad batch id.".into());
    }
    start(app, &state, "push-tracker", vec!["-Undo".into(), batch.clone()], format!("Undo tracker batch {batch}"), None)
}

// ---------- Done marks on Today's plan, and the daily % done ----------

fn done_key_ok(s: &str) -> bool {
    !s.is_empty() && s.len() <= 600 && !s.contains('\n') && !s.contains('\r')
}

// ---------- To-do (state\todo\<date>.json, written by todo-build.ps1, run-agent.ps1 and todo-eod.ps1) ----------

const TODO_SESSIONS: &[&str] = &["morning", "midday", "evening"];
const TODO_PRIORITIES: &[&str] = &["P1", "P2", "P3"];
/// Statuses you may set by hand. running and review are set by the runs themselves.
const TODO_SET_STATUSES: &[&str] = &["pending", "done", "blocked"];

fn todo_id_ok(id: &str) -> bool {
    (3..=80).contains(&id.len()) && id.chars().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-')
}

/// Today's (or a given day's) to-do, or null before todo-build.ps1 made it.
#[tauri::command]
fn todo_today(app: AppHandle, state: State<AppState>, date: Option<String>) -> Result<serde_json::Value, String> {
    let date = date.unwrap_or_else(today);
    if !valid_date(&date) {
        return Err("Bad date.".into());
    }
    let v = read_json_bom(&team(&app, &state).join("state").join("todo").join(format!("{date}.json")));
    Ok(if v.is_object() { v } else { serde_json::Value::Null })
}

/// Changes one to-do item by hand: its session, priority, or status (pending, done, blocked).
#[tauri::command]
fn todo_set(
    app: AppHandle,
    state: State<AppState>,
    id: String,
    status: Option<String>,
    session: Option<String>,
    priority: Option<String>,
) -> Result<serde_json::Value, String> {
    if !todo_id_ok(&id) {
        return Err("Bad to-do item.".into());
    }
    if status.as_deref().map(|s| !TODO_SET_STATUSES.contains(&s)).unwrap_or(false)
        || session.as_deref().map(|s| !TODO_SESSIONS.contains(&s)).unwrap_or(false)
        || priority.as_deref().map(|s| !TODO_PRIORITIES.contains(&s)).unwrap_or(false)
    {
        return Err("Bad value.".into());
    }
    let t = team(&app, &state);
    let p = t.join("state").join("todo").join(format!("{}.json", today()));
    let mut v = read_json_bom(&p);
    let items = v.get_mut("items").and_then(|x| x.as_array_mut()).ok_or("No to-do for today yet. Press Build today's to-do.")?;
    let it = items.iter_mut().find(|x| jstr(x, "id") == id).ok_or("That item is not in today's to-do.")?;
    let obj = it.as_object_mut().ok_or("Bad to-do item.")?;
    let mut what = vec![];
    if let Some(s) = status {
        what.push(format!("status {s}"));
        if s == "done" {
            obj.insert("ended".into(), serde_json::json!(chrono::Local::now().format("%H:%M").to_string()));
        }
        obj.insert("status".into(), serde_json::json!(s));
    }
    if let Some(s) = session {
        what.push(format!("session {s}"));
        obj.insert("session".into(), serde_json::json!(s));
    }
    if let Some(s) = priority {
        what.push(format!("priority {s}"));
        obj.insert("priority".into(), serde_json::json!(s));
    }
    obj.insert("updated".into(), serde_json::json!(chrono::Local::now().format("%Y-%m-%dT%H:%M:%S").to_string()));
    let out = it.clone();
    write_json_atomic(&p, &v)?;
    write_audit(&t, &[("Action", "todo_set"), ("File", id.as_str()), ("Note", &what.join(", "))]);
    Ok(out)
}

// ---------- Connections (Settings): which outside services are set up. Values are never read out. ----------

#[tauri::command]
fn connections_status(app: AppHandle, state: State<AppState>) -> serde_json::Value {
    let t = team(&app, &state);
    let has = |k: &str| env_has_value(&t, k).1;
    let list: Vec<(&str, &str, &str, Vec<&str>)> = vec![
        ("zoho", "Zoho Mail", "Reads Inbox, Spam, Sent and Drafts of mosharaf@ and hello@; saves drafts; sends only on your press", vec!["ZOHO_CLIENT_ID", "ZOHO_CLIENT_SECRET", "ZOHO_REFRESH_TOKEN", "ZOHO_ACCOUNT_ID", "ZOHO_FROM_ADDRESS"]),
        ("tracker", "Google Sheets tracker", "Updates your tracker tabs and reads the Dashboard", vec!["TRACKER_WEBHOOK_URL", "TRACKER_WEBHOOK_SECRET"]),
        ("outcomora", "Outcomora", "90-day plan, today's tasks and run log", vec!["OUTCOMORA_URL", "AGENT_TOKEN"]),
        ("telegram", "Telegram alerts", "Blockers, failures and ready for review", vec!["TELEGRAM_BOT_TOKEN", "TELEGRAM_CHAT_ID"]),
        ("voice", "Voice (Whisper)", "Turns what you say into a task", vec!["GROQ_API_KEY"]),
    ];
    let mut out: Vec<serde_json::Value> = list
        .into_iter()
        .map(|(id, name, what, keys)| {
            let missing: Vec<&str> = keys.iter().copied().filter(|k| !has(k)).collect();
            // Voice also works through FreeLLMAPI.
            let ok = missing.is_empty() || (id == "voice" && has("OMNIROUTE_BASE_URL"));
            serde_json::json!({ "id": id, "name": name, "what": what, "ok": ok, "missing": if ok { vec![] } else { missing } })
        })
        .collect();
    out.push(serde_json::json!({ "id": "claude", "name": "Claude login", "what": "Claude Code on this PC runs the private work", "ok": claude_cli_found(), "missing": if claude_cli_found() { vec![] } else { vec!["Claude Code CLI"] } }));
    serde_json::Value::Array(out)
}

// ---------- Schedule (Settings): config\todo-rules.json "runs". register-tasks.ps1 puts it in Task Scheduler. ----------

const DAY_CODES: &[&str] = &["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];

#[derive(Deserialize)]
struct RunTime {
    plan: String,
    on: bool,
    time: String,
    days: Vec<String>,
}


/// The runs as todo-rules.json has them, with your changes from Settings > Schedule on top
/// (config\\schedule-local.json, git-ignored, so a git pull never clashes with them).
fn schedule_runs(t: &Path) -> Vec<serde_json::Value> {
    let v = read_json_bom(&t.join("config").join("todo-rules.json"));
    let mut runs = v.get("runs").and_then(|x| x.as_array()).cloned().unwrap_or_default();
    let local = read_json_bom(&t.join("config").join("schedule-local.json"));
    for o in local.as_array().cloned().unwrap_or_default() {
        if let Some(r) = runs.iter_mut().find(|r| jstr(r, "plan") == jstr(&o, "plan")) {
            if let (Some(ro), Some(oo)) = (r.as_object_mut(), o.as_object()) {
                for k in ["on", "time", "days"] {
                    if let Some(x) = oo.get(k) { ro.insert(k.into(), x.clone()); }
                }
            }
        }
    }
    runs
}

#[tauri::command]
fn get_schedule(app: AppHandle, state: State<AppState>) -> serde_json::Value {
    serde_json::Value::Array(schedule_runs(&team(&app, &state)))
}

#[tauri::command]
fn set_schedule(app: AppHandle, state: State<AppState>, runs: Vec<RunTime>) -> Result<(), String> {
    if runs.is_empty() || runs.len() > 20 {
        return Err("Bad schedule.".into());
    }
    let t = team(&app, &state);
    let known = schedule_runs(&t);
    let mut out = vec![];
    for r in &runs {
        if !PLANS.contains(&r.plan.as_str()) || r.time.is_empty() || !hhmm_ok(&r.time) || r.days.is_empty() || r.days.iter().any(|d| !DAY_CODES.contains(&d.as_str())) {
            return Err(format!("Check the time and days of {}.", r.plan));
        }
        if !known.iter().any(|x| jstr(x, "plan") == r.plan) {
            return Err(format!("{} is not in the schedule.", r.plan));
        }
        let days: Vec<&str> = DAY_CODES.iter().copied().filter(|d| r.days.iter().any(|x| x == d)).collect();
        out.push(serde_json::json!({ "plan": r.plan, "on": r.on, "time": r.time, "days": days }));
    }
    write_json_atomic(&t.join("config").join("schedule-local.json"), &serde_json::Value::Array(out))?;
    write_audit(&t, &[("Action", "schedule_saved"), ("Note", &runs.iter().map(|r| format!("{} {} {}", r.plan, if r.on { &r.time } else { "off" }, r.days.join(","))).collect::<Vec<_>>().join("; "))]);
    Ok(())
}

// ---------- Projects (Projects.dc.html): a target plus its goal, playbook, stage and gap list ----------
// Saved in config\\projects.json, one entry per target id. Nothing here runs anything by itself.

const PLAYBOOKS: &[&str] = &["SEO growth", "Business growth", "Marketing", "Store launch", "Amazon selling", "Client hunt", "Web build", "Research"];
/// What the project is built with or what kind of work it is (every kind of work Webtricker does).
const CATEGORIES: &[&str] = &["wordpress", "woocommerce", "shopify", "nextjs", "headless-nextjs", "react", "vue-nuxt", "laravel", "php",
    "nodejs", "webflow", "framer", "site-builder", "web-app", "saas", "mobile-app", "api", "software", "seo-only", "other"];

/// Intake's detected stack -> a project category.
fn category_from_stack(stack: &str) -> &'static str {
    match stack {
        "wordpress" => "wordpress",
        "wordpress-woocommerce" => "woocommerce",
        "shopify" => "shopify",
        "nextjs" => "nextjs",
        "headless-nextjs" => "headless-nextjs",
        "nuxt" => "vue-nuxt",
        "webflow" => "webflow",
        "framer" => "framer",
        "wix" | "squarespace" => "site-builder",
        "laravel" => "laravel",
        _ => "other",
    }
}
const GAP_STATUSES: &[&str] = &["pending", "running", "review", "done", "blocked"];

#[derive(Deserialize, Serialize, Clone)]
struct Gap {
    id: String,
    title: String,
    priority: String,
    days: u32,
    lead: String,
    status: String,
}

fn projects_path(t: &Path) -> PathBuf {
    t.join("config").join("projects.json")
}

fn gap_ok(g: &Gap) -> bool {
    todo_id_ok(&g.id)
        && !g.title.trim().is_empty()
        && g.title.chars().count() <= 200
        && !g.title.chars().any(|c| c.is_control())
        && TODO_PRIORITIES.contains(&g.priority.as_str())
        && g.days <= 365
        && GAP_STATUSES.contains(&g.status.as_str())
        && (g.lead.starts_with("lead-") && g.lead.len() <= 40 && g.lead.chars().all(|c| c.is_ascii_lowercase() || c == '-'))
}

/// Every project's goal, playbook, kind, stage and gaps (config\\projects.json), by target id.
#[tauri::command]
fn get_projects(app: AppHandle, state: State<AppState>) -> serde_json::Value {
    let v = read_json_bom(&projects_path(&team(&app, &state)));
    if v.is_object() { v } else { serde_json::json!({}) }
}

/// A Search Console property: sc-domain:<host> or an https:// / http:// URL prefix ending in /.
fn gsc_site_ok(s: &str) -> bool {
    if s.len() > 200 || s.chars().any(|c| c.is_whitespace() || c.is_control() || "\"'<>".contains(c)) {
        return false;
    }
    if let Some(h) = s.strip_prefix("sc-domain:") {
        return !h.is_empty() && h.contains('.') && h.chars().all(|c| c.is_ascii_alphanumeric() || c == '.' || c == '-');
    }
    (s.starts_with("https://") || s.starts_with("http://")) && s.ends_with('/')
}

/// Your Search Console sites, as gsc-pull.ps1 last read them (state\\gsc-sites.json). Read only.
#[tauri::command]
fn gsc_sites(app: AppHandle, state: State<AppState>) -> serde_json::Value {
    let v = read_json_bom(&team(&app, &state).join("state").join("gsc-sites.json"));
    let sites: Vec<String> = str_list(&v, "sites").into_iter().filter(|s| gsc_site_ok(s)).take(200).collect();
    serde_json::json!({ "read_at": jstr(&v, "read_at"), "sites": sites })
}

// ---------- citations (state\\seo\\<project>\\citations.json) ----------
// Your business details (name, address, city, postcode, phone) and the listing link on each directory. The weekly
// citations-check.ps1 compares the listings with these details; the daily SEO check turns differences into to-do items.

fn citation_dirs(t: &Path) -> Vec<serde_json::Value> {
    read_json_bom(&t.join("config").join("citation-directories.json")).get("directories").and_then(|d| d.as_array()).cloned().unwrap_or_default()
        .into_iter().filter(|d| problem_id_ok(&jstr(d, "id"))).take(60).collect()
}

#[tauri::command]
fn get_citations(app: AppHandle, state: State<AppState>, id: String) -> Result<serde_json::Value, String> {
    if !target_id_ok(&id) {
        return Err("Bad project.".into());
    }
    let t = team(&app, &state);
    let dir = t.join("state").join("seo").join(&id);
    let c = read_json_bom(&dir.join("citations.json"));
    let check = read_json_bom(&dir.join("citations-check.json"));
    Ok(serde_json::json!({
        "directories": citation_dirs(&t),
        "nap": c.get("nap").cloned().unwrap_or_else(|| serde_json::json!({})),
        "listings": c.get("listings").cloned().unwrap_or_else(|| serde_json::json!({})),
        "check": { "date": jstr(&check, "date"), "results": check.get("results").cloned().unwrap_or_else(|| serde_json::json!([])) },
    }))
}

/// Saves the business details and the listing links (https only, one per known directory).
#[tauri::command]
fn save_citations(app: AppHandle, state: State<AppState>, id: String, nap: serde_json::Value, listings: BTreeMap<String, String>) -> Result<(), String> {
    if !target_id_ok(&id) {
        return Err("Bad project.".into());
    }
    let t = team(&app, &state);
    let known: std::collections::HashSet<String> = citation_dirs(&t).iter().map(|d| jstr(d, "id")).collect();
    let mut n = serde_json::Map::new();
    for k in ["name", "address", "city", "postcode", "phone"] {
        let v: String = clean_line(&jstr(&nap, k)).chars().take(160).collect();
        n.insert(k.into(), serde_json::json!(v));
    }
    let mut l = serde_json::Map::new();
    for (k, u) in listings {
        let u = u.trim().to_string();
        if u.is_empty() || !known.contains(&k) {
            continue;
        }
        if !u.starts_with("https://") || !web_url_ok(&u) {
            return Err(format!("The {k} link has to be a full https:// address."));
        }
        l.insert(k, serde_json::json!({ "url": u }));
    }
    let dir = t.join("state").join("seo").join(&id);
    fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    write_json_atomic(&dir.join("citations.json"), &serde_json::json!({ "nap": n, "listings": l }))?;
    write_audit(&t, &[("Action", "citations_saved"), ("Target", id.as_str())]);
    Ok(())
}

// ---------- problem and solution library (state\\memory\\problem-library.json) ----------
// Problems the market has that Webtricker fixes, each with who has it, how it shows, our fix, the offer and the proof.
// Only "approved" ones go into state\\memory\\problems.md, which the marketing, outreach, growth and SEO leads read:
// every post, blog idea, landing page and outreach email names one of them (problem_id in the draft).

const PROBLEM_STATUS: &[&str] = &["approved", "idea", "paused"];

fn problem_slug(s: &str) -> String {
    let mut out = String::new();
    for c in s.to_lowercase().chars() {
        if c.is_ascii_alphanumeric() {
            out.push(c);
        } else if !out.ends_with('-') && !out.is_empty() {
            out.push('-');
        }
        if out.len() >= 40 {
            break;
        }
    }
    out.trim_matches('-').to_string()
}

fn problem_id_ok(id: &str) -> bool {
    !id.is_empty() && id.len() <= 40 && id.chars().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-') && !id.starts_with('-')
}

fn problem_field(v: &serde_json::Value, k: &str, max: usize) -> String {
    clean_line(&jstr(v, k)).chars().take(max).collect()
}

fn problem_clean(v: &serde_json::Value) -> Option<serde_json::Value> {
    let problem = problem_field(v, "problem", 200);
    if problem.len() < 5 {
        return None;
    }
    let mut id = jstr(v, "id");
    if !problem_id_ok(&id) {
        id = problem_slug(&problem);
    }
    if !problem_id_ok(&id) {
        return None;
    }
    let st = jstr(v, "status");
    let status = if PROBLEM_STATUS.contains(&st.as_str()) { st } else { "idea".to_string() };
    let source = problem_field(v, "source", 300);
    let c0 = jstr(v, "created");
    let created = if valid_date(&c0) { c0 } else { dhaka_today() };
    Some(serde_json::json!({
        "id": id,
        "problem": problem,
        "who": problem_field(v, "who", 200),
        "signs": problem_field(v, "signs", 500),
        "fix": problem_field(v, "fix", 500),
        "offer": problem_field(v, "offer", 200),
        "proof": problem_field(v, "proof", 500),
        "status": status,
        "source": source,
        "created": created,
        "updated": dhaka_today(),
    }))
}

fn problems_path(t: &Path) -> PathBuf {
    t.join("state").join("memory").join("problem-library.json")
}

/// The library, started from config\\problem-library.example.json the first time.
fn problems_load(t: &Path) -> Vec<serde_json::Value> {
    let f = problems_path(t);
    let v = if f.exists() { read_json_bom(&f) } else { read_json_bom(&t.join("config").join("problem-library.example.json")) };
    v.get("problems").and_then(|a| a.as_array()).map(|a| a.iter().filter_map(problem_clean).take(200).collect()).unwrap_or_default()
}

fn problems_md(list: &[serde_json::Value]) -> String {
    let mut md = String::from("# Problems we solve (approved)\n\nWritten by the app from Work > Problems we solve. Name one of these in every post, blog idea, landing page and outreach email, put its id in the draft as problem_id, and use the proof only as written here. A problem that is not on this list is not an offer yet.\n");
    let approved: Vec<&serde_json::Value> = list.iter().filter(|p| jstr(p, "status") == "approved").collect();
    if approved.is_empty() {
        md.push_str("\nNone approved yet.\n");
    }
    for p in approved {
        md.push_str(&format!("\n## {} (id: {})\n", jstr(p, "problem"), jstr(p, "id")));
        for (k, label) in [("who", "Who has it"), ("signs", "How it shows"), ("fix", "What we do"), ("offer", "Offer"), ("proof", "Proof")] {
            let x = jstr(p, k);
            md.push_str(&format!("- {}: {}\n", label, if x.is_empty() { "not set (do not invent it)".to_string() } else { x }));
        }
    }
    md
}

fn problems_save(t: &Path, list: &[serde_json::Value]) -> Result<(), String> {
    let dir = t.join("state").join("memory");
    fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    write_json_atomic(&problems_path(t), &serde_json::json!({ "problems": list }))?;
    let tmp = dir.join("problems.md.tmp");
    fs::write(&tmp, problems_md(list)).map_err(|e| e.to_string())?;
    fs::rename(&tmp, dir.join("problems.md")).map_err(|e| e.to_string())
}

/// Ideas the weekly market research wrote (outbox\\reports\\<date>-problem-ideas.json, last 60 days) that are not
/// in the library yet and that you did not dismiss.
fn problem_ideas(t: &Path, have: &std::collections::HashSet<String>) -> Vec<serde_json::Value> {
    let dismissed: std::collections::HashSet<String> = str_list(&read_json_bom(&t.join("state").join("memory").join("problem-ideas-dismissed.json")), "ids").into_iter().collect();
    let cutoff = (chrono::Local::now() - chrono::Duration::days(60)).format("%Y-%m-%d").to_string();
    let mut names: Vec<String> = fs::read_dir(t.join("outbox").join("reports")).map(|r| r.flatten().map(|e| e.file_name().to_string_lossy().to_string())
        .filter(|n| n.ends_with("-problem-ideas.json") && n.len() > 20 && valid_date(&n[..10]) && n[..10] >= *cutoff).collect()).unwrap_or_default();
    names.sort();
    names.reverse();
    let mut out = vec![];
    let mut seen = std::collections::HashSet::new();
    for n in names {
        let v = read_json_bom(&t.join("outbox").join("reports").join(&n));
        let arr = v.as_array().cloned().or_else(|| v.get("ideas").and_then(|a| a.as_array()).cloned()).unwrap_or_default();
        for i in arr.iter().take(10) {
            let mut i2 = i.clone();
            if let Some(o) = i2.as_object_mut() { o.remove("id"); o.insert("status".into(), serde_json::json!("idea")); }
            if let Some(c) = problem_clean(&i2) {
                let id = jstr(&c, "id");
                if have.contains(&id) || dismissed.contains(&id) || !seen.insert(id.clone()) {
                    continue;
                }
                let mut c = c;
                c["report"] = serde_json::json!(n);
                out.push(c);
            }
        }
        if out.len() >= 12 {
            break;
        }
    }
    out
}

/// The ids and the problem-text slugs of the library, so an idea already there (under another id) is not offered again.
fn problem_keys(list: &[serde_json::Value]) -> std::collections::HashSet<String> {
    list.iter().flat_map(|p| [jstr(p, "id"), problem_slug(&jstr(p, "problem"))]).collect()
}

/// How many drafts of the last 30 days named each problem (problem_id in the draft).
fn problem_usage(t: &Path) -> serde_json::Map<String, serde_json::Value> {
    let mut m: BTreeMap<String, u64> = BTreeMap::new();
    let cutoff = (chrono::Local::now() - chrono::Duration::days(30)).format("%Y-%m-%d").to_string();
    if let Ok(days) = fs::read_dir(t.join("outbox").join("drafts")) {
        for d in days.flatten() {
            let name = d.file_name().to_string_lossy().to_string();
            if !valid_date(&name) || name < cutoff {
                continue;
            }
            if let Ok(files) = fs::read_dir(d.path()) {
                for f in files.flatten() {
                    if f.path().extension().and_then(|e| e.to_str()) != Some("json") {
                        continue;
                    }
                    let id = jstr(&read_json_bom(&f.path()), "problem_id");
                    if problem_id_ok(&id) {
                        *m.entry(id).or_insert(0) += 1;
                    }
                }
            }
        }
    }
    m.into_iter().map(|(k, v)| (k, serde_json::json!(v))).collect()
}

/// The newest weekly results (outbox\\reports\\<date>-scorecard.json from scorecard.ps1), or Null.
#[tauri::command]
fn get_scorecard(app: AppHandle, state: State<AppState>) -> serde_json::Value {
    let dir = team(&app, &state).join("outbox").join("reports");
    let mut names: Vec<String> = fs::read_dir(&dir).map(|r| r.filter_map(|e| e.ok()).map(|e| e.file_name().to_string_lossy().to_string())
        .filter(|n| n.len() == 26 && n.ends_with("-scorecard.json") && valid_date(&n[..10])).collect()).unwrap_or_default();
    names.sort();
    names.last().map(|n| read_json_bom(&dir.join(n))).unwrap_or(serde_json::Value::Null)
}

/// The lead pipeline (state\pipeline.json from pipeline.ps1), or null before the first one.
#[tauri::command]
fn get_pipeline(app: AppHandle, state: State<AppState>) -> serde_json::Value {
    let f = team(&app, &state).join("state").join("pipeline.json");
    if f.exists() { read_json_bom(&f) } else { serde_json::Value::Null }
}

/// The last go-live check (state\go-live.json from go-live.ps1), or null before the first one.
#[tauri::command]
fn get_go_live(app: AppHandle, state: State<AppState>) -> serde_json::Value {
    let f = team(&app, &state).join("state").join("go-live.json");
    if f.exists() { read_json_bom(&f) } else { serde_json::Value::Null }
}

#[tauri::command]
fn get_problems(app: AppHandle, state: State<AppState>) -> Result<serde_json::Value, String> {
    let t = team(&app, &state);
    let list = problems_load(&t);
    if !problems_path(&t).exists() && !list.is_empty() {
        problems_save(&t, &list)?;
    }
    let have = problem_keys(&list);
    Ok(serde_json::json!({ "problems": list, "ideas": problem_ideas(&t, &have), "usage": problem_usage(&t) }))
}

/// Adds or changes one problem (by id; a new one gets its id from the problem text).
#[tauri::command]
fn save_problem(app: AppHandle, state: State<AppState>, problem: serde_json::Value) -> Result<String, String> {
    let t = team(&app, &state);
    let mut p = problem_clean(&problem).ok_or("Write the problem (5 to 200 characters).")?;
    let mut list = problems_load(&t);
    let id = jstr(&p, "id");
    if let Some(old) = list.iter_mut().find(|x| jstr(x, "id") == id) {
        p["created"] = old.get("created").cloned().unwrap_or(serde_json::json!(dhaka_today()));
        *old = p;
    } else {
        if list.len() >= 200 {
            return Err("The library holds 200 problems at most. Pause or remove one first.".into());
        }
        list.push(p);
    }
    problems_save(&t, &list)?;
    write_audit(&t, &[("Action", "problem_saved"), ("Note", id.as_str())]);
    Ok(id)
}

/// Removes one problem from the library, or dismisses a research idea so it is not offered again.
#[tauri::command]
fn remove_problem(app: AppHandle, state: State<AppState>, id: String, idea: Option<bool>) -> Result<(), String> {
    if !problem_id_ok(&id) {
        return Err("Bad problem id.".into());
    }
    let t = team(&app, &state);
    if idea.unwrap_or(false) {
        let f = t.join("state").join("memory").join("problem-ideas-dismissed.json");
        let mut ids = str_list(&read_json_bom(&f), "ids");
        if !ids.contains(&id) {
            ids.push(id.clone());
        }
        let keep: Vec<String> = ids.into_iter().rev().take(500).collect::<Vec<_>>().into_iter().rev().collect();
        write_json_atomic(&f, &serde_json::json!({ "ids": keep }))?;
        return Ok(());
    }
    let mut list = problems_load(&t);
    let n = list.len();
    list.retain(|x| jstr(x, "id") != id);
    if list.len() == n {
        return Err("That problem is not in the library.".into());
    }
    problems_save(&t, &list)?;
    write_audit(&t, &[("Action", "problem_removed"), ("Note", id.as_str())]);
    Ok(())
}

#[tauri::command]
fn set_project(
    app: AppHandle,
    state: State<AppState>,
    id: String,
    goal: Option<String>,
    playbook: Option<String>,
    kind: Option<String>,
    stage: Option<u32>,
    url: Option<String>,
    plan_approved: Option<bool>,
    repo: Option<String>,
    repo_path: Option<String>,
    gsc_site: Option<String>,
    category: Option<String>,
) -> Result<serde_json::Value, String> {
    if !target_id_ok(&id) {
        return Err("A short name is lowercase letters, digits and -, like markupmarvel.".into());
    }
    // A goal can be several lines: one numbered line per target ("1. ..."), each tracked on its own.
    let goal = goal.map(|g| g.replace("\r\n", "\n").chars().map(|c| if c.is_control() && c != '\n' { ' ' } else { c }).collect::<String>()
        .lines().map(|l| l.trim_end()).collect::<Vec<_>>().join("\n").trim().to_string());
    if goal.as_ref().map(|g| g.chars().count() > 2000 || g.lines().count() > 30).unwrap_or(false)
        || playbook.as_deref().map(|p| !PLAYBOOKS.contains(&p)).unwrap_or(false)
        || kind.as_deref().map(|k| !["own", "client"].contains(&k)).unwrap_or(false)
        || stage.map(|x| x > 5).unwrap_or(false)
        || url.as_deref().map(|u| !u.is_empty() && !web_url_ok(u)).unwrap_or(false)
    {
        return Err("Check the goal (2,000 characters and 30 lines at most), playbook, type and stage.".into());
    }
    if repo.as_deref().map(|r| !r.is_empty() && !repo_ok(r)).unwrap_or(false) {
        return Err("The GitHub repo is owner/name, like harunr/outcomora.".into());
    }
    if repo_path.as_deref().map(|r| !r.is_empty() && !repo_path_ok(r)).unwrap_or(false) {
        return Err("The local folder is a full path to a git clone on this PC, like D:\\sites\\outcomora.".into());
    }
    if gsc_site.as_deref().map(|g| !g.is_empty() && !gsc_site_ok(g)).unwrap_or(false) {
        return Err("Pick the Search Console site from the list.".into());
    }
    if category.as_deref().map(|c| !c.is_empty() && !CATEGORIES.contains(&c)).unwrap_or(false) {
        return Err("Pick the category from the list.".into());
    }
    let t = team(&app, &state);
    let p = projects_path(&t);
    let mut v = read_json_bom(&p);
    if !v.is_object() {
        v = serde_json::json!({});
    }
    let all = v.as_object_mut().unwrap();
    let e = all.entry(id.clone()).or_insert_with(|| serde_json::json!({ "created": today(), "stage": 0, "gaps": [] }));
    let o = e.as_object_mut().ok_or("Bad project.")?;
    let mut what = vec![];
    if let Some(g) = goal { o.insert("goal".into(), serde_json::json!(g)); what.push("goal".to_string()); }
    if let Some(x) = playbook { what.push(format!("playbook {x}")); o.insert("playbook".into(), serde_json::json!(x)); }
    if let Some(x) = kind { what.push(format!("{x}")); o.insert("kind".into(), serde_json::json!(x)); }
    if let Some(x) = url { if !x.is_empty() { o.insert("url".into(), serde_json::json!(x)); } }
    if let Some(x) = repo { what.push("repo".into()); if x.is_empty() { o.remove("repo"); } else { o.insert("repo".into(), serde_json::json!(x)); } }
    if let Some(x) = gsc_site { what.push("Search Console site".into()); if x.is_empty() { o.remove("gsc_site"); } else { o.insert("gsc_site".into(), serde_json::json!(x)); } }
    if let Some(x) = category { what.push("category".into()); if x.is_empty() { o.remove("category"); } else { o.insert("category".into(), serde_json::json!(x)); } }
    if let Some(x) = repo_path { what.push("repo folder".into()); if x.is_empty() { o.remove("repo_path"); } else { o.insert("repo_path".into(), serde_json::json!(x.trim())); } }
    // Approval 1: you approve the plan. The project then goes to Daily work and its gaps reach the to-do.
    let mut stage = stage;
    if let Some(a) = plan_approved {
        if a {
            o.insert("plan_approved".into(), serde_json::json!(today()));
            what.push("plan approved".into());
            if o.get("stage").and_then(|x| x.as_u64()).unwrap_or(0) < 3 && stage.is_none() { stage = Some(3); }
        } else {
            o.remove("plan_approved");
            what.push("plan approval taken back".into());
        }
    }
    if let Some(x) = stage {
        what.push(format!("stage {x}"));
        o.insert("stage".into(), serde_json::json!(x));
        let mut dates = o.get("stage_dates").cloned().filter(|d| d.is_object()).unwrap_or_else(|| serde_json::json!({}));
        dates.as_object_mut().unwrap().insert(x.to_string(), serde_json::json!(today()));
        o.insert("stage_dates".into(), dates);
    }
    let out = e.clone();
    write_json_atomic(&p, &v)?;
    write_audit(&t, &[("Action", "project_set"), ("Target", id.as_str()), ("Note", &what.join(", "))]);
    Ok(out)
}

fn str_list(v: &serde_json::Value, key: &str) -> Vec<String> {
    v.get(key).and_then(|x| x.as_array()).map(|a| a.iter().filter_map(|x| x.as_str()).map(|x| x.chars().take(200).collect()).collect()).unwrap_or_default()
}

fn repo_ok(r: &str) -> bool {
    let mut it = r.split('/');
    let ok = |x: Option<&str>| x.map(|x| !x.is_empty() && x.len() <= 100 && x.chars().all(|c| c.is_ascii_alphanumeric() || "._-".contains(c))).unwrap_or(false);
    ok(it.next()) && ok(it.next()) && it.next().is_none()
}

fn repo_path_ok(p: &str) -> bool {
    let p = p.trim();
    !p.is_empty() && p.len() <= 260 && !p.chars().any(|c| c.is_control() || "\"<>|?*".contains(c))
        && (p.starts_with('/') || p.chars().nth(1) == Some(':')) && !p.split(['\\', '/']).any(|x| x == "..")
}

/// Pull requests the app opened from approved pull_request drafts (state\\prs.json, by "date|file").
#[tauri::command]
fn list_prs(app: AppHandle, state: State<AppState>) -> serde_json::Value {
    let v = read_json_bom(&team(&app, &state).join("state").join("prs.json"));
    if v.is_object() { v } else { serde_json::json!({}) }
}

/// Open the PR: pushes the approved pull_request draft as a branch claude/<slug> and opens a draft PR (open-pr.ps1).
#[tauri::command]
fn open_pr(app: AppHandle, state: State<AppState>, date: String, file: String) -> Result<u64, String> {
    if !valid_date(&date) || !safe_name(&file) || !file.ends_with(".json") {
        return Err("Bad draft reference.".into());
    }
    let t = team(&app, &state);
    let text = fs::read_to_string(t.join("outbox").join("drafts").join(&date).join(&file)).map_err(|e| format!("Draft not found: {e}"))?;
    let v: serde_json::Value = serde_json::from_str(text.trim_start_matches('\u{feff}')).map_err(|e| format!("Draft is not valid JSON: {e}"))?;
    if jstr(&v, "kind") != "pull_request" {
        return Err("Only pull_request drafts open a PR.".into());
    }
    let label = format!("Open the PR: {} ({})", jstr(&v, "subject"), jstr(&v, "branch"));
    start(app, &state, "open-pr", vec!["-Date".into(), date, "-File".into(), file], label, None)
}

/// Merge: merges the PR open-pr.ps1 opened for this draft (merge-pr.ps1). The app asks you first.
#[tauri::command]
fn merge_pr(app: AppHandle, state: State<AppState>, date: String, file: String) -> Result<u64, String> {
    if !valid_date(&date) || !safe_name(&file) || !file.ends_with(".json") {
        return Err("Bad draft reference.".into());
    }
    let key = format!("{date}|{file}");
    let prs = read_json_bom(&team(&app, &state).join("state").join("prs.json"));
    let n = prs.get(&key).and_then(|p| p.get("number")).and_then(|x| x.as_u64()).unwrap_or(0);
    if n == 0 {
        return Err("No open PR for this draft yet. Press Open the PR first, or merge it on GitHub.".into());
    }
    start(app, &state, "merge-pr", vec!["-Date".into(), date, "-File".into(), file], format!("Merge PR #{n}"), None)
}

/// Replaces a project's gap list (you add, edit or tick gaps on the project page).
#[tauri::command]
fn set_gaps(app: AppHandle, state: State<AppState>, id: String, gaps: Vec<Gap>) -> Result<(), String> {
    if !target_id_ok(&id) || gaps.len() > 300 {
        return Err("Bad project.".into());
    }
    if let Some(g) = gaps.iter().find(|g| !gap_ok(g)) {
        return Err(format!("Check this gap: {}", g.title.chars().take(60).collect::<String>()));
    }
    let t = team(&app, &state);
    let p = projects_path(&t);
    let mut v = read_json_bom(&p);
    let e = v.get_mut(&id).and_then(|x| x.as_object_mut()).ok_or("Save the project first.")?;
    e.insert("gaps".into(), serde_json::to_value(&gaps).map_err(|e| e.to_string())?);
    write_json_atomic(&p, &v)?;
    write_audit(&t, &[("Action", "project_gaps"), ("Target", id.as_str()), ("Note", &format!("{} gap(s)", gaps.len()))]);
    Ok(())
}

/// Reads gaps from the newest audit report for this project (outbox\\reports\\*-<id>-gaps.md), lines like
/// "- [P1] Homepage images have no size | 1 | lead-developer", and adds the new ones (same title = same gap).
#[tauri::command]
fn import_gaps(app: AppHandle, state: State<AppState>, id: String) -> Result<serde_json::Value, String> {
    if !target_id_ok(&id) {
        return Err("Bad project.".into());
    }
    let t = team(&app, &state);
    let dir = t.join("outbox").join("reports");
    let suffix = format!("-{id}-gaps.md");
    let mut files: Vec<String> = fs::read_dir(&dir).map_err(|_| "No reports yet. Run the audit first.".to_string())?
        .filter_map(|e| e.ok()).map(|e| e.file_name().to_string_lossy().to_string()).filter(|n| n.ends_with(&suffix)).collect();
    files.sort();
    let name = files.pop().ok_or(format!("No audit report for {id} yet (outbox\\reports\\<date>{suffix}). Run the audit first."))?;
    let text = String::from_utf8_lossy(&fs::read(dir.join(&name)).map_err(|e| e.to_string())?).to_string();
    let found = parse_gaps(&text);
    let p = projects_path(&t);
    let mut v = read_json_bom(&p);
    let e = v.get_mut(&id).and_then(|x| x.as_object_mut()).ok_or("Save the project first.")?;
    let mut gaps: Vec<Gap> = e.get("gaps").cloned().and_then(|g| serde_json::from_value(g).ok()).unwrap_or_default();
    let mut added = 0;
    for g in found {
        if gaps.len() >= 300 { break; }
        if gaps.iter().any(|x| x.title.eq_ignore_ascii_case(&g.title)) { continue; }
        let mut g = g;
        g.id = format!("gap-{}-{}", gaps.len() + 1, chrono::Local::now().format("%H%M%S"));
        gaps.push(g);
        added += 1;
    }
    e.insert("gaps".into(), serde_json::to_value(&gaps).map_err(|e| e.to_string())?);
    if e.get("stage").and_then(|x| x.as_u64()).unwrap_or(0) < 2 && added > 0 {
        e.insert("stage".into(), serde_json::json!(2));
    }
    write_json_atomic(&p, &v)?;
    write_audit(&t, &[("Action", "project_gaps"), ("Target", id.as_str()), ("File", name.as_str()), ("Note", &format!("{added} gap(s) imported"))]);
    Ok(serde_json::json!({ "report": name, "added": added, "total": gaps.len() }))
}

fn parse_gaps(text: &str) -> Vec<Gap> {
    let mut out = vec![];
    for line in text.lines() {
        let l = line.trim();
        let Some(rest) = l.strip_prefix("- [") else { continue };
        let Some((pri, rest)) = rest.split_once(']') else { continue };
        let pri = pri.trim().to_uppercase();
        if !TODO_PRIORITIES.contains(&pri.as_str()) { continue; }
        let parts: Vec<&str> = rest.split('|').map(|x| x.trim()).collect();
        let title: String = parts.first().copied().unwrap_or("").chars().filter(|c| !c.is_control()).take(200).collect();
        if title.is_empty() { continue; }
        let days = parts.get(1).and_then(|d| d.trim_end_matches(|c: char| !c.is_ascii_digit()).parse::<u32>().ok()).unwrap_or(1).min(365);
        let lead = parts.get(2).map(|x| x.to_string()).filter(|x| x.starts_with("lead-") && x.len() <= 40 && x.chars().all(|c| c.is_ascii_lowercase() || c == '-')).unwrap_or_else(|| "lead-engineer".into());
        out.push(Gap { id: "gap-x".into(), title, priority: pri, days, lead, status: "pending".into() });
    }
    out
}

// ---------- Playbook data for a project: exports you save, reports the lead wrote, Search Console weeks ----------

/// Where you save a project's exports, by playbook (ai-team\\inbox\\<area>\\<project>\\).
fn playbook_area(playbook: &str) -> &'static str {
    match playbook {
        "Store launch" | "Amazon selling" => "ecommerce",
        "Client hunt" | "Business growth" => "growth",
        "Marketing" => "marketing",
        "Web build" => "dev",
        "Research" => "research",
        _ => "seo",
    }
}

/// Data a playbook can read, with the words that mark its export files. needs = what you set up once.
const SEO_SOURCES: &[(&str, &str, &[&str], &str)] = &[
    ("gsc", "Search Console", &["dates", "queries", "pages", "search-console", "gsc", "coverage", "links"], "Automatic every Sunday once you connect Search Console (scripts\\gsc-auth.ps1, once), or Settings > Scripts > gsc-pull now. By hand: Search Console > Performance > Export > CSV, unzip into the folder."),
    ("ga4", "Google Analytics 4", &["ga4", "analytics"], "GA4 > Reports > Share > Download CSV into the folder."),
    ("bing", "Bing Webmaster", &["bing"], "Bing Webmaster Tools > Search Performance > Export into the folder."),
    ("backlinks", "Ahrefs or Semrush (optional, paid)", &["ahrefs", "semrush", "backlink"], "Optional: connect the Ahrefs tools or save a backlink export. Search Console Links covers the basics."),
];

const GROWTH_SOURCES: &[(&str, &str, &[&str], &str)] = &[
    ("numbers", "Revenue, clients and pipeline figures", &["revenue", "sales", "pipeline", "clients", "kpi", "numbers"], "Save a CSV or note with monthly revenue, clients, prices and pipeline. The plan's targets start from it; without it they are work targets."),
];
const ECOMMERCE_SOURCES: &[(&str, &str, &[&str], &str)] = &[
    ("orders", "Shopify orders export", &["orders"], "Shopify admin > Orders > Export > all orders, CSV, into the folder (it draws Sales by week). A Shopify Admin API key would make it automatic later: needs setup."),
    ("products", "Shopify products or inventory export", &["products", "inventory"], "Shopify admin > Products > Export, CSV (stock and prices for the stock watch)."),
    ("amazon", "Amazon Seller Central reports", &["businessreport", "business-report", "amazon", "fba", "asin"], "Seller Central > Reports > Business Reports and Inventory, CSV. Listing changes by API need SP-API developer registration: needs setup."),
    ("research", "Helium 10 or Jungle Scout (paid)", &["helium", "jungle", "blackbox", "cerebro", "xray"], "Paid tool for Amazon sales estimates. Without it the research gives no unit or revenue figures."),
];
const MARKETING_SOURCES: &[(&str, &str, &[&str], &str)] = &[
    ("social", "LinkedIn or Facebook Page insights", &["linkedin", "facebook", "meta", "insights", "page"], "LinkedIn Page > Analytics > Export, or Meta Business Suite > Insights > Export, into the folder."),
    ("ads", "Ad results (optional)", &["ads", "campaign", "google-ads"], "Only once an ad test runs: export the campaign report into the folder."),
];

fn file_day(p: &Path) -> String {
    fs::metadata(p).and_then(|m| m.modified()).map(|t| chrono::DateTime::<chrono::Local>::from(t).format("%Y-%m-%d").to_string()).unwrap_or_default()
}

/// Search Console "Dates.csv" (Date, Clicks, Impressions, CTR, Position) summed by week (Monday start), newest last.
fn gsc_weeks(text: &str) -> Vec<serde_json::Value> {
    let mut rdr = csv::ReaderBuilder::new().flexible(true).from_reader(text.trim_start_matches('\u{feff}').as_bytes());
    let Ok(h) = rdr.headers().cloned() else { return vec![] };
    let col = |name: &str| h.iter().position(|x| x.trim().eq_ignore_ascii_case(name));
    let (Some(cd), Some(cc), Some(ci)) = (col("Date"), col("Clicks"), col("Impressions")) else { return vec![] };
    let cp = col("Position");
    let mut weeks: std::collections::BTreeMap<String, (u64, u64, f64, u32)> = std::collections::BTreeMap::new();
    for r in rdr.records().flatten() {
        let Some(d) = r.get(cd).and_then(|d| chrono::NaiveDate::parse_from_str(d.trim(), "%Y-%m-%d").ok()) else { continue };
        let num = |i: usize| r.get(i).map(|x| x.trim().replace(',', "")).and_then(|x| x.parse::<f64>().ok());
        let (Some(c), Some(im)) = (num(cc), num(ci)) else { continue };
        use chrono::Datelike;
        let start = d - chrono::Duration::days(d.weekday().num_days_from_monday() as i64);
        let e = weeks.entry(start.format("%Y-%m-%d").to_string()).or_insert((0, 0, 0.0, 0));
        e.0 += c as u64;
        e.1 += im as u64;
        if let Some(pos) = cp.and_then(num) { e.2 += pos * im; }
        e.3 += 1;
    }
    let all: Vec<_> = weeks.into_iter().collect();
    let skip = all.len().saturating_sub(16);
    all.into_iter().skip(skip).map(|(w, (c, im, pw, days))| serde_json::json!({
        "week": w, "clicks": c, "impressions": im, "days": days,
        "position": if im > 0 && cp.is_some() { serde_json::json!(((pw / im as f64) * 10.0).round() / 10.0) } else { serde_json::Value::Null },
    })).collect()
}

/// Shopify "orders_export.csv": orders and revenue by week (Monday start), one row per order (its first line item row
/// carries Total; later rows of the same order have it empty). Cancelled or refunded orders are left out of revenue.
fn shopify_weeks(text: &str) -> Vec<serde_json::Value> {
    let mut rdr = csv::ReaderBuilder::new().flexible(true).from_reader(text.trim_start_matches('\u{feff}').as_bytes());
    let Ok(h) = rdr.headers().cloned() else { return vec![] };
    let col = |name: &str| h.iter().position(|x| x.trim().eq_ignore_ascii_case(name));
    let (Some(cn), Some(ct), Some(cc)) = (col("Name"), col("Total"), col("Created at")) else { return vec![] };
    let (cf, ccur) = (col("Financial Status"), col("Currency"));
    let mut seen = std::collections::HashSet::new();
    let mut weeks: std::collections::BTreeMap<String, (u32, f64)> = std::collections::BTreeMap::new();
    let mut currency = String::new();
    for r in rdr.records().flatten() {
        let name = r.get(cn).unwrap_or("").trim().to_string();
        let total = r.get(ct).unwrap_or("").trim().replace(',', "");
        if name.is_empty() || total.is_empty() || !seen.insert(name) { continue; }
        let Some(d) = r.get(cc).and_then(|x| x.trim().get(..10)).and_then(|x| chrono::NaiveDate::parse_from_str(x, "%Y-%m-%d").ok()) else { continue };
        let Ok(t) = total.parse::<f64>() else { continue };
        if currency.is_empty() { currency = ccur.and_then(|i| r.get(i)).unwrap_or("").trim().chars().take(5).collect(); }
        let st = cf.and_then(|i| r.get(i)).unwrap_or("").trim().to_lowercase();
        use chrono::Datelike;
        let start = d - chrono::Duration::days(d.weekday().num_days_from_monday() as i64);
        let e = weeks.entry(start.format("%Y-%m-%d").to_string()).or_insert((0, 0.0));
        e.0 += 1;
        if !["refunded", "voided"].contains(&st.as_str()) { e.1 += t; }
    }
    let all: Vec<_> = weeks.into_iter().collect();
    let skip = all.len().saturating_sub(16);
    all.into_iter().skip(skip).map(|(w, (n, rev))| serde_json::json!({ "week": w, "orders": n, "revenue": (rev * 100.0).round() / 100.0, "currency": currency })).collect()
}

/// For one project: the folder for its exports, which data sources are there or still need setup, the newest
/// playbook reports (scope, gaps, plan, measure, report) and Search Console clicks by week. Read only.
#[tauri::command]
fn project_sources(app: AppHandle, state: State<AppState>, id: String) -> Result<serde_json::Value, String> {
    if !target_id_ok(&id) {
        return Err("Bad project.".into());
    }
    let t = team(&app, &state);
    let meta = read_json_bom(&projects_path(&t));
    let book = meta.get(&id).map(|m| jstr(m, "playbook")).unwrap_or_default();
    let area = playbook_area(&book);
    let dir = t.join("inbox").join(area).join(&id);
    let mut files: Vec<(String, PathBuf)> = fs::read_dir(&dir).map(|rd| rd.filter_map(|e| e.ok())
        .filter(|e| e.path().is_file()).map(|e| (e.file_name().to_string_lossy().to_string(), e.path())).collect()).unwrap_or_default();
    files.sort_by(|a, b| file_day(&b.1).cmp(&file_day(&a.1)).then(a.0.cmp(&b.0)));
    let list: &[(&str, &str, &[&str], &str)] = match area { "seo" => SEO_SOURCES, "growth" => GROWTH_SOURCES, "marketing" => MARKETING_SOURCES, "ecommerce" => ECOMMERCE_SOURCES, _ => &[] };
    let sources: Vec<serde_json::Value> = if !list.is_empty() {
        list.iter().map(|(key, label, words, needs)| {
            let hit = files.iter().find(|(n, _)| { let l = n.to_lowercase(); words.iter().any(|w| l.contains(w)) });
            serde_json::json!({ "key": key, "label": label, "found": hit.is_some(), "file": hit.map(|h| h.0.clone()), "date": hit.map(|h| file_day(&h.1)), "needs": needs })
        }).collect()
    } else { vec![] };
    let weeks = files.iter().find(|(n, _)| n.to_lowercase().starts_with("dates") && n.to_lowercase().ends_with(".csv"))
        .and_then(|(_, p)| fs::read(p).ok()).map(|b| gsc_weeks(&String::from_utf8_lossy(&b))).unwrap_or_default();
    let sales = files.iter().find(|(n, _)| { let l = n.to_lowercase(); l.contains("orders") && l.ends_with(".csv") })
        .and_then(|(_, p)| fs::read(p).ok()).map(|b| shopify_weeks(&String::from_utf8_lossy(&b))).unwrap_or_default();
    let rdir = t.join("outbox").join("reports");
    let mut names: Vec<String> = fs::read_dir(&rdir).map(|rd| rd.filter_map(|e| e.ok()).map(|e| e.file_name().to_string_lossy().to_string()).collect()).unwrap_or_default();
    names.sort();
    // The newest <date>-<project>-kpis.json the lead wrote: one row per numbered goal (now, target, status, source).
    let kpis: Vec<serde_json::Value> = names.iter().rev().find(|n| n.ends_with(&format!("-{id}-kpis.json")))
        .and_then(|n| fs::read(rdir.join(n)).ok())
        .and_then(|b| serde_json::from_str::<serde_json::Value>(String::from_utf8_lossy(&b).trim_start_matches('\u{feff}')).ok())
        .and_then(|v| v.as_array().cloned())
        .map(|a| a.iter().take(30).filter_map(|k| {
            let n = k.get("n").and_then(|x| x.as_u64())?;
            let cut = |key: &str, max: usize| jstr(k, key).chars().map(|c| if c.is_control() { ' ' } else { c }).take(max).collect::<String>();
            let st = jstr(k, "status").to_lowercase();
            let status = if ["done", "on track", "behind", "needs setup", "not started"].contains(&st.as_str()) { st } else { "not started".to_string() };
            Some(serde_json::json!({ "n": n, "now": cut("now", 120), "target": cut("target", 120), "status": status, "source": cut("source", 160) }))
        }).collect())
        .unwrap_or_default();
    let kpi_date = names.iter().rev().find(|n| n.ends_with(&format!("-{id}-kpis.json"))).map(|n| n.chars().take(10).collect::<String>()).unwrap_or_default();
    let mut reports = serde_json::Map::new();
    for kind in ["scope", "gaps", "plan", "measure", "report", "seo-daily"] {
        let suffix = format!("-{id}-{kind}.md");
        if let Some(n) = names.iter().rev().find(|n| n.ends_with(&suffix) && n.len() > suffix.len()) {
            reports.insert(kind.into(), serde_json::json!(n));
        }
    }
    Ok(serde_json::json!({
        "area": area,
        "folder": format!("ai-team\\inbox\\{area}\\{id}"),
        "files": files.iter().take(20).map(|(n, p)| serde_json::json!({ "name": n, "date": file_day(p) })).collect::<Vec<_>>(),
        "sources": sources,
        "reports": reports,
        "gsc_weeks": weeks,
        "kpis": kpis,
        "kpi_date": kpi_date,
        "sales_weeks": sales,
    }))
}

/// Makes the project's export folder (ai-team\\inbox\\<area>\\<project>) and opens it in Explorer.
#[tauri::command]
fn open_project_folder(app: AppHandle, state: State<AppState>, id: String) -> Result<String, String> {
    if !target_id_ok(&id) {
        return Err("Bad project.".into());
    }
    let t = team(&app, &state);
    let book = read_json_bom(&projects_path(&t)).get(&id).map(|m| jstr(m, "playbook")).unwrap_or_default();
    let dir = t.join("inbox").join(playbook_area(&book)).join(&id);
    fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    #[cfg(windows)]
    { let _ = std::process::Command::new("explorer.exe").arg(&dir).spawn(); }
    Ok(dir.to_string_lossy().to_string())
}

/// Opens the tailored CV of one job_application draft (JOB_CV_DIR\\generated\\<cv_pdf>) in your PDF viewer.
#[tauri::command]
fn open_cv(app: AppHandle, state: State<AppState>, date: String, file: String) -> Result<(), String> {
    if !valid_date(&date) || !safe_name(&file) || !file.ends_with(".json") {
        return Err("Bad draft reference.".into());
    }
    let t = team(&app, &state);
    let text = fs::read_to_string(t.join("outbox").join("drafts").join(&date).join(&file)).map_err(|e| format!("Draft not found: {e}"))?;
    let v: serde_json::Value = serde_json::from_str(text.trim_start_matches('\u{feff}')).map_err(|e| format!("Draft is not valid JSON: {e}"))?;
    let name = jstr(&v, "cv_pdf");
    if !safe_name(&name) || !name.ends_with(".pdf") || !name.chars().all(|c| c.is_ascii_alphanumeric() || "._-".contains(c)) {
        return Err("This draft has no tailored CV PDF yet.".into());
    }
    let dir = env_value(&t, "JOB_CV_DIR").ok_or("JOB_CV_DIR is not set in config\\.env.")?;
    let p = PathBuf::from(dir.trim().trim_matches('"')).join("generated").join(&name);
    if !p.is_file() {
        return Err(format!("{name} is not in JOB_CV_DIR\\generated."));
    }
    #[cfg(windows)]
    { let _ = std::process::Command::new("explorer.exe").arg(&p).spawn(); }
    Ok(())
}

/// One value from config\\.env (not a secret: used for folder paths).
fn env_value(team: &Path, key: &str) -> Option<String> {
    let text = fs::read_to_string(team.join("config").join(".env")).ok()?;
    text.lines().filter(|l| !l.trim_start().starts_with('#')).find_map(|l| {
        let (k, v) = l.split_once('=')?;
        (k.trim() == key && !v.trim().is_empty()).then(|| v.trim().to_string())
    })
}

/// Lets a site's agent API publish an AI team post after you approve it (adds or removes "publish" in
/// config\\targets.json). Only for adapter agent-api; the site must also allow it (WEBTRICKER_AGENT_PUBLISH=true).
#[tauri::command]
fn set_target_publish(app: AppHandle, state: State<AppState>, id: String, on: bool) -> Result<(), String> {
    if !target_id_ok(&id) {
        return Err("Bad target.".into());
    }
    let t = team(&app, &state);
    let p = t.join("config").join("targets.json");
    let mut v = read_json_bom(&p);
    let e = v.get_mut(&id).and_then(|x| x.as_object_mut()).ok_or("That target is not in config\\targets.json.")?;
    if !matches!(e.get("adapter").and_then(|a| a.as_str()), Some("agent-api") | Some("wordpress")) {
        return Err("Only a site with its own agent API or WordPress access can publish after your Approve.".into());
    }
    let mut allow: Vec<String> = e.get("allow").and_then(|a| a.as_array())
        .map(|a| a.iter().filter_map(|x| x.as_str()).filter(|x| *x != "publish").map(|x| x.to_string()).collect()).unwrap_or_default();
    if on {
        if !allow.iter().any(|x| x == "draft") {
            return Err("Allow drafts on this target first.".into());
        }
        allow.push("publish".into());
    }
    e.insert("allow".into(), serde_json::json!(allow));
    write_json_atomic(&p, &v)?;
    write_audit(&t, &[("Action", if on { "target_publish_on" } else { "target_publish_off" }), ("Target", id.as_str())]);
    Ok(())
}

/// J26: Live or Practice for one site ("mode" in config\\targets.json: "live" or "dry-run"). Live lets
/// push-target-drafts.ps1 send APPROVED drafts to the site as unpublished drafts (publishing keeps its own switch);
/// Practice only logs what it would send. A copy of the old file is kept as targets.json.bak.
fn target_mode_value(live: bool) -> &'static str { if live { "live" } else { "dry-run" } }
#[tauri::command]
fn set_target_mode(app: AppHandle, state: State<AppState>, id: String, live: bool) -> Result<(), String> {
    if !target_id_ok(&id) { return Err("Bad target.".into()); }
    let t = team(&app, &state);
    let p = t.join("config").join("targets.json");
    if let Ok(b) = fs::read(&p) { let _ = fs::write(t.join("config").join("targets.json.bak"), b); }
    let mut v = read_json_bom(&p);
    let e = v.get_mut(&id).and_then(|x| x.as_object_mut()).ok_or("That target is not in config\\targets.json.")?;
    if live && !matches!(e.get("adapter").and_then(|a| a.as_str()), Some("agent-api") | Some("wordpress")) {
        return Err("Only a site with its own agent API or WordPress access can be live: the others take drafts by hand.".into());
    }
    e.insert("mode".into(), serde_json::json!(target_mode_value(live)));
    write_json_atomic(&p, &v)?;
    write_audit(&t, &[("Action", if live { "target_live" } else { "target_practice" }), ("Target", id.as_str())]);
    Ok(())
}

/// The website plans a target runs. No "schedule" key: sites the team can write drafts to get both (as run-plan.ps1).
fn target_schedule(cfg: &serde_json::Value) -> Vec<String> {
    match cfg.get("schedule").and_then(|s| s.as_array()) {
        Some(a) => a.iter().filter_map(|x| x.as_str()).filter(|x| SITE_PLANS.contains(x)).map(|x| x.to_string()).collect(),
        None if cfg.get("schedule").is_none() && ["agent-api", "wordpress"].contains(&jstr(cfg, "adapter").as_str()) => {
            DEFAULT_SITE_PLANS.iter().map(|x| x.to_string()).collect()
        }
        None => vec![],
    }
}

/// Turns one website plan on or off for a site (config\\targets.json "schedule"). Drafts still wait for your Approve;
/// a read-only site keeps them in the app.
#[tauri::command]
fn set_target_schedule(app: AppHandle, state: State<AppState>, id: String, plan: String, on: bool) -> Result<(), String> {
    if !target_id_ok(&id) || !SITE_PLANS.contains(&plan.as_str()) {
        return Err("Bad target or plan.".into());
    }
    let t = team(&app, &state);
    let p = t.join("config").join("targets.json");
    let mut v = read_json_bom(&p);
    let e = v.get_mut(&id).and_then(|x| x.as_object_mut()).ok_or("That target is not in config\\targets.json.")?;
    if e.get("type").and_then(|x| x.as_str()) != Some("site") {
        return Err("Website plans are for sites only.".into());
    }
    let cfg = serde_json::Value::Object(e.clone());
    let mut sched = target_schedule(&cfg);
    sched.retain(|x| x != &plan);
    if on {
        sched.push(plan.clone());
    }
    sched.sort_by_key(|x| SITE_PLANS.iter().position(|p| p == x));
    e.insert("schedule".into(), serde_json::json!(sched));
    write_json_atomic(&p, &v)?;
    write_audit(&t, &[("Action", if on { "target_plan_on" } else { "target_plan_off" }), ("Target", id.as_str()), ("Note", plan.as_str())]);
    Ok(())
}

/// Pauses or resumes one target (config\\targets.json "paused"). A paused project gets no scheduled runs.
#[tauri::command]
fn set_target_paused(app: AppHandle, state: State<AppState>, id: String, paused: bool) -> Result<(), String> {
    if !target_id_ok(&id) {
        return Err("Bad target.".into());
    }
    let t = team(&app, &state);
    let p = t.join("config").join("targets.json");
    let mut v = read_json_bom(&p);
    let e = v.get_mut(&id).and_then(|x| x.as_object_mut()).ok_or("That target is not in config\\targets.json.")?;
    e.insert("paused".into(), serde_json::json!(paused));
    write_json_atomic(&p, &v)?;
    write_audit(&t, &[("Action", if paused { "target_paused" } else { "target_resumed" }), ("Target", id.as_str())]);
    Ok(())
}

/// Every item you marked Done (key -> date, title, source). Kept 60 days.
#[tauri::command]
fn done_list(app: AppHandle, state: State<AppState>) -> serde_json::Value {
    let v = read_json_bom(&team(&app, &state).join("state").join("done.json"));
    if v.is_object() { v } else { serde_json::json!({}) }
}

/// Marks a plan item Done (or not). A Plan_3_6M item also queues a tracker update (Done? column), which
/// push-tracker.ps1 sends if you approved the Plan_3_6M tab.
#[tauri::command]
fn mark_done(app: AppHandle, state: State<AppState>, key: String, title: String, source: String, done: bool) -> Result<bool, String> {
    if !done_key_ok(&key) || title.len() > 2000 || !["90d_task", "90d_job", "90d_schedule", "plan", "draft"].contains(&source.as_str()) {
        return Err("Bad item.".into());
    }
    let t = team(&app, &state);
    let p = t.join("state").join("done.json");
    let mut v = read_json_bom(&p);
    if !v.is_object() {
        v = serde_json::json!({});
    }
    let day = today();
    let obj = v.as_object_mut().unwrap();
    let cutoff = (chrono::Local::now().date_naive() - chrono::Duration::days(60)).format("%Y-%m-%d").to_string();
    obj.retain(|_, x| jstr(x, "date") >= cutoff);
    let mut queued = false;
    if done {
        obj.insert(key.clone(), serde_json::json!({ "date": day, "title": title, "source": source, "at": chrono::Local::now().format("%H:%M").to_string() }));
        if source == "plan" {
            let line = serde_json::json!({ "event": "plan_done", "key": format!("plan|{title}"), "date": day, "fields": { "title": title, "date": day } });
            let q = t.join("state").join("tracker-queue.jsonl");
            use std::io::Write;
            let mut f = fs::OpenOptions::new().create(true).append(true).open(&q).map_err(|e| e.to_string())?;
            writeln!(f, "{line}").map_err(|e| e.to_string())?;
            queued = true;
        }
    } else {
        obj.remove(&key);
    }
    write_json_atomic(&p, &v)?;
    write_audit(&t, &[("Action", if done { "plan_done" } else { "plan_not_done" }), ("File", source.as_str()), ("Note", &title.chars().take(150).collect::<String>())]);
    Ok(queued)
}

/// Saves today's progress (items due today, how many done) for the graph on Today.
#[tauri::command]
fn save_progress(app: AppHandle, state: State<AppState>, date: String, total: u32, done: u32, parts: serde_json::Value) -> Result<(), String> {
    if !valid_date(&date) || done > total || total > 10000 {
        return Err("Bad progress.".into());
    }
    let p = team(&app, &state).join("state").join("progress").join(format!("{date}.json"));
    write_json_atomic(&p, &serde_json::json!({ "date": date, "total": total, "done": done, "parts": parts, "saved_at": chrono::Local::now().format("%H:%M").to_string() }))
}

/// The last `days` days of saved progress, oldest first (days with nothing saved are left out).
#[tauri::command]
fn list_progress(app: AppHandle, state: State<AppState>, days: Option<u32>) -> Vec<serde_json::Value> {
    let dir = team(&app, &state).join("state").join("progress");
    let days = days.unwrap_or(30).clamp(1, 120) as i64;
    let now = chrono::Local::now().date_naive();
    let mut out = vec![];
    for i in (0..days).rev() {
        let d = (now - chrono::Duration::days(i)).format("%Y-%m-%d").to_string();
        let v = read_json_bom(&dir.join(format!("{d}.json")));
        if v.is_object() {
            out.push(v);
        }
    }
    out
}

// ---------- Comment threads (1 Jan): they replied to your comment, the team drafts your next reply ----------
// LinkedIn doesn't let the app read replies on other people's posts, so you paste their reply (and the comment's
// link). It is kept in state\comment-threads\<id>.json with the draft it answers; the lead's next draft carries
// thread_id (the runner sets it from the task's THREAD: line), so its card shows the whole thread. The app never
// posts: Approve, copy & open copies your reply and opens the page, you paste it and press I replied.
fn thread_id_ok(id: &str) -> bool {
    id.starts_with('t') && (8..=40).contains(&id.len()) && id[1..].chars().all(|c| c.is_ascii_hexdigit() || c == '-')
}
fn li_account_norm(a: &str) -> &'static str {
    match a.trim().to_lowercase().as_str() { "company" | "webtricker" | "page" => "company", "personal" | "mosharaf" => "personal", _ => "" }
}
fn thread_record(t: &Path, id: &str) -> serde_json::Value {
    if !thread_id_ok(id) { return serde_json::Value::Null; }
    read_json_bom(&t.join("state").join("comment-threads").join(format!("{id}.json")))
}
/// The draft a "date|file" reference names (only inside outbox\drafts\<date>\).
fn draft_by_ref(t: &Path, r: &str) -> Option<serde_json::Value> {
    let (d, f) = r.split_once('|')?;
    if !valid_date(d) || !safe_name(f) || !f.ends_with(".json") { return None; }
    let s = fs::read_to_string(t.join("outbox").join("drafts").join(d).join(f)).ok()?;
    serde_json::from_str(s.trim_start_matches('\u{feff}')).ok()
}
fn clip(s: &str, n: usize) -> String { s.chars().take(n).collect() }
/// The messages before this draft, oldest first: {who: "me"|"them", text, at}.
fn comment_thread(t: &Path, v: &serde_json::Value, depth: u32) -> Vec<serde_json::Value> {
    if depth > 8 { return vec![]; }
    let rec = thread_record(t, &jstr(v, "thread_id"));
    if rec.is_null() { return vec![]; }
    let mut out = vec![];
    let parent = jstr(&rec, "parent");
    if let Some(p) = draft_by_ref(t, &parent) {
        out.extend(comment_thread(t, &p, depth + 1));
        out.push(serde_json::json!({ "who": "me", "text": clip(&jstr(&p, "body"), 1500), "at": parent.split('|').next().unwrap_or("") }));
    }
    out.push(serde_json::json!({ "who": "them", "text": clip(&jstr(&rec, "their_reply"), 3000), "at": jstr(&rec, "at") }));
    out
}

/// "They replied": saves their reply (pasted) with the draft it answers, if any, and returns the thread so far,
/// for the next reply's task. Reads and writes only this PC's files; nothing is posted.
#[tauri::command]
fn comment_thread_start(app: AppHandle, state: State<AppState>, date: Option<String>, file: Option<String>, reply: String, url: String, account: String) -> Result<serde_json::Value, String> {
    let t = team(&app, &state);
    let reply: String = reply.replace("\r\n", "\n").chars().filter(|c| !c.is_control() || *c == '\n').collect::<String>().trim().to_string();
    if reply.is_empty() { return Err("Paste their reply first.".into()); }
    if reply.chars().count() > 3000 { return Err("Their reply is 3000 characters at most.".into()); }
    let url = url.trim().to_string();
    if !url.is_empty() && (!url.starts_with("https://") || url.chars().any(|c| c.is_whitespace())) { return Err("The link must start with https://".into()); }
    let acct = li_account_norm(&account);
    if acct.is_empty() { return Err("Pick which account: Mosharaf or the Webtricker page.".into()); }
    let parent = match (date.unwrap_or_default(), file.unwrap_or_default()) {
        (d, f) if !d.is_empty() && !f.is_empty() => { let r = format!("{d}|{f}"); if draft_by_ref(&t, &r).is_none() { return Err("That draft is gone.".into()); } r }
        _ => String::new(),
    };
    let now = chrono::Local::now();
    let id = format!("t{}-{:04x}", now.format("%Y%m%d%H%M%S"), (now.timestamp_subsec_nanos() ^ std::process::id()) & 0xffff);
    let rec = serde_json::json!({ "id": id, "parent": parent, "account": acct, "their_reply": reply, "url": url, "at": now.format("%Y-%m-%d %H:%M").to_string() });
    let dir = t.join("state").join("comment-threads");
    fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    fs::write(dir.join(format!("{id}.json")), serde_json::to_vec_pretty(&rec).map_err(|e| e.to_string())?).map_err(|e| e.to_string())?;
    let p = draft_by_ref(&t, &parent).unwrap_or(serde_json::Value::Null);
    let thread = comment_thread(&t, &serde_json::json!({ "thread_id": id }), 0);
    write_audit(&t, &[("Action", "comment_thread"), ("File", parent.as_str()), ("Note", &format!("{acct}, {} characters", reply.chars().count()))]);
    Ok(serde_json::json!({ "id": id, "account": acct, "url": if url.is_empty() { jstr(&p, "target_url") } else { url },
        "agent": jstr(&p, "agent"), "to_name": jstr(&p, "to_name"), "kind": jstr(&p, "kind"), "thread": thread }))
}

// ---------- "I did it": work you did yourself (sent, posted, applied, connected, bids, SEO and client work) ----------
//
// Each press adds one line to state\work-log.jsonl (for the Work tab's counts) and queues one tracker event in
// state\tracker-queue.jsonl, which push-tracker.ps1 sends by the rules in config\tracker-rules.json (only to tabs you
// approved). Nothing here sends, posts or applies: you did that yourself; this only records it.

/// Kinds you can log, and the tracker event each one queues.
const WORK_KINDS: &[(&str, &str)] = &[
    ("whatsapp", "work_whatsapp"),
    ("applied", "work_applied"),
    ("posted", "work_posted"),
    ("connected", "work_connected"),
    ("hunt", "work_hunt"),
    ("seo", "work_seo"),
    ("client_work", "work_seo"),
    ("call", "work_hunt"),
    ("won", "work_hunt"),
    ("lead", "work_lead"),
    // 1 Jan retest: the 10th to 12th buttons.
    ("proposal", "work_hunt"),
    ("link", "work_seo"),
    ("reply", "work_hunt"),
    ("comment_reply", "work_hunt"),
];
/// Fields a work entry may carry (anything else is dropped).
const WORK_FIELDS: &[&str] = &[
    "name", "email", "phone", "company", "role", "platform", "link", "hook", "url", "site", "task", "type", "status",
    "hours", "notes", "touch", "action", "next_date", "next_action", "lead", "draft", "country", "website", "source",
    "amount", "subject", "account",
];

fn work_kind_event(kind: &str) -> Option<&'static str> {
    WORK_KINDS.iter().find(|(k, _)| *k == kind).map(|(_, e)| *e)
}

/// One line of text, at most 500 characters, no control characters.
fn work_text(v: &serde_json::Value) -> String {
    let s = match v {
        serde_json::Value::String(s) => s.clone(),
        serde_json::Value::Number(n) => n.to_string(),
        _ => String::new(),
    };
    s.chars().map(|c| if c.is_control() { ' ' } else { c }).collect::<String>().trim().chars().take(500).collect()
}

fn work_id_ok(id: &str) -> bool {
    id.starts_with('w') && (8..=40).contains(&id.len()) && id.chars().all(|c| c.is_ascii_alphanumeric() || c == '-')
}

/// Builds the entry for one press: today (or a date up to 30 days back), the kind's own defaults, cleaned fields.
fn build_work_entry(kind: &str, fields: &serde_json::Value, now: chrono::DateTime<chrono::Local>, id: String) -> Result<serde_json::Value, String> {
    let event = work_kind_event(kind).ok_or("Unknown kind of work.")?;
    let mut f = serde_json::Map::new();
    if let Some(o) = fields.as_object() {
        for (k, v) in o {
            if WORK_FIELDS.contains(&k.as_str()) {
                let t = work_text(v);
                if !t.is_empty() {
                    f.insert(k.clone(), serde_json::Value::String(t));
                }
            }
        }
    }
    let today_s = now.format("%Y-%m-%d").to_string();
    let date = fields.get("date").map(work_text).filter(|d| valid_date(d)).unwrap_or_else(|| today_s.clone());
    let back = (now.date_naive() - chrono::Duration::days(30)).format("%Y-%m-%d").to_string();
    if date > today_s || date < back {
        return Err("The date must be today or up to 30 days back.".into());
    }
    let need: &[&str] = match kind {
        "whatsapp" => &["name"],
        "applied" => &["company"],
        "posted" => &["platform"],
        "connected" => &["url"],
        "hunt" => &["platform", "lead"],
        "seo" | "client_work" => &["site", "task"],
        "lead" => &["company"],
        "call" | "won" | "proposal" | "reply" => &["lead"],
        "link" => &["site", "url"],
        "comment_reply" => &["platform"],
        _ => &[],
    };
    for n in need {
        if !f.contains_key(*n) && !(kind == "posted" && f.contains_key("draft")) {
            return Err(format!("Fill in {n}."));
        }
    }
    if kind == "connected" && !jstr(&serde_json::Value::Object(f.clone()), "url").starts_with("https://") {
        return Err("The LinkedIn profile link must start with https://".into());
    }
    if kind == "link" && !jstr(&serde_json::Value::Object(f.clone()), "url").starts_with("http") {
        return Err("The link's page must start with https://".into());
    }
    let d0 = chrono::NaiveDate::parse_from_str(&date, "%Y-%m-%d").map_err(|e| e.to_string())?;
    let put = |f: &mut serde_json::Map<String, serde_json::Value>, k: &str, v: String| {
        f.entry(k.to_string()).or_insert(serde_json::Value::String(v));
    };
    match kind {
        "whatsapp" => {
            put(&mut f, "touch", "1".into());
            put(&mut f, "next_action", "Wait for reply on WhatsApp".into());
            put(&mut f, "next_date", (d0 + chrono::Duration::days(3)).format("%Y-%m-%d").to_string());
        }
        "applied" => {
            put(&mut f, "role", "(see link)".into());
            put(&mut f, "follow_up", (d0 + chrono::Duration::days(7)).format("%Y-%m-%d").to_string());
        }
        "hunt" => {
            put(&mut f, "action", "Bid or DM".into());
            put(&mut f, "status", "Sent (you)".into());
        }
        "seo" => put(&mut f, "type", "SEO".into()),
        "client_work" => {
            f.insert("type".into(), serde_json::Value::String("Client work".into()));
        }
        // Sent a proposal or quote: a client-hunt row, the pipeline's proposal step, a follow-up in 3 days.
        "proposal" => {
            f.insert("action".into(), serde_json::Value::String("Sent a proposal or quote".into()));
            let amt = jstr(&serde_json::Value::Object(f.clone()), "amount");
            if !amt.is_empty() {
                let n = jstr(&serde_json::Value::Object(f.clone()), "notes");
                f.insert("notes".into(), serde_json::Value::String(if n.is_empty() { format!("Quote: {amt}") } else { format!("Quote: {amt}. {n}") }));
            }
            put(&mut f, "platform", "Email".into());
            put(&mut f, "status", "Sent (you)".into());
            put(&mut f, "next_action", "Follow up on the proposal".into());
            put(&mut f, "next_date", (d0 + chrono::Duration::days(3)).format("%Y-%m-%d").to_string());
        }
        // Replied to a comment (from a comment-thread card's I replied): a client-hunt row, counted per account.
        "comment_reply" => {
            let a = li_account_norm(&jstr(&serde_json::Value::Object(f.clone()), "account"));
            let a = if a.is_empty() { "personal" } else { a };
            f.insert("account".into(), serde_json::Value::String(a.into()));
            f.insert("action".into(), serde_json::Value::String(format!("Replied to a comment ({})", if a == "company" { "Webtricker page" } else { "Mosharaf" })));
            put(&mut f, "lead", "(comment thread)".into());
            put(&mut f, "status", "Sent (you)".into());
        }
        // Got a link placed (free guest post or backlink): an SEO_Client_Work row of type Link placed.
        "link" => {
            f.insert("type".into(), serde_json::Value::String("Link placed".into()));
            let task = format!("Link placed on {}", jstr(&serde_json::Value::Object(f.clone()), "site"));
            put(&mut f, "task", task);
            let u = jstr(&serde_json::Value::Object(f.clone()), "url");
            put(&mut f, "link", u);
        }
        // Got a reply on WhatsApp or LinkedIn: the lead counts as replied. With their email, the next mail check
        // holds their follow-ups and the tracker marks them replied (reply_received); without one, a client-hunt row.
        "reply" => {
            f.insert("action".into(), serde_json::Value::String("Got a reply".into()));
            put(&mut f, "platform", "WhatsApp".into());
            put(&mut f, "status", "Replied".into());
            put(&mut f, "next_action", "Answer them".into());
            put(&mut f, "next_date", date.clone());
            let who = jstr(&serde_json::Value::Object(f.clone()), "lead");
            put(&mut f, "name", who);
            let via = jstr(&serde_json::Value::Object(f.clone()), "platform");
            put(&mut f, "subject", format!("{via} reply (you logged it)"));
        }
        _ => {}
    }
    put(&mut f, "status", "Done".into());
    f.insert("date".into(), serde_json::Value::String(date.clone()));
    let event = if kind == "reply" && jstr(&serde_json::Value::Object(f.clone()), "email").contains('@') { "reply_received" } else { event };
    Ok(serde_json::json!({ "id": id, "date": date, "at": now.format("%H:%M").to_string(), "kind": kind, "event": event, "fields": f }))
}

fn work_log_path(t: &Path) -> PathBuf {
    t.join("state").join("work-log.jsonl")
}

fn append_line(p: &Path, v: &serde_json::Value) -> Result<(), String> {
    use std::io::Write;
    if let Some(d) = p.parent() {
        let _ = fs::create_dir_all(d);
    }
    let mut f = fs::OpenOptions::new().create(true).append(true).open(p).map_err(|e| e.to_string())?;
    writeln!(f, "{v}").map_err(|e| e.to_string())
}

/// Entries of the work log from the last `days` days (removed ones left out), oldest first.
fn read_work_log(t: &Path, days: i64) -> Vec<serde_json::Value> {
    let Ok(text) = fs::read_to_string(work_log_path(t)) else { return vec![] };
    let cutoff = (chrono::Local::now().date_naive() - chrono::Duration::days(days.max(1) - 1)).format("%Y-%m-%d").to_string();
    let mut removed = std::collections::HashSet::new();
    let mut out = vec![];
    for line in text.lines() {
        let Ok(v) = serde_json::from_str::<serde_json::Value>(line.trim_start_matches('\u{feff}')) else { continue };
        if let Some(r) = v.get("removed").and_then(|x| x.as_str()) {
            removed.insert(r.to_string());
        } else if jstr(&v, "date") >= cutoff {
            out.push(v);
        }
    }
    out.retain(|v| !removed.contains(&jstr(v, "id")));
    out
}

/// Records one thing you did yourself and queues its tracker update.
#[tauri::command]
fn log_work(app: AppHandle, state: State<AppState>, kind: String, fields: serde_json::Value) -> Result<serde_json::Value, String> {
    let t = team(&app, &state);
    let now = chrono::Local::now();
    let id = format!("w{}-{:04x}", now.format("%Y%m%d%H%M%S"), (now.timestamp_subsec_nanos() ^ std::process::id()) & 0xffff);
    let entry = build_work_entry(&kind, &fields, now, id.clone())?;
    append_line(&work_log_path(&t), &entry)?;
    let dref = jstr(&entry["fields"], "draft");
    if !dref.is_empty() {
        mark_draft_done(&t, &dref);
    }
    let q = serde_json::json!({ "event": entry["event"], "key": format!("work|{id}"), "date": entry["date"], "fields": entry["fields"] });
    append_line(&t.join("state").join("tracker-queue.jsonl"), &q)?;
    let what: String = ["name", "company", "lead", "task", "url", "platform"]
        .iter()
        .map(|k| jstr(&entry["fields"], k))
        .find(|s| !s.is_empty())
        .unwrap_or_default()
        .chars()
        .take(120)
        .collect();
    write_audit(&t, &[("Action", "work_logged"), ("File", kind.as_str()), ("Note", &what)]);
    Ok(entry)
}

/// The work you logged in the last `days` days (default 31), newest first.
#[tauri::command]
fn work_log(app: AppHandle, state: State<AppState>, days: Option<u32>) -> Vec<serde_json::Value> {
    let mut v = read_work_log(&team(&app, &state), days.unwrap_or(31).clamp(1, 120) as i64);
    v.reverse();
    v
}

/// Takes back one entry pressed by mistake. Returns true when its tracker update had not been sent yet (it is now
/// dropped); false when it was already sent (undo that batch in Settings > Tracker if the row should go back).
#[tauri::command]
fn remove_work(app: AppHandle, state: State<AppState>, id: String) -> Result<bool, String> {
    if !work_id_ok(&id) {
        return Err("Bad entry.".into());
    }
    let t = team(&app, &state);
    append_line(&work_log_path(&t), &serde_json::json!({ "removed": id, "at": chrono::Local::now().format("%Y-%m-%d %H:%M").to_string() }))?;
    let key = format!("work|{id}");
    let sync = read_json_bom(&t.join("state").join("tracker-sync.json"));
    let sent = sync
        .get("rule_sent")
        .and_then(|x| x.as_array())
        .map(|a| a.iter().any(|k| k.as_str().map(|s| s.ends_with(&format!("|{key}"))).unwrap_or(false)))
        .unwrap_or(false);
    let qp = t.join("state").join("tracker-queue.jsonl");
    if let Ok(text) = fs::read_to_string(&qp) {
        let kept: Vec<&str> = text
            .lines()
            .filter(|l| serde_json::from_str::<serde_json::Value>(l).map(|v| jstr(&v, "key") != key).unwrap_or(true))
            .collect();
        let tmp = qp.with_extension("jsonl.tmp");
        fs::write(&tmp, kept.join("\n") + if kept.is_empty() { "" } else { "\n" }).map_err(|e| e.to_string())?;
        fs::rename(&tmp, &qp).map_err(|e| e.to_string())?;
    }
    write_audit(&t, &[("Action", "work_removed"), ("File", id.as_str()), ("Note", if sent { "already in the tracker" } else { "before the tracker update" })]);
    Ok(!sent)
}

// ---------- leads import (Work tab): a CSV you picked, into Leads_Final as new rows only ----------

/// Runs scripts\leads-import.ps1 on a CSV the app saved (ai-team/inbox/attachments/<date>/<file>.csv).
#[tauri::command]
fn import_leads(app: AppHandle, state: State<AppState>, path: String) -> Result<u64, String> {
    let r = root(&app, &state);
    if !path.to_lowercase().ends_with(".csv") || !attachment_ok(&r, &path) {
        return Err("Pick a .csv file (in Lead Studio: Export > CSV).".into());
    }
    let full = r.join(path.replace('/', std::path::MAIN_SEPARATOR_STR));
    start(app, &state, "leads-import", vec!["-File".into(), full.to_string_lossy().to_string()], "Import leads".into(), None)
}

/// The last import's counts (state\leads\last-import.json) and how many leads were imported in all.
#[tauri::command]
fn leads_summary(app: AppHandle, state: State<AppState>) -> serde_json::Value {
    let t = team(&app, &state);
    let last = read_json_bom(&t.join("state").join("leads").join("last-import.json"));
    let total = fs::read_to_string(t.join("state").join("leads").join("leads.csv")).map(|s| s.lines().count().saturating_sub(1)).unwrap_or(0);
    serde_json::json!({ "last": last, "total": total })
}

// ---------- open a link in your browser (WhatsApp chats, job pages) on your press ----------

/// Only https links, no spaces, quotes or control characters, at most 3000 characters (a WhatsApp link carries the text).
fn open_link_ok(url: &str) -> bool {
    url.starts_with("https://")
        && url.len() <= 3000
        && url[8..].split(['/', '?', '#']).next().map(|h| !h.is_empty() && h.chars().all(|c| c.is_ascii_alphanumeric() || c == '.' || c == '-')).unwrap_or(false)
        && !url.chars().any(|c| c.is_whitespace() || c.is_control() || c == '"' || c == '\'' || c == '`' || c == '<' || c == '>')
}

/// Opens one https link with your default browser or app (WhatsApp opens wa.me links). Nothing is sent: in WhatsApp
/// you read the message and press Send yourself.
#[tauri::command]
fn open_link(app: AppHandle, state: State<AppState>, url: String) -> Result<(), String> {
    if !open_link_ok(&url) {
        return Err("Only https links can be opened.".into());
    }
    let host: String = url[8..].split(['/', '?', '#']).next().unwrap_or("").chars().take(80).collect();
    write_audit(&team(&app, &state), &[("Action", "link_opened"), ("File", host.as_str()), ("Note", "by you in the app")]);
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        Command::new("rundll32")
            .args(["url.dll,FileProtocolHandler", &url])
            .creation_flags(0x0800_0000)
            .spawn()
            .map_err(|e| format!("Could not open the link: {e}"))?;
        Ok(())
    }
    #[cfg(not(windows))]
    {
        Command::new("xdg-open").arg(&url).spawn().map_err(|e| format!("Could not open the link: {e}"))?;
        Ok(())
    }
}

/// Today's WhatsApp list (state\whatsapp-candidates.json from scripts\whatsapp-candidates.ps1).
#[tauri::command]
fn whatsapp_list(app: AppHandle, state: State<AppState>) -> serde_json::Value {
    read_json_bom(&team(&app, &state).join("state").join("whatsapp-candidates.json"))
}

// ---------- jobs (Work tab): jobs you paste, jobs the team found, and the ones you applied to ----------

/// Saves the job links or notes you pasted as ai-team\inbox\leads\jobs-<today>-<time>.txt (lead-growth reads it).
#[tauri::command]
fn save_jobs(app: AppHandle, state: State<AppState>, text: String) -> Result<String, String> {
    let clean: String = text.chars().filter(|c| !c.is_control() || *c == '\n' || *c == '\r' || *c == '\t').collect();
    let clean = clean.trim();
    if clean.is_empty() {
        return Err("Paste at least one job link or title.".into());
    }
    if clean.len() > 20_000 {
        return Err("That is over 20,000 characters. Paste fewer jobs at a time.".into());
    }
    let t = team(&app, &state);
    let dir = t.join("inbox").join("leads");
    fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    let name = format!("jobs-{}-{}.txt", today(), chrono::Local::now().format("%H%M%S"));
    fs::write(dir.join(&name), clean.replace("\r\n", "\n").replace('\n', "\r\n") + "\r\n").map_err(|e| e.to_string())?;
    write_audit(&t, &[("Action", "jobs_saved"), ("File", name.as_str()), ("Note", &format!("{} line(s)", clean.lines().count()))]);
    Ok(name)
}

/// Saves LinkedIn profile or post links you pasted (Work > LinkedIn today) as ai-team\inbox\linkedin\links-<today>-<time>.txt.
/// The morning pack drafts connection notes for the profiles and comments for the posts; you send them yourself.
#[tauri::command]
fn save_linkedin_links(app: AppHandle, state: State<AppState>, text: String) -> Result<String, String> {
    let lines: Vec<String> = text.lines().map(|l| l.trim().to_string()).filter(|l| !l.is_empty()).collect();
    if lines.is_empty() {
        return Err("Paste at least one LinkedIn profile or post link.".into());
    }
    if lines.len() > 60 || text.len() > 20_000 {
        return Err("Paste 60 links or fewer at a time.".into());
    }
    for l in &lines {
        let url = l.split_whitespace().next().unwrap_or("");
        if !(url.starts_with("https://www.linkedin.com/") || url.starts_with("https://linkedin.com/")) || !web_url_ok(url) {
            return Err(format!("Not a LinkedIn link: {}", l.chars().take(80).collect::<String>()));
        }
    }
    let t = team(&app, &state);
    let dir = t.join("inbox").join("linkedin");
    fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    let name = format!("links-{}-{}.txt", today(), chrono::Local::now().format("%H%M%S"));
    let clean: Vec<String> = lines.iter().map(|l| l.chars().filter(|c| !c.is_control()).collect()).collect();
    fs::write(dir.join(&name), clean.join("\r\n") + "\r\n").map_err(|e| e.to_string())?;
    write_audit(&t, &[("Action", "linkedin_links_saved"), ("File", name.as_str()), ("Note", &format!("{} link(s)", lines.len()))]);
    Ok(name)
}

/// Jobs the team found (outbox\reports\<date>-jobs.csv), newest day first, last `days` days.
#[tauri::command]
fn jobs_found(app: AppHandle, state: State<AppState>, days: Option<u32>) -> Vec<serde_json::Value> {
    report_rows(&team(&app, &state), "jobs", &["title", "company", "platform", "link", "location", "posted", "fit_note"], days)
}

/// Prospects the client hunt found (outbox\reports\<date>-client-hunt.csv from lead-growth), newest first.
#[tauri::command]
fn hunt_found(app: AppHandle, state: State<AppState>, days: Option<u32>) -> Vec<serde_json::Value> {
    report_rows(&team(&app, &state), "client-hunt", &["name", "company", "platform", "link", "country", "need", "fit_note"], days)
}

/// Rows of outbox\reports\<date>-<name>.csv for the last days (default 7), only the named columns plus match (0 to 100).
fn report_rows(t: &Path, name: &str, cols: &[&str], days: Option<u32>) -> Vec<serde_json::Value> {
    let dir = t.join("outbox").join("reports");
    let now = chrono::Local::now().date_naive();
    let mut out = vec![];
    for i in 0..days.unwrap_or(7).clamp(1, 31) as i64 {
        let d = (now - chrono::Duration::days(i)).format("%Y-%m-%d").to_string();
        let Ok(mut rdr) = csv::ReaderBuilder::new().flexible(true).from_path(dir.join(format!("{d}-{name}.csv"))) else { continue };
        let headers: Vec<String> = rdr.headers().map(|h| h.iter().map(|x| x.trim().to_lowercase()).collect()).unwrap_or_default();
        for rec in rdr.records().flatten().take(50) {
            let mut o = serde_json::Map::new();
            o.insert("date".into(), serde_json::Value::String(d.clone()));
            for (h, v) in headers.iter().zip(rec.iter()) {
                if cols.contains(&h.as_str()) {
                    o.insert(h.clone(), serde_json::Value::String(v.chars().take(300).collect()));
                }
                // match: 0 to 100 from lead-growth (how many of the posting's must-haves we cover); anything else is left out.
                if h == "match" {
                    if let Ok(n) = v.trim().trim_end_matches('%').trim().parse::<u32>() {
                        o.insert("match".into(), serde_json::json!(n.min(100)));
                    }
                }
            }
            out.push(serde_json::Value::Object(o));
        }
    }
    out
}

/// The tracker's Dashboard numbers as last read by scripts\read-dashboard.ps1 (state\dashboard.json).
#[tauri::command]
fn dashboard(app: AppHandle, state: State<AppState>) -> serde_json::Value {
    read_json_bom(&team(&app, &state).join("state").join("dashboard.json"))
}

// ---------- drop a lead (declined, bad lead, bounced): suppression list, drafts rejected, tracker marked ----------

/// An email address or a domain (example.com or @example.com), lower case.
fn lead_key(s: &str) -> Option<String> {
    let k = s.trim().trim_start_matches('@').to_lowercase();
    let ok = !k.is_empty()
        && k.len() <= 200
        && k.contains('.')
        && k.chars().all(|c| c.is_ascii_alphanumeric() || "._%+-@".contains(c))
        && k.matches('@').count() <= 1
        && !k.starts_with('.')
        && !k.ends_with('.');
    ok.then_some(k)
}

/// Puts an address or domain on state\suppression.csv (no agent drafts to it again), rejects its pending and approved
/// email and WhatsApp drafts, and queues "Dropped: <reason>" for the lead's Leads_Final row. Your press only.
#[tauri::command]
fn drop_lead(app: AppHandle, state: State<AppState>, lead: String, reason: String) -> Result<u32, String> {
    let key = lead_key(&lead).ok_or("Type the lead's email address or website domain.")?;
    let reason: String = reason.chars().filter(|c| !c.is_control() && *c != ',' && *c != '"').take(80).collect::<String>().trim().to_string();
    let reason = if reason.is_empty() { "dropped by you".to_string() } else { reason };
    let t = team(&app, &state);
    let supp = t.join("state").join("suppression.csv");
    let have = fs::read_to_string(&supp).unwrap_or_default();
    let already = have.lines().any(|l| l.split(',').next().map(|a| a.trim().trim_matches('"').trim_start_matches('@').to_lowercase() == key).unwrap_or(false));
    if !already {
        use std::io::Write;
        let new = !supp.exists() || have.trim().is_empty();
        let mut f = fs::OpenOptions::new().create(true).append(true).open(&supp).map_err(|e| e.to_string())?;
        if new {
            writeln!(f, "address,reason,date").map_err(|e| e.to_string())?;
        } else if !have.ends_with('\n') {
            writeln!(f).map_err(|e| e.to_string())?;
        }
        writeln!(f, "{key},{reason},{}", today()).map_err(|e| e.to_string())?;
    }
    // Reject its drafts that could still go out.
    let csv_path = approvals_path(&t);
    let mut rows = read_approvals(&csv_path)?;
    let mut n = 0;
    for r in rows.iter_mut() {
        let to = r.get("To").map(|x| x.trim().to_lowercase()).unwrap_or_default();
        let hit = if key.contains('@') { to == key } else { to.ends_with(&format!("@{key}")) };
        let kind = r.get("Kind").map(|s| s.as_str()).unwrap_or("");
        let st = r.get("Status").map(|s| s.as_str()).unwrap_or("");
        if hit && (EMAIL_KINDS.contains(&kind) || kind == "whatsapp") && ["Pending", "Approved"].contains(&st) {
            r.insert("Status".into(), "Rejected".into());
            n += 1;
        }
    }
    if n > 0 {
        write_approvals(&csv_path, &rows)?;
    }
    if key.contains('@') {
        let q = serde_json::json!({ "event": "lead_dropped", "key": format!("dropped|{key}"), "date": today(), "fields": { "date": today(), "email": key, "reason": reason } });
        append_line(&t.join("state").join("tracker-queue.jsonl"), &q)?;
    }
    write_audit(&t, &[("Action", "lead_dropped"), ("File", key.as_str()), ("Note", &format!("{reason}; {n} draft(s) rejected; by you in the app"))]);
    Ok(n)
}

/// Last daily mail check (state\zoho-check.json from scripts\zoho-check.ps1): follow-ups, bounces, replies, Zoho drafts.
#[tauri::command]
fn mail_check(app: AppHandle, state: State<AppState>) -> serde_json::Value {
    read_json_bom(&team(&app, &state).join("state").join("zoho-check.json"))
}

/// Marks an approved post, job application, connection note, bid or WhatsApp draft as done (Sent) once you logged
/// that you did it yourself, so it no longer waits in Drafts.
fn mark_draft_done(t: &Path, draft_ref: &str) {
    let Some((date, file)) = draft_ref.split_once('|') else { return };
    if !valid_date(date) || !safe_name(file) {
        return;
    }
    let p = approvals_path(t);
    let Ok(mut rows) = read_approvals(&p) else { return };
    let mut changed = false;
    for r in rows.iter_mut() {
        if r.get("File").map(|f| f == file).unwrap_or(false) && r.get("Date").map(|d| d == date).unwrap_or(true) {
            if ["Pending", "Approved", "InZoho"].contains(&r.get("Status").map(|s| s.as_str()).unwrap_or("")) {
                r.insert("Status".into(), "Sent".into());
                changed = true;
            }
        }
    }
    if changed {
        let _ = write_approvals(&p, &rows);
    }
}

// ---------- reliability: Pause all, job state, audit log, days off, alerts, start with Windows ----------

fn new_job_id() -> String {
    let now = chrono::Local::now();
    format!("{}-{:06x}", now.format("%Y%m%d-%H%M%S"), (now.timestamp_subsec_nanos() ^ std::process::id()) & 0xff_ffff)
}

fn job_id_ok(id: &str) -> bool {
    (6..=40).contains(&id.len()) && id.chars().all(|c| c.is_ascii_alphanumeric() || c == '-')
}

/// Sets "status" in state\jobs\<id>.json (written by run-agent.ps1), keeping every other field.
fn mark_job(t: &Path, id: &str, status: &str) {
    if !job_id_ok(id) {
        return;
    }
    let p = t.join("state").join("jobs").join(format!("{id}.json"));
    let mut v = json_file(&p);
    if !v.is_object() {
        v = serde_json::json!({ "id": id });
    }
    v["status"] = serde_json::Value::String(status.into());
    v["ended"] = serde_json::Value::String(chrono::Local::now().format("%Y-%m-%dT%H:%M:%S").to_string());
    if let Some(dir) = p.parent() {
        let _ = fs::create_dir_all(dir);
    }
    let tmp = p.with_extension("json.tmp");
    if fs::write(&tmp, serde_json::to_vec_pretty(&v).unwrap_or_default()).is_ok() {
        let _ = fs::rename(&tmp, &p);
    }
}

const AUDIT_COLS: &[&str] = &["Time", "Job", "Agent", "Engine", "Target", "Action", "File", "Note"];

/// One row in logs\audit.csv (same file the scripts write). Never keys or message bodies.
fn write_audit(t: &Path, fields: &[(&str, &str)]) {
    let p = t.join("logs").join("audit.csv");
    let _ = fs::create_dir_all(t.join("logs"));
    let new = !p.exists();
    let Ok(f) = fs::OpenOptions::new().create(true).append(true).open(&p) else { return };
    let mut w = csv::WriterBuilder::new().quote_style(csv::QuoteStyle::Always).from_writer(f);
    if new {
        let _ = w.write_record(AUDIT_COLS);
    }
    let now = chrono::Local::now().format("%Y-%m-%dT%H:%M:%S").to_string();
    let row: Vec<String> = AUDIT_COLS
        .iter()
        .map(|c| {
            if *c == "Time" {
                return now.clone();
            }
            let v = fields.iter().find(|(k, _)| k == c).map(|(_, v)| *v).unwrap_or("");
            clean_line(v).chars().take(200).collect()
        })
        .collect();
    let _ = w.write_record(&row);
    let _ = w.flush();
}

#[derive(Serialize)]
struct AuditRow {
    time: String,
    job: String,
    agent: String,
    engine: String,
    target: String,
    action: String,
    file: String,
    note: String,
}

fn read_audit_in(t: &Path, limit: usize, filter: &str) -> Vec<AuditRow> {
    let Ok(bytes) = fs::read(t.join("logs").join("audit.csv")) else { return vec![] };
    let text = String::from_utf8_lossy(&bytes);
    let text = text.trim_start_matches('\u{feff}');
    let mut rd = csv::ReaderBuilder::new().has_headers(true).flexible(true).from_reader(text.as_bytes());
    let f = filter.trim().to_lowercase();
    let mut out: Vec<AuditRow> = rd
        .records()
        .filter_map(|r| r.ok())
        .map(|r| {
            let g = |i: usize| r.get(i).unwrap_or("").to_string();
            AuditRow { time: g(0), job: g(1), agent: g(2), engine: g(3), target: g(4), action: g(5), file: g(6), note: g(7) }
        })
        .filter(|a| {
            f.is_empty()
                || [&a.agent, &a.engine, &a.target, &a.action, &a.file, &a.note, &a.time]
                    .iter()
                    .any(|x| x.to_lowercase().contains(&f))
        })
        .collect();
    let n = out.len();
    if n > limit {
        out.drain(0..n - limit);
    }
    out.reverse(); // newest first
    out
}

#[tauri::command]
fn read_audit(app: AppHandle, state: State<AppState>, limit: Option<usize>, filter: Option<String>) -> Result<Vec<AuditRow>, String> {
    let t = team(&app, &state);
    Ok(read_audit_in(&t, limit.unwrap_or(300).clamp(1, 2000), &filter.unwrap_or_default()))
}

fn paused_all(t: &Path) -> bool {
    read_paused(t).iter().any(|p| p == "*")
}

/// Jobs that state\jobs says are running (scheduled runs too, not only the app's own).
fn running_jobs(t: &Path) -> Vec<(String, u32, String)> {
    let mut out = vec![];
    let Ok(rd) = fs::read_dir(t.join("state").join("jobs")) else { return out };
    for e in rd.filter_map(|e| e.ok()) {
        let v = json_file(&e.path());
        if v.get("status").and_then(|s| s.as_str()) != Some("running") {
            continue;
        }
        let id = jstr(&v, "id");
        let pid = v.get("pid").and_then(|p| p.as_u64()).unwrap_or(0) as u32;
        if job_id_ok(&id) && pid > 0 {
            out.push((id, pid, jstr(&v, "agent")));
        }
    }
    out
}

/// True when that process id is a PowerShell process (so a reused id never kills something else).
#[cfg(windows)]
fn pid_is_powershell(pid: u32) -> bool {
    use std::os::windows::process::CommandExt;
    Command::new("tasklist")
        .args(["/FI", &format!("PID eq {pid}"), "/FO", "CSV", "/NH"])
        .creation_flags(0x0800_0000)
        .output()
        .map(|o| String::from_utf8_lossy(&o.stdout).to_lowercase().contains("powershell"))
        .unwrap_or(false)
}

/// Pause all: writes * into config\paused.txt (every script checks it first), stops the app's run, and stops
/// scheduled runs that are going now. Resume all removes the *. Agent pauses stay as they were.
#[tauri::command]
fn set_pause_all(app: AppHandle, state: State<AppState>, on: bool) -> Result<PauseAllResult, String> {
    let t = team(&app, &state);
    let file = t.join("config").join("paused.txt");
    let mut list = read_paused(&t);
    list.retain(|a| a != "*");
    if on {
        list.insert(0, "*".into());
    }
    let mut text = list.join("\r\n");
    if !text.is_empty() {
        text.push_str("\r\n");
    }
    fs::write(&file, text).map_err(|e| format!("Could not write config\\paused.txt: {e}"))?;
    let mut stopped = vec![];
    if on {
        if state.running.lock().unwrap().is_some() {
            stopped.push("the run in this app".to_string());
        }
        stop_current(&state, &t, "stopped");
        for (id, _pid, agent) in running_jobs(&t) {
            #[cfg(windows)]
            {
                use std::os::windows::process::CommandExt;
                if pid_is_powershell(_pid) {
                    let _ = Command::new("taskkill")
                        .args(["/T", "/F", "/PID", &_pid.to_string()])
                        .creation_flags(0x0800_0000)
                        .stdout(Stdio::null())
                        .stderr(Stdio::null())
                        .status();
                }
            }
            mark_job(&t, &id, "stopped");
            stopped.push(agent);
        }
    }
    write_audit(&t, &[("Action", if on { "pause_all" } else { "resume_all" }), ("Note", &format!("by you in the app; stopped: {}", stopped.len()))]);
    Ok(PauseAllResult { paused_all: on, stopped })
}

#[derive(Serialize)]
struct PauseAllResult {
    paused_all: bool,
    stopped: Vec<String>,
}

const WEEKDAYS: &[&str] = &["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];
const ALERT_KINDS: &[&str] = &["blocker", "failed", "restart", "summary", "progress"];

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
struct HoursConfig {
    days_off: Vec<String>,
    quiet_start: String,
    quiet_end: String,
    alerts: BTreeMap<String, bool>,
}

fn default_hours() -> HoursConfig {
    HoursConfig {
        days_off: vec!["Friday".into()],
        quiet_start: "23:30".into(),
        quiet_end: "07:00".into(),
        alerts: ALERT_KINDS.iter().map(|k| (k.to_string(), *k != "progress")).collect(),
    }
}

fn hhmm_ok(s: &str) -> bool {
    let b = s.as_bytes();
    s.is_empty()
        || (b.len() == 5 && b[2] == b':' && s[..2].parse::<u8>().map(|h| h < 24).unwrap_or(false) && s[3..].parse::<u8>().map(|m| m < 60).unwrap_or(false) && b[0].is_ascii_digit() && b[3].is_ascii_digit())
}

fn hours_ok(h: &HoursConfig) -> Result<(), String> {
    if let Some(d) = h.days_off.iter().find(|d| !WEEKDAYS.contains(&d.as_str())) {
        return Err(format!("Unknown day: {d}"));
    }
    if h.days_off.len() >= 7 {
        return Err("At least one day has to be a work day.".into());
    }
    if !hhmm_ok(&h.quiet_start) || !hhmm_ok(&h.quiet_end) {
        return Err("Quiet hours need times like 23:30 (or leave both empty).".into());
    }
    if h.quiet_start.is_empty() != h.quiet_end.is_empty() {
        return Err("Fill in both quiet-hour times, or neither.".into());
    }
    if let Some(k) = h.alerts.keys().find(|k| !ALERT_KINDS.contains(&k.as_str())) {
        return Err(format!("Unknown alert kind: {k}"));
    }
    Ok(())
}

fn read_hours(t: &Path) -> HoursConfig {
    let mut h = default_hours();
    let v = json_file(&t.join("config").join("hours.json"));
    if let Ok(mut x) = serde_json::from_value::<HoursConfig>(v) {
        for k in ALERT_KINDS {
            x.alerts.entry(k.to_string()).or_insert(*k != "progress");
        }
        if hours_ok(&x).is_ok() {
            h = x;
        }
    }
    h
}

#[derive(Serialize)]
struct Reliability {
    paused_all: bool,
    hours: HoursConfig,
    autostart: bool,
    autostart_supported: bool,
    running_jobs: Vec<String>,
    telegram: bool,
}

#[cfg_attr(not(windows), allow(dead_code))]
const RUN_KEY: &str = r"HKCU\Software\Microsoft\Windows\CurrentVersion\Run";
#[cfg_attr(not(windows), allow(dead_code))]
const RUN_NAME: &str = "WebtrickerAITeam";

fn autostart_on() -> bool {
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        return Command::new("reg")
            .args(["query", RUN_KEY, "/v", RUN_NAME])
            .creation_flags(0x0800_0000)
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()
            .map(|s| s.success())
            .unwrap_or(false);
    }
    #[allow(unreachable_code)]
    false
}

#[tauri::command]
fn get_reliability(app: AppHandle, state: State<AppState>) -> Reliability {
    let t = team(&app, &state);
    Reliability {
        paused_all: paused_all(&t),
        hours: read_hours(&t),
        autostart: autostart_on(),
        autostart_supported: cfg!(windows),
        running_jobs: running_jobs(&t).into_iter().map(|(_, _, a)| a).collect(),
        telegram: env_has_value(&t, "TELEGRAM_BOT_TOKEN").1 && env_has_value(&t, "TELEGRAM_CHAT_ID").1,
    }
}

#[tauri::command]
fn set_hours(app: AppHandle, state: State<AppState>, hours: HoursConfig) -> Result<(), String> {
    hours_ok(&hours)?;
    let t = team(&app, &state);
    let p = t.join("config").join("hours.json");
    let tmp = p.with_extension("json.tmp");
    fs::write(&tmp, serde_json::to_vec_pretty(&hours).map_err(|e| e.to_string())?).map_err(|e| e.to_string())?;
    fs::rename(&tmp, &p).map_err(|e| e.to_string())?;
    write_audit(&t, &[("Action", "settings_hours"), ("Note", &format!("days off {}", hours.days_off.join(" ")))]);
    Ok(())
}

/// Start with Windows: one value under HKCU\...\Run (your user only, no admin). The app then opens
/// minimized and runs the restart check (recover.ps1).
#[tauri::command]
fn set_autostart(on: bool) -> Result<bool, String> {
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        let exe = std::env::current_exe().map_err(|e| e.to_string())?;
        let exe = strip_verbatim(exe);
        let status = if on {
            let val = format!("\"{}\" --minimized", exe.display());
            Command::new("reg").args(["add", RUN_KEY, "/v", RUN_NAME, "/t", "REG_SZ", "/d", &val, "/f"]).creation_flags(0x0800_0000).status()
        } else {
            Command::new("reg").args(["delete", RUN_KEY, "/v", RUN_NAME, "/f"]).creation_flags(0x0800_0000).status()
        };
        status.map_err(|e| e.to_string())?;
        return Ok(autostart_on());
    }
    #[allow(unreachable_code)]
    {
        let _ = on;
        Err("Start with Windows works only on Windows.".into())
    }
}

#[derive(Serialize, Deserialize, Debug, PartialEq)]
struct SelfCheck {
    name: String,
    level: String,
    note: String,
}

fn parse_check_line(line: &str) -> Option<SelfCheck> {
    let rest = line.trim().strip_prefix("CHECK ")?;
    let c: SelfCheck = serde_json::from_str(rest).ok()?;
    if !["ok", "warn", "bad"].contains(&c.level.as_str()) {
        return None;
    }
    Some(c)
}

/// Phone remote: runs remote-sync.ps1 (today's to-do and % to Outcomora, and what you sent from the phone onto the
/// to-do) and returns its REMOTE line: { on, pulled, run_now: [to-do ids to run now], reported, error }.
/// It runs outside the run queue and does nothing without OUTCOMORA_URL and AGENT_TOKEN.
#[tauri::command]
async fn remote_sync(app: AppHandle, state: State<'_, AppState>) -> Result<serde_json::Value, String> {
    let r = root(&app, &state);
    if !looks_like_repo(&r) {
        return Err("The automation folder is not set.".into());
    }
    let t = r.join("ai-team");
    if paused_all(&t) || !(env_has_value(&t, "OUTCOMORA_URL").1 && env_has_value(&t, "AGENT_TOKEN").1) {
        return Ok(serde_json::json!({ "on": false, "pulled": 0, "run_now": [], "reported": 0 }));
    }
    tauri::async_runtime::spawn_blocking(move || {
        let mut child = powershell(&r, "remote-sync", &["-Quiet".to_string()]).spawn().map_err(|e| format!("Could not start PowerShell: {e}"))?;
        let out = child.stdout.take().unwrap();
        let reader = thread::spawn(move || {
            let mut s = String::new();
            let _ = BufReader::new(out).read_to_string(&mut s);
            s
        });
        let start = std::time::Instant::now();
        loop {
            match child.try_wait() {
                Ok(Some(_)) => break,
                Ok(None) if start.elapsed().as_secs() > 90 => { let _ = child.kill(); break; }
                Ok(None) => thread::sleep(std::time::Duration::from_millis(200)),
                Err(_) => break,
            }
        }
        Ok(parse_remote_line(&reader.join().unwrap_or_default()))
    })
    .await
    .map_err(|e| e.to_string())?
}

fn parse_remote_line(text: &str) -> serde_json::Value {
    let v = text.lines().rev().find_map(|l| l.trim().strip_prefix("REMOTE: ").and_then(|j| serde_json::from_str::<serde_json::Value>(j).ok()));
    let mut v = v.filter(|x| x.is_object()).unwrap_or_else(|| serde_json::json!({ "on": true, "pulled": 0, "run_now": [], "reported": 0, "error": "no answer from remote-sync" }));
    // Only well-formed to-do ids: the app then runs one only if it is on today's to-do and waiting.
    let ids: Vec<serde_json::Value> = v.get("run_now").and_then(|x| x.as_array()).map(|a| a.iter().filter_map(|x| x.as_str())
        .filter(|x| todo_id_ok(x)).take(10).map(|x| serde_json::json!(x)).collect()).unwrap_or_default();
    v["run_now"] = serde_json::json!(ids);
    // Approve / Reject pressed on the phone: only for a well-formed draft reference; the app then applies it with
    // its own set_draft_status, exactly like its buttons, and only while that draft is still waiting.
    let decisions: Vec<serde_json::Value> = v.get("decisions").and_then(|x| x.as_array()).map(|a| a.iter().filter_map(|d| {
        let id = jstr(d, "id");
        let pc_ref = jstr(d, "pc_ref");
        let status = jstr(d, "status");
        let (date, file) = pc_ref.split_once('|')?;
        let id_ok = id.starts_with("hitl-") && id.len() <= 48 && id.chars().all(|c| c.is_ascii_alphanumeric() || c == '-');
        if !id_ok || !valid_date(date) || !safe_name(file) || !file.ends_with(".json") || !(status == "Approved" || status == "Rejected") {
            return None;
        }
        let reason: String = if status == "Rejected" {
            jstr(d, "reason").chars().map(|c| if c.is_control() { ' ' } else { c }).collect::<String>().trim().chars().take(200).collect()
        } else { String::new() };
        Some(serde_json::json!({ "id": id, "date": date, "file": file, "status": status, "reason": reason }))
    }).take(50).collect()).unwrap_or_default();
    v["decisions"] = serde_json::json!(decisions);
    v
}

/// Runs scripts\self-test.ps1 (read only: power plan, Windows Update active hours, scheduled tasks, disk,
/// git branch, Pause all, today's plans) and returns its CHECK lines. Stops it after SELF_TEST_SECS seconds.
#[tauri::command]
async fn self_test(app: AppHandle, state: State<'_, AppState>) -> Result<Vec<SelfCheck>, String> {
    let r = root(&app, &state);
    if !looks_like_repo(&r) {
        return Err("The automation folder is not set.".into());
    }
    tauri::async_runtime::spawn_blocking(move || {
        let mut child = powershell(&r, "self-test", &[]).spawn().map_err(|e| format!("Could not start PowerShell: {e}"))?;
        let out = child.stdout.take().unwrap();
        let reader = thread::spawn(move || {
            let mut s = String::new();
            let _ = BufReader::new(out).read_to_string(&mut s);
            s
        });
        let start = std::time::Instant::now();
        let mut cut = false;
        loop {
            match child.try_wait() {
                Ok(Some(_)) => break,
                Ok(None) if start.elapsed().as_secs() > SELF_TEST_SECS => {
                    let _ = child.kill();
                    cut = true;
                    break;
                }
                Ok(None) => thread::sleep(std::time::Duration::from_millis(200)),
                Err(_) => break,
            }
        }
        let text = reader.join().unwrap_or_default();
        let mut list: Vec<SelfCheck> = text.lines().filter_map(parse_check_line).collect();
        if cut {
            // Say so: the checks after the last line shown never ran, so a short list is not "all fine".
            list.push(SelfCheck {
                name: "Self-test".into(),
                level: "warn".into(),
                note: format!("stopped after {SELF_TEST_SECS} seconds, so the checks after this one did not run. Press Run self-test again"),
            });
        }
        Ok(list)
    })
    .await
    .map_err(|e| e.to_string())?
}

/// Restart check on app start: scripts\recover.ps1 in the background (marks cut-off jobs, reruns one
/// that made nothing, one Telegram alert after a PC restart). Never blocks the window.
fn start_recovery(r: PathBuf) {
    if !looks_like_repo(&r) {
        return;
    }
    thread::spawn(move || {
        if let Ok(mut c) = powershell(&r, "recover", &[]).stdout(Stdio::null()).stderr(Stdio::null()).spawn() {
            let _ = c.wait();
        }
    });
}

pub fn run() {
    tauri::Builder::default()
        .manage(AppState::default())
        .setup(|app| {
            let handle = app.handle().clone();
            let state = handle.state::<AppState>();
            start_recovery(root(&handle, &state));
            // Started by Windows at sign-in ("Start with Windows"): open minimized.
            if std::env::args().any(|a| a == "--minimized") {
                if let Some(w) = app.get_webview_window("main") {
                    let _ = w.minimize();
                }
            }
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            get_info,
            todo_today,
            todo_set,
            connections_status,
            get_projects,
            set_project,
            get_instructions,
            save_instructions,
            read_instructions_version,
            delete_instructions_version,
            comment_thread_start,
            set_draft_meta,
            set_target_mode,
            target_categories,
            set_gaps,
            import_gaps,
            project_sources,
            hunt_found,
            list_prs,
            remote_sync,
            open_pr,
            merge_pr,
            open_project_folder,
            set_target_paused,
            set_target_publish,
            get_scorecard,
            get_go_live,
            get_pipeline,
            set_draft_image_note,
            make_draft_images,
            image_preview,
            open_images_folder,
            video_status,
            make_video_pack,
            make_voiceover,
            upload_video,
            open_video_folder,
            set_target_schedule,
            get_problems,
            get_citations,
            save_citations,
            save_linkedin_links,
            save_problem,
            remove_problem,
            open_cv,
            gsc_sites,
            get_schedule,
            set_schedule,
            set_root,
            set_paused,
            set_engines,
            save_decision,
            list_decisions,
            overview,
            open_claude_login,
            open_agy_login,
            run_agent,
            run_plan,
            run_script,
            stop_run,
            list_drafts,
            set_draft_status,
            set_publish_mode,
            repo_jobs,
            repo_step,
            list_logs,
            read_log,
            transcribe_voice,
            save_attachment,
            team_overview,
            read_report,
            today_plan,
            list_targets,
            list_sessions,
            load_session,
            save_session,
            delete_session,
            day_glance,
            send_draft_now,
            get_engine_chain,
            set_engine_chain,
            test_engine,
            read_audit,
            set_pause_all,
            get_reliability,
            set_hours,
            set_autostart,
            self_test,
            read_board,
            list_backups,
            set_backup_dir,
            restore_backup,
            list_keys,
            save_key,
            inspect_site,
            list_proposals,
            approve_proposal,
            discard_proposal,
            tracker_map,
            set_tracker_approval,
            tracker_undo,
            done_list,
            mark_done,
            save_progress,
            list_progress,
            plan_runs_today,
            log_work,
            work_log,
            remove_work,
            import_leads,
            leads_summary,
            open_link,
            whatsapp_list,
            save_jobs,
            jobs_found,
            dashboard,
            drop_lead,
            mail_check
        ])
        .build(tauri::generate_context!())
        .expect("error while running the Webtricker AI Team app")
        .run(|app, ev| {
            // Closing the app stops its run too, so no hidden PowerShell keeps a site locked for the next run
            // (night test, 2 Jan 2027). It is marked stopped, not interrupted, so it is not started again unseen.
            if let tauri::RunEvent::Exit = ev {
                let state = app.state::<AppState>();
                let t = team(app, &state);
                kill_job(&state.running, &t, "stopped", "the app was closed");
            }
        });
}

#[cfg(test)]
mod tests {
    #[test]
    fn repeat_mail_sources() {
        let t = std::env::temp_dir().join(format!("aiteam-repeat-{}", std::process::id()));
        let _ = fs::remove_dir_all(&t);
        fs::create_dir_all(t.join("state").join("memory")).unwrap();
        let today = chrono::NaiveDate::from_ymd_opt(2026, 12, 27).unwrap();
        fs::write(t.join("state").join("sent-2026-12-27.txt"), "\u{feff}21:30 Hello@ClientJoy.com lead-seo-email-a.json\n").unwrap();
        fs::write(t.join("state").join("memory").join("outreach.md"), "| date | name | email | step | status |\n|---|---|---|---|---|\n| 2026-12-20 | Becky | becky@gigwise.com | 1 | sent |\n| 2026-10-01 | Old | old@x.com | 1 | sent |\n").unwrap();
        fs::write(t.join("state").join("zoho-check.json"), r#"{"replied":[{"email":"becky@gigwise.com","date":"2026-12-21"}]}"#).unwrap();
        let mut r = BTreeMap::new();
        for (k, v) in [("Status", "InZoho"), ("To", "zed@y.com"), ("Date", "2026-12-25"), ("File", "z.json")] { r.insert(k.to_string(), v.to_string()); }
        let m = recent_mail(&t, &[r], today);
        assert_eq!(m.get("hello@clientjoy.com").map(|x| x.1.as_str()), Some("lead-seo-email-a.json"));
        assert_eq!(m.get("becky@gigwise.com").map(|x| x.0.as_str()), Some("2026-12-20"));
        assert_eq!(m.get("zed@y.com").map(|x| x.0.as_str()), Some("2026-12-25"));
        assert!(m.get("old@x.com").is_none(), "older than 30 days");
        assert_eq!(replied_dates(&t).get("becky@gigwise.com").map(|s| s.as_str()), Some("2026-12-21"));
        let _ = fs::remove_dir_all(&t);
    }

    use super::*;

    #[test]
    fn schedule_times() {
        assert!(hhmm_ok("07:30") && hhmm_ok("23:59") && hhmm_ok("00:00"));
        assert!(DAY_CODES.len() == 7 && DAY_CODES.contains(&"Sat"));
        assert!(!hhmm_ok("24:00") && !hhmm_ok("7:30") && !hhmm_ok("07:60") && !hhmm_ok("ab:cd"));
    }

    #[test]
    fn proposal_project_fills_only_missing_fields() {
        let prop = serde_json::json!({ "profile": "affiliate", "project": { "playbook": "SEO growth", "kind": "own" } });
        let mut pv = serde_json::json!({});
        assert!(apply_proposal_project(&mut pv, "abestfive", &prop));
        assert_eq!(pv["abestfive"]["playbook"], "SEO growth");
        assert_eq!(pv["abestfive"]["kind"], "own");
        let mut mine = serde_json::json!({ "abestever": { "playbook": "Marketing", "goal": "x" } });
        assert!(apply_proposal_project(&mut mine, "abestever", &prop));
        assert_eq!(mine["abestever"]["playbook"], "Marketing");
        assert_eq!(mine["abestever"]["kind"], "own");
        assert_eq!(mine["abestever"]["goal"], "x");
        let bad = serde_json::json!({ "project": { "playbook": "Something else", "kind": "boss" } });
        let mut pv2 = serde_json::json!({ "x": {} });
        assert!(!apply_proposal_project(&mut pv2, "x", &bad));
        assert!(!apply_proposal_project(&mut pv2, "x", &serde_json::json!({})));
    }

    #[test]
    fn repo_steps_guarded() {
        let cfg = serde_json::json!({ "projects": { "webtricker": { "path": "D:\\x", "deploy": ["bash", "deploy/deploy.sh"] }, "nodeploy": { "path": "D:\\y" } } });
        let none = serde_json::Value::Null;
        let pass = serde_json::json!({ "ok": true });
        assert_eq!(repo_step_args(&cfg, &none, &none, "webtricker", "branch", "fix-nav", "", "").unwrap(), vec!["-Step", "branch", "-Project", "webtricker", "-Branch", "fix-nav"]);
        assert!(repo_step_args(&cfg, &none, &none, "webtricker", "branch", "Fix Nav", "", "").is_err());
        assert!(repo_step_args(&cfg, &none, &none, "webtricker", "branch", "main; rm", "", "").is_err());
        assert!(repo_step_args(&cfg, &none, &none, "other", "check", "", "", "").is_err());
        assert!(repo_step_args(&cfg, &none, &none, "webtricker", "merge", "", "", "").is_err(), "no merge without a passing check");
        assert!(repo_step_args(&cfg, &serde_json::json!({ "ok": false }), &none, "webtricker", "merge", "", "", "").is_err());
        assert!(repo_step_args(&cfg, &pass, &none, "webtricker", "merge", "", "", "").unwrap().contains(&"-Approved".to_string()));
        assert!(repo_step_args(&cfg, &none, &none, "nodeploy", "deploy", "", "", "").is_err());
        assert!(repo_step_args(&cfg, &none, &none, "webtricker", "push", "", "", "").is_err());
        assert!(repo_step_args(&cfg, &none, &none, "webtricker", "apply", "", "2026-12-31", "../x.json").is_err());
        assert!(!repo_step_args(&cfg, &none, &none, "webtricker", "check", "", "", "").unwrap().contains(&"-Approved".to_string()));
        // Approve & deploy needs an approved merge of a checked branch first (night test, 2 Jan 2027).
        assert!(repo_step_args(&cfg, &none, &none, "webtricker", "deploy", "", "", "").is_err(), "no deploy before a checked merge");
        assert!(repo_step_args(&cfg, &none, &pass, "webtricker", "deploy", "", "", "").unwrap().contains(&"-Approved".to_string()));
        assert!(!repo_path_is_git("D:\\Clients\\shop-theme"));
        assert!(!repo_path_is_git(""));
    }

    #[test]
    fn placeholders_found() {
        assert_eq!(placeholders("Hi [Name], our rate is [price]. See [our work](https://x.y) and note [1]. [ ] done"), vec!["[Name]", "[price]"]);
        assert!(placeholders("Hi Sam, thanks.").is_empty());
        assert_eq!(placeholders("[ company name ] and [company name]"), vec!["[company name]"]);
        // J29: curly and round brackets, and what is not a placeholder
        assert_eq!(placeholders("Hi {first_name}, see {{portfolio link}}"), vec!["{first_name}", "{portfolio link}"]);
        assert_eq!(placeholders("Cost: (your price), more at (link) or (INSERT DATE)"), vec!["(your price)", "(link)", "(INSERT DATE)"]);
        assert_eq!(placeholders("Pay (YOUR NAME) by (TBD)"), vec!["(YOUR NAME)", "(TBD)"]);
        assert!(placeholders("We work in the (USA) and (as you asked) fast. <p style=\"color:red\">{color:red}</p> [aawp box=\"B01\"] [/aawp]").is_empty());
        assert!(placeholders("Pick any plan (your choice) today").is_empty());
    }

    #[test]
    fn sample_and_price_checks() {
        assert_eq!(sample_text("Lorem ipsum dolor"), vec!["lorem ipsum"]);
        assert!(sample_text("Regards,\nYour Name").contains(&"Your Name".to_string()));
        assert!(sample_text("We worked with XYZ Company").contains(&"XYZ Company".to_string()));
        assert!(sample_text("Price: $XX per hour").iter().any(|x| x.starts_with('$')));
        assert!(sample_text("For example, what is your name? Start date TBDs").is_empty());
        assert!(price_missing("Our rate is very fair for this work."));
        assert!(price_missing("The quote would be sent soon"));
        assert!(!price_missing("Our rate is $25 to $65 an hour."));
        assert!(!price_missing("The price is 590 AUD for the first phase."));
        assert!(!price_missing("Would you like a quote? Happy to send one."));
    }

    #[test]
    fn output_gate_each_kind() {
        let t = std::env::temp_dir().join(format!("wt-gate29-{}", std::process::id()));
        let flags = |v: serde_json::Value| draft_blockers(&t, &v).into_iter().map(|(f, _)| f).collect::<Vec<_>>();
        // every output path: email (Zoho), chat reply (copy & open), LinkedIn comment, Facebook and LinkedIn posts, blog post
        assert!(flags(serde_json::json!({ "kind": "email", "to": "sam@acme.com", "subject": "Hi", "body": "Hi {first_name}" })).contains(&"placeholder_check".to_string()));
        assert!(flags(serde_json::json!({ "kind": "chat_reply", "body": "Our price is fair, see (link)" })).contains(&"placeholder_check".to_string()));
        assert!(flags(serde_json::json!({ "kind": "chat_reply", "body": "Our price is fair for this." })).contains(&"price_missing".to_string()));
        assert!(flags(serde_json::json!({ "kind": "linkedin_comment", "body": "Great post, Your Name" })).contains(&"sample_text".to_string()));
        assert!(flags(serde_json::json!({ "kind": "facebook_post", "body": "New offer for [service]" })).contains(&"placeholder_check".to_string()));
        assert!(flags(serde_json::json!({ "kind": "linkedin_post", "body": "Lorem ipsum" })).contains(&"sample_text".to_string()));
        assert!(flags(serde_json::json!({ "kind": "blog_post", "target": "x", "subject": "T", "body": "<p>Buy at [price]</p>", "seo_title": "Best {keyword}" })).contains(&"placeholder_check".to_string()));
        // a blog post may talk about prices without amounts (affiliate rules); code and video scripts keep their brackets
        assert!(!flags(serde_json::json!({ "kind": "blog_post", "target": "x", "subject": "T", "body": "<p>The price is fair.</p>" })).contains(&"price_missing".to_string()));
        assert!(flags(serde_json::json!({ "kind": "pull_request", "body": "fn x() { [a] }" })).is_empty());
        assert!(flags(serde_json::json!({ "kind": "video_script", "body": "[pause] (YOUR NAME)" })).is_empty());
    }

    #[test]
    fn address_checks() {
        assert_eq!(address_check_local("sam@acme.com").0, "Valid");
        assert_eq!(address_check_local("info@acme.com").0, "Risky");
        assert_eq!(address_check_local("sam@mailinator.com").0, "Bad");
        for bad in ["sam@acme", "sam acme@x.com", "@acme.com", "sam@@acme.com", "sam@acme..com", "sam@acme.c0m"] { assert_eq!(address_check_local(bad).0, "Bad", "{bad}"); }
        // a saved MX answer counts, but never hides a bad format
        let v = serde_json::json!({ "kind": "email", "to": "sam@acme.com", "email_check": "Bad", "email_check_note": "no MX record for acme.com" });
        assert_eq!(email_check_of(&v).0, "Bad");
        let v = serde_json::json!({ "kind": "email", "to": "sam@acme", "email_check": "Valid" });
        assert_eq!(email_check_of(&v).0, "Bad");
        assert_eq!(email_check_of(&serde_json::json!({ "kind": "linkedin_post", "to": "" })).0, "");
    }

    #[test]
    fn blockers_keep_approve_off() {
        let t = std::env::temp_dir().join(format!("wt-gate-{}", std::process::id()));
        let flags = |v: serde_json::Value| draft_blockers(&t, &v).into_iter().map(|(f, _)| f).collect::<Vec<_>>();
        assert_eq!(flags(serde_json::json!({ "kind": "email", "to": "sam@acme.com", "subject": "Hi", "body": "Our rate is [price]." })), vec!["placeholder_check"]);
        assert!(flags(serde_json::json!({ "kind": "email", "to": "sam@acme.com", "subject": "Hi", "body": "Our rate is $25 an hour." })).is_empty());
        assert_eq!(flags(serde_json::json!({ "kind": "blog_post", "target": "abestfive", "body": "<p>x</p>" })), vec!["meta_check"]);
        assert!(flags(serde_json::json!({ "kind": "blog_post", "target": "abestfive", "category": "Kitchen", "niche": "Coffee grinders", "content_type": "Review" })).is_empty());
        assert!(flags(serde_json::json!({ "kind": "blog_post", "target": "webtricker", "body": "<p>x</p>" })).is_empty());
        assert_eq!(flags(serde_json::json!({ "kind": "listing", "agent": "lead-ecommerce", "target": "shop", "category": "a", "niche": "b", "content_type": "other" })), vec!["meta_check"]);
        assert_eq!(flags(serde_json::json!({ "kind": "email", "to": "x@mailinator.com", "body": "ok" })), vec!["email_bad"]);
        assert_eq!(flags(serde_json::json!({ "kind": "email", "to": "ed@site.com", "body": "ok", "placement": "Paid" })), vec!["paid_skipped"]);
        assert_eq!(content_type_norm("money/review"), Some("money"));
        assert_eq!(content_type_norm("Info"), Some("informational"));
    }

    #[test]
    fn rejected_kept_seven_days() {
        let now = chrono::Local::now();
        let p = std::env::temp_dir().join("wt-none.json");
        let v = |d: i64| serde_json::json!({ "rejected_at": (now - chrono::Duration::days(d)).to_rfc3339() });
        assert_eq!(restore_days_left(&v(0), &p, now), 7);
        assert_eq!(restore_days_left(&v(3), &p, now), 4);
        assert_eq!(restore_days_left(&v(9), &p, now), 0);
        // the sweep moves a draft rejected 8 days ago into the day's cleared folder and leaves a fresh one
        let t = std::env::temp_dir().join(format!("wt-rej-{}", std::process::id()));
        let day = t.join("outbox").join("drafts").join("2026-12-20");
        let _ = fs::create_dir_all(&day);
        let _ = fs::write(day.join("a.json"), v(8).to_string());
        let _ = fs::write(day.join("b.json"), v(1).to_string());
        let row = |f: &str| BTreeMap::from([("Status".to_string(), "Rejected".to_string()), ("Date".to_string(), "2026-12-20".to_string()), ("File".to_string(), f.to_string())]);
        clear_old_rejected(&t, &[row("a.json"), row("b.json")], now);
        assert!(day.join("cleared").join("a.json").exists() && !day.join("a.json").exists());
        assert!(day.join("b.json").exists());
        let _ = fs::remove_dir_all(&t);
    }

    #[test]
    fn target_mode_values() {
        assert_eq!((target_mode_value(true), target_mode_value(false)), ("live", "dry-run"));
    }

    #[test]
    fn draft_meta_text() {
        assert_eq!(meta_text("  Coffee \n grinders  "), "Coffee grinders");
        assert_eq!(meta_text(&"x".repeat(200)).len(), 80);
        assert_eq!(content_type_norm("Money"), Some("money"));
        assert!(content_type_norm("other").is_none());
    }

    #[test]
    fn comment_threads() {
        let t = std::env::temp_dir().join(format!("wt-thread-{}", std::process::id()));
        let d = t.join("outbox").join("drafts").join("2027-01-01");
        let _ = fs::create_dir_all(&d);
        let _ = fs::create_dir_all(t.join("state").join("comment-threads"));
        let _ = fs::write(d.join("a.json"), r#"{"kind":"linkedin_comment","body":"My first comment"}"#);
        let _ = fs::write(t.join("state").join("comment-threads").join("t20270101-0001.json"), r#"{"parent":"2027-01-01|a.json","their_reply":"Thanks! How?","at":"2027-01-01 10:00"}"#);
        let _ = fs::write(d.join("b.json"), r#"{"kind":"linkedin_comment","body":"Second","thread_id":"t20270101-0001"}"#);
        let _ = fs::write(t.join("state").join("comment-threads").join("t20270101-0002.json"), r#"{"parent":"2027-01-01|b.json","their_reply":"Great","at":"2027-01-01 11:00"}"#);
        let th = comment_thread(&t, &serde_json::json!({ "thread_id": "t20270101-0002" }), 0);
        let who: Vec<String> = th.iter().map(|x| jstr(x, "who")).collect();
        assert_eq!(who, vec!["me", "them", "me", "them"]);
        assert_eq!(jstr(&th[0], "text"), "My first comment");
        assert_eq!(jstr(&th[3], "text"), "Great");
        assert!(comment_thread(&t, &serde_json::json!({ "thread_id": "../x" }), 0).is_empty());
        assert!(draft_by_ref(&t, "2027-01-01|../a.json").is_none() && draft_by_ref(&t, "bad|a.json").is_none());
        assert_eq!((li_account_norm("Webtricker"), li_account_norm("personal"), li_account_norm("x")), ("company", "personal", ""));
        let _ = fs::remove_dir_all(&t);
    }

    #[test]
    fn instructions_files() {
        let t = std::env::temp_dir().join(format!("wt-instr-{}", std::process::id()));
        assert!(instructions_path(&t, "").unwrap().ends_with("state/memory/instructions.md") || instructions_path(&t, "").unwrap().ends_with("state\\memory\\instructions.md"));
        assert!(instructions_path(&t, "abestfive").unwrap().to_string_lossy().contains("abestfive"));
        assert!(instructions_path(&t, "../x").is_none() && instructions_path(&t, "A b").is_none());
        assert_eq!(clean_instructions("  Post daily.\r\nNo prices.  \n\n").unwrap(), "Post daily.\nNo prices.");
        assert!(clean_instructions(&"x".repeat(MAX_INSTRUCTIONS + 1)).is_err());
        let h = t.join("h");
        let _ = fs::create_dir_all(&h);
        for n in ["20261231-090000.md", "20261231-100000.md", "notes.md", "2026-bad.md"] { let _ = fs::write(h.join(n), "x"); }
        assert_eq!(instruction_versions(&h), vec!["20261231-100000.md", "20261231-090000.md"]);
        assert!(version_name_ok("20261231-100000.md") && !version_name_ok("instructions.md") && !version_name_ok("../20261231-1000.md"));
        assert_eq!(version_preview("Post daily.\n\nNo   prices."), "Post daily. No prices.");
        let long = version_preview(&"word ".repeat(30));
        assert!(long.ends_with('…') && long.chars().count() <= 61 && !long.contains("  "));
        let _ = fs::remove_dir_all(&t);
    }

    #[test]
    fn amazon_tag_fills_rules() {
        let tpl = "- tracking ID: <your tracking id>. Link ?tag=<your tracking id>";
        assert_eq!(fill_amazon_tag(tpl, "yourchoiced_abestfive-20"), "- tracking ID: yourchoiced_abestfive-20. Link ?tag=yourchoiced_abestfive-20");
        assert_eq!(fill_amazon_tag(tpl, ""), tpl);
        assert_eq!(fill_amazon_tag(tpl, "bad tag-20"), tpl);
        assert_eq!(fill_amazon_tag(tpl, "nodigits-ab"), tpl);
        assert_eq!(fill_amazon_tag(tpl, "-20"), tpl);
    }

    #[test]
    fn gaps_parse() {
        let g = parse_gaps("# Gaps\n- [P1] Homepage images have no size | 1 | lead-developer\n- [p2] 14 directory listings | 5 days | lead-seo\n- [P9] bad\n- [P3] No lead given\n");
        assert_eq!(g.len(), 3);
        assert_eq!(g[0].lead, "lead-developer");
        assert_eq!(g[1].priority, "P2");
        assert_eq!(g[1].days, 5);
        assert_eq!(g[2].lead, "lead-engineer");
        assert!(PLAYBOOKS.contains(&"SEO growth"));
    }

    #[test]
    fn todo_ids() {
        assert!(todo_id_ok("plan-0079ed2313cf"));
        assert!(todo_id_ok("run-website-refresh-2"));
        assert!(!todo_id_ok("ab"));
        assert!(!todo_id_ok("../x"));
        assert!(!todo_id_ok("Run-1"));
        assert!(TODO_SET_STATUSES.contains(&"done") && !TODO_SET_STATUSES.contains(&"review"));
    }

    #[test]
    fn names_are_single_files() {
        assert!(safe_name("lead-seo-email-x.json"));
        assert!(!safe_name("../x.json"));
        assert!(!safe_name("a/b.json"));
        assert!(!safe_name("a\\b.json"));
        assert!(!safe_name(".."));
        assert!(!safe_name(""));
    }

    #[test]
    fn one_email_per_person() {
        let row = |file: &str, to: &str, st: &str, date: &str| -> BTreeMap<String, String> {
            [("File", file), ("To", to), ("Status", st), ("Date", date), ("Kind", "follow_up")].iter().map(|(k, v)| (k.to_string(), v.to_string())).collect()
        };
        let rows = vec![row("a.json", "Piyush@techmac.com", "InZoho", "2026-12-22"), row("b.json", "x@y.com", "Rejected", "2026-12-22")];
        let mut sent = BTreeMap::new();
        assert!(duplicate_email(&rows, "c.json", "piyush@techmac.com", "2026-12-22", &sent).is_some());
        assert!(duplicate_email(&rows, "a.json", "piyush@techmac.com", "2026-12-22", &sent).is_none());
        assert!(duplicate_email(&rows, "c.json", "x@y.com", "2026-12-22", &sent).is_none());
        sent.insert("x@y.com".to_string(), vec!["2026-12-23".to_string()]);
        assert!(duplicate_email(&rows, "c.json", "x@y.com", "2026-12-22", &sent).unwrap().contains("already emailed"));
        assert!(duplicate_email(&rows, "c.json", "x@y.com", "2026-12-27", &sent).is_none());
        assert_eq!(lead_key(" Hello@RetentionControl.com "), Some("hello@retentioncontrol.com".into()));
        assert_eq!(lead_key("@maple.ca"), Some("maple.ca".into()));
        assert!(lead_key("a,b@c.com").is_none());
        assert!(lead_key("nodot").is_none());
    }

    #[test]
    fn only_https_links_open() {
        assert!(open_link_ok("https://wa.me/4915112345678?text=Hi%20there"));
        assert!(open_link_ok("https://www.upwork.com/jobs/~01"));
        assert!(!open_link_ok("http://wa.me/1"));
        assert!(!open_link_ok("https://wa.me/1 & calc"));
        assert!(!open_link_ok("file:///C:/x"));
        assert!(!open_link_ok("https://evil\"x"));
        assert!(!open_link_ok("https:///x"));
        assert!(!open_link_ok("https://a_b.com/"));
    }

    #[test]
    fn work_entries_are_checked() {
        let now = chrono::Local::now();
        let id = "w20261223120000-abcd".to_string();
        let e = build_work_entry("applied", &serde_json::json!({ "company": "Acme\nCo", "evil": "x", "link": "https://a.b" }), now, id.clone()).unwrap();
        assert_eq!(e["event"], "work_applied");
        assert_eq!(e["fields"]["company"], "Acme Co");
        assert!(e["fields"].get("evil").is_none());
        assert_eq!(e["fields"]["role"], "(see link)");
        assert!(build_work_entry("applied", &serde_json::json!({}), now, id.clone()).is_err());
        assert!(build_work_entry("bogus", &serde_json::json!({ "company": "x" }), now, id.clone()).is_err());
        let tomorrow = (now.date_naive() + chrono::Duration::days(1)).format("%Y-%m-%d").to_string();
        assert!(build_work_entry("applied", &serde_json::json!({ "company": "x", "date": tomorrow }), now, id.clone()).is_err());
        let w = build_work_entry("whatsapp", &serde_json::json!({ "name": "Ann" }), now, id.clone()).unwrap();
        assert_eq!(w["fields"]["touch"], "1");
        assert!(!jstr(&w["fields"], "next_date").is_empty());
        assert!(build_work_entry("connected", &serde_json::json!({ "url": "javascript:x" }), now, id.clone()).is_err());
        let c = build_work_entry("client_work", &serde_json::json!({ "site": "s", "task": "t", "type": "SEO" }), now, id.clone()).unwrap();
        // 1 Jan: proposal, link placed, reply
        let p = build_work_entry("proposal", &serde_json::json!({ "lead": "Ann" }), now, id.clone()).unwrap();
        assert_eq!(jstr(&p, "event"), "work_hunt");
        assert_eq!(jstr(&p["fields"], "action"), "Sent a proposal or quote");
        assert!(!jstr(&p["fields"], "next_date").is_empty());
        assert!(build_work_entry("link", &serde_json::json!({ "site": "x.com" }), now, id.clone()).is_err());
        assert!(build_work_entry("link", &serde_json::json!({ "site": "x.com", "url": "ftp://x" }), now, id.clone()).is_err());
        let l = build_work_entry("link", &serde_json::json!({ "site": "x.com", "url": "https://x.com/post" }), now, id.clone()).unwrap();
        assert_eq!((jstr(&l, "event").as_str(), jstr(&l["fields"], "type").as_str(), jstr(&l["fields"], "task").as_str()), ("work_seo", "Link placed", "Link placed on x.com"));
        let r1 = build_work_entry("reply", &serde_json::json!({ "lead": "Bo", "email": "bo@y.com", "platform": "LinkedIn" }), now, id.clone()).unwrap();
        assert_eq!((jstr(&r1, "event").as_str(), jstr(&r1["fields"], "status").as_str(), jstr(&r1["fields"], "subject").as_str()), ("reply_received", "Replied", "LinkedIn reply (you logged it)"));
        let r2 = build_work_entry("reply", &serde_json::json!({ "lead": "Bo" }), now, id.clone()).unwrap();
        assert_eq!(jstr(&r2, "event"), "work_hunt");
        let cr = build_work_entry("comment_reply", &serde_json::json!({ "platform": "LinkedIn", "account": "company" }), now, id.clone()).unwrap();
        assert_eq!(jstr(&cr["fields"], "action"), "Replied to a comment (Webtricker page)");
        let pq = build_work_entry("proposal", &serde_json::json!({ "lead": "Ann", "amount": "$400" }), now, id.clone()).unwrap();
        assert_eq!(jstr(&pq["fields"], "notes"), "Quote: $400");
        assert_eq!(c["fields"]["type"], "Client work");
        assert!(work_id_ok("w20261223120000-abcd"));
        assert!(!work_id_ok("../x"));
    }

    #[test]
    fn dates_are_strict() {
        assert!(valid_date("2026-12-20"));
        assert!(!valid_date("2026-12-20/.."));
        assert!(!valid_date("..\\x"));
    }

    #[test]
    fn approvals_round_trip_with_bom() {
        let dir = std::env::temp_dir().join(format!("aiteam-test-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let p = dir.join("approvals.csv");
        // What Windows PowerShell 5.1 Export-Csv -Encoding UTF8 writes.
        let ps = "\u{feff}\"Id\",\"Date\",\"Agent\",\"Kind\",\"Channel\",\"To\",\"Subject\",\"Body\",\"Why\",\"Flags\",\"Status\",\"File\"\r\n\"ab12cd34\",\"2026-12-20\",\"lead-collections\",\"email\",\"zoho\",\"a@b.com\",\"Hi\",\"Line 1\r\nLine \"\"2\"\"\",\"why\",\"new_recipient\",\"Pending\",\"x.json\"\r\n";
        fs::write(&p, ps).unwrap();
        let mut rows = read_approvals(&p).unwrap();
        assert_eq!(rows.len(), 1);
        assert_eq!(rows[0]["Body"], "Line 1\r\nLine \"2\"");
        rows[0].insert("Status".into(), "Approved".into());
        write_approvals(&p, &rows).unwrap();
        let again = read_approvals(&p).unwrap();
        assert_eq!(again[0]["Status"], "Approved");
        assert_eq!(again[0]["Body"], "Line 1\r\nLine \"2\"");
        assert!(fs::read(&p).unwrap().starts_with(&[0xEF, 0xBB, 0xBF]));
        fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn engines_default_and_parse() {
        let dir = std::env::temp_dir().join(format!("aiteam-eng-{}", std::process::id()));
        fs::create_dir_all(dir.join("config")).unwrap();
        assert_eq!(read_engines(&dir).primary, "claude");
        assert!(read_engines(&dir).fallback);
        fs::write(dir.join("config").join("engines.json"), "\u{feff}{\"primary\":\"gemini\",\"fallback\":false}").unwrap();
        let e = read_engines(&dir);
        assert_eq!((e.primary.as_str(), e.fallback), ("gemini", false));
        fs::write(dir.join("config").join("engines.json"), "{\"primary\":\"gpt\",\"fallback\":true}").unwrap();
        assert_eq!(read_engines(&dir).primary, "claude");
        fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn decision_lines() {
        assert_eq!(
            decision_line("2026-12-20", " No bids on Fiverr.  ", "Low rates.").unwrap(),
            "- 2026-12-20: No bids on Fiverr. Why: Low rates."
        );
        assert_eq!(decision_line("2026-12-20", "Pause SEO\nagent", "").unwrap(), "- 2026-12-20: Pause SEO agent.");
        assert!(decision_line("2026-12-20", "  ", "x").is_err());
    }

    #[test]
    fn stray_drafts_move_into_a_date_folder() {
        let base = std::env::temp_dir().join(format!("aiteam-stray-{}", std::process::id()));
        fs::create_dir_all(&base).unwrap();
        fs::write(base.join("2026-12-21-linkedin.json"), "{}").unwrap();
        move_stray_drafts(&base);
        assert!(!base.join("2026-12-21-linkedin.json").exists());
        let moved: Vec<_> = fs::read_dir(&base).unwrap().filter_map(|e| e.ok()).filter(|e| e.path().is_dir()).collect();
        assert_eq!(moved.len(), 1);
        assert!(moved[0].path().join("2026-12-21-linkedin.json").exists());
        fs::remove_dir_all(&base).ok();
    }

    #[test]
    fn base64_and_voice_types() {
        assert_eq!(b64_decode("aGVsbG8=").unwrap(), b"hello");
        assert_eq!(b64_decode("aGVsbG8").unwrap(), b"hello");
        assert_eq!(b64_decode("4KaV4Ka+4KacIA==").unwrap(), "\u{0995}\u{09be}\u{099c} ".as_bytes());
        assert_eq!(b64_decode("YW Jj\nZA==").unwrap(), b"abcd");
        assert!(b64_decode("YQ==YQ").is_err());
        assert!(b64_decode("a$b").is_err());
        assert_eq!(voice_type("audio/webm;codecs=opus"), Some(("audio/webm", "webm")));
        assert_eq!(voice_type("audio/mp4"), Some(("audio/mp4", "m4a")));
        assert_eq!(voice_type("text/html"), None);
    }

    #[test]
    fn attachment_names_paths_and_links() {
        assert_eq!(attachment_name("C:\\x\\My Report (final).PDF"), Some(("My-Report--final".into(), "pdf".into())));
        assert_eq!(attachment_name("screenshot.png"), Some(("screenshot".into(), "png".into())));
        assert_eq!(attachment_name("run.exe"), None);
        assert_eq!(attachment_name("noext"), None);
        let root = std::env::temp_dir().join(format!("aiteam-att-{}", std::process::id()));
        let dir = root.join(ATTACH_DIR).join("2026-12-21");
        fs::create_dir_all(&dir).unwrap();
        fs::write(dir.join("101010-a.pdf"), b"x").unwrap();
        assert!(attachment_ok(&root, "ai-team/inbox/attachments/2026-12-21/101010-a.pdf"));
        assert!(!attachment_ok(&root, "ai-team/inbox/attachments/2026-12-21/../../../config/.env"));
        assert!(!attachment_ok(&root, "ai-team/config/.env"));
        assert!(!attachment_ok(&root, "ai-team/inbox/attachments/2026-12-21/missing.pdf"));
        let _ = fs::remove_dir_all(&root);
        assert!(link_ok("https://example.com/a?b=1"));
        assert!(!link_ok("file:///C:/x"));
        assert!(!link_ok("https://a.com/x\" -Engine gemini"));
        assert!(attachment_text(&[], &["https://a.com".into()]).contains("https://a.com"));
    }

    #[test]
    fn playbook_data() {
        assert_eq!(playbook_area("SEO growth"), "seo");
        assert_eq!(playbook_area(""), "seo");
        assert_eq!(playbook_area("Amazon selling"), "ecommerce");
        let csv = "\u{feff}Date,Clicks,Impressions,CTR,Position\n2026-12-14,3,100,3%,10\n2026-12-15,1,\"1,000\",0.1%,20\n2026-12-21,2,50,4%,5\nbad,1,1,1%,1\n";
        let w = gsc_weeks(csv);
        assert_eq!(w.len(), 2);
        assert_eq!(w[0]["week"], "2026-12-14");
        assert_eq!(w[0]["clicks"], 4);
        assert_eq!(w[0]["impressions"], 1100);
        assert_eq!(w[0]["position"], 19.1);
        assert_eq!(w[1]["week"], "2026-12-21");
        assert!(gsc_weeks("Query,Clicks\na,1\n").is_empty());
        let orders = "Name,Email,Financial Status,Currency,Total,Lineitem name,Created at\n#1001,a@x.com,paid,USD,50.00,Mug,2026-12-14 10:00:00 +0600\n#1001,a@x.com,,,,Cap,2026-12-14 10:00:00 +0600\n#1002,b@x.com,refunded,USD,20.00,Mug,2026-12-15 09:00:00 +0600\n#1003,c@x.com,paid,USD,\"1,000.50\",Lamp,2026-12-22 09:00:00 +0600\n";
        let sw = shopify_weeks(orders);
        assert_eq!(sw.len(), 2);
        assert_eq!(sw[0]["orders"], 2);
        assert_eq!(sw[0]["revenue"], 50.0);
        assert_eq!(sw[1]["revenue"], 1000.5);
        assert_eq!(sw[1]["currency"], "USD");
        assert!(repo_ok("harunr/outcomora") && !repo_ok("harunr") && !repo_ok("a/b/c") && !repo_ok("a/b c"));
        assert!(repo_path_ok("D:\\sites\\outcomora") && repo_path_ok("/home/x/repo"));
        assert!(!repo_path_ok("sites\\x") && !repo_path_ok("D:\\a\\..\\b") && !repo_path_ok("D:\\a\"b"));
        let rv = parse_remote_line("Phone remote: 1\nREMOTE: {\"on\":true,\"pulled\":2,\"run_now\":[\"rc-abc123\",\"x; rm\",\"plan-1a\"],\"reported\":0}\n");
        assert_eq!(rv["pulled"], 2);
        assert_eq!(rv["run_now"], serde_json::json!(["rc-abc123", "plan-1a"]));
        let dv = parse_remote_line("REMOTE: {\"on\":true,\"decisions\":[{\"id\":\"hitl-ab12\",\"pc_ref\":\"2026-12-24|e1.json\",\"status\":\"Approved\",\"reason\":\"x\"},{\"id\":\"hitl-cd\",\"pc_ref\":\"2026-12-24|../x.json\",\"status\":\"Approved\"},{\"id\":\"hitl-ef\",\"pc_ref\":\"2026-12-24|e2.json\",\"status\":\"Sent\"},{\"id\":\"hitl-gh\",\"pc_ref\":\"2026-12-24|e3.json\",\"status\":\"Rejected\",\"reason\":\"too long\\nok\"}]}");
        assert_eq!(dv["decisions"].as_array().unwrap().len(), 2);
        assert_eq!(dv["decisions"][0]["reason"], "");
        assert_eq!(dv["decisions"][1]["reason"], "too long ok");
        assert_eq!(parse_remote_line("junk")["error"], "no answer from remote-sync");
        let root = std::env::temp_dir().join(format!("aiteam-hunt-{}", std::process::id()));
        let rep = root.join("outbox").join("reports");
        fs::create_dir_all(&rep).unwrap();
        fs::write(rep.join(format!("{}-client-hunt.csv", today())), "name,company,platform,link,country,need,fit_note,match,secret\nAna,Acme,Reddit,https://r.example/x,US,Shopify fix,ok,85%,zzz\n").unwrap();
        let r = report_rows(&root, "client-hunt", &["name", "company", "platform", "link", "country", "need", "fit_note"], None);
        assert_eq!(r.len(), 1);
        assert_eq!(r[0]["match"], 85);
        assert!(r[0].get("secret").is_none());
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn team_helpers() {
        let agents: Vec<String> = ["lead-seo", "lead-data-ads", "worker-seo-brief", "worker-seo-page-check", "worker-data-ads-counter", "worker-seox-z"]
            .iter().map(|s| s.to_string()).collect();
        let w: Vec<&String> = workers_of(&agents, "lead-seo");
        assert_eq!(w.len(), 2);
        assert_eq!(workers_of(&agents, "lead-data-ads").len(), 1);
        assert!(is_run_log("lead-seo-0930.json", "lead-seo"));
        assert!(is_run_log("lead-seo-0930-2.json", "lead-seo"));
        assert!(!is_run_log("lead-seo-memory.md", "lead-seo"));
        assert!(!is_run_log("lead-seox-0930.json", "lead-seo"));
        let root = std::env::temp_dir().join(format!("aiteam-team-{}", std::process::id()));
        fs::create_dir_all(root.join(".claude").join("agents")).unwrap();
        fs::write(root.join(".claude").join("agents").join("lead-x.md"), "---\nname: lead-x\ndescription: Does X.\nmodel: haiku\n---\nbody\ndescription: not this\n").unwrap();
        assert_eq!(agent_front(&root, "lead-x"), ("Does X.".to_string(), "haiku".to_string()));
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn env_check_never_needs_values() {
        let dir = std::env::temp_dir().join(format!("aiteam-env-{}", std::process::id()));
        fs::create_dir_all(dir.join("config")).unwrap();
        fs::write(dir.join("config").join(".env"), "# c\nOUTCOMORA_URL=\nAGENT_TOKEN=secret\n").unwrap();
        assert_eq!(env_has_value(&dir, "OUTCOMORA_URL"), (true, false));
        assert_eq!(env_has_value(&dir, "AGENT_TOKEN"), (true, true));
        fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn targets_are_read_without_secrets() {
        let dir = std::env::temp_dir().join(format!("wt-targets-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(dir.join("config")).unwrap();
        fs::write(
            dir.join("config").join("targets.json"),
            r#"{"_note":"x","webtricker":{"name":"webtricker.com","type":"site","adapter":"agent-api","key_env":"WT_KEY","mode":"live","allow":["read","draft","publish"]},"Bad Id":{"name":"x"}}"#,
        )
        .unwrap();
        fs::write(dir.join("config").join(".env"), "WT_KEY=abc\n").unwrap();
        let t = list_targets_in(&dir);
        assert_eq!(t.len(), 1);
        assert_eq!(t[0].id, "webtricker");
        assert_eq!(t[0].mode, "live");
        assert!(t[0].key_set);
        assert_eq!(t[0].allow, vec!["read".to_string(), "draft".to_string(), "publish".to_string()]);
        assert!(target_id_ok("client-a1"));
        assert!(!target_id_ok("../x"));
        assert!(!target_id_ok("-x"));
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn gsc_sites_check() {
        assert!(gsc_site_ok("sc-domain:webtricker.com"));
        assert!(gsc_site_ok("https://www.markupmarvel.com/"));
        assert!(!gsc_site_ok("sc-domain:"));
        assert!(!gsc_site_ok("https://x.com"));
        assert!(!gsc_site_ok("javascript:alert(1)/"));
    }

    #[test]
    fn mail_drafts() {
        let none: Vec<String> = vec![];
        assert!(is_mail_draft("email", "a@b.co", &none));
        assert!(is_mail_draft("job_application", "jobs@acme.com", &none));
        assert!(!is_mail_draft("job_application", "https://acme.com/jobs/1", &none));
        assert!(!is_mail_draft("job_application", "a@b.co, c@d.co", &none));
        assert!(!is_mail_draft("job_application", "jobs@acme.com", &["region_check".to_string()]));
        assert!(!is_mail_draft("linkedin_post", "a@b.co", &none));
        assert!(!is_mail_draft("job_application", "jobs@acme.com", &["cv_check".to_string()]));
    }

    #[test]
    fn session_ids() {
        assert!(session_id_ok("s-20261222-110700-ab12"));
        assert!(!session_id_ok("../x"));
        assert!(!session_id_ok(""));
        assert!(!session_id_ok("a/b"));
    }

    #[test]
    fn glance_lines() {
        let d = parse_done_line("- 2026-12-22 09:41 lead-seo [claude]: DONE: 2 drafts | drafts: blog_post \"X\"", "2026-12-22").unwrap();
        assert_eq!((d.time.as_str(), d.agent.as_str(), d.engine.as_str(), d.text.as_str()), ("09:41", "lead-seo", "claude", "2 drafts"));
        assert_eq!(d.drafts, "blog_post \"X\"");
        assert!(parse_done_line("- 2026-12-21 09:41 lead-seo [claude]: DONE: x", "2026-12-22").is_none());
        assert!(parse_done_line("- 2026-12-22 09:41 lead-seo NOTE: x", "2026-12-22").is_none());
        let f = parse_fail_line("07:31:02 lead-growth failed on every engine: claude: limit").unwrap();
        assert_eq!(f.time, "07:31");
        assert!(parse_fail_line("07:31:02 lead-growth ok on claude").is_none());
        assert!(parse_fail_line("07:30:00 sync-90d.ps1 failed: boom").is_some());
    }

    #[test]
    fn categories() {
        assert_eq!(category_from_stack("wordpress-woocommerce"), "woocommerce");
        assert_eq!(category_from_stack("headless-nextjs"), "headless-nextjs");
        assert_eq!(category_from_stack("wix"), "site-builder");
        assert_eq!(category_from_stack("unknown"), "other");
        for s in ["wordpress", "shopify", "nextjs", "laravel", "nuxt", "webflow", "framer"] {
            assert!(CATEGORIES.contains(&category_from_stack(s)));
        }
    }

    #[test]
    fn problem_library() {
        assert_eq!(problem_slug("AI-built site isn't pixel perfect!"), "ai-built-site-isn-t-pixel-perfect");
        let c = problem_clean(&serde_json::json!({ "problem": "  Made-up content\nin place of the real copy  ", "status": "bogus", "who": "x".repeat(300) })).unwrap();
        assert_eq!(c["status"], "idea");
        assert_eq!(c["problem"], "Made-up content in place of the real copy");
        assert_eq!(jstr(&c, "who").len(), 200);
        assert!(problem_clean(&serde_json::json!({ "problem": "abc" })).is_none());
        let md = problems_md(&[c.clone(), { let mut a = c.clone(); a["status"] = "approved".into(); a["id"] = "a1".into(); a }]);
        assert!(md.contains("(id: a1)") && !md.contains(&format!("(id: {})", jstr(&c, "id"))));
        assert!(md.contains("Proof: not set (do not invent it)"));
    }

    #[test]
    fn problem_files() {
        let t = std::env::temp_dir().join(format!("wt-prob-{}", std::process::id()));
        let _ = fs::remove_dir_all(&t);
        fs::create_dir_all(t.join("config")).unwrap();
        fs::create_dir_all(t.join("outbox").join("reports")).unwrap();
        fs::copy(concat!(env!("CARGO_MANIFEST_DIR"), "/../../config/problem-library.example.json"), t.join("config").join("problem-library.example.json")).unwrap();
        let list = problems_load(&t);
        assert_eq!(list.len(), 5);
        assert!(list.iter().all(|p| jstr(p, "status") == "approved" && jstr(p, "proof").is_empty()));
        problems_save(&t, &list).unwrap();
        let md = fs::read_to_string(t.join("state").join("memory").join("problems.md")).unwrap();
        assert!(md.contains("(id: ai-build-made-up-content)"));
        let day = dhaka_today();
        fs::write(t.join("outbox").join("reports").join(format!("{day}-problem-ideas.json")),
            r#"[{"problem":"A site built with AI tools does not match its design","who":"x"},{"problem":"AI sites load slowly on phones","source":"https://example.com/a"}]"#).unwrap();
        let ideas = problem_ideas(&t, &problem_keys(&list));
        assert_eq!(ideas.len(), 1);
        assert_eq!(jstr(&ideas[0], "id"), "ai-sites-load-slowly-on-phones");
        fs::create_dir_all(t.join("outbox").join("drafts").join(&day)).unwrap();
        fs::write(t.join("outbox").join("drafts").join(&day).join("a.json"), r#"{"problem_id":"ai-build-generic-look"}"#).unwrap();
        assert_eq!(problem_usage(&t)["ai-build-generic-look"], 1);
        let _ = fs::remove_dir_all(&t);
    }

    #[test]
    fn target_schedules() {
        assert_eq!(target_schedule(&serde_json::json!({ "adapter": "wordpress" })), vec!["website_new_post", "website_refresh"]);
        assert!(target_schedule(&serde_json::json!({ "adapter": "read-only" })).is_empty());
        assert_eq!(target_schedule(&serde_json::json!({ "adapter": "read-only", "schedule": ["website_refresh", "deploy"] })), vec!["website_refresh"]);
        assert!(target_schedule(&serde_json::json!({ "adapter": "wordpress", "schedule": [] })).is_empty());
        assert_eq!(target_schedule(&serde_json::json!({ "adapter": "wordpress", "schedule": ["affiliate_daily", "x"] })), vec!["affiliate_daily"]);
        assert!(!target_schedule(&serde_json::json!({ "adapter": "agent-api" })).contains(&"affiliate_daily".to_string()));
    }

    #[test]
    fn onboarding_entries() {
        let e = serde_json::json!({ "name": "markupmarvel.com", "type": "site", "adapter": "wordpress", "site_url": "https://markupmarvel.com",
            "privacy": "public", "owner": "own", "mode": "live", "allow": ["read", "draft", "revise", "publish", "delete"],
            "user_env": "MARKUPMARVEL_WP_USER", "key_env": "MARKUPMARVEL_WP_APP_PASSWORD",
            "leads": { "new_post": "lead-marketing", "x": "rm -rf", "bad": "lead-seo; x" } });
        let c = clean_target_entry(&e, &["website_new_post".into(), "deploy".into()]).unwrap();
        assert_eq!(c["mode"], "dry-run");
        assert_eq!(c["allow"], serde_json::json!(["read", "draft"])); // no revise on WordPress, never publish/delete
        assert_eq!(c["schedule"], serde_json::json!(["website_new_post"]));
        assert_eq!(c["leads"], serde_json::json!({ "new_post": "lead-marketing" }));
        assert_eq!(c["privacy"], "public");
        let mut client = e.clone();
        client["owner"] = "client".into();
        assert_eq!(clean_target_entry(&client, &[]).unwrap()["privacy"], "private");
        let mut ro = e.clone();
        ro["adapter"] = "read-only".into();
        assert_eq!(clean_target_entry(&ro, &["website_refresh".into(), "night".into()]).unwrap()["schedule"], serde_json::json!(["website_refresh"]));
        let mut bad = e.clone();
        bad["adapter"] = "ftp".into();
        assert!(clean_target_entry(&bad, &[]).is_err());
        let mut api = e.clone();
        api["adapter"] = "agent-api".into();
        api["api_url"] = "https://evil.example/api".into();
        assert!(clean_target_entry(&api, &[]).is_err());
        api["api_url"] = "https://markupmarvel.com/api/agent/blogs".into();
        assert_eq!(clean_target_entry(&api, &[]).unwrap()["allow"], serde_json::json!(["read", "draft", "revise"]));
        api["pages_url"] = "https://evil.example/api/agent/pages".into();
        assert!(clean_target_entry(&api, &[]).is_err());
        api["pages_url"] = "https://markupmarvel.com/api/agent/pages".into();
        assert_eq!(clean_target_entry(&api, &[]).unwrap()["pages_url"], "https://markupmarvel.com/api/agent/pages");
        assert!(web_url_ok("http://localhost/works/site") && !web_url_ok("javascript:alert(1)") && !web_url_ok("https://a b"));
    }

    #[test]
    fn backups_and_key_names() {
        assert!(backup_name_ok("2026-12-21.zip"));
        assert!(backup_name_ok("2026-12-22-before-restore-1138.zip"));
        assert!(!backup_name_ok("2026-12-21.zip.exe") && !backup_name_ok("../x.zip") && !backup_name_ok("logs-2026-09.zip") && !backup_name_ok("2026-12-22-before-restore-11x8.zip"));
        assert!(env_name_ok("GEMINI_API_KEY") && env_name_ok("X2") && !env_name_ok("gemini") && !env_name_ok("A") && !env_name_ok("BAD-NAME"));
        let dir = std::env::temp_dir().join(format!("wt-keys-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(dir.join("config")).unwrap();
        fs::write(dir.join("config").join("keys-stored.txt"), "GROQ_API_KEY\r\nbad name\r\n").unwrap();
        fs::write(dir.join("config").join(".env"), "GROQ_API_KEY=\nTELEGRAM_BOT_TOKEN=x\n").unwrap();
        assert_eq!(stored_key_names(&dir), vec!["GROQ_API_KEY"]);
        assert_eq!(env_has_value(&dir, "GROQ_API_KEY"), (true, true)); // empty in .env, saved in the key store
        assert_eq!(env_has_value(&dir, "GEMINI_API_KEY"), (true, false));
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn stale_drafts() {
        let today = chrono::NaiveDate::from_ymd_opt(2026, 12, 22).unwrap();
        assert!(stale_flags("2026-12-20", "", today).is_empty());
        assert_eq!(stale_flags("2026-12-15", "", today), vec!["stale"]);
        assert_eq!(stale_flags("2026-12-21", "2026-12-17T09:00", today), vec!["send date passed"]);
        assert!(stale_flags("2026-12-21", "2026-12-20", today).is_empty());
        assert!(stale_flags("bad", "soon", today).is_empty());
    }

    #[test]
    fn board_lines() {
        let l = parse_board_line("- 2026-12-22 11:34 | #41bf43 | lead-marketing -> lead-collections | note linking the post | done | a.json, b.md").unwrap();
        assert_eq!((l.id.as_str(), l.from.as_str(), l.to.as_str(), l.status.as_str()), ("41bf43", "lead-marketing", "lead-collections", "done"));
        assert_eq!(l.files, "a.json, b.md");
        let e = parse_board_line("- 2026-12-22 11:34 | #9153a6 | lead-developer -> lead-data-ads | count traffic | skipped | ").unwrap();
        assert_eq!(e.files, "");
        assert!(parse_board_line("# Board: webtricker").is_none());
        assert!(parse_board_line("- 2026-12-22 | #x | a -> b | t | weird | f").is_none());
        let dir = std::env::temp_dir().join(format!("wt-board-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        let td = dir.join("state").join("targets").join("webtricker");
        fs::create_dir_all(&td).unwrap();
        fs::write(td.join("board.md"), "# Board\n- 2026-12-22 10:00 | #aaaaaa | lead-seo -> lead-marketing | post | done | p.json\n- 2026-12-22 10:05 | #bbbbbb | lead-marketing -> lead-collections | email | open | \n").unwrap();
        fs::write(td.join("notes.md"), "- 2026-12-22 10:00 lead-seo [claude]: brief\n").unwrap();
        let b = read_board_in(&dir, "webtricker");
        assert_eq!(b.lines.len(), 2);
        assert_eq!(b.lines[0].id, "bbbbbb");
        assert_eq!(b.notes.len(), 1);
        assert_eq!(read_board_in(&dir, "").lines.len(), 0);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn reliability_helpers() {
        assert!(hhmm_ok("23:30") && hhmm_ok("07:00") && hhmm_ok(""));
        assert!(!hhmm_ok("24:00") && !hhmm_ok("7:00") && !hhmm_ok("12:60") && !hhmm_ok("ab:cd"));
        let mut h = default_hours();
        assert!(hours_ok(&h).is_ok());
        assert_eq!(h.alerts.get("progress"), Some(&false));
        h.days_off = vec!["Funday".into()];
        assert!(hours_ok(&h).is_err());
        h.days_off = WEEKDAYS.iter().map(|d| d.to_string()).collect();
        assert!(hours_ok(&h).is_err());
        h = default_hours();
        h.quiet_end = "".into();
        assert!(hours_ok(&h).is_err());
        assert!(job_id_ok("20261222-101500-abc123") && !job_id_ok("../x") && !job_id_ok("ab"));
        let c = parse_check_line("CHECK {\"name\":\"Disk space\",\"level\":\"ok\",\"note\":\"80 GB free on D:\"}").unwrap();
        assert_eq!(c.level, "ok");
        assert!(parse_check_line("CHECK {\"name\":\"x\",\"level\":\"red\",\"note\":\"\"}").is_none());
        assert!(parse_check_line("hello").is_none());

        let dir = std::env::temp_dir().join(format!("wt-audit-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(dir.join("state").join("jobs")).unwrap();
        write_audit(&dir, &[("Agent", "lead-seo"), ("Action", "draft_approved"), ("File", "a.json"), ("Note", "line1\nline2")]);
        write_audit(&dir, &[("Agent", "lead-marketing"), ("Action", "pause_all")]);
        let rows = read_audit_in(&dir, 10, "");
        assert_eq!(rows.len(), 2);
        assert_eq!(rows[0].action, "pause_all"); // newest first
        assert_eq!(rows[1].note, "line1 line2");
        assert_eq!(read_audit_in(&dir, 10, "seo").len(), 1);
        fs::write(dir.join("state").join("jobs").join("20261222-101500-abc123.json"), r#"{"id":"20261222-101500-abc123","status":"running","pid":4242,"agent":"lead-seo"}"#).unwrap();
        assert_eq!(running_jobs(&dir).len(), 1);
        mark_job(&dir, "20261222-101500-abc123", "stopped");
        assert_eq!(running_jobs(&dir).len(), 0);
        let v = json_file(&dir.join("state").join("jobs").join("20261222-101500-abc123.json"));
        assert_eq!(v["agent"], "lead-seo");
        fs::create_dir_all(dir.join("config")).unwrap();
        fs::write(dir.join("config").join("paused.txt"), "lead-seo\r\n*\r\n").unwrap();
        assert!(paused_all(&dir));
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn video_helpers() {
        assert_eq!(video_folder_rel("outbox\\video\\2026-12-26-the-merchant-and-the-genie").as_deref(), Some("2026-12-26-the-merchant-and-the-genie"));
        assert!(video_folder_rel("outbox\\video\\..\\x").is_none() && video_folder_rel("C:\\Windows").is_none() && video_folder_rel("outbox\\video\\2026-12-26").is_none());
        let v = serde_json::json!({ "kind": "video_script", "series": "vikram-betal", "episode": 3, "scenes": [{ "seconds": 40 }, { "seconds": 50 }, {}], "video_id": "abc_123", "youtube": { "tags": ["a", "b"] } });
        let x = draft_video(&v);
        assert_eq!((x["scenes"].as_u64(), x["seconds"].as_u64()), (Some(3), Some(120)));
        assert_eq!(x["video_url"], "https://youtu.be/abc_123");
        assert!(draft_video(&serde_json::json!({ "kind": "email" })).is_null());
    }
    #[test]
    fn image_helpers() {
        assert!(image_rel_ok("2026-12-26/fix-ai-built-website.png"));
        assert!(!image_rel_ok("2026-12-26/../x.png") && !image_rel_ok("..\\x.png") && !image_rel_ok("2026-12-26/A.png") && !image_rel_ok("2026-12-26/x.exe"));
        assert_eq!(b64_encode(b"Man"), "TWFu");
        assert_eq!(b64_encode(b"Ma"), "TWE=");
        assert_eq!(b64_decode(&b64_encode(b"hello images")).unwrap(), b"hello images");
        let v = serde_json::json!({ "images": [{ "prompt": "a desk", "file": "../../etc/x.png", "alt": "A desk" }, { "nothing": 1 }] });
        let im = draft_images(&v);
        assert_eq!(im.len(), 1);
        assert_eq!(im[0]["file"], "");
    }
    #[test]
    fn engine_entries() {
        let mut e = EngineEntry { id: "openrouter".into(), kind: "openai-compatible".into(), on: true, private_ok: false, base_url: "https://openrouter.ai/api/v1".into(), key_env: "OPENROUTER_API_KEY".into(), model: "x/y:free".into(), daily_cap: 0, token_cap: 0, prefer_for: vec![] };
        assert!(engine_entry_ok(&e).is_ok());
        e.base_url = "http://evil.example/v1".into();
        assert!(engine_entry_ok(&e).is_err());
        e.base_url = "http://127.0.0.1:31415/v1".into();
        assert!(engine_entry_ok(&e).is_ok());
        e.key_env = "lower".into();
        assert!(engine_entry_ok(&e).is_err());
        e.key_env = "OK_KEY".into();
        e.prefer_for = vec!["lead-seo".into(), "lead-marketing".into()];
        assert!(engine_entry_ok(&e).is_ok());
        e.prefer_for = vec!["rm -rf".into()];
        assert!(engine_entry_ok(&e).is_err());
        e.prefer_for = vec![];
        let j: EngineEntry = serde_json::from_str(r#"{"id":"x","type":"claude-login"}"#).unwrap();
        assert_eq!((j.token_cap, j.prefer_for.len()), (0, 0));
        e.kind = "shell".into();
        assert!(engine_entry_ok(&e).is_err());
        let g = EngineEntry { id: "gemini2".into(), kind: "gemini-key".into(), on: true, private_ok: false, base_url: String::new(), key_env: String::new(), model: String::new(), daily_cap: 0, token_cap: 0, prefer_for: vec![] };
        assert!(engine_entry_ok(&g).is_err());
    }
    #[test]
    fn tracker_helpers() {
        assert!(batch_id_ok("b20261222141941-583b"));
        assert!(!batch_id_ok("b2026; rm"));
        assert!(!batch_id_ok("short"));
        assert!(done_key_ok("plan|30-day gate review"));
        assert!(!done_key_ok("a\nb"));
        assert!(!done_key_ok(""));
    }

}
