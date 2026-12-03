-- FM Physio — "follow the name" in Supabase
-- RECORD ONLY. Blocks 1, 2 and 4 were RUN on the live database on 3 Dec 2026 and verified.
-- Do NOT run them again. This file is kept so the change can be read, and undone if ever needed.
-- (Block 3 is a read-only proof and can be run any time.)

-- =========================================================
-- BLOCK 1 — permissions (additive)
--   a) fn_my_staff_id(): "which staff member is this login"
--      (login linked to the staff record, or the login's physio number)
--   b) a physio may read and complete a task NAMED to them
--   c) a physio may read the contact of a task named to them
--      (so the task shows who it is about)
--   Existing policies are not touched. Expected result: 3 rows.
-- =========================================================
create or replace function public.fn_my_staff_id()
returns uuid
language sql
stable
security definer
set search_path = public
as $$
  select s.id
  from public.staff_members s
  where s.active
    and (
      s.admin_user_id = auth.uid()
      or (
        s.practitioner_id is not null
        and s.practitioner_id = (
          select au.practitioner_id
          from public.admin_users au
          where au.user_id = auth.uid() and au.active
          limit 1
        )
      )
    )
  order by (s.admin_user_id = auth.uid()) desc nulls last
  limit 1;
$$;

grant execute on function public.fn_my_staff_id() to authenticated;

create or replace function public.fn_my_named_contact_ids()
returns setof bigint
language sql
stable
security definer
set search_path = public
as $$
  select distinct t.contact_id
  from public.tasks t
  where t.contact_id is not null
    and t.assigned_to = public.fn_my_staff_id();
$$;

grant execute on function public.fn_my_named_contact_ids() to authenticated;

drop policy if exists tasks_named_to_me_select on public.tasks;
create policy tasks_named_to_me_select on public.tasks
for select to authenticated
using (assigned_to = (select public.fn_my_staff_id()));

drop policy if exists tasks_named_to_me_update on public.tasks;
create policy tasks_named_to_me_update on public.tasks
for update to authenticated
using (assigned_to = (select public.fn_my_staff_id()))
with check (assigned_to = (select public.fn_my_staff_id()));

drop policy if exists contacts_named_task_select on public.contacts;
create policy contacts_named_task_select on public.contacts
for select to authenticated
using (id in (select public.fn_my_named_contact_ids()));

select policyname, tablename, cmd
from pg_policies
where schemaname = 'public'
  and policyname in ('tasks_named_to_me_select','tasks_named_to_me_update','contacts_named_task_select')
order by policyname;


-- =========================================================
-- BLOCK 2 — who a NEW task is named to
--   Clinical task (marked for the physios, or type "clinical concern"):
--     1. the physio of the appointment written on the task
--     2. else the physio of the patient's most recent appointment
--        (any status: booked, attended, cancelled, missed)
--     3. else the physio the agent named
--     4. else a random active physio (new patients)
--   Professional enquiry -> Stuart (matches your deadline rules table).
--   Everything else: exactly as it is now.
--   Existing tasks are not touched by this block.
-- =========================================================
create or replace function public.fn_resolve_assignee(p_type text, p_metadata jsonb, p_contact_id bigint)
 returns table(staff_id uuid, dept text, review boolean)
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare v_role text := nullif(p_metadata->>'owner_role','');
        v_physio text := nullif(p_metadata->>'physio_name','');
        v_ref text;
        v_prac bigint;
        v_p staff_members%rowtype; v_rev boolean := false;
begin
  if p_type='api_outage' or v_role='technical' then
    select * into v_p from staff_members where clinic_role='technical' and active limit 1;
  elsif p_type in ('complaint','package_service_concern','professional_enquiry') then
    select * into v_p from staff_members where clinic_role='owner' and active limit 1;
  elsif p_type in ('refund','deposit_refund') then
    select * into v_p from staff_members where clinic_role='admin' and active limit 1;
  elsif v_role='physio' or p_type='clinical_concern' then
    if (p_metadata->>'appointment_id') ~ '^[0-9]+$' then
      select a.practitioner_id into v_prac
        from appointments a
       where a.id = (p_metadata->>'appointment_id')::bigint;
    end if;
    if v_prac is null then
      v_ref := coalesce(nullif(p_metadata->>'practicehub_appointment_id',''),
                        substring(p_metadata->>'appointment_ref' from '^ph-appointment:([0-9]+)$'));
      if v_ref is not null then
        select a.practitioner_id into v_prac
          from appointments a
         where a.practicehub_appointment_id = v_ref
         order by a.starts_at desc nulls last, a.id desc
         limit 1;
      end if;
    end if;
    if v_prac is not null then
      select s.* into v_p
        from staff_members s
       where s.clinic_role='physio' and s.active and s.practitioner_id = v_prac
       limit 1;
    end if;
    if v_p.id is null and p_contact_id is not null then
      select s.* into v_p
        from appointments a
        join staff_members s
          on s.practitioner_id = a.practitioner_id and s.clinic_role='physio' and s.active
       where a.contact_id = p_contact_id
       order by a.starts_at desc nulls last, a.id desc
       limit 1;
    end if;
    if v_p.id is null and v_physio is not null then
      select s.* into v_p
        from staff_members s
       where s.clinic_role='physio' and s.active
         and lower(trim(s.display_name))=lower(trim(v_physio))
       limit 1;
    end if;
    if v_p.id is null then
      select s.* into v_p
        from staff_members s
       where s.clinic_role='physio' and s.active
       order by random() limit 1;
      v_rev := true;
    end if;
    if v_p.id is null then
      select * into v_p from staff_members where clinic_role='admin' and active limit 1; v_rev := true;
    end if;
  elsif v_role in ('owner','manager') then
    select * into v_p from staff_members where clinic_role='owner' and active limit 1;
  else
    select * into v_p from staff_members where clinic_role='admin' and active limit 1;
    if v_role is null then v_rev := true; end if;
  end if;
  staff_id := v_p.id; dept := v_p.clinic_role; review := v_rev; return next;
