select split_part(t->>'when_uk', ',', 1) as day,
       count(*) as discharge_steps,
       count(*) filter (where t->>'type' = 'call') as discharge_calls,
       count(*) filter (where t->>'type' = 'text') as discharge_texts
from public.dashboard_discharge_patients v
cross join lateral jsonb_array_elements(v.timeline) t
where v.patient_name ilike 'paul omni%'
group by 1
order by 1;
