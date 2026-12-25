-- =====================================================================
--  EDRIS & YASMIN — Supabase setup
--  Paste this whole file into Supabase > SQL Editor > New query > Run.
--  Run it ONCE on a new project.
-- =====================================================================

-- ---------- Tables ----------------------------------------------------
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  role text not null check (role in ('player','edris')),
  display_name text not null
);

create table public.catalog (
  id text primary key,
  kind text not null,
  name text not null,
  price int not null default 0,
  sort int not null default 0,
  data jsonb not null default '{}'
);

create table public.runs (
  id bigint generated always as identity primary key,
  started_at timestamptz not null default now(),
  ended_at timestamptz,
  end_reason text check (end_reason in ('died','evicted','won')),
  summary jsonb
);

create table public.game_state (
  run_id bigint primary key references public.runs(id) on delete cascade,
  money int not null default 0,
  hunger numeric not null default 80,
  thirst numeric not null default 80,
  fun numeric not null default 70,
  knowledge int not null default 0,
  creativity int not null default 0,
  strength int not null default 0,
  library_k int not null default 0,
  home text not null default 'parents' check (home in ('parents','apartment','house')),
  moved_in boolean not null default false,
  job_id text references public.catalog(id),
  best_job_id text references public.catalog(id),
  bills_paid_through date,
  sick boolean not null default false,
  poisoned_until timestamptz,
  vitals_paused_until timestamptz,
  fun_locked_until timestamptz,
  awake_until timestamptz,
  enrolled_id text references public.catalog(id),
  enrolled_until timestamptz,
  plant_stage int not null default 0,
  plant_watered_on date,
  plant_dead boolean not null default false,
  cat_name text,
  cat_fed_on date,
  last_date_id text,
  canned_streak int not null default 0,
  canned_meals int not null default 0,
  earned_total int not null default 0,
  job_missed_h numeric not null default 0,
  fired_jobs text[] not null default '{}',
  yasmin_paid_on date,
  last_tick timestamptz not null default now()
);

-- Edris's tuning knobs (one row). Multipliers: 1 = normal.
create table public.settings (
  id int primary key default 1 check (id = 1),
  hunger_rate numeric not null default 1,
  thirst_rate numeric not null default 1,
  fun_rate numeric not null default 1,
  price_food numeric not null default 1,
  price_all numeric not null default 1,
  pay_rate numeric not null default 1,
  fire_enabled boolean not null default true,
  fire_hours int not null default 12
);
insert into public.settings default values;

create table public.activities (
  id bigint generated always as identity primary key,
  run_id bigint not null references public.runs(id) on delete cascade,
  kind text not null check (kind in ('work','workout','study','hobby','date')),
  ref_id text not null references public.catalog(id),
  started_at timestamptz not null default now(),
  ends_at timestamptz not null,
  reward jsonb not null default '{}',
  done boolean not null default false
);
create index on public.activities (run_id, done, ends_at);

create table public.inventory (
  id bigint generated always as identity primary key,
  run_id bigint not null references public.runs(id) on delete cascade,
  item_id text not null references public.catalog(id),
  location text not null check (location in ('fridge','pantry')),
  bought_at timestamptz not null default now(),
  spoils_at timestamptz
);
create index on public.inventory (run_id);

create table public.owned (
  run_id bigint not null references public.runs(id) on delete cascade,
  item_id text not null references public.catalog(id),
  acquired_at timestamptz not null default now(),
  primary key (run_id, item_id)
);

create table public.daily_counts (
  run_id bigint not null references public.runs(id) on delete cascade,
  day date not null,
  key text not null,
  n int not null default 0,
  primary key (run_id, day, key)
);

create table public.moods (
  id bigint generated always as identity primary key,
  mood text not null check (mood in ('Happy','In love','Hungry','Tired','Sick','Stressed','Bored','Missing you','Grumpy')),
  set_at timestamptz not null default now(),
  expires_at timestamptz not null
);

create table public.cravings (
  id bigint generated always as identity primary key,
  run_id bigint not null references public.runs(id) on delete cascade,
  item_id text not null references public.catalog(id),
  posted_at timestamptz not null default now(),
  expires_at timestamptz not null,
  fulfilled_at timestamptz
);

create table public.messages (
  id bigint generated always as identity primary key,
  sender text not null check (sender in ('edris','yasmin')),
  body text not null check (char_length(body) between 1 and 500),
  created_at timestamptz not null default now(),
  read_at timestamptz
);

create table public.polaroids (
  id bigint generated always as identity primary key,
  run_id bigint not null references public.runs(id) on delete cascade,
  date_id text not null references public.catalog(id),
  taken_at timestamptz not null default now()
);

create table public.log (
  id bigint generated always as identity primary key,
  run_id bigint references public.runs(id) on delete cascade,
  actor text not null,
  text text not null,
  created_at timestamptz not null default now()
);
create index on public.log (created_at desc);

