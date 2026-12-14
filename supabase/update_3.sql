-- Update 3: test tools in Edris's panel, souvenirs for the room shelf.
-- Paste into Supabase > SQL Editor > New query > Run. Run it once.

create or replace function public.get_state() returns jsonb
language plpgsql security definer set search_path = public as $$
declare r bigint; g public.game_state; run public.runs; res jsonb;
begin
  if not public.is_member() then perform public.fail('Not allowed'); end if;
  r := public.current_run();
  if r is null and not exists (select 1 from public.runs) and public.my_role() = 'player' then
    r := public.start_run();
  end if;
  if r is not null then perform public.catch_up(r); end if;
  r := public.current_run();
  if r is null then
    return jsonb_build_object('alive', false,
      'last_run', (select to_jsonb(x) from public.runs x order by id desc limit 1),
      'past_lives', coalesce((select jsonb_agg(to_jsonb(x) order by id desc) from public.runs x where ended_at is not null), '[]'));
  end if;
  select * into g from public.game_state where run_id = r;
  select * into run from public.runs where id = r;
  return jsonb_build_object(
    'alive', true,
    'run', to_jsonb(run),
    'state', to_jsonb(g),
    'day', public.et_date(now()) - public.et_date(run.started_at) + 1,
    'now', now(),
    'night', public.is_night(now()),
    'awake', g.awake_until is not null and g.awake_until > now(),
    'poisoned', g.poisoned_until is not null and g.poisoned_until > now(),
    'activity', (select to_jsonb(a) from public.activities a where run_id = r and not done and kind in ('work','workout','date') order by ends_at limit 1),
    'task', (select to_jsonb(a) from public.activities a where run_id = r and not done and kind in ('study','hobby') order by ends_at limit 1),
    'inventory', coalesce((select jsonb_agg(to_jsonb(i) order by i.spoils_at nulls last, i.id) from public.inventory i where run_id = r), '[]'),
    'owned', coalesce((select jsonb_agg(item_id) from public.owned where run_id = r), '[]'),
    'counts', coalesce((select jsonb_object_agg(key, n) from public.daily_counts where run_id = r and day = public.et_date(now())), '{}'),
    'mood', (select to_jsonb(m) from public.moods m where expires_at > now() order by set_at desc limit 1),
    'craving', (select to_jsonb(c) from public.cravings c where run_id = r and fulfilled_at is null and expires_at > now() order by posted_at desc limit 1),
    'fridge_slots', public.fridge_slots(r),
    'cozy', public.cozy(r),
    'bill', case g.home when 'apartment' then 15 when 'house' then 40 else 0 end,
    'move_in_ready', g.home = 'house' and not g.moved_in and g.fun >= 85,
    'ending_ready', g.moved_in and g.money >= 10000 and g.fun >= 90 and g.hunger >= 70 and g.thirst >= 70,
    'unread', (select count(*) from public.messages where read_at is null and sender <> case public.my_role() when 'player' then 'yasmin' else 'edris' end),
    'past_lives', (select count(*) from public.runs where ended_at is not null),
    'souvenirs', coalesce((select jsonb_agg(distinct c.data->>'souvenir') from public.polaroids p join public.catalog c on c.id = p.date_id
                           where p.run_id = r and c.data ? 'souvenir'), '[]')
  );
end $$;

create or replace function public.dev_check() returns bigint
language plpgsql security definer set search_path = public as $$
declare r bigint;
begin
  if public.my_role() is distinct from 'edris' then perform public.fail('Only Edris can use test tools'); end if;
  r := public.current_run();
  if r is null then perform public.fail('No active life. Yasmin needs to start one.'); end if;
  perform public.catch_up(r);
  return r;
end $$;

create or replace function public.dev_give(p_amount int default 500) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r bigint := public.dev_check();
begin
  update public.game_state set money = money + greatest(0, least(coalesce(p_amount, 500), 100000)) where run_id = r;
  perform public.add_log(r, 'edris', 'Test tool: gave $' || p_amount);
  return public.get_state();
end $$;

create or replace function public.dev_fill() returns jsonb
language plpgsql security definer set search_path = public as $$
declare r bigint := public.dev_check();
begin
  update public.game_state set hunger = 100, thirst = 100, fun = 100, sick = false, poisoned_until = null, last_tick = now() where run_id = r;
  perform public.add_log(r, 'edris', 'Test tool: filled all bars');
  return public.get_state();
end $$;

create or replace function public.dev_finish() returns jsonb
language plpgsql security definer set search_path = public as $$
declare r bigint := public.dev_check();
begin
  update public.activities set ends_at = now() - interval '1 second' where run_id = r and not done;
  update public.game_state set enrolled_until = now() - interval '1 second' where run_id = r and enrolled_until > now() - interval '1 second';
  update public.game_state set last_tick = now() - interval '2 seconds' where run_id = r;
  perform public.catch_up(r);
  perform public.add_log(r, 'edris', 'Test tool: finished everything in progress');
  return public.get_state();
end $$;

create or replace function public.dev_reset() returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if public.my_role() is distinct from 'edris' then perform public.fail('Only Edris can use test tools'); end if;
  delete from public.log where true; delete from public.messages where true;
  delete from public.moods where true; delete from public.runs where true;
  return public.get_state();
end $$;

revoke execute on function public.dev_check() from public, anon, authenticated;
revoke execute on function public.dev_give(int), public.dev_fill(), public.dev_finish(), public.dev_reset() from public, anon;
grant execute on function public.dev_give(int), public.dev_fill(), public.dev_finish(), public.dev_reset() to authenticated;
