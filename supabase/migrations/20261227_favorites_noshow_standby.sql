-- ============================================================================
-- EarnZI Release v1.0.11+12 — Combined Phase 2 Upgrade
-- Part A: Favorite Crew & One-Click Re-hiring (Visibility Modes & Direct Invites)
-- Part B: No-Show Prevention (T-3h Attendance Confirmation & T-1h En Route — Zero GPS)
-- Part C: Standby Pool & Direct-Ledger Urgent Surge Replacement (Zero Escrow)
--
-- Locked Safeguards:
-- 1. Silver, Bronze & New workers NEVER receive Instant Book (public or standby).
--    Only Gold & Pro (and Employer's own explicitly invited/Favorite Crew) can 1-tap accept.
-- 2. Bookings accepted within 3 hours of shift start (including ALL Standby replacements)
--    automatically start as 'confirmed' so T-3h/T-2h cron never flags or auto-releases them.
-- 3. Manually accepting a Silver/Bronze/New Standby responder preserves
--    is_standby_replacement = true and surge_bonus_amount into Direct Ledger shift_earnings.
-- 4. When remaining slots reach 0, all open standby_alerts expire & standby_active = false.
-- 5. Unconfirmed release penalizes Reliability ONLY after the T-2h deadline; normal pre-shift
--    employer removals remain 100% zero penalty.
-- ============================================================================

-- ============================================================================
-- 1. SCHEMA EXTENSIONS & NEW TABLES
-- ============================================================================

-- 1A. Profiles: Worker Urgent Standby Alerts Opt-In
alter table public.profiles
  add column if not exists standby_alerts_enabled boolean not null default false;

create index if not exists idx_profiles_standby_active
  on public.profiles (standby_alerts_enabled)
  where role = 'worker' and standby_alerts_enabled = true and is_banned = false;

-- 1B. Favorite Crew Indexes
create index if not exists idx_favorite_crew_employer_created
  on public.favorite_crew (employer_id, created_at desc);
create index if not exists idx_favorite_crew_worker
  on public.favorite_crew (worker_id);

-- 1C. Shifts: Visibility Modes, Auto-Release T-2h Toggle, and Standby Surge Fields
alter table public.shifts
  add column if not exists visibility_mode text not null default 'public',
  add column if not exists public_release_at timestamptz,
  add column if not exists auto_release_unconfirmed boolean not null default false,
  add column if not exists standby_active boolean not null default false,
  add column if not exists standby_triggered_at timestamptz,
  add column if not exists standby_radius_km double precision not null default 10.0,
  add column if not exists standby_surge_bonus numeric(10,2) not null default 0;

alter table public.shifts
  drop constraint if exists shifts_visibility_mode_check;
alter table public.shifts
  add constraint shifts_visibility_mode_check
  check (visibility_mode in ('public', 'favorites_first', 'private_favorites'));

alter table public.shifts
  drop constraint if exists shifts_standby_surge_nonneg;
alter table public.shifts
  add constraint shifts_standby_surge_nonneg
  check (standby_surge_bonus >= 0);

create index if not exists idx_shifts_visibility_release
  on public.shifts (visibility_mode, public_release_at)
  where status = 'open';

create index if not exists idx_shifts_standby_active
  on public.shifts (standby_active, shift_date)
  where standby_active = true;

-- 1D. Applications: Booking Source, Confirmation Lifecycle & Standby Surge Snapshot
alter table public.applications
  add column if not exists booking_source text not null default 'public',
  add column if not exists confirmation_status text not null default 'not_required',
  add column if not exists confirmation_prompted_at timestamptz,
  add column if not exists confirmed_at timestamptz,
  add column if not exists on_my_way_at timestamptz,
  add column if not exists unconfirmed_alerted_at timestamptz,
  add column if not exists is_standby_replacement boolean not null default false,
  add column if not exists surge_bonus_amount numeric(10,2) not null default 0;

alter table public.applications
  drop constraint if exists applications_booking_source_check;
alter table public.applications
  add constraint applications_booking_source_check
  check (booking_source in (
    'public',
    'instant_book',
    'favorite_invite',
    'standby_instant',
    'standby_pending',
    'standby_approved'
  ));

alter table public.applications
  drop constraint if exists applications_confirmation_status_check;
alter table public.applications
  add constraint applications_confirmation_status_check
  check (confirmation_status in (
    'not_required',
    'pending_confirm',
    'confirmed',
    'on_my_way',
    'unconfirmed_risk',
    'released_unconfirmed'
  ));

alter table public.applications
  drop constraint if exists applications_surge_bonus_nonneg;
alter table public.applications
  add constraint applications_surge_bonus_nonneg
  check (surge_bonus_amount >= 0);

create index if not exists idx_applications_confirmation_lifecycle
  on public.applications (status, attendance_status, confirmation_status)
  where status = 'accepted' and attendance_status = 'not_started';

-- 1E. Shift Earnings: Direct-Ledger Surge Bonus Column (Only for Standby Replacements)
alter table public.shift_earnings
  add column if not exists surge_bonus_amount numeric(10,2) not null default 0;

alter table public.shift_earnings
  drop constraint if exists shift_earnings_surge_nonneg;
alter table public.shift_earnings
  add constraint shift_earnings_surge_nonneg
  check (surge_bonus_amount >= 0);

-- 1F. Shift Invites Table (Employer -> Favorite Crew Direct / Priority Invites)
create table if not exists public.shift_invites (
  id uuid primary key default uuid_generate_v4(),
  shift_id uuid not null references public.shifts(id) on delete cascade,
  employer_id uuid not null references public.profiles(id) on delete cascade,
  worker_id uuid not null references public.profiles(id) on delete cascade,
  status text not null default 'pending'
    check (status in ('pending', 'accepted', 'declined', 'expired')),
  created_at timestamptz not null default now(),
  responded_at timestamptz,
  unique (shift_id, worker_id)
);

create index if not exists idx_shift_invites_worker_status
  on public.shift_invites (worker_id, status, created_at desc);
create index if not exists idx_shift_invites_shift_status
  on public.shift_invites (shift_id, status);

alter table public.shift_invites enable row level security;

drop policy if exists "Participants view shift invites" on public.shift_invites;
create policy "Participants view shift invites"
  on public.shift_invites for select
  to authenticated
  using (
    worker_id = auth.uid()
    or employer_id = auth.uid()
    or public.is_admin()
  );

grant select on public.shift_invites to authenticated;

-- 1G. Standby Alerts Table (Urgent Nearby Standby Pool Notifications)
create table if not exists public.standby_alerts (
  id uuid primary key default uuid_generate_v4(),
  shift_id uuid not null references public.shifts(id) on delete cascade,
  worker_id uuid not null references public.profiles(id) on delete cascade,
  distance_km double precision,
  surge_bonus_amount numeric(10,2) not null default 0 check (surge_bonus_amount >= 0),
  status text not null default 'notified'
    check (status in ('notified', 'responded', 'accepted', 'expired', 'declined')),
  created_at timestamptz not null default now(),
  responded_at timestamptz,
  unique (shift_id, worker_id)
);

create index if not exists idx_standby_alerts_worker_status
  on public.standby_alerts (worker_id, status, created_at desc);
create index if not exists idx_standby_alerts_shift_status
  on public.standby_alerts (shift_id, status);

alter table public.standby_alerts enable row level security;

drop policy if exists "Participants view standby alerts" on public.standby_alerts;
create policy "Participants view standby alerts"
  on public.standby_alerts for select
  to authenticated
  using (
    worker_id = auth.uid()
    or exists (
      select 1 from public.shifts s
      where s.id = shift_id and s.employer_id = auth.uid()
    )
    or public.is_admin()
  );

grant select on public.standby_alerts to authenticated;

-- Enable Supabase Realtime on shift_invites & standby_alerts
alter table public.shift_invites replica identity full;
alter table public.standby_alerts replica identity full;

do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'shift_invites'
  ) then
    alter publication supabase_realtime add table public.shift_invites;
  end if;

  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'standby_alerts'
  ) then
    alter publication supabase_realtime add table public.standby_alerts;
  end if;
end $$;

-- ============================================================================
-- 2. HELPER FUNCTIONS (Visibility Guard, Confirmation Init, Skill Matching)
-- ============================================================================

-- Security-definer helper avoids circular RLS recursion between shifts, applications & invites
create or replace function public._worker_can_view_shift(
  p_shift_id          uuid,
  p_employer_id       uuid,
  p_visibility_mode   text,
  p_public_release_at timestamptz,
  p_uid               uuid
)
returns boolean
language sql
stable
security definer
set search_path = public, extensions
as $$
  select
    coalesce(p_visibility_mode, 'public') = 'public'
    or (
      p_visibility_mode = 'favorites_first'
      and p_public_release_at is not null
      and now() >= p_public_release_at
    )
    or (
      p_uid is not null and (
        p_employer_id = p_uid
        or exists (
          select 1 from public.profiles pr
          where pr.id = p_uid and pr.role = 'admin'
        )
        or exists (
          select 1 from public.shift_invites si
          where si.shift_id = p_shift_id and si.worker_id = p_uid
        )
        or exists (
          select 1 from public.applications a
          where a.shift_id = p_shift_id and a.worker_id = p_uid
        )
        or exists (
          select 1 from public.standby_alerts sa
          where sa.shift_id = p_shift_id and sa.worker_id = p_uid
        )
        or (
          p_visibility_mode = 'favorites_first'
          and exists (
            select 1 from public.favorite_crew fc
            where fc.employer_id = p_employer_id and fc.worker_id = p_uid
          )
        )
      )
    );
$$;

-- Update shifts SELECT RLS so private/favorites_first shifts NEVER leak via direct table queries
drop policy if exists "Anyone can view open or filled shifts" on public.shifts;
create policy "Anyone can view open or filled shifts"
  on public.shifts for select
  using (
    employer_id = auth.uid()
    or public.is_admin()
    or (
      status in ('open', 'filled', 'completed')
      and public._worker_can_view_shift(id, employer_id, visibility_mode, public_release_at, auth.uid())
    )
  );

-- Safeguard #1: Bookings accepted within 3 hours of shift start (or Standby replacements)
-- automatically start as 'confirmed' so T-3h/T-2h cron never flags or auto-releases them.
create or replace function public._initial_confirmation_status(
  p_shift_date date,
  p_start_time text,
  p_is_standby boolean default false
)
returns text
language plpgsql
stable
as $$
declare
  v_shift_start timestamptz;
begin
  if coalesce(p_is_standby, false) then
    return 'confirmed';
  end if;
  v_shift_start := public._parse_shift_start_ts(p_shift_date, p_start_time);
  if v_shift_start is not null and v_shift_start <= (now() + interval '3 hours') then
    return 'confirmed';
  end if;
  return 'not_required';
end;
$$;

-- Category -> Skill matching helper for PostGIS Standby Pool targeting
create or replace function public._category_matches_worker_skills(
  p_category text,
  p_skills   text[]
)
returns boolean
language plpgsql
immutable
as $$
declare
  v_cat text := lower(trim(coalesce(p_category, 'other')));
begin
  if p_skills is null or cardinality(p_skills) = 0 then
    return true;
  end if;
  if v_cat = 'other' then
    return true;
  end if;
  if v_cat = 'events' then
    return p_skills && array['Event Crew', 'Catering / Waiter', 'Ushering', 'Photography / Video'];
  elsif v_cat = 'promotions' then
    return p_skills && array['Brand Promoter', 'Flyer Distribution', 'Ushering', 'Event Crew'];
  elsif v_cat = 'retail' then
    return p_skills && array['Cashier', 'Store Helper', 'Stock Counting', 'Packing & Sorting'];
  elsif v_cat = 'cafe' then
    return p_skills && array['Catering / Waiter', 'Cashier', 'Store Helper', 'Cleaning'];
  elsif v_cat = 'delivery' then
    return p_skills && array['Bike Rider', 'Three-Wheel Rider', 'Delivery Helper', 'Packing & Sorting'];
  elsif v_cat = 'online' then
    return p_skills && array['Data Entry', 'Photography / Video'];
  elsif v_cat = 'tutoring' then
    return p_skills && array['Data Entry', 'Ushering', 'Brand Promoter'];
  end if;
  return true;
end;
$$;

