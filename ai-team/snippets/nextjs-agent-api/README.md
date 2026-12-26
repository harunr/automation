# Next.js agent API kit

Drop-in routes that let the Webtricker AI team app put drafts on any Next.js (App Router) site and, after your
Approve in the app, publish them. Same contract as webtricker.com's agent API, so the app's `agent-api` adapter
works with it unchanged.

## What it does
- `GET /api/agent/blogs` lists posts, `POST` creates an **unpublished** post.
- `GET /api/agent/blogs/<slug>` reads one post; `PUT` updates an unpublished AI draft in place, or stores a
  **pending revision** on any other post (live content never changes).
- `POST /api/agent/blogs/<slug>/publish` publishes an AI draft. Off unless `AGENT_API_PUBLISH=true`, only posts
  the AI team made, 2 a day at most, needs the app's approval reference.
- Token auth (`AGENT_API_TOKEN`, 32+ characters), 60 calls an hour per IP, script and event-handler HTML
  stripped, AggregateRating and Review schema refused.

## Install
1. Copy `lib/` and `app/api/agent/` into your project (keep the `@/lib` path alias, or change the imports).
2. Replace the demo JSON store in `lib/agentStore.ts` with your database (implement the six methods). The demo
   writes `data/agent-posts.json`, which does not survive on Vercel or other read-only hosts.
3. Make your blog pages read published posts from the same store.
4. Set on the server: `AGENT_API_TOKEN=<a long random value>` and, when you want publishing,
   `AGENT_API_PUBLISH=true`.
5. In the AI team app: Settings > Targets, add the site with adapter `agent-api`, `api_url`
   `https://<site>/api/agent/blogs`, and the token's name in `key_env`. Tick "Publish after my Approve" if you
   turned publishing on.

## Check it
```powershell
cd D:\automation\ai-team
$t = $env:AGENT_API_TOKEN
Invoke-RestMethod -Uri "https://<site>/api/agent/blogs?limit=1" -Headers @{ Authorization = "Bearer $t" }
```
A `success: true` answer means the app can reach it. A 503 means the token is not set on the server.
