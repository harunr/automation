import { timingSafeEqual } from "crypto";
import { NextRequest, NextResponse } from "next/server";

/**
 * Bearer-token guard for the AI team agent API (/api/agent/*).
 * Off (503) until AGENT_API_TOKEN (32+ characters) is set. Never accepts the site's admin session.
 * Rate limit: 60 calls an hour per IP, in memory (use Redis or Upstash if you run several instances).
 */
export const agentHeaders = { "Cache-Control": "private, no-store" };
const CALLS_PER_HOUR = 60;
const hits = new Map<string, { n: number; reset: number }>();

const same = (a: string, b: string) => {
  const x = Buffer.from(a);
  const y = Buffer.from(b);
  return x.length === y.length && timingSafeEqual(x, y);
};

export const agentGuard = (req: NextRequest): NextResponse | null => {
  const expected = process.env.AGENT_API_TOKEN || "";
  if (expected.length < 32) {
    return NextResponse.json({ success: false, message: "Agent API is off." }, { status: 503, headers: agentHeaders });
  }
  const h = req.headers.get("authorization") || "";
  const given = h.startsWith("Bearer ") ? h.slice(7).trim() : "";
  if (!given || !same(given, expected)) {
    return NextResponse.json({ success: false, message: "Unauthorized" }, { status: 401, headers: agentHeaders });
  }
  const ip = (req.headers.get("x-forwarded-for") || "").split(",")[0].trim() || "local";
  const now = Date.now();
  const e = hits.get(ip);
  if (!e || e.reset < now) hits.set(ip, { n: 1, reset: now + 3600_000 });
  else if (++e.n > CALLS_PER_HOUR) {
    return NextResponse.json(
      { success: false, message: "Too many agent calls. Try again later." },
      { status: 429, headers: { ...agentHeaders, "Retry-After": String(Math.ceil((e.reset - now) / 1000)) } }
    );
  }
  return null;
};
