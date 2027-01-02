// UI state only (design restyle): light/dark toggle, button states tied to the real command result, toasts and
// sidebar badges. Changes no command, data or behaviour. Loaded before app.js.
(() => {
  "use strict";
  const root = document.documentElement;
  // ---------- theme: follows Windows until you pick one ----------
  // The choice is kept in memory first: storage may be missing or refuse writes (as in a sandboxed preview), and the
  // toggle must still work there. It is also saved, so the app opens in your theme next time.
  const media = window.matchMedia ? window.matchMedia("(prefers-color-scheme: dark)") : null;
  let chosen = null;
  try { chosen = localStorage.getItem("wt-theme"); } catch (_) { chosen = null; }
  if (chosen !== "dark" && chosen !== "light") chosen = null;
  const current = () => chosen || (media && media.matches ? "dark" : "light");
  function applyTheme() {
    const t = current();
    // A class, not only data-theme: a host page (like the preview's viewer) can set data-theme on <html> itself.
    root.classList.toggle("wt-dark", t === "dark");
    root.setAttribute("data-theme", t);
    const b = document.getElementById("theme-toggle");
    if (b) {
      const lab = b.querySelector("span") || b;
      lab.textContent = t === "dark" ? "Light theme" : "Dark theme";
      b.setAttribute("aria-pressed", t === "dark" ? "true" : "false");
    }
  }
  function toggleTheme() {
    chosen = current() === "dark" ? "light" : "dark";
    try { localStorage.setItem("wt-theme", chosen); } catch (_) { /* kept for this session only */ }
    applyTheme();
  }
  window.wtToggleTheme = toggleTheme;
  applyTheme();
  // Wire the switch now (this file loads at the end of <body>, so the button is there), before anything below can
  // fail; DOMContentLoaded below is only the fallback.
  let wired = false;
  function wireTheme() {
    const tb = document.getElementById("theme-toggle");
    if (!tb || wired) return;
    wired = true;
    tb.addEventListener("click", toggleTheme);
  }
  wireTheme();
  if (media && media.addEventListener) media.addEventListener("change", () => { if (!chosen) applyTheme(); });

  // ---------- toasts ----------
  function toast(kind, title, body) {
    let box = document.querySelector(".toasts");
    if (!box) { box = document.createElement("div"); box.className = "toasts"; box.setAttribute("aria-live", "polite"); document.body.append(box); }
    const t = document.createElement("div");
    t.className = "toast " + (kind || "");
    t.setAttribute("role", kind === "bad" ? "alert" : "status");
    const tk = document.createElement("span"); tk.className = "tk"; tk.textContent = kind === "ok" ? "\u2713" : kind === "bad" ? "!" : "i";
    const tb = document.createElement("div"); tb.className = "tb";
    const b = document.createElement("b"); b.textContent = title; tb.append(b);
    if (body) { const s = document.createElement("span"); s.textContent = body; tb.append(s); }
    const x = document.createElement("button"); x.type = "button"; x.className = "tx"; x.textContent = "Close"; x.addEventListener("click", () => t.remove());
    t.append(tk, tb, x);
    box.append(t);
    while (box.children.length > 4) box.firstElementChild.remove();
    setTimeout(() => t.remove(), kind === "bad" ? 12000 : 5000);
  }
  window.wtToast = toast;

  // ---------- button states from the real result ----------
  // A click opens a short window (the handler's synchronous part). Every command it starts in that window is tied to
  // the button: loading while any runs, then "Done" for 2 seconds if all succeeded, or the error state with the reason.
  // A click that puts a run in the queue shows "Added"; the run's own result comes as a toast when it finishes.
  let clickBtn = null, clickTrack = null;
  const label = (b) => (b.textContent || "").trim().slice(0, 60);
  function track(b) {
    if (b._wt && b._wt.timer) { clearTimeout(b._wt.timer); restore(b); }
    b._wt = { pending: 0, failed: null, queued: false, started: false, text: null };
    return b._wt;
  }
  // The label comes back only if the button still shows the flash text. The click handler may set its own label
  // while the command runs (Self-test sets "Checking..." and then "Run self-test"); putting back the text saved at
  // flash time would bring "Checking..." back after the result is already shown.
  function restore(b) {
    b.classList.remove("wt-loading", "wt-success", "wt-error");
    if (b._wt && b._wt.text != null && b.isConnected && b.childElementCount === 0 && b.textContent === b._wt.flashText) b.textContent = b._wt.text;
    if (b._wt) { b._wt.text = null; b._wt.flashText = null; b._wt.timer = null; }
  }
  function flash(b, cls, text, ms) {
    if (!b.isConnected) return;
    b.classList.remove("wt-loading", "wt-success", "wt-error");
    b.classList.add(cls);
    if (text && b.childElementCount === 0) { b._wt.text = b.textContent; b._wt.flashText = text; b.textContent = text; }
    b._wt.timer = setTimeout(() => restore(b), ms);
  }
  // A handler that changes its own button's label after the command ends wins over the flash: once its label is back
  // (not the busy text it showed), "Done" waits for that and then shows, and the right label returns after it.
  window.wtSetLabel = (b, text) => {
    if (!b) return;
    if (b._wt && b._wt.flashText != null) b._wt.text = text; else b.textContent = text;
  };
  function settle(b, st) {
    if (st.pending > 0) return;
    if (st.failed != null) {
      const why = String(st.failed).replace(/^Error:\s*/, "").slice(0, 300);
      toast("bad", (st.text || label(b) || "That step") + ": did not work", why);
      if (!b.isConnected) return;
      flash(b, "wt-error", null, 8000);
      b.title = why;
    } else if (!b.isConnected) {
      return;
    } else if (st.queued) {
      flash(b, "wt-success", "Added", 2000);
    } else {
      flash(b, "wt-success", "Done", 2000);
    }
  }
  addEventListener("click", (e) => {
    if (!e.isTrusted && clickBtn) return;   // a button that presses another (Run script): the state stays on the one you pressed
    const b = e.target && e.target.closest ? e.target.closest("button") : null;
    clickBtn = b && !b.classList.contains("tab") && !b.classList.contains("tx") && !b.disabled ? b : null;
    clickTrack = clickBtn ? track(clickBtn) : null;
    if (clickBtn) {
      const btn = clickBtn, st = clickTrack;
      setTimeout(() => { if (clickBtn === btn) clickBtn = null; if (!st.started && st.queued) settle(btn, st); }, 0);
    }
  }, true);
  addEventListener("wt-queued", (e) => {
    if (clickBtn && clickTrack) { if (clickTrack.queued) return; clickTrack.queued = true; }
    toast("", "Added to the run queue", e.detail && e.detail.label ? e.detail.label : "It starts when the run before it ends.");
  });

  const T = window.__TAURI__;
  // Tauri 2 hands out window.__TAURI__.core frozen, so its invoke cannot be replaced (in strict mode that throws and
  // stopped everything below it, the theme switch included). A new core object with the wrapped invoke takes its
  // place on window.__TAURI__, which is not frozen; app.js reads invoke from it after this file runs.
  if (T && T.core && T.core.invoke) {
    const raw = T.core.invoke.bind(T.core);
    const wrapped = function (cmd, args, opts) {
      const p = raw(cmd, args, opts);
      const b = clickBtn, st = clickTrack;
      if (!b || !st || st.queued) return p;   // not from a click, or a queued run (its result comes with the run)
      st.started = true; st.pending++;
      if (st.text == null) st.text = label(b);
      const lt = setTimeout(() => { if (st.pending > 0 && b.isConnected) b.classList.add("wt-loading"); }, 120);
      p.then(() => { st.pending--; clearTimeout(lt); settle(b, st); },
             (err) => { st.pending--; st.failed = st.failed == null ? err : st.failed; clearTimeout(lt); settle(b, st); });
      return p;
    };
    try {
      T.core = Object.assign({}, T.core, { invoke: wrapped });
    } catch (_) {
      try { Object.defineProperty(T, "core", { value: Object.assign({}, T.core, { invoke: wrapped }), configurable: true, writable: true }); } catch (_) { /* buttons keep their plain look; nothing else changes */ }
    }
  }
  // A finished run says how it went, wherever you are in the app.
  if (T && T.event && T.event.listen) {
    T.event.listen("run-done", (e) => {
      const p = (e && e.payload) || {};
      if (p.code === 0) toast("ok", "Run finished", p.label || "Open Command for the output.");
      else toast("bad", "Run finished with errors", "Exit code " + (p.code ?? "unknown") + ". Open Logs for the details.");
    });
  }

  // ---------- sidebar badges and top bar, from data app.js already reads ----------
  window.wtBadges = (counts) => {
    for (const [view, n] of Object.entries(counts || {})) {
      const el = document.querySelector(`.tab[data-view="${view}"] .nbadge`);
      if (!el) continue;
      el.textContent = String(n || 0);
      el.classList.toggle("zero", !n);
    }
  };
  window.wtNextRun = (when, what) => {
    const v = document.getElementById("side-next-run"), w = document.getElementById("side-next-what");
    if (v) v.textContent = when || "None in the next week";
    if (w) w.textContent = what || "";
  };
  // Top bar date as the design shows it: "Wed 23 Dec 2026 · 14:20" (the date is the app's own today).
  let dateIso = null;
  function drawDate() {
    const el = document.getElementById("today");
    if (!el || !dateIso) return;
    const [y, m, d] = dateIso.split("-").map(Number);
    const dt = new Date(y, m - 1, d), now = new Date();
    const day = dt.toLocaleDateString("en-GB", { weekday: "short", day: "numeric", month: "short", year: "numeric" }).replace(/,/g, "");
    const b = document.createElement("b"); b.textContent = day;
    el.replaceChildren(b, document.createTextNode(" \u00b7 " + String(now.getHours()).padStart(2, "0") + ":" + String(now.getMinutes()).padStart(2, "0")));
  }
  window.wtDate = (iso) => { if (/^\d{4}-\d{2}-\d{2}$/.test(iso || "")) { dateIso = iso; drawDate(); } };
  setInterval(drawDate, 30000);
  window.wtTodayPct = (pct, total) => {
    const b = document.getElementById("top-pct"), f = document.getElementById("top-pct-fill");
    if (b) b.textContent = total ? pct + "%" : "\u2013";
    if (f) f.style.width = (total ? pct : 0) + "%";
  };
  // The top bar's height (it wraps on narrow windows), for things that stick under it (Review filters, J14).
  function topHeight() {
    const top = document.querySelector("header.top");
    if (top) root.style.setProperty("--top-h", Math.round(top.getBoundingClientRect().height) + "px");
  }
  document.addEventListener("DOMContentLoaded", () => {
    applyTheme();
    wireTheme();
    topHeight();
    const top = document.querySelector("header.top");
    if (top && typeof ResizeObserver !== "undefined") new ResizeObserver(topHeight).observe(top);
  });
  topHeight();
})();

