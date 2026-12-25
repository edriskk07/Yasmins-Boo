-- CATCH-UP: brings the database fully up to date, whatever updates did or didn't run before.
-- Safe to run more than once. Paste into Supabase > SQL Editor > New query > Run.

grant usage on schema public to authenticated;
grant select on public.profiles, public.catalog, public.runs, public.game_state, public.activities, public.inventory, public.owned, public.daily_counts, public.moods, public.cravings, public.messages, public.polaroids, public.log to authenticated;

-- ===== update 1 =====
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
-- ===== update 2 =====
-- Update 2: one-week balance. New pay and shift limits for all 50 jobs, and faster school.
-- Paste into Supabase > SQL Editor > New query > Run. Run it once.

update public.catalog set data = data || '{"pay": 5, "max_day": 12}'::jsonb where id = 'janitor';
update public.catalog set data = data || '{"pay": 6, "max_day": 10}'::jsonb where id = 'mcdonalds';
update public.catalog set data = data || '{"pay": 7, "max_day": 8}'::jsonb where id = 'qamaria';
update public.catalog set data = data || '{"pay": 14, "max_day": 9}'::jsonb where id = 'cashier';
update public.catalog set data = data || '{"pay": 14, "max_day": 9}'::jsonb where id = 'dog_walker';
update public.catalog set data = data || '{"pay": 15, "max_day": 9}'::jsonb where id = 'bagger';
update public.catalog set data = data || '{"pay": 15, "max_day": 9}'::jsonb where id = 'retail';
update public.catalog set data = data || '{"pay": 21, "max_day": 8}'::jsonb where id = 'barista';
update public.catalog set data = data || '{"pay": 22, "max_day": 8}'::jsonb where id = 'street_artist';
update public.catalog set data = data || '{"pay": 23, "max_day": 8}'::jsonb where id = 'delivery';
update public.catalog set data = data || '{"pay": 24, "max_day": 8}'::jsonb where id = 'lifeguard';
update public.catalog set data = data || '{"pay": 24, "max_day": 8}'::jsonb where id = 'tutor';
update public.catalog set data = data || '{"pay": 70, "max_day": 5}'::jsonb where id = 'dental_recep';
update public.catalog set data = data || '{"pay": 70, "max_day": 5}'::jsonb where id = 'line_cook';
update public.catalog set data = data || '{"pay": 80, "max_day": 5}'::jsonb where id = 'bank_teller';
update public.catalog set data = data || '{"pay": 78, "max_day": 5}'::jsonb where id = 'forklift';
update public.catalog set data = data || '{"pay": 78, "max_day": 5}'::jsonb where id = 'photographer';
update public.catalog set data = data || '{"pay": 82, "max_day": 5}'::jsonb where id = 'social_media';
update public.catalog set data = data || '{"pay": 85, "max_day": 5}'::jsonb where id = 'mechanic';
update public.catalog set data = data || '{"pay": 85, "max_day": 5}'::jsonb where id = 'elec_apprentice';
update public.catalog set data = data || '{"pay": 88, "max_day": 5}'::jsonb where id = 'graphic_designer';
update public.catalog set data = data || '{"pay": 90, "max_day": 5}'::jsonb where id = 'personal_trainer';
update public.catalog set data = data || '{"pay": 250, "max_day": 4}'::jsonb where id = 'real_estate';
update public.catalog set data = data || '{"pay": 255, "max_day": 4}'::jsonb where id = 'tattoo';
update public.catalog set data = data || '{"pay": 260, "max_day": 4}'::jsonb where id = 'chef';
update public.catalog set data = data || '{"pay": 260, "max_day": 4}'::jsonb where id = 'teacher';
update public.catalog set data = data || '{"pay": 270, "max_day": 4}'::jsonb where id = 'plumber';
update public.catalog set data = data || '{"pay": 275, "max_day": 4}'::jsonb where id = 'electrician';
update public.catalog set data = data || '{"pay": 275, "max_day": 4}'::jsonb where id = 'police';
update public.catalog set data = data || '{"pay": 280, "max_day": 4}'::jsonb where id = 'paralegal';
update public.catalog set data = data || '{"pay": 285, "max_day": 4}'::jsonb where id = 'firefighter';
update public.catalog set data = data || '{"pay": 300, "max_day": 4}'::jsonb where id = 'web_dev';
update public.catalog set data = data || '{"pay": 900, "max_day": 3}'::jsonb where id = 'detective';
update public.catalog set data = data || '{"pay": 920, "max_day": 3}'::jsonb where id = 'music_producer';
update public.catalog set data = data || '{"pay": 1000, "max_day": 3}'::jsonb where id = 'nurse';
update public.catalog set data = data || '{"pay": 960, "max_day": 3}'::jsonb where id = 'accountant';
update public.catalog set data = data || '{"pay": 1020, "max_day": 3}'::jsonb where id = 'architect';
update public.catalog set data = data || '{"pay": 1050, "max_day": 3}'::jsonb where id = 'software_eng';
update public.catalog set data = data || '{"pay": 1080, "max_day": 3}'::jsonb where id = 'pilot';
update public.catalog set data = data || '{"pay": 1100, "max_day": 3}'::jsonb where id = 'pharmacist';
update public.catalog set data = data || '{"pay": 1150, "max_day": 3}'::jsonb where id = 'pro_athlete';
update public.catalog set data = data || '{"pay": 2300, "max_day": 2}'::jsonb where id = 'film_director';
update public.catalog set data = data || '{"pay": 2400, "max_day": 2}'::jsonb where id = 'lawyer';
update public.catalog set data = data || '{"pay": 2400, "max_day": 2}'::jsonb where id = 'professor';
update public.catalog set data = data || '{"pay": 2500, "max_day": 2}'::jsonb where id = 'dentist';
update public.catalog set data = data || '{"pay": 2500, "max_day": 2}'::jsonb where id = 'mech_engineer';
update public.catalog set data = data || '{"pay": 2600, "max_day": 2}'::jsonb where id = 'doctor';
update public.catalog set data = data || '{"pay": 3400, "max_day": 2}'::jsonb where id = 'founder';
update public.catalog set data = data || '{"pay": 3800, "max_day": 2}'::jsonb where id = 'surgeon';
update public.catalog set data = data || '{"pay": 4000, "max_day": 2}'::jsonb where id = 'astronaut';
update public.catalog set data = data || '{"hours": 4}'::jsonb where id = 'free_cc';
update public.catalog set data = data || '{"hours": 6}'::jsonb where id = 'associates';
update public.catalog set data = data || '{"hours": 6}'::jsonb where id = 'trade_cert';
update public.catalog set data = data || '{"hours": 12}'::jsonb where id = 'bootcamp';
update public.catalog set data = data || '{"hours": 12}'::jsonb where id = 'bachelors';
update public.catalog set data = data || '{"hours": 6}'::jsonb where id = 'nursing';
update public.catalog set data = data || '{"hours": 12}'::jsonb where id = 'masters';
update public.catalog set data = data || '{"hours": 12}'::jsonb where id = 'med_school';
update public.catalog set data = data || '{"hours": 12}'::jsonb where id = 'law_school';
update public.catalog set data = data || '{"hours": 12}'::jsonb where id = 'phd';
update public.catalog set data = data || '{"hours": 12}'::jsonb where id = 'art_course';
update public.catalog set data = data || '{"hours": 18}'::jsonb where id = 'film_school';
-- ===== update 3 =====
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
-- ===== update 4 =====
-- Update 4: tuning knobs for Edris, getting fired for skipping work, activities cost Hunger/Thirst/Fun.
-- Paste into Supabase > SQL Editor > New query > Run. Run it once.

