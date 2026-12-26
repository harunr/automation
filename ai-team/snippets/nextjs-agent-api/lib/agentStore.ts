import { promises as fs } from "fs";
import path from "path";
import type { AgentFields } from "./agentContent";

/**
 * Where agent posts live. Replace the JSON-file store with your own (Prisma, Mongoose, Supabase, Sanity, ...):
 * implement these six methods and change the export at the bottom. The routes never touch storage directly.
 */
export type AgentPost = AgentFields & {
  slug: string;
  published: boolean;
  source: "ai-team" | "person";
  pendingRevision?: AgentFields & { note?: string; createdAt: string };
  createdAt: string;
  updatedAt: string;
};

export interface AgentStore {
  list(status: "all" | "published" | "draft", limit: number): Promise<AgentPost[]>;
  get(slug: string): Promise<AgentPost | null>;
  exists(slug: string): Promise<boolean>;
  create(post: AgentPost): Promise<void>;
  update(slug: string, patch: Partial<AgentPost>): Promise<void>;
  /** How many posts the AI team published since midnight UTC (for the daily cap). */
  publishedToday(): Promise<number>;
}

/** Demo store: data/agent-posts.json. Fine for a static or small site; use a database in production. */
class JsonStore implements AgentStore {
  private file = path.join(process.cwd(), "data", "agent-posts.json");
  private async all(): Promise<{ posts: AgentPost[]; published: string[] }> {
    try {
      return JSON.parse(await fs.readFile(this.file, "utf8"));
    } catch {
      return { posts: [], published: [] };
    }
  }
  private async save(d: { posts: AgentPost[]; published: string[] }) {
    await fs.mkdir(path.dirname(this.file), { recursive: true });
    const tmp = this.file + ".tmp";
    await fs.writeFile(tmp, JSON.stringify(d, null, 2));
    await fs.rename(tmp, this.file);
  }
  async list(status: "all" | "published" | "draft", limit: number) {
    const { posts } = await this.all();
    return posts
      .filter((p) => status === "all" || (status === "published") === p.published)
      .sort((a, b) => b.updatedAt.localeCompare(a.updatedAt))
      .slice(0, limit);
  }
  async get(slug: string) {
    return (await this.all()).posts.find((p) => p.slug === slug) || null;
  }
  async exists(slug: string) {
    return !!(await this.get(slug));
  }
  async create(post: AgentPost) {
    const d = await this.all();
    d.posts.push(post);
    await this.save(d);
  }
  async update(slug: string, patch: Partial<AgentPost>) {
    const d = await this.all();
    const p = d.posts.find((x) => x.slug === slug);
    if (!p) return;
    Object.assign(p, patch, { updatedAt: new Date().toISOString() });
    if (patch.published) d.published.push(new Date().toISOString());
    await this.save(d);
  }
  async publishedToday() {
    const since = new Date();
    since.setUTCHours(0, 0, 0, 0);
    return (await this.all()).published.filter((t) => t >= since.toISOString()).length;
  }
}

export const agentStore: AgentStore = new JsonStore();
