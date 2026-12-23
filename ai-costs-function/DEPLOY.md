# ai-costs — `call_detail` action (FX-157, 23 Dec 2026) — for the developer

**Not deployed.** This folder is a copy of the live `ai-costs` Edge Function
(`openclaw903-coder/fm-physio-dashboard/ai-costs-function/index.ts`, as of
22 Dec 2026) with ONE new action, `call_detail`, and the test site's origin
added to CORS. Nothing else in the function changed (`status`, `save_*_key`,
`delete_*_key`, `costs` are byte-for-byte the same code).

## Why

The dashboard has always asked `ai-costs` for `{action: "call_detail"}` to
show a call's / chat's transcript and recording, but the live function only
knows `status / save_* / delete_* / costs`, so it answers
`400 {"error":"Unknown action."}` and the dashboard said "Transcript not
available" on every row.

Since 23 Dec 2026 n8n (workflow WF-FX157-001) also **stores** the transcript
and the recording link on the interaction row, and the dashboard reads that
first. `call_detail` is still useful for:
- calls/chats that ended before the store existed or more than 14 days ago,
- a **fresh recording link** once the stored Retell link has expired
  (Retell links are signed for 24 hours; n8n renews them for 14 days).

## What `call_detail` does

Request (POST, from the signed-in dashboard; `aiCostsFnPost` already sends
`Authorization: Bearer <user access token>` + `apikey`):

```json
{ "action": "call_detail", "provider": "retell", "provider_call_id": "call_…" }
{ "action": "call_detail", "provider": "retell", "provider_call_id": "chat_…" }
{ "action": "call_detail", "provider": "vapi",   "chat_id": "<uuid>" }
{ "action": "call_detail", "provider": "vapi",   "provider_call_id": "<uuid>" }
```

Response:

```json
{ "ok": true, "kind": "voice" | "chat",
  "messages": [{ "role": "agent" | "user", "content": "…" }],
  "transcript": "plain text, only when there are no turns",
  "recording_url": "https://… or empty" }
```

or `{ "ok": false, "error": "unauthorized|forbidden|bad_request|not_found|expired|not_configured|provider_error", "message": "…" }`.

Provider calls (read-only GET, no credit used): Retell `GET /v2/get-call/{id}`
(`call_…`) or `GET /get-chat/{id}` (`chat_…`); Vapi `GET /chat/{id}` or
`GET /call/{id}`. Keys come from Vault via the existing `fm_get_cost_secret`
(same as `costs`) and are never returned.

**Security (stricter than the other actions, because this returns patient
data):**
1. A Supabase Auth bearer token is required and checked with
   `auth.getUser` (no token → 401).
2. The user must be an **active** row in `admin_users` (→ 403 otherwise).
3. The interaction with that provider id must be **visible to that user under
   RLS**: the lookup uses a client built with the anon key + the caller's own
   token, not the service role. A physio therefore only gets transcripts of
   their own patients (→ 404 otherwise). This closes the gap noted in the
   dashboard ("the ai-costs call_detail path is service-role and does NOT
   enforce physio scoping server-side").
4. Same CORS allow-list and per-IP rate limit (20/min) as the other actions.
   `https://omnivoice1.github.io` (the test copy) was added to the allow-list;
   remove that line if the test site must not call the live function.

## Deploy (developer)

Option A — CLI (from a checkout that has `supabase/functions/ai-costs/`):

```bash
cp ai-costs-function/index.ts supabase/functions/ai-costs/index.ts
supabase login
supabase functions deploy ai-costs --project-ref qyvkseltcebgkojmmuno
```

Option B — Supabase Dashboard → Edge Functions → `ai-costs` → Code →
replace `index.ts` with this file → Deploy.

Notes:
- **JWT setting:** leave the function's "Verify JWT" setting as it is today.
  The dashboard already sends the user's token; `call_detail` checks the token
  itself whatever that setting is.
- `SUPABASE_ANON_KEY`, `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` are set
  by Supabase automatically for every Edge Function — nothing to add.
- No SQL is needed (uses the existing `fm_get_cost_secret`, `admin_users`,
  `interactions`).
- The Retell/Vapi keys must be saved (as today, for `costs`).
- Rollback: redeploy the previous `index.ts` (the live repo copy).

## What to test after deploying

1. `status` / `costs` still work: open the dashboard AI costs page — same
   numbers as before.
2. Signed in as the owner, open a patient → "Calls & chats" → a Retell call
   older than 14 days (or any call whose row has no stored transcript):
   transcript + an audio player appear. In the browser network tab the
   `ai-costs` request returns `{"ok":true,"kind":"voice",…}`.
3. A call whose stored recording link has expired (more than 24 h after the
   last renewal, e.g. older than 14 days): the player appears again (fresh
   link from `call_detail`).
4. A Vapi chat: chat bubbles.
5. Signed in as a **physio**: a call of one of their patients works; a
   `call_detail` request (e.g. from the console) with the provider id of a
   patient who is NOT theirs returns 404 `not_found`.
6. Without signing in (curl with no Authorization header):
   `{"ok":false,"error":"unauthorized"}` 401.
7. A made-up id (`call_doesnotexist123`): 404 `not_found` (not a 500).