alter table public.game_state add column if not exists job_missed_h numeric not null default 0;
alter table public.game_state add column if not exists fired_jobs text[] not null default '{}';
create table if not exists public.settings (
  id int primary key default 1 check (id = 1),
  hunger_rate numeric not null default 1, thirst_rate numeric not null default 1, fun_rate numeric not null default 1,
  price_food numeric not null default 1, price_all numeric not null default 1, pay_rate numeric not null default 1,
  fire_enabled boolean not null default true, fire_hours int not null default 12
);
insert into public.settings default values on conflict do nothing;
alter table public.settings enable row level security;
drop policy if exists "members can read" on public.settings;
create policy "members can read" on public.settings for select to authenticated using (public.is_member());
revoke all on public.settings from anon;
revoke insert, update, delete, truncate on public.settings from authenticated;
grant select on public.settings to authenticated;

create or replace function public.price_of(c public.catalog) returns int
language sql stable security definer set search_path = public as $$
  select case when coalesce(c.price, 0) = 0 then 0
    else greatest(1, ceil(c.price * st.price_all * case when c.kind in ('food','drink','medicine') then st.price_food else 1 end))::int end
  from public.settings st where st.id = 1 $$;

create or replace function public.scaled(p_amount int) returns int
language sql stable security definer set search_path = public as $$
  select greatest(1, ceil(p_amount * price_all))::int from public.settings where id = 1 $$;

