// node ai-team/desktop/ui/route.test.js : the Auto pick in the Agent list (J5).
const assert = require("assert");
const { routeLead } = require("./route.js");
const all = ["lead-collections", "lead-communication", "lead-data-ads", "lead-developer", "lead-ecommerce", "lead-engineer", "lead-growth", "lead-marketing", "lead-seo", "lead-video"];
const cases = [
  ["Write this week's SEO report for webtricker.com", "lead-seo"],
  ["Find 10 US white-label agency leads and draft first emails", "lead-collections"],
  ["Draft follow-up steps for the agencies that did not answer", "lead-collections"],
  ["Triage today's inbox and draft replies", "lead-communication"],
  ["Draft job applications for today's job list", "lead-growth"],
  ["Draft tomorrow's LinkedIn post from the content calendar", "lead-marketing"],
  ["Daily product research for abestfive: trending products on Amazon", "lead-ecommerce"],
  ["Fix the CSS bug on the pricing component", "lead-developer"],
  ["Script for a YouTube shorts video", "lead-video"],
  ["How did the Google Ads campaign do, CTR and ROAS", "lead-data-ads"],
  ["Plan today's work", "lead-engineer"],
  ["এসইও রিপোর্ট লেখো", "lead-seo"],
];
for (const [task, want] of cases) assert.strictEqual(routeLead(task, all).lead, want, task);
assert.strictEqual(routeLead("Plan today's work", all).matched, false);
// a lead this PC doesn't have is never picked
assert.strictEqual(routeLead("SEO report", ["lead-engineer", "lead-growth"]).lead, "lead-engineer");
// "seo" inside another word does not count
assert.strictEqual(routeLead("Reseorganize the folder", all).lead, "lead-engineer");
console.log("route.test.js: " + (cases.length + 3) + " passed");
