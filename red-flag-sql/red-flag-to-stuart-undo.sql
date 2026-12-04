drop trigger if exists trg_s_red_flag_to_owner on public.tasks;
drop function if exists public.fn_red_flag_to_owner();
drop function if exists public.fn_is_red_flag(text, jsonb, text, text);
drop function if exists public.fn_is_red_flag(text, text, jsonb, text, text);
select 'red flag rule removed' as result;
