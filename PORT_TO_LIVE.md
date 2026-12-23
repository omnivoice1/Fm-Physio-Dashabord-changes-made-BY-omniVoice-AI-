# Port to the live dashboard (openclaw903-coder/fm-physio-dashboard) – prepared 23 Dec 2026

All changes below were made and checked on this TEST copy (GitHub Pages). The first commit (da7ccc6) is a plain copy of the live
index.html as of live commit d69390a, so **diff index.html between da7ccc6 and main** = exactly our changes.

    git diff da7ccc6 main -- index.html            # all dashboard changes, one patch
    git diff da7ccc6 main -- ai-costs-function/    # new call_detail action (deploy: ai-costs-function/DEPLOY.md)

## What is in it (owner-checked = ✅)
- ✅ Appointment / Unprocessed rows show the PracticeHub patient name when no contact is linked (needs SQL F4N_3 – already run).
- ✅ Owner Overview: "Attended appointments" = latest started month; "Average spend per appointment" removed.
- ✅ Attendance for all patients (table on Patients + Progress; needs view vw_patient_attendance – already run).
- ✅ Appointments page: boxes Today / Next 7 days / Upcoming / Attended / Rescheduled / Rebooked + Rescheduled/Rebooked filter pills; "Attended appointments" opens Appointments with Attended selected (needs table appointment_reschedules – already run).
- ✅ Patient file: one "Calls, chats & messages" list; each entry shows transcript + recording (stored by n8n WF-FX157-001).
- Not yet owner-checked: FX-171 Appointments "By appointment type" panel, FX-168b appointment-type names for every type (no 50-row limit; the live site also needs n8n WF-PH-005 FX-168b, already live), FX-169 Enquiries name / number given + possible match, FX-164 + FX-164b Enquiries & Leads redesign, FX-159 task detail shows only the task's own conversation, FX-138 High vs Urgent labels, FX-139 last activity (past only), FX-136 Discharged page, FX-133 START on Enquiries, FX-114 hold label.

