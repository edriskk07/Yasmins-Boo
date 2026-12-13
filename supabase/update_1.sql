-- Update 1: faster hunger (slower while he's out), school & hobbies at home in the background, more starter shifts.
-- Paste into Supabase > SQL Editor > New query > Run. Run it once on the live project.

create or replace function public.is_away(p_run bigint) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.activities where run_id = p_run and not done and ends_at > now() and kind in ('work','workout','date')) $$;

create or replace function public.bg_busy(p_run bigint) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.activities where run_id = p_run and not done and ends_at > now() and kind in ('study','hobby')) $$;

create or replace function public.catch_up(p_run bigint) returns void
language plpgsql security definer set search_path = public as $$
declare
  s public.game_state;
  t timestamptz; tend timestamptz; nowt timestamptz := now();
  nm timestamptz; a_end timestamptz;
  h numeric; hr numeric; th numeric; fr numeric; extra numeric; m numeric;
  mood text; zeros int; v_cozy int; rotten int; d date; outside boolean;
  a record; c public.catalog; rnd numeric;
begin
  select * into s from public.game_state where run_id = p_run for update;
  if not found then return; end if;
  v_cozy := public.cozy(p_run);
  t := s.last_tick;
  while t < nowt loop
    tend := least(t + interval '15 minutes', nowt);
    select min(ends_at) into a_end from public.activities where run_id = p_run and not done and ends_at > t and ends_at < tend;
    if a_end is not null then tend := a_end; end if;
    if s.enrolled_until is not null and s.enrolled_until > t and s.enrolled_until < tend then tend := s.enrolled_until; end if;
    nm := public.et_midnight(public.et_date(t) + 1);
    if nm > t and nm < tend then tend := nm; end if;

    h := extract(epoch from (tend - t)) / 3600.0;
    mood := public.mood_at(t);
    m := case when public.is_night(t) then 0.2 else 1 end;
    if public.is_night(t) and s.home = 'apartment' then m := m * 0.85; end if;
    if s.home = 'house' then m := m * 0.9; end if;
    -- left idle at home: Hunger empties in ~5h, Thirst ~6h, Fun ~10h. Out at work, the gym or a date: 4x slower.
    outside := exists (select 1 from public.activities where run_id = p_run and kind in ('work','workout','date') and started_at <= t and ends_at > t);
    if outside then m := m * 0.25; end if;
    hr := 20 * m; th := 16.7 * m; fr := 10 * m;
    if mood = 'Hungry' then hr := hr * 1.15; end if;
    if mood in ('Stressed', 'Missing you') then fr := fr * 1.2; end if;
    if s.moved_in then fr := fr * 0.8; end if;
    fr := fr * (1 - least(v_cozy * 0.005, 0.4));
    select count(*) into rotten from public.inventory where run_id = p_run and location = 'fridge' and spoils_at <= t;
    extra := rotten * 1.0;
    if s.enrolled_until is not null and s.enrolled_until > t then extra := extra + 10 / 24.0; end if;

    if s.vitals_paused_until is null or s.vitals_paused_until <= t then
      s.hunger := greatest(0, s.hunger - hr * h);
      s.thirst := greatest(0, s.thirst - th * h);
    end if;
    if s.fun_locked_until is not null and s.fun_locked_until > t then
      s.fun := 100;
    else
      s.fun := greatest(0, s.fun - (fr + extra) * h);
    end if;

    -- finished activities pay out
    for a in select * from public.activities where run_id = p_run and not done and ends_at <= tend order by ends_at loop
      s.money := s.money + coalesce((a.reward->>'money')::int, 0);
      s.earned_total := s.earned_total + coalesce((a.reward->>'money')::int, 0);
      s.knowledge := least(100, s.knowledge + coalesce((a.reward->>'k')::int, 0));
      s.library_k := s.library_k + case when a.ref_id = 'library' then coalesce((a.reward->>'k')::int, 0) else 0 end;
      s.creativity := least(100, s.creativity + coalesce((a.reward->>'c')::int, 0));
      s.strength := least(100, s.strength + coalesce((a.reward->>'s')::int, 0));
      s.hunger := public.clamp(s.hunger + coalesce((a.reward->>'hunger')::numeric, 0));
      s.thirst := public.clamp(s.thirst + coalesce((a.reward->>'thirst')::numeric, 0));
      if s.fun_locked_until is null or s.fun_locked_until <= a.ends_at then
        s.fun := public.clamp(s.fun + coalesce((a.reward->>'fun')::numeric, 0));
      end if;
      update public.activities set done = true where id = a.id;
      if a.kind = 'date' then
        insert into public.polaroids (run_id, date_id, taken_at) values (p_run, a.ref_id, a.ends_at);
      end if;
      perform public.add_log(p_run, 'game', coalesce(a.reward->>'msg', 'Edris is back home'));
    end loop;

    -- finished course
    if s.enrolled_until is not null and s.enrolled_until <= tend then
      select * into c from public.catalog where id = s.enrolled_id;
      s.knowledge := least(100, s.knowledge + coalesce((c.data->>'k')::int, 0));
      s.creativity := least(100, s.creativity + coalesce((c.data->>'c')::int, 0));
      s.strength := least(100, s.strength + coalesce((c.data->>'s')::int, 0));
      insert into public.owned (run_id, item_id, acquired_at) values (p_run, c.id, s.enrolled_until) on conflict do nothing;
      perform public.add_log(p_run, 'game', 'Graduated: ' || c.name);
      s.enrolled_id := null; s.enrolled_until := null;
    end if;

    -- life or death
    zeros := (s.hunger <= 0)::int + (s.thirst <= 0)::int + (s.fun <= 0)::int;
    if zeros >= 2 then
      update public.game_state set hunger = s.hunger, thirst = s.thirst, fun = s.fun, money = s.money,
        earned_total = s.earned_total, last_tick = tend where run_id = p_run;
      perform public.end_run(p_run, 'died', tend,
        concat_ws(' and ', case when s.hunger <= 0 then 'starved' end,
                            case when s.thirst <= 0 then 'dehydrated' end,
                            case when s.fun <= 0 then 'bored to death' end));
      return;
    end if;
    s.sick := zeros = 1;

    -- midnight checks for the day that just ended
    if tend = nm then
      d := public.et_date(t);
      if s.home <> 'parents' and (s.bills_paid_through is null or s.bills_paid_through < d) then
        update public.game_state set last_tick = tend where run_id = p_run;
        perform public.end_run(p_run, 'evicted', tend, 'the bill for ' || to_char(d, 'Mon DD') || ' was not paid');
        return;
      end if;
      if s.cat_name is not null and (s.cat_fed_on is null or s.cat_fed_on < d) then
        s.fun := greatest(0, s.fun - 10);
        perform public.add_log(p_run, 'game', s.cat_name || ' wasn''t fed and is sulking (-10 Fun)');
      end if;
      if s.plant_stage > 0 and not s.plant_dead and (s.plant_watered_on is null or s.plant_watered_on < d - 2) then
        s.plant_dead := true;
        perform public.add_log(p_run, 'game', 'The plant dried out');
      end if;
    end if;

    -- small random events while awake (about one every 1-2 days)
    if not public.is_night(t) then
      rnd := random();
      if rnd < h * 0.025 then
        case floor(random() * 4)::int
          when 0 then s.money := s.money + 5; perform public.add_log(p_run, 'game', 'Edris found $5 on the sidewalk');
          when 1 then
            if s.home = 'parents' then s.money := s.money + 20; perform public.add_log(p_run, 'game', 'Mom sent $20');
            else s.fun := public.clamp(s.fun + 8); perform public.add_log(p_run, 'game', 'A neighbor''s dog said hi (+8 Fun)'); end if;
          when 2 then
            if s.money >= 40 and s.home <> 'parents' then s.money := s.money - 40; perform public.add_log(p_run, 'game', 'Flat tire! -$40');
            else s.money := s.money + 10; perform public.add_log(p_run, 'game', 'Got a $10 tip'); end if;
          else s.fun := public.clamp(s.fun + 5); perform public.add_log(p_run, 'game', 'Free sample at the mall (+5 Fun)');
        end case;
      end if;
    end if;

    t := tend;
  end loop;

  update public.game_state set
    money = s.money, hunger = s.hunger, thirst = s.thirst, fun = s.fun,
    knowledge = s.knowledge, creativity = s.creativity, strength = s.strength, library_k = s.library_k,
    sick = s.sick, enrolled_id = s.enrolled_id, enrolled_until = s.enrolled_until,
    plant_dead = s.plant_dead, earned_total = s.earned_total, last_tick = nowt
  where run_id = p_run;
