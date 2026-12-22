-- ============================================================================
-- EarnZI Migration: 1.1 Smart Shift Discovery & Location Filter
-- PostGIS spatial indexing, zero-cost Sri Lankan towns table, hybrid nearest-first
-- discovery RPC, atomic overbooking-safe slot booking RPC, and Realtime support.
-- ============================================================================

-- 1. Enable PostGIS extension
create extension if not exists postgis;

-- ============================================================================
-- 2. ZERO-COST SRI LANKAN TOWNS LOOKUP TABLE (English + Sinhala + Coordinates)
-- ============================================================================
create table if not exists public.sri_lanka_towns (
  id serial primary key,
  name_en text not null unique,
  name_si text not null,
  district text not null,
  province text not null,
  lat double precision not null check (lat between 5.5 and 10.2),
  lng double precision not null check (lng between 79.3 and 82.1),
  location geography(Point, 4326)
);

create or replace function public.sync_town_location()
returns trigger
language plpgsql
set search_path = public, extensions
as $$
begin
  -- IMPORTANT: PostGIS ST_MakePoint takes (longitude, latitude)
  new.location := ST_SetSRID(ST_MakePoint(new.lng, new.lat), 4326)::geography;
  return new;
end;
$$;

drop trigger if exists trg_sync_town_location on public.sri_lanka_towns;
create trigger trg_sync_town_location
  before insert or update of lat, lng on public.sri_lanka_towns
  for each row execute function public.sync_town_location();

insert into public.sri_lanka_towns (name_en, name_si, district, province, lat, lng) values
  ('Colombo',       'කොළඹ',        'Colombo',      'Western',       6.9271, 79.8612),
  ('Nugegoda',      'නුගේගොඩ',     'Colombo',      'Western',       6.8649, 79.8997),
  ('Maharagama',    'මහරගම',       'Colombo',      'Western',       6.8480, 79.9265),
  ('Kaduwela',      'කඩුවෙල',      'Colombo',      'Western',       6.9333, 79.9833),
  ('Dehiwala',      'දෙහිවල',      'Colombo',      'Western',       6.8511, 79.8659),
  ('Mount Lavinia', 'ගල්කිස්ස',    'Colombo',      'Western',       6.8301, 79.8638),
  ('Moratuwa',      'මොරටුව',      'Colombo',      'Western',       6.7730, 79.8816),
  ('Panadura',      'පානදුර',      'Kalutara',     'Western',       6.7132, 79.9026),
  ('Kiribathgoda',  'කිරිබත්ගොඩ',  'Gampaha',      'Western',       6.9794, 79.9288),
  ('Wattala',       'වත්තල',       'Gampaha',      'Western',       6.9892, 79.8917),
  ('Gampaha',       'ගම්පහ',       'Gampaha',      'Western',       7.0873, 80.0144),
  ('Negombo',       'මීගමුව',      'Gampaha',      'Western',       7.2008, 79.8737),
  ('Kandy',         'මහනුවර',      'Kandy',        'Central',       7.2906, 80.6337),
  ('Peradeniya',    'පේරාදෙණිය',   'Kandy',        'Central',       7.2699, 80.5938),
  ('Galle',         'ගාල්ල',       'Galle',        'Southern',      6.0535, 80.2210),
  ('Matara',        'මාතර',        'Matara',       'Southern',      5.9549, 80.5550),
  ('Battaramulla',  'බත්තරමුල්ල',  'Colombo',      'Western',       6.8984, 79.9182),
  ('Rajagiriya',    'රාජගිරිය',    'Colombo',      'Western',       6.9094, 79.8965),
  ('Malabe',        'මාලබේ',       'Colombo',      'Western',       6.9061, 79.9696),
  ('Homagama',      'හෝමාගම',      'Colombo',      'Western',       6.8440, 80.0024),
  ('Piliyandala',   'පිළියන්දල',   'Colombo',      'Western',       6.8018, 79.9227),
  ('Boralesgamuwa', 'බොරලැස්ගමුව', 'Colombo',      'Western',       6.8412, 79.9017),
  ('Kottawa',       'කොට්ටාව',     'Colombo',      'Western',       6.8415, 79.9652),
  ('Kelaniya',      'කැලණිය',      'Gampaha',      'Western',       6.9553, 79.9220),
  ('Kadawatha',     'කඩවත',        'Gampaha',      'Western',       7.0019, 79.9528),
  ('Ja-Ela',        'ජා-ඇල',       'Gampaha',      'Western',       7.0744, 79.8919),
  ('Ragama',        'රාගම',        'Gampaha',      'Western',       7.0274, 79.9242),
  ('Wellawatte',    'වැල්ලවත්ත',   'Colombo',      'Western',       6.8741, 79.8606),
  ('Bambalapitiya', 'බම්බලපිටිය',  'Colombo',      'Western',       6.8935, 79.8555),
  ('Kollupitiya',   'කොල්ලුපිටිය', 'Colombo',      'Western',       6.9106, 79.8505),
  ('Borella',       'බොරැල්ල',     'Colombo',      'Western',       6.9147, 79.8778),
  ('Kalutara',      'කළුතර',       'Kalutara',     'Western',       6.5854, 79.9607),
  ('Kurunegala',    'කුරුණෑගල',    'Kurunegala',   'North Western', 7.4863, 80.3647),
  ('Ratnapura',     'රත්නපුර',     'Ratnapura',    'Sabaragamuwa',  6.7056, 80.3847),
  ('Anuradhapura',  'අනුරාධපුරය',  'Anuradhapura', 'North Central', 8.3114, 80.4037),
  ('Jaffna',        'යාපනය',       'Jaffna',       'Northern',      9.6615, 80.0255)
