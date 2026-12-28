-- 28 Dec 2026 T12-W2 - PROPOSAL ONLY, NOT RUN. Owner to approve / run (Before Go-Live).
-- "Stop follow-up" in the enquiry popup (owner: the action buttons must really work). Today no write path stops a sequence, so the
-- dashboard shows the button disabled ("Available from go-live"). This function is the write path it would call:
--   select public.fn_sequence_stop(<sequence_instances.id>, 'reason typed by staff');
-- Owner / admin logins only (same actor rule as the task functions, fn_tasks1_actor from TASKS1_1). It marks the instance
-- 'suppressed' with suppression_reason = 'stopped_from_dashboard', sets ended_at, and logs one sequence_events row
-- (event_type 'stopped_by_staff', who + reason) so the stop is visible in the history. The running automations must already skip
-- suppressed instances (they do for DNC / human takeover) - CHECK THIS on the workflows before switching the button on.
-- After it is run: in the dashboard set T12-W2's stop button to call it (one small change, owner to approve with the port).
begin;
create or replace function public.fn_sequence_stop(p_instance_id bigint, p_reason text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $b$
declare v_actor jsonb := public.fn_tasks1_actor(); v_row public.sequence_instances%rowtype;
        v_reason text := nullif(left(btrim(coalesce(p_reason, '')), 300), '');
begin
  if v_actor is null then raise exception 'T12W2_NOT_SIGNED_IN: sign in again and retry.'; end if;
  if coalesce(v_actor ->> 'role', '') not in ('owner', 'admin') then raise exception 'T12W2_NOT_ALLOWED: only the owner or the admin can stop a follow-up.'; end if;
  select * into v_row from public.sequence_instances where id = p_instance_id for update;
  if not found then raise exception 'T12W2_NOT_FOUND: this follow-up no longer exists.'; end if;
  if v_row.status::text in ('completed', 'suppressed', 'cancelled') then
    return jsonb_build_object('ok', true, 'already', true, 'status', v_row.status::text);
  end if;
  update public.sequence_instances
     set status = 'suppressed', suppression_reason = 'stopped_from_dashboard', ended_at = now(), updated_at = now()
   where id = p_instance_id;
  insert into public.sequence_events (sequence_instance_id, event_type, stage, occurred_at, details)
  values (p_instance_id, 'stopped_by_staff', v_row.current_stage, now(),
          jsonb_build_object('by_name', v_actor ->> 'name', 'by_user', auth.uid(), 'reason', v_reason, 'source', 't12w2'));
  return jsonb_build_object('ok', true, 'status', 'suppressed');
end $b$;
revoke all on function public.fn_sequence_stop(bigint, text) from public, anon;
grant execute on function public.fn_sequence_stop(bigint, text) to authenticated, service_role;
-- self-test: run inside this transaction on a made-up instance, then ROLLBACK (do not commit test rows)
rollback;  -- change to COMMIT only after the owner has reviewed the function and the workflow check above
