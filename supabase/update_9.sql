-- Update 9: sleeping pauses all drain; night is 10 PM to 10 AM; waking him keeps him up until 10 AM.
-- Paste into Supabase > SQL Editor > New query > Run.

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

notify pgrst, 'reload schema';
