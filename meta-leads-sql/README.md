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