create or replace function public.catch_up(p_run bigint) returns void
language plpgsql security definer set search_path = public as $$
declare
  s public.game_state;
  t timestamptz; tend timestamptz; nowt timestamptz := now();
  nm timestamptz; a_end timestamptz;
  h numeric; hr numeric; th numeric; fr numeric; extra numeric; m numeric;
  mood text; zeros int; v_cozy int; rotten int; d date; outside boolean;
  a record; c public.catalog; rnd numeric; cf public.settings; working boolean; dating boolean; jname text;
begin
  select * into s from public.game_state where run_id = p_run for update;
  if not found then return; end if;
  v_cozy := public.cozy(p_run);
  select * into cf from public.settings where id = 1;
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
    hr := 20 * m * cf.hunger_rate; th := 16.7 * m * cf.thirst_rate; fr := 10 * m * cf.fun_rate;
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

    -- skipping work: after cf.fire_hours awake hours without a shift (dates, trips, sickness and nights don't count), he's fired
    if s.job_id is not null and cf.fire_enabled then
      working := exists (select 1 from public.activities where run_id = p_run and kind = 'work' and started_at <= t and ends_at > t);
      dating := exists (select 1 from public.activities where run_id = p_run and kind = 'date' and started_at <= t and ends_at > t);
      if not working and not dating and not public.is_night(t) and not s.sick
         and (s.vitals_paused_until is null or s.vitals_paused_until <= t) then
        s.job_missed_h := s.job_missed_h + h;
      end if;
      if s.job_missed_h >= cf.fire_hours then
        select name into jname from public.catalog where id = s.job_id;
        s.fired_jobs := array_append(s.fired_jobs, s.job_id);
        s.job_id := null; s.job_missed_h := 0;
        perform public.add_log(p_run, 'game', 'Edris got fired from ' || jname || ' for not showing up. He can''t work there again.');
      end if;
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
    plant_dead = s.plant_dead, earned_total = s.earned_total,
    job_id = s.job_id, job_missed_h = s.job_missed_h, fired_jobs = s.fired_jobs, last_tick = nowt
  where run_id = p_run;
end $$;

create or replace function public.buy(p_item text, p_qty int default 1, p_name text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare g public.game_state; c public.catalog; total int; used int; sp numeric; slow boolean; i int;
begin
  g := public.player_state();
  select * into c from public.catalog where id = p_item;
  if c is null then perform public.fail('Unknown item'); end if;
  p_qty := greatest(1, least(coalesce(p_qty, 1), 10));
  if c.kind not in ('food','drink') then p_qty := 1; end if;
  total := public.price_of(c) * p_qty;
  if g.money < total then perform public.fail('Not enough money'); end if;

  if c.kind in ('food','drink') then
    sp := (c.data->>'spoil_h')::numeric;
    if sp is null then
      for i in 1..p_qty loop insert into public.inventory (run_id, item_id, location) values (g.run_id, c.id, 'pantry'); end loop;
    else
      select count(*) into used from public.inventory where run_id = g.run_id and location = 'fridge';
      if used + p_qty > public.fridge_slots(g.run_id) then perform public.fail('The fridge is full'); end if;
      slow := exists (select 1 from public.owned where run_id = g.run_id and item_id = 'fridge_smart');
      for i in 1..p_qty loop
        insert into public.inventory (run_id, item_id, location, spoils_at)
        values (g.run_id, c.id, 'fridge', now() + make_interval(secs => sp * 3600 * case when slow then 1.5 else 1 end));
      end loop;
    end if;
  elsif c.kind = 'medicine' then
    update public.game_state set poisoned_until = null where run_id = g.run_id;
  elsif c.kind = 'gift' then
    update public.game_state set fun = public.clamp(fun + (c.data->>'fun')::numeric) where run_id = g.run_id;
  elsif c.kind in ('gear','gym','fridge','decor') then
    if exists (select 1 from public.owned where run_id = g.run_id and item_id = c.id) then perform public.fail('Already owned'); end if;
    if c.kind = 'decor' then
      if (c.data->>'house_only')::boolean and g.home <> 'house' then perform public.fail('Needs the house'); end if;
      if (select count(*) from public.owned o join public.catalog x on x.id = o.item_id where o.run_id = g.run_id and x.kind = 'decor')
         >= (case g.home when 'parents' then 4 when 'apartment' then 8 else 14 end) then
        perform public.fail('No decor slots left in this home');
      end if;
      if c.id = 'cat' then
        if p_name is null or char_length(trim(p_name)) not between 1 and 20 then perform public.fail('Give the cat a name'); end if;
        update public.game_state set cat_name = trim(p_name), cat_fed_on = public.et_date(now()) where run_id = g.run_id;
      end if;
      if c.id = 'plant' then
        update public.game_state set plant_stage = 1, plant_watered_on = public.et_date(now()), plant_dead = false where run_id = g.run_id;
      end if;
      update public.game_state set fun = public.clamp(fun + (c.data->>'fun')::numeric) where run_id = g.run_id;
    elsif c.kind = 'gear' then
      update public.game_state set creativity = least(100, creativity + (c.data->>'c')::int) where run_id = g.run_id;
    end if;
    insert into public.owned (run_id, item_id) values (g.run_id, c.id);
  elsif c.kind = 'home' then
    if c.id = 'apartment' and g.home <> 'parents' then perform public.fail('Already moved out'); end if;
    if c.id = 'house' and g.home <> 'apartment' then perform public.fail('Get an apartment first'); end if;
    update public.game_state set home = c.id, bills_paid_through = public.et_date(now()) where run_id = g.run_id;
    perform public.add_log(g.run_id, 'yasmin', 'Moved Edris into the ' || lower(c.name));
  else
    perform public.fail('That can''t be bought here');
  end if;

  update public.game_state set money = money - total where run_id = g.run_id;
  if c.kind <> 'home' then
    perform public.add_log(g.run_id, 'yasmin', 'Bought ' || case when p_qty > 1 then p_qty || 'x ' else '' end || c.name);
  end if;
  return public.get_state();
end $$;

create or replace function public.enroll(p_course text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare g public.game_state; c public.catalog;
begin
  g := public.player_state();
  select * into c from public.catalog where id = p_course and kind = 'course';
  if c is null then perform public.fail('Unknown course'); end if;
  if g.enrolled_id is not null then perform public.fail('Already enrolled in something'); end if;
  if exists (select 1 from public.owned where run_id = g.run_id and item_id = c.id) then perform public.fail('Already finished'); end if;
  if c.data ? 'requires' and not exists (select 1 from public.owned where run_id = g.run_id and item_id = c.data->>'requires') then
    perform public.fail('Needs ' || (select name from public.catalog where id = c.data->>'requires'));
  end if;
  if g.knowledge < coalesce((c.data->>'min_k')::int, 0) then perform public.fail('Needs Knowledge ' || (c.data->>'min_k')); end if;
  if g.money < public.price_of(c) then perform public.fail('Not enough money'); end if;
  update public.game_state set money = money - public.price_of(c), enrolled_id = c.id,
    enrolled_until = now() + make_interval(hours => (c.data->>'hours')::int)
  where run_id = g.run_id;
  perform public.add_log(g.run_id, 'yasmin', 'Enrolled Edris in ' || c.name);
  return public.get_state();
end $$;

create or replace function public.start(p_kind text, p_ref text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare g public.game_state; c public.catalog; mood text; mins int; reward jsonb; pay numeric; f numeric; gain numeric;
        asleep boolean; ill boolean; ends timestamptz; cf public.settings; ch numeric; ct numeric; cfun numeric;
begin
  g := public.player_state();
  if p_kind in ('work','workout','date') and public.is_away(g.run_id) then perform public.fail('Edris is already out'); end if;
  if p_kind in ('study','hobby') and public.bg_busy(g.run_id) then perform public.fail('He''s already busy with something at home'); end if;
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
    if g.home = 'parents' and mins < 600 and (extract(hour from ends at time zone 'America/New_York') >= 23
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

create or replace function public.take_job(p_job text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare g public.game_state; c public.catalog;
begin
  g := public.player_state();
  select * into c from public.catalog where id = p_job and kind = 'job';
  if c is null then perform public.fail('Unknown job'); end if;
  if c.id = any(g.fired_jobs) then perform public.fail('Edris was fired from ' || c.name || '. They won''t take him back.'); end if;
  if g.knowledge < (c.data->>'k')::int or g.creativity < (c.data->>'c')::int or g.strength < (c.data->>'s')::int then
    perform public.fail('Edris doesn''t qualify yet');
  end if;
  if c.data ? 'degree' and not exists (select 1 from public.owned where run_id = g.run_id and item_id = c.data->>'degree') then
    perform public.fail('Needs ' || (select name from public.catalog where id = c.data->>'degree'));
  end if;
  update public.game_state set job_id = c.id, job_missed_h = 0 where run_id = g.run_id;
  perform public.add_log(g.run_id, 'yasmin', 'Edris got a job: ' || c.name);
  return public.get_state();
end $$;

create or replace function public.pay_bill(p_days int default 1) returns jsonb
language plpgsql security definer set search_path = public as $$
declare g public.game_state; rate int; through date;
begin
  g := public.player_state();
  if g.home = 'parents' then perform public.fail('No bills at Mom and Dad''s'); end if;
  rate := public.scaled(case g.home when 'apartment' then 15 else 40 end);
  p_days := greatest(1, least(coalesce(p_days, 1), 4));
  through := greatest(coalesce(g.bills_paid_through, public.et_date(now()) - 1), public.et_date(now()) - 1) + p_days;
  if through > public.et_date(now()) + 3 then perform public.fail('You can prepay up to 3 days ahead'); end if;
  if g.money < rate * p_days then perform public.fail('Not enough money'); end if;
  update public.game_state set money = money - rate * p_days, bills_paid_through = through where run_id = g.run_id;
  perform public.add_log(g.run_id, 'yasmin', 'Paid rent through ' || to_char(through, 'Mon DD'));
  return public.get_state();
end $$;

create or replace function public.feed_cat() returns jsonb
language plpgsql security definer set search_path = public as $$
declare g public.game_state; food int := public.scaled(3);
begin
  g := public.player_state();
  if g.cat_name is null then perform public.fail('No cat yet'); end if;
  if g.cat_fed_on = public.et_date(now()) then perform public.fail(g.cat_name || ' already ate today'); end if;
  if g.money < food then perform public.fail('Cat food costs $' || food); end if;
  update public.game_state set money = money - food, cat_fed_on = public.et_date(now()), fun = public.clamp(fun + 3) where run_id = g.run_id;
  perform public.add_log(g.run_id, 'yasmin', 'Fed ' || g.cat_name);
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
      'past_lives', coalesce((select jsonb_agg(to_jsonb(x) order by id desc) from public.runs x where ended_at is not null), '[]'),
      'settings', (select to_jsonb(x) from public.settings x where id = 1));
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
    'bill', case g.home when 'apartment' then public.scaled(15) when 'house' then public.scaled(40) else 0 end,
    'settings', (select to_jsonb(x) from public.settings x where id = 1),
    'move_in_ready', g.home = 'house' and not g.moved_in and g.fun >= 85,
    'ending_ready', g.moved_in and g.money >= 10000 and g.fun >= 90 and g.hunger >= 70 and g.thirst >= 70,
    'unread', (select count(*) from public.messages where read_at is null and sender <> case public.my_role() when 'player' then 'yasmin' else 'edris' end),
    'past_lives', (select count(*) from public.runs where ended_at is not null),
    'souvenirs', coalesce((select jsonb_agg(distinct c.data->>'souvenir') from public.polaroids p join public.catalog c on c.id = p.date_id
                           where p.run_id = r and c.data ? 'souvenir'), '[]')
  );
end $$;

create or replace function public.dev_settings(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare k text; v numeric;
begin
  if public.my_role() is distinct from 'edris' then perform public.fail('Only Edris can use test tools'); end if;
  foreach k in array array['hunger_rate','thirst_rate','fun_rate','price_food','price_all','pay_rate'] loop
    if p ? k then
      v := greatest(0.25, least(4, (p->>k)::numeric));
      execute format('update public.settings set %I = $1 where id = 1', k) using v;
    end if;
  end loop;
  if p ? 'fire_enabled' then update public.settings set fire_enabled = (p->>'fire_enabled')::boolean where id = 1; end if;
  if p ? 'fire_hours' then update public.settings set fire_hours = greatest(2, least(96, (p->>'fire_hours')::int)) where id = 1; end if;
  if public.current_run() is not null then
    perform public.add_log(public.current_run(), 'edris', 'Test tool: changed game settings');
  end if;
  return public.get_state();
end $$;

revoke execute on function public.price_of(public.catalog), public.scaled(int) from public, anon, authenticated;
revoke execute on function public.dev_settings(jsonb) from public, anon;
grant execute on function public.dev_settings(jsonb) to authenticated;
-- ===== update 5 =====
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
-- ===== update 6 =====
-- Update 6: Skip time test tool for Edris's panel.
-- Paste into Supabase > SQL Editor > New query > Run.

create or replace function public.dev_skip(p_minutes int) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r bigint := public.dev_check(); iv interval; d int;
begin
  -- Fast-forward by moving every clock in this life back, then let the catch-up replay the gap.
  iv := make_interval(mins => greatest(1, least(coalesce(p_minutes, 60), 4320)));
  d := public.et_date(now()) - public.et_date(now() - iv);   -- midnights crossed
  update public.runs set started_at = started_at - iv where id = r;
  update public.game_state set
    last_tick = last_tick - iv,
    poisoned_until = poisoned_until - iv, vitals_paused_until = vitals_paused_until - iv,
    fun_locked_until = fun_locked_until - iv, awake_until = awake_until - iv, enrolled_until = enrolled_until - iv,
    bills_paid_through = bills_paid_through - d, plant_watered_on = plant_watered_on - d, cat_fed_on = cat_fed_on - d
  where run_id = r;
  update public.activities set started_at = started_at - iv, ends_at = ends_at - iv where run_id = r and not done;
  update public.inventory set bought_at = bought_at - iv, spoils_at = spoils_at - iv where run_id = r;
  update public.cravings set posted_at = posted_at - iv, expires_at = expires_at - iv where run_id = r;
  update public.moods set set_at = set_at - iv, expires_at = expires_at - iv where expires_at > now();
  update public.daily_counts set day = day - d where run_id = r and d > 0;
  perform public.add_log(r, 'edris', 'Test tool: skipped ahead ' ||
    case when p_minutes >= 1440 then (p_minutes / 1440) || ' day(s)' when p_minutes >= 60 then (p_minutes / 60) || 'h' else p_minutes || ' min' end);
  return public.get_state();
end $$;

revoke execute on function public.dev_skip(int) from public, anon;
grant execute on function public.dev_skip(int) to authenticated;
-- ===== update 7 =====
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
    if g.home = 'parents' and mins < 600 and (extract(hour from ends at time zone 'America/New_York') >= 23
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

-- ===== update 8 =====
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

-- ===== update 9 =====
create or replace function public.is_night(ts timestamptz) returns boolean
language sql immutable as $$
  select extract(hour from ts at time zone 'America/New_York') >= 22
      or extract(hour from ts at time zone 'America/New_York') < 10 $$;

create or replace function public.catch_up(p_run bigint) returns void
language plpgsql security definer set search_path = public as $$
declare
  s public.game_state;
  t timestamptz; tend timestamptz; nowt timestamptz := now();
  nm timestamptz; a_end timestamptz;
  h numeric; hr numeric; th numeric; fr numeric; extra numeric; m numeric;
  mood text; zeros int; v_cozy int; rotten int; d date; outside boolean; asleep boolean;
  a record; c public.catalog; rnd numeric; cf public.settings; working boolean; dating boolean; jname text;
begin
  select * into s from public.game_state where run_id = p_run for update;
  if not found then return; end if;
  v_cozy := public.cozy(p_run);
  select * into cf from public.settings where id = 1;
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
    -- asleep (10 PM to 10 AM unless she woke him): nothing drains at all
    asleep := public.is_night(t) and (s.awake_until is null or s.awake_until <= t);
    m := case when asleep then 0 else 1 end;
    if s.home = 'apartment' then m := m * 0.95; end if;
    if s.home = 'house' then m := m * 0.9; end if;
    -- left idle at home: Hunger empties in ~5h, Thirst ~6h, Fun ~10h. Out at work, the gym or a date: 4x slower.
    outside := exists (select 1 from public.activities where run_id = p_run and kind in ('work','workout','date') and started_at <= t and ends_at > t);
    if outside then m := m * 0.25; end if;
    hr := 20 * m * cf.hunger_rate; th := 16.7 * m * cf.thirst_rate; fr := 10 * m * cf.fun_rate;
    if mood = 'Hungry' then hr := hr * 1.15; end if;
    if mood in ('Stressed', 'Missing you') then fr := fr * 1.2; end if;
    if s.moved_in then fr := fr * 0.8; end if;
    fr := fr * (1 - least(v_cozy * 0.005, 0.4));
    select count(*) into rotten from public.inventory where run_id = p_run and location = 'fridge' and spoils_at <= t;
    extra := rotten * 1.0;
    if s.enrolled_until is not null and s.enrolled_until > t then extra := extra + 10 / 24.0; end if;
    if asleep then extra := 0; end if;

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

    -- skipping work: after cf.fire_hours awake hours without a shift (dates, trips, sickness and nights don't count), he's fired
    if s.job_id is not null and cf.fire_enabled then
      working := exists (select 1 from public.activities where run_id = p_run and kind = 'work' and started_at <= t and ends_at > t);
      dating := exists (select 1 from public.activities where run_id = p_run and kind = 'date' and started_at <= t and ends_at > t);
      if not working and not dating and not public.is_night(t) and not s.sick
         and (s.vitals_paused_until is null or s.vitals_paused_until <= t) then
        s.job_missed_h := s.job_missed_h + h;
      end if;
      if s.job_missed_h >= cf.fire_hours then
        select name into jname from public.catalog where id = s.job_id;
        s.fired_jobs := array_append(s.fired_jobs, s.job_id);
        s.job_id := null; s.job_missed_h := 0;
        perform public.add_log(p_run, 'game', 'Edris got fired from ' || jname || ' for not showing up. He can''t work there again.');
      end if;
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
    plant_dead = s.plant_dead, earned_total = s.earned_total,
    job_id = s.job_id, job_missed_h = s.job_missed_h, fired_jobs = s.fired_jobs, last_tick = nowt
  where run_id = p_run;
end $$;

create or replace function public.wake_up() returns jsonb
language plpgsql security definer set search_path = public as $$
declare g public.game_state;
begin
  g := public.player_state();
  if not public.is_night(now()) then perform public.fail('He''s already awake'); end if;
  -- awake for the rest of this night: until 10 AM
  update public.game_state set
    awake_until = greatest(now() + interval '1 hour',
      public.et_midnight(public.et_date(now()) + case when extract(hour from now() at time zone 'America/New_York') >= 22 then 1 else 0 end) + interval '10 hours'),
    fun = greatest(0, fun - 5)
  where run_id = g.run_id;
  perform public.add_log(g.run_id, 'yasmin', 'Woke you up (grumpy, -5 Fun)');
  return public.get_state();
end $$;

-- ===== update 10 =====
alter table public.game_state add column if not exists yasmin_paid_on date;

create or replace function public.catch_up(p_run bigint) returns void
language plpgsql security definer set search_path = public as $$
declare
  s public.game_state;
  t timestamptz; tend timestamptz; nowt timestamptz := now();
  nm timestamptz; a_end timestamptz;
  h numeric; hr numeric; th numeric; fr numeric; extra numeric; m numeric;
  mood text; zeros int; v_cozy int; rotten int; d date; outside boolean; asleep boolean; payday timestamptz;
  a record; c public.catalog; rnd numeric; cf public.settings; working boolean; dating boolean; jname text;
begin
  select * into s from public.game_state where run_id = p_run for update;
  if not found then return; end if;
  v_cozy := public.cozy(p_run);
  select * into cf from public.settings where id = 1;
  t := s.last_tick;
  while t < nowt loop
    tend := least(t + interval '15 minutes', nowt);
    select min(ends_at) into a_end from public.activities where run_id = p_run and not done and ends_at > t and ends_at < tend;
    if a_end is not null then tend := a_end; end if;
    if s.enrolled_until is not null and s.enrolled_until > t and s.enrolled_until < tend then tend := s.enrolled_until; end if;
    nm := public.et_midnight(public.et_date(t) + 1);
    if nm > t and nm < tend then tend := nm; end if;
    -- 2 PM Eastern: Yasmin gets home from her nursing shift
    payday := (public.et_date(t)::timestamp + time '14:00') at time zone 'America/New_York';
    if payday > t and payday < tend then tend := payday; end if;

    h := extract(epoch from (tend - t)) / 3600.0;
    mood := public.mood_at(t);
    -- asleep (10 PM to 10 AM unless she woke him): nothing drains at all
    asleep := public.is_night(t) and (s.awake_until is null or s.awake_until <= t);
    m := case when asleep then 0 else 1 end;
    if s.home = 'apartment' then m := m * 0.95; end if;
    if s.home = 'house' then m := m * 0.9; end if;
    -- left idle at home: Hunger empties in ~5h, Thirst ~6h, Fun ~10h. Out at work, the gym or a date: 4x slower.
    outside := exists (select 1 from public.activities where run_id = p_run and kind in ('work','workout','date') and started_at <= t and ends_at > t);
    if outside then m := m * 0.25; end if;
    hr := 20 * m * cf.hunger_rate; th := 16.7 * m * cf.thirst_rate; fr := 10 * m * cf.fun_rate;
    if mood = 'Hungry' then hr := hr * 1.15; end if;
    if mood in ('Stressed', 'Missing you') then fr := fr * 1.2; end if;
    if s.moved_in then fr := fr * 0.8; end if;
    fr := fr * (1 - least(v_cozy * 0.005, 0.4));
    select count(*) into rotten from public.inventory where run_id = p_run and location = 'fridge' and spoils_at <= t;
    extra := rotten * 1.0;
    if s.enrolled_until is not null and s.enrolled_until > t then extra := extra + 10 / 24.0; end if;
    if asleep then extra := 0; end if;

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

    -- skipping work: after cf.fire_hours awake hours without a shift (dates, trips, sickness and nights don't count), he's fired
    if s.job_id is not null and cf.fire_enabled then
      working := exists (select 1 from public.activities where run_id = p_run and kind = 'work' and started_at <= t and ends_at > t);
      dating := exists (select 1 from public.activities where run_id = p_run and kind = 'date' and started_at <= t and ends_at > t);
      if not working and not dating and not public.is_night(t) and not s.sick
         and (s.vitals_paused_until is null or s.vitals_paused_until <= t) then
        s.job_missed_h := s.job_missed_h + h;
      end if;
      if s.job_missed_h >= cf.fire_hours then
        select name into jname from public.catalog where id = s.job_id;
        s.fired_jobs := array_append(s.fired_jobs, s.job_id);
        s.job_id := null; s.job_missed_h := 0;
        perform public.add_log(p_run, 'game', 'Edris got fired from ' || jname || ' for not showing up. He can''t work there again.');
      end if;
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

    -- Yasmin's paycheck: $100 every day at 2 PM
    if tend = payday then
      s.money := s.money + 100;
      s.yasmin_paid_on := public.et_date(tend);
      perform public.add_log(p_run, 'game', 'Yasmin got home from her nursing shift and added $100');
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
    plant_dead = s.plant_dead, earned_total = s.earned_total,
    job_id = s.job_id, job_missed_h = s.job_missed_h, fired_jobs = s.fired_jobs,
    yasmin_paid_on = s.yasmin_paid_on, last_tick = nowt
  where run_id = p_run;
end $$;

notify pgrst, 'reload schema';