// ---------- Command screen helpers (design look; the app's own controls stay the source of truth) ----------
(() => {
  "use strict";
  const LEAD_CLASS = { engineer: "L-eng", seo: "L-seo", growth: "L-gro", marketing: "L-mar", ecommerce: "L-eco", developer: "L-dev", collections: "L-col", communication: "L-com", "data-ads": "L-dat" };
  const NICE = { seo: "SEO", "data-ads": "Data & Ads" };
  const nice = (k) => NICE[k] || k.replace(/-/g, " ").replace(/\b\w/g, (c) => c.toUpperCase());
  window.wtLeadClass = (agent) => { const k = String(agent || "").replace(/^(lead|worker)-/, ""); return LEAD_CLASS[k.startsWith("data-ads") ? "data-ads" : k.split("-")[0]] || "L-eng"; };
  // Lead buttons: one per lead in the Agent list. A press sets the Agent list, as if you picked it there.
  function drawPicks() {
    const sel = document.getElementById("agent"), box = document.getElementById("lead-picks");
    if (!sel || !box) return;
    const leads = [...sel.options].map((o) => o.value).filter((v) => v.startsWith("lead-"));
    const have = [...box.children].map((b) => b.dataset.agent).join("|");
    if (have !== leads.join("|")) {
      box.replaceChildren(...leads.map((a) => {
        const k = a.slice(5), b = document.createElement("button");
        b.type = "button"; b.className = "pick " + (LEAD_CLASS[k] || "L-eng"); b.dataset.agent = a;
        const r = document.createElement("span"); r.className = "rh"; r.setAttribute("aria-hidden", "true");
        b.append(r, document.createTextNode(nice(k)));
        b.addEventListener("click", () => { sel.value = a; sel.dispatchEvent(new Event("change", { bubbles: true })); syncPicks(); });
        return b;
      }));
    }
    syncPicks();
  }
  function syncPicks() {
    const sel = document.getElementById("agent"), box = document.getElementById("lead-picks");
    if (!sel || !box) return;
    for (const b of box.children) b.setAttribute("aria-pressed", b.dataset.agent === sel.value ? "true" : "false");
  }
  // Scripts as a list and one Run script button: it presses that script's own button, so the run is the same.
  function drawScripts() {
    const box = document.getElementById("scripts"), pick = document.getElementById("script-pick");
    if (!box || !pick) return;
    const btns = [...box.querySelectorAll("button")];
    const names = btns.map((b) => b.textContent.trim());
    if ([...pick.options].map((o) => o.value).join("|") === names.join("|")) return;
    const prev = pick.value;
    pick.replaceChildren(...btns.map((b) => { const o = document.createElement("option"); o.value = b.textContent.trim(); o.textContent = o.value; o.title = b.title || ""; return o; }));
    if (names.includes(prev)) pick.value = prev;
    noteScript();
  }
  function noteScript() {
    const box = document.getElementById("scripts"), pick = document.getElementById("script-pick"), note = document.getElementById("script-note");
    if (!box || !pick || !note) return;
    const b = [...box.querySelectorAll("button")].find((x) => x.textContent.trim() === pick.value);
    note.textContent = b && b.title ? b.title : "Pick a script to see what it does.";
  }
  document.addEventListener("DOMContentLoaded", () => {
    const sel = document.getElementById("agent"), box = document.getElementById("scripts");
    if (sel) { new MutationObserver(drawPicks).observe(sel, { childList: true, subtree: true }); sel.addEventListener("change", syncPicks); }
    if (box) new MutationObserver(drawScripts).observe(box, { childList: true, subtree: true });
    const pick = document.getElementById("script-pick"), run = document.getElementById("script-run");
    if (pick) pick.addEventListener("change", noteScript);
    if (run) run.addEventListener("click", () => {
      const b = [...(box ? box.querySelectorAll("button") : [])].find((x) => x.textContent.trim() === (pick && pick.value));
      if (b) b.click();
    });
    // the app sets the Agent list from a quick task or a hand-off without an event; keep the buttons in step
    setInterval(syncPicks, 600);
    drawPicks(); drawScripts();
  });
})();

