-- ============================================================================
-- EarnZI — Complete Supabase PostgreSQL Schema, Triggers & RLS Policies
-- Region Recommended: Southeast Asia (Singapore)
-- ============================================================================

-- Enable UUID & pgcrypto extensions
create extension if not exists "uuid-ossp";
create extension if not exists "pgcrypto";

-- ============================================================================
-- 1. PROFILES TABLE (Workers, Employers & Admins)
-- ============================================================================
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null default '',
  email text,
  phone text,
  whatsapp text,
  city text default 'Colombo',
  role text not null default 'worker' check (role in ('worker', 'employer', 'admin')),
  bio text default '',
  experience_summary text default '',
  skills text[] default '{}',
  avatar_url text,

  -- University student details (Target Audience highlight)
  is_uni_student boolean not null default false,
  university_name text,

  -- Employer details
  employer_type text check (employer_type in ('business', 'individual')),
  business_name text,

  -- Verification (Permanent Private R2 keys — NO auto-delete, NO selfie needed)
  verification_status text not null default 'unverified'
    check (verification_status in ('unverified', 'pending', 'approved', 'rejected')),
  is_verified boolean not null default false,
  verification_note text,
  nic_number_hash text unique,
  nic_front_key text,     -- Private R2 key (e.g. nic/userId/front.jpg)
  nic_back_key text,      -- Private R2 key (e.g. nic/userId/back.jpg)
  student_id_key text,    -- Private R2 key (optional Uni ID)
  br_doc_key text,        -- Private R2 key (optional Business Registration)

  -- Performance & Trust metrics
  reliability_score integer not null default 100 check (reliability_score between 0 and 100),
  rating_avg numeric(3,2) not null default 5.00,
  review_count integer not null default 0,
  shifts_completed integer not null default 0,
  total_earned numeric(12,2) not null default 0,

  -- Safety & Push Notifications
  is_banned boolean not null default false,
  fcm_token text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Banned NIC hashes (prevents banned scammers from creating new accounts)
create table if not exists public.banned_nics (
  nic_hash text primary key,
  reason text,
  banned_at timestamptz not null default now()
);

