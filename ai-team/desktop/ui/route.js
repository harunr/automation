// Auto in the Agent list (J5): picks the lead from the task's words. Plain JS, no build step; app.js calls
// window.wtRouteLead, and node can require this file for tests (ai-team/desktop/ui/route.test.js).
(function (root) {
  "use strict";
  // Each lead with the words that point to it. A longer phrase counts more than a single word, so "cold email"
  // beats "email". Bangla words are there for voice tasks typed in Bangla.
  const TOPICS = [
    ["lead-seo", ["seo", "search console", "gsc", "ranking", "rank", "keyword", "backlink", "link building", "guest post", "schema", "sitemap", "meta description", "canonical", "indexing", "aeo", "geo", "llms.txt", "core web vitals", "citation", "nap", "serp", "এসইও", "কিওয়ার্ড"]],
    ["lead-collections", ["cold email", "follow-up", "follow up", "followup", "outreach", "prospect", "lead list", "leads", "agency leads", "white-label", "white label", "zoho draft", "email draft", "কোল্ড ইমেইল", "লিড"]],
    ["lead-communication", ["inbox", "reply", "replies", "chat", "whatsapp", "client message", "triage", "respond", "answer the client", "রিপ্লাই", "মেসেজ"]],
    ["lead-growth", ["job", "jobs", "apply", "application", "cv", "resume", "cover letter", "upwork", "proposal", "bid", "fiverr", "remote role", "চাকরি", "জব"]],
    ["lead-marketing", ["linkedin post", "facebook post", "social", "content calendar", "caption", "post for", "carousel", "brand", "newsletter", "পোস্ট"]],
    ["lead-video", ["youtube", "video", "shorts", "script for a video", "voiceover", "thumbnail", "channel", "ভিডিও"]],
    ["lead-ecommerce", ["affiliate", "amazon", "associates", "product research", "winning product", "trending product", "shopify", "woocommerce", "store", "abestfive", "abestever", "buybestforyou", "review post", "অ্যাফিলিয়েট"]],
    ["lead-developer", ["bug", "fix the code", "code", "build", "deploy", "pull request", " pr ", "repo", "component", "css", "next.js", "react", "laravel", "plugin", "theme", "api", "error", "ডেভেলপ"]],
    ["lead-data-ads", ["ads", "ad campaign", "google ads", "meta ads", "facebook ads", "analytics", "ga4", "conversion", "ctr", "roas", "dashboard numbers", "report numbers"]],
  ];

  function score(text, words) {
    let n = 0;
    for (const w of words) {
      const re = new RegExp("(^|[^\\p{L}\\p{N}])" + w.trim().replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + "($|[^\\p{L}\\p{N}])", "iu");
      if (re.test(" " + text + " ")) n += w.trim().includes(" ") ? 2 : 1;
    }
    return n;
  }

  /** The lead for a task, from the leads this PC has. lead-engineer when nothing matches (it plans and hands out). */
  function routeLead(task, agents) {
    const have = new Set(agents || []);
    const text = String(task || "").toLowerCase();
    let best = null, bestN = 0;
    for (const [lead, words] of TOPICS) {
      if (have.size && !have.has(lead)) continue;
      const n = score(text, words);
      if (n > bestN) { best = lead; bestN = n; }
    }
    const fallback = !have.size || have.has("lead-engineer") ? "lead-engineer" : [...have].find((a) => a.startsWith("lead-")) || "lead-engineer";
    return { lead: best || fallback, matched: bestN > 0 };
  }

  root.wtRouteLead = routeLead;
  if (typeof module !== "undefined" && module.exports) module.exports = { routeLead };
})(typeof window !== "undefined" ? window : globalThis);
