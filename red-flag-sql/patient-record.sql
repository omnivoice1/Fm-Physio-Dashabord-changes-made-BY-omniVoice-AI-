create or replace function public.fn_rf_hit(p_clause text, p_pattern text)
returns boolean
language sql
immutable
as $$
  select p_clause ~* p_pattern
     and p_clause !~* ('\m(no|not|denies|denied|deny|denying|without|none|negative|nil|never)\M[^.;,]{0,40}(' || p_pattern || ')')
     and p_clause !~* ('(' || p_pattern || ')[^.;,]{0,30}\m(denied|none|negative|absent|not present|ruled out|nil)\M')
$$;

create or replace function public.fn_is_red_flag(p_type text, p_metadata jsonb, p_title text, p_reason text)
returns boolean
language sql
immutable
as $$
  select (coalesce(p_type, '') in ('clinical_concern', 'urgent_clinical', 'pain_with_exercises')
          or coalesce(p_metadata->>'owner_role', '') = 'physio')
     and coalesce(p_metadata->>'red_flag_screen', '') <> 'none_reported'
     and exists (
       select 1
       from regexp_split_to_table(coalesce(p_title, '') || '. ' || coalesce(p_reason, ''), '[.;!?,\n]|\mbut\M', 'i') as c(clause)
       where c.clause ~* '(can.?t|cannot|can not|unable to|no|loss of|lost|reduced|altered) (feel|feeling|sensation)\w*.{0,40}(saddle|groin|genital|back passage|bottom|perine|wip)'
          or c.clause ~* '(numb|no feeling|can.?t feel|cannot feel).{0,30}\mwip'
          or c.clause ~* '(lost|losing|lose) (a lot of |some )?weight without (trying|meaning|reason|explanation|dieting)'
          or c.clause ~* '(can.?t|cannot|can not|unable to) (control|hold)\w*.{0,20}(bladder|bowel|urine|wee|poo)'
          or c.clause ~* '(can.?t|cannot|can not|unable to) breathe'
          or c.clause ~* '(can.?t|cannot|can not|unable to) (feel|move|stand on) (both|either|my|his|her|their) legs'
          or public.fn_rf_hit(c.clause, 'red[ -]?flag')
          or public.fn_rf_hit(c.clause, '\m(bladder|bowel|incontinen)')
          or public.fn_rf_hit(c.clause, '(numb|tingl|pins|sensation|feeling)\w*.{0,40}(saddle|groin|genital|back passage|perine)')
          or public.fn_rf_hit(c.clause, '(saddle|groin|genital|back passage|perine)\w*.{0,30}(numb|tingl|pins|sensation|feeling)')
          or public.fn_rf_hit(c.clause, '\mboth legs\M|\mbilateral\M')
          or public.fn_rf_hit(c.clause, '(weak|numb)\w*.{0,25}\mlegs\M|\mlegs\M.{0,25}(weak|numb)')
          or public.fn_rf_hit(c.clause, 'chest pain|short(ness)? of breath|difficulty breathing|breathing difficult|struggling to breathe|sudden\w* breathless')
          or public.fn_rf_hit(c.clause, 'calf.{0,25}(hot|swollen|swelling)|(hot|swollen)\w*.{0,25}calf')
          or public.fn_rf_hit(c.clause, '(sudden|severe|strong|worst|thunderclap)\w*.{0,25}headache|headache.{0,30}(sudden|severe|worst)')
          or public.fn_rf_hit(c.clause, 'facial droop|face droop|slurred speech|slurring|difficulty swallowing|double vision|\mfaint|\mdizz')
          or public.fn_rf_hit(c.clause, 'sudden\w* (loss of strength|weakness|lost strength)')
          or public.fn_rf_hit(c.clause, 'fall from (a )?height|fell from (a )?height|fell off (a )?(ladder|roof)|road traffic|collision|car (crash|accident)|\m(rta|rtc)\M')
          or public.fn_rf_hit(c.clause, '(?<!hay )fever|night sweats|high temperature')
          or public.fn_rf_hit(c.clause, '(unexplained|unintentional|unintended|unexpected|sudden)\w* weight loss|weight loss.{0,30}(unexplained|unintentional)|losing weight without')
          or public.fn_rf_hit(c.clause, '\mcancer|\mtumou?r|oncolog')
          or public.fn_rf_hit(c.clause, 'self.?harm|harm(ing)? (him|her|them|my)sel|suicid|kill (my|him|her|them)sel|end (my|his|her|their) life')
          or public.fn_rf_hit(c.clause, 'tying off|tourniquet|cut(ting)? off (the )?(blood|circulation)')
     )
$$;

create or replace function public.fn_norm_phone(p text)
returns text
language sql
immutable
as $$
  select case
    when d is null or d = '' then null
    when d ~ '^\+[1-9][0-9]{7,14}$' then d
    when d ~ '^00[1-9][0-9]{7,13}$' then '+' || substr(d, 3)
    when d ~ '^0[1-9][0-9]{9}$' then '+44' || substr(d, 2)
    when d ~ '^44[1-9][0-9]{9}$' then '+' || d
    else null
  end
  from (select regexp_replace(coalesce(p, ''), '[^0-9+]', '', 'g') as d) x
