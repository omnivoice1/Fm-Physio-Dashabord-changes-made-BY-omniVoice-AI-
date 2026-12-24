-- TASKS-6 (24 Dec 2026, owner approved 24 Dec) - Meta Ads leads page: lead view version 5, call recordings per lead,
-- ads performance by month / campaign / form / ad.
-- Paste into the Supabase SQL Editor (project qyvkseltcebgkojmmuno) and click Run. Safe to run again.
-- It is ONE statement (one DO block) + one check row. If the editor runs them one by one that is fine (no temp tables,
-- nothing carried from one statement to the next). If anything is not as expected it stops with TASKS6_STOPPED and
-- NOTHING is saved (the whole block is one transaction).
--
-- READ-ONLY: no table is changed, no row is written, no policy / trigger is added, nothing is sent to anyone. One privilege
-- change (FIX-1): ordinary logins can only READ user_page_access (ticks are changed by the owner's admin-users function).
-- Needs: meta-leads-sql/setup.sql (view dashboard_meta_stl_leads version 4 + fn_meta_stl_leads) and TASKS3_2_CHANGE.sql
-- (fn_progress_test_list) already run.
-- What it does:
--   1. Helpers: fn_tasks6_ts(text) (text -> time, NULL when unreadable), fn_tasks6_pick(jsonb, text[]) (first filled value),
--      fn_tasks6_can_read() (active owner login, or an active login whose "Meta Ads leads" page is ticked in Users & Access
--      = user_page_access page_key 'meta-leads' allowed (FIX-1, owner decision 24 Dec), or the SQL editor / service role with no login),
--      THE ONE SHARED TEST LIST + RULE (FIX-1, REVIEW-3 #2, owner TASKS-3d):
--        fn_test_identity_list() = the TASKS3_2 list (contacts 117 / 157, PracticeHub 5099, names Zztest / Zz Test, campaign
--          "Test campaign", + the PracticeHub / GHL ids of those contacts) + contact 151 "Test Slot Two" (PracticeHub 5123);
--          internal, ungated (same answer for every login), not granted to anyone;
--        fn_progress_test_list() (TASKS3_2, owner / admin gate, same columns) now reads it, so vw_progress_test_identities
--          shows 151 / 5123 too;
--        fn_is_test_identity(contact, PracticeHub id, GHL id, name, campaign) = THE rule, reads the list;
--        fn_is_test_contact (DESIGN-B, if installed) and fn_tasks6_is_test_identity (+ the workflows' test_mode) are thin
--          wrappers of it. The page uses the SQL's is_test_lead / is_test.
--   2. NEW view public.dashboard_meta_stl_enquiries (security_invoker) - one row per enquiry (form submission): when it came
--      in (UK), campaign / form / ad / ad set (once captured), the form answers WITHOUT phone or e-mail, out-of-hours flag,
--      first call, seconds to first call, called within 5 minutes, calls / picked up / texts / replies / hand-offs, and the
--      first appointment booked from ANY channel after it came in (appointments by contact, created after the lead came in,
--      not cancelled; platform from vw_appointment_source) + attended. Staff cannot read it directly (it reads
--      integration_events); the page reads it through fn_meta_stl_enquiries().
--   3. View public.dashboard_meta_stl_leads -> VERSION 5 (CREATE OR REPLACE: the 50 v4 columns stay, in the same order;
--      new columns only at the end):
--        - STOP fix: the LATEST reply decides "Do not contact" (v4 used "ever replied STOP", so STOP then START stayed
--          Do not contact for ever);
--        - wording for kinds v4 printed raw (welcome text, out-of-hours reply, opt back in, 2 hand-off kinds);
--        - every timeline step also gets kind / step (plain words: "Form sent in", "Welcome text sent", "Mona called -
--          no answer", "Mona called again - spoke 2m 42s", "Handed to the team - task #N", "Patient replied" ...) /
--          day_key / day_uk / clock_uk / call_no / answered, for the journey BY DAY;
--        - new columns: meta_campaign, form_name, ad_name, adset_name, lead_goal, lead_duration, lead_impact, how_soon,
--          contact_preference, enquiry_notes, came_in_at, first_call_at, seconds_to_first_call, called_within_5_min,
--          came_in_out_of_hours, open_task_ids, open_task_count, linked_task_count, booked_appointment_id, booked_at,
--          booked_for, booked_via, attended_first_visit, asked_us_to_stop, is_test_lead, page_group
--          (needs_action / follow_up / booked / closed).
--      fn_meta_stl_leads() is re-created with the same gate as the page (fn_tasks6_can_read(); before: owner / admin role).
--   4. NEW fn_meta_lead_calls(ghl_contact_id) - a lead's calls with transcript turns + recording link (only while the link
--      is still valid) - SECURITY DEFINER, same gate (owner, or the page ticked for the login).
--   5. NEW fn_meta_stl_enquiries() (same gate) and NEW fn_meta_ads_performance() + view public.dashboard_meta_ads_performance
--      (security_invoker) - per UK month x campaign x form x ad: leads, people, called, called within 5 min, came in out of
--      hours, picked up, booked, attended (called within 5 min = leads that came in during clinic hours, FIX-1). No cost columns (owner 24 Dec: cost is not shown at all until confirmed with
--      the client). TEST LEADS ARE LEFT OUT (rule in 1.).
--   Grants: EXECUTE on the 3 new functions + SELECT on dashboard_meta_ads_performance for authenticated; nothing for anon /
--   public; the enquiries view is not granted to anyone (functions only). Existing grants on dashboard_meta_stl_leads stay.
-- A SELF-TEST runs inside the block (any failure -> nothing saved): one row per lead, one row per enquiry, every lead in
-- one of the 4 groups, latest-reply rule, test leads not in the ads numbers, no phone / e-mail column, every journey step
-- has words and a day, a login that is not the owner and has no 'meta-leads' tick gets 0 rows from every function, the owner
-- login gets rows.
-- Rollback: TASKS6_1_ROLLBACK.sql (puts version 4 back exactly and drops the new objects).
do $tasks6$
declare
  v_missing   text;
  v_n         bigint;
  v_m         bigint;
  v_owner_uid uuid;
  v_sub       text := current_setting('request.jwt.claim.sub', true);
  v_claims    text := current_setting('request.jwt.claims', true);
  v_obj       text;
  v_last      text;
  v_cmt       text;
begin
  perform set_config('client_min_messages', 'warning', true);
  -- ---------------------------------------------------------------- guards (nothing changed yet)
  select string_agg(x, ', ') into v_missing from (values
      ('public.integration_events'), ('public.interactions'), ('public.tasks'), ('public.contacts'), ('public.appointments'),
      ('public.vw_appointment_source'), ('public.admin_users'), ('public.user_page_access')) t(x)
   where to_regclass(x) is null;
  if v_missing is not null then raise exception 'TASKS6_STOPPED: missing % - nothing changed', v_missing; end if;

  select string_agg(t || '.' || c, ', ') into v_missing from (values
      ('integration_events', 'id'), ('integration_events', 'source_system'), ('integration_events', 'event_type'),
      ('integration_events', 'status'), ('integration_events', 'occurred_at'), ('integration_events', 'metadata'),
      ('interactions', 'id'), ('interactions', 'provider'), ('interactions', 'provider_interaction_id'), ('interactions', 'outcome'),
      ('interactions', 'metadata'), ('interactions', 'recording_reference'),
      ('tasks', 'id'), ('tasks', 'status'), ('tasks', 'correlation_id'),
      ('contacts', 'id'), ('contacts', 'ghl_contact_id'), ('contacts', 'first_name'), ('contacts', 'last_name'),
      ('contacts', 'practicehub_patient_id'),
      ('appointments', 'id'), ('appointments', 'contact_id'), ('appointments', 'created_at'), ('appointments', 'starts_at'),
      ('appointments', 'status'),
      ('vw_appointment_source', 'appointment_id'), ('vw_appointment_source', 'booking_platform'),
      ('admin_users', 'user_id'), ('admin_users', 'role'), ('admin_users', 'active'),
      ('user_page_access', 'user_id'), ('user_page_access', 'page_key'), ('user_page_access', 'allowed')) req(t, c)
   where not exists (select 1 from information_schema.columns ic
                      where ic.table_schema = 'public' and ic.table_name = req.t and ic.column_name = req.c);
  if v_missing is not null then raise exception 'TASKS6_STOPPED: missing column(s) % - nothing changed', v_missing; end if;

  -- the Meta lead view must be version 4 (meta-leads-sql/setup.sql) or our own version 5
  if to_regclass('public.dashboard_meta_stl_leads') is null or to_regprocedure('public.fn_meta_stl_leads()') is null then
    raise exception 'TASKS6_STOPPED: dashboard_meta_stl_leads / fn_meta_stl_leads() missing - run meta-leads-sql/setup.sql first - nothing changed';
  end if;
  v_cmt := coalesce(obj_description('public.dashboard_meta_stl_leads'::regclass, 'pg_class'), '');
  select a.attname into v_last from pg_attribute a
   where a.attrelid = 'public.dashboard_meta_stl_leads'::regclass and a.attnum > 0 and not a.attisdropped
   order by a.attnum desc limit 1;
  select count(*) into v_n from pg_attribute a
   where a.attrelid = 'public.dashboard_meta_stl_leads'::regclass and a.attnum > 0 and not a.attisdropped;
  if not ((v_last = 'timeline' and v_n = 50) or (v_cmt like 'TASKS-6%' and v_last = 'page_group')) then
    raise exception 'TASKS6_STOPPED: dashboard_meta_stl_leads is not version 4 (50 columns ending in timeline) - found % columns ending in % - nothing changed', v_n, v_last;
  end if;

  -- 24 Dec 2026 FIX-1: the shared test list of TASKS3_2 must be there (the one list is built on it)
  if to_regprocedure('public.fn_progress_test_list()') is null or to_regprocedure('public.fn_tasks3_can_read()') is null then
    raise exception 'TASKS6_STOPPED: fn_progress_test_list() / fn_tasks3_can_read() missing - run TASKS3_2_CHANGE.sql first - nothing changed';
  end if;
  -- 24 Dec 2026 FIX-1: Users & Access ticks decide who reads Meta leads, so a login must not be able to tick its own page
  if to_regclass('public.user_page_access') is null then
    raise exception 'TASKS6_STOPPED: user_page_access missing - nothing changed';
  end if;

  -- name clash: an object with one of our names that TASKS-6 did not make -> stop
  foreach v_obj in array array['public.dashboard_meta_stl_enquiries', 'public.dashboard_meta_ads_performance'] loop
    if to_regclass(v_obj) is not null and coalesce(obj_description(to_regclass(v_obj), 'pg_class'), '') not like 'TASKS-6%' then
      raise exception 'TASKS6_STOPPED: % already exists and was not made by TASKS-6 - nothing changed', v_obj;
    end if;
  end loop;
  foreach v_obj in array array['public.fn_tasks6_ts(text)', 'public.fn_tasks6_pick(jsonb,text[])', 'public.fn_tasks6_can_read()',
                               'public.fn_tasks6_is_test_identity(bigint,text,text,text,boolean)', 'public.fn_meta_lead_calls(text)',
                               'public.fn_meta_stl_enquiries()', 'public.fn_meta_ads_performance()',
                               'public.fn_test_identity_list()', 'public.fn_is_test_identity(bigint,text,text,text,text)'] loop
    if to_regprocedure(v_obj) is not null and coalesce(obj_description(to_regprocedure(v_obj), 'pg_proc'), '') not like 'TASKS-6%' then
      raise exception 'TASKS6_STOPPED: function % already exists and was not made by TASKS-6 - nothing changed', v_obj;
    end if;
  end loop;
  -- another function with one of our names but other arguments -> stop (it would make calls ambiguous)
  select string_agg(p.oid::regprocedure::text, ', ') into v_missing from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname in ('fn_meta_lead_calls', 'fn_meta_stl_enquiries', 'fn_meta_ads_performance',
                                                'fn_tasks6_ts', 'fn_tasks6_pick', 'fn_tasks6_can_read', 'fn_tasks6_is_test_identity',
                                                'fn_test_identity_list', 'fn_is_test_identity')
     and coalesce(obj_description(p.oid, 'pg_proc'), '') not like 'TASKS-6%';
  if v_missing is not null then raise exception 'TASKS6_STOPPED: other function(s) with a TASKS-6 name: % - nothing changed', v_missing; end if;

  -- ---------------------------------------------------------------- helpers
  execute $f$
  create or replace function public.fn_tasks6_ts(p text) returns timestamptz
  language plpgsql stable set search_path = public, pg_temp as $b$
  begin
    if p is null or btrim(p) = '' then return null; end if;
    return p::timestamptz;
  exception when others then return null;
  end $b$ $f$;

  execute $f$
  create or replace function public.fn_tasks6_pick(p_objs jsonb, p_keys text[]) returns text
  language sql immutable set search_path = public, pg_temp as $b$
    select left(z.v, 200) from (
      select nullif(btrim(o.obj ->> k.key), '') as v, o.ord, k.ord2
      from jsonb_array_elements(case when jsonb_typeof(p_objs) = 'array' then p_objs else '[]'::jsonb end) with ordinality o(obj, ord)
      cross join unnest(p_keys) with ordinality k(key, ord2)
      where jsonb_typeof(o.obj) = 'object') z
    where z.v is not null and z.v !~ '^\{\{.*\}\}$'
    order by z.ord, z.ord2 limit 1 $b$ $f$;

  execute $f$
  create or replace function public.fn_tasks6_can_read() returns boolean
  language plpgsql stable security definer set search_path = public, pg_temp as $b$
  declare v_uid uuid; v_role text := coalesce(nullif(current_setting('role', true), ''), 'none');
  begin
    begin v_uid := auth.uid(); exception when others then v_uid := null; end;
    if v_uid is not null then
      -- 24 Dec 2026 FIX-1 (owner decision): the owner, or any active login with the "Meta Ads leads" page ticked in Users & Access
      return exists (select 1 from public.admin_users au where au.user_id = v_uid and au.active
                       and (au.role = 'owner'
                            or exists (select 1 from public.user_page_access p
                                        where p.user_id = v_uid and p.page_key = 'meta-leads' and p.allowed)));
    end if;
    -- no login: the SQL editor / service role may read, anon / a JWT-less "authenticated" may not
    return v_role not in ('anon', 'authenticated');
  end $b$ $f$;

  -- 24 Dec 2026 FIX-1 (REVIEW-3 #2, owner TASKS-3d): ONE shared test list + ONE rule.
  --   fn_test_identity_list(): the list itself (TASKS3_2's list + contact 151 "Test Slot Two" / PracticeHub 5123), UNGATED and
  --     internal (not granted to anyone) so the rule gives the same answer for every login;
  --   fn_progress_test_list(): unchanged shape and gate (owner / admin) - now reads that list (vw_progress_test_identities follows);
  --   fn_is_test_identity(contact, PracticeHub id, GHL id, name, campaign): THE rule, reads the list;
  --   fn_is_test_contact (DESIGN-B) and fn_tasks6_is_test_identity (+ test_mode) are thin wrappers of it.
  execute $f$
  create or replace function public.fn_test_identity_list()
  returns table (kind text, value text, source text)
  language sql stable security definer set search_path = public, pg_temp as $b$
    with base(kind, value, source) as (values
        ('contact_id',             '117',          'owner list TASKS-3b (test patient 1)'),
        ('contact_id',             '157',          'owner list TASKS-3b (test patient 2)'),
        ('practicehub_patient_id', '5099',         'owner list TASKS-3b (test patient 1 in PracticeHub)'),
        ('name_pattern',           'zz\s*test',    'owner list TASKS-3b: a name starting Zztest / Zz Test'),
        ('campaign',               'test campaign','owner list TASKS-3b: Meta campaign "Test campaign"'),
        ('contact_id',             '151',          'owner 24 Dec (TASKS-3d): contact 151 Test Slot Two (PracticeHub 5123)')),
    c as (select c.id::bigint as id, nullif(btrim(c.practicehub_patient_id::text), '') as ph, nullif(btrim(c.ghl_contact_id::text), '') as ghl,
                 btrim(coalesce(c.first_name::text, '') || ' ' || coalesce(c.last_name::text, '')) as nm
            from public.contacts c),
    tc as (select b.value::bigint as id, b.source from base b where b.kind = 'contact_id'
           union all
           select c.id, 'name matches the test-name rule' from c join base b on b.kind = 'name_pattern' and c.nm ~* ('^\s*' || b.value)
           union all
           select c.id, 'PracticeHub id of a listed test patient' from c join base b on b.kind = 'practicehub_patient_id' and c.ph = b.value),
    allrows as (
      select b.kind, b.value, b.source, 1 as pri from base b
      union all select 'contact_id', tc.id::text, tc.source, 2 from tc
      union all select 'practicehub_patient_id', c.ph, 'PracticeHub id of a test contact', 3 from c join tc on tc.id = c.id where c.ph ~ '^[0-9]+$'
      union all select 'ghl_contact_id', c.ghl, 'GHL id of a test contact', 3 from c join tc on tc.id = c.id where c.ghl is not null)
    select distinct on (a.kind, a.value) a.kind, a.value, a.source
      from allrows a where a.value is not null
     order by a.kind, a.value, a.pri
  $b$ $f$;
  execute 'revoke all on function public.fn_test_identity_list() from public, anon, authenticated';
  execute $f$
  create or replace function public.fn_progress_test_list()
  returns table (kind text, value text, source text)
  language sql stable security definer set search_path = public, pg_temp as $b$
    select l.kind, l.value, l.source from public.fn_test_identity_list() l where public.fn_tasks3_can_read()
  $b$ $f$;
  execute $f$
  create or replace function public.fn_is_test_identity(p_contact_id bigint, p_practicehub_patient_id text, p_ghl_contact_id text,
                                                        p_name text, p_campaign text) returns boolean
  language sql stable security definer set search_path = public, pg_temp as $b$
    select exists (select 1 from public.fn_test_identity_list() l
      where (l.kind = 'contact_id' and l.value = p_contact_id::text)
         or (l.kind = 'practicehub_patient_id' and l.value = regexp_replace(btrim(coalesce(p_practicehub_patient_id, '')), '^ph-patient:', '', 'i'))
         or (l.kind = 'ghl_contact_id' and l.value = btrim(coalesce(p_ghl_contact_id, '')))
         or (l.kind = 'name_pattern' and regexp_replace(btrim(coalesce(p_name, '')), '\s+', ' ', 'g') ~* ('^' || l.value))
         or (l.kind = 'campaign' and lower(btrim(coalesce(p_campaign, ''))) = l.value)) $b$ $f$;
  execute $f$
  create or replace function public.fn_tasks6_is_test_identity(p_contact_id bigint, p_practicehub_patient_id text, p_campaign text,
                                                               p_name text, p_test_mode boolean) returns boolean
  language sql stable set search_path = public, pg_temp as $b$
    select coalesce(p_test_mode, false) or public.fn_is_test_identity(p_contact_id, p_practicehub_patient_id, null, p_name, p_campaign) $b$ $f$;
  if to_regprocedure('public.fn_is_test_contact(bigint,text,text,text)') is not null then
    execute $f$
    create or replace function public.fn_is_test_contact(p_contact_id bigint, p_practicehub_patient_id text, p_name text,
                                                         p_campaign text default null) returns boolean
    language sql stable set search_path = public, pg_temp as $b$
      select public.fn_is_test_identity(p_contact_id, p_practicehub_patient_id, null, p_name, p_campaign) $b$ $f$;
    execute $f$ comment on function public.fn_is_test_contact(bigint, text, text, text) is
      'DESIGN-B shared test-patient rule - since 24 Dec 2026 FIX-1 a wrapper of fn_is_test_identity (the ONE list fn_test_identity_list)' $f$;
  end if;

  -- ---------------------------------------------------------------- views
  execute $enq$
create or replace view public.dashboard_meta_stl_enquiries
with (security_invoker = true) as
with ev as (
  select e.id, e.event_type, e.status, e.occurred_at, e.metadata,
         e.metadata->>'ghl_contact_id' as ghl_contact_id, e.metadata->>'cycle_ref' as cycle_ref
  from public.integration_events e
  where e.source_system = 'fm_meta_stl'
    and e.metadata->>'ghl_contact_id' is not null
    and e.metadata->>'cycle_ref' is not null
),
-- One enquiry = one cycle, numbered exactly like dashboard_meta_stl_leads (a repeat form merged into an active
-- enquiry is not a new enquiry).
cyc as (
  select ghl_contact_id, cycle_ref, min(id) as first_id, min(occurred_at) as started_at,
         row_number() over (partition by ghl_contact_id order by min(id)) as enquiry_no,
         bool_or((metadata->>'test_mode') = 'true') as test_mode
  from ev
  where event_type <> 'meta_stl_duplicate_submission'
  group by ghl_contact_id, cycle_ref
),
ld as (
  select distinct on (ghl_contact_id, cycle_ref) ghl_contact_id, cycle_ref, metadata->'lead' as lead
  from ev where jsonb_typeof(metadata->'lead') = 'object'
  order by ghl_contact_id, cycle_ref, coalesce(jsonb_typeof(metadata->'lead'->'mona_context') = 'object', false) desc,
           (event_type = 'meta_stl_launch') desc, id
),
gt as (
  select distinct on (ghl_contact_id, cycle_ref) ghl_contact_id, cycle_ref, metadata->'gate_payload' as gp
  from ev where jsonb_typeof(metadata->'gate_payload') = 'object'
  order by ghl_contact_id, cycle_ref, id
),
st as (
  select ghl_contact_id, cycle_ref,
         min(occurred_at) filter (where event_type = 'meta_stl_launch' and status = 'processed')            as first_call_at,
         count(*) filter (where event_type = 'meta_stl_call_result')                                         as calls,
         count(*) filter (where event_type = 'meta_stl_call_result' and metadata->>'outcome' = 'answered')   as picked_up,
         count(*) filter (where event_type = 'meta_stl_sms_due' and status = 'processed'
                            and metadata->'delivery'->>'status' = 'success')                                 as texts,
         count(*) filter (where event_type = 'meta_stl_reply')                                               as replies,
         count(*) filter (where event_type = 'meta_stl_escalation_due' and status <> 'ignored')              as handoffs,
         coalesce(bool_or((event_type = 'meta_stl_sms_due' and metadata->>'sms_kind' = 'out_of_hours_ack')
                       or (event_type = 'meta_stl_call_due' and metadata->>'reason' = 'outside_clinic_hours')), false) as out_of_hours,
         coalesce(bool_or(event_type = 'meta_stl_stopped'), false)                                           as stopped
  from ev group by ghl_contact_id, cycle_ref
),
b as (
  select c.ghl_contact_id, c.cycle_ref, c.enquiry_no, c.started_at, c.test_mode,
         co.id as contact_id, co.practicehub_patient_id::text as practicehub_patient_id,
         coalesce(nullif(concat_ws(' ', co.first_name, co.last_name), ''), ld.lead->>'lead_name', gt.gp->>'name') as person_name,
         ld.lead, gt.gp,
         case when jsonb_typeof(ld.lead->'mona_context') = 'object' then ld.lead->'mona_context' else '{}'::jsonb end as mc,
         -- came in = the form's own time when it is within the hour before the first step, else the first step
         coalesce((select v.r from (values (1, public.fn_tasks6_ts(gt.gp->>'lead_received_at')), (2, public.fn_tasks6_ts(ld.lead->>'lead_received_at'))) v(o, r)
                    where v.r between c.started_at - interval '1 hour' and c.started_at order by v.o limit 1), c.started_at) as came_in_at,
         st.first_call_at, st.calls, st.picked_up, st.texts, st.replies, st.handoffs, st.out_of_hours, st.stopped
  from cyc c
  left join ld on ld.ghl_contact_id = c.ghl_contact_id and ld.cycle_ref = c.cycle_ref
  left join gt on gt.ghl_contact_id = c.ghl_contact_id and gt.cycle_ref = c.cycle_ref
  left join st on st.ghl_contact_id = c.ghl_contact_id and st.cycle_ref = c.cycle_ref
  left join lateral (select x.* from public.contacts x where x.ghl_contact_id = c.ghl_contact_id order by x.id limit 1) co on true
),
b2 as (
  select b.*,
         lead(b.came_in_at) over (partition by b.ghl_contact_id order by b.enquiry_no) as next_came_in_at,
         -- Form / ad / ad set: the copy n8n keeps in lead.form_context first (TASKS-6), then the raw GHL / Meta payload keys.
         public.fn_tasks6_pick(jsonb_build_array(b.lead, b.gp, b.gp->'attributionSource', b.gp->'contact'->'attributionSource',
                                                 b.gp->'lastAttributionSource', b.gp->'customData', b.gp->'form_fields'),
                               array['meta_campaign', 'campaign_name', 'campaign', 'campaignName', 'utm_campaign'])        as campaign,
         public.fn_tasks6_pick(jsonb_build_array(b.lead->'form_context', b.gp, b.gp->'attributionSource', b.gp->'contact'->'attributionSource',
                                                 b.gp->'lastAttributionSource', b.gp->'customData', b.gp->'form_fields'),
                               array['form_name', 'formName', 'fb_form_name', 'lead_form_name', 'Form name'])               as form_name,
         public.fn_tasks6_pick(jsonb_build_array(b.lead->'form_context', b.gp, b.gp->'attributionSource', b.gp->'contact'->'attributionSource',
                                                 b.gp->'lastAttributionSource', b.gp->'customData', b.gp->'form_fields'),
                               array['ad_name', 'adName', 'fb_ad_name', 'Ad name', 'utm_content'])                          as ad_name,
         public.fn_tasks6_pick(jsonb_build_array(b.lead->'form_context', b.gp, b.gp->'attributionSource', b.gp->'contact'->'attributionSource',
                                                 b.gp->'lastAttributionSource', b.gp->'customData', b.gp->'form_fields'),
                               array['adset_name', 'adSetName', 'ad_set_name', 'adset', 'Ad set name', 'utm_term'])         as adset_name
  from b
)
select
  q.ghl_contact_id,
  q.contact_id,
  q.enquiry_no::int                                                         as enquiry_no,
  q.cycle_ref,
  q.came_in_at,
  to_char(q.came_in_at at time zone 'Europe/London', 'Dy FMDD Mon, HH24:MI') as came_in_uk,
  (q.came_in_at at time zone 'Europe/London')::date                          as day_uk,
  date_trunc('month', q.came_in_at at time zone 'Europe/London')::date       as month_uk,
  public.fn_tasks6_is_test_identity(q.contact_id::bigint, q.practicehub_patient_id, q.campaign, q.person_name, q.test_mode) as is_test,
  q.campaign,
  q.form_name,
  q.ad_name,
  q.adset_name,
  -- Form answers (never the phone number or the e-mail address)
  nullif(left(btrim(coalesce(q.mc->>'customer_problem', q.gp->>'customer_problem', '')), 500), '')         as enquired_about,
  nullif(left(btrim(coalesce(q.mc->>'lead_goal', q.gp->>'lead_goal', '')), 500), '')                       as lead_goal,
  nullif(left(btrim(coalesce(q.mc->>'lead_duration', q.gp->>'lead_duration', '')), 500), '')               as lead_duration,
  nullif(left(btrim(coalesce(q.mc->>'lead_impact', q.gp->>'lead_impact', '')), 500), '')                   as lead_impact,
  nullif(left(btrim(coalesce(q.mc->>'how_soon_patient_want_this', q.gp->>'how_soon_patient_want_this', '')), 300), '') as how_soon,
  nullif(left(btrim(coalesce(q.mc->>'contact_preference', q.gp->>'contact_preference', '')), 100), '')     as contact_preference,
  nullif(left(btrim(coalesce(q.mc->>'enquiry_notes', q.gp->>'enquiry_notes', '')), 1000), '')              as enquiry_notes,
  q.out_of_hours                                                            as came_in_out_of_hours,
  q.first_call_at,
  case when q.first_call_at is not null then greatest(0, round(extract(epoch from (q.first_call_at - q.came_in_at))))::int end as seconds_to_first_call,
  case when q.first_call_at is not null then q.first_call_at - q.came_in_at <= interval '5 minutes' end as called_within_5_min,
  coalesce(q.calls, 0)::int                                                 as calls,
  coalesce(q.picked_up, 0)::int                                             as picked_up,
  coalesce(q.texts, 0)::int                                                 as texts,
  coalesce(q.replies, 0)::int                                               as replies,
  coalesce(q.handoffs, 0)::int                                              as handoffs,
  q.stopped                                                                 as stopped_before_calling,
  -- Booked = the first appointment (any channel, not cancelled) made for this person after this enquiry came in
  -- and before their next enquiry. appointments.created_at = when the booking reached Supabase.
  bk.id                                                                     as booked_appointment_id,
  bk.created_at                                                             as booked_at,
  bk.starts_at                                                              as booked_for,
  bk.status                                                                 as booked_status,
  bk.booking_platform                                                       as booked_via,
  coalesce(bk.status in ('processed', 'arrived'), false)                    as attended_first_visit
from b2 q
left join lateral (
  select a.id, a.created_at, a.starts_at, a.status::text as status,
         (select s.booking_platform from public.vw_appointment_source s where s.appointment_id = a.id limit 1) as booking_platform
  from public.appointments a
  where q.contact_id is not null and a.contact_id = q.contact_id
    and a.created_at >= q.came_in_at
    and (q.next_came_in_at is null or a.created_at < q.next_came_in_at)
    and coalesce(a.status::text, '') <> 'cancelled'
  order by a.created_at, a.id
  limit 1) bk on true
  $enq$;

  execute $v5$
create or replace view public.dashboard_meta_stl_leads
with (security_invoker = true) as
with ev as (
  select e.id, e.event_type, e.status, e.occurred_at, e.correlation_id, e.source_event_id, e.metadata,
         e.metadata->>'ghl_contact_id' as ghl_contact_id
  from public.integration_events e
  where e.source_system = 'fm_meta_stl'
    and e.metadata->>'ghl_contact_id' is not null
),
leads as (
  select ghl_contact_id,
         min(occurred_at) as first_seen_at,
         max(occurred_at) as last_activity_at,
         bool_or((metadata->>'test_mode') = 'true') as test_mode
  from ev group by ghl_contact_id
),
first_launch as (
  select distinct on (ghl_contact_id) ghl_contact_id, metadata->'lead' as lead, metadata->>'cycle_ref' as cycle_ref
  -- v2: lead details come from the launch when there is one, otherwise from the first row that carries them
  -- (text-only, stopped and incomplete leads have no launch).
  from ev where jsonb_typeof(metadata->'lead') = 'object'
  order by ghl_contact_id, (event_type = 'meta_stl_launch') desc, id asc
),
latest_cycle as (
  select distinct on (ghl_contact_id) ghl_contact_id, metadata->>'cycle_ref' as cycle_ref
  from ev where metadata ? 'cycle_ref'
  order by ghl_contact_id, id desc
),
calls as (
  select ev.ghl_contact_id, ev.id, ev.occurred_at,
         nullif(ev.metadata->>'contact_attempt', '')::int as attempt,
         (ev.metadata->>'is_callback') = 'true' as is_callback,
         ev.metadata->>'outcome' as outcome,
         ev.metadata->>'classification_note' as note,
         ev.metadata->>'disconnection_reason' as provider_reason,
         ev.metadata->>'call_summary' as call_summary,
         nullif(ev.metadata->>'callback_time_said', '') as callback_time_said,
         ev.metadata->>'call_id' as call_id,
         nullif(ev.metadata->>'call_end_state', '') as end_state,
         (ev.metadata->>'wants_details_by_text') = 'true' as wants_details_by_text,
         i.id as interaction_id, i.recording_reference, i.transcript_reference, i.outcome as call_disposition
  from ev
  left join public.interactions i
    on i.provider = 'retell' and i.provider_interaction_id = ev.metadata->>'call_id'
  where ev.event_type = 'meta_stl_call_result'
),
texts as (
  select ghl_contact_id, id, metadata->>'sms_kind' as sms_kind,
         coalesce((metadata->'delivery'->>'at')::timestamptz, occurred_at) as sent_at,
         metadata->'delivery'->>'text' as body
  from ev
  where event_type = 'meta_stl_sms_due' and status = 'processed' and metadata->'delivery'->>'status' = 'success'
),
replies as (
  select ghl_contact_id, id, coalesce((metadata->>'received_at')::timestamptz, occurred_at) as received_at,
         metadata->>'body' as body, metadata->>'interpretation' as interpretation, metadata->>'action' as action,
         metadata->>'reader' as reader
  from ev where event_type = 'meta_stl_reply'
),
-- v2: the latest reason Mona did not call this lead at all (safety stop, already booked, details missing, not open to AI calls)
gate_block as (
  select distinct on (ghl_contact_id) ghl_contact_id, occurred_at,
         case when event_type = 'meta_stl_stopped'
              then case when metadata->>'stop_reason' = 'booked_in_practicehub' then 'already_booked' else 'safety_stop' end
              else metadata->>'kind' end as block_type,
         coalesce(metadata->>'stop_detail', metadata->>'reason') as detail
  from ev
  where event_type = 'meta_stl_stopped'
     or (event_type = 'meta_stl_escalation_due' and metadata->>'kind' in ('lead_incomplete', 'no_ai_call'))
  order by ghl_contact_id, id desc
),
intro_text as (
  select distinct on (ghl_contact_id) ghl_contact_id, metadata->>'consent_state' as consent_state
  from ev where event_type = 'meta_stl_sms_due' and metadata->>'sms_kind' = 'no_ai_call_intro'
  order by ghl_contact_id, id desc
),
next_call as (
  select distinct on (ghl_contact_id) ghl_contact_id, (metadata->>'due_at')::timestamptz as due_at,
         nullif(metadata->>'contact_attempt', '')::int as attempt, metadata->>'reason' as reason
  from ev where event_type = 'meta_stl_call_due' and status = 'received'
  order by ghl_contact_id, (metadata->>'due_at')::timestamptz asc
),
last_plan as (
  select distinct on (ghl_contact_id) ghl_contact_id, metadata->>'decision' as decision, occurred_at
  from ev where event_type = 'meta_stl_plan'
  order by ghl_contact_id, id desc
),
escalations as (
  select ghl_contact_id, count(*) as n,
         (array_agg(metadata->>'kind' order by id desc))[1] as last_kind,
         (array_agg(metadata->>'reason' order by id desc))[1] as last_reason,
         max(occurred_at) as last_at
  from ev where event_type = 'meta_stl_escalation_due'
  group by ghl_contact_id
),
agg as (
  select l.ghl_contact_id,
    (select count(*) from calls c where c.ghl_contact_id = l.ghl_contact_id) as calls_made,
    (select count(*) from calls c where c.ghl_contact_id = l.ghl_contact_id and c.outcome = 'answered') as calls_answered,
    (select count(*) from texts t where t.ghl_contact_id = l.ghl_contact_id) as texts_sent,
    (select count(*) from replies r where r.ghl_contact_id = l.ghl_contact_id) as replies_received,
    (select bool_or(c.call_disposition = 'appointment_booked') from calls c where c.ghl_contact_id = l.ghl_contact_id) as booked_by_ai,
    -- TASKS-6 + FIX-1 (24 Dec 2026, REVIEW-3 #1): only STOP / START decide the opt-out - the latest reply AMONG opt_out / opt_in.
    -- A STOP followed by START is no longer opted out; a STOP followed by any other text ("who is this?") STAYS opted out.
    -- "Not interested" (decline) counts only while it is the latest reply.
    (coalesce((select r.interpretation = 'opt_out' from replies r where r.ghl_contact_id = l.ghl_contact_id and r.interpretation in ('opt_out', 'opt_in')
                order by r.received_at desc, r.id desc limit 1), false)
     or coalesce((select r.interpretation = 'decline' from replies r where r.ghl_contact_id = l.ghl_contact_id
                order by r.received_at desc, r.id desc limit 1), false)) as opted_out,
    coalesce((select r.interpretation = 'opt_out' from replies r where r.ghl_contact_id = l.ghl_contact_id and r.interpretation in ('opt_out', 'opt_in')
      order by r.received_at desc, r.id desc limit 1), false) as stop_by_text,
    (select bool_or(r.interpretation = 'already_booked') from replies r where r.ghl_contact_id = l.ghl_contact_id) as says_booked,
    (select bool_or(r.interpretation = 'wants_info') from replies r where r.ghl_contact_id = l.ghl_contact_id) as asked_info_by_reply,
    (select bool_or(c.wants_details_by_text) from calls c where c.ghl_contact_id = l.ghl_contact_id) as asked_info_on_call,
    (select max(t.sent_at) from texts t where t.ghl_contact_id = l.ghl_contact_id and t.sms_kind = 'info_details') as info_text_sent_at,
    exists (select 1 from ev x where x.ghl_contact_id = l.ghl_contact_id and x.event_type = 'meta_stl_launch') as has_launch,
    (select max(x) from (
        select max(c.occurred_at) x from calls c where c.ghl_contact_id = l.ghl_contact_id
        union all select max(t.sent_at) from texts t where t.ghl_contact_id = l.ghl_contact_id
        union all select max(r.received_at) from replies r where r.ghl_contact_id = l.ghl_contact_id) z) as last_contact_at
  from leads l
),
-- ================= v3: plain-English columns (added at the end, nothing above is changed) =================
-- One enquiry = one cycle. A repeat form while we are already following up is not a new enquiry.
cyc as (
  select ghl_contact_id, metadata->>'cycle_ref' as cycle_ref, min(occurred_at) as started_at,
         row_number() over (partition by ghl_contact_id order by min(id)) as enquiry_no
  from ev
  where metadata->>'cycle_ref' is not null and event_type <> 'meta_stl_duplicate_submission'
  group by ghl_contact_id, metadata->>'cycle_ref'
),
evx as (
  select ev.*, coalesce(c.enquiry_no, f.enquiry_no, 1) as enquiry_no
  from ev
  left join cyc c on c.ghl_contact_id = ev.ghl_contact_id and c.cycle_ref = ev.metadata->>'cycle_ref'
  left join lateral (select max(c2.enquiry_no) as enquiry_no from cyc c2
                     where c2.ghl_contact_id = ev.ghl_contact_id and c2.started_at <= ev.occurred_at) f on true
),
-- Same wording as next_step above. If you change one, change the other.
dl(decision, label) as (values
  ('answered_wants_info', 'Answered – asked for the details, passed to staff'),
  ('answered_thinking_it_over', 'Answered – thinking it over, passed to staff'),
  ('answered_wrong_person', 'Answered – wrong person, passed to staff'),
  ('answered_not_interested', 'Answered – not interested'),
  ('sms1_and_retry', 'Missed – text sent, calling again'),
  ('failed_sms_and_retry', 'Call did not connect – text sent, calling again'),
  ('final_sms_and_escalate', 'Missed again – final text sent, passed to staff'),
  ('callback_scheduled', 'Lead asked for a callback – call booked'),
  ('callback_time_unclear', 'Callback asked, time unclear – passed to staff'),
  ('answered_complete', 'Answered – no more calls needed'),
  ('answered_analysis_missing', 'Answered – result unclear, passed to staff'),
  ('callback_on_final_call_task_by_mona', 'Wants another callback – staff task created'),
  ('technical_failure_no_retry', 'Number problem – passed to staff'),
  ('technical_failure', 'Call failed – passed to technical team'),
  ('launch_record_missing', 'Launch record missing – passed to technical team')
),
-- Every step for the lead, one line each, in plain words
tl_raw as (
  -- the enquiry itself
  select c.ghl_contact_id, c.enquiry_no, c.started_at as at, 0::bigint as sort_id, 'enquiry'::text as type,
         false as is_contact, null::boolean as picked_up,
         case when c.enquiry_no = 1 then 'New enquiry received from the Meta form'
              else 'Lead enquired again (enquiry ' || c.enquiry_no || ')' end as line,
         null::text as detail, null::text as then_text, null::bigint as interaction_id, null::text as task_id
  from cyc c
  union all
  select l.ghl_contact_id, 1, l.first_seen_at, 0, 'enquiry', false, null,
         'New enquiry received from the Meta form', null, null, null, null
  from leads l where not exists (select 1 from cyc c where c.ghl_contact_id = l.ghl_contact_id)
  union all
  -- calls
  select c.ghl_contact_id, x.enquiry_no, c.occurred_at, c.id, 'call', true, coalesce(c.outcome = 'answered', false),
         case when c.is_callback then 'Callback call' else 'Call' end || ' – ' ||
         case
           when c.outcome = 'answered' and c.call_disposition = 'appointment_booked' then 'picked up and booked an appointment'
           when c.outcome = 'answered' then 'picked up' || coalesce(case c.end_state
                  when 'callback_agreed' then ', asked to be called back'
                  when 'thinking_it_over' then ', wants to think it over'
                  when 'wants_info' then ', asked for the details'
                  when 'not_interested' then ', not interested'
                  when 'wrong_person' then ', wrong person' end, '')
           when c.outcome = 'unanswered' and c.note = 'voicemail_detected_in_transcript' then 'voicemail, no message left'
           when c.outcome = 'unanswered' and c.provider_reason = 'user_hangup' then 'no conversation, the line was cut straight away'
           when c.outcome = 'unanswered' then 'no answer'
           when c.outcome in ('failed', 'launch_failed') then 'did not connect'
           else coalesce(replace(c.outcome, '_', ' '), 'result not recorded')
         end,
         nullif(concat_ws(' ', nullif(c.call_summary, ''),
                case when c.callback_time_said is not null then 'Callback time they said: "' || c.callback_time_said || '".' end), ''),
         coalesce(dl.label, p.metadata->>'decision'),
         c.interaction_id, null
  from calls c
  join evx x on x.id = c.id
  left join ev p on p.event_type = 'meta_stl_plan' and p.ghl_contact_id = c.ghl_contact_id
                and p.source_event_id = 'plan:' || x.source_event_id
  left join dl on dl.decision = p.metadata->>'decision'
  union all
  -- texts we sent (or tried to send)
  select x.ghl_contact_id, x.enquiry_no, coalesce((x.metadata->'delivery'->>'at')::timestamptz, x.occurred_at), x.id, 'text',
         (x.status = 'processed' and x.metadata->'delivery'->>'status' = 'success'), null,
         case when x.status = 'processed' and x.metadata->'delivery'->>'status' = 'success'
              then 'Text sent – ' else 'Text could not be sent – ' end ||
         case x.metadata->>'sms_kind'
           when 'missed_first_call' then 'after the missed call'
           when 'call_failed' then 'after the call did not connect'
           when 'missed_final_call' then 'final text after the last missed call'
           when 'missed_callback' then 'after the missed callback'
           when 'reply_confirm' then 'confirming the time they asked for'
           when 'no_ai_call_intro' then 'intro text (not open to AI calls)'
           when 'info_details' then 'the details they asked for'
           when 'meta_m1_intro' then 'welcome text'                      -- TASKS-6
           when 'out_of_hours_ack' then 'out-of-hours reply'             -- TASKS-6
           else coalesce(replace(x.metadata->>'sms_kind', '_', ' '), 'text') end,
         x.metadata->'delivery'->>'text', null, null, null
  from evx x
  where x.event_type = 'meta_stl_sms_due' and x.status in ('processed', 'failed')
  union all
  -- texts the lead sent back
  select x.ghl_contact_id, x.enquiry_no, r.received_at, r.id, 'reply', false, null,
         'Lead replied by text – ' || case r.interpretation
           when 'opt_out' then 'asked us to stop'
           when 'decline' then 'not interested'
           when 'time' then 'gave a time to call'
           when 'asap' then 'asked to be called now'
           when 'already_booked' then 'says they are already booked'
           when 'wants_info' then 'asked for the details by text'
           when 'question' then 'asked a question'
           when 'other' then 'not clear'
           when 'opt_in' then 'asked to start texts again'               -- TASKS-6
           else coalesce(replace(r.interpretation, '_', ' '), 'not clear') end,
         r.body,
         case r.action
           when 'call_rescheduled_from_reply' then 'Call booked for the time they asked'
           when 'calls_cancelled_opt_out' then 'Calls and texts stopped'
           when 'calls_cancelled_declined' then 'Calls cancelled'
           when 'calls_cancelled_already_booked' then 'Calls cancelled – staff to check'
           when 'info_text_queued' then 'Details sent by text'
           when 'review_info_already_sent' then 'Details were already sent – passed to clinic staff'
           when 'review_call_cap_reached' then 'No more AI calls allowed – passed to clinic staff'
           when 'review_call_in_progress' then 'A call was in progress – passed to clinic staff'
           when 'review_no_lead_payload' then 'Passed to clinic staff to read'
           when 'staff_review' then 'Passed to clinic staff to read'
           when 'opted_back_in' then 'Texts switched back on'            -- TASKS-6
           else replace(r.action, '_', ' ') end,
         null, null
  from replies r join evx x on x.id = r.id
  union all
  -- passed to a person
  select x.ghl_contact_id, x.enquiry_no, x.occurred_at, x.id, 'escalation', false, null,
         case
           when x.status = 'processed' or (x.status = 'failed' and x.metadata->'escalation'->>'task_id' is not null)
             then case when x.metadata->>'kind' = 'technical' then 'Passed to the technical team' else 'Passed to clinic staff' end
           when x.status = 'failed' then 'Could not be passed to staff (system error)'
           else case when x.metadata->>'kind' = 'technical' then 'Being passed to the technical team now' else 'Being passed to clinic staff now' end
         end || ' – ' || case x.metadata->>'kind'
           when 'unreached' then 'could not reach the lead'
           when 'callback_unclear' then 'asked for a callback, time not clear'
           when 'technical' then 'call could not be placed'
           when 'reply_review' then 'lead replied by text, needs reading'
           when 'already_booked' then 'already has an appointment'
           when 'safety_stop' then 'stopped by the safety check'
           when 'no_ai_call' then 'not open to AI calls, please ring them'
           when 'lead_incomplete' then 'phone or details missing'
           when 'wants_info' then 'asked for the details'
           when 'thinking_it_over' then 'thinking it over'
           when 'wrong_person' then 'wrong person answered'
           when 'answered_unclear' then 'spoke to the lead, result not clear'   -- TASKS-6
           when 'opt_out_note' then 'asked us to stop – for the record'          -- TASKS-6
           else coalesce(replace(x.metadata->>'kind', '_', ' '), 'needs a person') end,
         nullif(concat_ws(' ', nullif(x.metadata->>'reason', ''),
                case when x.metadata->'escalation'->>'task_id' is not null and x.metadata->'escalation'->>'email_status' is distinct from 'success'
                     then 'The alert email was not sent.' end), ''),
         case when t.id is not null then 'Staff task ' || t.id || ' – ' || case t.status
                when 'open' then 'still open' when 'completed' then 'done' when 'cancelled' then 'cancelled'
                else replace(t.status, '_', ' ') end end,
         null, x.metadata->'escalation'->>'task_id'
  from evx x
  left join public.tasks t on t.id::text = x.metadata->'escalation'->>'task_id'
  where x.event_type = 'meta_stl_escalation_due' and x.status <> 'ignored'
  union all
  -- stopped before or between contacts
  select x.ghl_contact_id, x.enquiry_no, x.occurred_at, x.id, 'stopped', false, null,
         case when x.metadata->>'stop_reason' = 'booked_in_practicehub'
              then 'Contact stopped – they already have an appointment'
              else 'Contact stopped by the safety check' end,
         nullif(coalesce(x.metadata->>'stop_detail', x.metadata->>'reason'), ''), null, null, null
  from evx x where x.event_type = 'meta_stl_stopped'
  union all
  -- form sent again while we were already following up
  select x.ghl_contact_id, x.enquiry_no, x.occurred_at, x.id, 'form_again', false, null,
         'Lead sent the form again – already being followed up, nothing new started', null, null, null, null
  from evx x where x.event_type = 'meta_stl_duplicate_submission'
),
tl as (
  select r.*,
         case when r.is_contact then sum(r.is_contact::int) over (partition by r.ghl_contact_id, r.enquiry_no
                                                                order by r.at, r.sort_id rows unbounded preceding) end as contact_no,
         -- TASKS-6: Mona's call number within the enquiry (1st call, called again ...)
         case when r.type = 'call' then count(*) filter (where r.type = 'call') over (partition by r.ghl_contact_id, r.enquiry_no
                                                                order by r.at, r.sort_id rows unbounded preceding) end as call_no
  from tl_raw r
),
cur as (
  select l.ghl_contact_id,
         coalesce((select max(c.enquiry_no) from cyc c where c.ghl_contact_id = l.ghl_contact_id), 1) as enquiry_count,
         coalesce((select max(c.started_at) from cyc c where c.ghl_contact_id = l.ghl_contact_id), l.first_seen_at) as latest_enquiry_at
  from leads l
),
now_counts as (
  select cu.ghl_contact_id, cu.enquiry_count, cu.latest_enquiry_at,
         count(*) filter (where t.type = 'call')                    as calls,
         count(*) filter (where t.type = 'call' and t.picked_up)    as picked,
         count(*) filter (where t.type = 'text' and t.is_contact)   as texts,
         count(*) filter (where t.type = 'reply')                   as replies,
         (array_agg(t.detail order by t.at desc, t.sort_id desc) filter (where t.type = 'reply'))[1]      as last_reply,
         (array_agg(t.line order by t.at desc, t.sort_id desc) filter (where t.type = 'escalation'))[1]   as last_esc_line,
         (array_agg(t.then_text order by t.at desc, t.sort_id desc) filter (where t.type = 'escalation'))[1] as last_esc_task
  from cur cu
  left join tl t on t.ghl_contact_id = cu.ghl_contact_id and t.enquiry_no = cu.enquiry_count
  group by cu.ghl_contact_id, cu.enquiry_count, cu.latest_enquiry_at
),
base as (
select
  co.id                                                    as contact_id,
  l.ghl_contact_id,
  coalesce(nullif(concat_ws(' ', co.first_name, co.last_name), ''), fl.lead->>'lead_name') as patient_name,
  'Meta speed-to-lead'::text                               as source,
  'AUT-04'::text                                           as automation_ref,
  fl.lead->>'ghl_opportunity_id'                           as ghl_opportunity_id,
  coalesce(fl.lead->'mona_context'->>'customer_problem', fl.lead->>'lead_source') as enquired_about,
  l.test_mode,
  lc.cycle_ref                                             as current_cycle_ref,
  l.first_seen_at                                          as enquiry_received_at,

  -- Status shown on the page (one word-group per lead)
  case
    when a.opted_out then 'Do not contact'
    when a.booked_by_ai then 'Booked by AI'
    when nc.due_at is not null then 'In AI follow-up'
    when e.n > 0 and (lp.decision is null or lp.decision not in ('answered_complete'))
         and e.last_at >= coalesce(lp.occurred_at, e.last_at) then 'Needs a human call'
    when lp.decision in ('answered_complete', 'answered_not_interested') then 'Spoke to lead'
    else 'In AI follow-up'
  end                                                      as status,

  a.calls_made                                             as attempts,
  a.calls_answered,
  a.texts_sent,
  a.replies_received,
  a.last_contact_at,

  -- Last call
  lcall.occurred_at                                as last_call_at,
  case lcall.outcome
    when 'answered' then 'Answered'
    when 'unanswered' then case when lcall.note = 'voicemail_detected_in_transcript' then 'Voicemail (no message left)' else 'No answer' end
    when 'failed' then 'Did not connect'
    when 'launch_failed' then 'Did not connect'
    else lcall.outcome
  end                                                      as last_call_result,
  lcall.call_summary                               as last_call_summary,
  lcall.recording_reference                        as last_call_recording,
  lcall.interaction_id                             as last_call_interaction_id,

  -- What happens next
  coalesce(case lp.decision
    when 'answered_wants_info' then 'Answered – asked for the details, passed to staff'
    when 'answered_thinking_it_over' then 'Answered – thinking it over, passed to staff'
    when 'answered_wrong_person' then 'Answered – wrong person, passed to staff'
    when 'answered_not_interested' then 'Answered – not interested'
    when 'sms1_and_retry' then 'Missed – text sent, calling again'
    when 'failed_sms_and_retry' then 'Call did not connect – text sent, calling again'
    when 'final_sms_and_escalate' then 'Missed again – final text sent, passed to staff'
    when 'callback_scheduled' then 'Lead asked for a callback – call booked'
    when 'callback_time_unclear' then 'Callback asked, time unclear – passed to staff'
    when 'answered_complete' then 'Answered – no more calls needed'
    when 'answered_analysis_missing' then 'Answered – result unclear, passed to staff'
    when 'callback_on_final_call_task_by_mona' then 'Wants another callback – staff task created'
    when 'technical_failure_no_retry' then 'Number problem – passed to staff'
    when 'technical_failure' then 'Call failed – passed to technical team'
    when 'launch_record_missing' then 'Launch record missing – passed to technical team'
    else lp.decision
  end, case when nc.due_at is not null and nc.reason = 'lead_replied_with_time' then 'Lead replied asking for a call – call booked' end,
  case when gb.is_current and nc.due_at is null then case gb.block_type
    when 'no_ai_call' then 'Not open to AI calls – one text sent, staff to ring'
    when 'lead_incomplete' then 'Phone or details missing – staff to contact'
    when 'already_booked' then 'Already has an appointment – staff to check'
    when 'safety_stop' then 'Stopped by the safety check – staff to check'
  end end)                                                 as next_step,
  nc.due_at                                                as next_call_at,
  nc.attempt                                               as next_call_attempt,
  e.n                                                      as escalations,
  e.last_reason                                            as last_escalation_reason,
  lrep.body                                      as last_reply_text,
  lrep.received_at                               as last_reply_at,

  -- Full history inside the one record
  (select jsonb_agg(jsonb_build_object(
      'attempt', c.attempt, 'at', c.occurred_at, 'is_callback', c.is_callback,
      'why', case when c.is_callback then 'Callback the lead asked for' when c.attempt = 1 then 'New Meta enquiry' else 'Retry after missed call' end,
      'result', c.outcome, 'provider_reason', c.provider_reason, 'summary', c.call_summary,
      'callback_time_said', c.callback_time_said, 'end_state', c.end_state, 'asked_for_details_by_text', c.wants_details_by_text, 'interaction_id', c.interaction_id,
      'recording_reference', c.recording_reference, 'transcript_reference', c.transcript_reference) order by c.id)
   from calls c where c.ghl_contact_id = l.ghl_contact_id)                                  as call_history,
  (select jsonb_agg(jsonb_build_object('at', t.sent_at, 'kind', t.sms_kind, 'text', t.body) order by t.id)
   from texts t where t.ghl_contact_id = l.ghl_contact_id)                                  as text_history,
  (select jsonb_agg(jsonb_build_object('at', r.received_at, 'text', r.body, 'understood_as', r.interpretation, 'action', r.action, 'read_by', r.reader) order by r.id)
   from replies r where r.ghl_contact_id = l.ghl_contact_id)                                as reply_history,

  -- ---- v2: new columns (always added at the end) ----
  -- The finer reason behind the status badge
  case
    when a.stop_by_text then 'Asked us to stop'
    when a.opted_out then 'Not interested (by text)'
    when a.booked_by_ai then 'Booked by Mona'
    when nc.due_at is not null then case when nc.reason = 'lead_replied_with_time' then 'Call booked for the time the lead asked for' else 'Next call booked' end
    when a.says_booked then 'Says they are already booked – staff to check'
    when gb.is_current and gb.block_type = 'already_booked' then 'Not called – already has an appointment'
    when gb.is_current and gb.block_type = 'safety_stop' then 'Not called – stopped by the safety check'
    when gb.is_current and gb.block_type = 'lead_incomplete' then 'Not called – phone or details missing'
    when gb.is_current and gb.block_type = 'no_ai_call' then 'Text only – not open to AI calls, staff to ring'
    when lp.decision = 'answered_wants_info' then 'Asked for the details – staff to follow up'
    when lp.decision = 'answered_thinking_it_over' then 'Thinking it over – staff to follow up'
    when lp.decision = 'answered_wrong_person' then 'Wrong person answered – staff to check'
    when lp.decision = 'answered_not_interested' then 'Not interested (on the call)'
  end                                                      as status_detail,
  -- How this lead is being handled: ai_call / text_only / not_called_already_booked / not_called_safety_stop / not_called_incomplete
  case when gb.is_current then case gb.block_type when 'no_ai_call' then 'text_only' when 'lead_incomplete' then 'not_called_incomplete'
         when 'already_booked' then 'not_called_already_booked' else 'not_called_safety_stop' end
       else 'ai_call' end                                  as contact_route,
  case when gb.is_current then gb.detail end               as not_called_reason,
  -- The "open to AI calls" answer: yes / no / missing
  coalesce(it.consent_state, case when a.has_launch then 'yes' end) as consent_state,
  lcall.end_state                                          as last_call_end_state,
  (coalesce(a.asked_info_on_call, false) or coalesce(a.asked_info_by_reply, false)) as asked_for_details_by_text,
  a.info_text_sent_at,
  lrep.interpretation                                      as last_reply_understood_as,
  lrep.reader                                              as last_reply_read_by
from leads l
join agg a on a.ghl_contact_id = l.ghl_contact_id
left join public.contacts co on co.ghl_contact_id = l.ghl_contact_id
left join first_launch fl on fl.ghl_contact_id = l.ghl_contact_id
left join latest_cycle lc on lc.ghl_contact_id = l.ghl_contact_id
left join next_call nc on nc.ghl_contact_id = l.ghl_contact_id
left join last_plan lp on lp.ghl_contact_id = l.ghl_contact_id
left join escalations e on e.ghl_contact_id = l.ghl_contact_id
left join lateral (select c.* from calls c where c.ghl_contact_id = l.ghl_contact_id order by c.id desc limit 1) lcall on true
left join lateral (select r.* from replies r where r.ghl_contact_id = l.ghl_contact_id order by r.id desc limit 1) lrep on true
left join intro_text it on it.ghl_contact_id = l.ghl_contact_id
-- a "not called" reason only counts while it is newer than the last call Mona made to this lead
left join lateral (select g.block_type, g.detail, (g.occurred_at > coalesce(lcall.occurred_at, '-infinity'::timestamptz)) as is_current
                   from gate_block g where g.ghl_contact_id = l.ghl_contact_id) gb on true
)
select b.*,
  -- ---- v3: new columns (always added at the end) ----
  n.enquiry_count::int                                     as enquiry_count,
  n.latest_enquiry_at,
  -- One sentence: what is happening with this lead right now
  b.status || coalesce(' – ' || case
      when b.status = 'In AI follow-up' and b.next_call_at is not null then
        case when b.next_call_at <= now() then 'next call due now'
             else 'next call ' || to_char(b.next_call_at at time zone 'Europe/London', 'Dy FMDD Mon, HH24:MI') end
      when b.status = 'Booked by AI' then 'Mona booked an appointment on the call'
      else coalesce(b.status_detail, b.next_step, b.last_escalation_reason) end, '') as whats_happening,
  case when n.calls + n.texts > 0 then 'Yes' else 'No' end as contacted,
  (n.calls + n.texts)::int                                 as contact_count,
  case when n.calls + n.texts = 0 then 'Not contacted yet'
       else concat_ws(' and ',
              case when n.calls > 0 then n.calls || case when n.calls = 1 then ' call' else ' calls' end end,
              case when n.texts > 0 then n.texts || case when n.texts = 1 then ' text' else ' texts' end end)
            || case when n.enquiry_count > 1 then ' since their latest enquiry' else '' end
  end                                                      as contact_summary,
  case when n.calls = 0 then 'Not called'
       when n.picked > 0 then 'Yes – picked up ' || n.picked || ' of ' || n.calls || case when n.calls = 1 then ' call' else ' calls' end
       else 'No – ' || n.calls || case when n.calls = 1 then ' call' else ' calls' end || ', none picked up'
  end                                                      as picked_up,
  case when n.replies = 0 then 'No reply'
       else 'Yes – ' || n.replies || case when n.replies = 1 then ' reply' else ' replies' end
            || coalesce('. Last one: "' || left(n.last_reply, 160) || '"', '')
  end                                                      as replied,
  case when n.last_esc_line is null then 'Not passed to anyone'
       else n.last_esc_line || coalesce(' (' || n.last_esc_task || ')', '')
  end                                                      as escalated_to,
  -- Every step in order. Each item: enquiry_no, contact_no, at, when_uk, type, line, detail, then, interaction_id, task_id, ended, talk_time
  (select jsonb_agg(jsonb_build_object(
      'enquiry_no', t.enquiry_no, 'contact_no', t.contact_no, 'at', t.at,
      'when_uk', to_char(t.at at time zone 'Europe/London', 'Dy FMDD Mon, HH24:MI'),
      'type', t.type,
      'line', case when t.contact_no is not null then 'Contact ' || t.contact_no || ' · ' || t.line else t.line end,
      'detail', t.detail, 'then', t.then_text, 'interaction_id', t.interaction_id, 'task_id', t.task_id,
      -- v4: calls only. How the call ended, and how long the line was open.
      'ended', case when t.type = 'call' then case ce.metadata->>'disconnection_reason'
          when 'user_hangup' then 'They ended the call'
          when 'agent_hangup' then 'Mona ended the call'
          when 'dial_no_answer' then 'It rang out, nobody picked up'
          when 'dial_busy' then 'The line was busy'
          when 'dial_failed' then 'The call could not connect'
          when 'voicemail_reached' then 'It went to voicemail'
          when 'machine_detected' then 'An answering machine picked up'
          when 'inactivity' then 'The line went quiet and the call ended'
          when 'max_duration_reached' then 'The call reached its time limit'
          when 'call_transfer' then 'The call was transferred'
          when 'user_declined' then 'They declined the call'
          when 'invalid_destination' then 'The phone number is not valid'
          else case when ce.metadata->>'disconnection_reason' like 'error%' then 'A system error ended the call'
                    else nullif(replace(coalesce(ce.metadata->>'disconnection_reason', ''), '_', ' '), '') end
        end end,
      'talk_time', case when t.type = 'call' and ce.metadata->>'duration_ms' ~ '^[0-9]+$' and (ce.metadata->>'duration_ms')::bigint >= 1000 then
          case when (ce.metadata->>'duration_ms')::bigint < 60000
               then round((ce.metadata->>'duration_ms')::numeric / 1000) || ' seconds'
               else ((ce.metadata->>'duration_ms')::bigint / 60000) || ' min ' || (((ce.metadata->>'duration_ms')::bigint % 60000) / 1000) || ' sec' end
        end)
      -- ---- TASKS-6 (24 Dec 2026): keys added for the journey BY DAY (nothing above changed) ----
      -- step = the step in plain words; kind = form / text / call / reply / handoff / stop;
      -- day_key / day_uk / clock_uk = UK day and clock time; call_no = Mona's call number within the enquiry.
      || jsonb_build_object(
      'kind', case t.type when 'enquiry' then 'form' when 'form_again' then 'form' when 'text' then 'text' when 'call' then 'call'
                          when 'reply' then 'reply' when 'escalation' then 'handoff' when 'stopped' then 'stop' else t.type end,
      'step', case t.type
          when 'enquiry' then case when t.enquiry_no = 1 then 'Form sent in' else 'Form sent in again (enquiry ' || t.enquiry_no || ')' end
          when 'form_again' then 'Form sent in again – already being followed up'
          when 'text' then case when not t.is_contact then 'Text could not be sent'
              else case se.metadata->>'sms_kind'
                when 'meta_m1_intro' then 'Welcome text sent'
                when 'missed_first_call' then 'Missed-call text sent'
                when 'missed_final_call' then 'Final text sent'
                when 'missed_callback' then 'Missed-callback text sent'
                when 'call_failed' then 'Text sent – the call did not connect'
                when 'reply_confirm' then 'Call time confirmed by text'
                when 'no_ai_call_intro' then 'Intro text sent (not open to AI calls)'
                when 'info_details' then 'Details sent by text'
                when 'out_of_hours_ack' then 'Out-of-hours text sent'
                else 'Text sent' end end
          when 'call' then
            case when (ce.metadata->>'is_callback') = 'true' then 'Mona called back' when t.call_no > 1 then 'Mona called again' else 'Mona called' end
            || ' – ' || case
              when ce.metadata->>'outcome' = 'answered' and ci.outcome = 'appointment_booked' then 'booked an appointment'
              when ce.metadata->>'outcome' = 'answered' then 'spoke' || coalesce(' ' || case
                    when ce.metadata->>'duration_ms' ~ '^[0-9]+$' and (ce.metadata->>'duration_ms')::bigint >= 1000 then
                      case when (ce.metadata->>'duration_ms')::bigint < 60000 then round((ce.metadata->>'duration_ms')::numeric / 1000) || 's'
                           else ((ce.metadata->>'duration_ms')::bigint / 60000) || 'm ' || (((ce.metadata->>'duration_ms')::bigint % 60000) / 1000) || 's' end end, '')
              when ce.metadata->>'outcome' = 'unanswered' and ce.metadata->>'classification_note' = 'voicemail_detected_in_transcript' then 'went to voicemail'
              when ce.metadata->>'outcome' = 'unanswered' and ce.metadata->>'disconnection_reason' = 'dial_busy' then 'line busy'
              when ce.metadata->>'outcome' = 'unanswered' and ce.metadata->>'disconnection_reason' = 'user_hangup' then 'line cut straight away'
              when ce.metadata->>'outcome' = 'unanswered' then 'no answer'
              when ce.metadata->>'outcome' in ('failed', 'launch_failed') then 'did not connect'
              else coalesce(replace(ce.metadata->>'outcome', '_', ' '), 'result not recorded') end
          when 'reply' then 'Patient replied'
          when 'escalation' then case when se.metadata->>'kind' = 'technical' then 'Handed to the technical team' else 'Handed to the team' end
                                 || coalesce(' – task #' || t.task_id, '')
          when 'stopped' then case when se.metadata->>'stop_reason' = 'booked_in_practicehub' then 'Not called – already has an appointment'
                                   else 'Not called – stopped by the safety check' end
          else t.line end,
      'answered', case when t.type = 'call' then coalesce(t.picked_up, false) end,
      'call_no', t.call_no,
      'day_key', to_char(t.at at time zone 'Europe/London', 'YYYY-MM-DD'),
      'day_uk', to_char(t.at at time zone 'Europe/London', 'Dy FMDD Mon'),
      'clock_uk', to_char(t.at at time zone 'Europe/London', 'HH24:MI'))
      order by t.enquiry_no, t.at, t.sort_id)
   from tl t left join ev ce on t.type = 'call' and ce.id = t.sort_id
             left join ev se on t.type in ('text', 'escalation', 'stopped') and se.id = t.sort_id      -- TASKS-6
             left join public.interactions ci on t.type = 'call' and ci.id = t.interaction_id         -- TASKS-6
   where t.ghl_contact_id = b.ghl_contact_id)               as timeline,
  -- ---- TASKS-6 v5 (24 Dec 2026): new columns, added at the end (nothing above is removed). All for the latest enquiry. ----
  q.campaign                                               as meta_campaign,
  q.form_name,
  q.ad_name,
  q.adset_name,
  -- form answers (never the phone number or the e-mail address)
  q.lead_goal,
  q.lead_duration,
  q.lead_impact,
  q.how_soon,
  q.contact_preference,
  q.enquiry_notes,
  q.came_in_at,
  q.first_call_at,
  q.seconds_to_first_call,
  q.called_within_5_min,
  q.came_in_out_of_hours,
  coalesce(tk.open_task_ids, '{}'::bigint[])               as open_task_ids,
  coalesce(tk.open_task_count, 0)::int                     as open_task_count,
  coalesce(tk.linked_task_count, 0)::int                   as linked_task_count,
  -- booked from ANY channel (phone, chat, Mona, reception in PracticeHub) after the latest enquiry came in
  q.booked_appointment_id,
  q.booked_at,
  q.booked_for,
  q.booked_via,
  q.attended_first_visit,
  coalesce(b.status_detail = 'Asked us to stop', false)   as asked_us_to_stop,
  public.fn_tasks6_is_test_identity(b.contact_id::bigint, co6.practicehub_patient_id::text, coalesce(q.campaign, fl6.meta_campaign),
                                    b.patient_name, b.test_mode) as is_test_lead,
  -- the four groups on the Meta Ads leads page
  case when q.booked_appointment_id is not null or b.status = 'Booked by AI' then 'booked'
       when b.status = 'Needs a human call' or coalesce(tk.open_task_count, 0) > 0 then 'needs_action'
       when b.status = 'In AI follow-up' then 'follow_up'
       else 'closed' end                                   as page_group
from base b
join now_counts n on n.ghl_contact_id = b.ghl_contact_id
-- TASKS-6 joins
left join public.dashboard_meta_stl_enquiries q on q.ghl_contact_id = b.ghl_contact_id and q.enquiry_no = n.enquiry_count
left join lateral (select x.practicehub_patient_id from public.contacts x where x.id = b.contact_id) co6 on true
left join lateral (select y.metadata->'lead'->>'meta_campaign' as meta_campaign from public.integration_events y
                   where y.source_system = 'fm_meta_stl' and y.metadata->>'ghl_contact_id' = b.ghl_contact_id
                     and jsonb_typeof(y.metadata->'lead') = 'object' order by y.id limit 1) fl6 on true
left join lateral (
  select array_agg(t.id::bigint order by t.id) filter (where t.status = 'open') as open_task_ids,
         count(*) filter (where t.status = 'open')                             as open_task_count,
         count(*)                                                               as linked_task_count
  from public.tasks t
  where t.id::text in (select x.metadata->'escalation'->>'task_id' from public.integration_events x
                       where x.source_system = 'fm_meta_stl' and x.event_type = 'meta_stl_escalation_due'
                         and x.metadata->>'ghl_contact_id' = b.ghl_contact_id and x.metadata->'escalation'->>'task_id' is not null)
     or t.correlation_id in (select x.metadata->>'cycle_ref' from public.integration_events x
                             where x.source_system = 'fm_meta_stl' and x.metadata->>'ghl_contact_id' = b.ghl_contact_id
                               and x.metadata->>'cycle_ref' is not null)) tk on true;
  $v5$;

  -- fn_meta_stl_leads(): the version 5 columns, same gate as the page (24 Dec 2026 FIX-1: owner, or the page ticked for the login)
  execute $f$
  create or replace function public.fn_meta_stl_leads()
  returns setof public.dashboard_meta_stl_leads
  language sql stable security definer set search_path = public as $b$
    select v.*
    from public.dashboard_meta_stl_leads v
    where auth.uid() is not null and public.fn_tasks6_can_read();
  $b$ $f$;

  -- ---------------------------------------------------------------- functions for the page
  execute 'drop view if exists public.dashboard_meta_ads_performance';
  execute 'drop function if exists public.fn_meta_ads_performance()';
  execute 'drop function if exists public.fn_meta_lead_calls(text)';
  execute 'drop function if exists public.fn_meta_stl_enquiries()';

  execute $f$
  create function public.fn_meta_stl_enquiries()
  returns setof public.dashboard_meta_stl_enquiries
  language sql stable security definer set search_path = public, pg_temp as $b$
    select q.* from public.dashboard_meta_stl_enquiries q where public.fn_tasks6_can_read()
    order by q.came_in_at, q.ghl_contact_id, q.enquiry_no $b$ $f$;

  execute $f$
  create function public.fn_meta_lead_calls(p_ghl_contact_id text)
  returns table (interaction_id bigint, call_event_id bigint, cycle_ref text, enquiry_no int, call_no int, called_at timestamptz,
                 answered boolean, talk_seconds int, summary text, transcript_turns jsonb, recording_url text,
                 recording_expires_at timestamptz, recording_state text)
  language sql stable security definer set search_path = public, pg_temp as $b$
    with c as (
      select e.id, e.occurred_at, e.metadata, e.metadata->>'cycle_ref' as cycle_ref
      from public.integration_events e
      where public.fn_tasks6_can_read()
        and e.source_system = 'fm_meta_stl' and e.event_type = 'meta_stl_call_result'
        and e.metadata->>'ghl_contact_id' = p_ghl_contact_id)
    select i.id::bigint, c.id::bigint, c.cycle_ref, q.enquiry_no,
           (row_number() over (partition by c.cycle_ref order by c.occurred_at, c.id))::int,
           c.occurred_at,
           coalesce(c.metadata->>'outcome' = 'answered', false),
           case when c.metadata->>'duration_ms' ~ '^[0-9]+$' then round((c.metadata->>'duration_ms')::numeric / 1000)::int end,
           nullif(btrim(coalesce(c.metadata->>'call_summary', '')), ''),
           case when jsonb_typeof(i.metadata->'transcript_turns') = 'array' and jsonb_array_length(i.metadata->'transcript_turns') > 0
                then i.metadata->'transcript_turns' end,
           case when i.metadata->>'recording_url' ~ '^https://'
                 and coalesce(public.fn_tasks6_ts(i.metadata->>'recording_url_expires_at') > now(), true)
                then i.metadata->>'recording_url' end,
           public.fn_tasks6_ts(i.metadata->>'recording_url_expires_at'),
           case when i.metadata->>'recording_url' ~ '^https://'
                 and coalesce(public.fn_tasks6_ts(i.metadata->>'recording_url_expires_at') > now(), true) then 'available'
                when nullif(i.metadata->>'recording_url', '') is not null or nullif(i.recording_reference, '') is not null then 'expired'
                else 'none' end
    from c
    left join lateral (select x.* from public.interactions x
                       where x.provider = 'retell' and x.provider_interaction_id = c.metadata->>'call_id'
                       order by x.id limit 1) i on true
    left join public.dashboard_meta_stl_enquiries q on q.ghl_contact_id = p_ghl_contact_id and q.cycle_ref = c.cycle_ref
    order by c.occurred_at, c.id $b$ $f$;

  execute $f$
  create function public.fn_meta_ads_performance()
  returns table (month date, campaign text, form_name text, ad_name text, leads int, people int, called int,
                 called_within_5_min int, came_in_out_of_hours int, picked_up int, booked int, attended int)
  language sql stable security definer set search_path = public, pg_temp as $b$
    select q.month_uk, q.campaign, q.form_name, q.ad_name,
           count(*)::int, count(distinct q.ghl_contact_id)::int,
           count(q.first_call_at)::int,
           (count(*) filter (where q.called_within_5_min and not coalesce(q.came_in_out_of_hours, false)))::int,  -- FIX-1 (REVIEW-3 #7): clinic hours
           (count(*) filter (where q.came_in_out_of_hours))::int,
           (count(*) filter (where q.picked_up > 0))::int,
           count(q.booked_appointment_id)::int,
           (count(*) filter (where q.attended_first_visit))::int
    from public.dashboard_meta_stl_enquiries q
    where public.fn_tasks6_can_read() and not q.is_test
    group by q.month_uk, q.campaign, q.form_name, q.ad_name
    order by q.month_uk desc, count(*) desc, q.campaign, q.form_name, q.ad_name $b$ $f$;

  execute $f$
  create view public.dashboard_meta_ads_performance with (security_invoker = true) as
    select * from public.fn_meta_ads_performance() $f$;

  -- ---------------------------------------------------------------- grants
  execute 'revoke all on public.dashboard_meta_stl_enquiries from public, anon, authenticated';
  -- 24 Dec 2026 FIX-1 (TASKS-6b): ticks in user_page_access now open the Meta leads, so ordinary logins may only READ them (the
  -- dashboard reads its own ticks); every change goes through the owner's admin-users function (service role). anon: nothing.
  execute 'revoke insert, update, delete, truncate, references, trigger on public.user_page_access from public, anon, authenticated';
  execute 'revoke select on public.user_page_access from anon';
  execute 'grant execute on function public.fn_is_test_identity(bigint, text, text, text, text) to authenticated, service_role';
  execute 'revoke all on function public.fn_is_test_identity(bigint, text, text, text, text) from public, anon';
  execute 'revoke all on public.dashboard_meta_ads_performance from public, anon';
  execute 'grant select on public.dashboard_meta_ads_performance to authenticated';
  foreach v_obj in array array['public.fn_meta_stl_enquiries()', 'public.fn_meta_lead_calls(text)', 'public.fn_meta_ads_performance()',
                               'public.fn_tasks6_can_read()'] loop
    execute format('revoke all on function %s from public, anon', v_obj);
    execute format('grant execute on function %s to authenticated', v_obj);
  end loop;
  execute 'revoke all on function public.fn_meta_stl_leads() from public';
  execute 'revoke all on function public.fn_meta_stl_leads() from anon';
  execute 'grant execute on function public.fn_meta_stl_leads() to authenticated';

  -- ---------------------------------------------------------------- self-test (any failure -> exception -> nothing saved)
  -- (a) one row per lead, every lead with events is there
  select count(distinct e.metadata->>'ghl_contact_id') into v_m from public.integration_events e
   where e.source_system = 'fm_meta_stl' and e.metadata->>'ghl_contact_id' is not null;
  select count(distinct ghl_contact_id) into v_n from public.dashboard_meta_stl_leads;
  if v_n <> v_m then raise exception 'TASKS6_STOPPED: self-test - % leads in the view, % in the events', v_n, v_m; end if;
  -- (b) one row per enquiry, numbered 1..n per lead, the same count as the lead view
  select count(*), count(distinct (ghl_contact_id, enquiry_no)) into v_n, v_m from public.dashboard_meta_stl_enquiries;
  if v_n <> v_m then raise exception 'TASKS6_STOPPED: self-test - % enquiry rows but % distinct enquiries', v_n, v_m; end if;
  select count(distinct (e.metadata->>'ghl_contact_id', e.metadata->>'cycle_ref')) into v_m from public.integration_events e
   where e.source_system = 'fm_meta_stl' and e.metadata->>'ghl_contact_id' is not null and e.metadata->>'cycle_ref' is not null
     and e.event_type <> 'meta_stl_duplicate_submission';
  if v_n <> v_m then raise exception 'TASKS6_STOPPED: self-test - % enquiry rows, the events hold % enquiries', v_n, v_m; end if;
  select count(*) into v_n from public.dashboard_meta_stl_leads l
   where l.enquiry_count > 0 and exists (select 1 from public.dashboard_meta_stl_enquiries q where q.ghl_contact_id = l.ghl_contact_id)
     and l.enquiry_count <> (select max(q.enquiry_no) from public.dashboard_meta_stl_enquiries q where q.ghl_contact_id = l.ghl_contact_id);
  if v_n > 0 then raise exception 'TASKS6_STOPPED: self-test - % lead(s) whose enquiry count differs from the enquiry view', v_n; end if;
  -- (c) every lead in exactly one of the 4 groups
  select count(*) into v_n from public.dashboard_meta_stl_leads where page_group is null or page_group not in ('needs_action', 'follow_up', 'booked', 'closed');
  if v_n > 0 then raise exception 'TASKS6_STOPPED: self-test - % lead(s) without a page group', v_n; end if;
  -- (d) STOP / START rule (FIX-1, REVIEW-3 #1): "Do not contact" only when the latest STOP / START was a STOP, or the latest reply
  --     was "not interested"; (d2) a lead whose latest STOP / START is a STOP is ALWAYS "Do not contact" (a later "who is this?"
  --     never undoes a STOP)
  select count(*) into v_n from public.dashboard_meta_stl_leads l
   where l.status = 'Do not contact'
     and coalesce((select e.metadata->>'interpretation' from public.integration_events e
                    where e.source_system = 'fm_meta_stl' and e.event_type = 'meta_stl_reply' and e.metadata->>'ghl_contact_id' = l.ghl_contact_id
                      and e.metadata->>'interpretation' in ('opt_out', 'opt_in')
                    order by coalesce(public.fn_tasks6_ts(e.metadata->>'received_at'), e.occurred_at) desc, e.id desc limit 1), '') <> 'opt_out'
     and coalesce((select e.metadata->>'interpretation' from public.integration_events e
                    where e.source_system = 'fm_meta_stl' and e.event_type = 'meta_stl_reply' and e.metadata->>'ghl_contact_id' = l.ghl_contact_id
                    order by coalesce(public.fn_tasks6_ts(e.metadata->>'received_at'), e.occurred_at) desc, e.id desc limit 1), '') <> 'decline';
  if v_n > 0 then raise exception 'TASKS6_STOPPED: self-test - % lead(s) Do not contact without a standing STOP / not interested', v_n; end if;
  select count(*) into v_n from public.dashboard_meta_stl_leads l
   where l.status <> 'Do not contact'
     and coalesce((select e.metadata->>'interpretation' from public.integration_events e
                    where e.source_system = 'fm_meta_stl' and e.event_type = 'meta_stl_reply' and e.metadata->>'ghl_contact_id' = l.ghl_contact_id
                      and e.metadata->>'interpretation' in ('opt_out', 'opt_in')
                    order by coalesce(public.fn_tasks6_ts(e.metadata->>'received_at'), e.occurred_at) desc, e.id desc limit 1), '') = 'opt_out';
  if v_n > 0 then raise exception 'TASKS6_STOPPED: self-test - % lead(s) whose STOP stands are not Do not contact', v_n; end if;
  -- (d3) the one test list: contact 151 / PracticeHub 5123 is a test identity, a made-up real person is not
  if not (public.fn_is_test_identity(151, null, null, null, null) and public.fn_is_test_identity(117, null, null, null, null)
          and public.fn_is_test_identity(null, '5099', null, null, null) and public.fn_is_test_identity(null, 'ph-patient:5099', null, null, null)
          and public.fn_is_test_identity(null, null, null, '  Zz   Test lead', null) and public.fn_is_test_identity(null, null, null, null, 'Test campaign')
          and public.fn_tasks6_is_test_identity(151, null, null, null, false) and public.fn_tasks6_is_test_identity(null, null, null, null, true)
          and not public.fn_is_test_identity(-1, '-1', 'no-such-ghl', 'Ann Example', 'Back pain'))
     or (to_regprocedure('public.fn_is_test_contact(bigint,text,text,text)') is not null
         and not (public.fn_is_test_contact(151, null, null) and public.fn_is_test_contact(null, 'ph-patient:5099', null)
                  and not public.fn_is_test_contact(-1, null, 'Ann Example'))) then
    raise exception 'TASKS6_STOPPED: self-test - the shared test list / rule does not answer as expected';
  end if;
  select count(*) into v_n from public.fn_test_identity_list() l where l.kind = 'contact_id' and l.value = '151';
  if v_n <> 1 then raise exception 'TASKS6_STOPPED: self-test - contact 151 is not on the shared test list'; end if;
  -- (e) test leads are not in the ads numbers
  select coalesce(sum(leads), 0) into v_n from public.fn_meta_ads_performance();
  select count(*) into v_m from public.dashboard_meta_stl_enquiries where not is_test;
  if v_n <> v_m then raise exception 'TASKS6_STOPPED: self-test - ads performance counts % leads, % real enquiries', v_n, v_m; end if;
  -- (f) no phone / e-mail column in what the page reads
  select string_agg(table_name || '.' || column_name, ', ') into v_missing from information_schema.columns
   where table_schema = 'public' and table_name in ('dashboard_meta_stl_enquiries', 'dashboard_meta_ads_performance')
     and (column_name like '%phone%' or column_name like '%email%' or column_name like '%e_mail%');
  if v_missing is not null then raise exception 'TASKS6_STOPPED: self-test - phone / e-mail column(s) %', v_missing; end if;
  -- (g) every journey step has plain words and a UK day
  select count(*) into v_n from public.dashboard_meta_stl_leads l cross join lateral jsonb_array_elements(coalesce(l.timeline, '[]'::jsonb)) t(x)
   where coalesce(x->>'step', '') = '' or coalesce(x->>'day_key', '') = '' or coalesce(x->>'clock_uk', '') = '';
  if v_n > 0 then raise exception 'TASKS6_STOPPED: self-test - % journey step(s) without words / day / time', v_n; end if;
  -- (h) the gate: a login that is not the owner and has no 'meta-leads' tick gets nothing; the owner login gets the rows
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000ff', true);
  perform set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000ff","role":"authenticated"}', true);
  if public.fn_tasks6_can_read() or exists (select 1 from public.fn_meta_stl_enquiries()) or exists (select 1 from public.fn_meta_stl_leads())
     or exists (select 1 from public.fn_meta_ads_performance())
     or exists (select 1 from public.fn_meta_lead_calls((select min(ghl_contact_id) from public.dashboard_meta_stl_enquiries))) then
    raise exception 'TASKS6_STOPPED: self-test - a login without the Meta Ads leads page could read Meta leads';
  end if;
  select au.user_id into v_owner_uid from public.admin_users au where au.active and au.role = 'owner' order by au.user_id limit 1;
  if v_owner_uid is not null then
    perform set_config('request.jwt.claim.sub', v_owner_uid::text, true);
    perform set_config('request.jwt.claims', json_build_object('sub', v_owner_uid, 'role', 'authenticated')::text, true);
    select count(*) into v_n from public.fn_meta_stl_enquiries();
    select count(*) into v_m from public.dashboard_meta_stl_enquiries;
    if not public.fn_tasks6_can_read() or v_n <> v_m then
      raise exception 'TASKS6_STOPPED: self-test - the owner login read % of % enquiries', v_n, v_m;
    end if;
    select count(*) into v_n from public.fn_meta_stl_leads();
    select count(*) into v_m from public.dashboard_meta_stl_leads;
    if v_n <> v_m then raise exception 'TASKS6_STOPPED: self-test - the owner login read % of % leads', v_n, v_m; end if;
  end if;
  perform set_config('request.jwt.claim.sub', coalesce(v_sub, ''), true);
  perform set_config('request.jwt.claims', coalesce(v_claims, ''), true);

  -- ---------------------------------------------------------------- labels (the name-clash guard above reads them)
  execute 'comment on function public.fn_test_identity_list() is ''TASKS-6 FIX-1 (24 Dec 2026): THE shared test list (TASKS3_2 list + contact 151 / PracticeHub 5123); internal, not granted''';
  execute 'comment on function public.fn_is_test_identity(bigint, text, text, text, text) is ''TASKS-6 FIX-1 (24 Dec 2026): THE test rule - reads fn_test_identity_list()''';
  execute 'comment on function public.fn_tasks6_ts(text) is ''TASKS-6 (24 Dec 2026): text -> timestamptz, NULL when unreadable''';
  execute 'comment on function public.fn_tasks6_pick(jsonb, text[]) is ''TASKS-6 (24 Dec 2026): first filled value of the keys in the objects (form / ad / ad set)''';
  execute 'comment on function public.fn_tasks6_can_read() is ''TASKS-6 (24 Dec 2026, gate FIX-1): owner login, or an active login with the meta-leads page ticked (or no login: SQL editor / service role) may read Meta leads''';
  execute 'comment on function public.fn_tasks6_is_test_identity(bigint, text, text, text, boolean) is ''TASKS-6 (24 Dec 2026): shared test-lead rule = test_mode or fn_is_test_identity (the ONE list, FIX-1)''';
  execute 'comment on function public.fn_meta_stl_enquiries() is ''TASKS-6 (24 Dec 2026): Meta enquiries (one row per form) for the owner and logins with the meta-leads page''';
  execute 'comment on function public.fn_meta_lead_calls(text) is ''TASKS-6 (24 Dec 2026): a Meta lead''''s calls with transcript + recording link (owner + logins with the meta-leads page)''';
  execute 'comment on function public.fn_meta_ads_performance() is ''TASKS-6 (24 Dec 2026): Meta ads performance per month / campaign / form / ad, test leads left out (owner + logins with the meta-leads page)''';
  execute 'comment on view public.dashboard_meta_stl_enquiries is ''TASKS-6 (24 Dec 2026): one row per Meta enquiry (form): came in, form / ad, form answers without phone / e-mail, first call, booked from any channel''';
  execute 'comment on view public.dashboard_meta_ads_performance is ''TASKS-6 (24 Dec 2026): Meta ads performance per month / campaign / form / ad; test leads left out''';
  execute format('comment on view public.dashboard_meta_stl_leads is %L',
    'TASKS-6 version 5 (24 Dec 2026): one row per Meta speed-to-lead lead (AUT-04, Mona). The dashboard prints whats_happening, contacted, contact_summary, picked_up, replied, escalated_to and timeline (now with step / day_uk / clock_uk) exactly as written here; latest reply decides Do not contact; page_group = needs_action / follow_up / booked / closed. Read-only. Self-test passed '
    || to_char(now() at time zone 'utc', 'YYYY-MM-DD HH24:MI') || ' UTC');
  begin execute 'notify pgrst, ''reload schema'''; exception when others then null; end;
end $tasks6$;

-- Single-row check (run as the SQL editor: no login). Expected on 24 Dec 2026 (only the Omnivoice test lead exists):
--   t | t | t | f | t | 1 | 0 | 1 | 9 | 4 | 4 | 6 | 5 | Needs a human call | needs_action | 4 | 0
--   (views_ok | invoker_views | staff_can_read | anon_can_read | self_test_passed | leads | real_leads | test_leads |
--    enquiries | called | called_within_5_min | came_in_out_of_hours | calls_with_transcript | test_lead_status |
--    test_lead_group | test_lead_open_tasks | ads_rows)
--   Real Meta leads add to leads / real_leads / enquiries / ads_rows; the test lead's status and group change when its tasks
--   are closed.
select (to_regclass('public.dashboard_meta_stl_enquiries') is not null and to_regclass('public.dashboard_meta_ads_performance') is not null
        and coalesce(obj_description('public.dashboard_meta_stl_leads'::regclass, 'pg_class'), '') like 'TASKS-6 version 5%') as views_ok,
       coalesce((select bool_and(coalesce(reloptions::text, '') like '%security_invoker=true%') from pg_class
                  where oid in ('public.dashboard_meta_stl_leads'::regclass, 'public.dashboard_meta_stl_enquiries'::regclass,
                                'public.dashboard_meta_ads_performance'::regclass)), false)                          as invoker_views,
       has_function_privilege('authenticated', 'public.fn_meta_stl_enquiries()', 'execute')
         and has_function_privilege('authenticated', 'public.fn_meta_lead_calls(text)', 'execute')
         and has_function_privilege('authenticated', 'public.fn_meta_stl_leads()', 'execute')
         and has_table_privilege('authenticated', 'public.dashboard_meta_ads_performance', 'select')            as staff_can_read,
       has_function_privilege('anon', 'public.fn_meta_stl_enquiries()', 'execute')
         or has_function_privilege('anon', 'public.fn_meta_lead_calls(text)', 'execute')
         or has_function_privilege('anon', 'public.fn_meta_ads_performance()', 'execute')
         or has_table_privilege('anon', 'public.dashboard_meta_ads_performance', 'select')
         or has_table_privilege('anon', 'public.dashboard_meta_stl_enquiries', 'select')                        as anon_can_read,
       coalesce(obj_description('public.dashboard_meta_stl_leads'::regclass, 'pg_class') like '%Self-test passed%', false) as self_test_passed,
       (select count(*) from public.dashboard_meta_stl_leads)                                                    as leads,
       (select count(*) from public.dashboard_meta_stl_leads where not is_test_lead)                             as real_leads,
       (select count(*) from public.dashboard_meta_stl_leads where is_test_lead)                                 as test_leads,
       (select count(*) from public.dashboard_meta_stl_enquiries)                                                as enquiries,
       (select count(first_call_at) from public.dashboard_meta_stl_enquiries)                                    as called,
       (select count(*) filter (where called_within_5_min) from public.dashboard_meta_stl_enquiries)            as called_within_5_min,
       (select count(*) filter (where came_in_out_of_hours) from public.dashboard_meta_stl_enquiries)           as came_in_out_of_hours,
       (select count(*) from public.integration_events e join public.interactions i
                on i.provider = 'retell' and i.provider_interaction_id = e.metadata->>'call_id'
         where e.source_system = 'fm_meta_stl' and e.event_type = 'meta_stl_call_result'
           and jsonb_typeof(i.metadata->'transcript_turns') = 'array' and jsonb_array_length(i.metadata->'transcript_turns') > 0) as calls_with_transcript,
       (select string_agg(status, ', ' order by ghl_contact_id) from public.dashboard_meta_stl_leads where is_test_lead) as test_lead_status,
       (select string_agg(page_group, ', ' order by ghl_contact_id) from public.dashboard_meta_stl_leads where is_test_lead) as test_lead_group,
       (select sum(open_task_count) from public.dashboard_meta_stl_leads where is_test_lead)                     as test_lead_open_tasks,
       (select count(*) from public.fn_meta_ads_performance())                                                   as ads_rows;
