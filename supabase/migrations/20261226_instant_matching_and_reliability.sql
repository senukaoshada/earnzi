-- ============================================================================
-- EarnZI Migration: 2.2 Instant Matching & Roster Approval +
--                   1.5 Reliability Score, Tiers & On-Time Streaks
-- 100% Free-Tier (PostgreSQL + PostGIS + Supabase Realtime + Optional FCM)
--
-- Locked Business Rules:
-- 1. Instant Book eligibility: GOLD & PRO workers ONLY.
--    Silver, Bronze & New workers are never blocked — they enter Pending Review
--    and receive a friendly nudge toward Gold Tier.
-- 2. Reliability Score: Real percentage over last 20 scored shift outcomes:
--    - On-Time completed (check_in_at <= shift_start + 15 min) or Manual Check-in = 1.0 (100%)
--    - Late Arrival (> 15 min after shift start, judged on worker check_in_at) = 0.8 (80%, resets streak)
--    - Absent / No-Show or Worker Late Cancel (< 12h on accepted booking) = 0.0 (0%, resets streak)
--    - Employer cancel/remove, Pending withdrawal, Worker early cancel (>= 12h) = Excluded (0 penalty)
-- 3. Fair Anti-Farming:
--    - Max 1 completed shift per calendar day per same employer counts toward Tier & Reliability.
--    - Gold: 10+ qualifying shifts, 90%+ Reliability, 4.4+ Avg Rating (if rated) — no unique-employer cap.
--    - Pro:  25+ qualifying shifts, 95%+ Reliability, 4.7+ Avg Rating (if rated), 2+ distinct Employers.
--    - Silver ("Reliable"): 3+ qualifying shifts, 85%+ Reliability, 4.0+ Avg Rating (if rated).
--    - Single negative event downgrades at most 1 tier; shift counts preserved for recovery.
-- 4. Applicant List Sorting: Pro -> Gold -> All Others strictly by applied_at ASC (FCFS).
-- ============================================================================

-- ============================================================================
-- 1. SCHEMA EXTENSIONS (shifts, profiles, applications, reliability_events)
-- ============================================================================

-- 1A. Shifts: Booking Mode ('manual' default | 'instant')
alter table public.shifts
  add column if not exists booking_mode text not null default 'manual';

alter table public.shifts
  drop constraint if exists shifts_booking_mode_check;
alter table public.shifts
  add constraint shifts_booking_mode_check
  check (booking_mode in ('manual', 'instant'));

-- 1B. Profiles: Tier, Streak & Fair Anti-Farming Counters
alter table public.profiles
  add column if not exists worker_tier text not null default 'bronze',
  add column if not exists on_time_streak integer not null default 0,
  add column if not exists best_streak integer not null default 0,
  add column if not exists tier_shifts_completed integer not null default 0,
  add column if not exists unique_employers_completed integer not null default 0;

alter table public.profiles
  drop constraint if exists profiles_worker_tier_check;
alter table public.profiles
  add constraint profiles_worker_tier_check
  check (worker_tier in ('bronze', 'silver', 'gold', 'pro'));

-- 1C. Applications: Auto-Booked, Fair Arrival Status & Cancellation Metadata
alter table public.applications
  drop constraint if exists applications_status_check;
alter table public.applications
  add constraint applications_status_check
  check (status in (
    'pending',
    'accepted',
    'rejected',
    'completed',
    'no_show',
    'absent',
    'withdrawn',
    'cancelled'
  ));

alter table public.applications
  add column if not exists auto_booked boolean not null default false,
  add column if not exists arrival_status text,
  add column if not exists cancelled_by text,
  add column if not exists cancelled_at timestamptz,
  add column if not exists is_late_cancel boolean not null default false,
  add column if not exists removed_reason text;

alter table public.applications
  drop constraint if exists applications_arrival_status_check;
alter table public.applications
  add constraint applications_arrival_status_check
  check (arrival_status is null or arrival_status in ('on_time', 'late', 'manual_exempt'));

alter table public.applications
  drop constraint if exists applications_cancelled_by_check;
alter table public.applications
  add constraint applications_cancelled_by_check
  check (cancelled_by is null or cancelled_by in ('worker', 'employer'));

-- Backfill existing historical completed applications as clean on-time / manual_exempt
update public.applications
set arrival_status = case
  when check_in_source = 'employer_manual' then 'manual_exempt'
  else 'on_time'
end
where status = 'completed' and arrival_status is null;

-- 1D. Transparent Worker Reliability & Score History Log
create table if not exists public.reliability_events (
  id uuid primary key default uuid_generate_v4(),
  worker_id uuid not null references public.profiles(id) on delete cascade,
  application_id uuid references public.applications(id) on delete set null,
  shift_id uuid references public.shifts(id) on delete set null,
  employer_id uuid references public.profiles(id) on delete set null,
  event_type text not null,
  is_scored boolean not null default true,
  is_positive boolean not null default true,
  score_before integer,
  score_after integer,
  streak_before integer,
  streak_after integer,
  tier_before text,
  tier_after text,
  summary text not null default '',
  created_at timestamptz not null default now()
);

