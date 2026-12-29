# T12 backend items (owner to run / approve) – waves 1, 2 and 3, 28 Dec 2026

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

## Wave 3 (Meta Ads leads, Referrals, Waiting list, Progress, Physio performance, Payments) – owner to run / approve. Nothing here has been run.
Every wave-3 save uses a path the dashboard already uses: Meta lead popup **Pass to…** = `tasks1Pass` → `fn_task_pass` when the lead has
an open task, else `fn_task_create_for_patient` (falls back to `tasks1Create`); referral popup **Valid / Not valid / Change outcome** =
`tasks2Decide` → `fn_referral_decide` (TASKS2_1); waiting-list popup **Reassign…** = `tasks1Pass` on the entry's admin task. Reads only
(all through the Supabase client the page already has, nothing written): `fn_meta_lead_calls` (TASKS-6, recordings / transcripts when a
lead popup opens), `waiting_list_events` + `waiting_list_offers` (when a waiting-list popup opens), `dashboard_package_sales` (Physio
performance package value, owner login), `staff_members`, and each page's existing loader (t6Load, fx179LoadWaitingList, ProgressData,
PhysioPerfData, AUDITB.payLoad). Items that need the owner:
1. **Referral "Time to check"** – the moment a referral is checked is not saved (only came in + outcome). Proposal
   `T12W3_1_REFERRAL_CHECKED_PROPOSAL.sql` (`fn_referral_mark_checked`, owner / admin, kept in the decision history). Until then the page
   says "not recorded" and the popup's middle step "Checked – not recorded yet"; "Time to outcome" is counted from when it came in.
2. **Waiting list – Remove from list / reopen / 30-day close** – proposal `T12W3_2_WAITING_LIST_ACTIONS_PROPOSAL.sql`
   (`fn_waiting_list_remove`, `fn_waiting_list_reopen`, `fn_waiting_list_close_stale(30)` for a daily n8n schedule). Until then the two
   buttons are disabled ("Available from go-live") and an entry with no reply for 30 days is SHOWN as "Dropped off (no reply for 30
   days)" while its stored status is unchanged. **Send a new offer** = the existing waiting-list automation (WL-00x, still TEST_ONLY) –
   owner decision with the go-live switches, no SQL.
3. **Waiting list for the admin login** – admin-users PAGES list needs "waiting-list" (go-live list #20, one line, with the live port).
   The page opens on "Assigned to: Monique" for the admin login; "Assigned to" = whoever holds the entry's admin task.
4. **Payments by appointment type / by physio** (M12) – payments are recorded per day and method only (`vw_progress_pay_day`), not per
   appointment or physio, so both cards say "Not recorded yet". Needs a read that links PracticeHub payments to the appointment
   (type, practitioner) – new view, owner to approve.
5. **Where each deposit is in the reminders** (Payments edit 5) – the GHL "Booking Deposit" workflow sends the reminders but does not
   report them per invoice, so the column shows "Link sent · reminders not recorded yet" (overdue / due / slot released come from the
   data we have). Needs each reminder saved as an `integration_events` row (payment_status, metric deposit_reminder_1/2/final) from the
   workflow – a GHL / n8n change, owner to approve. The dashboard already reads `metadata.reminders_sent` when it is there.
6. **Refund amounts** – refund decisions carry no £ amount, so "Refunds made" counts refunds and says "£ not recorded yet". Needs the
   amount typed with the decision (FX-184 decision box, like the late-cancellation fee).
7. **Physio performance – Finished the plan, Complaints / praise per physio** – the plan length / "stopped early" is not stored and
   complaint tasks do not say which physio they are about (planned field `metadata.physio_name`), so both columns say "not recorded" /
   "not linked". Check-in scores wait for T17.
8. **Meta texts "Delivered"** – the lead record says whether a text was sent or could not be sent, not whether it was delivered, so the
   popup tags texts "Sent" / "Failed" (red = the one real error). Delivery status needs the GHL delivery event saved with the text.
9. **Recovery "Replied"** (Progress) – counted from recovery `sequence_events` with a reply event; when none are recorded the chart says
   so instead of showing 0.