$$;

create or replace function public.fn_red_flag_patient(p_task_id bigint, p_contact_id bigint, p_metadata jsonb, p_summary text)
returns table(contact_id bigint, link text)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id bigint;
  v_link text;
  v_ref text := nullif(p_metadata->>'contact_ref', '');
  v_email text;
  v_phone text;
  v_name text;
  v_first text;
  v_last text;
  v_n int;
begin
  if p_contact_id is not null then
    v_id := p_contact_id;
    v_link := case when p_metadata->>'red_flag_patient' in ('matched_unverified', 'created')
                    and p_metadata->>'red_flag_contact_id' = p_contact_id::text
                   then p_metadata->>'red_flag_patient' else 'linked' end;
  elsif v_ref ~ '^ph-patient:[0-9]+$' then
    select c.id into v_id from contacts c where c.practicehub_patient_id = substring(v_ref from 12) limit 1;
    if v_id is not null then v_link := 'linked'; end if;
  elsif v_ref ~ '^ghl-contact:.+' then
    select c.id into v_id from contacts c where c.ghl_contact_id = substring(v_ref from 13) limit 1;
    if v_id is not null then v_link := 'linked'; end if;
  elsif v_ref ~ '^contact:[0-9]+$' then
    select c.id into v_id from contacts c where c.id = substring(v_ref from 9)::bigint;
    if v_id is not null then v_link := 'linked'; end if;
  end if;

  if v_id is null then
    v_email := lower(nullif(trim(coalesce(p_metadata->>'contact_email', p_metadata->>'reported_contact_email', '')), ''));
    if v_email is not null and v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then v_email := null; end if;
    v_phone := public.fn_norm_phone(coalesce(nullif(p_metadata->>'contact_phone', ''), p_metadata->>'reported_contact_phone'));
    if v_email is null and v_phone is null then
      return query select null::bigint, 'no_contact_details'::text; return;
    end if;
    select count(*), min(c.id) into v_n, v_id
      from contacts c
     where coalesce(c.metadata->>'merged_into', '') = ''
       and ((v_email is not null and lower(c.email) = v_email) or (v_phone is not null and c.phone_e164 = v_phone));
    if v_n > 1 then
      return query select null::bigint, 'ambiguous'::text; return;
    elsif v_n = 1 then
      v_link := 'matched_unverified';
    else
      v_name := nullif(trim(coalesce(p_metadata->>'reported_patient_name', p_metadata->>'contact_name', '')), '');
      if v_name ~* '^(unknown|not given|patient|caller)$' then v_name := null; end if;
      v_first := nullif(split_part(coalesce(v_name, ''), ' ', 1), '');
      v_last := nullif(trim(substr(coalesce(v_name, ''), length(coalesce(v_first, '')) + 1)), '');
      insert into contacts(first_name, last_name, email, phone_e164, metadata)
      values (v_first, v_last, v_email, v_phone,
              jsonb_build_object('created_from', 'red_flag_task', 'created_from_task_id', p_task_id, 'identity_verified', false))
      returning id into v_id;
      v_link := 'created';
    end if;
  end if;

  update contacts c
     set metadata = coalesce(c.metadata, '{}'::jsonb)
                    || jsonb_build_object(
                         'red_flag', true,
                         'red_flag_state', jsonb_build_object(
                           'active', true,
                           'unverified', case when v_link = 'linked' then false
                                              when coalesce(c.metadata->'red_flag_state'->>'active', 'false') = 'true'
                                               and coalesce(c.metadata->'red_flag_state'->>'unverified', 'true') = 'false' then false
                                              else true end,
                           'first_at', case when coalesce(c.metadata->'red_flag_state'->>'active', 'false') = 'true'
                                            then c.metadata->'red_flag_state'->'first_at' else to_jsonb(now()) end,
                           'last_at', now(),
                           'last_task_id', p_task_id,
                           'last_summary', left(coalesce(p_summary, ''), 240),
                           'task_ids', (select coalesce(jsonb_agg(distinct x), '[]'::jsonb)
                                          from (select jsonb_array_elements(coalesce(c.metadata->'red_flag_state'->'task_ids', '[]'::jsonb)) as x
                                                union select to_jsonb(p_task_id)) s),
                           'cleared_at', null,
                           'cleared_by', null))
   where c.id = v_id;

  return query select v_id, v_link;
end;
$$;

