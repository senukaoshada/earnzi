-- ============================================================================
-- EarnZI Migration: 1.2 Frictionless Onboarding, Skill Tags & Privacy Guard
-- Zero SMS OTP, zero CV upload, zero paid location APIs.
-- ============================================================================

-- 1. Add onboarding & quick-badge columns to public.profiles
alter table public.profiles
  add column if not exists onboarding_completed boolean not null default false,
  add column if not exists languages text[] not null default '{}',
  add column if not exists has_bike boolean not null default false,
  add column if not exists has_license boolean not null default false,
  add column if not exists availability text[] not null default '{}';

-- Backfill existing accounts so already-registered users are not forced back into onboarding
update public.profiles
set onboarding_completed = true
where onboarding_completed = false
  and (
    role in ('employer', 'admin')
    or (
      full_name is not null
      and trim(full_name) <> ''
      and phone is not null
      and trim(phone) <> ''
    )
  );

-- Enforce max 8 skill tags at DB level
alter table public.profiles drop constraint if exists profiles_skills_max_8;
alter table public.profiles
  add constraint profiles_skills_max_8 check (cardinality(skills) <= 8);

-- 2. Update handle_new_user() to support Google OAuth & Quick Email Sign-Up
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_role text;
  v_name text;
  v_avatar text;
begin
  v_role := case
    when new.raw_user_meta_data->>'role' in ('worker', 'employer')
      then new.raw_user_meta_data->>'role'
    else 'worker'
  end;

  v_name := coalesce(
    nullif(trim(new.raw_user_meta_data->>'full_name'), ''),
    nullif(trim(new.raw_user_meta_data->>'name'), ''),
    split_part(coalesce(new.email, ''), '@', 1)
  );

  v_avatar := coalesce(
    nullif(trim(new.raw_user_meta_data->>'avatar_url'), ''),
    nullif(trim(new.raw_user_meta_data->>'picture'), '')
  );

  insert into public.profiles (
    id, email, full_name, role, phone, whatsapp, city,
    avatar_url, is_uni_student, university_name, onboarding_completed
  )
  values (
    new.id,
    new.email,
    v_name,
    v_role,
    new.raw_user_meta_data->>'phone',
    coalesce(new.raw_user_meta_data->>'whatsapp', new.raw_user_meta_data->>'phone'),
    coalesce(nullif(trim(new.raw_user_meta_data->>'city'), ''), 'Colombo'),
    v_avatar,
    coalesce((new.raw_user_meta_data->>'is_uni_student')::boolean, false),
    new.raw_user_meta_data->>'university_name',
    case when v_role = 'employer' then true else false end
  )
  on conflict (id) do nothing;

  return new;
end;
$$;

-- 3. Enforce completed onboarding before allowing shift applications (server-side guard)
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
  v_onboarded    boolean;
  v_slots_total  integer;
  v_slots_filled integer;
  v_status       text;
  v_app_id       uuid;
begin
  if v_worker_id is null then
    raise exception 'Authentication required to book a shift.';
  end if;

  select onboarding_completed into v_onboarded
  from public.profiles where id = v_worker_id;

  if not coalesce(v_onboarded, false) then
    raise exception 'Please finish your quick profile setup before applying.';
  end if;

  if exists (
    select 1 from public.applications
    where shift_id = p_shift_id and worker_id = v_worker_id
  ) then
    raise exception 'You have already applied for this shift.';
  end if;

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

-- 4. Privacy Protection: Employers view ONLY worker's public summary card
-- Private columns (email, nic_number_hash, nic_front_key, nic_back_key,
-- student_id_key, fcm_token, total_earned, home_lat, home_lng) are NEVER returned.
create or replace function public.get_shift_applicants_public(p_shift_id uuid)
returns table (
  application_id     uuid,
  shift_id           uuid,
  worker_id          uuid,
  status             text,
  note               text,
  applied_at         timestamptz,
  full_name          text,
  avatar_url         text,
  city               text,
  skills             text[],
  languages          text[],
  has_bike           boolean,
  has_license        boolean,
  availability       text[],
  is_uni_student     boolean,
  university_name    text,
  is_verified        boolean,
  reliability_score  integer,
  rating_avg         numeric,
  review_count       integer,
  shifts_completed   integer,
  contact_whatsapp   text
)
language sql
stable
security definer
set search_path = public, extensions
as $$
  select
    a.id as application_id,
    a.shift_id,
    a.worker_id,
    a.status,
    a.note,
    a.applied_at,
    p.full_name,
    p.avatar_url,
    p.city,
    coalesce(p.skills, '{}') as skills,
    coalesce(p.languages, '{}') as languages,
    coalesce(p.has_bike, false) as has_bike,
    coalesce(p.has_license, false) as has_license,
    coalesce(p.availability, '{}') as availability,
    coalesce(p.is_uni_student, false) as is_uni_student,
    p.university_name,
    coalesce(p.is_verified, false) as is_verified,
    coalesce(p.reliability_score, 100) as reliability_score,
    coalesce(p.rating_avg, 5.00) as rating_avg,
    coalesce(p.review_count, 0) as review_count,
    coalesce(p.shifts_completed, 0) as shifts_completed,
    coalesce(nullif(p.whatsapp, ''), p.phone) as contact_whatsapp
  from public.applications a
  join public.shifts s on s.id = a.shift_id
  join public.profiles p on p.id = a.worker_id
  where a.shift_id = p_shift_id
    and (s.employer_id = auth.uid() or public.is_admin())
  order by a.applied_at desc;
$$;

grant execute on function public.get_shift_applicants_public(uuid) to authenticated;

