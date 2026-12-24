-- TASKS-6 ROLLBACK (24 Dec 2026). Paste into the Supabase SQL Editor and click Run. Safe to run again. ONE statement + check row.
-- Puts dashboard_meta_stl_leads back to VERSION 4 exactly (meta-leads-sql/setup.sql) with the same grants it has now,
-- re-creates fn_meta_stl_leads() as in setup.sql, and drops the objects TASKS6_1_CHANGE.sql made (only when they carry the
-- TASKS-6 label). No table, row or policy is touched. If anything else depends on the lead view, it stops with
-- TASKS6_ROLLBACK_STOPPED and nothing is changed. The Meta Ads leads page then shows "Needs one setup step" again and
-- keeps working from the version 4 columns. fn_meta_stl_leads() goes back to the setup.sql gate (owner / admin role); the shared
-- test list goes back to the TASKS3_2 version (no contact 151) and fn_is_test_contact to the DESIGN-B rule.
do $tasks6rb$
declare
  v_obj  text;
  v_acl  aclitem[];
  v_item record;
begin
  if to_regclass('public.dashboard_meta_stl_leads') is null then
    raise exception 'TASKS6_ROLLBACK_STOPPED: dashboard_meta_stl_leads does not exist - nothing changed';
  end if;
  if coalesce(obj_description('public.dashboard_meta_stl_leads'::regclass, 'pg_class'), '') not like 'TASKS-6%' then
    raise notice 'dashboard_meta_stl_leads is not the TASKS-6 version - it is left as it is';
  end if;
  foreach v_obj in array array['public.dashboard_meta_ads_performance', 'public.dashboard_meta_stl_enquiries'] loop
    if to_regclass(v_obj) is not null and coalesce(obj_description(to_regclass(v_obj), 'pg_class'), '') not like 'TASKS-6%' then
      raise exception 'TASKS6_ROLLBACK_STOPPED: % was not made by TASKS-6 - nothing dropped', v_obj;
    end if;
  end loop;

  execute 'drop view if exists public.dashboard_meta_ads_performance';
  execute 'drop function if exists public.fn_meta_ads_performance()';
  execute 'drop function if exists public.fn_meta_lead_calls(text)';
  execute 'drop function if exists public.fn_meta_stl_enquiries()';

  if coalesce(obj_description('public.dashboard_meta_stl_leads'::regclass, 'pg_class'), '') like 'TASKS-6%' then
    -- keep the grants the view has now, then rebuild version 4 (a view cannot lose columns in place)
    select c.relacl into v_acl from pg_class c where c.oid = 'public.dashboard_meta_stl_leads'::regclass;
    execute 'drop function if exists public.fn_meta_stl_leads()';
    execute 'drop view public.dashboard_meta_stl_leads';      -- stops (nothing changed) if another object uses it
    execute $v4$