on conflict (name_en) do update
  set name_si  = excluded.name_si,
      district = excluded.district,
      province = excluded.province,
      lat      = excluded.lat,
      lng      = excluded.lng;

-- Ensure location column is populated for all rows
update public.sri_lanka_towns
set location = ST_SetSRID(ST_MakePoint(lng, lat), 4326)::geography
where location is null;

create index if not exists idx_sri_lanka_towns_location_gist
  on public.sri_lanka_towns using gist (location);
create index if not exists idx_sri_lanka_towns_name_en_lower
  on public.sri_lanka_towns (lower(name_en));
create index if not exists idx_sri_lanka_towns_district
  on public.sri_lanka_towns (district);

alter table public.sri_lanka_towns enable row level security;

drop policy if exists "Anyone can read Sri Lankan towns" on public.sri_lanka_towns;
create policy "Anyone can read Sri Lankan towns"
  on public.sri_lanka_towns for select
  using (true);

grant select on public.sri_lanka_towns to anon, authenticated;

-- ============================================================================
-- 3. PROFILES: SAVED HOME TOWN & COORDINATES (Fallback when GPS is off/denied)
-- ============================================================================
alter table public.profiles
  add column if not exists home_town_id integer references public.sri_lanka_towns(id) on delete set null,
  add column if not exists home_lat double precision,
  add column if not exists home_lng double precision,
  add column if not exists home_location geography(Point, 4326);

create or replace function public.sync_profile_home_location()
returns trigger
language plpgsql
set search_path = public, extensions
as $$
begin
  if new.home_lat is not null and new.home_lng is not null then
    -- PostGIS: longitude before latitude
    new.home_location := ST_SetSRID(ST_MakePoint(new.home_lng, new.home_lat), 4326)::geography;
  else
    new.home_location := null;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_sync_profile_home_location on public.profiles;
create trigger trg_sync_profile_home_location
  before insert or update of home_lat, home_lng on public.profiles
  for each row execute function public.sync_profile_home_location();

-- Backfill existing profiles from sri_lanka_towns by matching city
update public.profiles p
set home_town_id = t.id,
    home_lat     = t.lat,
    home_lng     = t.lng
from public.sri_lanka_towns t
where p.home_lat is null
  and lower(trim(split_part(coalesce(p.city, ''), ',', 1))) = lower(t.name_en);

create index if not exists idx_profiles_home_location_gist
  on public.profiles using gist (home_location);

