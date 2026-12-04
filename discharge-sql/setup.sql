create or replace view public.dashboard_discharge_patients
with (security_invoker = true) as
with ev as (
  select e.id, e.event_type, e.status, e.occurred_at, e.source_event_id, e.metadata,
         coalesce(nullif(e.metadata->>'ghl_contact_id', ''),
                  nullif(e.metadata->>'expected_ghl_contact_id', ''),
                  nullif(substring(e.metadata->>'contact_ref' from '^ghl-contact:(.+)$'), '')) as gid,
         nullif(e.metadata->>'cycle_ref', '') as cycle_ref
  from public.integration_events e
  where e.source_system = 'fm_discharge_retry'
    and e.event_type in ('discharge_call_result', 'discharge_text_touchpoint_due', 'patient_notification_delivery',
                         'discharge_callback_due', 'discharge_launch_retry_due')
),
hold as (
  select e.id, e.occurred_at,
         nullif(substring(e.metadata->>'contact_ref' from '^ghl-contact:(.+)$'), '') as gid,
         e.metadata->>'block_detail' as block_detail,
         nullif(e.metadata->'patient_context'->>'patient_name', '') as patient_name,
         nullif(e.metadata->'patient_context'->>'physio_name', '') as physio_name,
         substring(e.source_event_id from '-([0-9]{4}-[0-9]{2}-[0-9]{2})') as discharged_day
  from public.integration_events e
  where e.source_system = 'ghl'
    and e.event_type = 'automation_release_hold'
    and e.metadata->>'automation_ref' = 'AUT-03'
),
seq as (
  select s.id, s.contact_id,
         coalesce(nullif(s.metadata->>'ghl_contact_id', ''), co.ghl_contact_id) as gid,
         nullif(s.metadata->>'cycle_ref', '') as cycle_ref,
         s.status, s.current_stage, s.started_at, s.ended_at, s.next_action_at, s.suppression_reason,
         s.created_at, s.updated_at,
         case when s.metadata->>'discharged_at' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}'
              then (s.metadata->>'discharged_at')::timestamptz end as discharged_at,
         (s.metadata->>'controlled_uat') = 'true' as test_mode
  from public.sequence_instances s
  left join public.contacts co on co.id = s.contact_id
  where s.sequence_key = 'DISCHARGE_RETRY'
),
callev as (
  select distinct on (ev.metadata->>'provider_call_id')
         ev.id, ev.gid, ev.cycle_ref, ev.occurred_at,
         ev.metadata->>'provider_call_id' as call_id,
         case when ev.metadata->>'attempt' ~ '^[0-9]+$' then (ev.metadata->>'attempt')::int end as attempt,
         ev.metadata->>'outcome' as outcome,
         (ev.metadata->>'callback_requested') = 'true' as callback_requested,
         case when ev.metadata->>'callback_delay_minutes' ~ '^[0-9]+$'
              then (ev.metadata->>'callback_delay_minutes')::int end as callback_minutes
  from ev
  where ev.event_type = 'discharge_call_result'
    and ev.metadata->>'provider_call_id' is not null
  order by ev.metadata->>'provider_call_id', (ev.metadata->>'provider_event_name' = 'call_analyzed') desc, ev.id desc
),
dcalls as (
  select i.id as interaction_id, co.ghl_contact_id as gid, i.provider_interaction_id as call_id,
         coalesce(i.started_at, i.created_at) as at, i.outcome as disposition, nullif(i.summary, '') as summary,
         c.duration_seconds, c.disconnection_reason
  from public.interactions i
  left join public.contacts co on co.id = i.contact_id
  left join lateral (select c.duration_seconds, c.disconnection_reason
                     from public.calls c where c.interaction_id = i.id
                     order by c.id desc limit 1) c on true
  where i.provider = 'retell'
    and i.metadata->>'automation_ref' in ('AUT-03', 'discharge-reactivation')
),
allcalls as (
  select coalesce(e.gid, d.gid) as gid, e.cycle_ref,
         coalesce(d.at, e.occurred_at) as at, coalesce(e.id, d.interaction_id) as sort_id,
         coalesce(e.call_id, d.call_id) as call_id, e.attempt,
         coalesce(e.outcome,
           case when d.disposition in ('no_answer', 'voicemail')
                     or d.disconnection_reason in ('dial_no_answer', 'dial_busy', 'voicemail_reached', 'machine_detected', 'user_declined')
                  then 'unanswered'
                when d.disposition = 'provider_failure'
                     or d.disconnection_reason in ('dial_failed', 'invalid_destination', 'telephony_provider_unavailable')
                     or d.disconnection_reason like 'error%'
                  then 'failed'
                when d.disposition is null or d.disposition = 'lifecycle_unknown' then null
                else 'answered' end) as outcome,
         coalesce(e.callback_requested, false) as callback_requested, e.callback_minutes,
         d.interaction_id, d.disposition, d.summary, d.duration_seconds, d.disconnection_reason
  from callev e
  full join dcalls d on d.call_id = e.call_id
),
cyc as (
  select z.gid, z.cycle_ref, min(z.at) as started_at,
         row_number() over (partition by z.gid order by min(z.at)) as run_no
  from (
    select ev.gid, ev.cycle_ref, ev.occurred_at as at from ev
     where ev.gid is not null and ev.cycle_ref is not null
    union all
    select seq.gid, seq.cycle_ref, coalesce(seq.started_at, seq.created_at) from seq
     where seq.gid is not null and seq.cycle_ref is not null
    union all
    select e.gid, e.cycle_ref, d.at from callev e join dcalls d on d.call_id = e.call_id
     where e.gid is not null and e.cycle_ref is not null and d.at is not null
  ) z
  group by z.gid, z.cycle_ref
),
cycinfo as (
  select c.gid, c.cycle_ref, c.run_no, c.started_at,
         coalesce(
           (select s.discharged_at from seq s where s.gid = c.gid and s.cycle_ref = c.cycle_ref and s.discharged_at is not null
             order by s.id desc limit 1),
           (select (x.metadata->>'discharged_at')::timestamptz from ev x
             where x.gid = c.gid and x.cycle_ref = c.cycle_ref
               and x.metadata->>'discharged_at' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}'
             order by x.id desc limit 1)) as discharged_at
  from cyc c
),
people as (
  select ev.gid from ev where ev.gid is not null
  union select hold.gid from hold where hold.gid is not null
  union select seq.gid from seq where seq.gid is not null
  union select dcalls.gid from dcalls where dcalls.gid is not null
),
person as (
  select p.gid, co.id as contact_id, coalesce(co.dnc, false) as dnc,
         coalesce(nullif(btrim(concat_ws(' ', co.first_name, co.last_name)), ''), h.patient_name, 'Name not given') as patient_name,
         h.physio_name as hold_physio,
         (h.gid is not null) as has_hold
  from people p
  left join lateral (select c1.id, c1.dnc, c1.first_name, c1.last_name from public.contacts c1
                     where c1.ghl_contact_id = p.gid order by c1.id limit 1) co on true
  left join lateral (select hh.gid, hh.patient_name, hh.physio_name from hold hh
                     where hh.gid = p.gid order by hh.id desc limit 1) h on true
),
rw (code, words) as (values
  ('DISCHARGE_CALL_ANSWERED', 'the patient answered'),
  ('PATIENT_HAS_FUTURE_APPOINTMENT', 'the patient already has a future appointment'),
  ('DISCHARGE_NATIVE_APPOINTMENTS_INCOMPLETE', 'the appointment records could not be confirmed'),
  ('STAFF_ALREADY_HANDLING_DISCHARGE_REPLY', 'staff are already handling the patient''s reply'),
  ('outbound_calling_disabled', 'automatic calling was switched off'),
  ('blocked_configuration', 'automatic calling was switched off')
),
hand as (
  select t.id as task_id, t.created_at, t.status, t.task_type, t.title, d.gid, a.cycle_ref,
         coalesce(case when t.metadata->>'assigned_label' = 'Admin' then 'Monique'
                       else nullif(t.metadata->>'assigned_label', '') end,
                  (select r.owner_label from public.task_sla_rules r where r.task_type = t.task_type limit 1),
                  'clinic staff') as person
  from public.tasks t
  join dcalls d on d.interaction_id = t.interaction_id
  left join allcalls a on a.interaction_id = d.interaction_id
  where coalesce(t.metadata->>'system_managed', '') <> 'true'
),
tl_raw as (
  select c.gid, c.run_no, c.started_at as at, 0::bigint as sort_id, 'discharge'::text as type,
         false as is_contact, null::boolean as picked_up,
         'Discharge follow-up started'::text as line,
         case when c.discharged_at is not null
              then 'Discharged on ' || to_char(c.discharged_at at time zone 'Europe/London', 'FMDD Mon YYYY') end as detail,
         null::text as then_text, null::bigint as interaction_id, null::text as task_id,
         null::text as ended, null::text as talk_time
  from cycinfo c
  union all
  select h.gid, 0, h.occurred_at, h.id, 'hold', false, null,
         'Not called – ' || coalesce((select rw.words from rw where rw.code = h.block_detail),
                                     replace(coalesce(h.block_detail, 'held back'), '_', ' ')),
         case when h.discharged_day is not null
              then 'Discharged on ' || to_char(h.discharged_day::date, 'FMDD Mon YYYY') end,
         null, null, null, null, null
  from hold h where h.gid is not null
  union all
  select a.gid, coalesce(c.run_no, 0), a.at, a.sort_id, 'call', true, coalesce(a.outcome = 'answered', false),
         'Discharge call' || coalesce(' ' || a.attempt, '') || ' – ' ||
         case
           when a.outcome = 'answered' and a.disposition = 'appointment_booked' then 'picked up and booked an appointment'
           when a.outcome = 'answered' and a.callback_requested
             then 'picked up, asked to be called back' || coalesce(' in ' || a.callback_minutes || ' minutes', '')
           when a.outcome = 'answered' then 'picked up'
           when a.outcome = 'unanswered' and a.disposition = 'voicemail' then 'voicemail, no message left'
           when a.outcome = 'unanswered' then 'no answer'
           when a.outcome in ('failed', 'launch_failed') then 'did not connect'
           else 'result not recorded' end,
         a.summary,
         null,
         a.interaction_id, null,
         case a.disconnection_reason
           when 'user_hangup' then 'They ended the call'
           when 'agent_hangup' then 'The assistant ended the call'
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
           else case when a.disconnection_reason like 'error%' then 'A system error ended the call'
                     else nullif(replace(coalesce(a.disconnection_reason, ''), '_', ' '), '') end
         end,
         case when a.duration_seconds >= 1 then
           case when a.duration_seconds < 60 then round(a.duration_seconds) || ' seconds'
                else (a.duration_seconds::bigint / 60) || ' min ' || (a.duration_seconds::bigint % 60) || ' sec' end
         end
  from allcalls a
  left join cyc c on c.gid = a.gid and c.cycle_ref = a.cycle_ref
  where a.gid is not null
  union all
  select x.gid, coalesce(c.run_no, 0), coalesce(tx.handled_at, x.occurred_at), x.id, 'text',
         tx.sent, null,
         'Discharge text ' || coalesce(x.metadata->>'touchpoint', '') ||
         case
           when tx.sent and tx.delivered then ' sent – delivered' || coalesce(' by ' || tx.channel, '')
           when tx.sent then ' sent – delivery not confirmed yet' || coalesce(' (' || tx.channel || ')', '')
           when x.metadata->>'suppression_reason' is not null
             then ' not sent – ' || coalesce((select rw.words from rw where rw.code = x.metadata->>'suppression_reason'),
                                             lower(replace(x.metadata->>'suppression_reason', '_', ' ')))
           when x.status = 'received' then ' planned'
           else ' not sent' end,
         null, null, null, null, null, null
  from ev x
  left join cyc c on c.gid = x.gid and c.cycle_ref = x.cycle_ref
  left join lateral (
    select (x.metadata->>'message_ref') is not null as sent,
           ((x.metadata->>'delivered') = 'true' or coalesce(dv.delivered, false)) as delivered,
           case lower(coalesce(dv.channel, '')) when 'sms' then 'SMS' when 'whatsapp' then 'WhatsApp'
                else nullif(dv.channel, '') end as channel,
           case when x.metadata->>'handled_at' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}'
                then (x.metadata->>'handled_at')::timestamptz end as handled_at
    from (select 1) one
    left join lateral (select (d.metadata->>'delivered') = 'true' as delivered, d.metadata->>'channel' as channel
                       from ev d
                       where d.event_type = 'patient_notification_delivery'
                         and d.metadata->>'message_ref' = x.metadata->>'message_ref'
                       order by d.id desc limit 1) dv on true
  ) tx on true
  where x.event_type = 'discharge_text_touchpoint_due' and x.gid is not null
  union all
  select x.gid, coalesce(c.run_no, 0), x.occurred_at, x.id, 'callback', false, null,
         'Patient asked for a call back' || coalesce(' in ' || nullif(x.metadata->>'requested_minutes', '') || ' minutes', ''),
         null,
         case
           when (x.metadata->>'callback_dispatched') = 'true'
             then 'Callback call placed' || coalesce(' at ' || case when x.metadata->>'callback_dispatched_at' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}'
                    then to_char((x.metadata->>'callback_dispatched_at')::timestamptz at time zone 'Europe/London', 'HH24:MI') end, '')
           when x.metadata->>'callback_stop_reason' is not null
             then 'Callback not made – ' || coalesce((select rw.words from rw where rw.code = x.metadata->>'callback_stop_reason'),
                                                     lower(replace(x.metadata->>'callback_stop_reason', '_', ' ')))
           when x.status = 'received' then 'Callback waiting to be made'
         end,
         null, null, null, null
  from ev x
  left join cyc c on c.gid = x.gid and c.cycle_ref = x.cycle_ref
  where x.event_type = 'discharge_callback_due' and x.gid is not null
  union all
  select x.gid, coalesce(c.run_no, 0), x.occurred_at, x.id, 'retry', false, null,
         'Call could not be placed – trying again',
         case when x.metadata->>'failed_http' is not null then 'The phone provider answered ' || (x.metadata->>'failed_http') end,
         null, null, null, null, null
  from ev x
  left join cyc c on c.gid = x.gid and c.cycle_ref = x.cycle_ref
  where x.event_type = 'discharge_launch_retry_due' and x.gid is not null
  union all
  select h.gid, coalesce(c.run_no, 0), h.created_at, h.task_id, 'escalation', false, null,
         'Passed to ' || h.person || ' – ' || replace(h.task_type, '_', ' '),
         nullif(left(coalesce(h.title, ''), 220), ''),
         'Staff task ' || h.task_id || ' – ' || case h.status
            when 'open' then 'still open' when 'completed' then 'done' when 'cancelled' then 'cancelled'
            else replace(h.status, '_', ' ') end,
         null, h.task_id::text, null, null
  from hand h
  left join cyc c on c.gid = h.gid and c.cycle_ref = h.cycle_ref
  where h.gid is not null
  union all
  select s.gid, coalesce(c.run_no, 0), coalesce(s.ended_at, s.updated_at, s.created_at), 9000000000000000 + s.id, 'ended', false, null,
         case s.status when 'completed' then 'Follow-up finished' when 'suppressed' then 'Follow-up stopped'
                       else 'Follow-up cancelled' end ||
         coalesce(' – ' || coalesce((select rw.words from rw where rw.code = s.suppression_reason),
                                    lower(replace(s.suppression_reason, '_', ' '))), ''),
         null, null, null, null, null, null
  from seq s
  left join cyc c on c.gid = s.gid and c.cycle_ref = s.cycle_ref
  where s.gid is not null and s.status in ('completed', 'suppressed', 'cancelled')
),
tl as (
  select r.*,
         case when r.is_contact then sum(r.is_contact::int) over (partition by r.gid, r.run_no
                                                                order by r.at, r.sort_id rows unbounded preceding) end as contact_no
  from tl_raw r
),
cur as (
  select p.gid,
         coalesce((select max(c.run_no) from cyc c where c.gid = p.gid), 0) as run_count,
         (select max(c.started_at) from cyc c where c.gid = p.gid) as latest_run_at,
         (select min(t.at) from tl t where t.gid = p.gid) as first_activity_at,
         (select max(t.at) from tl t where t.gid = p.gid) as last_activity_at
  from person p
),
nowc as (
  select cu.gid,
         count(*) filter (where t.type = 'call') as calls,
         count(*) filter (where t.type = 'call' and t.picked_up) as picked,
         count(*) filter (where t.type = 'text' and t.is_contact) as texts,
         count(*) filter (where t.type = 'hold') as holds,
         max(t.at) filter (where t.type = 'call' and t.picked_up) as last_picked_at,
         (array_agg(t.line order by t.at desc, t.sort_id desc) filter (where t.type = 'escalation'))[1] as last_esc_line,
         (array_agg(t.then_text order by t.at desc, t.sort_id desc) filter (where t.type = 'escalation'))[1] as last_esc_task,
         bool_or(t.type = 'escalation' and t.then_text like '%still open') as open_task,
         (array_agg(t.then_text order by t.at desc, t.sort_id desc) filter (where t.type = 'callback'))[1] as last_callback_then,
         (array_agg(t.line order by t.at desc, t.sort_id desc) filter (where t.type = 'ended'))[1] as last_end_line,
         (array_agg(t.line order by t.at desc, t.sort_id desc) filter (where t.type = 'hold'))[1] as last_hold_line
  from cur cu
  left join tl t on t.gid = cu.gid and t.run_no = cu.run_count
  group by cu.gid
),
lseq as (
  select distinct on (s.gid) s.gid, s.status, s.current_stage, s.next_action_at, s.suppression_reason, s.test_mode
  from seq s where s.gid is not null
  order by s.gid, coalesce(s.started_at, s.created_at) desc, s.id desc
),
appt as (
  select pe.gid, x.starts_at, x.prac, x.status
  from person pe
  join cur cu on cu.gid = pe.gid
  join lateral (
    select a.starts_at, a.status, pr.name as prac
    from public.appointments a
    left join public.practicehub_practitioners pr on pr.practitioner_id = a.practitioner_id
    where a.contact_id = pe.contact_id
      and a.starts_at > coalesce(cu.latest_run_at, cu.first_activity_at)
      and coalesce(a.status, '') not in ('cancelled', 'missed')
    order by a.starts_at asc limit 1
  ) x on true
),
lastphysio as (
  select pe.gid, x.prac
  from person pe
  join lateral (
    select pr.name as prac
    from public.appointments a
    join public.practicehub_practitioners pr on pr.practitioner_id = a.practitioner_id
    where a.contact_id = pe.contact_id and pr.name <> 'Stuart Goldfinch'
    order by a.starts_at desc nulls last, a.id desc limit 1
  ) x on true
),
base as (
  select
    pe.contact_id,
    pe.gid as ghl_contact_id,
    pe.patient_name,
    coalesce(lp.prac, pe.hold_physio) as physio_name,
    (coalesce(ls.test_mode, false)
      or exists (select 1 from ev x where x.gid = pe.gid and (x.metadata->>'controlled_uat') = 'true')) as test_mode,
    coalesce(
      (select ci.discharged_at::date from cycinfo ci where ci.gid = pe.gid and ci.run_no = cu.run_count),
      (select hh.discharged_day::date from hold hh where hh.gid = pe.gid and hh.discharged_day is not null
        order by hh.id desc limit 1)) as discharged_on,
    cu.run_count::int as run_count,
    cu.latest_run_at,
    cu.last_activity_at,
    n.calls::int as calls_made,
    n.picked::int as calls_answered,
    n.texts::int as texts_sent,
    case
      when pe.dnc then 'Do not contact'
      when ap.starts_at is not null then 'Booked again'
      when coalesce(n.open_task, false) or ls.suppression_reason like 'STAFF%' then 'Needs a human call'
      when ls.status in ('waiting', 'active', 'running', 'scheduled') then 'In AI follow-up'
      when n.picked > 0 then 'Spoke to patient'
      when n.calls > 0 or n.texts > 0 then 'No answer so far'
      when n.holds > 0 then 'Not contacted'
      when ls.status = 'paused' then 'Follow-up paused'
      else 'Follow-up stopped'
    end as status,
    n.picked, n.calls, n.texts, n.holds, n.last_picked_at, n.last_esc_line, n.last_esc_task, n.last_callback_then,
    n.last_end_line, n.last_hold_line,
    ls.status as seq_status, ls.next_action_at,
    ap.starts_at as next_appointment_at, ap.prac as next_appointment_physio
  from person pe
  join cur cu on cu.gid = pe.gid
  join nowc n on n.gid = pe.gid
  left join lseq ls on ls.gid = pe.gid
  left join appt ap on ap.gid = pe.gid
  left join lastphysio lp on lp.gid = pe.gid
  where pe.contact_id is not null or pe.has_hold
)
select
  b.contact_id,
  b.ghl_contact_id,
  b.patient_name,
  b.physio_name,
  b.test_mode,
  b.discharged_on,
  b.run_count,
  b.latest_run_at,
  b.last_activity_at,
  b.calls_made,
  b.calls_answered,
  b.texts_sent,
  b.status,
  b.status || coalesce(' – ' || case b.status
      when 'Do not contact' then 'this patient is marked do not contact'
      when 'Booked again' then 'appointment on ' || to_char(b.next_appointment_at at time zone 'Europe/London', 'Dy FMDD Mon YYYY, HH24:MI')
                               || coalesce(' with ' || b.next_appointment_physio, '')
      when 'Needs a human call' then coalesce(b.last_esc_line, b.last_end_line)
      when 'In AI follow-up' then coalesce(
             'next step due ' || to_char(b.next_action_at at time zone 'Europe/London', 'Dy FMDD Mon, HH24:MI'),
             b.last_callback_then)
      when 'Spoke to patient' then 'last picked up on ' || to_char(b.last_picked_at at time zone 'Europe/London', 'Dy FMDD Mon, HH24:MI')
      when 'No answer so far' then b.calls || case when b.calls = 1 then ' discharge call' else ' discharge calls' end
                               || case when b.texts > 0 then ' and ' || b.texts || case when b.texts = 1 then ' discharge text' else ' discharge texts' end else '' end
                               || ', nobody picked up'
      when 'Not contacted' then lower(left(replace(b.last_hold_line, 'Not called – ', ''), 1))
                               || substring(replace(b.last_hold_line, 'Not called – ', '') from 2)
                               || ' when the discharge came in'
      else b.last_end_line end, '') as whats_happening,
  case when b.calls + b.texts > 0 then 'Yes' else 'No' end as contacted,
  (b.calls + b.texts)::int as contact_count,
  case when b.calls + b.texts = 0 then 'Not contacted yet'
       else concat_ws(', ',
              case when b.calls > 0 then b.calls || case when b.calls = 1 then ' discharge call' else ' discharge calls' end end,
              case when b.texts > 0 then b.texts || case when b.texts = 1 then ' discharge text' else ' discharge texts' end end)
            || case when b.run_count > 1 then ' in the latest follow-up' else '' end end as contact_summary,
  case when b.calls = 0 then 'Not called yet'
       when b.picked > 0 then 'Yes – ' || b.picked || ' of ' || b.calls || case when b.calls = 1 then ' discharge call' else ' discharge calls' end
       else 'No – 0 of ' || b.calls || case when b.calls = 1 then ' discharge call' else ' discharge calls' end end as picked_up,
  'Replies are not recorded yet'::text as replied,
  case when b.next_appointment_at is not null
       then 'Yes – ' || to_char(b.next_appointment_at at time zone 'Europe/London', 'Dy FMDD Mon YYYY, HH24:MI')
            || coalesce(' with ' || b.next_appointment_physio, '')
       else 'No' end as booked_again,
  coalesce(b.last_esc_line || coalesce(' (' || b.last_esc_task || ')', ''), 'Not passed to anyone') as escalated_to,
  case
    when b.seq_status in ('waiting', 'active', 'running', 'scheduled') and b.next_action_at is not null
      then 'Next automatic step ' || to_char(b.next_action_at at time zone 'Europe/London', 'Dy FMDD Mon, HH24:MI')
    when b.last_callback_then = 'Callback waiting to be made' then 'Callback waiting to be made'
    else 'Nothing scheduled' end as next_step,
  (select jsonb_agg(jsonb_build_object(
      'run_no', t.run_no, 'contact_no', t.contact_no, 'at', t.at,
      'when_uk', to_char(t.at at time zone 'Europe/London', 'Dy FMDD Mon, HH24:MI'),
      'type', t.type,
      'line', t.line,
      'detail', t.detail,
      'then', t.then_text,
      'interaction_id', t.interaction_id, 'task_id', t.task_id,
      'ended', t.ended, 'talk_time', t.talk_time)
      order by t.run_no, t.at, t.sort_id)
   from tl t where t.gid = b.ghl_contact_id) as timeline
from base b;

comment on view public.dashboard_discharge_patients is
  'One row per discharged patient (AUT-03 discharge reactivation). The dashboard prints status, whats_happening, contact_summary, picked_up, replied, booked_again, escalated_to, next_step and timeline exactly as written here. Read-only; built from fm_discharge_retry events, discharge calls, sequences, appointments and staff tasks.';

create or replace function public.fn_discharge_patients()
returns setof public.dashboard_discharge_patients
language sql
stable
security definer
set search_path = public
as $$
  select v.*
  from public.dashboard_discharge_patients v
  where exists (select 1 from public.admin_users au
                where au.user_id = auth.uid() and au.active and au.role in ('owner', 'admin'));
$$;

revoke all on function public.fn_discharge_patients() from public;
revoke all on function public.fn_discharge_patients() from anon;
grant execute on function public.fn_discharge_patients() to authenticated;

select 'DONE - discharge view version 2 is installed.' as result,
       count(*) as patients_in_view,
       count(*) filter (where status = 'Not contacted') as not_contacted,
       count(*) filter (where calls_made > 0) as called
from public.dashboard_discharge_patients;
