import { NextRequest, NextResponse } from "next/server";
import { revalidatePath } from "next/cache";
import { agentGuard, agentHeaders } from "@/lib/agentAuth";
import { agentStore } from "@/lib/agentStore";

type Params = { params: Promise<{ slug: string }> };
const DAILY_CAP = 2;

/**
 * Publishes an AI team draft that was approved in the AI team app. Off unless AGENT_API_PUBLISH=true.
 * Only an unpublished post the AI team made; at most 2 a day; needs the app's approval reference.
 */
export const POST = async (req: NextRequest, { params }: Params) => {
  const denied = agentGuard(req);
  if (denied) return denied;
  if (process.env.AGENT_API_PUBLISH !== "true") {
    return NextResponse.json({ success: false, message: "Publishing by the AI team is off (AGENT_API_PUBLISH)." }, { status: 403, headers: agentHeaders });
  }
  const body = (await req.json().catch(() => null)) as Record<string, unknown> | null;
  const approval = typeof body?.approval_ref === "string" ? body.approval_ref.slice(0, 200) : "";
  if (!/^\d{4}-\d{2}-\d{2}\|[A-Za-z0-9._-]{1,150}\.json$/.test(approval)) {
    return NextResponse.json({ success: false, message: "approval_ref is required." }, { status: 422, headers: agentHeaders });
  }
  const { slug } = await params;
  const post = await agentStore.get(slug);
  if (!post) return NextResponse.json({ success: false, message: "Post not found." }, { status: 404, headers: agentHeaders });
  if (post.source !== "ai-team") {
    return NextResponse.json({ success: false, message: "Only AI team posts can be published here." }, { status: 403, headers: agentHeaders });
  }
  if (post.published) return NextResponse.json({ success: true, slug, published: true, already: true }, { headers: agentHeaders });
  if ((await agentStore.publishedToday()) >= DAILY_CAP) {
    return NextResponse.json({ success: false, message: `Daily limit reached (${DAILY_CAP} a day).` }, { status: 429, headers: agentHeaders });
  }
  await agentStore.update(slug, { published: true });
  console.info(`[agent-api] published ${slug} (approved: ${approval})`);
  try {
    revalidatePath("/blog");
    revalidatePath(`/blog/${slug}`);
  } catch {}
  return NextResponse.json({ success: true, slug, published: true }, { headers: agentHeaders });
};