-- ============================================================================
-- 4. SHIFTS: POSTGIS EXACT COORDINATES, PAY TYPE (HOURLY/DAILY), CONSTRAINTS
-- ============================================================================
alter table public.shifts
  add column if not exists lat double precision,
  add column if not exists lng double precision,
  add column if not exists location geography(Point, 4326);

-- Allow 'hourly', 'daily', and legacy 'fixed' pay_rate_type
alter table public.shifts drop constraint if exists shifts_pay_rate_type_check;
alter table public.shifts
  add constraint shifts_pay_rate_type_check
  check (pay_rate_type in ('hourly', 'daily', 'fixed'));

-- Normalize any legacy rows before adding strict constraints
update public.shifts
set pay_amount = 1000
where pay_amount is null or pay_amount <= 0;

update public.shifts
set slots_filled = least(greatest(slots_filled, 0), greatest(slots_total, 1))
where slots_filled > slots_total or slots_filled < 0;

-- Enforce positive LKR pay and non-overbooked slots
alter table public.shifts drop constraint if exists shifts_pay_amount_positive;
alter table public.shifts
  add constraint shifts_pay_amount_positive check (pay_amount > 0);

alter table public.shifts drop constraint if exists shifts_slots_not_exceeded;
alter table public.shifts
  add constraint shifts_slots_not_exceeded check (slots_filled <= slots_total);

-- Backfill coordinates on existing shifts using city match (fallback: Colombo)
update public.shifts s
set lat = t.lat,
    lng = t.lng
from public.sri_lanka_towns t
where s.lat is null
  and lower(trim(split_part(coalesce(s.city, ''), ',', 1))) = lower(t.name_en);

update public.shifts
set lat = 6.9271,
    lng = 79.8612
where lat is null and work_mode = 'physical';

update public.shifts
set location = ST_SetSRID(ST_MakePoint(lng, lat), 4326)::geography
where lat is not null and lng is not null and location is null;

-- Trigger: validate exact destination coordinates + pay + slots on insert/update
create or replace function public.sync_shift_location_and_validate()
returns trigger
language plpgsql
set search_path = public, extensions
as $$
begin
  if new.pay_amount is null or new.pay_amount <= 0 then
    raise exception 'Shift pay amount (LKR) must be greater than zero.';
  end if;

  if new.slots_total is null or new.slots_total <= 0 then
    raise exception 'Shift must have at least 1 available slot.';
  end if;

  if new.work_mode = 'physical' then
    if new.lat is null or new.lng is null then
      raise exception 'Exact workplace coordinates (lat, lng) are required for physical shifts.';
    end if;
    if new.lat not between -90 and 90 or new.lng not between -180 and 180 then
      raise exception 'Invalid workplace coordinates.';
    end if;
    -- PostGIS: longitude BEFORE latitude
    new.location := ST_SetSRID(ST_MakePoint(new.lng, new.lat), 4326)::geography;
  elsif new.lat is not null and new.lng is not null then
    new.location := ST_SetSRID(ST_MakePoint(new.lng, new.lat), 4326)::geography;
  else
    new.location := null;
  end if;

  return new;
end;
$$;

drop trigger if exists trg_sync_shift_location_and_validate on public.shifts;
create trigger trg_sync_shift_location_and_validate
  before insert or update of lat, lng, work_mode, pay_amount, slots_total on public.shifts
  for each row execute function public.sync_shift_location_and_validate();

create index if not exists idx_shifts_location_gist
  on public.shifts using gist (location);

create index if not exists idx_shifts_open_date_slots
  on public.shifts (status, shift_date, slots_filled, slots_total);