create or replace function public.get_favorite_crew_public()
returns table (
  id                 uuid,
  full_name          text,
  avatar_url         text,
  city               text,
  skills             text[],
  languages          text[],
  has_bike           boolean,
  has_license        boolean,
  availability       text[],
  is_uni_student     boolean,
  university_name    text,
  is_verified        boolean,
  reliability_score  integer,
  rating_avg         numeric,
  review_count       integer,
  shifts_completed   integer,
  contact_whatsapp   text
)
language sql
stable
security definer
set search_path = public, extensions
as $$
  select
    p.id,
    p.full_name,
    p.avatar_url,
    p.city,
    coalesce(p.skills, '{}') as skills,
    coalesce(p.languages, '{}') as languages,
    coalesce(p.has_bike, false) as has_bike,
    coalesce(p.has_license, false) as has_license,
    coalesce(p.availability, '{}') as availability,
    coalesce(p.is_uni_student, false) as is_uni_student,
    p.university_name,
    coalesce(p.is_verified, false) as is_verified,
    coalesce(p.reliability_score, 100) as reliability_score,
    coalesce(p.rating_avg, 5.00) as rating_avg,
    coalesce(p.review_count, 0) as review_count,
    coalesce(p.shifts_completed, 0) as shifts_completed,
    coalesce(nullif(p.whatsapp, ''), p.phone) as contact_whatsapp
  from public.favorite_crew fc
  join public.profiles p on p.id = fc.worker_id
  where fc.employer_id = auth.uid();
$$;

grant execute on function public.get_favorite_crew_public() to authenticated;

-- 5. Safe shift lookup RPC (for returning guests directly to the shift they tapped Apply on)
create or replace function public.get_shift_public(p_shift_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = public, extensions
as $$
  select jsonb_build_object(
    'id', s.id,
    'employer_id', s.employer_id,
    'employer_name', coalesce(nullif(e.business_name, ''), nullif(e.full_name, ''), 'EarnZI Partner'),
    'employer_whatsapp', coalesce(nullif(e.whatsapp, ''), e.phone),
    'employer_verified', coalesce(e.is_verified, false),
    'title', s.title,
    'category', s.category,
    'work_mode', s.work_mode,
    'venue_name', s.venue_name,
    'city', s.city,
    'address', s.address,
    'map_url', s.map_url,
    'lat', s.lat,
    'lng', s.lng,
    'shift_date', s.shift_date,
    'start_time', s.start_time,
    'end_time', s.end_time,
    'duration_hours', s.duration_hours,
    'pay_rate_type', s.pay_rate_type,
    'pay_amount', s.pay_amount,
    'hourly_rate', s.hourly_rate,
    'slots_total', s.slots_total,
    'slots_filled', s.slots_filled,
    'slots_remaining', greatest(s.slots_total - s.slots_filled, 0),
    'meals_included', s.meals_included,
    'transport_allowance', s.transport_allowance,
    'instant_payout', s.instant_payout,
    'is_urgent', s.is_urgent,
    'description', s.description,
    'requirements', s.requirements,
    'status', s.status
  )
  from public.shifts s
  left join public.profiles e on e.id = s.employer_id
  where s.id = p_shift_id
    and (s.status in ('open', 'filled', 'completed') or s.employer_id = auth.uid() or public.is_admin())
  limit 1;
$$;

grant execute on function public.get_shift_public(uuid) to anon, authenticated;

-- 6. Safe worker applications RPC (preserves employer public name after tightening profiles RLS)
create or replace function public.get_my_applications_with_shift()
returns jsonb
language sql
stable
security definer
set search_path = public, extensions
as $$
  select coalesce(jsonb_agg(row_to_json(t) order by t.applied_at desc), '[]'::jsonb)
  from (
    select
      a.id,
      a.shift_id,
      a.worker_id,
      a.status,
      a.note,
      a.applied_at,
      jsonb_build_object(
        'id', s.id,
        'employer_id', s.employer_id,
        'employer_name', coalesce(nullif(e.business_name, ''), nullif(e.full_name, ''), 'EarnZI Partner'),
        'employer_whatsapp', coalesce(nullif(e.whatsapp, ''), e.phone),
        'employer_verified', coalesce(e.is_verified, false),
        'title', s.title,
        'category', s.category,
        'work_mode', s.work_mode,
        'venue_name', s.venue_name,
        'city', s.city,
        'address', s.address,
        'map_url', s.map_url,
        'lat', s.lat,
        'lng', s.lng,
        'shift_date', s.shift_date,
        'start_time', s.start_time,
        'end_time', s.end_time,
        'duration_hours', s.duration_hours,
        'pay_rate_type', s.pay_rate_type,
        'pay_amount', s.pay_amount,
        'hourly_rate', s.hourly_rate,
        'slots_total', s.slots_total,
        'slots_filled', s.slots_filled,
        'meals_included', s.meals_included,
        'transport_allowance', s.transport_allowance,
        'instant_payout', s.instant_payout,
        'is_urgent', s.is_urgent,
        'description', s.description,
        'requirements', s.requirements,
        'status', s.status
      ) as shift
    from public.applications a
    join public.shifts s on s.id = a.shift_id
    left join public.profiles e on e.id = s.employer_id
    where a.worker_id = auth.uid()
  ) t;
$$;

grant execute on function public.get_my_applications_with_shift() to authenticated;

-- 7. Tighten profiles SELECT RLS so private profile columns are strictly owner/admin only
drop policy if exists "Profiles are viewable by authenticated users" on public.profiles;
drop policy if exists "Users view own profile or admin views all" on public.profiles;
create policy "Users view own profile or admin views all"
  on public.profiles for select
  to authenticated
  using (auth.uid() = id or public.is_admin());
