# T12 backend items (owner to run / approve) – wave 1, 28 Dec 2026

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
