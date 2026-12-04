drop trigger if exists trg_s_red_flag_to_owner on public.tasks;
drop function if exists public.fn_red_flag_to_owner();
drop function if exists public.fn_is_red_flag(text, text, jsonb, text, text);

create or replace function public.fn_is_red_flag(p_type text, p_metadata jsonb, p_title text, p_reason text)
returns boolean
language sql
immutable
as $$
  select (coalesce(p_type, '') in ('clinical_concern', 'urgent_clinical', 'pain_with_exercises')
          or coalesce(p_metadata->>'owner_role', '') = 'physio')
     and coalesce(p_metadata->>'red_flag_screen', '') <> 'none_reported'
     and exists (
       select 1
       from regexp_split_to_table(coalesce(p_title, '') || '. ' || coalesce(p_reason, ''), '[.;!?,\n]|\mbut\M', 'i') as c(clause)
       where c.clause ~* '(can.?t|cannot|can not|unable to|no|loss of|lost|reduced|altered) (feel|feeling|sensation)\w*.{0,40}(saddle|groin|genital|back passage|bottom|perine|wip)'
          or c.clause ~* '(numb|no feeling|can.?t feel|cannot feel).{0,30}\mwip'
          or c.clause ~* '(lost|losing|lose) (a lot of |some )?weight without (trying|meaning|reason|explanation|dieting)'
          or c.clause ~* '(can.?t|cannot|can not|unable to) (control|hold)\w*.{0,20}(bladder|bowel|urine|wee|poo)'
          or c.clause ~* '(can.?t|cannot|can not|unable to) breathe'
          or c.clause ~* '(can.?t|cannot|can not|unable to) (feel|move|stand on) (both|either|my|his|her|their) legs'
          or (c.clause !~* '\m(no|not|denies|denied|deny|denying|without|none|negative|nil|never)\M'
         and (
              c.clause ~* 'red[ -]?flag'
           or c.clause ~* '\m(bladder|bowel|incontinen)'
           or c.clause ~* '(numb|tingl|pins|sensation|feeling)\w*.{0,40}(saddle|groin|genital|back passage|perine)'
           or c.clause ~* '(saddle|groin|genital|back passage|perine)\w*.{0,30}(numb|tingl|pins|sensation|feeling)'
           or c.clause ~* '\mboth legs\M|\mbilateral\M'
           or c.clause ~* '(weak|numb)\w*.{0,25}\mlegs\M|\mlegs\M.{0,25}(weak|numb)'
           or c.clause ~* 'chest pain|short(ness)? of breath|difficulty breathing|breathing difficult|struggling to breathe|sudden\w* breathless'
           or c.clause ~* 'calf.{0,25}(hot|swollen|swelling)|(hot|swollen)\w*.{0,25}calf'
           or c.clause ~* '(sudden|severe|strong|worst|thunderclap)\w*.{0,25}headache|headache.{0,30}(sudden|severe|worst)'
           or c.clause ~* 'facial droop|face droop|slurred speech|slurring|difficulty swallowing|double vision|\mfaint|\mdizz'
           or c.clause ~* 'sudden\w* (loss of strength|weakness|lost strength)'
           or c.clause ~* 'fall from (a )?height|fell from (a )?height|fell off (a )?(ladder|roof)|road traffic|collision|car (crash|accident)|\m(rta|rtc)\M'
           or c.clause ~* '(?<!hay )fever|night sweats|high temperature'
           or c.clause ~* '(unexplained|unintentional|unintended|unexpected|sudden)\w* weight loss|weight loss.{0,30}(unexplained|unintentional)|losing weight without'
           or c.clause ~* '\mcancer|\mtumou?r|oncolog'
           or c.clause ~* 'self.?harm|harm(ing)? (him|her|them|my)sel|suicid|kill (my|him|her|them)sel|end (my|his|her|their) life'
           or c.clause ~* 'tying off|tourniquet|cut(ting)? off (the )?(blood|circulation)'
         ))
     )
$$;

create or replace function public.fn_red_flag_to_owner()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare v_owner uuid;
begin
  if not public.fn_is_red_flag(NEW.task_type::text, NEW.metadata, NEW.title, NEW.reason) then
    return NEW;
  end if;
  select s.id into v_owner from public.staff_members s where s.clinic_role = 'owner' and s.active limit 1;
  if v_owner is null then
    return NEW;
  end if;
  NEW.assigned_to := v_owner;
  NEW.department := 'owner';
  NEW.metadata := coalesce(NEW.metadata, '{}'::jsonb) || jsonb_build_object('red_flag', true);
  return NEW;
end;
$$;

create trigger trg_s_red_flag_to_owner
before insert on public.tasks
for each row execute function public.fn_red_flag_to_owner();

select t.id,
       t.task_type,
       t.priority,
       public.fn_is_red_flag(t.task_type::text, t.metadata, t.title, t.reason) as goes_to_stuart,
       (select string_agg(tg.tgname || case when (tg.tgtype & 2) = 2 then ' (before)' else ' (after)' end, ' > ' order by tg.tgname)
          from pg_trigger tg
         where tg.tgrelid = 'public.tasks'::regclass and not tg.tgisinternal and (tg.tgtype & 4) = 4) as insert_triggers_in_order
from public.tasks t
where t.id in (3960, 4626, 4627, 4632, 4640, 4641, 4642, 4643, 4650, 4651, 4652, 4655, 4656, 4657, 4659, 4720, 4742, 4744, 4745)
order by t.id;
