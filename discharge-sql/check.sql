select 'patients in the view' as item, count(*)::text as value from public.dashboard_discharge_patients
union all
select 'status: ' || status, count(*)::text from public.dashboard_discharge_patients group by status
union all
select 'function installed (1 = yes)', count(*)::text
  from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
 where ns.nspname = 'public' and p.proname = 'fn_discharge_patients'
order by 1;