-- ============================================================================
-- 5. HYBRID NEAREST-FIRST SHIFT DISCOVERY RPC (PostGIS Index-Backed)
-- ============================================================================
create or replace function public.discover_shifts(
  p_lat            double precision default 6.9271,
  p_lng            double precision default 79.8612,
  p_radius_km      double precision default null,   -- NULL = All (no cutoff, nearest first)
  p_category       text default 'All',
  p_search         text default '',
  p_min_pay        numeric default null,
  p_meals_only     boolean default false,
  p_transport_only boolean default false,
  p_urgent_only    boolean default false,
  p_work_mode      text default null,
  p_limit          integer default 20,
  p_offset         integer default 0
)
returns table (
  id                  uuid,
  employer_id         uuid,
  employer_name       text,
  employer_whatsapp   text,
  employer_verified   boolean,
  title               text,
  category            text,
  work_mode           text,
  venue_name          text,
  city                text,
  address             text,
  map_url             text,
  lat                 double precision,
  lng                 double precision,
  shift_date          date,
  start_time          text,
  end_time            text,
  duration_hours      numeric,
  pay_rate_type       text,
  pay_amount          numeric,
  hourly_rate         numeric,
  slots_total         integer,
  slots_filled        integer,
  slots_remaining     integer,
  meals_included      boolean,
  transport_allowance boolean,
  instant_payout      boolean,
  is_urgent           boolean,
  description         text,
  requirements        text,
  status              text,
  distance_km         double precision
)
language sql
stable
security definer
set search_path = public, extensions
as $$
  with ref as (
    -- CRITICAL: longitude BEFORE latitude in ST_MakePoint(p_lng, p_lat)
    select ST_SetSRID(ST_MakePoint(coalesce(p_lng, 79.8612), coalesce(p_lat, 6.9271)), 4326)::geography as pt
  )
  select
    s.id,
    s.employer_id,
    coalesce(nullif(e.business_name, ''), nullif(e.full_name, ''), 'EarnZI Partner') as employer_name,
    coalesce(nullif(e.whatsapp, ''), e.phone) as employer_whatsapp,
    coalesce(e.is_verified, false) as employer_verified,
    s.title,
    s.category,
    s.work_mode,
    s.venue_name,
    s.city,
    s.address,
    s.map_url,
    s.lat,
    s.lng,
    s.shift_date,
    s.start_time,
    s.end_time,
    s.duration_hours,
    s.pay_rate_type,
    s.pay_amount,
    s.hourly_rate,
    s.slots_total,
    s.slots_filled,
    greatest(s.slots_total - s.slots_filled, 0) as slots_remaining,
    s.meals_included,
    s.transport_allowance,
    s.instant_payout,
    s.is_urgent,
    s.description,
    s.requirements,
    s.status,
    case
      when s.location is not null then round((ST_Distance(s.location, ref.pt) / 1000.0)::numeric, 2)::double precision
      else null
    end as distance_km
  from public.shifts s
  cross join ref
  left join public.profiles e on e.id = s.employer_id
  where s.status = 'open'
    and s.shift_date >= current_date
    and s.slots_filled < s.slots_total
    and (p_category is null or p_category = 'All' or s.category = p_category)
    and (p_work_mode is null or p_work_mode = '' or s.work_mode = p_work_mode)
    and (not coalesce(p_meals_only, false) or s.meals_included = true)
    and (not coalesce(p_transport_only, false) or s.transport_allowance = true)
    and (not coalesce(p_urgent_only, false) or s.is_urgent = true)
    and (p_min_pay is null or p_min_pay <= 0 or s.pay_amount >= p_min_pay)
    and (
      p_radius_km is null
      or p_radius_km <= 0
      or (s.location is not null and ST_DWithin(s.location, ref.pt, p_radius_km * 1000.0))
    )
    and (
      p_search is null
      or trim(p_search) = ''
      or s.title ilike '%' || trim(p_search) || '%'
      or s.venue_name ilike '%' || trim(p_search) || '%'
      or s.city ilike '%' || trim(p_search) || '%'
      or s.category ilike '%' || trim(p_search) || '%'
      or s.address ilike '%' || trim(p_search) || '%'
    )
  order by
    -- Index-backed PostGIS KNN distance sorting (nearest to farthest; online/null-location last)
    case when s.location is null then 1 else 0 end asc,
    s.location <-> ref.pt asc,
    s.shift_date asc,
    s.is_urgent desc
  limit greatest(coalesce(p_limit, 20), 1)
  offset greatest(coalesce(p_offset, 0), 0);
$$;

grant execute on function public.discover_shifts(
  double precision, double precision, double precision, text, text,
  numeric, boolean, boolean, boolean, text, integer, integer
) to anon, authenticated;

