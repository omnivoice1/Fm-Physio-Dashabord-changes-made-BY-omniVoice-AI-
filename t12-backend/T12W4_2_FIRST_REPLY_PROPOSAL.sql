-- 29 Dec 2026 T12-W4 item 2 - PROPOSAL ONLY, NOT RUN. Owner to approve; run in the Supabase SQL editor on TEST first.
-- Purpose: Complaints & refunds (M14) "first reply" per row and the "Typical first reply" box. Today the moment a person first acts on
-- a complaint / refund task is not saved, so the box says "Not recorded yet". The page already reads tasks.metadata.first_response_at
-- when it is there - this proposal fills it, once, at the first staff action on the task (a comment, a hand-over, an outcome or done).
begin;
create or replace function public.fn_task_mark_first_response() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $f$
begin
  update public.tasks t
     set metadata = coalesce(t.metadata, '{}'::jsonb) || jsonb_build_object('first_response_at', coalesce(new.occurred_at, now()))
   where t.id = new.task_id
     and t.task_type in ('complaint', 'refund')
     and not (coalesce(t.metadata, '{}'::jsonb) ? 'first_response_at');
  return new;
end $f$;
drop trigger if exists trg_task_first_response on public.task_events;
create trigger trg_task_first_response after insert on public.task_events
  for each row when (new.event_type in ('comment_added', 'reassigned', 'outcome_saved', 'completed'))
  execute function public.fn_task_mark_first_response();
commit;
-- Check the event names used on TEST first: select event_type, count(*) from public.task_events group by 1;
-- Undo: drop trigger if exists trg_task_first_response on public.task_events; drop function if exists public.fn_task_mark_first_response();