-- ---------- Catalog: every job, food, course, gym, hobby, date, decor item and home ----------
insert into public.catalog (id, kind, name, price, sort, data) values
('janitor', 'job', 'Janitor', 0, 0, '{"tier": 1, "minutes": 10, "pay": 5, "max_day": 12, "k": 0, "c": 0, "s": 0}'::jsonb),
('mcdonalds', 'job', 'McDonald''s', 0, 1, '{"tier": 1, "minutes": 10, "pay": 6, "max_day": 10, "k": 0, "c": 0, "s": 0}'::jsonb),
('qamaria', 'job', 'Qamaria Coffee', 0, 2, '{"tier": 1, "minutes": 10, "pay": 7, "max_day": 8, "k": 0, "c": 0, "s": 0}'::jsonb),
('cashier', 'job', 'Cashier', 0, 3, '{"tier": 2, "minutes": 20, "pay": 14, "max_day": 9, "k": 5, "c": 0, "s": 0}'::jsonb),
('dog_walker', 'job', 'Dog Walker', 0, 4, '{"tier": 2, "minutes": 20, "pay": 14, "max_day": 9, "k": 0, "c": 0, "s": 5}'::jsonb),
('bagger', 'job', 'Grocery Bagger', 0, 5, '{"tier": 2, "minutes": 20, "pay": 15, "max_day": 9, "k": 0, "c": 0, "s": 8}'::jsonb),
('retail', 'job', 'Retail Associate', 0, 6, '{"tier": 2, "minutes": 20, "pay": 15, "max_day": 9, "k": 5, "c": 5, "s": 0}'::jsonb),
('barista', 'job', 'Barista', 0, 7, '{"tier": 2, "minutes": 30, "pay": 21, "max_day": 8, "k": 5, "c": 8, "s": 0}'::jsonb),
('street_artist', 'job', 'Street Artist', 0, 8, '{"tier": 2, "minutes": 30, "pay": 22, "max_day": 8, "k": 0, "c": 12, "s": 0}'::jsonb),
('delivery', 'job', 'Delivery Driver', 0, 9, '{"tier": 2, "minutes": 30, "pay": 23, "max_day": 8, "k": 8, "c": 0, "s": 10}'::jsonb),
('lifeguard', 'job', 'Lifeguard', 0, 10, '{"tier": 2, "minutes": 30, "pay": 24, "max_day": 8, "k": 0, "c": 0, "s": 15}'::jsonb),
('tutor', 'job', 'Tutor', 0, 11, '{"tier": 2, "minutes": 30, "pay": 24, "max_day": 8, "k": 15, "c": 0, "s": 0}'::jsonb),
('dental_recep', 'job', 'Dental Receptionist', 0, 12, '{"tier": 3, "minutes": 60, "pay": 70, "max_day": 5, "k": 20, "c": 0, "s": 0}'::jsonb),
('line_cook', 'job', 'Line Cook', 0, 13, '{"tier": 3, "minutes": 60, "pay": 70, "max_day": 5, "k": 0, "c": 15, "s": 15}'::jsonb),
('bank_teller', 'job', 'Bank Teller', 0, 14, '{"tier": 3, "minutes": 60, "pay": 80, "max_day": 5, "k": 25, "c": 0, "s": 0}'::jsonb),
('forklift', 'job', 'Forklift Operator', 0, 15, '{"tier": 3, "minutes": 60, "pay": 78, "max_day": 5, "k": 10, "c": 0, "s": 25}'::jsonb),
('photographer', 'job', 'Photographer', 0, 16, '{"tier": 3, "minutes": 60, "pay": 78, "max_day": 5, "k": 0, "c": 25, "s": 0}'::jsonb),
('social_media', 'job', 'Social Media Manager', 0, 17, '{"tier": 3, "minutes": 60, "pay": 82, "max_day": 5, "k": 15, "c": 25, "s": 0}'::jsonb),
('mechanic', 'job', 'Mechanic', 0, 18, '{"tier": 3, "minutes": 60, "pay": 85, "max_day": 5, "k": 20, "c": 0, "s": 25}'::jsonb),
('elec_apprentice', 'job', 'Electrician Apprentice', 0, 19, '{"tier": 3, "minutes": 60, "pay": 85, "max_day": 5, "k": 20, "c": 0, "s": 20}'::jsonb),
('graphic_designer', 'job', 'Graphic Designer', 0, 20, '{"tier": 3, "minutes": 60, "pay": 88, "max_day": 5, "k": 15, "c": 30, "s": 0}'::jsonb),
('personal_trainer', 'job', 'Personal Trainer', 0, 21, '{"tier": 3, "minutes": 60, "pay": 90, "max_day": 5, "k": 10, "c": 0, "s": 35}'::jsonb),
('real_estate', 'job', 'Real Estate Agent', 0, 22, '{"tier": 4, "minutes": 120, "pay": 250, "max_day": 4, "k": 35, "c": 20, "s": 0}'::jsonb),
('tattoo', 'job', 'Tattoo Artist', 0, 23, '{"tier": 4, "minutes": 120, "pay": 255, "max_day": 4, "k": 0, "c": 45, "s": 0}'::jsonb),
('chef', 'job', 'Chef', 0, 24, '{"tier": 4, "minutes": 120, "pay": 260, "max_day": 4, "k": 0, "c": 40, "s": 20}'::jsonb),
('teacher', 'job', 'Teacher', 0, 25, '{"tier": 4, "minutes": 120, "pay": 260, "max_day": 4, "k": 50, "c": 15, "s": 0, "degree": "bachelors"}'::jsonb),
('plumber', 'job', 'Plumber', 0, 26, '{"tier": 4, "minutes": 120, "pay": 270, "max_day": 4, "k": 30, "c": 0, "s": 40, "degree": "trade_cert"}'::jsonb),
('electrician', 'job', 'Electrician', 0, 27, '{"tier": 4, "minutes": 120, "pay": 275, "max_day": 4, "k": 35, "c": 0, "s": 35, "degree": "trade_cert"}'::jsonb),
('police', 'job', 'Police Officer', 0, 28, '{"tier": 4, "minutes": 120, "pay": 275, "max_day": 4, "k": 30, "c": 0, "s": 45}'::jsonb),
('paralegal', 'job', 'Paralegal', 0, 29, '{"tier": 4, "minutes": 120, "pay": 280, "max_day": 4, "k": 45, "c": 0, "s": 0}'::jsonb),
('firefighter', 'job', 'Firefighter', 0, 30, '{"tier": 4, "minutes": 120, "pay": 285, "max_day": 4, "k": 25, "c": 0, "s": 50}'::jsonb),
('web_dev', 'job', 'Web Developer', 0, 31, '{"tier": 4, "minutes": 120, "pay": 300, "max_day": 4, "k": 45, "c": 30, "s": 0}'::jsonb),
('detective', 'job', 'Detective', 0, 32, '{"tier": 5, "minutes": 180, "pay": 900, "max_day": 3, "k": 55, "c": 0, "s": 45}'::jsonb),
('music_producer', 'job', 'Music Producer', 0, 33, '{"tier": 5, "minutes": 180, "pay": 920, "max_day": 3, "k": 30, "c": 65, "s": 0}'::jsonb),
('nurse', 'job', 'Registered Nurse', 0, 34, '{"tier": 5, "minutes": 180, "pay": 1000, "max_day": 3, "k": 60, "c": 0, "s": 25, "degree": "nursing"}'::jsonb),
('accountant', 'job', 'Accountant', 0, 35, '{"tier": 5, "minutes": 180, "pay": 960, "max_day": 3, "k": 65, "c": 0, "s": 0}'::jsonb),
('architect', 'job', 'Architect', 0, 36, '{"tier": 5, "minutes": 180, "pay": 1020, "max_day": 3, "k": 60, "c": 50, "s": 0}'::jsonb),
('software_eng', 'job', 'Software Engineer', 0, 37, '{"tier": 5, "minutes": 180, "pay": 1050, "max_day": 3, "k": 65, "c": 35, "s": 0}'::jsonb),
('pilot', 'job', 'Pilot', 0, 38, '{"tier": 5, "minutes": 180, "pay": 1080, "max_day": 3, "k": 60, "c": 0, "s": 35}'::jsonb),
('pharmacist', 'job', 'Pharmacist', 0, 39, '{"tier": 5, "minutes": 180, "pay": 1100, "max_day": 3, "k": 75, "c": 0, "s": 0}'::jsonb),
('pro_athlete', 'job', 'Pro Athlete', 0, 40, '{"tier": 5, "minutes": 180, "pay": 1150, "max_day": 3, "k": 0, "c": 0, "s": 80}'::jsonb),
('film_director', 'job', 'Film Director', 0, 41, '{"tier": 6, "minutes": 240, "pay": 2300, "max_day": 2, "k": 45, "c": 85, "s": 0, "degree": "film_school"}'::jsonb),
('lawyer', 'job', 'Lawyer', 0, 42, '{"tier": 6, "minutes": 240, "pay": 2400, "max_day": 2, "k": 80, "c": 30, "s": 0, "degree": "law_school"}'::jsonb),
('professor', 'job', 'Professor', 0, 43, '{"tier": 6, "minutes": 240, "pay": 2400, "max_day": 2, "k": 90, "c": 40, "s": 0, "degree": "phd"}'::jsonb),
('dentist', 'job', 'Dentist', 0, 44, '{"tier": 6, "minutes": 240, "pay": 2500, "max_day": 2, "k": 85, "c": 0, "s": 20, "degree": "med_school"}'::jsonb),
('mech_engineer', 'job', 'Mechanical Engineer', 0, 45, '{"tier": 6, "minutes": 240, "pay": 2500, "max_day": 2, "k": 80, "c": 40, "s": 20}'::jsonb),
('doctor', 'job', 'Doctor', 0, 46, '{"tier": 6, "minutes": 240, "pay": 2600, "max_day": 2, "k": 85, "c": 0, "s": 20, "degree": "med_school"}'::jsonb),
('founder', 'job', 'Startup Founder', 0, 47, '{"tier": 7, "minutes": 240, "pay": 3400, "max_day": 2, "k": 80, "c": 90, "s": 30}'::jsonb),
('surgeon', 'job', 'Surgeon', 0, 48, '{"tier": 7, "minutes": 240, "pay": 3800, "max_day": 2, "k": 98, "c": 0, "s": 40, "degree": "med_school"}'::jsonb),
('astronaut', 'job', 'Astronaut', 0, 49, '{"tier": 7, "minutes": 240, "pay": 4000, "max_day": 2, "k": 95, "c": 30, "s": 75, "degree": "masters"}'::jsonb),
('cup_ramen', 'food', 'Cup ramen', 1, 0, '{"hunger": 15, "thirst": 0, "fun": -2, "canned": true}'::jsonb),
('canned_beans', 'food', 'Canned beans', 1, 1, '{"hunger": 15, "thirst": 0, "fun": -4, "canned": true}'::jsonb),
('canned_soup', 'food', 'Canned soup', 2, 2, '{"hunger": 20, "thirst": 0, "fun": -3, "canned": true}'::jsonb),
('canned_tuna', 'food', 'Canned tuna', 2, 3, '{"hunger": 20, "thirst": 0, "fun": -3, "canned": true}'::jsonb),
('spam', 'food', 'Spam', 3, 4, '{"hunger": 25, "thirst": 0, "fun": -2, "canned": true}'::jsonb),
('banana', 'food', 'Banana', 1, 5, '{"hunger": 10, "thirst": 0, "fun": 0, "spoil_h": 48, "canned": false}'::jsonb),
('pbj', 'food', 'PB&J', 2, 6, '{"hunger": 25, "thirst": 0, "fun": 0, "spoil_h": 24, "canned": false}'::jsonb),
('hot_dog', 'food', 'Hot dog', 3, 7, '{"hunger": 25, "thirst": 0, "fun": 2, "spoil_h": 12, "canned": false}'::jsonb),
('frozen_pizza', 'food', 'Frozen pizza', 5, 8, '{"hunger": 35, "thirst": 0, "fun": 2, "spoil_h": 72, "canned": false}'::jsonb),
('burger_meal', 'food', 'Burger meal', 6, 9, '{"hunger": 40, "thirst": 0, "fun": 3, "spoil_h": 6, "canned": false}'::jsonb),
('tacos', 'food', 'Tacos', 9, 10, '{"hunger": 45, "thirst": 0, "fun": 8, "spoil_h": 8, "canned": false}'::jsonb),
('chicken_meal', 'food', 'Chicken sandwich meal', 10, 11, '{"hunger": 45, "thirst": 0, "fun": 8, "spoil_h": 8, "canned": false}'::jsonb),
('rice_bowl', 'food', 'Chicken and rice bowl', 10, 12, '{"hunger": 50, "thirst": 0, "fun": 5, "spoil_h": 24, "canned": false}'::jsonb),
('shawarma', 'food', 'Shawarma plate', 12, 13, '{"hunger": 55, "thirst": 0, "fun": 10, "spoil_h": 12, "canned": false}'::jsonb),
('pho', 'food', 'Pho', 14, 14, '{"hunger": 55, "thirst": 0, "fun": 10, "spoil_h": 8, "canned": false}'::jsonb),
('mandi', 'food', 'Mandi', 18, 15, '{"hunger": 70, "thirst": 0, "fun": 15, "spoil_h": 12, "canned": false}'::jsonb),
('pizza', 'food', 'Whole pizza', 20, 16, '{"hunger": 80, "thirst": 0, "fun": 15, "spoil_h": 24, "canned": false}'::jsonb),
('sushi', 'food', 'Sushi platter', 35, 17, '{"hunger": 70, "thirst": 0, "fun": 25, "spoil_h": 6, "canned": false}'::jsonb),
('steak', 'food', 'Steak dinner', 60, 18, '{"hunger": 90, "thirst": 0, "fun": 30, "spoil_h": 6, "canned": false}'::jsonb),
('lobster', 'food', 'Lobster', 120, 19, '{"hunger": 90, "thirst": 0, "fun": 40, "spoil_h": 4, "canned": false}'::jsonb),
('wagyu', 'food', 'Wagyu', 300, 20, '{"hunger": 100, "thirst": 0, "fun": 60, "spoil_h": 3, "canned": false}'::jsonb),
('tasting_menu', 'food', 'Chef''s tasting menu', 500, 21, '{"hunger": 100, "thirst": 0, "fun": 80, "spoil_h": 2, "canned": false}'::jsonb),
('ice_cream', 'food', 'Ice cream', 4, 22, '{"hunger": 5, "thirst": 0, "fun": 10, "spoil_h": 72, "canned": false}'::jsonb),
('cake', 'food', 'Cake slice', 6, 23, '{"hunger": 10, "thirst": 0, "fun": 12, "spoil_h": 24, "canned": false}'::jsonb),
('kunafa', 'food', 'Kunafa', 12, 24, '{"hunger": 15, "thirst": 0, "fun": 20, "spoil_h": 24, "canned": false}'::jsonb),
('bottled_water', 'drink', 'Bottled water', 1, 0, '{"hunger": 0, "thirst": 25, "fun": 0, "canned": false}'::jsonb),
('soda', 'drink', 'Soda', 2, 1, '{"hunger": 0, "thirst": 20, "fun": 4, "canned": false}'::jsonb),
('gatorade', 'drink', 'Gatorade', 2, 2, '{"hunger": 0, "thirst": 30, "fun": 2, "canned": false}'::jsonb),
('coconut_water', 'drink', 'Coconut water', 4, 3, '{"hunger": 0, "thirst": 30, "fun": 4, "spoil_h": 48, "canned": false}'::jsonb),
('karak', 'drink', 'Karak chai', 4, 4, '{"hunger": 0, "thirst": 25, "fun": 10, "spoil_h": 6, "canned": false}'::jsonb),
('iced_coffee', 'drink', 'Iced coffee', 5, 5, '{"hunger": 0, "thirst": 25, "fun": 8, "spoil_h": 8, "canned": false}'::jsonb),
('qamaria_coffee', 'drink', 'Qamaria coffee', 6, 6, '{"hunger": 0, "thirst": 25, "fun": 12, "spoil_h": 6, "canned": false}'::jsonb),
('boba', 'drink', 'Boba', 7, 7, '{"hunger": 0, "thirst": 30, "fun": 12, "spoil_h": 8, "canned": false}'::jsonb),
('smoothie', 'drink', 'Smoothie', 8, 8, '{"hunger": 5, "thirst": 35, "fun": 10, "spoil_h": 6, "canned": false}'::jsonb),
('matcha', 'drink', 'Matcha latte', 8, 9, '{"hunger": 0, "thirst": 30, "fun": 12, "spoil_h": 6, "canned": false}'::jsonb),
('fresh_juice', 'drink', 'Fresh juice', 9, 10, '{"hunger": 0, "thirst": 40, "fun": 10, "spoil_h": 24, "canned": false}'::jsonb),
('mocktail', 'drink', 'Fancy mocktail', 15, 11, '{"hunger": 0, "thirst": 35, "fun": 18, "spoil_h": 4, "canned": false}'::jsonb),
('medicine', 'medicine', 'Stomach medicine', 15, 0, '{}'::jsonb),
('library', 'study', 'Library book', 2, 0, '{"minutes": 30, "k": 1, "max_day": 3, "lifetime": 15}'::jsonb),
('free_cc', 'course', 'Free online course', 0, 0, '{"hours": 4, "k": 8, "c": 0, "s": 0, "min_k": 0}'::jsonb),
('associates', 'course', 'Associate''s degree', 80, 1, '{"hours": 6, "k": 15, "c": 0, "s": 0, "min_k": 10}'::jsonb),
('trade_cert', 'course', 'Trade school cert', 250, 2, '{"hours": 6, "k": 10, "c": 0, "s": 5, "requires": "associates", "min_k": 0}'::jsonb),
('bootcamp', 'course', 'Coding bootcamp', 700, 3, '{"hours": 12, "k": 12, "c": 10, "s": 0, "requires": "associates", "min_k": 0}'::jsonb),
('bachelors', 'course', 'Bachelor''s degree', 300, 4, '{"hours": 12, "k": 20, "c": 0, "s": 0, "requires": "associates", "min_k": 0}'::jsonb),
('nursing', 'course', 'Nursing license', 200, 5, '{"hours": 6, "k": 8, "c": 0, "s": 0, "requires": "bachelors", "min_k": 0}'::jsonb),
('masters', 'course', 'Master''s degree', 800, 6, '{"hours": 12, "k": 15, "c": 0, "s": 0, "requires": "bachelors", "min_k": 0}'::jsonb),
('med_school', 'course', 'Med school', 1500, 7, '{"hours": 12, "k": 25, "c": 0, "s": 0, "requires": "bachelors", "min_k": 0}'::jsonb),
('law_school', 'course', 'Law school', 1400, 8, '{"hours": 12, "k": 22, "c": 0, "s": 0, "requires": "bachelors", "min_k": 0}'::jsonb),
('phd', 'course', 'PhD', 1500, 9, '{"hours": 12, "k": 20, "c": 10, "s": 0, "requires": "masters", "min_k": 0}'::jsonb),
('art_course', 'course', 'Art school course', 900, 10, '{"hours": 12, "k": 0, "c": 15, "s": 0, "min_k": 0}'::jsonb),
('film_school', 'course', 'Film school', 2000, 11, '{"hours": 18, "k": 0, "c": 20, "s": 0, "requires": "art_course", "min_k": 0}'::jsonb),
('gym_park', 'gym', 'Park workout', 0, 0, '{"minutes": 30, "s": 1, "fun": 0, "max_day": 3, "thirst_cost": 8}'::jsonb),
('gym_pf', 'gym', 'Planet Fitness', 30, 1, '{"minutes": 60, "s": 2, "fun": 0, "max_day": 3, "thirst_cost": 12}'::jsonb),
('gym_ymca', 'gym', 'YMCA', 120, 2, '{"minutes": 60, "s": 4, "fun": 5, "max_day": 2, "thirst_cost": 12}'::jsonb),
('gym_boxing', 'gym', 'Boxing gym', 200, 3, '{"minutes": 60, "s": 3, "fun": 8, "max_day": 1, "thirst_cost": 14}'::jsonb),
('gym_climb', 'gym', 'Rock climbing', 60, 4, '{"minutes": 60, "s": 2, "fun": 10, "max_day": 1, "thirst_cost": 12}'::jsonb),
('gym_pro', 'gym', 'Pro gym', 500, 5, '{"minutes": 90, "s": 6, "fun": 0, "max_day": 2, "thirst_cost": 16}'::jsonb),
('sketchbook', 'gear', 'Sketchbook', 10, 0, '{"c": 2}'::jsonb),
('console', 'gear', 'Game console', 150, 1, '{"c": 5}'::jsonb),
('guitar', 'gear', 'Guitar', 120, 2, '{"c": 3}'::jsonb),
('camera', 'gear', 'Camera', 300, 3, '{"c": 6}'::jsonb),
('tablet', 'gear', 'Drawing tablet', 400, 4, '{"c": 8}'::jsonb),
('music_software', 'gear', 'Music software', 300, 5, '{"c": 6}'::jsonb),
('doodle', 'hobby', 'Doodling', 0, 0, '{"minutes": 15, "c": 1, "fun": 0, "max_day": 2}'::jsonb),
('sketching', 'hobby', 'Sketching', 0, 1, '{"minutes": 30, "c": 2, "fun": 0, "max_day": 2, "gear": "sketchbook"}'::jsonb),
('painting', 'hobby', 'Paint a canvas', 20, 2, '{"minutes": 60, "c": 3, "fun": 5, "max_day": 2}'::jsonb),
('gaming', 'hobby', 'Gaming session', 0, 3, '{"minutes": 60, "c": 1, "fun": 15, "max_day": 3, "gear": "console"}'::jsonb),
('guitar_lesson', 'hobby', 'Guitar lesson', 25, 4, '{"minutes": 60, "c": 3, "fun": 0, "max_day": 1, "gear": "guitar"}'::jsonb),
('pottery', 'hobby', 'Pottery class', 40, 5, '{"minutes": 90, "c": 4, "fun": 10, "max_day": 1}'::jsonb),
('photo_walk', 'hobby', 'Photo walk', 0, 6, '{"minutes": 45, "c": 2, "fun": 0, "max_day": 2, "gear": "camera"}'::jsonb),
('digital_art', 'hobby', 'Digital art', 0, 7, '{"minutes": 60, "c": 4, "fun": 0, "max_day": 2, "gear": "tablet"}'::jsonb),
('make_beat', 'hobby', 'Make a beat', 0, 8, '{"minutes": 60, "c": 4, "fun": 0, "max_day": 2, "gear": "music_software"}'::jsonb),
('park_walk', 'date', 'Walk in the park', 0, 0, '{"minutes": 20, "fun": 12, "hunger": 0, "thirst": 0, "once_per_day": true}'::jsonb),
('stargazing', 'date', 'Stargazing', 0, 1, '{"minutes": 30, "fun": 15, "hunger": 0, "thirst": 0, "evening_only": true, "once_per_day": true}'::jsonb),
('netflix', 'date', 'Netflix night', 3, 2, '{"minutes": 30, "fun": 15, "hunger": 0, "thirst": 0}'::jsonb),
('board_games', 'date', 'Board game night', 5, 3, '{"minutes": 30, "fun": 18, "hunger": 0, "thirst": 0}'::jsonb),
('picnic', 'date', 'Picnic', 8, 4, '{"minutes": 45, "fun": 20, "hunger": 10, "thirst": 0}'::jsonb),
('ice_cream_date', 'date', 'Ice cream date', 8, 5, '{"minutes": 20, "fun": 18, "hunger": 0, "thirst": 0}'::jsonb),
('arcade', 'date', 'Arcade', 15, 6, '{"minutes": 45, "fun": 22, "hunger": 0, "thirst": 0}'::jsonb),
('movies', 'date', 'Movies', 20, 7, '{"minutes": 60, "fun": 25, "hunger": 0, "thirst": 0}'::jsonb),
('bowling', 'date', 'Bowling', 25, 8, '{"minutes": 60, "fun": 28, "hunger": 0, "thirst": 0}'::jsonb),
('mini_golf', 'date', 'Mini golf', 25, 9, '{"minutes": 60, "fun": 28, "hunger": 0, "thirst": 0}'::jsonb),
('karaoke', 'date', 'Karaoke', 30, 10, '{"minutes": 60, "fun": 30, "hunger": 0, "thirst": 0}'::jsonb),
('paint_sip', 'date', 'Paint and sip', 45, 11, '{"minutes": 90, "fun": 30, "hunger": 0, "thirst": 0, "c": 2}'::jsonb),
('pottery_date', 'date', 'Pottery date', 60, 12, '{"minutes": 90, "fun": 35, "hunger": 0, "thirst": 0, "c": 3}'::jsonb),
('escape_room', 'date', 'Escape room', 70, 13, '{"minutes": 60, "fun": 40, "hunger": 0, "thirst": 0}'::jsonb),
('fancy_dinner', 'date', 'Fancy dinner', 120, 14, '{"minutes": 120, "fun": 45, "hunger": 60, "thirst": 40}'::jsonb),
('concert', 'date', 'Concert', 200, 15, '{"minutes": 180, "fun": 50, "hunger": 0, "thirst": 0}'::jsonb),
('theme_park', 'date', 'Theme park', 300, 16, '{"minutes": 240, "fun": 60, "hunger": 0, "thirst": 0}'::jsonb),
('spa', 'date', 'Spa day', 350, 17, '{"minutes": 180, "fun": 55, "hunger": 0, "thirst": 0}'::jsonb),
('grill_night', 'date', 'Backyard grill night', 30, 18, '{"minutes": 90, "fun": 30, "hunger": 40, "thirst": 20, "house_only": true}'::jsonb),
('smores', 'date', 'S''mores by the fire pit', 10, 19, '{"minutes": 60, "fun": 28, "hunger": 10, "thirst": 0, "house_only": true, "needs": "fire_pit"}'::jsonb),
('cabin', 'date', 'Cabin weekend', 800, 20, '{"minutes": 240, "fun": 80, "hunger": 0, "thirst": 0, "pause": true, "souvenir": "Cabin keychain"}'::jsonb),
('miami', 'date', 'Miami beach trip', 1200, 21, '{"minutes": 480, "fun": 90, "hunger": 0, "thirst": 0, "pause": true, "souvenir": "Flamingo"}'::jsonb),
('nyc', 'date', 'NYC weekend', 1500, 22, '{"minutes": 480, "fun": 100, "hunger": 0, "thirst": 0, "pause": true, "souvenir": "Snow globe"}'::jsonb),
('paris', 'date', 'Paris', 3500, 23, '{"minutes": 720, "fun": 100, "hunger": 0, "thirst": 0, "pause": true, "lock_h": 24, "souvenir": "Mini Eiffel Tower"}'::jsonb),
('japan', 'date', 'Japan', 4500, 24, '{"minutes": 720, "fun": 100, "hunger": 0, "thirst": 0, "pause": true, "lock_h": 24, "souvenir": "Lucky cat"}'::jsonb),
('maldives', 'date', 'Maldives', 6000, 25, '{"minutes": 720, "fun": 100, "hunger": 0, "thirst": 0, "pause": true, "lock_h": 48, "souvenir": "Seashell"}'::jsonb),
('flowers', 'gift', 'Flowers', 25, 0, '{"fun": 15}'::jsonb),
('chocolate', 'gift', 'Chocolate', 15, 1, '{"fun": 10}'::jsonb),
('teddy', 'gift', 'Teddy bear', 40, 2, '{"fun": 20}'::jsonb),
('jewelry', 'gift', 'Jewelry', 250, 3, '{"fun": 40}'::jsonb),
('plant', 'decor', 'Small plant', 5, 0, '{"fun": 5, "cozy": 1, "house_only": false}'::jsonb),
('posters', 'decor', 'Posters', 8, 1, '{"fun": 5, "cozy": 1, "house_only": false}'::jsonb),
('led_lights', 'decor', 'LED strip lights', 15, 2, '{"fun": 8, "cozy": 2, "house_only": false}'::jsonb),
('rug', 'decor', 'Rug', 25, 3, '{"fun": 8, "cozy": 2, "house_only": false}'::jsonb),
('lava_lamp', 'decor', 'Lava lamp', 20, 4, '{"fun": 10, "cozy": 2, "house_only": false}'::jsonb),
('bean_bag', 'decor', 'Bean bag', 40, 5, '{"fun": 10, "cozy": 3, "house_only": false}'::jsonb),
('fairy_lights', 'decor', 'Fairy lights', 30, 6, '{"fun": 10, "cozy": 3, "house_only": false}'::jsonb),
('monstera', 'decor', 'Big monstera', 60, 7, '{"fun": 12, "cozy": 3, "house_only": false}'::jsonb),
('record_player', 'decor', 'Record player', 150, 8, '{"fun": 15, "cozy": 4, "house_only": false}'::jsonb),
('bookshelf', 'decor', 'Bookshelf', 120, 9, '{"fun": 10, "cozy": 3, "house_only": false}'::jsonb),
('aquarium', 'decor', 'Aquarium', 300, 10, '{"fun": 20, "cozy": 5, "house_only": false}'::jsonb),
('neon_sign', 'decor', 'E and Y neon sign', 250, 11, '{"fun": 25, "cozy": 5, "house_only": false}'::jsonb),
('fire_pit', 'decor', 'Fire pit', 500, 12, '{"fun": 25, "cozy": 6, "house_only": true}'::jsonb),
('hammock', 'decor', 'Hammock', 400, 13, '{"fun": 20, "cozy": 5, "house_only": true}'::jsonb),
('cat', 'decor', 'Adopt a Ragdoll cat', 800, 14, '{"fun": 30, "cozy": 8, "house_only": true}'::jsonb),
('fridge_std', 'fridge', 'Fridge', 80, 0, '{"slots": 12, "slower_spoil": false}'::jsonb),
('fridge_big', 'fridge', 'Big fridge', 300, 1, '{"slots": 20, "slower_spoil": false}'::jsonb),
('fridge_smart', 'fridge', 'Smart fridge', 1000, 2, '{"slots": 30, "slower_spoil": true}'::jsonb),
('apartment', 'home', 'Apartment', 600, 1, '{"bill": 15, "decor_slots": 8}'::jsonb),
('house', 'home', 'House', 3500, 2, '{"bill": 40, "decor_slots": 14}'::jsonb);


