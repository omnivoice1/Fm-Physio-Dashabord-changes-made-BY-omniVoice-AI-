# Meta speed-to-lead leads — Supabase SQL

Two files. Run them in the Supabase Dashboard SQL Editor
(project `qyvkseltcebgkojmmuno`) as the project owner.

1. `setup.sql` — installs version 4 of the view
   `dashboard_meta_stl_leads` (one row per Meta lead) and the function
   `fn_meta_stl_leads()` the dashboard reads it through. Safe to run
   again. It changes no table and no other view.
2. `check.sql` — read-only. Shows 50 view columns, the function, who
   can call it, and the newest leads with their step-by-step history.

## The rule: wording lives in Supabase

The dashboard prints these columns exactly as the view writes them and
adds no wording of its own. To change a sentence, change it in
`setup.sql` — the dashboard and the Supabase table then change together.

- `whats_happening` — one sentence: what is happening with the lead now.
- `contacted`, `contact_count`, `contact_summary` — contacted or not,
  and how many calls and texts (for the lead's latest enquiry).
- `picked_up` — did they pick up, and how many calls.
- `replied` — did they text back, and their last reply.
- `escalated_to` — who it was passed to, and whether the staff task is
  still open.
- `timeline` — every step in order (enquiry, each call, each text, each
  reply, each hand-off to a person). Each item has `line`, `when_uk`,
  `detail` and `then`; calls also have `ended` (how the call ended) and
  `talk_time` (how long the line was open).

The first 40 columns are unchanged from version 2. New columns are only
ever added at the end.

## Who sees Meta leads

`fn_meta_stl_leads()` answers active `owner` and `admin` logins only.
After `TASKS6_1_CHANGE.sql` (24 Dec 2026 FIX-1, owner decision): the active owner, or any active login whose
"Meta Ads leads" page is ticked in Users & Access (`user_page_access` page_key `meta-leads`, allowed) - the same
gate for `fn_meta_stl_leads()`, `fn_meta_stl_enquiries()`, `fn_meta_lead_calls()` and the ads performance. No cost
columns (cost per booking is not shown until the owner confirms it with the client).
Everyone else gets no rows, and the dashboard then keeps its old
interaction-based Meta rows. The function is SECURITY DEFINER, like the
My Work functions, so no table policy is changed.

## What the dashboard does with it

When the function answers, Enquiries & Leads and AI Agents show Meta as
one row per lead. Interactions that belong to a Meta lead (Mona's calls,
texts, replies, pre-call checks) are left out of the other sources, and
other agents' internal pre-call check rows (provider `assistant`) are no
longer shown as Meta. If the function is missing or errors, the page
behaves exactly as before.

## Version 5 – TASKS-6 (24 Dec 2026): the Meta Ads leads page
3. `TASKS6_1_CHANGE.sql` (run AFTER `setup.sql`; same copy as fm-physio-testing `packs/TASKS-6/sql/`) — view version 5
   (the 50 columns above unchanged + 26 at the end: form / ad / ad set, form answers without phone or e-mail, time to the
   first call, called within 5 minutes, out-of-hours flag, open linked tasks, booked from ANY channel after the lead,
   `page_group`; the latest reply now decides "Do not contact"; every timeline step also gets `kind / step / day_uk /
   clock_uk` for the journey by day), the per-form view `dashboard_meta_stl_enquiries`, `fn_meta_lead_calls(ghl_contact_id)`
   (recordings + transcripts), `fn_meta_stl_enquiries()` and `dashboard_meta_ads_performance` (test leads left out — shared
   rule: test_mode, contact 117 / 157, PracticeHub 5099 / 5184, campaign "Test campaign", names starting Zztest / Zz Test). One DO block + one check
   row; stops and changes nothing when something is not as expected. `TASKS6_1_ROLLBACK.sql` puts version 4 back exactly.
