# Putting "follow the name" on the live dashboard

Written 3 Dec 2026. This covers ONE change: the dashboard follows the name Supabase writes on each task.
The Meta leads work from the other branch is separate and is not part of this guide.

## 1. What is already live (nothing to redo)

The live dashboard and this test copy use the same Supabase database. These were run on 3 Dec and verified:

| Done in Supabase | Effect |
|---|---|
| Naming rule | A new clinical task goes to the physio of its appointment, then the physio of the patient's most recent appointment, then the physio the agent named, then a random physio. Complaint, package concern and professional enquiry go to Stuart. Refund goes to Monique, with the copy for Stuart. |
| Permissions (added, nothing removed) | A physio can read and complete a task named to them, and can see who that task is about. |
| 12 old tasks renamed | 11 clinical tasks moved from Monique to physios; one professional enquiry moved to Stuart. |

So the only thing left for the live dashboard is the page itself: one file, `index.html`.

## 2. What you need

- Write access to the real dashboard repository (`fm-physio-dashboard`).
- Ten quiet minutes. Every push to that repository's `main` goes live straight away, so do it when nobody is using the dashboard.

Files in this folder:

| File | Use |
|---|---|
| `index.follow-the-name-only.html` | The complete dashboard page with this change and nothing else. |
| `follow-the-name.patch` | The same change as a patch (20 small edits), for when the real page has moved on. |
| `supabase-follow-the-name.sql` | Record of what was run in Supabase, with the undo for each part. Do NOT run it again. |
| `../original.html` | The real dashboard page as it was when this change was built. |

## 3. Step 0 — which way to do it

Open the real repository and look at when `index.html` was last changed.

- **Last changed 3 Dec 2026, "Remove duplicate subfolder index.html"** (the page has not changed since this was built) → use **Way A**.
- **Anything newer** → use **Way B**. Way A would erase the newer changes.

As of 3 Dec 21:40 UTC the real page was unchanged, so Way A applied.

## 4. Way A — the real page has not changed

1. Download `index.follow-the-name-only.html` from this folder.
2. Rename it to `index.html`.
3. In the real repository: **Add file → Upload files**, drop the file in, write a short note ("Follow the name on the task"), and commit to `main`.
4. Wait about a minute, then open the live dashboard and press Ctrl+Shift+R.
5. Do the checks in section 6.

## 5. Way B — the real page has changed since

Give a Claude session that is attached to the real repository this instruction:

> Apply the patch `go-live/follow-the-name.patch` from the repository
> `omnivoice1/Fm-Physio-Dashabord-changes-made-BY-omniVoice-AI-` to `index.html` in this repository
> (`git apply --3way`). Change nothing else. If any part does not apply cleanly, stop and tell me which part.
> After applying, check every inline script in `index.html` for syntax errors.
> Put the result on a new branch and tell me the branch name. Do not push to `main`.

Then look at the branch, and merge it into `main` yourself when you are happy.

The patch touches only these functions: `taskDetailRows`, `taskWithText`, `withFlagHTML`, `taskHistoryText`,
`ownerQueueMatch`, `adminQueueMatch`, `ownerDecisionReason`, `ownerPendingGroup`, `saveTaskDone`, `fetchAll`,
`renderMyPatientFile`, `applyLiveData`, plus three new small helpers and one new list.

## 6. Checks after it is live

The counts change every day, so check the behaviour, not a number.

- [ ] **Physio login:** My Tasks shows only tasks named to that physio. No task of Monique's is in the list.
- [ ] **Physio login:** the bell and the open-tasks tile on Overview show the same count as My Tasks.
- [ ] **Physio login:** My Patients → open a patient → the Tasks box still lists everything about that patient, with no buttons.
- [ ] **Admin login:** Admin Today lists the admin's tasks and no clinical concern tasks.
- [ ] **Stuart's login:** My Tasks holds the tasks named to him (complaints, package concerns, professional enquiries, his copy of each refund).
- [ ] **Stuart's login:** Team Tasks and Owner Overview show physio names ("With: Lucy Byott"), not "Physiotherapy team", for named tasks.
- [ ] **Any login:** every other page looks exactly as before.
- [ ] **Mark done:** complete one task with an outcome; it leaves the list and the save reports success.

## 7. Logins

- A physio's page only works for a login that is linked to that physio (Users page → choose the physio). On 3 Dec only one login was linked, and it was a developer login carrying Lucy's number. Create or link one login per physio.
- Admin and owner logins need no linking: their pages go by role.

## 8. If something looks wrong — undo

- **The page:** in the real repository open the commit you just made and choose **Revert**. The previous page is live again within a minute. Nothing in Supabase needs to change for this: the old page ignores the new permissions.
- **Supabase (only if you want to remove the whole change):** the undo for each part is at the bottom of `supabase-follow-the-name.sql`.

## 9. Still to do when the clinic really goes live

These are not needed to put the page live, but belong to the same change:

- [ ] **Narrow the old physio permission.** Supabase still also allows a physio to complete any task of her patients, as it did before. The new page no longer offers that, but the permission itself is still open. Read the current `tasks_admin_update` permission first, then remove only its two physio parts. Do not guess its text.
- [ ] **New enquiry deadline** is set to 3 and 6 minutes for testing. It was 240 and 480.
- [ ] **Refund pair** (Monique's copy + Stuart's copy, first to complete closes both) has never run on a real refund. Test one.
- [ ] **Deadlines only count in clinic working hours.** A task created in the evening turns late the next working morning.
- [ ] **No instant alert for a new task.** Staff see a new task on the dashboard, or by email once it is late.
- [ ] Test inboxes, alert start date and the other test settings are listed in the main go-live checklist kept with the automation work.

## 10. What this change does NOT do

- No reassign button. The name comes from Supabase only.
- "Passed to Stuart" and "Passed to Admin" still close the task, as before.
- Tasks created before naming existed have no name. They are placed exactly as before.

## 11. Added later: Discharged Patients as cards (3 Dec 2026)

The Discharged Patients page can show one card per patient with a "Full activity" side panel, the same way the Meta leads page works.

- **Supabase first:** run `discharge-sql/setup.sql` (see `discharge-sql/README.md`). Until it is run, the page keeps its original table, so the order does not matter for safety.
- **The page:** `go-live/discharge-cards.patch` holds this change on its own. It goes on top of the follow-the-name change (apply `follow-the-name.patch` first). Both were checked against the real dashboard file as it stood on 3 Dec.
- **Ready file:** `go-live/index.follow-the-name-plus-discharge.html` is the real dashboard page with both changes and without the Meta leads work. Use it the same way as "Way A" above, instead of the follow-the-name-only file, if you want both at once.
- **Undo:** revert the page commit; `discharge-sql/undo.sql` removes the Supabase view and function.
- **4 Dec 2026 — clearer labels:** every card and panel now carries a "Discharge follow-up" label and the time of the last discharge activity, and the panel says it lists discharge history only. The patch and the ready file above already include this. For the matching wording ("Discharge call 1", "Discharge text 1") run `discharge-sql/setup.sql` again (version 2, wording only).
- **Known and NOT changed by this work:** the patient profile and the Enquiries / AI Agents pages do not separate Meta calls from discharge calls. The profile lists every call of a person with no flow label, and those pages sort an outgoing call by its direction, not by which flow made it. Fixing that needs a change in code that the Meta leads branch also edits, so it has to be done once, in one place.
