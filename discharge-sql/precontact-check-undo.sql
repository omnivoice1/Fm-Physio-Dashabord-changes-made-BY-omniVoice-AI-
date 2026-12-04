begin;
drop function if exists public.fn_discharge_precontact_check(text, text, text, text, timestamptz);
commit;
select 'UNDONE - discharge pre-contact check removed.' as result;
