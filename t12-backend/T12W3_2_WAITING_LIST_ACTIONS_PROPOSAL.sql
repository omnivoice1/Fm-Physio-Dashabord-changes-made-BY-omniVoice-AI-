-- 28 Dec 2026 T12-W3 - PROPOSAL ONLY, NOT RUN. Owner to approve / run (Before Go-Live, with the waiting-list go-live switches
-- WL-001 / WL-005 TEST_ONLY and the admin-users PAGES change, go-live list #20).
-- Waiting list popup (M09b): "Remove from list" and "Send a new offer" have no write path today, so they show disabled with
-- "Available from go-live"; "Reassign..." already works (it passes the entry's admin task, tasks1Pass -> fn_task_pass).
-- The owner default (16_T12 "Defaults applied"): an entry closes after 30 days with no reply, counted as dropped off, staff can reopen.
-- The page already SHOWS such entries as "Dropped off (no reply for 30 days)"; the stored status only changes once
-- fn_waiting_list_close_stale runs on a schedule (n8n, once a day) - owner to approve.
-- Owner / admin logins only (fn_tasks1_actor). Every change logs one waiting_list_events row (who, why), visible in the history.
begin;
create or replace function public.fn_waiting_list_remove(p_entry_id bigint, p_reason text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $b$
declare v_actor jsonb := public.fn_tasks1_actor(); v_row public.waiting_list_entries%rowtype;
        v_reason text := nullif(left(btrim(coalesce(p_reason, '')), 300), '');
begin
  if v_actor is null then raise exception 'T12W3_NOT_SIGNED_IN: sign in again and retry.'; end if;
  if coalesce(v_actor ->> 'role', '') not in ('owner', 'admin') then raise exception 'T12W3_NOT_ALLOWED: only the owner or the admin can change the waiting list.'; end if;
  select * into v_row from public.waiting_list_entries where id = p_entry_id for update;
  if not found then raise exception 'T12W3_NOT_FOUND: this entry no longer exists.'; end if;
  if v_row.status in ('removed', 'booked') then return jsonb_build_object('ok', true, 'already', true, 'status', v_row.status); end if;
  update public.waiting_list_entries set status = 'removed', status_reason = coalesce(v_reason, 'Removed by staff'), status_changed_at = now(),
         status_changed_by = v_actor ->> 'name', ended_at = now(), updated_at = now() where id = p_entry_id;
  insert into public.waiting_list_events (entry_id, event_type, actor, actor_user_id, details)
  values (p_entry_id, 'removed', v_actor ->> 'name', auth.uid(), jsonb_build_object('reason', v_reason, 'source', 't12w3'));
  return jsonb_build_object('ok', true, 'status', 'removed');
end $b$;

create or replace function public.fn_waiting_list_reopen(p_entry_id bigint, p_reason text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $b$
declare v_actor jsonb := public.fn_tasks1_actor(); v_row public.waiting_list_entries%rowtype;
begin
  if v_actor is null or coalesce(v_actor ->> 'role', '') not in ('owner', 'admin') then raise exception 'T12W3_NOT_ALLOWED: only the owner or the admin can change the waiting list.'; end if;
  select * into v_row from public.waiting_list_entries where id = p_entry_id for update;
  if not found then raise exception 'T12W3_NOT_FOUND: this entry no longer exists.'; end if;
  update public.waiting_list_entries set status = 'waiting', status_reason = 'Reopened by staff', status_changed_at = now(),
         status_changed_by = v_actor ->> 'name', ended_at = null, updated_at = now() where id = p_entry_id;
  insert into public.waiting_list_events (entry_id, event_type, actor, actor_user_id, details)
  values (p_entry_id, 'reopened', v_actor ->> 'name', auth.uid(), jsonb_build_object('reason', nullif(left(btrim(coalesce(p_reason, '')), 300), ''), 'from', v_row.status, 'source', 't12w3'));
  return jsonb_build_object('ok', true, 'status', 'waiting');
end $b$;

-- 30 days with no reply -> dropped off (status 'expired', reason says so). Scheduled job only (service role); returns how many closed.
create or replace function public.fn_waiting_list_close_stale(p_days int default 30) returns int
language plpgsql security definer set search_path = public, pg_temp as $b$
declare v_n int := 0;
begin
  with stale as (
    select e.id from public.waiting_list_entries e
     where e.status in ('waiting', 'offered') and coalesce(e.test_mode, false) = false
       and exists (select 1 from public.waiting_list_offers o where o.entry_id = e.id and o.outcome in ('no_reply', 'expired'))
       and greatest(e.joined_at, coalesce((select max(coalesce(o.outcome_at, o.offered_at, o.created_at)) from public.waiting_list_offers o where o.entry_id = e.id), e.joined_at))
           < now() - make_interval(days => p_days))
  , upd as (
    update public.waiting_list_entries e set status = 'expired', status_reason = 'No reply for ' || p_days || ' days', status_changed_at = now(),
           status_changed_by = 'automation', ended_at = now(), updated_at = now()
      from stale where e.id = stale.id returning e.id)
  insert into public.waiting_list_events (entry_id, event_type, actor, details)
  select id, 'closed_no_reply', 'automation', jsonb_build_object('days', p_days, 'source', 't12w3') from upd;
  get diagnostics v_n = row_count;
  return v_n;
end $b$;
revoke all on function public.fn_waiting_list_remove(bigint, text), public.fn_waiting_list_reopen(bigint, text), public.fn_waiting_list_close_stale(int) from public, anon;
grant execute on function public.fn_waiting_list_remove(bigint, text), public.fn_waiting_list_reopen(bigint, text) to authenticated;
grant execute on function public.fn_waiting_list_close_stale(int) to service_role;
commit;
-- "Send a new offer": the offer itself is sent by the existing waiting-list automation (WL-00x, still TEST_ONLY). The button should
-- call that automation's webhook for the entry once the owner switches it on for real patients - no new SQL; owner decision.
-- ROLLBACK: drop function if exists public.fn_waiting_list_remove(bigint, text); drop function if exists public.fn_waiting_list_reopen(bigint, text);
--           drop function if exists public.fn_waiting_list_close_stale(int);