create or replace view public.dashboard_meta_stl_leads
with (security_invoker = true) as
with ev as (
  select e.id, e.event_type, e.status, e.occurred_at, e.correlation_id, e.source_event_id, e.metadata,
         e.metadata->>'ghl_contact_id' as ghl_contact_id
  from public.integration_events e
  where e.source_system = 'fm_meta_stl'
    and e.metadata->>'ghl_contact_id' is not null
),
leads as (
  select ghl_contact_id,
         min(occurred_at) as first_seen_at,
         max(occurred_at) as last_activity_at,
         bool_or((metadata->>'test_mode') = 'true') as test_mode
  from ev group by ghl_contact_id
),
first_launch as (
  select distinct on (ghl_contact_id) ghl_contact_id, metadata->'lead' as lead, metadata->>'cycle_ref' as cycle_ref
  -- v2: lead details come from the launch when there is one, otherwise from the first row that carries them
  -- (text-only, stopped and incomplete leads have no launch).
  from ev where jsonb_typeof(metadata->'lead') = 'object'
  order by ghl_contact_id, (event_type = 'meta_stl_launch') desc, id asc
),
latest_cycle as (
  select distinct on (ghl_contact_id) ghl_contact_id, metadata->>'cycle_ref' as cycle_ref
  from ev where metadata ? 'cycle_ref'
  order by ghl_contact_id, id desc
),
calls as (
  select ev.ghl_contact_id, ev.id, ev.occurred_at,
         nullif(ev.metadata->>'contact_attempt', '')::int as attempt,
         (ev.metadata->>'is_callback') = 'true' as is_callback,
         ev.metadata->>'outcome' as outcome,
         ev.metadata->>'classification_note' as note,
         ev.metadata->>'disconnection_reason' as provider_reason,
         ev.metadata->>'call_summary' as call_summary,
         nullif(ev.metadata->>'callback_time_said', '') as callback_time_said,
         ev.metadata->>'call_id' as call_id,
         nullif(ev.metadata->>'call_end_state', '') as end_state,
         (ev.metadata->>'wants_details_by_text') = 'true' as wants_details_by_text,
         i.id as interaction_id, i.recording_reference, i.transcript_reference, i.outcome as call_disposition
  from ev
  left join public.interactions i
    on i.provider = 'retell' and i.provider_interaction_id = ev.metadata->>'call_id'
  where ev.event_type = 'meta_stl_call_result'
),
texts as (
  select ghl_contact_id, id, metadata->>'sms_kind' as sms_kind,
         coalesce((metadata->'delivery'->>'at')::timestamptz, occurred_at) as sent_at,
         metadata->'delivery'->>'text' as body
  from ev
  where event_type = 'meta_stl_sms_due' and status = 'processed' and metadata->'delivery'->>'status' = 'success'
),
replies as (
  select ghl_contact_id, id, coalesce((metadata->>'received_at')::timestamptz, occurred_at) as received_at,
         metadata->>'body' as body, metadata->>'interpretation' as interpretation, metadata->>'action' as action,
         metadata->>'reader' as reader
  from ev where event_type = 'meta_stl_reply'
),
-- v2: the latest reason Mona did not call this lead at all (safety stop, already booked, details missing, not open to AI calls)
gate_block as (
  select distinct on (ghl_contact_id) ghl_contact_id, occurred_at,
         case when event_type = 'meta_stl_stopped'
              then case when metadata->>'stop_reason' = 'booked_in_practicehub' then 'already_booked' else 'safety_stop' end
              else metadata->>'kind' end as block_type,
         coalesce(metadata->>'stop_detail', metadata->>'reason') as detail
  from ev
  where event_type = 'meta_stl_stopped'
     or (event_type = 'meta_stl_escalation_due' and metadata->>'kind' in ('lead_incomplete', 'no_ai_call'))
  order by ghl_contact_id, id desc
),
intro_text as (
  select distinct on (ghl_contact_id) ghl_contact_id, metadata->>'consent_state' as consent_state
  from ev where event_type = 'meta_stl_sms_due' and metadata->>'sms_kind' = 'no_ai_call_intro'
  order by ghl_contact_id, id desc
),
next_call as (
  select distinct on (ghl_contact_id) ghl_contact_id, (metadata->>'due_at')::timestamptz as due_at,
         nullif(metadata->>'contact_attempt', '')::int as attempt, metadata->>'reason' as reason
  from ev where event_type = 'meta_stl_call_due' and status = 'received'
  order by ghl_contact_id, (metadata->>'due_at')::timestamptz asc
),
last_plan as (
  select distinct on (ghl_contact_id) ghl_contact_id, metadata->>'decision' as decision, occurred_at
  from ev where event_type = 'meta_stl_plan'
  order by ghl_contact_id, id desc
),
escalations as (
  select ghl_contact_id, count(*) as n,
         (array_agg(metadata->>'kind' order by id desc))[1] as last_kind,
         (array_agg(metadata->>'reason' order by id desc))[1] as last_reason,
         max(occurred_at) as last_at
  from ev where event_type = 'meta_stl_escalation_due'
  group by ghl_contact_id
),
agg as (
  select l.ghl_contact_id,
    (select count(*) from calls c where c.ghl_contact_id = l.ghl_contact_id) as calls_made,
    (select count(*) from calls c where c.ghl_contact_id = l.ghl_contact_id and c.outcome = 'answered') as calls_answered,
    (select count(*) from texts t where t.ghl_contact_id = l.ghl_contact_id) as texts_sent,
    (select count(*) from replies r where r.ghl_contact_id = l.ghl_contact_id) as replies_received,
    (select bool_or(c.call_disposition = 'appointment_booked') from calls c where c.ghl_contact_id = l.ghl_contact_id) as booked_by_ai,
    (select bool_or(r.interpretation in ('opt_out', 'decline')) from replies r where r.ghl_contact_id = l.ghl_contact_id) as opted_out,
    (select bool_or(r.interpretation = 'opt_out') from replies r where r.ghl_contact_id = l.ghl_contact_id) as stop_by_text,
    (select bool_or(r.interpretation = 'already_booked') from replies r where r.ghl_contact_id = l.ghl_contact_id) as says_booked,
    (select bool_or(r.interpretation = 'wants_info') from replies r where r.ghl_contact_id = l.ghl_contact_id) as asked_info_by_reply,
    (select bool_or(c.wants_details_by_text) from calls c where c.ghl_contact_id = l.ghl_contact_id) as asked_info_on_call,
    (select max(t.sent_at) from texts t where t.ghl_contact_id = l.ghl_contact_id and t.sms_kind = 'info_details') as info_text_sent_at,
    exists (select 1 from ev x where x.ghl_contact_id = l.ghl_contact_id and x.event_type = 'meta_stl_launch') as has_launch,
    (select max(x) from (
        select max(c.occurred_at) x from calls c where c.ghl_contact_id = l.ghl_contact_id
        union all select max(t.sent_at) from texts t where t.ghl_contact_id = l.ghl_contact_id
        union all select max(r.received_at) from replies r where r.ghl_contact_id = l.ghl_contact_id) z) as last_contact_at
  from leads l
),
-- ================= v3: plain-English columns (added at the end, nothing above is changed) =================
-- One enquiry = one cycle. A repeat form while we are already following up is not a new enquiry.
cyc as (
  select ghl_contact_id, metadata->>'cycle_ref' as cycle_ref, min(occurred_at) as started_at,
         row_number() over (partition by ghl_contact_id order by min(id)) as enquiry_no
  from ev
  where metadata->>'cycle_ref' is not null and event_type <> 'meta_stl_duplicate_submission'
  group by ghl_contact_id, metadata->>'cycle_ref'
),
evx as (
  select ev.*, coalesce(c.enquiry_no, f.enquiry_no, 1) as enquiry_no
  from ev
  left join cyc c on c.ghl_contact_id = ev.ghl_contact_id and c.cycle_ref = ev.metadata->>'cycle_ref'
  left join lateral (select max(c2.enquiry_no) as enquiry_no from cyc c2
                     where c2.ghl_contact_id = ev.ghl_contact_id and c2.started_at <= ev.occurred_at) f on true
),
-- Same wording as next_step above. If you change one, change the other.
dl(decision, label) as (values
  ('answered_wants_info', 'Answered – asked for the details, passed to staff'),
  ('answered_thinking_it_over', 'Answered – thinking it over, passed to staff'),
  ('answered_wrong_person', 'Answered – wrong person, passed to staff'),
  ('answered_not_interested', 'Answered – not interested'),
  ('sms1_and_retry', 'Missed – text sent, calling again'),
  ('failed_sms_and_retry', 'Call did not connect – text sent, calling again'),
  ('final_sms_and_escalate', 'Missed again – final text sent, passed to staff'),
  ('callback_scheduled', 'Lead asked for a callback – call booked'),
  ('callback_time_unclear', 'Callback asked, time unclear – passed to staff'),
  ('answered_complete', 'Answered – no more calls needed'),
  ('answered_analysis_missing', 'Answered – result unclear, passed to staff'),
  ('callback_on_final_call_task_by_mona', 'Wants another callback – staff task created'),
  ('technical_failure_no_retry', 'Number problem – passed to staff'),
  ('technical_failure', 'Call failed – passed to technical team'),
  ('launch_record_missing', 'Launch record missing – passed to technical team')
),
-- Every step for the lead, one line each, in plain words
tl_raw as (
  -- the enquiry itself
  select c.ghl_contact_id, c.enquiry_no, c.started_at as at, 0::bigint as sort_id, 'enquiry'::text as type,
         false as is_contact, null::boolean as picked_up,
         case when c.enquiry_no = 1 then 'New enquiry received from the Meta form'
              else 'Lead enquired again (enquiry ' || c.enquiry_no || ')' end as line,
         null::text as detail, null::text as then_text, null::bigint as interaction_id, null::text as task_id
  from cyc c
  union all
  select l.ghl_contact_id, 1, l.first_seen_at, 0, 'enquiry', false, null,
         'New enquiry received from the Meta form', null, null, null, null
  from leads l where not exists (select 1 from cyc c where c.ghl_contact_id = l.ghl_contact_id)
  union all
  -- calls
  select c.ghl_contact_id, x.enquiry_no, c.occurred_at, c.id, 'call', true, coalesce(c.outcome = 'answered', false),
         case when c.is_callback then 'Callback call' else 'Call' end || ' – ' ||
         case
           when c.outcome = 'answered' and c.call_disposition = 'appointment_booked' then 'picked up and booked an appointment'
           when c.outcome = 'answered' then 'picked up' || coalesce(case c.end_state
                  when 'callback_agreed' then ', asked to be called back'
                  when 'thinking_it_over' then ', wants to think it over'
                  when 'wants_info' then ', asked for the details'
                  when 'not_interested' then ', not interested'
                  when 'wrong_person' then ', wrong person' end, '')
           when c.outcome = 'unanswered' and c.note = 'voicemail_detected_in_transcript' then 'voicemail, no message left'
           when c.outcome = 'unanswered' and c.provider_reason = 'user_hangup' then 'no conversation, the line was cut straight away'
           when c.outcome = 'unanswered' then 'no answer'
           when c.outcome in ('failed', 'launch_failed') then 'did not connect'
           else coalesce(replace(c.outcome, '_', ' '), 'result not recorded')
         end,
         nullif(concat_ws(' ', nullif(c.call_summary, ''),
                case when c.callback_time_said is not null then 'Callback time they said: "' || c.callback_time_said || '".' end), ''),
         coalesce(dl.label, p.metadata->>'decision'),
         c.interaction_id, null
  from calls c
  join evx x on x.id = c.id
  left join ev p on p.event_type = 'meta_stl_plan' and p.ghl_contact_id = c.ghl_contact_id
                and p.source_event_id = 'plan:' || x.source_event_id
  left join dl on dl.decision = p.metadata->>'decision'
  union all
  -- texts we sent (or tried to send)
  select x.ghl_contact_id, x.enquiry_no, coalesce((x.metadata->'delivery'->>'at')::timestamptz, x.occurred_at), x.id, 'text',
         (x.status = 'processed' and x.metadata->'delivery'->>'status' = 'success'), null,
         case when x.status = 'processed' and x.metadata->'delivery'->>'status' = 'success'
              then 'Text sent – ' else 'Text could not be sent – ' end ||
         case x.metadata->>'sms_kind'
           when 'missed_first_call' then 'after the missed call'
           when 'call_failed' then 'after the call did not connect'
           when 'missed_final_call' then 'final text after the last missed call'
           when 'missed_callback' then 'after the missed callback'
           when 'reply_confirm' then 'confirming the time they asked for'
           when 'no_ai_call_intro' then 'intro text (not open to AI calls)'
           when 'info_details' then 'the details they asked for'
           else coalesce(replace(x.metadata->>'sms_kind', '_', ' '), 'text') end,
         x.metadata->'delivery'->>'text', null, null, null
  from evx x
  where x.event_type = 'meta_stl_sms_due' and x.status in ('processed', 'failed')
  union all
  -- texts the lead sent back
  select x.ghl_contact_id, x.enquiry_no, r.received_at, r.id, 'reply', false, null,
         'Lead replied by text – ' || case r.interpretation
           when 'opt_out' then 'asked us to stop'
           when 'decline' then 'not interested'
           when 'time' then 'gave a time to call'
           when 'asap' then 'asked to be called now'
           when 'already_booked' then 'says they are already booked'
           when 'wants_info' then 'asked for the details by text'
           when 'question' then 'asked a question'
           when 'other' then 'not clear'
           else coalesce(replace(r.interpretation, '_', ' '), 'not clear') end,
         r.body,
         case r.action
           when 'call_rescheduled_from_reply' then 'Call booked for the time they asked'
           when 'calls_cancelled_opt_out' then 'Calls and texts stopped'
           when 'calls_cancelled_declined' then 'Calls cancelled'
           when 'calls_cancelled_already_booked' then 'Calls cancelled – staff to check'
           when 'info_text_queued' then 'Details sent by text'
           when 'review_info_already_sent' then 'Details were already sent – passed to clinic staff'
           when 'review_call_cap_reached' then 'No more AI calls allowed – passed to clinic staff'
           when 'review_call_in_progress' then 'A call was in progress – passed to clinic staff'
           when 'review_no_lead_payload' then 'Passed to clinic staff to read'
           when 'staff_review' then 'Passed to clinic staff to read'
           else replace(r.action, '_', ' ') end,
         null, null
  from replies r join evx x on x.id = r.id
  union all
  -- passed to a person
  select x.ghl_contact_id, x.enquiry_no, x.occurred_at, x.id, 'escalation', false, null,
         case
           when x.status = 'processed' or (x.status = 'failed' and x.metadata->'escalation'->>'task_id' is not null)
             then case when x.metadata->>'kind' = 'technical' then 'Passed to the technical team' else 'Passed to clinic staff' end
           when x.status = 'failed' then 'Could not be passed to staff (system error)'
           else case when x.metadata->>'kind' = 'technical' then 'Being passed to the technical team now' else 'Being passed to clinic staff now' end
         end || ' – ' || case x.metadata->>'kind'
           when 'unreached' then 'could not reach the lead'
           when 'callback_unclear' then 'asked for a callback, time not clear'
           when 'technical' then 'call could not be placed'
           when 'reply_review' then 'lead replied by text, needs reading'
           when 'already_booked' then 'already has an appointment'
           when 'safety_stop' then 'stopped by the safety check'
           when 'no_ai_call' then 'not open to AI calls, please ring them'
           when 'lead_incomplete' then 'phone or details missing'
           when 'wants_info' then 'asked for the details'
           when 'thinking_it_over' then 'thinking it over'
           when 'wrong_person' then 'wrong person answered'
           else coalesce(replace(x.metadata->>'kind', '_', ' '), 'needs a person') end,
         nullif(concat_ws(' ', nullif(x.metadata->>'reason', ''),
                case when x.metadata->'escalation'->>'task_id' is not null and x.metadata->'escalation'->>'email_status' is distinct from 'success'
                     then 'The alert email was not sent.' end), ''),
         case when t.id is not null then 'Staff task ' || t.id || ' – ' || case t.status
                when 'open' then 'still open' when 'completed' then 'done' when 'cancelled' then 'cancelled'
                else replace(t.status, '_', ' ') end end,
         null, x.metadata->'escalation'->>'task_id'
  from evx x
  left join public.tasks t on t.id::text = x.metadata->'escalation'->>'task_id'
  where x.event_type = 'meta_stl_escalation_due' and x.status <> 'ignored'
  union all
  -- stopped before or between contacts
  select x.ghl_contact_id, x.enquiry_no, x.occurred_at, x.id, 'stopped', false, null,
         case when x.metadata->>'stop_reason' = 'booked_in_practicehub'
              then 'Contact stopped – they already have an appointment'
              else 'Contact stopped by the safety check' end,
         nullif(coalesce(x.metadata->>'stop_detail', x.metadata->>'reason'), ''), null, null, null
  from evx x where x.event_type = 'meta_stl_stopped'
  union all
  -- form sent again while we were already following up
  select x.ghl_contact_id, x.enquiry_no, x.occurred_at, x.id, 'form_again', false, null,
         'Lead sent the form again – already being followed up, nothing new started', null, null, null, null
  from evx x where x.event_type = 'meta_stl_duplicate_submission'
),
tl as (
  select r.*,
         case when r.is_contact then sum(r.is_contact::int) over (partition by r.ghl_contact_id, r.enquiry_no
                                                                order by r.at, r.sort_id rows unbounded preceding) end as contact_no
  from tl_raw r
),
cur as (
  select l.ghl_contact_id,
         coalesce((select max(c.enquiry_no) from cyc c where c.ghl_contact_id = l.ghl_contact_id), 1) as enquiry_count,
         coalesce((select max(c.started_at) from cyc c where c.ghl_contact_id = l.ghl_contact_id), l.first_seen_at) as latest_enquiry_at
  from leads l
),
now_counts as (
  select cu.ghl_contact_id, cu.enquiry_count, cu.latest_enquiry_at,
         count(*) filter (where t.type = 'call')                    as calls,
         count(*) filter (where t.type = 'call' and t.picked_up)    as picked,
         count(*) filter (where t.type = 'text' and t.is_contact)   as texts,
         count(*) filter (where t.type = 'reply')                   as replies,
         (array_agg(t.detail order by t.at desc, t.sort_id desc) filter (where t.type = 'reply'))[1]      as last_reply,
         (array_agg(t.line order by t.at desc, t.sort_id desc) filter (where t.type = 'escalation'))[1]   as last_esc_line,
         (array_agg(t.then_text order by t.at desc, t.sort_id desc) filter (where t.type = 'escalation'))[1] as last_esc_task
  from cur cu
  left join tl t on t.ghl_contact_id = cu.ghl_contact_id and t.enquiry_no = cu.enquiry_count
  group by cu.ghl_contact_id, cu.enquiry_count, cu.latest_enquiry_at
),
base as (
select
  co.id                                                    as contact_id,
  l.ghl_contact_id,
  coalesce(nullif(concat_ws(' ', co.first_name, co.last_name), ''), fl.lead->>'lead_name') as patient_name,
  'Meta speed-to-lead'::text                               as source,
  'AUT-04'::text                                           as automation_ref,
  fl.lead->>'ghl_opportunity_id'                           as ghl_opportunity_id,
  coalesce(fl.lead->'mona_context'->>'customer_problem', fl.lead->>'lead_source') as enquired_about,
  l.test_mode,
  lc.cycle_ref                                             as current_cycle_ref,
  l.first_seen_at                                          as enquiry_received_at,

  -- Status shown on the page (one word-group per lead)
  case
    when a.opted_out then 'Do not contact'
    when a.booked_by_ai then 'Booked by AI'
    when nc.due_at is not null then 'In AI follow-up'
    when e.n > 0 and (lp.decision is null or lp.decision not in ('answered_complete'))
         and e.last_at >= coalesce(lp.occurred_at, e.last_at) then 'Needs a human call'
    when lp.decision in ('answered_complete', 'answered_not_interested') then 'Spoke to lead'
    else 'In AI follow-up'
  end                                                      as status,

  a.calls_made                                             as attempts,
  a.calls_answered,
  a.texts_sent,
  a.replies_received,
  a.last_contact_at,

  -- Last call
  lcall.occurred_at                                as last_call_at,
  case lcall.outcome
    when 'answered' then 'Answered'
    when 'unanswered' then case when lcall.note = 'voicemail_detected_in_transcript' then 'Voicemail (no message left)' else 'No answer' end
    when 'failed' then 'Did not connect'
    when 'launch_failed' then 'Did not connect'
    else lcall.outcome
  end                                                      as last_call_result,
  lcall.call_summary                               as last_call_summary,
  lcall.recording_reference                        as last_call_recording,
  lcall.interaction_id                             as last_call_interaction_id,

  -- What happens next
  coalesce(case lp.decision
    when 'answered_wants_info' then 'Answered – asked for the details, passed to staff'
    when 'answered_thinking_it_over' then 'Answered – thinking it over, passed to staff'
    when 'answered_wrong_person' then 'Answered – wrong person, passed to staff'
    when 'answered_not_interested' then 'Answered – not interested'
    when 'sms1_and_retry' then 'Missed – text sent, calling again'
    when 'failed_sms_and_retry' then 'Call did not connect – text sent, calling again'
    when 'final_sms_and_escalate' then 'Missed again – final text sent, passed to staff'
    when 'callback_scheduled' then 'Lead asked for a callback – call booked'
    when 'callback_time_unclear' then 'Callback asked, time unclear – passed to staff'
    when 'answered_complete' then 'Answered – no more calls needed'
    when 'answered_analysis_missing' then 'Answered – result unclear, passed to staff'
    when 'callback_on_final_call_task_by_mona' then 'Wants another callback – staff task created'
    when 'technical_failure_no_retry' then 'Number problem – passed to staff'
    when 'technical_failure' then 'Call failed – passed to technical team'
    when 'launch_record_missing' then 'Launch record missing – passed to technical team'
    else lp.decision
  end, case when nc.due_at is not null and nc.reason = 'lead_replied_with_time' then 'Lead replied asking for a call – call booked' end,
  case when gb.is_current and nc.due_at is null then case gb.block_type
    when 'no_ai_call' then 'Not open to AI calls – one text sent, staff to ring'
    when 'lead_incomplete' then 'Phone or details missing – staff to contact'
    when 'already_booked' then 'Already has an appointment – staff to check'
    when 'safety_stop' then 'Stopped by the safety check – staff to check'
  end end)                                                 as next_step,
  nc.due_at                                                as next_call_at,
  nc.attempt                                               as next_call_attempt,
  e.n                                                      as escalations,
  e.last_reason                                            as last_escalation_reason,
  lrep.body                                      as last_reply_text,
  lrep.received_at                               as last_reply_at,

  -- Full history inside the one record
  (select jsonb_agg(jsonb_build_object(
      'attempt', c.attempt, 'at', c.occurred_at, 'is_callback', c.is_callback,
      'why', case when c.is_callback then 'Callback the lead asked for' when c.attempt = 1 then 'New Meta enquiry' else 'Retry after missed call' end,
      'result', c.outcome, 'provider_reason', c.provider_reason, 'summary', c.call_summary,
      'callback_time_said', c.callback_time_said, 'end_state', c.end_state, 'asked_for_details_by_text', c.wants_details_by_text, 'interaction_id', c.interaction_id,
      'recording_reference', c.recording_reference, 'transcript_reference', c.transcript_reference) order by c.id)
   from calls c where c.ghl_contact_id = l.ghl_contact_id)                                  as call_history,
  (select jsonb_agg(jsonb_build_object('at', t.sent_at, 'kind', t.sms_kind, 'text', t.body) order by t.id)
   from texts t where t.ghl_contact_id = l.ghl_contact_id)                                  as text_history,
  (select jsonb_agg(jsonb_build_object('at', r.received_at, 'text', r.body, 'understood_as', r.interpretation, 'action', r.action, 'read_by', r.reader) order by r.id)
   from replies r where r.ghl_contact_id = l.ghl_contact_id)                                as reply_history,

  -- ---- v2: new columns (always added at the end) ----
  -- The finer reason behind the status badge
  case
    when a.stop_by_text then 'Asked us to stop'
    when a.opted_out then 'Not interested (by text)'
    when a.booked_by_ai then 'Booked by Mona'
    when nc.due_at is not null then case when nc.reason = 'lead_replied_with_time' then 'Call booked for the time the lead asked for' else 'Next call booked' end
    when a.says_booked then 'Says they are already booked – staff to check'
    when gb.is_current and gb.block_type = 'already_booked' then 'Not called – already has an appointment'
    when gb.is_current and gb.block_type = 'safety_stop' then 'Not called – stopped by the safety check'
    when gb.is_current and gb.block_type = 'lead_incomplete' then 'Not called – phone or details missing'
    when gb.is_current and gb.block_type = 'no_ai_call' then 'Text only – not open to AI calls, staff to ring'
    when lp.decision = 'answered_wants_info' then 'Asked for the details – staff to follow up'
    when lp.decision = 'answered_thinking_it_over' then 'Thinking it over – staff to follow up'
    when lp.decision = 'answered_wrong_person' then 'Wrong person answered – staff to check'
    when lp.decision = 'answered_not_interested' then 'Not interested (on the call)'
  end                                                      as status_detail,
  -- How this lead is being handled: ai_call / text_only / not_called_already_booked / not_called_safety_stop / not_called_incomplete
  case when gb.is_current then case gb.block_type when 'no_ai_call' then 'text_only' when 'lead_incomplete' then 'not_called_incomplete'
         when 'already_booked' then 'not_called_already_booked' else 'not_called_safety_stop' end
       else 'ai_call' end                                  as contact_route,
  case when gb.is_current then gb.detail end               as not_called_reason,
  -- The "open to AI calls" answer: yes / no / missing
  coalesce(it.consent_state, case when a.has_launch then 'yes' end) as consent_state,
  lcall.end_state                                          as last_call_end_state,
  (coalesce(a.asked_info_on_call, false) or coalesce(a.asked_info_by_reply, false)) as asked_for_details_by_text,
  a.info_text_sent_at,
  lrep.interpretation                                      as last_reply_understood_as,
  lrep.reader                                              as last_reply_read_by
from leads l
join agg a on a.ghl_contact_id = l.ghl_contact_id
left join public.contacts co on co.ghl_contact_id = l.ghl_contact_id
left join first_launch fl on fl.ghl_contact_id = l.ghl_contact_id
left join latest_cycle lc on lc.ghl_contact_id = l.ghl_contact_id
left join next_call nc on nc.ghl_contact_id = l.ghl_contact_id
left join last_plan lp on lp.ghl_contact_id = l.ghl_contact_id
left join escalations e on e.ghl_contact_id = l.ghl_contact_id
left join lateral (select c.* from calls c where c.ghl_contact_id = l.ghl_contact_id order by c.id desc limit 1) lcall on true
left join lateral (select r.* from replies r where r.ghl_contact_id = l.ghl_contact_id order by r.id desc limit 1) lrep on true
left join intro_text it on it.ghl_contact_id = l.ghl_contact_id
-- a "not called" reason only counts while it is newer than the last call Mona made to this lead
left join lateral (select g.block_type, g.detail, (g.occurred_at > coalesce(lcall.occurred_at, '-infinity'::timestamptz)) as is_current
                   from gate_block g where g.ghl_contact_id = l.ghl_contact_id) gb on true
)
select b.*,
  -- ---- v3: new columns (always added at the end) ----
  n.enquiry_count::int                                     as enquiry_count,
  n.latest_enquiry_at,
  -- One sentence: what is happening with this lead right now
  b.status || coalesce(' – ' || case
      when b.status = 'In AI follow-up' and b.next_call_at is not null then
        case when b.next_call_at <= now() then 'next call due now'
             else 'next call ' || to_char(b.next_call_at at time zone 'Europe/London', 'Dy FMDD Mon, HH24:MI') end
      when b.status = 'Booked by AI' then 'Mona booked an appointment on the call'
      else coalesce(b.status_detail, b.next_step, b.last_escalation_reason) end, '') as whats_happening,
  case when n.calls + n.texts > 0 then 'Yes' else 'No' end as contacted,
  (n.calls + n.texts)::int                                 as contact_count,
  case when n.calls + n.texts = 0 then 'Not contacted yet'
       else concat_ws(' and ',
              case when n.calls > 0 then n.calls || case when n.calls = 1 then ' call' else ' calls' end end,
              case when n.texts > 0 then n.texts || case when n.texts = 1 then ' text' else ' texts' end end)
            || case when n.enquiry_count > 1 then ' since their latest enquiry' else '' end
  end                                                      as contact_summary,
  case when n.calls = 0 then 'Not called'
       when n.picked > 0 then 'Yes – picked up ' || n.picked || ' of ' || n.calls || case when n.calls = 1 then ' call' else ' calls' end
       else 'No – ' || n.calls || case when n.calls = 1 then ' call' else ' calls' end || ', none picked up'
  end                                                      as picked_up,
  case when n.replies = 0 then 'No reply'
       else 'Yes – ' || n.replies || case when n.replies = 1 then ' reply' else ' replies' end
            || coalesce('. Last one: "' || left(n.last_reply, 160) || '"', '')
  end                                                      as replied,
  case when n.last_esc_line is null then 'Not passed to anyone'
       else n.last_esc_line || coalesce(' (' || n.last_esc_task || ')', '')
  end                                                      as escalated_to,
  -- Every step in order. Each item: enquiry_no, contact_no, at, when_uk, type, line, detail, then, interaction_id, task_id, ended, talk_time
  (select jsonb_agg(jsonb_build_object(
      'enquiry_no', t.enquiry_no, 'contact_no', t.contact_no, 'at', t.at,
      'when_uk', to_char(t.at at time zone 'Europe/London', 'Dy FMDD Mon, HH24:MI'),
      'type', t.type,
      'line', case when t.contact_no is not null then 'Contact ' || t.contact_no || ' · ' || t.line else t.line end,
      'detail', t.detail, 'then', t.then_text, 'interaction_id', t.interaction_id, 'task_id', t.task_id,
      -- v4: calls only. How the call ended, and how long the line was open.
      'ended', case when t.type = 'call' then case ce.metadata->>'disconnection_reason'
          when 'user_hangup' then 'They ended the call'
          when 'agent_hangup' then 'Mona ended the call'
          when 'dial_no_answer' then 'It rang out, nobody picked up'
          when 'dial_busy' then 'The line was busy'
          when 'dial_failed' then 'The call could not connect'
          when 'voicemail_reached' then 'It went to voicemail'
          when 'machine_detected' then 'An answering machine picked up'
          when 'inactivity' then 'The line went quiet and the call ended'
          when 'max_duration_reached' then 'The call reached its time limit'
          when 'call_transfer' then 'The call was transferred'
          when 'user_declined' then 'They declined the call'
          when 'invalid_destination' then 'The phone number is not valid'
          else case when ce.metadata->>'disconnection_reason' like 'error%' then 'A system error ended the call'
                    else nullif(replace(coalesce(ce.metadata->>'disconnection_reason', ''), '_', ' '), '') end
        end end,
      'talk_time', case when t.type = 'call' and ce.metadata->>'duration_ms' ~ '^[0-9]+$' and (ce.metadata->>'duration_ms')::bigint >= 1000 then
          case when (ce.metadata->>'duration_ms')::bigint < 60000
               then round((ce.metadata->>'duration_ms')::numeric / 1000) || ' seconds'
               else ((ce.metadata->>'duration_ms')::bigint / 60000) || ' min ' || (((ce.metadata->>'duration_ms')::bigint % 60000) / 1000) || ' sec' end
        end)
      order by t.enquiry_no, t.at, t.sort_id)
   from tl t left join ev ce on t.type = 'call' and ce.id = t.sort_id
   where t.ghl_contact_id = b.ghl_contact_id)               as timeline
