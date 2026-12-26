/** Cleans and limits what an agent may send. Publishing, featuring, deleting and ownership stay with an admin. */
const TAGS = "script|style|iframe|object|embed|form|input|button|textarea|select|link|meta|base";

export const cleanAgentHtml = (html: unknown): string =>
  typeof html !== "string"
    ? ""
    : html
        .replace(new RegExp(`<\\s*(${TAGS})\\b[\\s\\S]*?<\\s*\\/\\s*\\1\\s*>`, "gi"), "")
        .replace(new RegExp(`<\\s*(${TAGS})\\b[^>]*\\/?>`, "gi"), "")
        .replace(/\son[a-z]+\s*=\s*("[^"]*"|'[^']*'|[^\s>]+)/gi, "")
        .replace(/\s(href|src|action|formaction|xlink:href)\s*=\s*("|')?\s*(javascript|vbscript|data):[^"'\s>]*("|')?/gi, "")
        .trim();

const line = (v: unknown, max: number) => {
  if (typeof v !== "string") return undefined;
  const t = v.replace(/<[^>]*>/g, " ").replace(/\s+/g, " ").trim();
  return t ? t.slice(0, max) : undefined;
};

export type AgentFields = {
  title?: string;
  content?: string;
  excerpt?: string;
  seoTitle?: string;
  seoDescription?: string;
  focusKeyword?: string;
};

/** AggregateRating and self-made Review schema are refused: search engines treat them as spam. */
export const pickAgentFields = (b: Record<string, unknown>): { fields: AgentFields; error?: string } => {
  const content = cleanAgentHtml(b.content);
  if (/"@type"\s*:\s*"(AggregateRating|Review)"/i.test(content)) {
    return { fields: {}, error: "AggregateRating and Review schema are not allowed." };
  }
  const f: AgentFields = {
    title: line(b.title, 200),
    content: content || undefined,
    excerpt: line(b.excerpt ?? b.excerp, 300),
    seoTitle: line(b.seoTitle, 60),
    seoDescription: line(b.seoDescription, 160),
    focusKeyword: line(b.focusKeyword, 80),
  };
  (Object.keys(f) as (keyof AgentFields)[]).forEach((k) => f[k] === undefined && delete f[k]);
  return { fields: f };
};

export const slugify = (v: string) =>
  v.toLowerCase().replace(/[^a-z0-9\s-]/g, "").trim().replace(/\s+/g, "-").replace(/-+/g, "-").slice(0, 90);