## Commits (oldest last)
- 2457ff1 FX-168b: Appointments / My Appointments load every appointment type with listAll (was listQ limit 50; the copy now has 65 types after WF-PH-005 FX-168b, so type ids beyond the 50th row such as 67 showed "—"). One line + comment; no SQL needed.
- efeba5e FX-169: Enquiries - unlinked conversations show "Name given: <name> (not verified)", the number masked ("Number given …804" / "Caller ID …804"), "Possible match: <patient> – not verified" when the number (E.164) is on exactly ONE contact (or the GHL contact id matches one; 2+ -> "Number shared by N patients"), opened row "Who contacted us (not verified)" + "Open patient file (possible match – not verified)"; never merged (counting unchanged); an unlinked row with a number leaves "Left no details" for the normal statuses (a name alone stays); search also matches name given + last digits; numbers masked in the list summary column; definitions note updated (interactions select + fx169_cname / fx169_from / fx169_ghl from metadata; no new SQL; port with c7da8eb + 7a565ce)
- 7a565ce FX-164b: Enquiries - a booked person is counted under the channel the booking came from (booking appointment's vw_appointment_source platform, else the AI conversation that booked; PracticeHub / discharge bookings keep the first-contact channel; row shows "First contact: ..."), new status "Left no details" (unknown caller / visitor; not Lost, not Still open), "Of reachable enquiries" conversion under the Conversion KPI, Overview "Lost leads" excludes Left no details (subtitle shows the count), NHS-keyword-only lost reason reads "Booked elsewhere / NHS (from summary)", definitions note updated (no new SQL; port together with c7da8eb)
- c7da8eb FX-164: Enquiries & Leads redesign - 4 KPIs (New enquiries / Booked / Conversion / Still open) with one definition, channel buttons (Phone / Meta leads / Website chat / Instagram / SMS / WhatsApp / Referrals) that filter the whole page, one row per enquiry that opens its conversation + tasks + patient file, "Why not booked" side panel, AI usage & costs collapsed, Patient journey counts moved to Progress, Overview "Lost leads" = Enquiries Lost (appointments select + created_at; tasks / appointments / vw_appointment_source also loaded for the Enquiries page; no new SQL)
- 2597726 FX-163: "Booked via" platform per booking - Appointments boxes (Phone incoming / Meta / Discharge / Website chat / Instagram / SMS / WhatsApp / PracticeHub) as list filters, "Booked via" on list rows + appointment detail; Enquiries AI chat split by platform; patient file labels Vapi rows Website chat / Instagram / SMS / WhatsApp (needs Supabase view vw_appointment_source = fm-physio-testing packs/FX163-booking-platform/FX163_1_VIEW.sql; without it chat bookings read "Chat (platform unknown)"; appointments select + fx163_ch/fx163_int, interactions select + fx160)
- e3b0338 FX-159: task detail - "Conversation for this task" first (only the call/chat linked to the task, open by default); patient's other conversations behind a collapsed button; Team Tasks / My Tasks report panels hidden while a task detail is open (tasks select + interaction_id, correlation_id; interactions select + correlation_id)
- 7ceb278 FX-158: patient file - one "Calls, chats & messages" list with transcript + recording inside each interaction
- 5cb689a FX-157: show call/chat transcripts + recordings (stored on the interaction first, call_detail fallback)
- 1e60d38 Appointments: Rescheduled / Rebooked filter pills next to the status pills (owner)
- 464fe38 Appointments: clickable boxes (Today, Next 7 days, Upcoming, Attended, Rescheduled, Rebooked); Overview "Attended appointments" opens the Attended box
- 2bfb5b7 Attendance table: show UK clinic time regardless of the viewer's time zone
- c452d05 Progress: attendance table for all patients (the Owner Overview 'Attended appointments' box links there)
- 126fb67 Owner Overview: Attended appointments uses the latest started month (not a future month); remove 'Average spend per appointment'; Patients: link to the attendance table
- b225570 CL-147: Patients page - "Attendance (all patients)" table from vw_patient_attendance (every PracticeHub patient, not only linked contacts)
- 5693ca9 FX-137: note - task Red flag badge reads metadata.red_flag only (no text keywords); Urgent follows priority (see FX-138)
- 3047c37 FX-114: Patients 'Follow-ups paused' - a clinical hold from a non-red-flag task is labelled (clinical concern), not (red flag)
- ac9eb36 FX-133: Enquiries - a START text shows as 'Texts switched back on', not as a call request
- 554ca36 FX-136: Discharged Patients - open-task card per follow-up, replies only after the first discharge call, held-back texts shown; stale old KPI row hidden
- 6f0e46e FX-139: last activity / last event use past events only (no future appointment dates)
- a4bf403 FX-138: priority high is labelled High, not Urgent (Urgent only for priority urgent or a red-flag task)
- 3d3c11a Appointments names: load ph_patient_names without ordering (listAll adds an 'id' tie-break; the table has no id)
- f396a50 Appointments: show the PracticeHub patient name when no contact is linked
- da7ccc6 Sync index.html with the live dashboard (openclaw903-coder/fm-physio-dashboard d69390a)
- 72ea983 FX-168c (23 Dec): appointment type names keep & and apostrophes (only < > " stripped; shown via escHtml). Owner-approved.
- 58f7133 FX-171 (23 Dec): Appointments "By appointment type" panel under Booked via - type name / appointments / distinct patients (PracticeHub patient id, else contact) for the current filters (dates or box, Booked via, status pill, physio; rows add up to the list total), top 8 + "Show all types (N)", "Type <id>" / "No type"; click a type = list filter (chip / All / again clears; status pills + Booked via boxes follow it); list rows show the type name. No SQL (needs FX-168b listAll of practicehub_appointment_types for the names).