// ---------- Today: three rings (today, last 7 days, last 30 days) from saved progress; Give a task button ----------
(() => {
  "use strict";
  const NS = "http://www.w3.org/2000/svg", C = 2 * Math.PI * 44;
  function draw(id, name, pct, note, color) {
    const box = document.getElementById(id); if (!box) return;
    const mk = (t, a) => { const e = document.createElementNS(NS, t); for (const k in a) e.setAttribute(k, a[k]); return e; };
    const svg = mk("svg", { viewBox: "0 0 104 104", role: "img", "aria-label": `${name}: ${pct == null ? "nothing counted" : pct + "% done"}` });
    svg.append(mk("circle", { class: "bg", cx: 52, cy: 52, r: 44 }));
    const fg = mk("circle", { class: "fg " + color, cx: 52, cy: 52, r: 44, transform: "rotate(-90 52 52)", "stroke-dasharray": `${C * (pct || 0) / 100} ${C}` });
    svg.append(fg);
    const tx = mk("text", { x: 52, y: 59, "text-anchor": "middle" }); tx.textContent = pct == null ? "–" : pct + "%"; svg.append(tx);
    const lab = document.createElement("div");
    const n = document.createElement("div"); n.className = "b"; n.textContent = name;
    const s = document.createElement("div"); s.className = "xs dim num"; s.textContent = note;
    lab.append(n, s); box.replaceChildren(svg, lab);
  }
  async function span(days) {
    try {
      const T = window.__TAURI__; const rows = (await T.core.invoke("list_progress", { days })) || [];
      let done = 0, total = 0; for (const r of rows) { done += r.done || 0; total += r.total || 0; }
      return { done, total };
    } catch (_) { return { done: 0, total: 0 }; }
  }
  window.wtRings = async (pct, done, total) => {
    draw("ring-today", "Today", total ? pct : null, total ? `${done} of ${total} items` : "Nothing due yet", "c-ok");
    for (const [id, name, days, col] of [["ring-week", "Last 7 days", 7, "c-pri"], ["ring-month", "Last 30 days", 30, "c-info"]]) {
      const r = await span(days);
      draw(id, name, r.total ? Math.round(r.done / r.total * 100) : null, r.total ? `${r.done} of ${r.total} items` : "Fills in day by day", col);
    }
  };
  document.addEventListener("DOMContentLoaded", () => {
    const g = document.getElementById("go-command");
    if (g && !g.dataset.wired) { g.dataset.wired = "1"; g.addEventListener("click", () => { const t = document.querySelector('.tab[data-view="command"]'); if (t) t.click(); }); }
    if (!document.querySelector("#ring-today svg")) { draw("ring-today", "Today", null, "Reading...", "c-ok"); draw("ring-week", "Last 7 days", null, "Reading...", "c-pri"); draw("ring-month", "Last 30 days", null, "Reading...", "c-info"); }
  });
})();

