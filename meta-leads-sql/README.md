# Meta speed-to-lead leads — Supabase SQL

Two files. Run them in the Supabase Dashboard SQL Editor
(project `qyvkseltcebgkojmmuno`) as the project owner.

1. `setup.sql` — installs version 6 of the view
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

## Who a hand-off is with (version 5)

When a lead is passed to a person, the wording names the person the
staff task is with, by the same rule as the dashboard's task pages
(`taskNamedPerson` and the SLA rule in `index.html`):

1. the name Supabase stamped on the task (`metadata.assigned_label`;
   the label "Admin" is shown as Monique),
2. otherwise the owner in `task_sla_rules` for that task type,
3. otherwise the wording stays "clinic staff" / "the technical team"
   (also while the task does not exist yet).

So a row reads "passed to Monique" where the task page reads
"With: Monique". If the dashboard's naming rule changes, change the
`esc` block in `setup.sql` too. `check-wording.sql` lists every Meta
hand-off next to the name on its task.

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

## STOP and START (version 6)

A lead who replies STOP shows as "Do not contact". From version 6 that clears
when the same lead later texts START (or UNSTOP), because the phone system then
allows texts again. A STOP sent after the START puts "Do not contact" back.
Nothing else changed: same 50 columns, and every lead without a START reads
exactly as in version 5. To go back, run the version 5 file again.