create index if not exists idx_reliability_events_worker_created
  on public.reliability_events (worker_id, created_at desc);

alter table public.reliability_events enable row level security;

drop policy if exists "Workers view own reliability history" on public.reliability_events;
create policy "Workers view own reliability history"
  on public.reliability_events for select
  to authenticated
  using (worker_id = auth.uid() or public.is_admin());

grant select on public.reliability_events to authenticated;

-- ============================================================================
-- 2. TIME & TIER HELPER FUNCTIONS (Asia/Colombo Wall-Clock Parsing)
-- ============================================================================

create or replace function public._parse_shift_start_ts(
  p_shift_date date,
  p_start_time text
)
returns timestamptz
language plpgsql
immutable
as $$
declare
  v_time time;
begin
  if p_shift_date is null or p_start_time is null or trim(p_start_time) = '' then
    return null;
  end if;
  v_time := trim(p_start_time)::time;
  return (p_shift_date + v_time) at time zone 'Asia/Colombo';
exception
  when others then
    return null;
end;
$$;

create or replace function public._tier_rank(p_tier text)
returns integer
language sql
immutable
as $$
  select case lower(coalesce(p_tier, 'bronze'))
    when 'pro'    then 3
    when 'gold'   then 2
    when 'silver' then 1
    else 0
  end;
$$;

create or replace function public._tier_from_rank(p_rank integer)
returns text
language sql
immutable
as $$
  select case greatest(0, least(coalesce(p_rank, 0), 3))
    when 3 then 'pro'
    when 2 then 'gold'
    when 1 then 'silver'
    else 'bronze'
  end;
$$;

-- ============================================================================
-- 3. CORE RELIABILITY, FAIR ANTI-FARMING, TIER & STREAK RECALCULATION ENGINE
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

  -- Total completed shifts (all legitimate bookings)
  select count(*) into v_total_completed
  from public.applications
  where worker_id = p_worker_id and status = 'completed';

  -- Fair Anti-Farming: Count at most 1 completed shift per calendar day per same employer
  -- toward Tier progress, Unique Employers, and Reliability/Streak calculations.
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

    -- Negative events always count (Absent / No-Show / Worker Late Cancel < 12h on accepted booking)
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

  -- Calculate active On-Time Streak (consecutive clean completed shifts from most recent)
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

  -- Rating requirement applies only if worker has at least 1 rating
  v_effective_rating := case
    when v_review_count = 0 then 5.00
    else v_rating_avg
  end;

  -- Tier Thresholds (Fair Anti-Farming rules):
  -- Pro:    25+ qualifying shifts, 95%+ Reliability, 4.7+ Avg Rating (if rated), 2+ distinct Employers
  -- Gold:   10+ qualifying shifts, 90%+ Reliability, 4.4+ Avg Rating (if rated)
  -- Silver:  3+ qualifying shifts, 85%+ Reliability, 4.0+ Avg Rating (if rated)
  -- Bronze:  0-2 qualifying shifts or Reliability < 85%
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

  -- Fair Downgrade Guard: a single negative event can downgrade by at most 1 tier
  v_is_negative_evt := coalesce(p_trigger_event_type, '') in (
    'completed_late',
    'absent',
    'late_cancel',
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

  -- Log transparent score history event when triggered by an action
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
      'late_cancel'
    );

    insert into public.reliability_events (
      worker_id,
      application_id,
      shift_id,
      employer_id,
      event_type,
      is_scored,
      is_positive,
      score_before,
      score_after,
      streak_before,
      streak_after,
      tier_before,
      tier_after,
      summary
    )
    values (
      p_worker_id,
      p_application_id,
      p_shift_id,
      p_employer_id,
      p_trigger_event_type,
      v_is_scored,
      v_is_positive,
      v_old_score,
      v_new_score,
      v_old_streak,
      v_new_streak,
      v_old_tier,
      v_new_tier,
      coalesce(nullif(trim(p_summary), ''), p_trigger_event_type)
    );

    -- Notify worker on Tier Level-Up
    if v_new_rank > v_old_rank then
      perform public._create_notification(
        p_worker_id,
        p_shift_id,
        p_application_id,
        'tier_upgrade',
        'Level Up! ' || initcap(v_new_tier) || ' Tier Unlocked',
        case v_new_tier
          when 'pro' then 'Amazing consistency! You reached Pro Tier — 1st-priority applicant sorting & Instant Book unlocked.'
          when 'gold' then 'Congrats! You reached Gold Tier — Instant Book & Gold priority sorting are now unlocked!'
          when 'silver' then 'Great job! You unlocked Silver ("Reliable") Tier. Reach 10 shifts & 90% Reliability to unlock Gold & Instant Book.'
          else 'Your EarnZI Tier increased to ' || initcap(v_new_tier) || '!'
        end
      );
    end if;

    -- Notify worker on On-Time Streak Milestones (3, 5, 10 shifts)
    if v_new_streak > v_old_streak and v_new_streak in (3, 5, 10) then
      perform public._create_notification(
        p_worker_id,
        p_shift_id,
        p_application_id,
        'streak_milestone',
        v_new_streak || '-Shift On-Time Streak!',
        'You completed ' || v_new_streak || ' shifts on time in a row! Keep your streak going to level up faster.'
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
    'unique_employers_completed', v_unique_employers,
    'tier_upgraded', (v_new_rank > v_old_rank),
    'streak_milestone', (v_new_streak > v_old_streak and v_new_streak in (3, 5, 10))
  );