-- ---------- Small helpers --------------------------------------------
create function public.et_date(ts timestamptz) returns date
language sql immutable as $$ select (ts at time zone 'America/New_York')::date $$;

create function public.et_midnight(d date) returns timestamptz
language sql immutable as $$ select (d::timestamp) at time zone 'America/New_York' $$;

create function public.is_night(ts timestamptz) returns boolean
language sql immutable as $$
  select extract(hour from ts at time zone 'America/New_York') >= 22
      or extract(hour from ts at time zone 'America/New_York') < 10 $$;

create function public.clamp(v numeric) returns numeric
language sql immutable as $$ select greatest(0, least(100, v)) $$;

create function public.fail(msg text) returns void
language plpgsql as $$ begin raise exception using message = msg, errcode = 'P0001'; end $$;

create function public.my_role() returns text
language sql stable security definer set search_path = public as $$
  select role from public.profiles where id = auth.uid() $$;

create function public.is_member() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.profiles where id = auth.uid()) $$;

create function public.current_run() returns bigint
language sql stable security definer set search_path = public as $$
  select id from public.runs where ended_at is null order by id desc limit 1 $$;

create function public.add_log(p_run bigint, p_actor text, p_text text) returns void
language sql security definer set search_path = public as $$
  insert into public.log (run_id, actor, text) values (p_run, p_actor, p_text) $$;

