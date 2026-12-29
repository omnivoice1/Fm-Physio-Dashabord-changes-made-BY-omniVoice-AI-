# T12-W5 item 1 – the dashboard assistant: model swap + logins (PROPOSAL ONLY, NOT RUN, nothing deployed)

29 Dec 2026. Owner to approve. Nothing in this file has been run; the live function, the saved model and the key are untouched.

## Why
- The live setting (`ai_settings`, read 28 Dec) is provider `gemini`, model `gemini-2.0-flash`. Google lists that model as shut down
  (1 Jun 2026), so every chat most likely ends in the function's own reply "The AI provider returned an error – check the saved key in
  Settings." (test DB-23 in the testing handover).
- Wave 5 opens the assistant to the admin and physio logins (owner edit: "admins / physios only see their own data"). The page side is
  built (see below), but the server function `ai-assistant` does not know who is asking yet.

## What the page does now (wave 5, TEST only)
- The same call as before: `aiFnPost({ action: "chat", message })` – no new address, no new key, no new table.
- `message` = the question + one bracketed line: who is asking (owner / admin / "a physio (only her own patients; never money; never
  other physios' patients)"), the figures of the pages that login can see (labels and numbers only – **no patient names, phone numbers
  or e-mails leave the page**) and the names of the pages that login can see. Max 1 900 characters (the function cuts at 2 000).
- Physio: a money question or a question about another physio's patients is answered on the page and never sent; an answer that
  contains a £ / $ figure is not shown. No settings button for admin / physio (owner only, as before).
- When the call fails, or the function answers with one of its error lines ("provider returned an error", "not set up", "no provider
  key", "too many requests", the test-address message), the popup says **"The assistant is not available right now."** and still shows
  the figures from the pages and the page links.

## Step 1 – swap the model (owner, 2 minutes, no code)
Option A (recommended, no SQL): owner login → assistant → gear → Provider "Google Gemini", Model `gemini-3.5-flash-lite`, paste the same
Google key → Save key. (The key is sent once to the function and stored in Vault, as today.)
Option B (SQL editor, keeps the saved key):
```sql
-- NOT RUN. Check the model name on Google's current models page first.
update public.ai_settings set model = 'gemini-3.5-flash-lite', updated_at = now() where id = 1 and provider = 'gemini';
select provider, model, updated_at from public.ai_settings where id = 1;
-- Undo: update public.ai_settings set model = 'gemini-2.0-flash', updated_at = now() where id = 1;
```
Cost (8_RUNNING_COSTS_INTERNAL.md §5): $0.30 / $2.50 per million input / output tokens; 100 short questions a month ≈ a few cents.
Step-up if answers are weak: `gemini-3.5-flash`. Then run DB-23 (one question on the live dashboard).

## Step 2 – the function knows who is asking (developer, needs a redeploy – owner to approve)
Proposed change to `ai-assistant/index.ts`, `action === "chat"` (sketch, not applied):
```ts
// who is asking: the signed-in user from the Bearer token, then admin_users (same table the dashboard reads)
const jwt = (req.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, "");
const { data: u } = await supabase.auth.getUser(jwt);
const { data: me } = u?.user ? await supabase.from("admin_users").select("role, active, practitioner_id")
  .eq("user_id", u.user.id).maybeSingle() : { data: null };
if (!me?.active) return json(req, { error: "Sign in again." }, 401);
const system = me.role === "physio"
  ? await liveContextForPhysio(me.practitioner_id)   // her own appointments / patients only, no clinic totals, no money
  : await liveContext();                              // owner / admin: as today
// rules line: "The user message ends with a bracketed block of figures from the dashboard pages this login can see – use them.
// Never give money figures to a physio. Never name or describe patients who are not the physio's own."
```
`liveContextForPhysio(pid)`: counts from `appointments where practitioner_id = pid` (today by status, this month attended / cancelled /
no-show) – nothing clinic-wide. Until step 2 is deployed the server adds only clinic-wide counts (no names, no money) to every chat;
the page guards above keep the physio rules. **Recommended: deploy step 2 together with the live port (P1), not later.**

## Step 3 – TEST address (optional)
To try the assistant on the TEST copy (omnivoice1.github.io), add `https://omnivoice1.github.io` to `ALLOWED_ORIGINS` in the function
(same as FX-184b for the other three functions). Without it the TEST copy always shows "not available right now".
