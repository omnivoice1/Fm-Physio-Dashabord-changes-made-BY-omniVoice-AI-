select t.id                                        as task_id,
       t.status                                    as task_status,
       t.metadata->>'assigned_label'               as name_supabase_put_on_the_task,
       (select r.owner_label from public.task_sla_rules r
         where r.task_type::text = t.task_type::text limit 1) as owner_rule_for_this_task_type,
       s.item->>'line'                             as meta_panel_says,
       s.item->>'then'                             as meta_panel_task_line,
       v.whats_happening                           as lead_row_says,
       v.escalated_to                              as passed_to_says
from public.dashboard_meta_stl_leads v
cross join lateral jsonb_array_elements(v.timeline) s(item)
join public.tasks t on t.id::text = s.item->>'task_id'
where s.item->>'type' = 'escalation'
order by t.id;
-- Read-only check. For every Meta hand-over it shows the task, the name Supabase put on it,
-- and the wording the Meta rows and the side panel now use. The name "Admin" is shown as
-- Monique, exactly as the task pages do.