create function public.mood_at(ts timestamptz) returns text
language sql stable security definer set search_path = public as $$
  select mood from public.moods where set_at <= ts and expires_at > ts order by set_at desc limit 1 $$;

-- Increment a daily counter if it is under its limit. Returns false when the limit is reached.
create function public.bump(p_run bigint, p_key text, p_limit int) returns boolean
language plpgsql security definer set search_path = public as $$
declare v int;
begin
  insert into public.daily_counts (run_id, day, key, n) values (p_run, public.et_date(now()), p_key, 0)
    on conflict do nothing;
  select n into v from public.daily_counts where run_id = p_run and day = public.et_date(now()) and key = p_key for update;
  if v >= p_limit then return false; end if;
  update public.daily_counts set n = n + 1 where run_id = p_run and day = public.et_date(now()) and key = p_key;
  return true;
end $$;

create function public.fridge_slots(p_run bigint) returns int
language sql stable security definer set search_path = public as $$
  select case
    when g.home = 'parents' then 4
    else greatest(case when g.home = 'house' then 12 else 6 end,
                  coalesce((select max((c.data->>'slots')::int) from public.owned o join public.catalog c on c.id = o.item_id
                            where o.run_id = p_run and c.kind = 'fridge'), 0))
  end
  from public.game_state g where g.run_id = p_run $$;