end;
$$;

grant execute on function public.recalculate_worker_trust(uuid, text, uuid, uuid, uuid, text) to authenticated;

-- ============================================================================
-- 4. KEEP TRIGGERS CLEAN (sync_application_stats + sync_review_stats)
-- ============================================================================

-- sync_application_stats manages shift slot counters + shifts_completed + total_earned.
-- Reliability score, tier, and streaks are strictly managed by recalculate_worker_trust().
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
      updated_at = now()
  where id = new.shift_id;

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

-- Allow updating existing review rows via RPC upsert & keep rating_avg/tier synced
create or replace function public.sync_review_stats()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_role text;
begin
  update public.profiles
  set rating_avg = coalesce((
        select round(avg(rating)::numeric, 2) from public.reviews where reviewee_id = new.reviewee_id
      ), 5.00),
      review_count = (
        select count(*) from public.reviews where reviewee_id = new.reviewee_id
      ),
      updated_at = now()
  where id = new.reviewee_id
  returning role into v_role;

  -- Recalculate worker tier if this review wasn't already inside a checkout RPC batch
  if v_role = 'worker'
     and coalesce(current_setting('earnzi.skip_review_trust_recalc', true), '') <> 'true' then
    perform public.recalculate_worker_trust(
      new.reviewee_id,
      'rating_received',
      null,
      new.shift_id,
      new.reviewer_id,
      'Received ' || new.rating || '-star employer rating'
    );
  end if;

  return new;
end;
$$;

drop trigger if exists trg_sync_review_stats on public.reviews;
create trigger trg_sync_review_stats
  after insert or update of rating on public.reviews
  for each row execute function public.sync_review_stats();

-- ============================================================================
-- 5. ATOMIC BOOKING RPC WITH INSTANT BOOK (GOLD & PRO ONLY, NON-BLOCKING)
-- ============================================================================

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
  v_onboarded         boolean;
  v_worker_name       text;
  v_worker_tier       text;
  v_tier_shifts       integer;
  v_reliability       integer;
  v_shift             public.shifts%rowtype;
  v_app_id            uuid;
  v_auto_booked       boolean := false;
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

  -- Lock shift row FOR UPDATE to guarantee zero race-condition overbooking on last slot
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

  -- Instant Book strictly for Gold and Pro workers ONLY
  v_auto_booked := (
    coalesce(v_shift.booking_mode, 'manual') = 'instant'
    and v_worker_tier in ('gold', 'pro')
  );

  insert into public.applications (
    shift_id,
    worker_id,
    status,
    attendance_status,
    auto_booked,
    note
  )
  values (
    p_shift_id,
    v_worker_id,
    case when v_auto_booked then 'accepted' else 'pending' end,
    'not_started',
    v_auto_booked,
    coalesce(trim(p_note), '')
  )
  returning id into v_app_id;

  -- Read post-trigger shift slot count
  select slots_filled, status
    into v_slots_filled_now, v_shift_status_now
  from public.shifts
  where id = p_shift_id;

  if v_auto_booked then
    -- Instant realtime/push notification to Employer
    perform public._create_notification(
      v_shift.employer_id,
      p_shift_id,
      v_app_id,
      'instant_booked',
      'Instant Booked • ' || v_shift.title,
      v_worker_name || ' (' || initcap(v_worker_tier) || ' Tier • ' || v_reliability || '% Reliability) auto-booked a slot on your shift.'
    );
    -- Confirmation notification to Worker
    perform public._create_notification(
      v_worker_id,
      p_shift_id,
      v_app_id,
      'application_accepted',
      'Instant Booked! • ' || v_shift.title,
      'Your ' || initcap(v_worker_tier) || ' Tier confirmed your slot at ' || v_shift.venue_name || ' immediately. Open My Shifts to Check In when you arrive.'
    );
  else
    -- Standard non-blocking Pending Review flow (includes Silver, Bronze, New on Instant Book shifts)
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

