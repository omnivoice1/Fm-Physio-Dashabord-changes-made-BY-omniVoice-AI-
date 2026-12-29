-- 28 Dec 2026 T12-W3 - PROPOSAL ONLY, NOT RUN. Owner to approve / run (Before Go-Live).
-- Referrals: "how many minutes until it was checked" (owner edit 5, Page 8). Today only "came in" (created_at) and the outcome
-- (decided_at, fn_referral_decide) are saved, so the page shows "Time to check: not recorded" and the popup's middle step
-- "Checked - not recorded yet". This adds the missing moment without changing any existing column or function:
--   select public.fn_referral_mark_checked(<referrals.id>, 'optional note');
-- Owner / admin logins only (same actor rule as fn_referral_decide / the task functions, fn_tasks1_actor from TASKS1_1).
-- It stores checked_at / checked_by_name in referrals.metadata (first check wins; later calls only add to the history) and appends
-- {kind:'checked', at, by, note} to metadata.decision_history, so the existing History list shows it.
-- After it is run: the T12-W3 referral popup gets a "Mark checked" button that calls it (one small change, owner to approve with
-- the port) and the page reads metadata.checked_at for "Time to check" / "Checked -> outcome".
begin;
create or replace function public.fn_referral_mark_checked(p_id bigint, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $b$
declare v_actor jsonb := public.fn_tasks1_actor(); v_row public.referrals%rowtype; v_md jsonb;
        v_note text := nullif(left(btrim(coalesce(p_note, '')), 300), '');
begin
  if v_actor is null then raise exception 'T12W3_NOT_SIGNED_IN: sign in again and retry.'; end if;
  if coalesce(v_actor ->> 'role', '') not in ('owner', 'admin') then raise exception 'T12W3_NOT_ALLOWED: only the owner or the admin can check referrals.'; end if;
  select * into v_row from public.referrals where id = p_id for update;
  if not found then raise exception 'T12W3_NOT_FOUND: this referral no longer exists.'; end if;
  v_md := coalesce(v_row.metadata, '{}'::jsonb);
  if v_md ? 'checked_at' then
    return jsonb_build_object('ok', true, 'already', true, 'checked_at', v_md ->> 'checked_at');
  end if;
  v_md := v_md || jsonb_build_object('checked_at', now(), 'checked_by_name', v_actor ->> 'name')
               || jsonb_build_object('decision_history', coalesce(v_md -> 'decision_history', '[]'::jsonb)
                    || jsonb_build_array(jsonb_build_object('kind', 'checked', 'at', now(), 'by', v_actor ->> 'name', 'note', v_note, 'source', 't12w3')));
  update public.referrals set metadata = v_md, updated_at = now() where id = p_id;
  return jsonb_build_object('ok', true, 'checked_at', now());
end $b$;
revoke all on function public.fn_referral_mark_checked(bigint, text) from public, anon;
grant execute on function public.fn_referral_mark_checked(bigint, text) to authenticated;
-- CHECK before commit: referrals has a metadata jsonb column (TASKS2_1 added it - decision_history lives there).
commit;
-- ROLLBACK: drop function if exists public.fn_referral_mark_checked(bigint, text);