from base b
join now_counts n on n.ghl_contact_id = b.ghl_contact_id;
    $v4$;
    execute 'revoke all on public.dashboard_meta_stl_leads from public, anon, authenticated, service_role';
    for v_item in select a.grantee, a.privilege_type from aclexplode(coalesce(v_acl, '{}'::aclitem[])) a
                   where a.grantee <> (select relowner from pg_class where oid = 'public.dashboard_meta_stl_leads'::regclass) loop
      if v_item.grantee = 0 then
        execute format('grant %s on public.dashboard_meta_stl_leads to public', v_item.privilege_type);
      else
        execute format('grant %s on public.dashboard_meta_stl_leads to %I', v_item.privilege_type, v_item.grantee::regrole::text);
      end if;
    end loop;
    execute $c$comment on view public.dashboard_meta_stl_leads is
  'One row per Meta speed-to-lead lead (AUT-04, Mona). The dashboard prints whats_happening, contacted, contact_summary, picked_up, replied, escalated_to and timeline exactly as written here. Read-only; built from fm_meta_stl events, Mona call interactions and staff tasks.'$c$;
    execute $f$
    create or replace function public.fn_meta_stl_leads()
    returns setof public.dashboard_meta_stl_leads
    language sql
    stable
    security definer
    set search_path = public
    as $b$
      select v.*
      from public.dashboard_meta_stl_leads v
      where exists (select 1 from public.admin_users au
                    where au.user_id = auth.uid() and au.active and au.role in ('owner', 'admin'));
    $b$ $f$;
    execute 'revoke all on function public.fn_meta_stl_leads() from public';
    execute 'revoke all on function public.fn_meta_stl_leads() from anon';
    execute 'grant execute on function public.fn_meta_stl_leads() to authenticated';
  end if;

  -- FIX-1: the shared test list goes back to the TASKS3_2 version (without contact 151), fn_is_test_contact to the DESIGN-B rule
  if to_regprocedure('public.fn_test_identity_list()') is not null then
    execute $f$
  create or replace function public.fn_progress_test_list()
  returns table (kind text, value text, source text)
  language sql stable security definer set search_path = public, pg_temp as $b$
    with base(kind, value, source) as (values
        ('contact_id',             '117',          'owner list TASKS-3b (test patient 1)'),
        ('contact_id',             '157',          'owner list TASKS-3b (test patient 2)'),
        ('practicehub_patient_id', '5099',         'owner list TASKS-3b (test patient 1 in PracticeHub)'),
        ('name_pattern',           'zz\s*test',    'owner list TASKS-3b: a name starting Zztest / Zz Test'),
        ('campaign',               'test campaign','owner list TASKS-3b: Meta campaign "Test campaign"')),
    c as (select c.id::bigint as id, nullif(btrim(c.practicehub_patient_id::text), '') as ph, nullif(btrim(c.ghl_contact_id::text), '') as ghl,
                 btrim(coalesce(c.first_name::text, '') || ' ' || coalesce(c.last_name::text, '')) as nm
            from public.contacts c),
    tc as (select b.value::bigint as id, b.source from base b where b.kind = 'contact_id'
           union all
           select c.id, 'name matches the test-name rule' from c join base b on b.kind = 'name_pattern' and c.nm ~* ('^\s*' || b.value)
           union all
           select c.id, 'PracticeHub id of a listed test patient' from c join base b on b.kind = 'practicehub_patient_id' and c.ph = b.value),
    allrows as (
      select b.kind, b.value, b.source, 1 as pri from base b
      union all select 'contact_id', tc.id::text, tc.source, 2 from tc
      union all select 'practicehub_patient_id', c.ph, 'PracticeHub id of a test contact', 3 from c join tc on tc.id = c.id where c.ph ~ '^[0-9]+$'
      union all select 'ghl_contact_id', c.ghl, 'GHL id of a test contact', 3 from c join tc on tc.id = c.id where c.ghl is not null)
    select distinct on (a.kind, a.value) a.kind, a.value, a.source
      from allrows a where public.fn_tasks3_can_read() and a.value is not null
     order by a.kind, a.value, a.pri
  $b$ $f$;
    if to_regprocedure('public.fn_is_test_contact(bigint,text,text,text)') is not null then
      execute $f$
      create or replace function public.fn_is_test_contact(p_contact_id bigint, p_practicehub_patient_id text, p_name text,
                                                           p_campaign text default null) returns boolean
      language sql immutable parallel safe set search_path = public, pg_temp as $b$
        select coalesce(p_contact_id in (117, 157), false)
            or coalesce(regexp_replace(btrim(p_practicehub_patient_id), '^ph-patient:', '', 'i') = '5099', false)
            or coalesce(lower(regexp_replace(btrim(p_name), '\s+', ' ', 'g')) ~ '^zz ?test', false)
            or coalesce(lower(btrim(p_campaign)) = 'test campaign', false)
      $b$ $f$;
      execute $f$ comment on function public.fn_is_test_contact(bigint, text, text, text) is
        'DESIGN-B: shared test-patient rule (contacts 117 + 157, PracticeHub 5099, names Zztest / Zz Test, campaign Test campaign). JS twin: testIdentity.js' $f$;
    end if;
  end if;
  -- (the FIX-1 read-only rule on user_page_access is kept on purpose: it is safe in every version)
  execute 'drop view if exists public.dashboard_meta_stl_enquiries';
  execute 'drop function if exists public.fn_tasks6_is_test_identity(bigint, text, text, text, boolean)';
  execute 'drop function if exists public.fn_is_test_identity(bigint, text, text, text, text)';
  execute 'drop function if exists public.fn_test_identity_list()';
  execute 'drop function if exists public.fn_tasks6_can_read()';
  execute 'drop function if exists public.fn_tasks6_pick(jsonb, text[])';
  execute 'drop function if exists public.fn_tasks6_ts(text)';
  begin execute 'notify pgrst, ''reload schema'''; exception when others then null; end;
end $tasks6rb$;

-- Expected: version4_back t | new_objects_gone t | leads_function_ok t
select coalesce(obj_description('public.dashboard_meta_stl_leads'::regclass, 'pg_class'), '') like 'One row per Meta speed-to-lead lead%'
         and (select count(*) from pg_attribute where attrelid = 'public.dashboard_meta_stl_leads'::regclass and attnum > 0 and not attisdropped) = 50
                                                                                                             as version4_back,
       to_regclass('public.dashboard_meta_stl_enquiries') is null and to_regclass('public.dashboard_meta_ads_performance') is null
         and to_regprocedure('public.fn_meta_lead_calls(text)') is null and to_regprocedure('public.fn_meta_stl_enquiries()') is null
         and to_regprocedure('public.fn_meta_ads_performance()') is null and to_regprocedure('public.fn_tasks6_can_read()') is null
                                                                                                             as new_objects_gone,
       to_regprocedure('public.fn_meta_stl_leads()') is not null
         and has_function_privilege('authenticated', 'public.fn_meta_stl_leads()', 'execute')
         and not has_function_privilege('anon', 'public.fn_meta_stl_leads()', 'execute')                    as leads_function_ok;