-- ============================================================================
-- 6. ATOMIC OVERBOOKING-SAFE SLOT BOOKING RPC + UPDATED SLOT SYNC TRIGGER
-- ============================================================================

-- Update application stats trigger so active reservations (pending + accepted + completed)
-- accurately reflect occupied slots and auto-reopen a shift when rejected/withdrawn.
create or replace function public.sync_application_stats()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  filled_cnt integer;
  total_slots integer;
begin
  select count(*) into filled_cnt
  from public.applications
  where shift_id = new.shift_id and status in ('pending', 'accepted', 'completed');

  select slots_total into total_slots
  from public.shifts where id = new.shift_id;

  update public.shifts
  set slots_filled = least(filled_cnt, total_slots),
      status = case
        when status = 'open' and filled_cnt >= total_slots then 'filled'
        when status = 'filled' and filled_cnt < total_slots then 'open'
        else status
      end,
      updated_at = now()
  where id = new.shift_id;

  -- Recalculate worker completed shifts, total earned & reliability score
  update public.profiles p
  set shifts_completed = (
        select count(*) from public.applications a
        where a.worker_id = new.worker_id and a.status = 'completed'
      ),
      total_earned = coalesce((
        select sum(sh.pay_amount)
        from public.applications a
        join public.shifts sh on sh.id = a.shift_id
        where a.worker_id = new.worker_id and a.status = 'completed'
      ), 0),
      reliability_score = coalesce((
        select case
          when count(*) filter (where a.status in ('completed', 'no_show')) = 0 then 100
          else round(
            (count(*) filter (where a.status = 'completed')::numeric /
             count(*) filter (where a.status in ('completed', 'no_show'))::numeric) * 100
          )::integer
        end
        from public.applications a
        where a.worker_id = new.worker_id
      ), 100),
      updated_at = now()
  where p.id = new.worker_id;

  return new;
end;
$$;

-- Atomic conditional booking: protects the last remaining slot against concurrent bookings
create or replace function public.book_shift_slot(
  p_shift_id uuid,
  p_note     text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_worker_id    uuid := auth.uid();
  v_slots_total  integer;
  v_slots_filled integer;
  v_status       text;
  v_app_id       uuid;
begin
  if v_worker_id is null then
    raise exception 'Authentication required to book a shift.';
  end if;

  -- Prevent duplicate application before touching slot counter
  if exists (
    select 1 from public.applications
    where shift_id = p_shift_id and worker_id = v_worker_id
  ) then
    raise exception 'You have already applied for this shift.';
  end if;

  -- Atomic conditional UPDATE: PostgreSQL row lock prevents simultaneous overbooking
  update public.shifts
  set slots_filled = slots_filled + 1,
      status = case
        when slots_filled + 1 >= slots_total then 'filled'
        else status
      end,
      updated_at = now()
  where id = p_shift_id
    and status = 'open'
    and shift_date >= current_date
    and slots_filled < slots_total
  returning slots_total, slots_filled, status
  into v_slots_total, v_slots_filled, v_status;

  if not found then
    raise exception 'Sorry, this shift is already FULL or no longer open.';
  end if;

  insert into public.applications (shift_id, worker_id, status, note)
  values (p_shift_id, v_worker_id, 'pending', coalesce(trim(p_note), ''))
  returning id into v_app_id;

  return jsonb_build_object(
    'application_id', v_app_id,
    'shift_id', p_shift_id,
    'slots_total', v_slots_total,
    'slots_filled', v_slots_filled,
    'slots_remaining', greatest(v_slots_total - v_slots_filled, 0),
    'status', v_status
  );
end;
$$;

grant execute on function public.book_shift_slot(uuid, text) to authenticated;

-- ============================================================================
-- 7. SUPABASE REALTIME FOR LIVE SLOTS & FULL STATUS UPDATES
-- ============================================================================
alter table public.shifts replica identity full;

do $$
begin
  if not exists (
    select 1
    from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'shifts'
  ) then
    alter publication supabase_realtime add table public.shifts;
  end if;
end $$;
