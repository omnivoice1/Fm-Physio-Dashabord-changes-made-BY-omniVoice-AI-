# FM Physio Dashboard — TEST COPY

A test copy of the FM Physio dashboard, used to try changes safely.
The main dashboard repository is never changed from here.

| Address | What it is |
|---|---|
| `…/index.html` (the default page) | The dashboard WITH the "follow the name" changes |
| `…/original.html` | The dashboard exactly as it is on the main site today, for comparing |

Both pages read and write the SAME live clinic data as the main dashboard. Marking a task done here is real.

Forgot-password, the Users page helpers and the AI assistant only answer the main dashboard address, so they do not work on this copy. Logging in and every task page work.

## What "follow the name" changes (3 Dec 2026)

Supabase now writes a person's name on every new task. The changed page follows that name:

1. **Physio – My Tasks, the bell, the Overview tiles:** the tasks named to that physio, instead of every task of their patients.
   The patient file still lists everything about the patient, read-only, as before.
2. **Admin and Stuart queues:** a named task sits with the person it is named to. Tasks with no name (older ones) are placed exactly as before.
3. **"With:" label and the owner's "pending by person":** show the named person ("With: Lucy Byott") instead of "Physiotherapy team".
4. **Refund pair:** the copy that was closed automatically shows "Completed by …" as its outcome.
5. **Mark done:** the task's notes are re-read from Supabase just before saving, so notes written by the automations after the page loaded are no longer erased.

Until the Supabase permission block has been run, point 1 has no effect: the page keeps showing the previous list.

## Discharged Patients as cards (3 Dec 2026)

The Discharged Patients page shows one card per discharged patient with a "Full activity" side panel (every call with its summary, every text, callback requests, hand-offs to staff). It needs the Supabase view in [`discharge-sql/`](discharge-sql/README.md). Until that is installed the page shows its original table.

## Putting it on the live dashboard

See [`go-live/GO-LIVE.md`](go-live/GO-LIVE.md): what is already live, the exact steps, the checks, and the undo.

## History
- Commit 1 = an exact, unchanged copy of the main dashboard (main repository commit 7a3c125).
- Commit 2 = the changes above, in `index.html` only; `original.html` keeps the unchanged copy.
