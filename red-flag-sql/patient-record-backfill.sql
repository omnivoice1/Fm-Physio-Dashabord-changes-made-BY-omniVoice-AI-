with flagged as (
  select t.id, t.contact_id, t.metadata, coalesce(t.reason, t.title) as summary
  from public.tasks t
  where public.fn_is_red_flag(t.task_type::text, t.metadata, t.title, t.reason)
  order by t.id
),
done as (
  select f.id, r.contact_id, r.link
  from flagged f
  cross join lateral public.fn_red_flag_patient(f.id, f.contact_id, f.metadata, f.summary) r
)
update public.tasks t
   set contact_id = coalesce(t.contact_id, d.contact_id),
       metadata = t.metadata || jsonb_build_object('red_flag', true, 'red_flag_patient', d.link, 'red_flag_contact_id', d.contact_id)
  from done d
 where t.id = d.id;

select t.id as task_id,
       t.status,
       t.metadata->>'red_flag_patient' as how_linked,
       t.contact_id as patient_record_id,
       nullif(trim(coalesce(c.first_name, '') || ' ' || coalesce(c.last_name, '')), '') as patient_name,
       coalesce(c.metadata->>'created_from', 'existing record') as record_origin,
       c.metadata->'red_flag_state'->>'active' as red_flag_on_record
from public.tasks t
left join public.contacts c on c.id = t.contact_id
where t.metadata->>'red_flag' = 'true'
order by t.id;
