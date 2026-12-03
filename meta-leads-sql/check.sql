select
  (select count(*) from information_schema.columns
     where table_schema = 'public' and table_name = 'dashboard_meta_stl_leads')                as view_columns_should_be_50,
  (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.proname = 'fn_meta_stl_leads')                            as function_installed_should_be_1,
  has_function_privilege('authenticated', 'public.fn_meta_stl_leads()', 'execute')             as logged_in_users_can_call_should_be_true,
  has_function_privilege('anon', 'public.fn_meta_stl_leads()', 'execute')                      as public_can_call_should_be_false,
  (select count(*) from public.admin_users where active and role in ('owner', 'admin'))        as logins_that_will_see_meta_leads,
  (select jsonb_agg(to_jsonb(v)) from (
      select patient_name, test_mode, status, enquiry_count, latest_enquiry_at,
             whats_happening, contacted, contact_count, contact_summary, picked_up, replied, escalated_to,
             (select jsonb_agg(jsonb_build_object('when', t->>'when_uk', 'line', t->>'line', 'then', t->>'then') order by (t->>'enquiry_no')::int, t->>'at')
                from jsonb_array_elements(timeline) t
               where (t->>'enquiry_no')::int = enquiry_count)                                  as latest_enquiry_steps
      from public.dashboard_meta_stl_leads
      order by latest_enquiry_at desc
      limit 20) v)                                                                              as leads;