-- ============================================================================
-- 2. SHIFTS (Part-Time Jobs)
-- ============================================================================
create table if not exists public.shifts (
  id uuid primary key default uuid_generate_v4(),
  employer_id uuid not null references public.profiles(id) on delete cascade,
  title text not null,
  category text not null default 'Events'
    check (category in ('Events', 'Retail', 'Cafe', 'Delivery', 'Promotions', 'Tutoring', 'Online', 'Other')),
  work_mode text not null default 'physical' check (work_mode in ('physical', 'online')),
  venue_name text not null,
  city text not null default 'Colombo',
  address text default '',
  map_url text,

  -- Timing
  shift_date date not null,
  start_time text not null,         -- e.g. '05:00 PM'
  end_time text not null,           -- e.g. '10:00 PM'
  duration_hours numeric(4,1) not null default 5.0,

  -- Pay (LKR)
  pay_rate_type text not null default 'fixed' check (pay_rate_type in ('fixed', 'hourly')),
  pay_amount numeric(10,2) not null,      -- Total shift pay in LKR
  hourly_rate numeric(10,2) not null,     -- Computed or entered LKR/hr

  -- Capacity
  slots_total integer not null default 1 check (slots_total > 0),
  slots_filled integer not null default 0 check (slots_filled >= 0),

  -- Perks (Matches EarnZI mockups)
  meals_included boolean not null default false,
  transport_allowance boolean not null default false,
  instant_payout boolean not null default false,
  is_urgent boolean not null default false,

  -- Details
  description text not null default '',
  requirements text not null default '',

  -- Moderation & Status
  status text not null default 'pending_approval'
    check (status in ('pending_approval', 'open', 'filled', 'completed', 'cancelled', 'hidden')),
  report_count integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists idx_shifts_status_date on public.shifts(status, shift_date);
create index if not exists idx_shifts_category on public.shifts(category);
create index if not exists idx_shifts_city on public.shifts(city);
create index if not exists idx_shifts_employer on public.shifts(employer_id);

-- ============================================================================
-- 3. APPLICATIONS
-- ============================================================================
create table if not exists public.applications (
  id uuid primary key default uuid_generate_v4(),
  shift_id uuid not null references public.shifts(id) on delete cascade,
  worker_id uuid not null references public.profiles(id) on delete cascade,
  status text not null default 'pending'
    check (status in ('pending', 'accepted', 'rejected', 'completed', 'no_show', 'withdrawn')),
  note text default '',
  applied_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (shift_id, worker_id)
);

create index if not exists idx_applications_shift on public.applications(shift_id);
create index if not exists idx_applications_worker on public.applications(worker_id);

-- ============================================================================
-- 4. FAVORITE CREW (Employer bookmarks trusted workers)
-- ============================================================================
create table if not exists public.favorite_crew (
  id uuid primary key default uuid_generate_v4(),
  employer_id uuid not null references public.profiles(id) on delete cascade,
  worker_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  unique (employer_id, worker_id)
);

-- ============================================================================
-- 5. SAVED SHIFTS (Worker bookmarks)
-- ============================================================================
create table if not exists public.saved_shifts (
  id uuid primary key default uuid_generate_v4(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  shift_id uuid not null references public.shifts(id) on delete cascade,
  created_at timestamptz not null default now(),
  unique (user_id, shift_id)
);

-- ============================================================================
-- 6. REVIEWS & RATINGS (Two-Way: Employer <-> Worker)
-- ============================================================================
create table if not exists public.reviews (
  id uuid primary key default uuid_generate_v4(),
  shift_id uuid not null references public.shifts(id) on delete cascade,
  reviewer_id uuid not null references public.profiles(id) on delete cascade,
  reviewee_id uuid not null references public.profiles(id) on delete cascade,
  rating integer not null check (rating between 1 and 5),
  comment text default '',
  showed_up boolean not null default true,
  created_at timestamptz not null default now(),
  unique (shift_id, reviewer_id, reviewee_id)
);

-- ============================================================================
-- 7. SCAM / ABUSE REPORTS
-- ============================================================================
create table if not exists public.reports (
  id uuid primary key default uuid_generate_v4(),
  shift_id uuid not null references public.shifts(id) on delete cascade,
  reporter_id uuid not null references public.profiles(id) on delete cascade,
  reason text not null,
  created_at timestamptz not null default now(),
  unique (shift_id, reporter_id)
);

-- ============================================================================
-- 8. APP CONFIG (For APK In-App Auto Update Checker)
-- ============================================================================
create table if not exists public.app_config (
  key text primary key,
  value text not null,
  updated_at timestamptz not null default now()
);

insert into public.app_config (key, value) values
  ('latest_android_version', '1.0.0'),
  ('apk_download_url', 'https://earnzi.pages.dev'),
  ('force_update', 'false'),
  ('announcement', '')
on conflict (key) do nothing;

-- ============================================================================
-- 9. HELPER FUNCTIONS & TRIGGERS
-- ============================================================================

-- Check if current user is admin
create or replace function public.is_admin()
returns boolean
language sql
security definer
stable
as $$
  select exists (
    select 1 from public.profiles
    where id = auth.uid() and role = 'admin'
  );
$$;

-- Auto-create profile when a new auth user signs up
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
as $$
begin
  insert into public.profiles (id, email, full_name, role, phone, whatsapp, city, is_uni_student, university_name)
  values (
    new.id,
    new.email,
    coalesce(new.raw_user_meta_data->>'full_name', split_part(new.email, '@', 1)),
    case
      when new.raw_user_meta_data->>'role' in ('worker', 'employer') then new.raw_user_meta_data->>'role'
      else 'worker'
    end,
    new.raw_user_meta_data->>'phone',
    coalesce(new.raw_user_meta_data->>'whatsapp', new.raw_user_meta_data->>'phone'),
    coalesce(new.raw_user_meta_data->>'city', 'Colombo'),
    coalesce((new.raw_user_meta_data->>'is_uni_student')::boolean, false),
    new.raw_user_meta_data->>'university_name'
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- Auto-set shift status on insert: Verified Employers go LIVE immediately; Unverified go to pending_approval
create or replace function public.set_initial_shift_status()
returns trigger
language plpgsql
security definer
as $$
declare
  emp_verified boolean;
  emp_banned boolean;
begin
  select is_verified, is_banned into emp_verified, emp_banned
  from public.profiles where id = new.employer_id;

  if emp_banned then
    raise exception 'Banned accounts cannot post shifts';
  end if;

  if emp_verified then
    new.status := 'open';
  else
    new.status := 'pending_approval';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_shift_initial_status on public.shifts;
create trigger trg_shift_initial_status
  before insert on public.shifts
  for each row execute function public.set_initial_shift_status();

-- Sync slots_filled & worker completed earnings when application status changes
create or replace function public.sync_application_stats()
returns trigger
language plpgsql
security definer
as $$
declare
  filled_cnt integer;
  total_slots integer;
  s_pay numeric(10,2);
begin
  -- Recalculate filled slots (accepted + completed)
  select count(*) into filled_cnt
  from public.applications
  where shift_id = new.shift_id and status in ('accepted', 'completed');

  select slots_total, pay_amount into total_slots, s_pay
  from public.shifts where id = new.shift_id;

  update public.shifts
  set slots_filled = filled_cnt,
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

drop trigger if exists trg_sync_application_stats on public.applications;
create trigger trg_sync_application_stats
  after insert or update of status on public.applications
  for each row execute function public.sync_application_stats();

-- Auto-recalculate rating_avg & review_count on new review
create or replace function public.sync_review_stats()
returns trigger
language plpgsql
security definer
as $$
begin
  update public.profiles
  set rating_avg = coalesce((
        select round(avg(rating)::numeric, 2) from public.reviews where reviewee_id = new.reviewee_id
      ), 5.00),
      review_count = (
        select count(*) from public.reviews where reviewee_id = new.reviewee_id
      ),
      updated_at = now()
  where id = new.reviewee_id;
  return new;
end;
$$;

drop trigger if exists trg_sync_review_stats on public.reviews;
create trigger trg_sync_review_stats
  after insert on public.reviews
  for each row execute function public.sync_review_stats();

-- Auto-hide shift after 3 scam reports
create or replace function public.handle_shift_report()
returns trigger
language plpgsql
security definer
as $$
declare
  rep_cnt integer;
begin
  select count(*) into rep_cnt from public.reports where shift_id = new.shift_id;
  update public.shifts
  set report_count = rep_cnt,
      status = case when rep_cnt >= 3 then 'hidden' else status end,
      updated_at = now()
  where id = new.shift_id;
  return new;
end;
$$;

drop trigger if exists trg_shift_report on public.reports;
create trigger trg_shift_report
  after insert on public.reports
  for each row execute function public.handle_shift_report();

-- ============================================================================
-- 10. ROW LEVEL SECURITY (RLS) POLICIES
-- ============================================================================
alter table public.profiles enable row level security;
alter table public.banned_nics enable row level security;
alter table public.shifts enable row level security;
alter table public.applications enable row level security;
alter table public.favorite_crew enable row level security;
alter table public.saved_shifts enable row level security;
alter table public.reviews enable row level security;
alter table public.reports enable row level security;
alter table public.app_config enable row level security;

-- PROFILES
create policy "Profiles are viewable by authenticated users"
  on public.profiles for select
  to authenticated
  using (true);

create policy "Users can update own profile (non-admin fields)"
  on public.profiles for update
  to authenticated
  using (auth.uid() = id)
  with check (
    auth.uid() = id
    and role <> 'admin'
    and is_verified = (select is_verified from public.profiles where id = auth.uid())
    and is_banned = (select is_banned from public.profiles where id = auth.uid())
  );

create policy "Admins can manage all profiles"
  on public.profiles for all
  to authenticated
  using (public.is_admin())
  with check (public.is_admin());

-- BANNED NICS (Admin only)
create policy "Admins manage banned NICs"
  on public.banned_nics for all
  to authenticated
  using (public.is_admin())
  with check (public.is_admin());

-- SHIFTS
create policy "Anyone can view open or filled shifts"
  on public.shifts for select
  using (
    status in ('open', 'filled', 'completed')
    or employer_id = auth.uid()
    or public.is_admin()
  );

create policy "Employers can create shifts"
  on public.shifts for insert
  to authenticated
  with check (employer_id = auth.uid());

create policy "Employers can update own shifts"
  on public.shifts for update
  to authenticated
  using (employer_id = auth.uid() or public.is_admin())
  with check (employer_id = auth.uid() or public.is_admin());

create policy "Admins or owners can delete shifts"
  on public.shifts for delete
  to authenticated
  using (employer_id = auth.uid() or public.is_admin());

-- APPLICATIONS
create policy "Workers view own apps; Employers view apps for their shifts"
  on public.applications for select
  to authenticated
  using (
    worker_id = auth.uid()
    or exists (select 1 from public.shifts s where s.id = shift_id and s.employer_id = auth.uid())
    or public.is_admin()
  );

create policy "Workers can apply to open shifts"
  on public.applications for insert
  to authenticated
  with check (worker_id = auth.uid());

create policy "Workers withdraw own; Employers accept/reject/complete"
  on public.applications for update
  to authenticated
  using (
    worker_id = auth.uid()
    or exists (select 1 from public.shifts s where s.id = shift_id and s.employer_id = auth.uid())
    or public.is_admin()
  );

-- FAVORITE CREW
create policy "Employers manage their favorite crew"
  on public.favorite_crew for all
  to authenticated
  using (employer_id = auth.uid())
  with check (employer_id = auth.uid());

-- SAVED SHIFTS
create policy "Users manage their saved shifts"
  on public.saved_shifts for all
  to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid());

-- REVIEWS
create policy "Reviews are publicly readable to authenticated users"
  on public.reviews for select
  to authenticated
  using (true);

create policy "Authenticated users can leave reviews"
  on public.reviews for insert
  to authenticated
  with check (reviewer_id = auth.uid());

-- REPORTS
create policy "Users can report shifts"
  on public.reports for insert
  to authenticated
  with check (reporter_id = auth.uid());

create policy "Admins can view reports"
  on public.reports for select
  to authenticated
  using (public.is_admin());

-- APP CONFIG
create policy "Anyone can read app config"
  on public.app_config for select
  using (true);

create policy "Admins manage app config"
  on public.app_config for all
  to authenticated
  using (public.is_admin())
  with check (public.is_admin());

-- ============================================================================
-- 11. TABLE & SCHEMA GRANTS (Required on modern Supabase projects alongside RLS)
-- ============================================================================
grant usage on schema public to anon, authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
grant usage, select on all sequences in schema public to authenticated;
grant execute on all functions in schema public to authenticated;
grant select on public.shifts, public.app_config to anon;
alter default privileges in schema public grant select, insert, update, delete on tables to authenticated;