-- ============================================================================
-- 6. WRONG-FIT REMOVAL, WORKER CANCELLATION (12h RULE) & EMPLOYER SHIFT CANCEL
-- ============================================================================

-- 6A. Employer Remove / Replace Booked Worker Before Shift Starts (Zero Worker Penalty)
create or replace function public.employer_remove_booked_worker(
  p_application_id uuid,
  p_reason         text default ''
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
  v_filled_after  integer;
  v_status_after  text;
  v_clean_reason  text := left(trim(coalesce(p_reason, '')), 240);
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

  -- Lock shift row for atomic slot reopening
  select * into v_shift
  from public.shifts
  where id = v_app.shift_id
  for update;

  if v_shift.employer_id <> v_uid and not public.is_admin() then
    raise exception 'Only the shift employer can remove a booked worker.';
  end if;

  if v_app.status <> 'accepted' or v_app.attendance_status <> 'not_started' then
    raise exception 'Workers can only be removed before check-in starts.';
  end if;

  update public.applications
  set status = 'cancelled',
      cancelled_by = 'employer',
      cancelled_at = v_now,
      is_late_cancel = false,
      removed_reason = nullif(v_clean_reason, ''),
      updated_at = v_now
  where id = p_application_id;

  select slots_filled, status
    into v_filled_after, v_status_after
  from public.shifts
  where id = v_shift.id;

  -- Log transparent zero-penalty history event (streak & score untouched)
  perform public.recalculate_worker_trust(
    v_app.worker_id,
    'employer_removed',
    v_app.id,
    v_shift.id,
    v_shift.employer_id,
    'Removed before shift start by employer ("' || v_shift.title || '") — no penalty'
  );

  perform public._create_notification(
    v_app.worker_id,
    v_shift.id,
    v_app.id,
    'booking_removed',
    'Booking Updated • ' || v_shift.title,
    'The employer released your slot before the shift started. Your Reliability Score and Streak were NOT affected.'
  );

  return jsonb_build_object(
    'application_id', v_app.id,
    'shift_id', v_shift.id,
    'slots_total', v_shift.slots_total,
    'slots_filled', v_filled_after,
    'slots_remaining', greatest(v_shift.slots_total - v_filled_after, 0),
    'shift_status', v_status_after
  );
end;
$$;

grant execute on function public.employer_remove_booked_worker(uuid, text) to authenticated;

-- 6B. Worker Cancel / Withdraw Booking
--     - Pending application: ALWAYS zero penalty (status -> 'withdrawn').
--     - Accepted booking (not_started): atomically reopens +1 slot;
--       < 12h before shift start = Late Cancel penalty (0% + streak reset);
--       >= 12h before shift start = Zero penalty.
create or replace function public.worker_cancel_booking(
  p_application_id uuid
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
  v_worker_name   text;
  v_shift_start   timestamptz;
  v_hours_until   double precision;
  v_is_late       boolean := false;
  v_filled_after  integer;
  v_status_after  text;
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
    raise exception 'You can only cancel your own applications or bookings.';
  end if;

  -- Lock shift row for atomic slot reopening
  select * into v_shift
  from public.shifts
  where id = v_app.shift_id
  for update;

  select coalesce(nullif(full_name, ''), 'Worker') into v_worker_name
  from public.profiles where id = v_uid;

  -- Case 1: Withdrawing a PENDING (unaccepted) application -> ALWAYS zero penalty
  if v_app.status = 'pending' then
    update public.applications
    set status = 'withdrawn',
        cancelled_by = 'worker',
        cancelled_at = v_now,
        is_late_cancel = false,
        updated_at = v_now
    where id = p_application_id;

    select slots_filled, status
      into v_filled_after, v_status_after
    from public.shifts
    where id = v_shift.id;

    return jsonb_build_object(
      'application_id', v_app.id,
      'shift_id', v_shift.id,
      'application_status', 'withdrawn',
      'is_late_cancel', false,
      'slots_filled', v_filled_after,
      'slots_remaining', greatest(v_shift.slots_total - v_filled_after, 0),
      'shift_status', v_status_after
    );
  end if;

  -- Case 2: Cancelling an ACCEPTED booking before shift starts
  if v_app.status <> 'accepted' or v_app.attendance_status <> 'not_started' then
    raise exception 'Only pending applications or upcoming bookings before check-in can be cancelled.';
  end if;

  v_shift_start := public._parse_shift_start_ts(v_shift.shift_date, v_shift.start_time);
  if v_shift_start is not null then
    v_hours_until := extract(epoch from (v_shift_start - v_now)) / 3600.0;
    v_is_late := (v_hours_until < 12.0);
  else
    v_is_late := false;
  end if;

  update public.applications
  set status = 'cancelled',
      cancelled_by = 'worker',
      cancelled_at = v_now,
      is_late_cancel = v_is_late,
      updated_at = v_now
  where id = p_application_id;

  -- sync_application_stats() trigger atomically decrements slots_filled & reopens shift (+1 slot)
  select slots_filled, status
    into v_filled_after, v_status_after
  from public.shifts
  where id = v_shift.id;

  if v_is_late then
    perform public.recalculate_worker_trust(
      v_uid,
      'late_cancel',
      v_app.id,
      v_shift.id,
      v_shift.employer_id,
      'Late cancellation (< 12h before "' || v_shift.title || '")'
    );
  else
    perform public.recalculate_worker_trust(
      v_uid,
      'early_cancel_free',
      v_app.id,
      v_shift.id,
      v_shift.employer_id,
      'Cancelled 12h+ before "' || v_shift.title || '" — zero penalty'
    );
  end if;

  perform public._create_notification(
    v_shift.employer_id,
    v_shift.id,
    v_app.id,
    'worker_cancelled',
    'Worker Cancelled • ' || v_shift.title,
    v_worker_name || ' cancelled their booking. +1 slot has automatically reopened for backup applicants.'
  );

  return jsonb_build_object(
    'application_id', v_app.id,
    'shift_id', v_shift.id,
    'application_status', 'cancelled',
    'is_late_cancel', v_is_late,
    'slots_total', v_shift.slots_total,
    'slots_filled', v_filled_after,
    'slots_remaining', greatest(v_shift.slots_total - v_filled_after, 0),
    'shift_status', v_status_after
  );
end;
$$;

grant execute on function public.worker_cancel_booking(uuid) to authenticated;

-- 6C. Employer Cancel Shift (Zero Penalty to Any Booked Worker)
create or replace function public.employer_cancel_shift(
  p_shift_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid   uuid := auth.uid();
  v_now   timestamptz := now();
  v_shift public.shifts%rowtype;
  v_rec   record;
  v_count integer := 0;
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
    raise exception 'Only the shift employer can cancel this shift.';
  end if;

  if v_shift.status in ('completed', 'cancelled') then
    raise exception 'This shift is already %.', v_shift.status;
  end if;

  update public.shifts
  set status = 'cancelled',
      updated_at = v_now
  where id = p_shift_id;

  for v_rec in
    select id, worker_id, status
    from public.applications
    where shift_id = p_shift_id
      and status in ('accepted', 'pending')
      and attendance_status = 'not_started'
    for update
  loop
    update public.applications
    set status = 'cancelled',
        cancelled_by = 'employer',
        cancelled_at = v_now,
        is_late_cancel = false,
        updated_at = v_now
    where id = v_rec.id;

    if v_rec.status = 'accepted' then
      perform public.recalculate_worker_trust(
        v_rec.worker_id,
        'employer_cancelled',
        v_rec.id,
        v_shift.id,
        v_shift.employer_id,
        'Employer cancelled "' || v_shift.title || '" — zero penalty'
      );
    end if;

    perform public._create_notification(
      v_rec.worker_id,
      v_shift.id,
      v_rec.id,
      'shift_cancelled',
      'Shift Cancelled • ' || v_shift.title,
      'The employer cancelled this shift. Your Reliability Score and Streak were NOT penalized.'
    );

    v_count := v_count + 1;
  end loop;

  return jsonb_build_object(
    'shift_id', p_shift_id,
    'status', 'cancelled',
    'notified_workers', v_count
  );
end;
$$;

grant execute on function public.employer_cancel_shift(uuid) to authenticated;

-- ============================================================================
-- 7. UPDATE ATTENDANCE & CHECK-OUT RPCs (FAIR ON-TIME CHECK + STAR RATINGS)
-- ============================================================================

-- 7A. Employer Confirm Check-in: Judge on-time STRICTLY from worker check_in_at + 15m grace
create or replace function public.employer_confirm_check_in(
  p_application_ids uuid[]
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
  v_shift_start   timestamptz;
  v_worker_ci_at  timestamptz;
  v_arrival       text;
  v_count         integer := 0;
begin
  if v_uid is null then
    raise exception 'Authentication required.';
  end if;

  if p_application_ids is null or cardinality(p_application_ids) = 0 then
    raise exception 'No check-in requests selected.';
  end if;

  for v_rec in
    select a.id, a.worker_id, a.shift_id, a.status, a.attendance_status, a.check_in_at,
           s.employer_id, s.title as shift_title, s.shift_date, s.start_time
    from public.applications a
    join public.shifts s on s.id = a.shift_id
    where a.id = any(p_application_ids)
    for update of a
  loop
    if v_rec.employer_id <> v_uid and not public.is_admin() then
      raise exception 'Only the shift employer can confirm check-ins.';
    end if;

    if v_rec.status <> 'accepted' or v_rec.attendance_status <> 'check_in_pending' then
      continue;
    end if;

    v_worker_ci_at := coalesce(v_rec.check_in_at, v_now);
    v_shift_start := public._parse_shift_start_ts(v_rec.shift_date, v_rec.start_time);

    -- Fair On-Time Rule: strictly use Worker's Check-In tap timestamp with 15-min grace period
    if v_shift_start is not null and v_worker_ci_at > (v_shift_start + interval '15 minutes') then
      v_arrival := 'late';
    else
      v_arrival := 'on_time';
    end if;

    update public.applications
    set attendance_status = 'checked_in',
        check_in_at = v_worker_ci_at,
        arrival_status = v_arrival,
        check_in_confirmed_at = v_now,
        check_in_confirmed_by = v_uid,
        updated_at = v_now
    where id = v_rec.id;

    perform public._create_notification(
      v_rec.worker_id,
      v_rec.shift_id,
      v_rec.id,
      'check_in_confirmed',
      'Check-in Confirmed!',
      case
        when v_arrival = 'late' then 'You are Checked In for "' || v_rec.shift_title || '" (arrived >15 min after start).'
        else 'You are Checked In On Time for "' || v_rec.shift_title || '"!'
      end
    );

    v_count := v_count + 1;
  end loop;

  if v_count = 0 then
    raise exception 'No pending check-in requests were eligible to confirm.';
  end if;

  return jsonb_build_object('confirmed_count', v_count);
end;
$$;

grant execute on function public.employer_confirm_check_in(uuid[]) to authenticated;

-- 7B. Employer Manual Check-in: NEVER apply automatic late penalty ('manual_exempt')
create or replace function public.employer_manual_check_in(
  p_application_ids uuid[],
  p_check_in_at     timestamptz default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid   uuid := auth.uid();
  v_now   timestamptz := now();
  v_time  timestamptz := coalesce(p_check_in_at, v_now);
  v_rec   record;
  v_count integer := 0;
begin
  if v_uid is null then
    raise exception 'Authentication required.';
  end if;

  if p_application_ids is null or cardinality(p_application_ids) = 0 then
    raise exception 'Select at least one booked worker to check in.';
  end if;

  for v_rec in
    select a.id, a.worker_id, a.shift_id, a.status, a.attendance_status,
           s.employer_id, s.title as shift_title
    from public.applications a
    join public.shifts s on s.id = a.shift_id
    where a.id = any(p_application_ids)
    for update of a
  loop
    if v_rec.employer_id <> v_uid and not public.is_admin() then
      raise exception 'Only the shift employer can perform manual check-in.';
    end if;

    if v_rec.status <> 'accepted' or v_rec.attendance_status not in ('not_started', 'check_in_pending') then
      continue;
    end if;

    update public.applications
    set attendance_status = 'checked_in',
        check_in_at = v_time,
        check_in_source = 'employer_manual',
        arrival_status = 'manual_exempt',
        check_in_confirmed_at = v_now,
        check_in_confirmed_by = v_uid,
        updated_at = v_now
    where id = v_rec.id;

    perform public._create_notification(
      v_rec.worker_id,
      v_rec.shift_id,
      v_rec.id,
      'manual_check_in',
      'Checked In by Employer',
      'Your employer manually recorded your check-in for "' || v_rec.shift_title || '".'
    );

    v_count := v_count + 1;
  end loop;

  if v_count = 0 then
    raise exception 'No eligible booked workers were updated.';
  end if;

  return jsonb_build_object(
    'updated_count', v_count,
    'check_in_at', v_time
  );
end;
$$;

grant execute on function public.employer_manual_check_in(uuid[], timestamptz) to authenticated;

-- 7C. Employer Confirm Check-out + Optional Payout + Optional 1-5 Star Ratings + Trust Recalc
drop function if exists public.employer_confirm_check_out(uuid[], boolean, text, text);
drop function if exists public.employer_confirm_check_out(uuid[], boolean, text, text, jsonb);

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

  -- Prevent duplicate trust recalculation when optional rating is upserted below
  perform set_config('earnzi.skip_review_trust_recalc', 'true', true);

  for v_rec in
    select a.id, a.worker_id, a.shift_id, a.status, a.attendance_status,
           a.check_in_at, a.check_out_at, a.check_in_source, a.arrival_status,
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
    v_amount := public._calculate_shift_earning(
      v_rec.pay_rate_type,
      v_rec.pay_amount,
      v_rec.hourly_rate,
      v_worked_mins
    );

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
      pay_rate_type, worked_minutes, calculated_amount,
      payment_status, payment_method, payment_note,
      paid_at, paid_by, created_at, updated_at
    )
    values (
      v_rec.id, v_rec.shift_id, v_rec.worker_id, v_rec.employer_id,
      coalesce(v_rec.pay_rate_type, 'fixed'), v_worked_mins, v_amount,
      v_pay_status, v_clean_method, v_clean_note,
      case when v_pay_status = 'paid' then v_now else null end,
      case when v_pay_status = 'paid' then v_uid else null end,
      v_now, v_now
    )
    on conflict (application_id) do nothing;

    -- Optional 1-5 Star Rating (skipping leaves rating neutral with zero penalty)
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
        'Your shift "' || v_rec.shift_title || '" is completed and marked Paid via ' || v_method_label || '.'
      );
    else
      perform public._create_notification(
        v_rec.worker_id,
        v_rec.shift_id,
        v_rec.id,
        'earning_pending',
        'Shift Completed • Rs. ' || to_char(round(v_amount), 'FM999,999,999') || ' Pending',
        'Check-out confirmed for "' || v_rec.shift_title || '". Your earning is recorded as Pending in Earnings Wallet.'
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

-- 7D. Employer Manual Check-out + Optional Payout + Optional 1-5 Star Ratings + Trust Recalc
drop function if exists public.employer_manual_check_out(uuid[], timestamptz, boolean, text, text);
drop function if exists public.employer_manual_check_out(uuid[], timestamptz, boolean, text, text, jsonb);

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

  -- First pass: lock & validate EVERY selected worker before modifying any row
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

  -- Second pass: apply updates, earnings, optional ratings & trust recalculation
  for v_rec in
    select a.id, a.worker_id, a.shift_id, a.check_in_at, a.check_in_source, a.arrival_status,
           s.employer_id, s.title as shift_title,
           s.pay_rate_type, s.pay_amount, s.hourly_rate
    from public.applications a
    join public.shifts s on s.id = a.shift_id
    where a.id = any(p_application_ids)
      and a.status = 'accepted'
      and a.attendance_status in ('checked_in', 'check_out_pending')
  loop
    v_worked_mins := greatest(1, floor(extract(epoch from (v_time - v_rec.check_in_at)) / 60)::integer);
    v_amount := public._calculate_shift_earning(
      v_rec.pay_rate_type,
      v_rec.pay_amount,
      v_rec.hourly_rate,
      v_worked_mins
    );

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
      pay_rate_type, worked_minutes, calculated_amount,
      payment_status, payment_method, payment_note,
      paid_at, paid_by, created_at, updated_at
    )
    values (
      v_rec.id, v_rec.shift_id, v_rec.worker_id, v_rec.employer_id,
      coalesce(v_rec.pay_rate_type, 'fixed'), v_worked_mins, v_amount,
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
        'Employer recorded your check-out for "' || v_rec.shift_title || '" and marked it Paid via ' || v_method_label || '.'
      );
    else
      perform public._create_notification(
        v_rec.worker_id,
        v_rec.shift_id,
        v_rec.id,
        'earning_pending',
        'Shift Completed • Rs. ' || to_char(round(v_amount), 'FM999,999,999') || ' Pending',
        'Employer recorded your check-out for "' || v_rec.shift_title || '". Earning is Pending in your Wallet.'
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

-- 7E. Employer Mark as Absent -> Triggers Negative Reliability Event & Streak Reset
create or replace function public.employer_mark_absent(
  p_application_id uuid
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
  v_filled_after  integer;
  v_status_after  text;
  v_backup_count  integer;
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
    raise exception 'Only the shift employer can mark a worker as absent.';
  end if;

  if v_app.status <> 'accepted' or v_app.attendance_status not in ('not_started', 'check_in_pending') then
    raise exception 'Only booked workers who have not checked in can be marked absent.';
  end if;

  update public.applications
  set status = 'absent',
      attendance_status = 'absent',
      absent_marked_at = v_now,
      check_in_at = null,
      check_in_source = null,
      arrival_status = null,
      updated_at = v_now
  where id = p_application_id;

  select slots_filled, status
    into v_filled_after, v_status_after
  from public.shifts
  where id = v_shift.id;

  select count(*) into v_backup_count
  from public.applications
  where shift_id = v_shift.id and status = 'pending';

  perform public.recalculate_worker_trust(
    v_app.worker_id,
    'absent',
    v_app.id,
    v_shift.id,
    v_shift.employer_id,
    'Marked Absent (No-Show) on "' || v_shift.title || '"'
  );

  perform public._create_notification(
    v_app.worker_id,
    v_shift.id,
    v_app.id,
    'marked_absent',
    'Marked Absent • ' || v_shift.title,
    'Your booking for "' || v_shift.title || '" was marked as Absent by the employer.'
  );

  return jsonb_build_object(
    'application_id', v_app.id,
    'shift_id', v_shift.id,
    'slots_total', v_shift.slots_total,
    'slots_filled', v_filled_after,
    'slots_remaining', greatest(v_shift.slots_total - v_filled_after, 0),
    'shift_status', v_status_after,
    'backup_applicants_count', v_backup_count
  );
end;
$$;

grant execute on function public.employer_mark_absent(uuid) to authenticated;

-- ============================================================================
-- 8. UPDATED READ RPCs (Smart Sorting, Distance, Booking Mode & Score History)
-- ============================================================================

-- 8A. Update discover_shifts to include booking_mode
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
  id                  uuid,
  employer_id         uuid,
  employer_name       text,
  employer_whatsapp   text,
  employer_verified   boolean,
  title               text,
  category            text,
  work_mode           text,
  booking_mode        text,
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

-- 8B. Update get_shift_public to include booking_mode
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

-- 8C. Update get_shift_applicants_public:
--     - Adds worker_tier, on_time_streak, tier_shifts_completed, unique_employers_completed,
--       auto_booked, arrival_status, and privacy-safe worker_distance_km
--     - Exact Locked Sorting Order:
--       1. Pro Tier first (applied_at ASC)
--       2. Gold Tier second (applied_at ASC)
--       3. All others (Silver, Bronze, New) strictly by applied_at ASC (FCFS)
drop function if exists public.get_shift_applicants_public(uuid);

create or replace function public.get_shift_applicants_public(p_shift_id uuid)
returns table (
  application_id             uuid,
  shift_id                   uuid,
  worker_id                  uuid,
  status                     text,
  attendance_status          text,
  auto_booked                boolean,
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
    case coalesce(p.worker_tier, 'bronze')
      when 'pro'  then 1
      when 'gold' then 2
      else 3
    end asc,
    a.applied_at asc;
$$;

grant execute on function public.get_shift_applicants_public(uuid) to authenticated;

-- 8D. Update get_my_applications_with_shift to include booking_mode, auto_booked, arrival_status & cancel metadata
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

-- 8E. Transparent Worker Score History RPC
create or replace function public.get_my_reliability_history(
  p_limit integer default 25
)
returns jsonb
language sql
stable
security definer
set search_path = public, extensions
as $$
  select coalesce(jsonb_agg(row_to_json(t) order by t.created_at desc), '[]'::jsonb)
  from (
    select
      re.id,
      re.worker_id,
      re.application_id,
      re.shift_id,
      re.event_type,
      re.is_scored,
      re.is_positive,
      re.score_before,
      re.score_after,
      re.streak_before,
      re.streak_after,
      re.tier_before,
      re.tier_after,
      re.summary,
      re.created_at,
      s.title as shift_title,
      s.venue_name as shift_venue,
      s.shift_date
    from public.reliability_events re
    left join public.shifts s on s.id = re.shift_id
    where re.worker_id = auth.uid()
    order by re.created_at desc
    limit greatest(1, least(coalesce(p_limit, 25), 50))
  ) t;
$$;

grant execute on function public.get_my_reliability_history(integer) to authenticated;

-- 8F. Protect server-managed trust & tier columns on profiles from direct client tampering
drop policy if exists "Users can update own profile (non-admin fields)" on public.profiles;
create policy "Users can update own profile (non-admin fields)"
  on public.profiles for update
  to authenticated
  using (auth.uid() = id)
  with check (
    auth.uid() = id
    and role <> 'admin'
    and is_verified = (select is_verified from public.profiles where id = auth.uid())
    and is_banned = (select is_banned from public.profiles where id = auth.uid())
    and worker_tier = (select worker_tier from public.profiles where id = auth.uid())
    and reliability_score = (select reliability_score from public.profiles where id = auth.uid())
    and on_time_streak = (select on_time_streak from public.profiles where id = auth.uid())
  );

-- 8G. Update get_favorite_crew_public to include worker_tier & on_time_streak
drop function if exists public.get_favorite_crew_public();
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
  worker_tier        text,
  on_time_streak     integer,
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
    coalesce(p.worker_tier, 'bronze') as worker_tier,
    coalesce(p.on_time_streak, 0) as on_time_streak,
    coalesce(p.rating_avg, 5.00) as rating_avg,
    coalesce(p.review_count, 0) as review_count,
    coalesce(p.shifts_completed, 0) as shifts_completed,
    coalesce(nullif(p.whatsapp, ''), p.phone) as contact_whatsapp
  from public.favorite_crew fc
  join public.profiles p on p.id = fc.worker_id
  where fc.employer_id = auth.uid();
$$;

grant execute on function public.get_favorite_crew_public() to authenticated;

-- 8H. Backfill existing worker profiles with accurate tier, streak & reliability metrics
do $$
declare
  v_worker record;
begin
  for v_worker in
    select id from public.profiles where role = 'worker'
  loop
    perform public.recalculate_worker_trust(v_worker.id);
  end loop;
end $$;