create function public.cozy(p_run bigint) returns int
language sql stable security definer set search_path = public as $$
  select coalesce(sum((c.data->>'cozy')::int), 0)::int from public.owned o join public.catalog c on c.id = o.item_id
  where o.run_id = p_run and c.kind = 'decor' $$;

-- Price after Edris's multipliers. Free stays free; anything else costs at least $1.
create function public.price_of(c public.catalog) returns int
language sql stable security definer set search_path = public as $$
  select case when coalesce(c.price, 0) = 0 then 0
    else greatest(1, ceil(c.price * st.price_all * case when c.kind in ('food','drink','medicine') then st.price_food else 1 end))::int end
  from public.settings st where st.id = 1 $$;

create function public.scaled(p_amount int) returns int
language sql stable security definer set search_path = public as $$
  select greatest(1, ceil(p_amount * price_all))::int from public.settings where id = 1 $$;

-- ---------- Ending a life --------------------------------------------
create function public.end_run(p_run bigint, p_reason text, p_at timestamptz, p_cause text) returns void
language plpgsql security definer set search_path = public as $$
declare g public.game_state; r public.runs;
begin
  select * into g from public.game_state where run_id = p_run;
  select * into r from public.runs where id = p_run;
  update public.runs set ended_at = p_at, end_reason = p_reason,
    summary = jsonb_build_object(
      'days', public.et_date(p_at) - public.et_date(r.started_at) + 1,
      'cause', p_cause,
      'best_job', (select name from public.catalog where id = g.best_job_id),
      'earned', g.earned_total,
      'canned_meals', g.canned_meals,
      'knowledge', g.knowledge, 'creativity', g.creativity, 'strength', g.strength,
      'home', g.home, 'moved_in', g.moved_in,
      'trips', (select count(*) from public.polaroids p join public.catalog c on c.id = p.date_id
                where p.run_id = p_run and c.data ? 'souvenir'))
  where id = p_run;
  update public.activities set done = true where run_id = p_run and not done;
  perform public.add_log(p_run, 'game', case p_reason
    when 'died' then 'Edris died: ' || p_cause
    when 'evicted' then 'Edris was evicted: ' || p_cause
    else 'You won! Married and off on the honeymoon.' end);
