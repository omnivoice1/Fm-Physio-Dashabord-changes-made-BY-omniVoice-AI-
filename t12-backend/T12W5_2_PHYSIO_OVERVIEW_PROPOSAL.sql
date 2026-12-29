-- 29 Dec 2026 T12-W5 item 2 - PROPOSAL ONLY, NOT RUN. Owner to approve; run in the Supabase SQL editor on TEST first.
-- Purpose: the physio Overview (P1) "Needs attention" (open complaint / refund request - status only), "In recovery" and "My discharged
-- patients". A physio login does not read complaints, refunds, recovery sequences or the discharge view today (those reads belong to
-- pages a physio cannot open; fn_discharge_patients answers owner / admin only), so the page says "not recorded for your login yet".
-- This function returns, for the calling physio's OWN patients only (patients with an appointment with her practitioner id), the
-- status words and nothing else: no reasons, no amounts, no other physio's patients. The page would read it with one rpc call.
begin;
create or replace function public.fn_physio_overview_status()
returns table (contact_id bigint, kind text, status text, at timestamptz, detail text)
language sql stable security definer set search_path = public, pg_temp as $f$
  with me as (
    select au.practitioner_id from public.admin_users au
     where au.user_id = auth.uid() and au.active and au.role = 'physio' and au.practitioner_id is not null
  ), mine as (
    select distinct a.contact_id from public.appointments a join me on a.practitioner_id = me.practitioner_id where a.contact_id is not null
  )
  -- complaints: open or not (no reason text)
  select t.contact_id, 'complaint', case when t.status in ('completed', 'cancelled') then 'resolved' else 'open' end, t.created_at, null::text
    from public.tasks t join mine m on m.contact_id = t.contact_id
   where t.task_type = 'complaint' and t.created_at > now() - interval '90 days'
  union all
  -- refund requests: waiting / decided valid / decided not valid (never the amount)
  select t.contact_id, 'refund',
         case when t.status not in ('completed', 'cancelled') then 'waiting'
              when coalesce(t.metadata->>'decision', t.metadata->>'outcome', '') ~* '(approv|valid)' and coalesce(t.metadata->>'decision', t.metadata->>'outcome', '') !~* '(not valid|declin)' then 'valid'
              else 'not valid' end, t.created_at, null::text
    from public.tasks t join mine m on m.contact_id = t.contact_id
   where t.task_type = 'refund' and t.created_at > now() - interval '90 days'
  union all
  -- recovery messages after a cancellation / no-show: running or not
  select s.contact_id, 'recovery', s.status, coalesce(s.updated_at, s.created_at), s.current_stage
    from public.sequence_instances s join mine m on m.contact_id = s.contact_id
   where s.status in ('active', 'paused') and s.sequence_key in ('A', 'B', 'C')
  union all
  -- discharge follow-up: the discharge view's own status words, for her discharges only
  select d.contact_id, 'discharge', d.status, d.discharged_on::timestamptz, d.next_step
    from public.dashboard_discharge_patients d join me on true
    join public.practicehub_practitioners pr on pr.practitioner_id = me.practitioner_id
   where d.physio_name = pr.name and d.discharged_on > current_date - 60;
$f$;
revoke all on function public.fn_physio_overview_status() from public, anon;
grant execute on function public.fn_physio_overview_status() to authenticated;
commit;
-- Check on TEST: the sequence keys used for recovery (select sequence_key, count(*) from sequence_instances group by 1) and that
-- dashboard_discharge_patients.physio_name matches practicehub_practitioners.name for each physio.
-- Undo: drop function if exists public.fn_physio_overview_status();
