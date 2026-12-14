-- Update 8: shorter vacations (cabin 4h, Miami/NYC 8h, Paris/Japan/Maldives 12h); trips ignore the curfew.
-- Paste into Supabase > SQL Editor > New query > Run.

update public.catalog set data = data || '{"minutes": 240}'::jsonb where id = 'cabin';
update public.catalog set data = data || '{"minutes": 480}'::jsonb where id = 'miami';
update public.catalog set data = data || '{"minutes": 480}'::jsonb where id = 'nyc';
update public.catalog set data = data || '{"minutes": 720}'::jsonb where id = 'paris';
update public.catalog set data = data || '{"minutes": 720}'::jsonb where id = 'japan';
update public.catalog set data = data || '{"minutes": 720}'::jsonb where id = 'maldives';

create or replace function public.start(p_kind text, p_ref text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare g public.game_state; c public.catalog; mood text; mins int; reward jsonb; pay numeric; f numeric; gain numeric;
        asleep boolean; ill boolean; ends timestamptz; cf public.settings; ch numeric; ct numeric; cfun numeric;
begin
  g := public.player_state();
  -- one thing at a time: only an enrolled degree runs alongside other activities
  if public.is_away(g.run_id) then perform public.fail('Edris is out right now. Wait until he''s back.'); end if;
  if public.bg_busy(g.run_id) then perform public.fail('Edris is busy at home. Let him finish first.'); end if;
  mood := public.mood_at(now());
  select * into cf from public.settings where id = 1;
  asleep := public.is_night(now()) and (g.awake_until is null or g.awake_until <= now());
  ill := g.sick or (g.poisoned_until is not null and g.poisoned_until > now());

  if p_kind = 'work' then
    select * into c from public.catalog where id = g.job_id;
    if c is null then perform public.fail('Pick a job first'); end if;
    if asleep then perform public.fail('Edris is asleep. Wake him up first.'); end if;
    if ill then perform public.fail('Edris is too sick to work'); end if;
    if not public.bump(g.run_id, 'job:' || c.id, (c.data->>'max_day')::int) then perform public.fail('No more shifts today'); end if;
    pay := (c.data->>'pay')::numeric * cf.pay_rate;
    if mood = 'Tired' then pay := pay * 0.9; elsif mood = 'Happy' then pay := pay * 1.05; end if;
    mins := (c.data->>'minutes')::int;
    reward := jsonb_build_object('money', round(pay), 'msg', 'Edris finished a shift at ' || c.name || ' (+$' || round(pay) || ')');
    update public.game_state set job_missed_h = 0 where run_id = g.run_id;
    if g.best_job_id is null or (c.data->>'pay')::int > (select (data->>'pay')::int from public.catalog where id = g.best_job_id) then
      update public.game_state set best_job_id = c.id where run_id = g.run_id;
    end if;

  elsif p_kind = 'workout' then
    select * into c from public.catalog where id = p_ref and kind = 'gym';
    if c is null then perform public.fail('Unknown gym'); end if;
    if c.price > 0 and not exists (select 1 from public.owned where run_id = g.run_id and item_id = c.id) then perform public.fail('Buy the membership first'); end if;
    if asleep then perform public.fail('Edris is asleep. Wake him up first.'); end if;
    if ill then perform public.fail('Edris is too sick to work out'); end if;
    if not public.bump(g.run_id, 'gym:' || c.id, (c.data->>'max_day')::int) then perform public.fail('Done enough workouts there today'); end if;
    gain := (c.data->>'s')::numeric;
    if mood = 'Sick' then gain := gain * 0.75; end if;
    if mood = 'Grumpy' then gain := gain * 0.9; end if;
    mins := (c.data->>'minutes')::int;
    update public.game_state set thirst = public.clamp(thirst - (c.data->>'thirst_cost')::numeric) where run_id = g.run_id;
    reward := jsonb_build_object('s', greatest(1, round(gain)), 'fun', (c.data->>'fun')::int, 'msg', 'Edris finished a workout at ' || c.name);

  elsif p_kind = 'study' then
    select * into c from public.catalog where id = 'library';
    if asleep then perform public.fail('Edris is asleep. Wake him up first.'); end if;
    if ill then perform public.fail('Edris is too sick to study'); end if;
    if g.library_k >= (c.data->>'lifetime')::int then perform public.fail('Edris has read everything at the library'); end if;
    if g.money < public.price_of(c) then perform public.fail('Not enough money'); end if;
    if not public.bump(g.run_id, 'library', (c.data->>'max_day')::int) then perform public.fail('Library limit reached for today'); end if;
    update public.game_state set money = money - public.price_of(c) where run_id = g.run_id;
    mins := (c.data->>'minutes')::int;
    reward := jsonb_build_object('k', 1, 'msg', 'Edris finished a library book (+1 Knowledge)');

  elsif p_kind = 'hobby' then
    select * into c from public.catalog where id = p_ref and kind = 'hobby';
    if c is null then perform public.fail('Unknown hobby'); end if;
    if c.data ? 'gear' and not exists (select 1 from public.owned where run_id = g.run_id and item_id = c.data->>'gear') then
      perform public.fail('Needs ' || (select name from public.catalog where id = c.data->>'gear'));
    end if;
    if asleep then perform public.fail('Edris is asleep. Wake him up first.'); end if;
    if ill then perform public.fail('Edris is too sick for that'); end if;
    if g.money < public.price_of(c) then perform public.fail('Not enough money'); end if;
    if not public.bump(g.run_id, 'hobby:' || c.id, (c.data->>'max_day')::int) then perform public.fail('Done enough of that today'); end if;
    update public.game_state set money = money - public.price_of(c) where run_id = g.run_id;
    gain := (c.data->>'c')::numeric; f := (c.data->>'fun')::numeric;
    if mood = 'Bored' then f := f * 0.5; end if;
    if mood = 'Grumpy' then gain := gain * 0.9; end if;
    if mood = 'Sick' then gain := gain * 0.75; end if;
    mins := (c.data->>'minutes')::int;
    reward := jsonb_build_object('c', greatest(1, round(gain)), 'fun', round(f), 'msg', 'Edris finished: ' || c.name);

  elsif p_kind = 'date' then
    select * into c from public.catalog where id = p_ref and kind = 'date';
    if c is null then perform public.fail('Unknown date'); end if;
    if asleep then perform public.fail('Edris is asleep. Wake him up first.'); end if;
    if coalesce((c.data->>'house_only')::boolean, false) and g.home <> 'house' then perform public.fail('Needs the house'); end if;
    if c.data ? 'needs' and not exists (select 1 from public.owned where run_id = g.run_id and item_id = c.data->>'needs') then
      perform public.fail('Needs ' || (select name from public.catalog where id = c.data->>'needs'));
    end if;
    if coalesce((c.data->>'evening_only')::boolean, false)
       and extract(hour from now() at time zone 'America/New_York') between 6 and 19 then
      perform public.fail('Wait until it''s dark out (after 8 PM)');
    end if;
    mins := (c.data->>'minutes')::int;
    ends := now() + make_interval(mins => mins);
    if g.home = 'parents' and not coalesce((c.data->>'pause')::boolean, false) and (extract(hour from ends at time zone 'America/New_York') >= 23
        or extract(hour from ends at time zone 'America/New_York') < 6) then
      perform public.fail('Curfew! Mom and Dad want him home by 11 PM');
    end if;
    if g.money < public.price_of(c) then perform public.fail('Not enough money'); end if;
    if coalesce((c.data->>'once_per_day')::boolean, false) and not public.bump(g.run_id, 'date:' || c.id, 1) then
      perform public.fail('Already did that today');
    end if;
    f := (c.data->>'fun')::numeric;
    if g.last_date_id = c.id then f := f / 2; end if;
    if mood = 'In love' then f := f * 1.1; elsif mood = 'Missing you' then f := f * 1.25; end if;
    if g.moved_in and coalesce((c.data->>'house_only')::boolean, false) then f := f * 1.25; end if;
    update public.game_state set money = money - public.price_of(c), last_date_id = c.id,
      vitals_paused_until = case when coalesce((c.data->>'pause')::boolean, false) then ends else vitals_paused_until end,
      fun_locked_until = case when c.data ? 'lock_h' then ends + make_interval(hours => (c.data->>'lock_h')::int) else fun_locked_until end
    where run_id = g.run_id;
    if c.data ? 'souvenir' then
      update public.game_state set hunger = 100, thirst = 100 where run_id = g.run_id;
    end if;
    reward := jsonb_build_object('fun', round(f), 'hunger', coalesce((c.data->>'hunger')::int, 0), 'thirst', coalesce((c.data->>'thirst')::int, 0),
      'c', coalesce((c.data->>'c')::int, 0), 'msg', 'Back from ' || lower(c.name) || ' with Yasmin');
  else
    perform public.fail('Unknown activity');
  end if;

  -- what the activity takes out of him (per hour): work tires him, workouts burn food, study costs Fun
  ch := case p_kind when 'work' then 4 when 'workout' then 12 when 'study' then 2 when 'hobby' then 3 when 'date' then 4 else 0 end;
  ct := case p_kind when 'work' then 4 when 'hobby' then 3 when 'date' then 4 else 0 end;
  cfun := case p_kind when 'work' then 3 when 'study' then 8 else 0 end;
  if not coalesce((c.data->>'pause')::boolean, false) then
    update public.game_state set
      hunger = public.clamp(hunger - case when ch > 0 then greatest(1, ceil(ch * mins / 60.0)) * cf.hunger_rate else 0 end),
      thirst = public.clamp(thirst - case when ct > 0 then greatest(1, ceil(ct * mins / 60.0)) * cf.thirst_rate else 0 end),
      fun = case when fun_locked_until > now() then fun else public.clamp(fun - case when cfun > 0 then greatest(1, ceil(cfun * mins / 60.0)) * cf.fun_rate else 0 end) end
    where run_id = g.run_id;
  end if;

  insert into public.activities (run_id, kind, ref_id, ends_at, reward)
  values (g.run_id, p_kind, c.id, coalesce(ends, now() + make_interval(mins => mins)), reward);
  perform public.add_log(g.run_id, 'yasmin', case p_kind
    when 'work' then 'Sent you to work at ' || c.name
    when 'date' then 'Took you on a date: ' || c.name
    when 'workout' then 'Sent you to work out at ' || c.name
    when 'study' then 'Gave you a library book to read'
    else 'Started ' || c.name end);
  return public.get_state();
end $$;

notify pgrst, 'reload schema';
