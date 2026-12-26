import { NextRequest, NextResponse } from "next/server";
import { agentGuard, agentHeaders } from "@/lib/agentAuth";
import { pickAgentFields } from "@/lib/agentContent";
import { agentStore } from "@/lib/agentStore";

type Params = { params: Promise<{ slug: string }> };

export const GET = async (req: NextRequest, { params }: Params) => {
  const denied = agentGuard(req);
  if (denied) return denied;
  const post = await agentStore.get((await params).slug);
  if (!post) return NextResponse.json({ success: false, message: "Post not found." }, { status: 404, headers: agentHeaders });
  return NextResponse.json({ success: true, post }, { headers: agentHeaders });
};

/** An unpublished AI team draft is updated in place. Any other post gets a pending revision; live content never changes. */
export const PUT = async (req: NextRequest, { params }: Params) => {
  const denied = agentGuard(req);
  if (denied) return denied;
  const body = (await req.json().catch(() => null)) as Record<string, unknown> | null;
  if (!body) return NextResponse.json({ success: false, message: "Body must be JSON." }, { status: 400, headers: agentHeaders });
  const { fields, error } = pickAgentFields(body);
  if (error) return NextResponse.json({ success: false, message: error }, { status: 422, headers: agentHeaders });
  if (!Object.keys(fields).length) {
    return NextResponse.json({ success: false, message: "No fields to change." }, { status: 422, headers: agentHeaders });
  }
  const { slug } = await params;
  const post = await agentStore.get(slug);
  if (!post) return NextResponse.json({ success: false, message: "Post not found." }, { status: 404, headers: agentHeaders });
  const note = typeof body.note === "string" ? body.note.slice(0, 500) : undefined;
  if (!post.published && post.source === "ai-team") {
    await agentStore.update(slug, { ...fields, published: false });
    return NextResponse.json({ success: true, slug, mode: "draft-updated", published: false }, { headers: agentHeaders });
  }
  await agentStore.update(slug, { pendingRevision: { ...fields, note, createdAt: new Date().toISOString() } });
  return NextResponse.json({ success: true, slug, mode: "revision-pending" }, { headers: agentHeaders });
};
