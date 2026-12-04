begin;

create or replace function public.fn_discharge_precontact_check(
  p_ghl_contact_id text, p_phone text, p_purpose text, p_cycle_ref text default null, p_since timestamptz default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $fn$
declare
  v_n int;
  c record;
  v_since timestamptz := p_since;
  v_type text;
  v_task bigint;
  v_task_type text;
  v_reply record;
  v_phone text := regexp_replace(coalesce(p_phone, ''), '[\s().-]', '', 'g');
  v_base jsonb;
begin
  if coalesce(p_ghl_contact_id, '') = '' then
    return jsonb_build_object('ok', false, 'reason', 'PRECONTACT_NO_CONTACT_ID', 'detail', 'No GHL contact was given to check.');
  end if;
  select count(*) into v_n from public.contacts where ghl_contact_id = p_ghl_contact_id;
  if v_n <> 1 then
    return jsonb_build_object('ok', false, 'reason', 'PRECONTACT_NO_SINGLE_RECORD', 'detail', 'There is not exactly one patient record for this GHL contact (' || v_n || ').');
  end if;
  select id, practicehub_patient_id, phone_e164, dnc, deceased, human_takeover, coalesce(metadata, '{}'::jsonb) as md
    into c from public.contacts where ghl_contact_id = p_ghl_contact_id;
  v_base := jsonb_build_object('contact_id', c.id, 'practicehub_patient_id', c.practicehub_patient_id);
  if c.practicehub_patient_id is null then
    return v_base || jsonb_build_object('ok', false, 'reason', 'PRECONTACT_NOT_A_PRACTICEHUB_PATIENT', 'detail', 'The patient record has no PracticeHub patient.');
  end if;
  if v_phone = '' or regexp_replace(coalesce(c.phone_e164, ''), '[\s().-]', '', 'g') <> v_phone then
    return v_base || jsonb_build_object('ok', false, 'reason', 'PRECONTACT_PHONE_MISMATCH', 'detail', 'The number to contact is not the number on the patient record.');
  end if;
  if c.dnc then
    return v_base || jsonb_build_object('ok', false, 'reason', 'PRECONTACT_DO_NOT_CONTACT', 'detail', 'The patient is marked do not contact.');
  end if;
  if c.deceased then
    return v_base || jsonb_build_object('ok', false, 'reason', 'PRECONTACT_DECEASED', 'detail', 'The patient is marked deceased.');
  end if;
  if c.human_takeover then
    return v_base || jsonb_build_object('ok', false, 'reason', 'PRECONTACT_STAFF_TAKEOVER', 'detail', 'Staff have taken over this patient.');
  end if;
  if (c.md->>'ignore_automation') = 'true' then
    return v_base || jsonb_build_object('ok', false, 'reason', 'PRECONTACT_IGNORE_AUTOMATION', 'detail', 'The patient record says automation must not contact them.');
  end if;
  if (c.md->'red_flag_state'->>'active') = 'true' then
    return v_base || jsonb_build_object('ok', false, 'reason', 'PRECONTACT_RED_FLAG', 'detail', 'The patient has an active red flag that Stuart has not cleared.');
  end if;
  select s.suppression_type into v_type from public.suppressions s
   where s.contact_id = c.id and s.active and (s.ends_at is null or s.ends_at > now())
     and s.suppression_type in ('complaint', 'refund', 'dnc', 'human_takeover')
   order by case s.suppression_type when 'complaint' then 1 when 'refund' then 2 when 'dnc' then 3 else 4 end limit 1;
  if v_type is not null then
    return v_base || jsonb_build_object('ok', false, 'reason', 'PRECONTACT_' || upper(v_type) || '_RECORDED',
      'detail', 'An active ' || replace(v_type, '_', ' ') || ' request is recorded for this patient.');
  end if;
  select t.id, t.task_type into v_task, v_task_type from public.tasks t
   where t.contact_id = c.id and t.task_type in ('complaint', 'refund') and t.status not in ('completed', 'cancelled')
   order by t.id desc limit 1;
  if v_task is not null then
    return v_base || jsonb_build_object('ok', false, 'reason', 'PRECONTACT_OPEN_' || upper(v_task_type) || '_TASK',
      'detail', 'The patient has an open ' || v_task_type || ' task (' || v_task || ').');
  end if;
  if v_since is null and coalesce(p_cycle_ref, '') <> '' then
    if p_purpose = 'callback' then
      select max(e.occurred_at) into v_since
        from public.integration_events e
       where e.source_system = 'fm_discharge_retry' and e.event_type = 'discharge_callback_due' and e.correlation_id = p_cycle_ref;
    elsif p_purpose in ('call_followup', 'text') then
      select case when s.metadata->>'first_call_ended_at' ~ '^[0-9]{4}-' then (s.metadata->>'first_call_ended_at')::timestamptz end into v_since
        from public.sequence_instances s
       where s.sequence_key = 'DISCHARGE_RETRY' and s.metadata->>'cycle_ref' = p_cycle_ref
       order by s.id desc limit 1;
    end if;
  end if;
  if v_since is not null then
    select r.received_at, r.kind into v_reply from public.discharge_text_replies r
     where r.ghl_contact_id = p_ghl_contact_id and r.received_at > v_since
     order by r.received_at desc limit 1;
    if v_reply.received_at is not null then
      return v_base || jsonb_build_object('ok', false, 'reason', 'PRECONTACT_PATIENT_TEXTED',
        'detail', 'The patient texted back at ' || to_char(v_reply.received_at at time zone 'Europe/London', 'HH24:MI DD Mon') || ' – staff to read it first.');
    end if;
  end if;
  return v_base || jsonb_build_object('ok', true, 'reason', null, 'since', v_since);
end
$fn$;

revoke all on function public.fn_discharge_precontact_check(text, text, text, text, timestamptz) from public;
revoke all on function public.fn_discharge_precontact_check(text, text, text, text, timestamptz) from anon, authenticated;
grant execute on function public.fn_discharge_precontact_check(text, text, text, text, timestamptz) to service_role;

commit;

select 'DONE - discharge pre-contact check is installed.' as result,
       public.fn_discharge_precontact_check('v5wtUlmZ6MVWACEJLBYR', '+447537154804', 'call_first')->>'ok' as omnivoice_one_can_be_contacted_now;