end $$;

create or replace function public.start(p_kind text, p_ref text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare g public.game_state; c public.catalog; mood text; mins int; reward jsonb; pay numeric; f numeric; gain numeric;
        asleep boolean; ill boolean; ends timestamptz;
begin
  g := public.player_state();
  if p_kind in ('work','workout','date') and public.is_away(g.run_id) then perform public.fail('Edris is already out'); end if;
  if p_kind in ('study','hobby') and public.bg_busy(g.run_id) then perform public.fail('He''s already busy with something at home'); end if;
  mood := public.mood_at(now());
  asleep := public.is_night(now()) and (g.awake_until is null or g.awake_until <= now());
  ill := g.sick or (g.poisoned_until is not null and g.poisoned_until > now());

  if p_kind = 'work' then
    select * into c from public.catalog where id = g.job_id;
    if c is null then perform public.fail('Pick a job first'); end if;
    if asleep then perform public.fail('Edris is asleep. Wake him up first.'); end if;
    if ill then perform public.fail('Edris is too sick to work'); end if;
    if not public.bump(g.run_id, 'job:' || c.id, (c.data->>'max_day')::int) then perform public.fail('No more shifts today'); end if;
    pay := (c.data->>'pay')::numeric;
    if mood = 'Tired' then pay := pay * 0.9; elsif mood = 'Happy' then pay := pay * 1.05; end if;
    mins := (c.data->>'minutes')::int;
    reward := jsonb_build_object('money', round(pay), 'msg', 'Edris finished a shift at ' || c.name || ' (+$' || round(pay) || ')');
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
    if g.money < c.price then perform public.fail('Not enough money'); end if;
    if not public.bump(g.run_id, 'library', (c.data->>'max_day')::int) then perform public.fail('Library limit reached for today'); end if;
    update public.game_state set money = money - c.price where run_id = g.run_id;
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
    if g.money < c.price then perform public.fail('Not enough money'); end if;
    if not public.bump(g.run_id, 'hobby:' || c.id, (c.data->>'max_day')::int) then perform public.fail('Done enough of that today'); end if;
    update public.game_state set money = money - c.price where run_id = g.run_id;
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
    if g.home = 'parents' and mins < 600 and (extract(hour from ends at time zone 'America/New_York') >= 23
        or extract(hour from ends at time zone 'America/New_York') < 6) then
      perform public.fail('Curfew! Mom and Dad want him home by 11 PM');
    end if;
    if g.money < c.price then perform public.fail('Not enough money'); end if;
    if coalesce((c.data->>'once_per_day')::boolean, false) and not public.bump(g.run_id, 'date:' || c.id, 1) then
      perform public.fail('Already did that today');
    end if;
    f := (c.data->>'fun')::numeric;
    if g.last_date_id = c.id then f := f / 2; end if;
    if mood = 'In love' then f := f * 1.1; elsif mood = 'Missing you' then f := f * 1.25; end if;
    if g.moved_in and coalesce((c.data->>'house_only')::boolean, false) then f := f * 1.25; end if;
    update public.game_state set money = money - c.price, last_date_id = c.id,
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
    'past_lives', (select count(*) from public.runs where ended_at is not null)
  );
end $$;

revoke execute on function public.bg_busy(bigint) from public, anon, authenticated;
update public.catalog set data = jsonb_set(data, '{max_day}', '12') where id = 'janitor';
update public.catalog set data = jsonb_set(data, '{max_day}', '10') where id = 'mcdonalds';
update public.catalog set data = jsonb_set(data, '{max_day}', '8') where id = 'qamaria';
update public.catalog set data = jsonb_set(data, '{max_day}', '9') where id = 'cashier';
update public.catalog set data = jsonb_set(data, '{max_day}', '9') where id = 'dog_walker';
update public.catalog set data = jsonb_set(data, '{max_day}', '9') where id = 'bagger';
update public.catalog set data = jsonb_set(data, '{max_day}', '9') where id = 'retail';
update public.catalog set data = jsonb_set(data, '{max_day}', '8') where id = 'barista';
update public.catalog set data = jsonb_set(data, '{max_day}', '8') where id = 'street_artist';
update public.catalog set data = jsonb_set(data, '{max_day}', '8') where id = 'delivery';
update public.catalog set data = jsonb_set(data, '{max_day}', '8') where id = 'lifeguard';
update public.catalog set data = jsonb_set(data, '{max_day}', '8') where id = 'tutor';
