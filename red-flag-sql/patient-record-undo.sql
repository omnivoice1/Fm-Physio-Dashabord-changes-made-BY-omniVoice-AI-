drop trigger if exists trg_merge_red_flag_stub on public.contacts;
drop function if exists public.fn_merge_red_flag_stub();
drop function if exists public.fn_clear_red_flag(bigint);
create or replace function public.fn_red_flag_to_owner()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare v_owner uuid;
begin
  if not public.fn_is_red_flag(NEW.task_type::text, NEW.metadata, NEW.title, NEW.reason) then
    return NEW;
  end if;
  select s.id into v_owner from public.staff_members s where s.clinic_role = 'owner' and s.active limit 1;
  if v_owner is null then
    return NEW;
  end if;
  NEW.assigned_to := v_owner;
  NEW.department := 'owner';
  NEW.metadata := coalesce(NEW.metadata, '{}'::jsonb) || jsonb_build_object('red_flag', true);
  return NEW;
end;
$$;
drop function if exists public.fn_red_flag_patient(bigint, bigint, jsonb, text);
drop function if exists public.fn_norm_phone(text);
select 'red flag on the patient record removed (red flag -> Stuart stays)' as result;