end; $function$;

create or replace function public.fn_resolve_assignee(p_type text, p_metadata jsonb)
 returns table(staff_id uuid, dept text, review boolean)
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
begin
  return query
    select r.staff_id, r.dept, r.review
      from public.fn_resolve_assignee(p_type, p_metadata, null::bigint) r;
end; $function$;

create or replace function public.fn_resolve_task_assignee()
 returns trigger
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
DECLARE r record;
BEGIN
  IF NEW.assigned_to IS NOT NULL THEN RETURN NEW; END IF;
  SELECT * INTO r FROM fn_resolve_assignee(NEW.task_type, NEW.metadata, NEW.contact_id);
  IF r.staff_id IS NULL THEN
    NEW.metadata := NEW.metadata || jsonb_build_object('assignment_review',true,'assignment_note','no staff resolved');
    RETURN NEW;
  END IF;
  NEW.assigned_to := r.staff_id; NEW.department := r.dept;
  IF r.review THEN NEW.metadata := NEW.metadata || jsonb_build_object('assignment_review',true); END IF;
  RETURN NEW;
END; $function$;

select 'block 2 installed' as result;


-- =========================================================
-- BLOCK 3 — proof. Creates NOTHING. It only asks the rule
-- "who would you name?" Paste me the output.
-- =========================================================
select 1 as n, 'package concern' as test, s.display_name as goes_to
  from fn_resolve_assignee('package_service_concern', '{}'::jsonb, null) r
  join staff_members s on s.id = r.staff_id
union all
select 2, 'professional enquiry', s.display_name
  from fn_resolve_assignee('professional_enquiry', '{"owner_role":"admin"}'::jsonb, null) r
  join staff_members s on s.id = r.staff_id
union all
select 3, 'refund', s.display_name
  from fn_resolve_assignee('refund', '{}'::jsonb, null) r
  join staff_members s on s.id = r.staff_id
union all
select 4, 'clinical, test patient (appointment physio expected)', s.display_name
  from fn_resolve_assignee('clinical_concern', '{"owner_role":"physio"}'::jsonb,
                           (select contact_id from tasks where id = 4627)) r
  join staff_members s on s.id = r.staff_id
union all
select 5, 'clinical, test patient, agent said Lucy (appointment still wins)', s.display_name
  from fn_resolve_assignee('clinical_concern', '{"owner_role":"physio","physio_name":"Lucy Byott"}'::jsonb,
                           (select contact_id from tasks where id = 4627)) r
  join staff_members s on s.id = r.staff_id
union all
select 6, 'clinical, no patient, agent said Lucy', s.display_name
  from fn_resolve_assignee('clinical_concern', '{"owner_role":"physio","physio_name":"Lucy Byott"}'::jsonb, null) r
  join staff_members s on s.id = r.staff_id
union all
select 7, 'running late, appointment of physio number 9 written on the task (Arek expected)', s.display_name
  from fn_resolve_assignee('callback_request',
         (select jsonb_build_object('owner_role','physio','subtype','running_late','appointment_id', a.id)
            from appointments a where a.practitioner_id = 9 order by a.id desc limit 1), null) r
  join staff_members s on s.id = r.staff_id
union all
select 10 + g, 'clinical, new patient, nothing known (random) try ' || g::text, s.display_name
  from generate_series(1,4) g
  cross join lateral fn_resolve_assignee('clinical_concern', jsonb_build_object('owner_role','physio','try',g), null) r
  join staff_members s on s.id = r.staff_id
union all
select 20, 'ordinary admin task', s.display_name
  from fn_resolve_assignee('cancellation', '{"owner_role":"admin"}'::jsonb, null) r
  join staff_members s on s.id = r.staff_id
