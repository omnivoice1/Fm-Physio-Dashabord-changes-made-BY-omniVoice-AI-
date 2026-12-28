# T12 backend items (owner to run / approve) – waves 1 and 2, 28 Dec 2026

Wave 1 (shell, Overview, My tasks, Team tasks) needs **no new SQL and no backend change**. Nothing in this folder has been run.
Every save in wave 1 uses a path the dashboard already uses:

| Action | Existing path |
|---|---|
| Team tasks popup – Pass to… | `tasks1Pass` → `fn_task_pass` (same as the Assign button) |
| Team tasks popup – Mark done (one-line outcome) | `saveTaskDone` → `fn_task_complete` (same as the task popup's Mark done) |
| Team tasks popup – Add note | opens the existing task popup's Comments (task_comments, DESIGNB_1) |
| Fee / refund tasks – Decide… | opens the existing task popup's decision controls (FX-184b) |
| Task history step diagram | `fn_task_journey` (TASKS10_1), read only; falls back to the task's own record |

## Proposals for later waves (not built, not run)
1. **One Overview summary read** (optional). Six Overview boxes are filled by pages that read their numbers only when they are
   opened: Meta Ads leads (4), Waiting list (3), Payments "Money in" / "Waiting for deposit", Progress "Tasks on time".
   Until that page has been opened once in the session, the box says "Open page to load" (never a made-up number).
   A read-only view `vw_overview_summary` (one row, owner / admin RLS like the page views) would fill them on first load.
   Write it with the page waves (Meta = wave 3, Payments / Progress = wave 4, Waiting list = wave 3) so it uses the same rules.
2. **Meta "Speed to first call" (median seconds)** – not recorded as a figure today; the Overview shows the page's existing
   "Called within 5 minutes" box instead. Needs the first outbound call time per lead (wave 3).
3. **Enquiries "Passed to staff – N admin · N others"** – the split by person is not recorded per enquiry; the Overview shows
   the Enquiries page's "need a person" count. Needs the enquiry → task link counted by holder (wave 2).
4. **AI agent cost / minutes** come from the ai-costs function, which only answers the live dashboard address; on TEST the
   Overview says "Not loaded yet". Per-agent cost stored with each call / chat is the AI agents page item (wave 6).

## Wave 2 (Patients, patient file, Appointments, Enquiries) – owner to run / approve. Nothing here has been run.
Every wave-2 save uses a path the dashboard already uses: enquiry popup **Pass to…** = `tasks1Pass` → `fn_task_pass` when the enquiry
has an open task, else a new task through `fn_task_create_for_patient` (AUDITB_1; falls back to `tasks1Create` → `fn_task_create`).
Reads only: `dashboard_packages` (package name / visits / visits left – no money columns), `staff_members`, and the lists the
dashboard already loads. Items that need the owner:
1. **Stop follow-up** – owner to run / approve `T12W2_1_SEQUENCE_STOP_PROPOSAL.sql` (`fn_sequence_stop`, owner / admin only, logged
   in `sequence_events`). Until then the button is shown disabled with "Available from go-live". Check that the follow-up
   automations skip `suppressed` instances before switching it on.
2. **Book appointment** – owner to give the PracticeHub staff link for one patient (the address you see when you open a patient in
   PracticeHub). The dashboard has no PracticeHub patient link today (only the API address and the public "book online" page), so the
   button is disabled with "Available from go-live". With the pattern it becomes a plain link (no booking is written by the dashboard).
3. **Check-in sequence column** (Patients "In a sequence") – owner-approved option: read the GHL contact field "Review Status"
   (R1/R2/R3 Message 1/2 Sent…) in our contact sync, read-only (no GHL workflow edits), or wait for T17 (check-in replies in our
   backend). Until then the column shows only our own sequences: recovery, discharge, Meta and lost chat.
4. **Text message words** – texts show as "Text sent / received" with time and channel; the words are not stored. Saving them is an
   open owner question (new build: store the message body with each sent / received text).
5. **PracticeHub treatment notes** (patient file Notes tab) – need a new read from PracticeHub (API or a synced table). Today the tab
   shows the booking notes we already have and says "Not connected yet – shown from go-live".
6. **Enquiry "First reply" time** – not recorded per enquiry; the popup says "Not recorded yet". Needs the first AI reply time saved
   with the conversation.
7. **Patients "Total paid" / "Deposits" columns** (offered in the mockup's column chooser) – no per-patient payment link in the
   dashboard data yet, so they are left out of the chooser (never a made-up figure). Needs payments linked to the patient.
8. **Clinic hours** – placeholders 8:00 am–7:00 pm, lunch 1:00–2:00 pm, Mon–Fri, in ONE constant (`CLINIC_HOURS_CONFIG` in the
   T12-W2 block, `window.T12_CLINIC_HOURS_CONFIG`). Owner / Stuart to give the real times (Before Go-Live ask); no SQL.
10. **Wave-1 item 1 (one Overview summary read) is no longer needed**: since wave 2 the Overview loads the Meta Ads leads, Waiting
   list, Payments and Progress numbers itself, through each page's own loader, once per session and in parallel.
9. **Enquiries "Passed to …" split** uses the holder of each enquiry's tasks (staff role). Wave-1 item 3 (hand-overs by person)
   stays open for the full hand-over history.
