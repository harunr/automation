# Receive endpoint for custom sites (PHP, Laravel, MERN)

Night test fix J16, 31 Dec 2026. A site that is not WordPress (custom PHP, Laravel, Node/Express with MongoDB,
Next.js) can take approved posts from the AI team app the same way webtricker.com does: through a small endpoint
on the site. The app's `agent-api` adapter (`scripts/push-target-drafts.ps1`) already speaks this contract, so a site
that implements it needs no app change: set it up in `config/targets.json` with `"adapter": "agent-api"`.

Nothing reaches a site until Mosharaf presses Approve & draft or Approve & publish on the draft in Review.

## Target entry (config/targets.json, git-ignored)

```json
"clientsite": {
  "name": "clientsite.com",
  "type": "site",
  "adapter": "agent-api",
  "site_url": "https://clientsite.com",
  "api_url": "https://clientsite.com/api/agent/posts",
  "pages_url": "https://clientsite.com/api/agent/pages",
  "key_env": "CLIENTSITE_AGENT_KEY",
  "mode": "live",
  "allow": ["read", "draft"]
}
```

Add `"publish"` to `allow` (Settings > Targets, Publish after my Approve) only when the site should take
Approve & publish. The key lives in `config\.env` or Settings > Keys under the `key_env` name, never in the file.

## The four calls

All calls carry `Authorization: Bearer <key>` and JSON in UTF-8. Reject anything else with 401.

| Call | When | Body | Answer |
| --- | --- | --- | --- |
| `POST {api_url}` | Approve & draft or Approve & publish on a blog_post | `agent, title, content (HTML), note, slug?, seoTitle?, seoDescription?, focusKeyword?, excerp?` | `201 { "slug", "adminPath" }`, saved **unpublished** |
| `PUT {api_url}/{slug}` | Approve on a blog_revision | the fields it changes | `200 { "slug", "adminPath" }`, still unpublished |
| `POST {api_url}/{slug}/publish` | Approve & publish only, after the POST above | `agent, approval_ref` ("date\|file") | `200 { "published": true }`, or 403 when publishing is off, 429 over the daily limit |
| `POST {pages_url}` | Approve on a landing_page | the post fields plus `pageType` | `201 { "adminPath" }`, always unpublished |

(`excerp` is spelled that way in the app's payload today; accept it.)

## Rules for the site side

- A new post is always saved as a draft first. `/publish` is a separate call, so a site can keep it off with a
  setting (webtricker.com uses `WEBTRICKER_AGENT_PUBLISH`) and answer 403.
- Limit publishing to 2 a day (answer 429 after that). The app also counts.
- Sanitize `content` on the server: strip `<script>`, `<iframe>`, inline event handlers and `javascript:` links,
  whatever the app sent.
- Never let the endpoint delete, unpublish or edit a published post, change users or settings.
- Log each call (time, agent, slug, approval_ref) so a post can be traced to Mosharaf's Approve.
- Compare the key in constant time and keep it out of logs.

## Laravel sketch

```php
// routes/api.php
Route::middleware('agent.key')->prefix('agent')->group(function () {
    Route::post('posts', [AgentPostController::class, 'store']);          // always status = draft
    Route::put('posts/{slug}', [AgentPostController::class, 'update']);   // drafts only
    Route::post('posts/{slug}/publish', [AgentPostController::class, 'publish']); // 403 unless config('agent.publish')
    Route::post('pages', [AgentPageController::class, 'store']);          // always draft
});
```

## Express sketch

```js
app.use("/api/agent", requireAgentKey);            // Bearer key from process.env.AGENT_KEY, timingSafeEqual
app.post("/api/agent/posts", saveDraftPost);       // { status: "draft" }
app.put("/api/agent/posts/:slug", updateDraftPost);
app.post("/api/agent/posts/:slug/publish", publishIfAllowed); // 403 when AGENT_PUBLISH !== "true", 429 over 2 a day
app.post("/api/agent/pages", saveDraftPage);
```

## Not built yet

- **Shopify listings** (kind listing): Shopify's Admin API can save a product as `status: "draft"` or `"active"`,
  which fits the two buttons. It needs a custom app's Admin API token for each store (scope `write_products` only)
  and a test store, so it waits for that. Until then a listing stays Copy text + I put it live.
- **Telegram** carries alerts and the backlog digest to Mosharaf only; no draft kind is sent to a Telegram channel.
