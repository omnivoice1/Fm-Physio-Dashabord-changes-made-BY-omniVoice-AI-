-- 29 Dec 2026 T12-W4 item 1 - PROPOSAL ONLY, NOT RUN. Owner to approve; run in the Supabase SQL editor on TEST first.
-- Purpose: the AI agents page (M17) shows cost per agent and per chat channel. Today the dashboard only gets cost totals per agent
-- from the ai-costs function (provider bills for a date range, live address only); the cost of each call / chat is not read from our
-- own records, so the chat channels (website, Instagram, WhatsApp, SMS), phone numbers and texts say "not recorded".
-- One part already exists: the call lifecycle flow saves a Retell call's cost on the call record since 9 Dec (COST-1:
-- calls.cost_minor_units, US cents, currency 'USD') - check on TEST which calls it covers (inbound only, or Mona / discharge too).
-- This proposal:
--   1. makes sure both cost columns exist (no-op where they do),
--   2. adds a cost column for chats (Vapi returns a cost per chat; the chat flow writes it when it saves the chat),
--   3. one read-only view the page can sum by day, provider and channel (signed-in users only; the page itself is owner-only -
--      wrap it in an owner-checked function instead if the owner wants the database to enforce that too).
-- The flows that must write the new chat cost (and outbound call cost, if COST-1 does not cover them) are a separate change.
begin;
alter table public.calls        add column if not exists cost_minor_units integer;
alter table public.calls        add column if not exists currency text default 'USD';
alter table public.interactions add column if not exists cost_minor_units integer;   -- chats: cost per chat in US cents
alter table public.interactions add column if not exists cost_currency text default 'USD';

create or replace view public.vw_ai_cost_by_day as
select (i.created_at at time zone 'Europe/London')::date                        as day,
       i.provider, i.direction, i.channel,
       count(*)                                                                 as conversations,
       sum(coalesce(c.duration_seconds, 0))                                     as seconds,
       sum(coalesce(c.cost_minor_units, i.cost_minor_units))                    as cost_minor_units,
       count(*) filter (where coalesce(c.cost_minor_units, i.cost_minor_units) is null) as without_cost
from public.interactions i
left join public.calls c on c.interaction_id = i.id
where i.provider in ('retell', 'vapi')
group by 1, 2, 3, 4;
-- signed-in users only (never the anonymous key)
revoke all on public.vw_ai_cost_by_day from anon;
grant select on public.vw_ai_cost_by_day to authenticated;
commit;
-- Check (read-only): select day, provider, channel, conversations, cost_minor_units, without_cost from public.vw_ai_cost_by_day order by day desc limit 20;
-- Undo: drop view if exists public.vw_ai_cost_by_day;  (the added columns are harmless; drop them only if nothing writes them)
