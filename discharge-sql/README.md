# Discharged patients — Supabase SQL

Gives the dashboard's **Discharged Patients** page the same mechanism the Meta leads page uses:
one row per patient, written in plain words by Supabase, with every step of activity in order.

| File | What it does |
|---|---|
| `setup.sql` | Installs the view `dashboard_discharge_patients` and the function `fn_discharge_patients()`. Creates two new things and changes nothing that exists. Safe to run again. The file has no comment lines, so the whole file can be copied and pasted. |
| `check.sql` | Read-only. Shows how many patients are in the view, by status, and that the function is installed. |
| `undo.sql` | Removes the two things `setup.sql` created. The page then shows its original table again. |

## How to install

1. Open `setup.sql`, copy the whole file, paste it into the Supabase SQL editor, run it.
2. The result is one line starting `DONE - discharge view version 1 is installed.` with the number of patients.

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

## Tested

Installed twice in a local copy of the database built from the live discharge records (3 Dec 2026):
67 patients, 126 steps, no errors. The page was then run against those rows for owner, admin and physio logins.