end $$;

-- ---------- The clock: catch the game up to now ------------------------
-- Replays everything since the last visit in small steps: bars draining (slower at night),
-- moods, home perks, cozy decor, rotten food, school stress, finished activities and courses,
-- midnight bills, the cat and the plant, and a few random events.
create function public.catch_up(p_run bigint) returns void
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

-- ---------- Start a new life -------------------------------------------
create function public.start_run() returns bigint
language plpgsql security definer set search_path = public as $$
declare r bigint;
begin
  insert into public.runs default values returning id into r;
  insert into public.game_state (run_id, money) values (r, 10);
  -- starter kit: a little cash and a few shelf-stable basics
  insert into public.inventory (run_id, item_id, location)
    values (r, 'cup_ramen', 'pantry'), (r, 'cup_ramen', 'pantry'), (r, 'bottled_water', 'pantry'), (r, 'bottled_water', 'pantry');
  perform public.add_log(r, 'game', 'A new life begins at Mom and Dad''s house');
  return r;
end $$;

-- ---------- Read everything the pages need --------------------------
create function public.get_state() returns jsonb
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

-- Every player action starts here: checks the role, catches the clock up, locks the row.
create function public.player_state() returns public.game_state
language plpgsql security definer set search_path = public as $$
declare r bigint; g public.game_state;
begin
  if public.my_role() is distinct from 'player' then perform public.fail('Only Yasmin can do that'); end if;
  r := public.current_run();
  if r is null then perform public.fail('Edris is gone. Start a new life first.'); end if;
  perform public.catch_up(r);
  select * into g from public.game_state where run_id = r for update;
  if g is null then perform public.fail('Edris is gone. Start a new life first.'); end if;
  return g;