-- ============================================================================
-- 3. UPDATED SLOT SYNC TRIGGER (Safeguard #3: Auto-Expire Standby When Full)
-- ============================================================================

create or replace function public.sync_application_stats()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  filled_cnt  integer;
  total_slots integer;
begin
  select count(*) into filled_cnt
  from public.applications
  where shift_id = new.shift_id
    and status in ('accepted', 'completed');

  select slots_total into total_slots
  from public.shifts
  where id = new.shift_id;

  update public.shifts
  set slots_filled = least(filled_cnt, total_slots),
      status = case
        when status = 'open' and filled_cnt >= total_slots then 'filled'
        when status = 'filled' and filled_cnt < total_slots then 'open'
        else status
      end,
      -- Safeguard #3: Immediately close standby when remaining slots reach 0
      standby_active = case
        when filled_cnt >= total_slots then false
        else standby_active
      end,
      updated_at = now()
  where id = new.shift_id;

  -- Expire remaining open standby alerts & pending invites as soon as shift fills
  if filled_cnt >= total_slots then
    update public.standby_alerts
    set status = 'expired',
        responded_at = coalesce(responded_at, now())
    where shift_id = new.shift_id
      and status in ('notified', 'responded');

    update public.shift_invites
    set status = 'expired',
        responded_at = coalesce(responded_at, now())
    where shift_id = new.shift_id
      and status = 'pending';
  end if;

  update public.profiles p
  set shifts_completed = (
        select count(*) from public.applications a
        where a.worker_id = new.worker_id and a.status = 'completed'
      ),
      total_earned = coalesce((
        select sum(e.calculated_amount)
        from public.shift_earnings e
        where e.worker_id = new.worker_id
          and e.payment_status = 'paid'
      ), 0),
      updated_at = now()
  where p.id = new.worker_id;

  return new;
end;
$$;

-- ============================================================================
-- 4. UPDATED RELIABILITY ENGINE (Penalize Unconfirmed Release After T-2h Only)
-- ============================================================================

create or replace function public.recalculate_worker_trust(
  p_worker_id          uuid,
  p_trigger_event_type text default null,
  p_application_id     uuid default null,
  p_shift_id           uuid default null,
  p_employer_id        uuid default null,
  p_summary            text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_old_score         integer;
  v_old_tier          text;
  v_old_rank          integer;
  v_old_streak        integer;
  v_best_streak       integer;
  v_rating_avg        numeric(3,2);
  v_review_count      integer;
  v_effective_rating  numeric(3,2);

  v_total_completed   integer := 0;
  v_tier_completed    integer := 0;
  v_unique_employers  integer := 0;
  v_new_score         integer := 100;
  v_new_streak        integer := 0;
  v_new_best_streak   integer := 0;
  v_target_tier       text := 'bronze';
  v_target_rank       integer := 0;
  v_new_rank          integer := 0;
  v_new_tier          text := 'bronze';

  v_rec               record;
  v_is_negative_evt   boolean := false;
  v_is_scored         boolean := true;
  v_is_positive       boolean := true;
begin
  if p_worker_id is null then
    return jsonb_build_object('ok', false);
  end if;

  select
    coalesce(reliability_score, 100),
    coalesce(worker_tier, 'bronze'),
    coalesce(on_time_streak, 0),
    coalesce(best_streak, 0),
    coalesce(rating_avg, 5.00),
    coalesce(review_count, 0)
  into
    v_old_score,
    v_old_tier,
    v_old_streak,
    v_best_streak,
    v_rating_avg,
    v_review_count
  from public.profiles
  where id = p_worker_id
  for update;

  if not found then
    return jsonb_build_object('ok', false);
  end if;

  v_old_rank := public._tier_rank(v_old_tier);

  select count(*) into v_total_completed
  from public.applications
  where worker_id = p_worker_id and status = 'completed';

  with completed_dedup as (
    select
      sub.id as app_id,
      sub.sh_employer_id as employer_id,
      sub.sh_date as shift_date,
      coalesce(sub.arrival_status, 'on_time') as arrival_status,
      coalesce(sub.check_out_confirmed_at, sub.updated_at, sub.applied_at) as event_ts
    from (
      select
        a.id,
        a.arrival_status,
        a.check_out_confirmed_at,
        a.updated_at,
        a.applied_at,
        s.employer_id as sh_employer_id,
        s.shift_date as sh_date,
        row_number() over (
          partition by s.employer_id, s.shift_date
          order by coalesce(a.check_out_confirmed_at, a.updated_at, a.applied_at) asc, a.id asc
        ) as rn
      from public.applications a
      join public.shifts s on s.id = a.shift_id
      where a.worker_id = p_worker_id
        and a.status = 'completed'
    ) sub
    where sub.rn = 1
  ),
  scored_outcomes as (
    select
      app_id,
      case
        when arrival_status = 'late' then 0.8::numeric
        else 1.0::numeric
      end as credit,
      (arrival_status <> 'late') as streak_ok,
      event_ts
    from completed_dedup

    union all

    -- Negative events: Absent/No-Show, Worker Late Cancel (< 12h),
    -- OR T-2h Unconfirmed Release (normal pre-shift employer removals remain 0 penalty).
    select
      a.id as app_id,
      0.0::numeric as credit,
      false as streak_ok,
      coalesce(a.absent_marked_at, a.cancelled_at, a.updated_at, a.applied_at) as event_ts
    from public.applications a
    where a.worker_id = p_worker_id
      and (
        a.status in ('absent', 'no_show')
        or (a.status = 'cancelled' and a.cancelled_by = 'worker' and a.is_late_cancel = true)
        or (a.status = 'cancelled' and a.confirmation_status = 'released_unconfirmed')
      )
  ),
  last_20 as (
    select credit
    from scored_outcomes
    order by event_ts desc, app_id desc
    limit 20
  )
  select
    (select count(*) from completed_dedup),
    (select count(distinct employer_id) from completed_dedup),
    case
      when (select count(*) from last_20) = 0 then 100
      else greatest(0, least(100, round(((select sum(credit) from last_20) / (select count(*) from last_20)::numeric) * 100)::integer))
    end
  into
    v_tier_completed,
    v_unique_employers,
    v_new_score;

  v_new_streak := 0;
  for v_rec in
    with completed_dedup as (
      select
        a.id as app_id,
        coalesce(a.arrival_status, 'on_time') as arrival_status,
        coalesce(a.check_out_confirmed_at, a.updated_at, a.applied_at) as event_ts
      from (
        select
          a.*,
          row_number() over (
            partition by s.employer_id, s.shift_date
            order by coalesce(a.check_out_confirmed_at, a.updated_at, a.applied_at) asc, a.id asc
          ) as rn
        from public.applications a
        join public.shifts s on s.id = a.shift_id
        where a.worker_id = p_worker_id
          and a.status = 'completed'
      ) a
      where a.rn = 1
    ),
    scored_outcomes as (
      select
        app_id,
        (arrival_status <> 'late') as streak_ok,
        event_ts
      from completed_dedup

      union all

      select
        a.id as app_id,
        false as streak_ok,
        coalesce(a.absent_marked_at, a.cancelled_at, a.updated_at, a.applied_at) as event_ts
      from public.applications a
      where a.worker_id = p_worker_id
        and (
          a.status in ('absent', 'no_show')
          or (a.status = 'cancelled' and a.cancelled_by = 'worker' and a.is_late_cancel = true)
          or (a.status = 'cancelled' and a.confirmation_status = 'released_unconfirmed')
        )
    )
    select streak_ok
    from scored_outcomes
    order by event_ts desc, app_id desc
  loop
    if v_rec.streak_ok then
      v_new_streak := v_new_streak + 1;
    else
      exit;
    end if;
  end loop;

  v_new_best_streak := greatest(v_best_streak, v_new_streak);

  v_effective_rating := case
    when v_review_count = 0 then 5.00
    else v_rating_avg
  end;

  if v_tier_completed >= 25
     and v_new_score >= 95
     and v_effective_rating >= 4.70
     and v_unique_employers >= 2 then
    v_target_tier := 'pro';
  elsif v_tier_completed >= 10
     and v_new_score >= 90
     and v_effective_rating >= 4.40 then
    v_target_tier := 'gold';
  elsif v_tier_completed >= 3
     and v_new_score >= 85
     and v_effective_rating >= 4.00 then
    v_target_tier := 'silver';
  else
    v_target_tier := 'bronze';
  end if;

  v_target_rank := public._tier_rank(v_target_tier);

  v_is_negative_evt := coalesce(p_trigger_event_type, '') in (
    'completed_late',
    'absent',
    'late_cancel',
    'unconfirmed_release',
    'rating_received'
  );

  if v_is_negative_evt and v_target_rank < v_old_rank - 1 then
    v_new_rank := v_old_rank - 1;
  else
    v_new_rank := v_target_rank;
  end if;

  v_new_tier := public._tier_from_rank(v_new_rank);

  update public.profiles
  set shifts_completed = v_total_completed,
      tier_shifts_completed = v_tier_completed,
      unique_employers_completed = v_unique_employers,
      reliability_score = v_new_score,
      on_time_streak = v_new_streak,
      best_streak = v_new_best_streak,
      worker_tier = v_new_tier,
      updated_at = now()
  where id = p_worker_id;

  if p_trigger_event_type is not null and trim(p_trigger_event_type) <> '' then
    v_is_scored := p_trigger_event_type not in (
      'early_cancel_free',
      'pending_withdrawn',
      'employer_cancelled',
      'employer_removed'
    );
    v_is_positive := p_trigger_event_type not in (
      'completed_late',
      'absent',
      'late_cancel',
      'unconfirmed_release'
    );

    insert into public.reliability_events (
      worker_id, application_id, shift_id, employer_id,
      event_type, is_scored, is_positive,
      score_before, score_after, streak_before, streak_after,
      tier_before, tier_after, summary
    )
    values (
      p_worker_id, p_application_id, p_shift_id, p_employer_id,
      p_trigger_event_type, v_is_scored, v_is_positive,
      v_old_score, v_new_score, v_old_streak, v_new_streak,
      v_old_tier, v_new_tier,
      coalesce(nullif(trim(p_summary), ''), p_trigger_event_type)
    );

    if v_new_rank > v_old_rank then
      perform public._create_notification(
        p_worker_id, p_shift_id, p_application_id, 'tier_upgrade',
        'Level Up! ' || initcap(v_new_tier) || ' Tier Unlocked',
        case v_new_tier
          when 'pro' then 'Outstanding reliability! You reached Pro Tier — 1st-priority sorting & Instant Accept unlocked.'
          when 'gold' then 'Congratulations! You reached Gold Tier — Instant Book & Gold priority sorting are now unlocked.'
          when 'silver' then 'Well done! You unlocked Silver Tier. Complete 10 shifts with 90%+ Reliability to unlock Gold & Instant Book.'
          else 'Your EarnZI Tier increased to ' || initcap(v_new_tier) || '!'
        end
      );
    end if;

    if v_new_streak > v_old_streak and v_new_streak in (3, 5, 10) then
      perform public._create_notification(
        p_worker_id, p_shift_id, p_application_id, 'streak_milestone',
        v_new_streak || '-Shift On-Time Streak!',
        'You completed ' || v_new_streak || ' shifts on time in a row. Keep it up!'
      );
    end if;
  end if;

  return jsonb_build_object(
    'worker_id', p_worker_id,
    'reliability_score', v_new_score,
    'worker_tier', v_new_tier,
    'on_time_streak', v_new_streak,
    'best_streak', v_new_best_streak,
    'shifts_completed', v_total_completed,
    'tier_shifts_completed', v_tier_completed,
    'unique_employers_completed', v_unique_employers
  );
end;
$$;

grant execute on function public.recalculate_worker_trust(uuid, text, uuid, uuid, uuid, text) to authenticated;

-- ============================================================================
-- 5. STEP 1: FAVORITE CREW & ONE-CLICK RE-HIRING RPCs
-- ============================================================================

-- 5A. Toggle Favorite Crew (1-Tap) — Allows adding any worker who completed a shift with employer
create or replace function public.toggle_favorite_worker(
  p_worker_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid      uuid := auth.uid();
  v_existing uuid;
  v_has_past boolean;
begin
  if v_uid is null then
    raise exception 'Authentication required.';
  end if;

  select id into v_existing
  from public.favorite_crew
  where employer_id = v_uid and worker_id = p_worker_id;

  if v_existing is not null then
    delete from public.favorite_crew where id = v_existing;
    return jsonb_build_object('worker_id', p_worker_id, 'is_favorite', false);
  end if;

  select exists (
    select 1
    from public.applications a
    join public.shifts s on s.id = a.shift_id
    where s.employer_id = v_uid
      and a.worker_id = p_worker_id
      and a.status = 'completed'
  ) into v_has_past;

  if not v_has_past and not public.is_admin() then
    raise exception 'You can add workers to your Favorite Crew after they complete a shift with you.';
  end if;

  insert into public.favorite_crew (employer_id, worker_id)
  values (v_uid, p_worker_id)
  on conflict (employer_id, worker_id) do nothing;

  return jsonb_build_object('worker_id', p_worker_id, 'is_favorite', true);
end;
$$;

grant execute on function public.toggle_favorite_worker(uuid) to authenticated;

-- 5B. Rich Favorite Crew List for Employer "My Crew" (Tier, Reliability, Shifts Together, Distance, Chat Anchor)
drop function if exists public.get_favorite_crew_public();
create or replace function public.get_favorite_crew_public()
returns table (
  id                   uuid,
  full_name            text,
  avatar_url           text,
  city                 text,
  skills               text[],
  languages            text[],
  has_bike             boolean,
  has_license          boolean,
  availability         text[],
  is_uni_student       boolean,
  university_name      text,
  is_verified          boolean,
  reliability_score    integer,
  worker_tier          text,
  on_time_streak       integer,
  rating_avg           numeric,
  review_count         integer,
  shifts_completed     integer,
  shifts_with_employer integer,
  worker_distance_km   double precision,
  last_application_id  uuid,
  last_shift_id        uuid,
  last_shift_title     text,
  contact_whatsapp     text
)
language sql
stable
security definer
set search_path = public, extensions
as $$
  with emp_ref as (
    select
      coalesce(
        (select s.location from public.shifts s where s.employer_id = auth.uid() and s.location is not null order by s.created_at desc limit 1),
        (select ep.home_location from public.profiles ep where ep.id = auth.uid())
      ) as loc
  )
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
    coalesce(p.worker_tier, 'bronze') as worker_tier,
    coalesce(p.on_time_streak, 0) as on_time_streak,
    coalesce(p.rating_avg, 5.00) as rating_avg,
    coalesce(p.review_count, 0) as review_count,
    coalesce(p.shifts_completed, 0) as shifts_completed,
    coalesce((
      select count(*)::integer
      from public.applications a
      join public.shifts s on s.id = a.shift_id
      where s.employer_id = auth.uid()
        and a.worker_id = p.id
        and a.status = 'completed'
    ), 0) as shifts_with_employer,
    case
      when emp_ref.loc is not null and p.home_location is not null
        then round((ST_Distance(p.home_location, emp_ref.loc) / 1000.0)::numeric, 1)::double precision
      else null
    end as worker_distance_km,
    last_app.id as last_application_id,
    last_app.shift_id as last_shift_id,
    last_app.shift_title as last_shift_title,
    coalesce(nullif(p.whatsapp, ''), p.phone) as contact_whatsapp
  from public.favorite_crew fc
  join public.profiles p on p.id = fc.worker_id
  cross join emp_ref
  left join lateral (
    select a.id, a.shift_id, s.title as shift_title
    from public.applications a
    join public.shifts s on s.id = a.shift_id
    where s.employer_id = auth.uid()
      and a.worker_id = p.id
    order by a.applied_at desc
    limit 1
  ) last_app on true
  where fc.employer_id = auth.uid()
  order by
    case coalesce(p.worker_tier, 'bronze')
      when 'pro' then 1
      when 'gold' then 2
      when 'silver' then 3
      else 4
    end asc,
    fc.created_at desc;
$$;

grant execute on function public.get_favorite_crew_public() to authenticated;

-- 5C. Invite Favorite Crew Workers (Single or All Favorites for a Shift)
create or replace function public.employer_invite_favorite_workers(
  p_shift_id   uuid,
  p_worker_ids uuid[] default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid           uuid := auth.uid();
  v_shift         public.shifts%rowtype;
  v_employer_name text;
  v_wid           uuid;
  v_invite_id     uuid;
  v_count         integer := 0;
begin
  if v_uid is null then
    raise exception 'Authentication required.';
  end if;

  select * into v_shift
  from public.shifts
  where id = p_shift_id;

  if not found then
    raise exception 'Shift not found.';
  end if;

  if v_shift.employer_id <> v_uid and not public.is_admin() then
    raise exception 'Only the shift employer can send Favorite Crew invites.';
  end if;

  if v_shift.status <> 'open' or v_shift.slots_filled >= v_shift.slots_total then
    raise exception 'This shift is no longer open or has no available slots.';
  end if;

  select coalesce(nullif(business_name, ''), nullif(full_name, ''), 'An employer')
    into v_employer_name
  from public.profiles where id = v_shift.employer_id;

  for v_wid in
    select fc.worker_id
    from public.favorite_crew fc
    join public.profiles wp on wp.id = fc.worker_id
    where fc.employer_id = v_shift.employer_id
      and wp.is_banned = false
      and (p_worker_ids is null or fc.worker_id = any(p_worker_ids))
      and not exists (
        select 1 from public.applications a
        where a.shift_id = p_shift_id
          and a.worker_id = fc.worker_id
          and a.status in ('accepted', 'completed')
      )
  loop
    insert into public.shift_invites (shift_id, employer_id, worker_id, status)
    values (p_shift_id, v_shift.employer_id, v_wid, 'pending')
    on conflict (shift_id, worker_id) do update
      set status = case
            when public.shift_invites.status in ('declined', 'expired') then 'pending'
            else public.shift_invites.status
          end,
          responded_at = case
            when public.shift_invites.status in ('declined', 'expired') then null
            else public.shift_invites.responded_at
          end,
          created_at = now()
    returning id into v_invite_id;

    perform public._create_notification(
      v_wid,
      p_shift_id,
      null,
      'favorite_shift_invite',
      'Private Shift Invite from ' || v_employer_name,
      v_employer_name || ' invited you to "' || v_shift.title || '" (Rs. ' ||
        to_char(round(v_shift.pay_amount), 'FM999,999,999') || '). Tap to accept your slot.'
    );

    v_count := v_count + 1;
  end loop;

  return jsonb_build_object(
    'shift_id', p_shift_id,
    'invited_count', v_count
  );
end;
$$;

grant execute on function public.employer_invite_favorite_workers(uuid, uuid[]) to authenticated;

-- 5D. Employer Manual Override: Publish Favorites-First / Private Shift to Public Now
create or replace function public.employer_publish_shift_public(
  p_shift_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid   uuid := auth.uid();
  v_shift public.shifts%rowtype;
begin
  if v_uid is null then
    raise exception 'Authentication required.';
  end if;

  select * into v_shift
  from public.shifts
  where id = p_shift_id
  for update;

  if not found then
    raise exception 'Shift not found.';
  end if;

  if v_shift.employer_id <> v_uid and not public.is_admin() then
    raise exception 'Only the shift employer can publish this shift publicly.';
  end if;

  update public.shifts
  set visibility_mode = 'public',
      public_release_at = null,
      updated_at = now()
  where id = p_shift_id;

  return jsonb_build_object(
    'shift_id', p_shift_id,
    'visibility_mode', 'public'
  );
end;
$$;

grant execute on function public.employer_publish_shift_public(uuid) to authenticated;

-- 5E. Worker 1-Tap Accept or Decline a Private Favorite Crew Invite (Atomic Slot Lock)
create or replace function public.worker_respond_shift_invite(
  p_invite_id uuid,
  p_accept    boolean
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid              uuid := auth.uid();
  v_now              timestamptz := now();
  v_invite           public.shift_invites%rowtype;
  v_shift            public.shifts%rowtype;
  v_worker_name      text;
  v_app_id           uuid;
  v_init_confirm     text;
  v_slots_filled_now integer;
  v_shift_status_now text;
begin
  if v_uid is null then
    raise exception 'Authentication required.';
  end if;

  select * into v_invite
  from public.shift_invites
  where id = p_invite_id
  for update;

  if not found then
    raise exception 'Shift invitation not found.';
  end if;

  if v_invite.worker_id <> v_uid then
    raise exception 'You can only respond to your own shift invitations.';
  end if;

  if v_invite.status <> 'pending' then
    raise exception 'This invitation has already been %.', v_invite.status;
  end if;

  select coalesce(nullif(full_name, ''), 'A worker') into v_worker_name
  from public.profiles where id = v_uid;

  if not coalesce(p_accept, false) then
    update public.shift_invites
    set status = 'declined',
        responded_at = v_now
    where id = p_invite_id;

    select * into v_shift from public.shifts where id = v_invite.shift_id;

    perform public._create_notification(
      v_invite.employer_id,
      v_invite.shift_id,
      null,
      'invite_declined',
      'Invite Declined • ' || coalesce(v_shift.title, 'Shift'),
      v_worker_name || ' declined your private shift invitation.'
    );

    return jsonb_build_object(
      'invite_id', p_invite_id,
      'status', 'declined'
    );
  end if;

  -- Lock shift row FOR UPDATE to prevent race-condition overbooking
  select * into v_shift
  from public.shifts
  where id = v_invite.shift_id
    and status = 'open'
    and shift_date >= current_date
    and slots_filled < slots_total
  for update;

  if not found then
    update public.shift_invites
    set status = 'expired',
        responded_at = v_now
    where id = p_invite_id;
    raise exception 'All slots for this shift are already filled.';
  end if;

  v_init_confirm := public._initial_confirmation_status(
    v_shift.shift_date,
    v_shift.start_time,
    false
  );

  -- Insert or upgrade existing pending application directly into accepted (Employer hand-picked Favorite)
  insert into public.applications (
    shift_id,
    worker_id,
    status,
    attendance_status,
    auto_booked,
    booking_source,
    confirmation_status,
    confirmed_at,
    note
  )
  values (
    v_shift.id,
    v_uid,
    'accepted',
    'not_started',
    true,
    'favorite_invite',
    v_init_confirm,
    case when v_init_confirm = 'confirmed' then v_now else null end,
    'Accepted via Favorite Crew Invite'
  )
  on conflict (shift_id, worker_id) do update
    set status = 'accepted',
        attendance_status = 'not_started',
        auto_booked = true,
        booking_source = 'favorite_invite',
        confirmation_status = v_init_confirm,
        confirmed_at = case when v_init_confirm = 'confirmed' then v_now else null end,
        updated_at = v_now
  returning id into v_app_id;

  update public.shift_invites
  set status = 'accepted',
      responded_at = v_now
  where id = p_invite_id;

  select slots_filled, status
    into v_slots_filled_now, v_shift_status_now
  from public.shifts where id = v_shift.id;

  perform public._create_notification(
    v_shift.employer_id,
    v_shift.id,
    v_app_id,
    'invite_accepted',
    'Favorite Invite Accepted • ' || v_shift.title,
    v_worker_name || ' accepted your Favorite Crew invitation and confirmed a slot.'
  );

  perform public._create_notification(
    v_uid,
    v_shift.id,
    v_app_id,
    'application_accepted',
    'Shift Confirmed • ' || v_shift.title,
    'You accepted the private invite at ' || v_shift.venue_name || '. View details in My Shifts.'
  );

  return jsonb_build_object(
    'invite_id', p_invite_id,
    'application_id', v_app_id,
    'shift_id', v_shift.id,
    'status', 'accepted',
    'slots_filled', v_slots_filled_now,
    'slots_total', v_shift.slots_total,
    'shift_status', v_shift_status_now
  );
end;
$$;

grant execute on function public.worker_respond_shift_invite(uuid, boolean) to authenticated;

-- 5F. Worker Fetch Pending Shift Invites
create or replace function public.get_my_shift_invites()
returns jsonb
language sql
stable
security definer
set search_path = public, extensions
as $$
  select coalesce(jsonb_agg(row_to_json(t) order by t.created_at desc), '[]'::jsonb)
  from (
    select
      si.id,
      si.shift_id,
      si.employer_id,
      si.worker_id,
      si.status,
      si.created_at,
      si.responded_at,
      jsonb_build_object(
        'id', s.id,
        'employer_id', s.employer_id,
        'employer_name', coalesce(nullif(e.business_name, ''), nullif(e.full_name, ''), 'EarnZI Partner'),
        'employer_verified', coalesce(e.is_verified, false),
        'title', s.title,
        'category', s.category,
        'work_mode', s.work_mode,
        'booking_mode', coalesce(s.booking_mode, 'manual'),
        'visibility_mode', coalesce(s.visibility_mode, 'public'),
        'public_release_at', s.public_release_at,
        'venue_name', s.venue_name,
        'city', s.city,
        'address', s.address,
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
        'status', s.status,
        'distance_km', case
          when s.location is not null and wp.home_location is not null
            then round((ST_Distance(s.location, wp.home_location) / 1000.0)::numeric, 1)::double precision
          else null
        end
      ) as shift
    from public.shift_invites si
    join public.shifts s on s.id = si.shift_id
    left join public.profiles e on e.id = s.employer_id
    left join public.profiles wp on wp.id = si.worker_id
    where si.worker_id = auth.uid()
      and si.status = 'pending'
      and s.status = 'open'
      and s.shift_date >= current_date
      and s.slots_filled < s.slots_total
  ) t;
$$;

grant execute on function public.get_my_shift_invites() to authenticated;

-- ============================================================================
-- 6. STEP 2: NO-SHOW PREVENTION RPCs (T-3h Confirmation, T-1h En Route, T-2h Release)
-- ============================================================================

-- 6A. Worker Confirm Attendance (T-3h Prompt)
create or replace function public.worker_confirm_attendance(
  p_application_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid         uuid := auth.uid();
  v_now         timestamptz := now();
  v_app         public.applications%rowtype;
  v_shift       public.shifts%rowtype;
  v_worker_name text;
begin
  if v_uid is null then
    raise exception 'Authentication required.';
  end if;

  select * into v_app
  from public.applications
  where id = p_application_id
  for update;

  if not found then
    raise exception 'Booking not found.';
  end if;

  if v_app.worker_id <> v_uid then
    raise exception 'You can only confirm your own shift booking.';
  end if;

  if v_app.status <> 'accepted' or v_app.attendance_status <> 'not_started' then
    raise exception 'Only upcoming booked shifts can be confirmed.';
  end if;

  select * into v_shift from public.shifts where id = v_app.shift_id;
  select coalesce(nullif(full_name, ''), 'Worker') into v_worker_name
  from public.profiles where id = v_uid;

  update public.applications
  set confirmation_status = 'confirmed',
      confirmed_at = v_now,
      updated_at = v_now
  where id = p_application_id;

  perform public._create_notification(
    v_shift.employer_id,
    v_shift.id,
    v_app.id,
    'attendance_confirmed',
    'Attendance Confirmed • ' || v_worker_name,
    v_worker_name || ' confirmed attendance for "' || v_shift.title || '".'
  );

  return jsonb_build_object(
    'application_id', v_app.id,
    'confirmation_status', 'confirmed',
    'confirmed_at', v_now
  );
end;
$$;

grant execute on function public.worker_confirm_attendance(uuid) to authenticated;

-- 6B. Worker Mark "Heading to Workplace" -> "En Route" (Purely Tap-Based, Zero GPS)
create or replace function public.worker_mark_on_my_way(
  p_application_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid         uuid := auth.uid();
  v_now         timestamptz := now();
  v_app         public.applications%rowtype;
  v_shift       public.shifts%rowtype;
  v_worker_name text;
begin
  if v_uid is null then
    raise exception 'Authentication required.';
  end if;

  select * into v_app
  from public.applications
  where id = p_application_id
  for update;

  if not found then
    raise exception 'Booking not found.';
  end if;

  if v_app.worker_id <> v_uid then
    raise exception 'You can only update your own shift booking.';
  end if;

  if v_app.status <> 'accepted' or v_app.attendance_status <> 'not_started' then
    raise exception 'Only upcoming booked shifts can be updated to En Route.';
  end if;

  if v_app.confirmation_status not in ('confirmed', 'on_my_way') then
    raise exception 'Please confirm your attendance before marking En Route.';
  end if;

  select * into v_shift from public.shifts where id = v_app.shift_id;
  select coalesce(nullif(full_name, ''), 'Worker') into v_worker_name
  from public.profiles where id = v_uid;

  update public.applications
  set confirmation_status = 'on_my_way',
      on_my_way_at = coalesce(on_my_way_at, v_now),
      updated_at = v_now
  where id = p_application_id;

  perform public._create_notification(
    v_shift.employer_id,
    v_shift.id,
    v_app.id,
    'worker_en_route',
    'Worker En Route • ' || v_worker_name,
    v_worker_name || ' is heading to ' || v_shift.venue_name || ' for "' || v_shift.title || '".'
  );

  return jsonb_build_object(
    'application_id', v_app.id,
    'confirmation_status', 'on_my_way',
    'on_my_way_at', v_now
  );
end;
$$;

grant execute on function public.worker_mark_on_my_way(uuid) to authenticated;

-- 6C. Employer Toggle Per-Shift Auto-Release at T-2h
create or replace function public.employer_toggle_auto_release(
  p_shift_id uuid,
  p_enabled  boolean
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid   uuid := auth.uid();
  v_shift public.shifts%rowtype;
begin
  if v_uid is null then
    raise exception 'Authentication required.';
  end if;

  select * into v_shift from public.shifts where id = p_shift_id for update;
  if not found then
    raise exception 'Shift not found.';
  end if;

  if v_shift.employer_id <> v_uid and not public.is_admin() then
    raise exception 'Only the shift employer can update auto-release settings.';
  end if;

  update public.shifts
  set auto_release_unconfirmed = coalesce(p_enabled, false),
      updated_at = now()
  where id = p_shift_id;

  return jsonb_build_object(
    'shift_id', p_shift_id,
    'auto_release_unconfirmed', coalesce(p_enabled, false)
  );
end;
$$;

grant execute on function public.employer_toggle_auto_release(uuid, boolean) to authenticated;

-- ============================================================================
-- 7. STEP 3: STANDBY POOL & URGENT SURGE REPLACEMENT RPCs
-- ============================================================================

-- 7A. Internal Standby Engine (callable by employer RPC, unconfirmed release, or pg_cron)
create or replace function public._trigger_standby_internal(
  p_shift_id    uuid,
  p_surge_bonus numeric default 0,
  p_radius_km   double precision default 10.0
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_now             timestamptz := now();
  v_shift           public.shifts%rowtype;
  v_surge           numeric(10,2) := greatest(round(coalesce(p_surge_bonus, 0)::numeric, 2), 0);
  v_radius          double precision := greatest(1.0, least(coalesce(p_radius_km, 10.0), 50.0));
  v_rec             record;
  v_notified_pool   integer := 0;
  v_notified_backup integer := 0;
  v_dist_label      text;
  v_bonus_label     text;
begin
  select * into v_shift
  from public.shifts
  where id = p_shift_id
  for update;

  if not found then
    raise exception 'Shift not found.';
  end if;

  if v_shift.slots_filled >= v_shift.slots_total or v_shift.status not in ('open', 'filled') then
    raise exception 'No open slots remain on this shift to trigger Standby Replacement.';
  end if;

  -- Reopen shift & mark Urgent Standby Active (make visible to notified standby pool)
  update public.shifts
  set status = 'open',
      is_urgent = true,
      standby_active = true,
      standby_triggered_at = v_now,
      standby_radius_km = v_radius,
      standby_surge_bonus = v_surge,
      updated_at = v_now
  where id = p_shift_id;

  v_bonus_label := case
    when v_surge > 0 then ' • +Rs. ' || to_char(round(v_surge), 'FM999,999,999') || ' Surge Bonus'
    else ''
  end;

  -- 1. Notify nearby opted-in Standby workers (PostGIS distance + skill match) & opted-in Favorites
  for v_rec in
    select
      p.id as worker_id,
      coalesce(p.worker_tier, 'bronze') as worker_tier,
      case
        when v_shift.location is not null and p.home_location is not null
          then round((ST_Distance(p.home_location, v_shift.location) / 1000.0)::numeric, 1)::double precision
        else null
      end as dist_km,
      exists (
        select 1 from public.favorite_crew fc
        where fc.employer_id = v_shift.employer_id and fc.worker_id = p.id
      ) as is_fav
    from public.profiles p
    where p.role = 'worker'
      and p.is_banned = false
      and p.onboarding_completed = true
      and p.id <> v_shift.employer_id
      and (
        p.standby_alerts_enabled = true
        or exists (
          select 1 from public.favorite_crew fc
          where fc.employer_id = v_shift.employer_id and fc.worker_id = p.id
        )
      )
      and not exists (
        select 1 from public.applications a
        where a.shift_id = p_shift_id
          and a.worker_id = p.id
          and a.status in ('accepted', 'completed', 'absent', 'no_show', 'cancelled')
      )
      and (
        v_shift.work_mode = 'online'
        or v_shift.location is null
        or (
          p.home_location is not null
          and ST_DWithin(p.home_location, v_shift.location, v_radius * 1000.0)
        )
      )
      and (
        public._category_matches_worker_skills(v_shift.category, p.skills)
        or exists (
          select 1 from public.favorite_crew fc
          where fc.employer_id = v_shift.employer_id and fc.worker_id = p.id
        )
      )
    order by
      case when exists (
        select 1 from public.favorite_crew fc
        where fc.employer_id = v_shift.employer_id and fc.worker_id = p.id
      ) then 0 else 1 end asc,
      case coalesce(p.worker_tier, 'bronze')
        when 'pro' then 1
        when 'gold' then 2
        when 'silver' then 3
        else 4
      end asc
    limit 60
  loop
    insert into public.standby_alerts (shift_id, worker_id, distance_km, surge_bonus_amount, status)
    values (p_shift_id, v_rec.worker_id, v_rec.dist_km, v_surge, 'notified')
    on conflict (shift_id, worker_id) do update
      set distance_km = excluded.distance_km,
          surge_bonus_amount = excluded.surge_bonus_amount,
          status = case
            when public.standby_alerts.status in ('expired', 'declined', 'notified') then 'notified'
            else public.standby_alerts.status
          end,
          created_at = v_now;

    v_dist_label := case
      when v_rec.dist_km is not null then ' • ' || v_rec.dist_km || ' km away'
      else ''
    end;

    perform public._create_notification(
      v_rec.worker_id,
      p_shift_id,
      null,
      'standby_urgent_shift',
      '⚡ Urgent Shift' || v_dist_label || v_bonus_label,
      v_shift.title || ' at ' || v_shift.venue_name || ' (' || v_shift.start_time || ' - ' || v_shift.end_time || '). ' ||
        case
          when v_rec.worker_tier in ('gold', 'pro') or v_rec.is_fav
            then 'Tap for 1-tap Instant Accept!'
          else 'Tap to respond for priority Employer approval.'
        end
    );

    v_notified_pool := v_notified_pool + 1;
  end loop;

  -- 2. Also notify any remaining "Other Applicants" (pending) who already applied to this shift
  for v_rec in
    select
      a.id as app_id,
      a.worker_id,
      coalesce(p.worker_tier, 'bronze') as worker_tier,
      case
        when v_shift.location is not null and p.home_location is not null
          then round((ST_Distance(p.home_location, v_shift.location) / 1000.0)::numeric, 1)::double precision
        else null
      end as dist_km
    from public.applications a
    join public.profiles p on p.id = a.worker_id
    where a.shift_id = p_shift_id
      and a.status = 'pending'
      and p.is_banned = false
      and not exists (
        select 1 from public.standby_alerts sa
        where sa.shift_id = p_shift_id and sa.worker_id = a.worker_id and sa.created_at = v_now
      )
  loop
    insert into public.standby_alerts (shift_id, worker_id, distance_km, surge_bonus_amount, status)
    values (p_shift_id, v_rec.worker_id, v_rec.dist_km, v_surge, 'notified')
    on conflict (shift_id, worker_id) do update
      set surge_bonus_amount = excluded.surge_bonus_amount,
          status = 'notified',
          created_at = v_now;

    v_dist_label := case
      when v_rec.dist_km is not null then ' • ' || v_rec.dist_km || ' km away'
      else ''
    end;

    perform public._create_notification(
      v_rec.worker_id,
      p_shift_id,
      v_rec.app_id,
      'standby_urgent_shift',
      '⚡ Slot Opened • Urgent Shift' || v_dist_label || v_bonus_label,
      'A slot just opened on "' || v_shift.title || '" at ' || v_shift.venue_name || '. Respond now!'
    );

    v_notified_backup := v_notified_backup + 1;
  end loop;

  return jsonb_build_object(
    'shift_id', p_shift_id,
    'standby_active', true,
    'surge_bonus_amount', v_surge,
    'radius_km', v_radius,
    'notified_standby_count', v_notified_pool,
    'notified_backup_count', v_notified_backup,
    'total_notified', v_notified_pool + v_notified_backup
  );
end;
$$;

-- 7B. Employer Trigger Standby Replacement RPC
create or replace function public.employer_trigger_standby(
  p_shift_id    uuid,
  p_surge_bonus numeric default 0,
  p_radius_km   double precision default 10.0
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid   uuid := auth.uid();
  v_shift public.shifts%rowtype;
begin
  if v_uid is null then
    raise exception 'Authentication required.';
  end if;

  select * into v_shift from public.shifts where id = p_shift_id;
  if not found then
    raise exception 'Shift not found.';
  end if;

  if v_shift.employer_id <> v_uid and not public.is_admin() then
    raise exception 'Only the shift employer can trigger Standby Replacement.';
  end if;

  return public._trigger_standby_internal(p_shift_id, p_surge_bonus, p_radius_km);
end;
$$;

grant execute on function public.employer_trigger_standby(uuid, numeric, double precision) to authenticated;

-- 7C. Employer Release Unconfirmed Worker (Post T-2h Only) + Optional Standby Trigger
create or replace function public.employer_release_unconfirmed_worker(
  p_application_id  uuid,
  p_trigger_standby boolean default false,
  p_surge_bonus     numeric default 0,
  p_radius_km       double precision default 10.0
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid          uuid := auth.uid();
  v_now          timestamptz := now();
  v_app          public.applications%rowtype;
  v_shift        public.shifts%rowtype;
  v_shift_start  timestamptz;
  v_filled_after integer;
  v_status_after text;
  v_standby_res  jsonb := null;
begin
  if v_uid is null then
    raise exception 'Authentication required.';
  end if;

  select * into v_app
  from public.applications
  where id = p_application_id
  for update;

  if not found then
    raise exception 'Booking not found.';
  end if;

  select * into v_shift
  from public.shifts
  where id = v_app.shift_id
  for update;

  if v_shift.employer_id <> v_uid and not public.is_admin() then
    raise exception 'Only the shift employer can release an unconfirmed worker.';
  end if;

  if v_app.status <> 'accepted' or v_app.attendance_status <> 'not_started' then
    raise exception 'Only upcoming booked workers who have not checked in can be released.';
  end if;

  if v_app.confirmation_status in ('confirmed', 'on_my_way') then
    raise exception 'This worker has already confirmed attendance.';
  end if;

  v_shift_start := public._parse_shift_start_ts(v_shift.shift_date, v_shift.start_time);

  -- Strictly enforce post T-2h deadline before applying unconfirmed_release reliability rule
  if v_app.confirmation_status <> 'unconfirmed_risk'
     and (v_shift_start is null or v_shift_start > (v_now + interval '2 hours')) then
    raise exception 'Workers can only be released as Unconfirmed after the T-2h confirmation deadline.';
  end if;

  update public.applications
  set status = 'cancelled',
      confirmation_status = 'released_unconfirmed',
      cancelled_by = 'employer',
      cancelled_at = v_now,
      is_late_cancel = false,
      removed_reason = 'Did not confirm attendance by T-2h deadline',
      updated_at = v_now
  where id = p_application_id;

  select slots_filled, status
    into v_filled_after, v_status_after
  from public.shifts where id = v_shift.id;

  perform public.recalculate_worker_trust(
    v_app.worker_id,
    'unconfirmed_release',
    v_app.id,
    v_shift.id,
    v_shift.employer_id,
    'Released after missing T-2h attendance confirmation for "' || v_shift.title || '"'
  );

  perform public._create_notification(
    v_app.worker_id,
    v_shift.id,
    v_app.id,
    'released_unconfirmed',
    'Booking Released • Unconfirmed',
    'Your slot for "' || v_shift.title || '" was released because attendance was not confirmed before the 2-hour deadline.'
  );

  if coalesce(p_trigger_standby, false) then
    v_standby_res := public._trigger_standby_internal(v_shift.id, p_surge_bonus, p_radius_km);
  end if;

  return jsonb_build_object(
    'application_id', v_app.id,
    'shift_id', v_shift.id,
    'slots_filled', v_filled_after,
    'slots_remaining', greatest(v_shift.slots_total - v_filled_after, 0),
    'shift_status', v_status_after,
    'standby', v_standby_res
  );
end;
$$;

grant execute on function public.employer_release_unconfirmed_worker(uuid, boolean, numeric, double precision) to authenticated;

-- 7D. Worker Respond / Instant-Accept Urgent Standby Shift
--     CRITICAL TIER RULE:
--     - Gold & Pro (and Employer's Favorite Crew) -> 1-Tap Instant Accept (atomic FOR UPDATE lock)
--     - Silver, Bronze, New -> NEVER auto-booked; jumps to top of Employer's Urgent Standby Responses
create or replace function public.worker_respond_standby_shift(
  p_shift_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid              uuid := auth.uid();
  v_now              timestamptz := now();
  v_onboarded        boolean;
  v_worker_name      text;
  v_worker_tier      text;
  v_reliability      integer;
  v_is_favorite      boolean := false;
  v_can_instant      boolean := false;
  v_shift            public.shifts%rowtype;
  v_surge            numeric(10,2) := 0;
  v_app_id           uuid;
  v_slots_filled_now integer;
  v_shift_status_now text;
  v_bonus_text       text;
begin
  if v_uid is null then
    raise exception 'Authentication required.';
  end if;

  select
    onboarding_completed,
    coalesce(nullif(full_name, ''), 'A worker'),
    coalesce(worker_tier, 'bronze'),
    coalesce(reliability_score, 100)
  into
    v_onboarded,
    v_worker_name,
    v_worker_tier,
    v_reliability
  from public.profiles
  where id = v_uid;

  if not coalesce(v_onboarded, false) then
    raise exception 'Please finish your quick profile setup first.';
  end if;

  -- Lock shift row FOR UPDATE to guarantee zero race-condition overbooking
  select * into v_shift
  from public.shifts
  where id = p_shift_id
    and status = 'open'
    and standby_active = true
    and slots_filled < slots_total
  for update;

  if not found then
    raise exception 'This urgent standby slot has already been filled.';
  end if;

  if exists (
    select 1 from public.applications
    where shift_id = p_shift_id
      and worker_id = v_uid
      and status in ('accepted', 'completed')
  ) then
    raise exception 'You are already booked on this shift.';
  end if;

  select exists (
    select 1 from public.favorite_crew
    where employer_id = v_shift.employer_id and worker_id = v_uid
  ) into v_is_favorite;

  -- STRICT TIER ENFORCEMENT: Silver, Bronze & New MUST NEVER get Instant Book
  v_can_instant := (v_worker_tier in ('gold', 'pro') or v_is_favorite);
  v_surge := greatest(coalesce(v_shift.standby_surge_bonus, 0), 0);
  v_bonus_text := case
    when v_surge > 0 then ' (+Rs. ' || to_char(round(v_surge), 'FM999,999,999') || ' Surge Bonus)'
    else ''
  end;

  if v_can_instant then
    -- Safeguard #1: Standby replacements start as confirmed immediately
    insert into public.applications (
      shift_id,
      worker_id,
      status,
      attendance_status,
      auto_booked,
      booking_source,
      confirmation_status,
      confirmed_at,
      is_standby_replacement,
      surge_bonus_amount,
      note
    )
    values (
      p_shift_id,
      v_uid,
      'accepted',
      'not_started',
      true,
      'standby_instant',
      'confirmed',
      v_now,
      true,
      v_surge,
      'Urgent Standby Instant Accept'
    )
    on conflict (shift_id, worker_id) do update
      set status = 'accepted',
          attendance_status = 'not_started',
          auto_booked = true,
          booking_source = 'standby_instant',
          confirmation_status = 'confirmed',
          confirmed_at = v_now,
          is_standby_replacement = true,
          surge_bonus_amount = v_surge,
          updated_at = v_now
    returning id into v_app_id;

    update public.standby_alerts
    set status = 'accepted',
        responded_at = v_now
    where shift_id = p_shift_id and worker_id = v_uid;

    select slots_filled, status
      into v_slots_filled_now, v_shift_status_now
    from public.shifts where id = p_shift_id;

    perform public._create_notification(
      v_shift.employer_id,
      p_shift_id,
      v_app_id,
      'standby_filled',
      '⚡ Standby Slot Filled • ' || v_worker_name,
      v_worker_name || ' (' ||
        case when v_is_favorite then 'Favorite Crew' else initcap(v_worker_tier) || ' Tier' end ||
        ' • ' || v_reliability || '% Reliable) instant-accepted your urgent slot' || v_bonus_text || '.'
    );

    perform public._create_notification(
      v_uid,
      p_shift_id,
      v_app_id,
      'standby_accepted',
      '⚡ Confirmed Urgent Shift • ' || v_shift.title,
      'Your urgent standby slot at ' || v_shift.venue_name || ' is confirmed' || v_bonus_text || '. Open My Shifts to check in upon arrival.'
    );

    return jsonb_build_object(
      'application_id', v_app_id,
      'shift_id', p_shift_id,
      'instant_accepted', true,
      'application_status', 'accepted',
      'surge_bonus_amount', v_surge,
      'slots_filled', v_slots_filled_now,
      'slots_total', v_shift.slots_total,
      'shift_status', v_shift_status_now
    );
  else
    -- Silver, Bronze, New -> NEVER auto-booked; prioritized at top of Employer's Urgent Standby Responses
    insert into public.applications (
      shift_id,
      worker_id,
      status,
      attendance_status,
      auto_booked,
      booking_source,
      confirmation_status,
      is_standby_replacement,
      surge_bonus_amount,
      note
    )
    values (
      p_shift_id,
      v_uid,
      'pending',
      'not_started',
      false,
      'standby_pending',
      'not_required',
      true,
      v_surge,
      'Urgent Standby Response'
    )
    on conflict (shift_id, worker_id) do update
      set status = 'pending',
          booking_source = 'standby_pending',
          is_standby_replacement = true,
          surge_bonus_amount = v_surge,
          updated_at = v_now
    returning id into v_app_id;

    update public.standby_alerts
    set status = 'responded',
        responded_at = v_now
    where shift_id = p_shift_id and worker_id = v_uid;

    perform public._create_notification(
      v_shift.employer_id,
      p_shift_id,
      v_app_id,
      'standby_response',
      '⚡ Urgent Standby Response • ' || v_worker_name,
      v_worker_name || ' responded to your urgent standby alert for "' || v_shift.title || '". Tap to review and approve.'
    );

    return jsonb_build_object(
      'application_id', v_app_id,
      'shift_id', p_shift_id,
      'instant_accepted', false,
      'application_status', 'pending',
      'surge_bonus_amount', v_surge,
      'slots_filled', v_shift.slots_filled,
      'slots_total', v_shift.slots_total,
      'shift_status', v_shift.status
    );
  end if;
end;
$$;

grant execute on function public.worker_respond_standby_shift(uuid) to authenticated;

-- 7E. Worker Fetch Active Urgent Standby Alerts
create or replace function public.get_my_standby_alerts()
returns jsonb
language sql
stable
security definer
set search_path = public, extensions
as $$
  select coalesce(jsonb_agg(row_to_json(t) order by t.created_at desc), '[]'::jsonb)
  from (
    select
      sa.id,
      sa.shift_id,
      sa.worker_id,
      sa.distance_km,
      coalesce(sa.surge_bonus_amount, s.standby_surge_bonus, 0) as surge_bonus_amount,
      sa.status,
      sa.created_at,
      sa.responded_at,
      (
        coalesce(wp.worker_tier, 'bronze') in ('gold', 'pro')
        or exists (
          select 1 from public.favorite_crew fc
          where fc.employer_id = s.employer_id and fc.worker_id = sa.worker_id
        )
      ) as can_instant_accept,
      exists (
        select 1 from public.favorite_crew fc
        where fc.employer_id = s.employer_id and fc.worker_id = sa.worker_id
      ) as is_employer_favorite,
      jsonb_build_object(
        'id', s.id,
        'employer_id', s.employer_id,
        'employer_name', coalesce(nullif(e.business_name, ''), nullif(e.full_name, ''), 'EarnZI Partner'),
        'employer_verified', coalesce(e.is_verified, false),
        'title', s.title,
        'category', s.category,
        'work_mode', s.work_mode,
        'booking_mode', coalesce(s.booking_mode, 'manual'),
        'visibility_mode', coalesce(s.visibility_mode, 'public'),
        'standby_active', coalesce(s.standby_active, false),
        'standby_surge_bonus', coalesce(s.standby_surge_bonus, 0),
        'venue_name', s.venue_name,
        'city', s.city,
        'address', s.address,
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
        'status', s.status,
        'distance_km', sa.distance_km
      ) as shift
    from public.standby_alerts sa
    join public.shifts s on s.id = sa.shift_id
    join public.profiles wp on wp.id = sa.worker_id
    left join public.profiles e on e.id = s.employer_id
    where sa.worker_id = auth.uid()
      and sa.status in ('notified', 'responded')
      and s.status = 'open'
      and s.standby_active = true
      and s.slots_filled < s.slots_total
      and s.shift_date >= current_date
  ) t;
$$;

grant execute on function public.get_my_standby_alerts() to authenticated;

-- ============================================================================
-- 8. SCHEDULED LIFECYCLE CRON FUNCTION (Asia/Colombo, Idempotent, Runs Every 5 Min)
-- ============================================================================

create or replace function public.process_shift_lifecycle_jobs()
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_now                timestamptz := now();
  v_published_count    integer := 0;
  v_t3h_prompted       integer := 0;
  v_t2h_flagged        integer := 0;
  v_t2h_auto_released  integer := 0;
  v_rec                record;
begin
  -- JOB A: Automatically publish Favorites-First shifts whose priority window has expired
  update public.shifts
  set visibility_mode = 'public',
      public_release_at = null,
      updated_at = v_now
  where status = 'open'
    and visibility_mode = 'favorites_first'
    and public_release_at is not null
    and public_release_at <= v_now;
  get diagnostics v_published_count = row_count;

  -- JOB B: T-3h Mandatory "Confirm Attendance" Prompt (Asia/Colombo wall-clock)
  -- Skips bookings already confirmed (including Safeguard #1 bookings accepted within 3h)
  for v_rec in
    select
      a.id as app_id,
      a.worker_id,
      s.id as shift_id,
      s.title as shift_title,
      s.venue_name,
      s.start_time,
      public._parse_shift_start_ts(s.shift_date, s.start_time) as shift_start_ts
    from public.applications a
    join public.shifts s on s.id = a.shift_id
    where a.status = 'accepted'
      and a.attendance_status = 'not_started'
      and a.confirmation_status = 'not_required'
      and a.confirmation_prompted_at is null
      and s.status in ('open', 'filled')
      and s.shift_date between (current_date - 1) and (current_date + 1)
      and public._parse_shift_start_ts(s.shift_date, s.start_time) is not null
      and public._parse_shift_start_ts(s.shift_date, s.start_time) <= (v_now + interval '3 hours')
      and public._parse_shift_start_ts(s.shift_date, s.start_time) > (v_now + interval '2 hours')
    for update of a skip locked
  loop
    update public.applications
    set confirmation_status = 'pending_confirm',
        confirmation_prompted_at = v_now,
        updated_at = v_now
    where id = v_rec.app_id;

    perform public._create_notification(
      v_rec.worker_id,
      v_rec.shift_id,
      v_rec.app_id,
      'confirm_attendance_t3h',
      'Confirm Attendance • Starts in 3 Hours',
      'Confirm your attendance for "' || v_rec.shift_title || '" at ' || v_rec.venue_name || ' (' || v_rec.start_time || '). Please confirm within 1 hour.'
    );

    v_t3h_prompted := v_t3h_prompted + 1;
  end loop;

  -- JOB C: T-2h Unconfirmed Deadline (Employer Alert by Default, OR Auto-Release + Standby)
  for v_rec in
    select
      a.id as app_id,
      a.worker_id,
      s.id as shift_id,
      s.employer_id,
      s.title as shift_title,
      s.auto_release_unconfirmed,
      s.standby_radius_km,
      s.standby_surge_bonus,
      coalesce(nullif(wp.full_name, ''), 'A booked worker') as worker_name
    from public.applications a
    join public.shifts s on s.id = a.shift_id
    left join public.profiles wp on wp.id = a.worker_id
    where a.status = 'accepted'
      and a.attendance_status = 'not_started'
      and a.confirmation_status in ('not_required', 'pending_confirm')
      and a.unconfirmed_alerted_at is null
      and s.status in ('open', 'filled')
      and s.shift_date between (current_date - 1) and (current_date + 1)
      and public._parse_shift_start_ts(s.shift_date, s.start_time) is not null
      and public._parse_shift_start_ts(s.shift_date, s.start_time) <= (v_now + interval '2 hours')
      and public._parse_shift_start_ts(s.shift_date, s.start_time) > v_now
    for update of a skip locked
  loop
    if coalesce(v_rec.auto_release_unconfirmed, false) then
      update public.applications
      set status = 'cancelled',
          confirmation_status = 'released_unconfirmed',
          cancelled_by = 'employer',
          cancelled_at = v_now,
          unconfirmed_alerted_at = v_now,
          removed_reason = 'Auto-released at T-2h (unconfirmed attendance)',
          updated_at = v_now
      where id = v_rec.app_id;

      perform public.recalculate_worker_trust(
        v_rec.worker_id,
        'unconfirmed_release',
        v_rec.app_id,
        v_rec.shift_id,
        v_rec.employer_id,
        'Auto-released after missing T-2h attendance confirmation for "' || v_rec.shift_title || '"'
      );

      perform public._create_notification(
        v_rec.worker_id,
        v_rec.shift_id,
        v_rec.app_id,
        'released_unconfirmed',
        'Booking Auto-Released • Unconfirmed',
        'Your booking for "' || v_rec.shift_title || '" was auto-released at T-2h because attendance was not confirmed.'
      );

      perform public._create_notification(
        v_rec.employer_id,
        v_rec.shift_id,
        v_rec.app_id,
        'auto_released_standby',
        'Auto-Released Unconfirmed Worker • Standby Active',
        v_rec.worker_name || ' did not confirm by T-2h for "' || v_rec.shift_title || '". +1 slot reopened and Standby alerts were sent.'
      );

      -- Automatically trigger Standby Pool alert for the reopened slot
      begin
        perform public._trigger_standby_internal(
          v_rec.shift_id,
          coalesce(v_rec.standby_surge_bonus, 0),
          coalesce(v_rec.standby_radius_km, 10.0)
        );
      exception when others then
        null;
      end;

      v_t2h_auto_released := v_t2h_auto_released + 1;
    else
      -- Safe default: Flag worker as Unconfirmed (No-Show Risk) and give employer 1-tap Release & Call Standby
      update public.applications
      set confirmation_status = 'unconfirmed_risk',
          unconfirmed_alerted_at = v_now,
          updated_at = v_now
      where id = v_rec.app_id;

      perform public._create_notification(
        v_rec.employer_id,
        v_rec.shift_id,
        v_rec.app_id,
        'unconfirmed_no_show_risk',
        '⚠️ Unconfirmed (No-Show Risk) • ' || v_rec.worker_name,
        v_rec.worker_name || ' has not confirmed attendance for "' || v_rec.shift_title || '" (under 2 hours left). Tap to Release & Call Standby.'
      );

      v_t2h_flagged := v_t2h_flagged + 1;
    end if;
  end loop;

  return jsonb_build_object(
    'ran_at', v_now,
    'favorites_first_published', v_published_count,
    't3h_prompts_sent', v_t3h_prompted,
    't2h_unconfirmed_flagged', v_t2h_flagged,
    't2h_auto_released', v_t2h_auto_released
  );
end;
$$;

-- ============================================================================
-- 9. UPDATE CORE BOOKING, ACCEPT, CHECK-OUT & READ RPCs
-- ============================================================================

-- 9A. Update book_shift_slot: Enforce visibility guard + Safeguard #1 initial confirmation status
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
  v_worker_id         uuid := auth.uid();
  v_now               timestamptz := now();
  v_onboarded         boolean;
  v_worker_name       text;
  v_worker_tier       text;
  v_tier_shifts       integer;
  v_reliability       integer;
  v_shift             public.shifts%rowtype;
  v_app_id            uuid;
  v_auto_booked       boolean := false;
  v_is_fav_invited    boolean := false;
  v_init_confirm      text := 'not_required';
  v_booking_source    text := 'public';
  v_slots_filled_now  integer;
  v_shift_status_now  text;
begin
  if v_worker_id is null then
    raise exception 'Authentication required to apply for a shift.';
  end if;

  select
    onboarding_completed,
    coalesce(nullif(full_name, ''), 'A worker'),
    coalesce(worker_tier, 'bronze'),
    coalesce(tier_shifts_completed, 0),
    coalesce(reliability_score, 100)
  into
    v_onboarded,
    v_worker_name,
    v_worker_tier,
    v_tier_shifts,
    v_reliability
  from public.profiles
  where id = v_worker_id;

  if not coalesce(v_onboarded, false) then
    raise exception 'Please finish your quick profile setup before applying.';
  end if;

  if exists (
    select 1 from public.applications
    where shift_id = p_shift_id and worker_id = v_worker_id
  ) then
    raise exception 'You have already applied for this shift.';
  end if;

  select * into v_shift
  from public.shifts
  where id = p_shift_id
    and status = 'open'
    and shift_date >= current_date
    and slots_filled < slots_total
  for update;

  if not found then
    raise exception 'Sorry, this shift is already FULL or no longer open.';
  end if;

  -- Enforce Shift Visibility Guard so private/favorites-first shifts cannot be booked by outsiders
  if not public._worker_can_view_shift(
    v_shift.id,
    v_shift.employer_id,
    v_shift.visibility_mode,
    v_shift.public_release_at,
    v_worker_id
  ) then
    raise exception 'This shift is currently reserved for the employer''s Favorite Crew.';
  end if;

  select exists (
    select 1 from public.shift_invites
    where shift_id = p_shift_id
      and worker_id = v_worker_id
      and status = 'pending'
  ) into v_is_fav_invited;

  -- Direct acceptance ONLY for:
  -- 1. Explicitly hand-picked Favorite Crew invite, OR
  -- 2. Public Instant Book strictly for Gold & Pro workers ONLY
  if v_is_fav_invited then
    v_auto_booked := true;
    v_booking_source := 'favorite_invite';
  elsif coalesce(v_shift.booking_mode, 'manual') = 'instant'
        and v_worker_tier in ('gold', 'pro') then
    v_auto_booked := true;
    v_booking_source := 'instant_book';
  else
    v_auto_booked := false;
    v_booking_source := 'public';
  end if;

  if v_auto_booked then
    v_init_confirm := public._initial_confirmation_status(
      v_shift.shift_date,
      v_shift.start_time,
      false
    );
  end if;

  insert into public.applications (
    shift_id,
    worker_id,
    status,
    attendance_status,
    auto_booked,
    booking_source,
    confirmation_status,
    confirmed_at,
    note
  )
  values (
    p_shift_id,
    v_worker_id,
    case when v_auto_booked then 'accepted' else 'pending' end,
    'not_started',
    v_auto_booked,
    v_booking_source,
    v_init_confirm,
    case when v_init_confirm = 'confirmed' then v_now else null end,
    coalesce(trim(p_note), '')
  )
  returning id into v_app_id;

  if v_is_fav_invited then
    update public.shift_invites
    set status = 'accepted',
        responded_at = v_now
    where shift_id = p_shift_id and worker_id = v_worker_id;
  end if;

  select slots_filled, status
    into v_slots_filled_now, v_shift_status_now
  from public.shifts where id = p_shift_id;

  if v_auto_booked then
    perform public._create_notification(
      v_shift.employer_id,
      p_shift_id,
      v_app_id,
      case when v_is_fav_invited then 'invite_accepted' else 'instant_booked' end,
      case when v_is_fav_invited then 'Favorite Invite Accepted • ' || v_shift.title else 'Instant Booked • ' || v_shift.title end,
      v_worker_name || ' (' || initcap(v_worker_tier) || ' Tier • ' || v_reliability || '% Reliable) confirmed a slot on your shift.'
    );
    perform public._create_notification(
      v_worker_id,
      p_shift_id,
      v_app_id,
      'application_accepted',
      'Shift Confirmed! • ' || v_shift.title,
      'Your slot at ' || v_shift.venue_name || ' is confirmed immediately. Open My Shifts to Check In when you arrive.'
    );
  else
    perform public._create_notification(
      v_shift.employer_id,
      p_shift_id,
      v_app_id,
      'new_applicant',
      'New Applicant • ' || v_shift.title,
      v_worker_name || ' applied for your shift.'
    );
  end if;

  return jsonb_build_object(
    'application_id', v_app_id,
    'shift_id', p_shift_id,
    'application_status', case when v_auto_booked then 'accepted' else 'pending' end,
    'auto_booked', v_auto_booked,
    'booking_mode', coalesce(v_shift.booking_mode, 'manual'),
    'worker_tier', v_worker_tier,
    'instant_book_nudge', (coalesce(v_shift.booking_mode, 'manual') = 'instant' and not v_auto_booked),
    'shifts_needed_for_gold', greatest(0, 10 - v_tier_shifts),
    'slots_total', v_shift.slots_total,
    'slots_filled', v_slots_filled_now,
    'slots_remaining', greatest(v_shift.slots_total - v_slots_filled_now, 0),
    'status', v_shift_status_now
  );
end;
$$;

grant execute on function public.book_shift_slot(uuid, text) to authenticated;

-- 9B. Update employer_accept_applicant:
--     Safeguard #1 (within 3h or Standby -> confirmed immediately)
--     Safeguard #2 (Preserve is_standby_replacement & surge_bonus_amount when accepting Silver/Bronze/New Standby responder)
create or replace function public.employer_accept_applicant(
  p_application_id uuid,
  p_is_backup      boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid           uuid := auth.uid();
  v_now           timestamptz := now();
  v_app           public.applications%rowtype;
  v_shift         public.shifts%rowtype;
  v_is_standby    boolean := false;
  v_surge         numeric(10,2) := 0;
  v_init_confirm  text;
  v_filled_after  integer;
  v_status_after  text;
  v_title         text;
  v_body          text;
  v_bonus_label   text;
begin
  if v_uid is null then
    raise exception 'Authentication required.';
  end if;

  select * into v_app
  from public.applications
  where id = p_application_id
  for update;

  if not found then
    raise exception 'Application not found.';
  end if;

  select * into v_shift
  from public.shifts
  where id = v_app.shift_id
  for update;

  if v_shift.employer_id <> v_uid and not public.is_admin() then
    raise exception 'Only the shift employer can accept applicants.';
  end if;

  if v_app.status <> 'pending' then
    raise exception 'Only pending applicants can be accepted.';
  end if;

  if v_shift.slots_filled >= v_shift.slots_total then
    raise exception 'All slots for this shift are already filled.';
  end if;

  -- Safeguard #2: Preserve Standby Replacement flag & Surge Bonus for manual approval
  v_is_standby := (
    coalesce(v_app.is_standby_replacement, false)
    or v_app.booking_source = 'standby_pending'
    or (coalesce(v_shift.standby_active, false) and coalesce(p_is_backup, false))
  );

  if v_is_standby then
    v_surge := greatest(
      coalesce(nullif(v_app.surge_bonus_amount, 0), v_shift.standby_surge_bonus, 0),
      0
    );
  else
    v_surge := 0;
  end if;

  -- Safeguard #1: Standby replacements or bookings within 3h start as confirmed
  v_init_confirm := public._initial_confirmation_status(
    v_shift.shift_date,
    v_shift.start_time,
    v_is_standby
  );

  update public.applications
  set status = 'accepted',
      attendance_status = 'not_started',
      booking_source = case when v_is_standby then 'standby_approved' else booking_source end,
      is_standby_replacement = v_is_standby,
      surge_bonus_amount = v_surge,
      confirmation_status = v_init_confirm,
      confirmed_at = case when v_init_confirm = 'confirmed' then v_now else null end,
      updated_at = v_now
  where id = p_application_id;

  if v_is_standby then
    update public.standby_alerts
    set status = 'accepted',
        responded_at = v_now
    where shift_id = v_shift.id and worker_id = v_app.worker_id;
  end if;

  select slots_filled, status
    into v_filled_after, v_status_after
  from public.shifts where id = v_app.shift_id;

  v_bonus_label := case
    when v_surge > 0 then ' (+Rs. ' || to_char(round(v_surge), 'FM999,999,999') || ' Surge Bonus included)'
    else ''
  end;

  if v_is_standby then
    v_title := '⚡ Urgent Standby Approved!';
    v_body := 'Employer approved you for "' || v_shift.title || '" at ' || v_shift.venue_name || v_bonus_label || '. Open My Shifts to Check In when you arrive.';
  elsif p_is_backup then
    v_title := 'Slot Opened — You''re Accepted!';
    v_body := 'A spot opened for "' || v_shift.title || '" at ' || v_shift.venue_name || '. Open My Shifts to Check In when you arrive.';
  else
    v_title := 'You''re Booked for ' || v_shift.title;
    v_body := 'Employer accepted your application at ' || v_shift.venue_name || '. Open My Shifts to Check In when you arrive.';
  end if;

  perform public._create_notification(
    v_app.worker_id,
    v_shift.id,
    v_app.id,
    case when v_is_standby then 'standby_accepted' when p_is_backup then 'backup_accepted' else 'application_accepted' end,
    v_title,
    v_body
  );

  return jsonb_build_object(
    'application_id', v_app.id,
    'shift_id', v_shift.id,
    'is_standby_replacement', v_is_standby,
    'surge_bonus_amount', v_surge,
    'slots_total', v_shift.slots_total,
    'slots_filled', v_filled_after,
    'slots_remaining', greatest(v_shift.slots_total - v_filled_after, 0),
    'shift_status', v_status_after
  );
end;
$$;

grant execute on function public.employer_accept_applicant(uuid, boolean) to authenticated;

-- 9C. Update employer_confirm_check_out: Auto-include Direct Ledger Surge Bonus ONLY for Standby replacements
create or replace function public.employer_confirm_check_out(
  p_application_ids uuid[],
  p_pay_now         boolean default false,
  p_payment_method  text default null,
  p_payment_note    text default '',
  p_ratings         jsonb default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid           uuid := auth.uid();
  v_now           timestamptz := now();
  v_rec           record;
  v_worked_mins   integer;
  v_base_amount   numeric(12,2);
  v_surge_bonus   numeric(10,2);
  v_amount        numeric(12,2);
  v_count         integer := 0;
  v_total_amount  numeric(12,2) := 0;
  v_pay_status    text := case when coalesce(p_pay_now, false) then 'paid' else 'pending' end;
  v_clean_method  text := nullif(lower(trim(coalesce(p_payment_method, ''))), '');
  v_clean_note    text := left(trim(coalesce(p_payment_note, '')), 240);
  v_method_label  text;
  v_rating_val    integer;
  v_arrival       text;
  v_evt_type      text;
  v_evt_summary   text;
begin
  if v_uid is null then
    raise exception 'Authentication required.';
  end if;

  if p_application_ids is null or cardinality(p_application_ids) = 0 then
    raise exception 'No check-out requests selected.';
  end if;

  if v_pay_status = 'paid' then
    if v_clean_method is null or v_clean_method not in ('cash', 'bank_transfer') then
      raise exception 'Please select Cash or Bank Transfer when marking Paid Now.';
    end if;
    v_method_label := case when v_clean_method = 'cash' then 'Cash' else 'Bank Transfer' end;
  else
    v_clean_method := null;
  end if;

  perform set_config('earnzi.skip_review_trust_recalc', 'true', true);

  for v_rec in
    select a.id, a.worker_id, a.shift_id, a.status, a.attendance_status,
           a.check_in_at, a.check_out_at, a.check_in_source, a.arrival_status,
           coalesce(a.is_standby_replacement, false) as is_standby_replacement,
           coalesce(a.surge_bonus_amount, 0) as surge_bonus_amount,
           s.employer_id, s.title as shift_title,
           s.pay_rate_type, s.pay_amount, s.hourly_rate
    from public.applications a
    join public.shifts s on s.id = a.shift_id
    where a.id = any(p_application_ids)
    for update of a
  loop
    if v_rec.employer_id <> v_uid and not public.is_admin() then
      raise exception 'Only the shift employer can confirm check-outs.';
    end if;

    if v_rec.status <> 'accepted' or v_rec.attendance_status <> 'check_out_pending' then
      continue;
    end if;

    if v_rec.check_in_at is null or v_rec.check_out_at is null or v_rec.check_out_at <= v_rec.check_in_at then
      raise exception 'Check-out time must be strictly after check-in time.';
    end if;

    v_worked_mins := greatest(1, floor(extract(epoch from (v_rec.check_out_at - v_rec.check_in_at)) / 60)::integer);
    v_base_amount := public._calculate_shift_earning(
      v_rec.pay_rate_type,
      v_rec.pay_amount,
      v_rec.hourly_rate,
      v_worked_mins
    );
    v_surge_bonus := case
      when v_rec.is_standby_replacement then greatest(v_rec.surge_bonus_amount, 0)
      else 0
    end;
    v_amount := v_base_amount + v_surge_bonus;

    v_arrival := coalesce(
      v_rec.arrival_status,
      case when v_rec.check_in_source = 'employer_manual' then 'manual_exempt' else 'on_time' end
    );

    update public.applications
    set attendance_status = 'completed',
        status = 'completed',
        arrival_status = v_arrival,
        worked_minutes = v_worked_mins,
        check_out_confirmed_at = v_now,
        check_out_confirmed_by = v_uid,
        updated_at = v_now
    where id = v_rec.id;

    insert into public.shift_earnings (
      application_id, shift_id, worker_id, employer_id,
      pay_rate_type, worked_minutes, surge_bonus_amount, calculated_amount,
      payment_status, payment_method, payment_note,
      paid_at, paid_by, created_at, updated_at
    )
    values (
      v_rec.id, v_rec.shift_id, v_rec.worker_id, v_rec.employer_id,
      coalesce(v_rec.pay_rate_type, 'fixed'), v_worked_mins, v_surge_bonus, v_amount,
      v_pay_status, v_clean_method, v_clean_note,
      case when v_pay_status = 'paid' then v_now else null end,
      case when v_pay_status = 'paid' then v_uid else null end,
      v_now, v_now
    )
    on conflict (application_id) do nothing;

    v_rating_val := null;
    if p_ratings is not null and p_ratings ? (v_rec.id::text) then
      begin
        v_rating_val := (p_ratings ->> (v_rec.id::text))::integer;
      exception when others then
        v_rating_val := null;
      end;
      if v_rating_val is not null and v_rating_val between 1 and 5 then
        insert into public.reviews (shift_id, reviewer_id, reviewee_id, rating, comment, showed_up)
        values (v_rec.shift_id, v_uid, v_rec.worker_id, v_rating_val, '', true)
        on conflict (shift_id, reviewer_id, reviewee_id) do update
          set rating = excluded.rating,
              showed_up = true;
      else
        v_rating_val := null;
      end if;
    end if;

    v_evt_type := case
      when v_arrival = 'late' then 'completed_late'
      when v_arrival = 'manual_exempt' then 'completed_manual'
      else 'completed_on_time'
    end;

    v_evt_summary := case
      when v_arrival = 'late' then 'Completed "' || v_rec.shift_title || '" (Late Check-in >15m — 80% credit)'
      when v_arrival = 'manual_exempt' then 'Completed "' || v_rec.shift_title || '" (Manual Check-in — On-Time credit)'
      else 'Completed "' || v_rec.shift_title || '" On Time'
    end || case when v_rating_val is not null then ' • Rated ' || v_rating_val || '★' else '' end;

    perform public.recalculate_worker_trust(
      v_rec.worker_id,
      v_evt_type,
      v_rec.id,
      v_rec.shift_id,
      v_rec.employer_id,
      v_evt_summary
    );

    if v_pay_status = 'paid' then
      perform public._create_notification(
        v_rec.worker_id,
        v_rec.shift_id,
        v_rec.id,
        'payment_received',
        'Payment Received • Rs. ' || to_char(round(v_amount), 'FM999,999,999'),
        'Your shift "' || v_rec.shift_title || '" is completed and marked Paid via ' || v_method_label ||
          case when v_surge_bonus > 0 then ' (includes +Rs. ' || to_char(round(v_surge_bonus), 'FM999,999,999') || ' Surge Bonus).' else '.' end
      );
    else
      perform public._create_notification(
        v_rec.worker_id,
        v_rec.shift_id,
        v_rec.id,
        'earning_pending',
        'Shift Completed • Rs. ' || to_char(round(v_amount), 'FM999,999,999') || ' Pending',
        'Check-out confirmed for "' || v_rec.shift_title || '". Earning recorded as Pending' ||
          case when v_surge_bonus > 0 then ' (includes +Rs. ' || to_char(round(v_surge_bonus), 'FM999,999,999') || ' Surge Bonus).' else '.' end
      );
    end if;

    v_count := v_count + 1;
    v_total_amount := v_total_amount + v_amount;
  end loop;

  if v_count = 0 then
    raise exception 'No pending check-out requests were eligible to confirm.';
  end if;

  return jsonb_build_object(
    'confirmed_count', v_count,
    'payment_status', v_pay_status,
    'payment_method', v_clean_method,
    'total_amount', v_total_amount
  );
end;
$$;

grant execute on function public.employer_confirm_check_out(uuid[], boolean, text, text, jsonb) to authenticated;

-- 9D. Update employer_manual_check_out: Auto-include Direct Ledger Surge Bonus ONLY for Standby replacements
create or replace function public.employer_manual_check_out(
  p_application_ids uuid[],
  p_check_out_at    timestamptz default null,
  p_pay_now         boolean default false,
  p_payment_method  text default null,
  p_payment_note    text default '',
  p_ratings         jsonb default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid           uuid := auth.uid();
  v_now           timestamptz := now();
  v_time          timestamptz := coalesce(p_check_out_at, v_now);
  v_rec           record;
  v_worked_mins   integer;
  v_base_amount   numeric(12,2);
  v_surge_bonus   numeric(10,2);
  v_amount        numeric(12,2);
  v_count         integer := 0;
  v_total_amount  numeric(12,2) := 0;
  v_pay_status    text := case when coalesce(p_pay_now, false) then 'paid' else 'pending' end;
  v_clean_method  text := nullif(lower(trim(coalesce(p_payment_method, ''))), '');
  v_clean_note    text := left(trim(coalesce(p_payment_note, '')), 240);
  v_method_label  text;
  v_rating_val    integer;
  v_arrival       text;
  v_evt_type      text;
  v_evt_summary   text;
begin
  if v_uid is null then
    raise exception 'Authentication required.';
  end if;

  if p_application_ids is null or cardinality(p_application_ids) = 0 then
    raise exception 'Select at least one checked-in worker to check out.';
  end if;

  if v_pay_status = 'paid' then
    if v_clean_method is null or v_clean_method not in ('cash', 'bank_transfer') then
      raise exception 'Please select Cash or Bank Transfer when marking Paid Now.';
    end if;
    v_method_label := case when v_clean_method = 'cash' then 'Cash' else 'Bank Transfer' end;
  else
    v_clean_method := null;
  end if;

  for v_rec in
    select a.id, a.worker_id, a.shift_id, a.status, a.attendance_status, a.check_in_at,
           s.employer_id, s.title as shift_title,
           coalesce(nullif(p.full_name, ''), 'Worker') as worker_name
    from public.applications a
    join public.shifts s on s.id = a.shift_id
    left join public.profiles p on p.id = a.worker_id
    where a.id = any(p_application_ids)
    for update of a
  loop
    if v_rec.employer_id <> v_uid and not public.is_admin() then
      raise exception 'Only the shift employer can perform manual check-out.';
    end if;

    if v_rec.status <> 'accepted' or v_rec.attendance_status not in ('checked_in', 'check_out_pending') then
      raise exception '% is not currently checked in.', v_rec.worker_name;
    end if;

    if v_rec.check_in_at is null then
      raise exception '% has no recorded check-in time.', v_rec.worker_name;
    end if;

    if v_time <= v_rec.check_in_at then
      raise exception 'Check-out time must be strictly after %''s check-in time (%).',
        v_rec.worker_name,
        to_char(v_rec.check_in_at at time zone 'Asia/Colombo', 'HH12:MI AM');
    end if;
  end loop;

  perform set_config('earnzi.skip_review_trust_recalc', 'true', true);

  for v_rec in
    select a.id, a.worker_id, a.shift_id, a.check_in_at, a.check_in_source, a.arrival_status,
           coalesce(a.is_standby_replacement, false) as is_standby_replacement,
           coalesce(a.surge_bonus_amount, 0) as surge_bonus_amount,
           s.employer_id, s.title as shift_title,
           s.pay_rate_type, s.pay_amount, s.hourly_rate
    from public.applications a
    join public.shifts s on s.id = a.shift_id
    where a.id = any(p_application_ids)
      and a.status = 'accepted'
      and a.attendance_status in ('checked_in', 'check_out_pending')
  loop
    v_worked_mins := greatest(1, floor(extract(epoch from (v_time - v_rec.check_in_at)) / 60)::integer);
    v_base_amount := public._calculate_shift_earning(
      v_rec.pay_rate_type,
      v_rec.pay_amount,
      v_rec.hourly_rate,
      v_worked_mins
    );
    v_surge_bonus := case
      when v_rec.is_standby_replacement then greatest(v_rec.surge_bonus_amount, 0)
      else 0
    end;
    v_amount := v_base_amount + v_surge_bonus;

    v_arrival := coalesce(
      v_rec.arrival_status,
      case when v_rec.check_in_source = 'employer_manual' then 'manual_exempt' else 'on_time' end
    );

    update public.applications
    set attendance_status = 'completed',
        status = 'completed',
        arrival_status = v_arrival,
        check_out_at = v_time,
        check_out_source = 'employer_manual',
        worked_minutes = v_worked_mins,
        check_out_confirmed_at = v_now,
        check_out_confirmed_by = v_uid,
        updated_at = v_now
    where id = v_rec.id;

    insert into public.shift_earnings (
      application_id, shift_id, worker_id, employer_id,
      pay_rate_type, worked_minutes, surge_bonus_amount, calculated_amount,
      payment_status, payment_method, payment_note,
      paid_at, paid_by, created_at, updated_at
    )
    values (
      v_rec.id, v_rec.shift_id, v_rec.worker_id, v_rec.employer_id,
      coalesce(v_rec.pay_rate_type, 'fixed'), v_worked_mins, v_surge_bonus, v_amount,
      v_pay_status, v_clean_method, v_clean_note,
      case when v_pay_status = 'paid' then v_now else null end,
      case when v_pay_status = 'paid' then v_uid else null end,
      v_now, v_now
    )
    on conflict (application_id) do nothing;

    v_rating_val := null;
    if p_ratings is not null and p_ratings ? (v_rec.id::text) then
      begin
        v_rating_val := (p_ratings ->> (v_rec.id::text))::integer;
      exception when others then
        v_rating_val := null;
      end;
      if v_rating_val is not null and v_rating_val between 1 and 5 then
        insert into public.reviews (shift_id, reviewer_id, reviewee_id, rating, comment, showed_up)
        values (v_rec.shift_id, v_uid, v_rec.worker_id, v_rating_val, '', true)
        on conflict (shift_id, reviewer_id, reviewee_id) do update
          set rating = excluded.rating,
              showed_up = true;
      else
        v_rating_val := null;
      end if;
    end if;

    v_evt_type := case
      when v_arrival = 'late' then 'completed_late'
      when v_arrival = 'manual_exempt' then 'completed_manual'
      else 'completed_on_time'
    end;

    v_evt_summary := case
      when v_arrival = 'late' then 'Completed "' || v_rec.shift_title || '" (Late Check-in >15m — 80% credit)'
      when v_arrival = 'manual_exempt' then 'Completed "' || v_rec.shift_title || '" (Manual Check-in — On-Time credit)'
      else 'Completed "' || v_rec.shift_title || '" On Time'
    end || case when v_rating_val is not null then ' • Rated ' || v_rating_val || '★' else '' end;

    perform public.recalculate_worker_trust(
      v_rec.worker_id,
      v_evt_type,
      v_rec.id,
      v_rec.shift_id,
      v_rec.employer_id,
      v_evt_summary
    );

    if v_pay_status = 'paid' then
      perform public._create_notification(
        v_rec.worker_id,
        v_rec.shift_id,
        v_rec.id,
        'payment_received',
        'Payment Received • Rs. ' || to_char(round(v_amount), 'FM999,999,999'),
        'Employer recorded your check-out for "' || v_rec.shift_title || '" and marked Paid via ' || v_method_label ||
          case when v_surge_bonus > 0 then ' (includes +Rs. ' || to_char(round(v_surge_bonus), 'FM999,999,999') || ' Surge Bonus).' else '.' end
      );
    else
      perform public._create_notification(
        v_rec.worker_id,
        v_rec.shift_id,
        v_rec.id,
        'earning_pending',
        'Shift Completed • Rs. ' || to_char(round(v_amount), 'FM999,999,999') || ' Pending',
        'Employer recorded your check-out for "' || v_rec.shift_title || '". Earning is Pending' ||
          case when v_surge_bonus > 0 then ' (includes +Rs. ' || to_char(round(v_surge_bonus), 'FM999,999,999') || ' Surge Bonus).' else '.' end
      );
    end if;

    v_count := v_count + 1;
    v_total_amount := v_total_amount + v_amount;
  end loop;

  if v_count = 0 then
    raise exception 'No eligible checked-in workers were updated.';
  end if;

  return jsonb_build_object(
    'updated_count', v_count,
    'check_out_at', v_time,
    'payment_status', v_pay_status,
    'payment_method', v_clean_method,
    'total_amount', v_total_amount
  );
end;
$$;

grant execute on function public.employer_manual_check_out(uuid[], timestamptz, boolean, text, text, jsonb) to authenticated;

-- 9E. Update discover_shifts: Enforce strict visibility filter + return visibility/standby fields
drop function if exists public.discover_shifts(
  double precision, double precision, double precision, text, text,
  numeric, boolean, boolean, boolean, text, integer, integer
);

create or replace function public.discover_shifts(
  p_lat            double precision default 6.9271,
  p_lng            double precision default 79.8612,
  p_radius_km      double precision default null,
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
  id                       uuid,
  employer_id              uuid,
  employer_name            text,
  employer_whatsapp        text,
  employer_verified        boolean,
  title                    text,
  category                 text,
  work_mode                text,
  booking_mode             text,
  visibility_mode          text,
  public_release_at        timestamptz,
  auto_release_unconfirmed boolean,
  standby_active           boolean,
  standby_surge_bonus      numeric,
  venue_name               text,
  city                     text,
  address                  text,
  map_url                  text,
  lat                      double precision,
  lng                      double precision,
  shift_date               date,
  start_time               text,
  end_time                 text,
  duration_hours           numeric,
  pay_rate_type            text,
  pay_amount               numeric,
  hourly_rate              numeric,
  slots_total              integer,
  slots_filled             integer,
  slots_remaining          integer,
  meals_included           boolean,
  transport_allowance      boolean,
  instant_payout           boolean,
  is_urgent                boolean,
  description              text,
  requirements             text,
  status                   text,
  distance_km              double precision
)
language sql
stable
security definer
set search_path = public, extensions
as $$
  with ref as (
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
    coalesce(s.booking_mode, 'manual') as booking_mode,
    coalesce(s.visibility_mode, 'public') as visibility_mode,
    s.public_release_at,
    coalesce(s.auto_release_unconfirmed, false) as auto_release_unconfirmed,
    coalesce(s.standby_active, false) as standby_active,
    coalesce(s.standby_surge_bonus, 0) as standby_surge_bonus,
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
    -- STRICT VISIBILITY ENFORCEMENT: private_favorites never leak; favorites_first hidden until release
    and (
      coalesce(s.visibility_mode, 'public') = 'public'
      or (s.visibility_mode = 'favorites_first' and s.public_release_at is not null and now() >= s.public_release_at)
      or (
        auth.uid() is not null and (
          (s.visibility_mode = 'favorites_first' and exists (
            select 1 from public.favorite_crew fc
            where fc.employer_id = s.employer_id and fc.worker_id = auth.uid()
          ))
          or exists (
            select 1 from public.shift_invites si
            where si.shift_id = s.id and si.worker_id = auth.uid() and si.status = 'pending'
          )
        )
      )
    )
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

-- 9F. Update get_shift_public: Enforce visibility guard + return new shift fields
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
    'booking_mode', coalesce(s.booking_mode, 'manual'),
    'visibility_mode', coalesce(s.visibility_mode, 'public'),
    'public_release_at', s.public_release_at,
    'auto_release_unconfirmed', coalesce(s.auto_release_unconfirmed, false),
    'standby_active', coalesce(s.standby_active, false),
    'standby_surge_bonus', coalesce(s.standby_surge_bonus, 0),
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
    and (
      s.employer_id = auth.uid()
      or public.is_admin()
      or (
        s.status in ('open', 'filled', 'completed')
        and public._worker_can_view_shift(s.id, s.employer_id, s.visibility_mode, s.public_release_at, auth.uid())
      )
    )
  limit 1;
$$;

grant execute on function public.get_shift_public(uuid) to anon, authenticated;

-- 9G. Update get_shift_applicants_public: Include confirmation lifecycle, Standby priority, Surge & is_favorite
drop function if exists public.get_shift_applicants_public(uuid);

create or replace function public.get_shift_applicants_public(p_shift_id uuid)
returns table (
  application_id             uuid,
  shift_id                   uuid,
  worker_id                  uuid,
  status                     text,
  attendance_status          text,
  auto_booked                boolean,
  booking_source             text,
  confirmation_status        text,
  confirmation_prompted_at   timestamptz,
  confirmed_at               timestamptz,
  on_my_way_at               timestamptz,
  unconfirmed_alerted_at     timestamptz,
  is_standby_replacement     boolean,
  surge_bonus_amount         numeric,
  arrival_status             text,
  cancelled_by               text,
  is_late_cancel             boolean,
  check_in_at                timestamptz,
  check_out_at               timestamptz,
  check_in_source            text,
  check_out_source           text,
  check_in_confirmed_at      timestamptz,
  check_out_confirmed_at     timestamptz,
  worked_minutes             integer,
  absent_marked_at           timestamptz,
  note                       text,
  applied_at                 timestamptz,
  full_name                  text,
  avatar_url                 text,
  city                       text,
  skills                     text[],
  languages                  text[],
  has_bike                   boolean,
  has_license                boolean,
  availability               text[],
  is_uni_student             boolean,
  university_name            text,
  is_verified                boolean,
  is_favorite                boolean,
  reliability_score          integer,
  worker_tier                text,
  on_time_streak             integer,
  best_streak                integer,
  tier_shifts_completed      integer,
  unique_employers_completed integer,
  rating_avg                 numeric,
  review_count               integer,
  shifts_completed           integer,
  worker_distance_km         double precision,
  contact_whatsapp           text,
  bank_name                  text,
  bank_branch                text,
  bank_account_number        text,
  bank_account_holder        text,
  earning_id                 uuid,
  earning_surge_bonus        numeric,
  calculated_amount          numeric,
  payment_status             text,
  payment_method             text,
  payment_note               text,
  paid_at                    timestamptz,
  cash_receipt_dismissed_at  timestamptz,
  issue_reason               text,
  issue_note                 text,
  issue_reported_at          timestamptz,
  issue_resolved_at          timestamptz,
  issue_resolution_note      text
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
    a.attendance_status,
    coalesce(a.auto_booked, false) as auto_booked,
    coalesce(a.booking_source, 'public') as booking_source,
    coalesce(a.confirmation_status, 'not_required') as confirmation_status,
    a.confirmation_prompted_at,
    a.confirmed_at,
    a.on_my_way_at,
    a.unconfirmed_alerted_at,
    coalesce(a.is_standby_replacement, false) as is_standby_replacement,
    coalesce(a.surge_bonus_amount, 0) as surge_bonus_amount,
    a.arrival_status,
    a.cancelled_by,
    coalesce(a.is_late_cancel, false) as is_late_cancel,
    a.check_in_at,
    a.check_out_at,
    a.check_in_source,
    a.check_out_source,
    a.check_in_confirmed_at,
    a.check_out_confirmed_at,
    a.worked_minutes,
    a.absent_marked_at,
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
    exists (
      select 1 from public.favorite_crew fc
      where fc.employer_id = s.employer_id and fc.worker_id = a.worker_id
    ) as is_favorite,
    coalesce(p.reliability_score, 100) as reliability_score,
    coalesce(p.worker_tier, 'bronze') as worker_tier,
    coalesce(p.on_time_streak, 0) as on_time_streak,
    coalesce(p.best_streak, 0) as best_streak,
    coalesce(p.tier_shifts_completed, 0) as tier_shifts_completed,
    coalesce(p.unique_employers_completed, 0) as unique_employers_completed,
    coalesce(p.rating_avg, 5.00) as rating_avg,
    coalesce(p.review_count, 0) as review_count,
    coalesce(p.shifts_completed, 0) as shifts_completed,
    case
      when s.location is not null and p.home_location is not null
        then round((ST_Distance(p.home_location, s.location) / 1000.0)::numeric, 1)::double precision
      else null
    end as worker_distance_km,
    coalesce(nullif(p.whatsapp, ''), p.phone) as contact_whatsapp,
    case when a.status in ('accepted', 'completed') then p.bank_name else null end as bank_name,
    case when a.status in ('accepted', 'completed') then p.bank_branch else null end as bank_branch,
    case when a.status in ('accepted', 'completed') then p.bank_account_number else null end as bank_account_number,
    case when a.status in ('accepted', 'completed') then p.bank_account_holder else null end as bank_account_holder,
    e.id as earning_id,
    coalesce(e.surge_bonus_amount, 0) as earning_surge_bonus,
    e.calculated_amount,
    e.payment_status,
    e.payment_method,
    e.payment_note,
    e.paid_at,
    e.cash_receipt_dismissed_at,
    e.issue_reason,
    e.issue_note,
    e.issue_reported_at,
    e.issue_resolved_at,
    e.issue_resolution_note
  from public.applications a
  join public.shifts s on s.id = a.shift_id
  join public.profiles p on p.id = a.worker_id
  left join public.shift_earnings e on e.application_id = a.id
  where a.shift_id = p_shift_id
    and (s.employer_id = auth.uid() or public.is_admin())
  order by
    -- Urgent Standby responders first when pending, then Pro -> Gold -> Others FCFS
    case when a.status = 'pending' and a.booking_source = 'standby_pending' then 0 else 1 end asc,
    case coalesce(p.worker_tier, 'bronze')
      when 'pro'  then 1
      when 'gold' then 2
      else 3
    end asc,
    a.applied_at asc;
$$;

grant execute on function public.get_shift_applicants_public(uuid) to authenticated;

-- 9H. Update get_my_applications_with_shift: Return confirmation lifecycle, Surge Bonus & shift fields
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
      a.attendance_status,
      coalesce(a.auto_booked, false) as auto_booked,
      coalesce(a.booking_source, 'public') as booking_source,
      coalesce(a.confirmation_status, 'not_required') as confirmation_status,
      a.confirmation_prompted_at,
      a.confirmed_at,
      a.on_my_way_at,
      a.unconfirmed_alerted_at,
      coalesce(a.is_standby_replacement, false) as is_standby_replacement,
      coalesce(a.surge_bonus_amount, 0) as surge_bonus_amount,
      a.arrival_status,
      a.cancelled_by,
      a.cancelled_at,
      coalesce(a.is_late_cancel, false) as is_late_cancel,
      a.check_in_at,
      a.check_out_at,
      a.check_in_source,
      a.check_out_source,
      a.check_in_confirmed_at,
      a.check_out_confirmed_at,
      a.worked_minutes,
      a.absent_marked_at,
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
        'booking_mode', coalesce(s.booking_mode, 'manual'),
        'visibility_mode', coalesce(s.visibility_mode, 'public'),
        'public_release_at', s.public_release_at,
        'auto_release_unconfirmed', coalesce(s.auto_release_unconfirmed, false),
        'standby_active', coalesce(s.standby_active, false),
        'standby_surge_bonus', coalesce(s.standby_surge_bonus, 0),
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
      ) as shift,
      case
        when se.id is not null then jsonb_build_object(
          'id', se.id,
          'application_id', se.application_id,
          'shift_id', se.shift_id,
          'worker_id', se.worker_id,
          'employer_id', se.employer_id,
          'pay_rate_type', se.pay_rate_type,
          'worked_minutes', se.worked_minutes,
          'surge_bonus_amount', coalesce(se.surge_bonus_amount, 0),
          'calculated_amount', se.calculated_amount,
          'payment_status', se.payment_status,
          'payment_method', se.payment_method,
          'payment_note', se.payment_note,
          'paid_at', se.paid_at,
          'cash_receipt_dismissed_at', se.cash_receipt_dismissed_at,
          'issue_reason', se.issue_reason,
          'issue_note', se.issue_note,
          'issue_reported_at', se.issue_reported_at,
          'issue_resolved_at', se.issue_resolved_at,
          'issue_resolution_note', se.issue_resolution_note,
          'created_at', se.created_at,
          'shift_title', s.title,
          'shift_venue', s.venue_name,
          'shift_date', s.shift_date,
          'shift_category', s.category,
          'employer_name', coalesce(nullif(e.business_name, ''), nullif(e.full_name, ''), 'EarnZI Partner')
        )
        else null
      end as earning
    from public.applications a
    join public.shifts s on s.id = a.shift_id
    left join public.profiles e on e.id = s.employer_id
    left join public.shift_earnings se on se.application_id = a.id
    where a.worker_id = auth.uid()
  ) t;
$$;

grant execute on function public.get_my_applications_with_shift() to authenticated;

-- 9I. Update get_my_earnings: Include surge_bonus_amount for Direct Ledger breakdown
create or replace function public.get_my_earnings()
returns jsonb
language sql
stable
security definer
set search_path = public, extensions
as $$
  select coalesce(jsonb_agg(row_to_json(t) order by t.created_at desc), '[]'::jsonb)
  from (
    select
      se.id,
      se.application_id,
      se.shift_id,
      se.worker_id,
      se.employer_id,
      se.pay_rate_type,
      se.worked_minutes,
      coalesce(se.surge_bonus_amount, 0) as surge_bonus_amount,
      se.calculated_amount,
      se.payment_status,
      se.payment_method,
      se.payment_note,
      se.paid_at,
      se.cash_receipt_dismissed_at,
      se.issue_reason,
      se.issue_note,
      se.issue_reported_at,
      se.issue_resolved_at,
      se.issue_resolution_note,
      se.created_at,
      s.title as shift_title,
      s.venue_name as shift_venue,
      s.shift_date,
      s.category as shift_category,
      coalesce(nullif(e.business_name, ''), nullif(e.full_name, ''), 'EarnZI Partner') as employer_name,
      a.check_in_at,
      a.check_out_at
    from public.shift_earnings se
    join public.shifts s on s.id = se.shift_id
    join public.applications a on a.id = se.application_id
    left join public.profiles e on e.id = se.employer_id
    where se.worker_id = auth.uid()
  ) t;
$$;

grant execute on function public.get_my_earnings() to authenticated;

-- ============================================================================
-- 10. OPTIONAL pg_cron SCHEDULE (Uncomment or run in Supabase SQL Editor)
-- ============================================================================
-- Ensure pg_cron is enabled in Supabase Dashboard -> Database -> Extensions -> pg_cron,
-- then run:
--
--   select cron.schedule(
--     'earnzi-shift-lifecycle-5m',
--     '*/5 * * * *',
--     $$select public.process_shift_lifecycle_jobs();$$
--   );