union all
select 21, 'old two-part call still works (complaint)', s.display_name
  from fn_resolve_assignee('complaint', '{}'::jsonb) r
  join staff_members s on s.id = r.staff_id
order by n;


-- =========================================================
-- BLOCK 4 — rename the old tasks that carry the wrong name
--   11 open clinical tasks named to Monique -> the right physio
--   1 open professional enquiry named to Monique -> Stuart
--   Uses the same rule as block 2. Only OPEN tasks, only these ids.
--   No email or WhatsApp is triggered by this.
--   Expected: 12 rows showing the new name of each.
-- =========================================================
with picked as (
  select t.id, r.staff_id, r.dept
  from public.tasks t
  cross join lateral public.fn_resolve_assignee(t.task_type, t.metadata, t.contact_id) r
  where t.id in (4626,4627,4632,4640,4641,4642,4650,4651,4652,4655,4657,4478)
    and t.status = 'open'
)
update public.tasks t
set assigned_to = p.staff_id, department = p.dept
from picked p
where t.id = p.id
returning t.id, t.task_type,
          (select s.display_name from public.staff_members s where s.id = t.assigned_to) as now_named;


-- =========================================================
-- UNDO (only if needed). Run one part at a time.
-- =========================================================

-- Undo block 4 (the 12 tasks back to the admin):
-- update public.tasks
--    set assigned_to = (select id from public.staff_members where clinic_role = 'admin' and active limit 1),
--        department = 'admin'
--  where id in (4626,4627,4632,4640,4641,4642,4650,4651,4652,4655,4657,4478) and status = 'open';

-- Undo block 2 (naming rule back to how it was on the afternoon of 3 Dec:
-- package concern -> owner, clinical with no known physio -> random physio, no appointment lookup):
-- create or replace function public.fn_resolve_assignee(p_type text, p_metadata jsonb)
--  returns table(staff_id uuid, dept text, review boolean)
--  language plpgsql security definer set search_path to 'public'
-- as $function$
-- declare v_role text := nullif(p_metadata->>'owner_role','');
--         v_physio text := nullif(p_metadata->>'physio_name','');
--         v_p staff_members%rowtype; v_rev boolean := false;
-- begin
--   if p_type='api_outage' or v_role='technical' then
--     select * into v_p from staff_members where clinic_role='technical' and active limit 1;
--   elsif p_type in ('complaint','package_service_concern') then
--     select * into v_p from staff_members where clinic_role='owner' and active limit 1;
--   elsif p_type in ('refund','deposit_refund') then
--     select * into v_p from staff_members where clinic_role='admin' and active limit 1;
--   elsif v_role='physio' or p_type='clinical_concern' then
--     if v_physio is not null then
--       select * into v_p from staff_members where clinic_role='physio' and active
--              and lower(trim(display_name))=lower(trim(v_physio)) limit 1;
--     end if;
--     if v_p.id is null then
--       select * into v_p from staff_members where clinic_role='physio' and active order by random() limit 1;
--       v_rev := true;
--     end if;
--     if v_p.id is null then
--       select * into v_p from staff_members where clinic_role='admin' and active limit 1; v_rev := true;
--     end if;
--   elsif v_role in ('owner','manager') then
--     select * into v_p from staff_members where clinic_role='owner' and active limit 1;
--   else
--     select * into v_p from staff_members where clinic_role='admin' and active limit 1;
--     if v_role is null then v_rev := true; end if;
--   end if;
--   staff_id := v_p.id; dept := v_p.clinic_role; review := v_rev; return next;
-- end; $function$;
--
-- create or replace function public.fn_resolve_task_assignee()
--  returns trigger language plpgsql security definer set search_path to 'public'
-- as $function$
-- DECLARE r record;
-- BEGIN
--   IF NEW.assigned_to IS NOT NULL THEN RETURN NEW; END IF;
--   SELECT * INTO r FROM fn_resolve_assignee(NEW.task_type, NEW.metadata);
--   IF r.staff_id IS NULL THEN
--     NEW.metadata := NEW.metadata || jsonb_build_object('assignment_review',true,'assignment_note','no staff resolved');
--     RETURN NEW;
--   END IF;
--   NEW.assigned_to := r.staff_id; NEW.department := r.dept;
--   IF r.review THEN NEW.metadata := NEW.metadata || jsonb_build_object('assignment_review',true); END IF;
--   RETURN NEW;
-- END; $function$;
--
-- drop function if exists public.fn_resolve_assignee(text, jsonb, bigint);

-- Undo block 1 (remove the added permissions; put the OLD dashboard page back first,
-- because the new page reads fn_my_staff_id — without it the page simply shows the old list):
-- drop policy if exists tasks_named_to_me_select on public.tasks;
-- drop policy if exists tasks_named_to_me_update on public.tasks;
-- drop policy if exists contacts_named_task_select on public.contacts;
-- drop function if exists public.fn_my_named_contact_ids();
-- drop function if exists public.fn_my_staff_id();
