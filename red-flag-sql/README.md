# Red flags — Supabase SQL

| File | Status | What it does |
|---|---|---|
| `red-flag-to-stuart.sql` | RUN on 4 Dec 2026 | A new task that names a red flag from the agents' prompts is named to Stuart. Everything else clinical stays with the physio. |
| `patient-record.sql` | NOT RUN YET | (1) Better "denied" handling in the red-flag check. (2) Every red-flag task marks the patient's record as red flag; if there is no record and no other record shares the caller's phone or email, a minimal record is created and the task is linked. (3) When that person later gets a real record (PracticeHub or GHL), the red flag and tasks move to it and the temporary record is retired. (4) `fn_clear_red_flag` — only Stuart (owner) can clear the flag. |
| `patient-record-backfill.sql` | NOT RUN YET | Marks the patient records of the red-flag tasks already on file. Safe to run twice. |
| `patient-record-undo.sql` / `red-flag-to-stuart-undo.sql` | — | Undo. |

The dashboard part (badge, "Red flag on this patient" box, Stuart's Clear button) is in `index.html` of this test copy.
