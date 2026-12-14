-- Update 5: fix the Reset game button (Supabase blocks deletes without a WHERE clause).
-- Paste into Supabase > SQL Editor > New query > Run.

create or replace function public.dev_reset() returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if public.my_role() is distinct from 'edris' then perform public.fail('Only Edris can use test tools'); end if;
  delete from public.log where true; delete from public.messages where true;
  delete from public.moods where true; delete from public.runs where true;
  return public.get_state();
end $$;
