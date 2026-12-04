# Discharged patients — Supabase SQL

Gives the dashboard's **Discharged Patients** page the same mechanism the Meta leads page uses:
one row per patient, written in plain words by Supabase, with every step of activity in order.

| File | What it does |
|---|---|
| `setup.sql` | Installs the view `dashboard_discharge_patients` and the function `fn_discharge_patients()`. Creates two new things and changes nothing that exists. Safe to run again. The file has no comment lines, so the whole file can be copied and pasted. |
| `check.sql` | Read-only. Shows how many patients are in the view, by status, and that the function is installed. |
| `undo.sql` | Removes the two things `setup.sql` created. The page then shows its original table again. |
| `proof-days.sql` | Read-only. For the test contact, lists which days are in the discharge history and how many discharge calls and texts each day holds. Use it to confirm no Meta-day activity is inside the discharge history. |

## How to install

1. Open `setup.sql`, copy the whole file, paste it into the Supabase SQL editor, run it.
2. The result is one line starting `DONE - discharge view version 2 is installed.` with the number of patients.

### Version 2 (4 Dec 2026) — wording only

Same columns, same rows, same numbers. Only the words changed, so the page cannot be mistaken for the Meta leads page:

- each call line now starts `Discharge call N` (was `Contact N · Call N`),
- each text line now starts `Discharge text N` (was `Contact N · Text N`),
- the summaries say `discharge calls` / `discharge texts`, and say `in the latest follow-up` when the patient has had more than one follow-up.

Running `setup.sql` again replaces version 1 in place. Run it when no test call is in progress.

## What the page shows from it

The dashboard prints these columns exactly as written and adds no wording of its own:

- `status` — one of: Booked again, In AI follow-up, Needs a human call, Spoke to patient, No answer so far, Not contacted, Do not contact, Follow-up paused, Follow-up stopped.
- `whats_happening` — one sentence: what is happening with the patient now.
- `contacted`, `contact_count`, `contact_summary` — contacted or not, and how many calls and texts (latest follow-up).
- `picked_up` — did they pick up, and how many calls.
- `replied` — fixed text for now: replies to discharge texts are not recorded yet.
- `booked_again` — the first appointment after the latest follow-up started.
- `escalated_to` — who it was passed to and whether the staff task is still open. The person follows the same rule as the task pages: the name on the task, otherwise the owner of that task type.
- `next_step` — the next automatic step, if one is scheduled.
- `timeline` — every step in order. Each item has `run_no`, `type`, `when_uk`, `line`, `detail`, `then`; calls also have `ended` (how the call ended) and `talk_time`.

Step types: `discharge` (a follow-up started), `hold` (not called, with the reason), `call`, `text`, `callback`, `retry`, `escalation` (passed to a person), `ended` (how the follow-up finished).

## Where the rows come from

- Discharge events saved by the automations (call results, text touchpoints, delivery, callback requests, retries). An unanswered call is saved twice by the automations; the view keeps one.
- "Held" discharge records: patients who were discharged while automatic calling was switched off.
- Discharge calls saved as conversations (summary, length, how the call ended).
- The discharge follow-up records (where the follow-up stands, why it stopped).
- Appointments (booked again) and staff tasks raised during a discharge call.

A patient is listed when they are in the contacts table or the discharge record carries their name.

## Who sees it

`fn_discharge_patients()` answers active `owner` and `admin` logins only. Everyone else gets no rows,
and the page then keeps its original table. No table permission is changed.

## Not recorded yet (so not shown)

- The patient's reply to a discharge text.
- The wording of each discharge text (only which text, the channel, and whether it was delivered).

## What is deliberately NOT in this view

Only activity stamped as discharge is read (the discharge events, and calls stamped `AUT-03` or `discharge-reactivation`).
Meta lead calls and texts (stamped `AUT-04`) are never read, even when the same person is both a discharged patient and a Meta lead.
Checked 4 Dec 2026 on a copy of the live records for the test contact: discharge history = 45 steps, all on Wed 2 Dec;
Meta history = 56 steps on Wed 2 Dec (late evening) and Thu 3 Dec; calls in both = 0; staff tasks in both = 0.

## Tested

Installed twice in a local copy of the database built from the live discharge records (3 Dec 2026):
67 patients, 126 steps, no errors. The page was then run against those rows for owner, admin and physio logins.

## replies.sql — discharge text replies (STOP / START), 4 Dec 2026
Run AFTER setup.sql (version 1, with "Name not given"). It refuses to run on any other version, and refuses a second run.
- New table `discharge_text_replies` (one row per GHL reply message) and function `fn_discharge_text_reply` (n8n only).
- STOP to a discharge text -> patient marked do not contact. START -> removed, but only if a STOP text set it; admin task to decide about a call.
- Discharged Patients page: "Replied" shows the real reply, each reply is a step, "Passed to" also counts discharge tasks found by their task reference.
- Undo: replies-undo.sql (view back to version 1; table and function removed; do-not-contact flags already set are left as they are).
Used by n8n workflow "FM Physio - Discharge - Text Reply Watcher [WF-DISCHARGE-007]".

## precontact-check.sql — every stop rule before every discharge call / text, 4 Dec 2026
Read-only function `fn_discharge_precontact_check` (n8n only). Blocks contact when: not exactly one patient record, phone differs, do not contact,
deceased, staff takeover, ignore automation, active red flag, active complaint / refund / dnc / takeover request, open complaint or refund task,
or the patient texted since (callback: since asking; call 2 and texts: since call 1). Used by n8n "Discharge - Pre-Contact Check [WF-DISCHARGE-008]",
which also checks GHL (STOP/DND, stop tags, phone) and PracticeHub (upcoming appointment). Undo: precontact-check-undo.sql.