create or replace function public.fn_red_flag_to_owner()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare v_owner uuid; r record;
begin
  if not public.fn_is_red_flag(NEW.task_type::text, NEW.metadata, NEW.title, NEW.reason) then
    return NEW;
  end if;
  select s.id into v_owner from public.staff_members s where s.clinic_role = 'owner' and s.active limit 1;
  if v_owner is not null then
    NEW.assigned_to := v_owner;
    NEW.department := 'owner';
  end if;
  NEW.metadata := coalesce(NEW.metadata, '{}'::jsonb) || jsonb_build_object('red_flag', true);
  begin
    select * into r from public.fn_red_flag_patient(NEW.id, NEW.contact_id, NEW.metadata, coalesce(NEW.reason, NEW.title));
    if r.contact_id is not null and NEW.contact_id is null then
      NEW.contact_id := r.contact_id;
    end if;
    NEW.metadata := NEW.metadata || jsonb_build_object('red_flag_patient', r.link, 'red_flag_contact_id', r.contact_id);
  exception when others then
    NEW.metadata := NEW.metadata || jsonb_build_object('red_flag_patient', 'error', 'red_flag_patient_error', left(sqlerrm, 200));
  end;
  return NEW;
end;
$$;

create or replace function public.fn_merge_red_flag_stub()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare s record; v_state jsonb; v_ids jsonb;
begin
  if pg_trigger_depth() > 1 then return NEW; end if;
  if NEW.practicehub_patient_id is null and NEW.ghl_contact_id is null then return NEW; end if;
  if NEW.email is null and NEW.phone_e164 is null then return NEW; end if;
  begin
    for s in
      select c.* from contacts c
       where c.id <> NEW.id
         and c.metadata->>'created_from' = 'red_flag_task'
         and c.practicehub_patient_id is null and c.ghl_contact_id is null
         and coalesce(c.metadata->>'merged_into', '') = ''
         and ((NEW.email is not null and lower(c.email) = lower(NEW.email)) or (NEW.phone_e164 is not null and c.phone_e164 = NEW.phone_e164))
    loop
      update tasks set contact_id = NEW.id where contact_id = s.id;
      update interactions set contact_id = NEW.id where contact_id = s.id;
      update messages set contact_id = NEW.id where contact_id = s.id;
      if coalesce(s.metadata->'red_flag_state'->>'active', 'false') = 'true' then
        select coalesce(c.metadata->'red_flag_state', '{}'::jsonb) into v_state from contacts c where c.id = NEW.id;
        select coalesce(jsonb_agg(distinct x), '[]'::jsonb) into v_ids
          from (select jsonb_array_elements(coalesce(v_state->'task_ids', '[]'::jsonb)) as x
                union select jsonb_array_elements(coalesce(s.metadata->'red_flag_state'->'task_ids', '[]'::jsonb))) z;
        update contacts c
           set metadata = coalesce(c.metadata, '{}'::jsonb) || jsonb_build_object('red_flag', true,
                 'red_flag_state', (s.metadata->'red_flag_state') || jsonb_build_object('task_ids', v_ids, 'merged_from', s.id))
         where c.id = NEW.id;
      end if;
      update contacts c
         set metadata = coalesce(c.metadata, '{}'::jsonb) || jsonb_build_object('merged_into', NEW.id, 'merged_at', now(),
               'original_email', c.email, 'original_phone', c.phone_e164, 'red_flag', false),
             email = null,
             phone_e164 = null
       where c.id = s.id;
    end loop;
  exception when others then
    null;
  end;
  return NEW;
end;
$$;

drop trigger if exists trg_merge_red_flag_stub on public.contacts;
create trigger trg_merge_red_flag_stub
after insert or update of practicehub_patient_id, ghl_contact_id, email, phone_e164 on public.contacts
for each row execute function public.fn_merge_red_flag_stub();

create or replace function public.fn_clear_red_flag(p_contact_id bigint)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare v_name text;
begin
  select coalesce(nullif(au.display_name, ''), 'Owner') into v_name
    from admin_users au
   where au.user_id = auth.uid() and au.active and au.role = 'owner'
   limit 1;
  if v_name is null then
    raise exception 'Only Stuart (owner) can clear a red flag';
  end if;
  update contacts c
     set metadata = coalesce(c.metadata, '{}'::jsonb)
                    || jsonb_build_object('red_flag', false,
                         'red_flag_state', coalesce(c.metadata->'red_flag_state', '{}'::jsonb)
                                           || jsonb_build_object('active', false, 'cleared_at', now(), 'cleared_by', v_name))
   where c.id = p_contact_id;
  if not found then
    raise exception 'Patient record % not found', p_contact_id;
  end if;
  return jsonb_build_object('cleared', true, 'contact_id', p_contact_id, 'cleared_by', v_name);
end;
$$;

revoke all on function public.fn_clear_red_flag(bigint) from public;
revoke all on function public.fn_clear_red_flag(bigint) from anon;
grant execute on function public.fn_clear_red_flag(bigint) to authenticated;
revoke all on function public.fn_red_flag_patient(bigint, bigint, jsonb, text) from public;
revoke all on function public.fn_red_flag_patient(bigint, bigint, jsonb, text) from anon;
revoke all on function public.fn_red_flag_patient(bigint, bigint, jsonb, text) from authenticated;

select 'DONE - red flag on the patient record is installed' as result,
       (select count(*) from pg_trigger where tgname in ('trg_s_red_flag_to_owner', 'trg_merge_red_flag_stub') and not tgisinternal) as triggers_in_place;