end $$;

create function public.is_away(p_run bigint) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.activities where run_id = p_run and not done and ends_at > now() and kind in ('work','workout','date')) $$;

-- Reading and hobbies happen at home in the background, one at a time.
create function public.bg_busy(p_run bigint) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.activities where run_id = p_run and not done and ends_at > now() and kind in ('study','hobby')) $$;

-- ---------- Player actions -------------------------------------------
create function public.buy(p_item text, p_qty int default 1, p_name text default null) returns jsonb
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

create function public.feed(p_inv bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare g public.game_state; it public.inventory; c public.catalog; f numeric; risky boolean; cr public.cravings; note text := '';
begin
  g := public.player_state();
  if public.is_away(g.run_id) then perform public.fail('Edris isn''t home'); end if;
  select * into it from public.inventory where id = p_inv and run_id = g.run_id;
  if it is null then perform public.fail('Not in the kitchen'); end if;
  if it.spoils_at is not null and it.spoils_at <= now() then perform public.fail('That''s rotten. Throw it out.'); end if;
  select * into c from public.catalog where id = it.item_id;
  risky := it.spoils_at is not null and (it.spoils_at - now()) <= (it.spoils_at - it.bought_at) * 0.3;
  f := (c.data->>'fun')::numeric;

  select * into cr from public.cravings where run_id = g.run_id and item_id = c.id and fulfilled_at is null and expires_at > now() order by posted_at desc limit 1;
  if cr.id is not null then
    f := greatest(f * 2, 10);
    update public.cravings set fulfilled_at = now() where id = cr.id;
    note := ' (craving! double Fun)';
  end if;

  if coalesce((c.data->>'canned')::boolean, false) then
    g.canned_streak := g.canned_streak + 1;
    g.canned_meals := g.canned_meals + 1;
    if g.canned_streak >= 3 then f := f - 10; note := note || ' (another can... -10 Fun)'; end if;
  elsif c.kind = 'food' then
    g.canned_streak := 0;
  end if;

  update public.game_state set
    hunger = public.clamp(hunger + coalesce((c.data->>'hunger')::numeric, 0)),
    thirst = public.clamp(thirst + coalesce((c.data->>'thirst')::numeric, 0)),
    fun = case when fun_locked_until > now() then fun else public.clamp(fun + f) end,
    canned_streak = g.canned_streak, canned_meals = g.canned_meals
  where run_id = g.run_id;
  delete from public.inventory where id = it.id;

  if risky and random() < 0.5 then
    update public.game_state set poisoned_until = now() + interval '6 hours' where run_id = g.run_id;
    note := note || ' ...and got food poisoning';
  end if;
  perform public.add_log(g.run_id, 'yasmin', 'Fed you ' || c.name || note);
  return public.get_state();
end $$;

create function public.throw_out(p_inv bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare g public.game_state;
begin
  g := public.player_state();
  delete from public.inventory where id = p_inv and run_id = g.run_id;
  return public.get_state();
end $$;

create function public.tap_water() returns jsonb
language plpgsql security definer set search_path = public as $$
declare g public.game_state;
begin
  g := public.player_state();
  if public.is_away(g.run_id) then perform public.fail('Edris isn''t home'); end if;
  if not public.bump(g.run_id, 'tap_water', 5) then perform public.fail('That''s enough tap water for today'); end if;
  update public.game_state set thirst = public.clamp(thirst + 10) where run_id = g.run_id;
  return public.get_state();
end $$;

create function public.take_job(p_job text) returns jsonb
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

create function public.enroll(p_course text) returns jsonb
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

-- kind: work (ref ignored) | workout (gym id) | study ('library') | hobby (hobby id) | date (date id)
create function public.start(p_kind text, p_ref text default null) returns jsonb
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

create function public.pay_bill(p_days int default 1) returns jsonb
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

create function public.water_plant() returns jsonb
language plpgsql security definer set search_path = public as $$
declare g public.game_state;
begin
  g := public.player_state();
  if g.plant_stage = 0 or g.plant_dead then perform public.fail('No living plant to water'); end if;
  if g.plant_watered_on = public.et_date(now()) then perform public.fail('Already watered today'); end if;
  update public.game_state set plant_stage = least(plant_stage + 1, 5), plant_watered_on = public.et_date(now()),
    fun = public.clamp(fun + 2) where run_id = g.run_id;
  return public.get_state();
end $$;

create function public.feed_cat() returns jsonb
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

create function public.wake_up() returns jsonb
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

create function public.move_in() returns jsonb
language plpgsql security definer set search_path = public as $$
declare g public.game_state;
begin
  g := public.player_state();
  if g.home <> 'house' then perform public.fail('Needs the house'); end if;
  if g.moved_in then perform public.fail('Already living together'); end if;
  if g.fun < 85 then perform public.fail('Needs Fun 85 or higher'); end if;
  update public.game_state set moved_in = true where run_id = g.run_id;
  perform public.add_log(g.run_id, 'game', 'Yasmin moved in!');
  return public.get_state();
end $$;

create function public.propose() returns jsonb
language plpgsql security definer set search_path = public as $$
declare g public.game_state;
begin
  g := public.player_state();
  if not (g.moved_in and g.money >= 10000 and g.fun >= 90 and g.hunger >= 70 and g.thirst >= 70) then
    perform public.fail('Locked');
  end if;
  update public.game_state set money = money - 10000, plant_stage = 6 where run_id = g.run_id;
  perform public.end_run(g.run_id, 'won', now(), 'married');
  return public.get_state();
end $$;

create function public.new_life() returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if public.my_role() is distinct from 'player' then perform public.fail('Only Yasmin can do that'); end if;
  if public.current_run() is not null then perform public.fail('Edris is still alive'); end if;
  perform public.start_run();
  return public.get_state();
end $$;

-- ---------- Edris (and shared) actions --------------------------------
create function public.set_mood(p_mood text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if public.my_role() is distinct from 'edris' then perform public.fail('Only Edris can set his mood'); end if;
  update public.moods set expires_at = now() where expires_at > now();
  if p_mood is not null then
    insert into public.moods (mood, expires_at) values (p_mood, now() + interval '8 hours');
    perform public.add_log(public.current_run(), 'edris', 'Edris is feeling ' || lower(p_mood));
  end if;
  return public.get_state();
end $$;

create function public.post_craving(p_item text, p_hours int default 3) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r bigint := public.current_run(); n text;
begin
  if public.my_role() is distinct from 'edris' then perform public.fail('Only Edris can post cravings'); end if;
  if r is null then perform public.fail('No active life'); end if;
  select name into n from public.catalog where id = p_item and kind in ('food','drink');
  if n is null then perform public.fail('Pick a food or drink'); end if;
  update public.cravings set expires_at = now() where run_id = r and fulfilled_at is null and expires_at > now();
  insert into public.cravings (run_id, item_id, expires_at) values (r, p_item, now() + make_interval(hours => greatest(1, least(p_hours, 12))));
  perform public.add_log(r, 'edris', 'Edris is craving ' || n);
  return public.get_state();
end $$;

create function public.send_message(p_body text) returns void
language plpgsql security definer set search_path = public as $$
declare who text := case public.my_role() when 'player' then 'yasmin' when 'edris' then 'edris' end;
begin
  if who is null then perform public.fail('Not allowed'); end if;
  insert into public.messages (sender, body) values (who, trim(p_body));
end $$;

create function public.mark_read() returns void
language plpgsql security definer set search_path = public as $$
declare me text := case public.my_role() when 'player' then 'yasmin' when 'edris' then 'edris' end;
begin
  if me is null then perform public.fail('Not allowed'); end if;
  update public.messages set read_at = now() where read_at is null and sender <> me;
end $$;


-- ---------- Test tools (only Edris's login can use these) -------------
create function public.dev_check() returns bigint
language plpgsql security definer set search_path = public as $$
declare r bigint;
begin
  if public.my_role() is distinct from 'edris' then perform public.fail('Only Edris can use test tools'); end if;
  r := public.current_run();
  if r is null then perform public.fail('No active life. Yasmin needs to start one.'); end if;
  perform public.catch_up(r);
  return r;
end $$;

create function public.dev_give(p_amount int default 500) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r bigint := public.dev_check();
begin
  update public.game_state set money = money + greatest(0, least(coalesce(p_amount, 500), 100000)) where run_id = r;
  perform public.add_log(r, 'edris', 'Test tool: gave $' || p_amount);
  return public.get_state();
end $$;

create function public.dev_fill() returns jsonb
language plpgsql security definer set search_path = public as $$
declare r bigint := public.dev_check();
begin
  update public.game_state set hunger = 100, thirst = 100, fun = 100, sick = false, poisoned_until = null, last_tick = now() where run_id = r;
  perform public.add_log(r, 'edris', 'Test tool: filled all bars');
  return public.get_state();
end $$;

create function public.dev_finish() returns jsonb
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

create function public.dev_reset() returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if public.my_role() is distinct from 'edris' then perform public.fail('Only Edris can use test tools'); end if;
  delete from public.log where true; delete from public.messages where true;
  delete from public.moods where true; delete from public.runs where true;
  return public.get_state();
end $$;

create function public.dev_skip(p_minutes int) returns jsonb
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

create function public.dev_settings(p jsonb) returns jsonb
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

-- ---------- Security --------------------------------------------------
-- Reading: only your two accounts. Writing: only through the functions above.
do $$
declare t text;
begin
  foreach t in array array['settings','profiles','catalog','runs','game_state','activities','inventory','owned','daily_counts','moods','cravings','messages','polaroids','log'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('create policy "members can read" on public.%I for select to authenticated using (public.is_member())', t);
    execute format('revoke insert, update, delete, truncate on public.%I from anon, authenticated', t);
    execute format('revoke all on public.%I from anon', t);
  end loop;
end $$;

-- Logged-in users may read (row rules above still limit it to your two accounts).
grant usage on schema public to authenticated;
grant select on public.settings, public.profiles, public.catalog, public.runs, public.game_state, public.activities,
  public.inventory, public.owned, public.daily_counts, public.moods, public.cravings,
  public.messages, public.polaroids, public.log to authenticated;

revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function
  public.get_state(), public.buy(text, int, text), public.feed(bigint), public.throw_out(bigint), public.tap_water(),
  public.take_job(text), public.enroll(text), public.start(text, text), public.pay_bill(int), public.water_plant(),
  public.feed_cat(), public.wake_up(), public.move_in(), public.propose(), public.new_life(),
  public.set_mood(text), public.post_craving(text, int), public.send_message(text), public.mark_read(),
  public.dev_give(int), public.dev_fill(), public.dev_finish(), public.dev_reset(), public.dev_settings(jsonb), public.dev_skip(int),
  public.is_member(), public.my_role()
to authenticated;
alter default privileges in schema public revoke execute on functions from public, anon, authenticated;

-- ---------- Live updates ----------------------------------------------
alter publication supabase_realtime add table public.game_state, public.activities, public.messages, public.moods, public.cravings, public.log;