// ---------- Review: the status list shown as the design's segmented buttons, with counts ----------
(() => {
  "use strict";
  const NAMES = { Pending: "Waiting for you", done: "Done", InZoho: "In Zoho", InSite: "On site", all: "All" };
  let counts = {};
  function draw() {
    const sel = document.getElementById("draft-filter"), seg = document.getElementById("draft-seg");
    if (!sel || !seg) return;
    // Three buttons (simpler Review, 2 Jan 2027): Waiting, Done and All. Which done items is a small list beside them.
    const SUB = ["done", "Approved", "InZoho", "Sent", "InSite", "Published", "Rejected"];
    const sub = document.getElementById("draft-done");
    if (sub) { sub.hidden = !SUB.includes(sel.value); if (SUB.includes(sel.value)) sub.value = sel.value; }
    seg.replaceChildren(...[...sel.options].filter((o) => ["Pending", "done", "all"].includes(o.value)).map((o) => {
      const b = document.createElement("button"); b.type = "button"; b.dataset.v = o.value;
      const on = o.value === sel.value || (o.value === "done" && SUB.includes(sel.value));
      b.setAttribute("aria-pressed", on ? "true" : "false");
      b.append(document.createTextNode((NAMES[o.value] || o.textContent) + " "));
      const n = document.createElement("span"); n.className = "num dim"; n.textContent = counts[o.value] != null ? String(counts[o.value]) : "0";
      b.append(n);
      b.addEventListener("click", () => { if (sel.value === o.value) return; sel.value = o.value; sel.dispatchEvent(new Event("change", { bubbles: true })); draw(); });
      return b;
    }));
  }
  window.wtDraftCounts = (n) => { counts = n || {}; draw(); };
  document.addEventListener("DOMContentLoaded", () => {
    const sel = document.getElementById("draft-filter");
    if (sel && !sel.dataset.segWired) { sel.dataset.segWired = "1"; sel.addEventListener("change", draw); draw(); }
  });
})();

// ---------- Top bar engine status (Topbar.dc.html) ----------
(() => {
  "use strict";
  window.wtEngines = (rows) => {
    const box = document.getElementById("top-engines"); if (!box) return;
    box.replaceChildren(...(rows || []).map((r) => {
      const s = document.createElement("span"); s.className = "eng" + (r.idle ? " idle" : "") + (r.st === "working" ? " on" : ""); s.title = r.title || "";
      const b = document.createElement("b"); b.textContent = r.name;
      s.append(b, document.createTextNode(" " + r.st));
      return s;
    }));
  };
})();
