import { NextRequest, NextResponse } from "next/server";
import { agentGuard, agentHeaders } from "@/lib/agentAuth";
import { pickAgentFields, slugify } from "@/lib/agentContent";
import { agentStore } from "@/lib/agentStore";

/** GET lists posts. POST creates an UNPUBLISHED post. Publishing goes only through ./[slug]/publish. */
export const GET = async (req: NextRequest) => {
  const denied = agentGuard(req);
  if (denied) return denied;
  const sp = new URL(req.url).searchParams;
  const status = (["published", "draft"].includes(sp.get("status") || "") ? sp.get("status") : "all") as "all";
  const limit = Math.min(200, Math.max(1, Number(sp.get("limit") || 100)));
  const posts = (await agentStore.list(status, limit)).map(({ content, pendingRevision, ...rest }) => ({
    ...rest,
    hasPendingRevision: !!pendingRevision,
  }));
  return NextResponse.json({ success: true, count: posts.length, posts }, { headers: agentHeaders });
};

export const POST = async (req: NextRequest) => {
  const denied = agentGuard(req);
  if (denied) return denied;
  const body = (await req.json().catch(() => null)) as Record<string, unknown> | null;
  if (!body) return NextResponse.json({ success: false, message: "Body must be JSON." }, { status: 400, headers: agentHeaders });
  const { fields, error } = pickAgentFields(body);
  if (error) return NextResponse.json({ success: false, message: error }, { status: 422, headers: agentHeaders });
  if (!fields.title || !fields.content) {
    return NextResponse.json({ success: false, message: "title and content are required." }, { status: 422, headers: agentHeaders });
  }
  const base = slugify(typeof body.slug === "string" && body.slug ? body.slug : fields.title) || "ai-draft";
  let slug = base;
  for (let n = 2; await agentStore.exists(slug); n++) slug = `${base}-${n}`;
  const now = new Date().toISOString();
  await agentStore.create({ ...fields, slug, published: false, source: "ai-team", createdAt: now, updatedAt: now });
  return NextResponse.json({ success: true, slug, published: false }, { status: 201, headers: agentHeaders });
};
