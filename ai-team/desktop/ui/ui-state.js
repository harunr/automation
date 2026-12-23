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
  function restore(b) {
    b.classList.remove("wt-loading", "wt-success", "wt-error");
    if (b._wt && b._wt.text != null && b.isConnected && b.childElementCount === 0) b.textContent = b._wt.text;
    if (b._wt) { b._wt.text = null; b._wt.timer = null; }
  }
  function flash(b, cls, text, ms) {
    if (!b.isConnected) return;
    b.classList.remove("wt-loading", "wt-success", "wt-error");
    b.classList.add(cls);
    if (text && b.childElementCount === 0) { b._wt.text = b.textContent; b.textContent = text; }
    b._wt.timer = setTimeout(() => restore(b), ms);
  }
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
  if (T && T.core && T.core.invoke) {
    const raw = T.core.invoke.bind(T.core);
    T.core.invoke = function (cmd, args, opts) {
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
  let wired = false;
  document.addEventListener("DOMContentLoaded", () => {
    applyTheme();
    if (wired) return;
    wired = true;
    const tb = document.getElementById("theme-toggle");
    if (tb) tb.addEventListener("click", toggleTheme);
  });
})();
