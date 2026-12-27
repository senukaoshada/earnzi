-- ============================================================================
-- EarnZI — Comprehensive QA Hardening & Production Bug-Fix Migration
-- Migration: 20261231_qa_hardening_and_fixes.sql
--
-- Fixes (100% idempotent, safe to re-run):
--   1. CRITICAL: Fix _protect_profile_server_fields() to check current_user
--      so SECURITY DEFINER RPCs can update reliability, tier, streak, ratings,
--      shifts_completed, and total_earned (also block post-onboarding role flip).
--   2. CRITICAL: Lock down direct INSERT on applications, harden reviews INSERT
--      RLS (no self-review / no non-participant griefing), and lock favorite_crew
--      writes to toggle_favorite_worker() RPC.
--   3. CRITICAL: Revoke PUBLIC/anon/authenticated EXECUTE on internal SECURITY
--      DEFINER helpers (_create_notification, _trigger_standby_internal,
--      recalculate_worker_trust, process_shift_lifecycle_jobs) & harden
--      _worker_can_view_shift and schema.sql SECURITY DEFINER search_path.
--   4. CRITICAL: Lock shift_messages.audio_path to application_id folder, fix
--      shift_messages INSERT RLS self-join bug, allow Admin voice playback, and
--      protect time/absence disputes in get_expired_voice_notes().
--   5. CRITICAL: Harden public.shifts INSERT (employer/admin role only) and add
--      BEFORE UPDATE server-field guard (prevents unverified/hidden self-approval
--      and post-booking pay reduction).
--   6. CRITICAL/HIGH: Sanitize Unicode whitespace (\u202F, \u00A0) in time
--      parsers, enforce is_banned & self-booking checks, block standby/invite
--      penalty-erasure overwrites, fix Asia/Colombo date & ended-shift filters,
--      mask employer_whatsapp for anonymous guests.
--   7. HIGH: Fix tier downgrade guard (positive events never demote), fix Bank
--      Transfer false payment_confirmed_at stamp, align confirm/report payment
--      rules, guard employer_mark_absent & employer_accept_applicant &
--      worker_request_check_in & worker_cancel_booking, allow cancelling
--      pending_approval shifts & expire standby/invites on cancel/expire.
--   8. HIGH: Return missing columns (absence_dispute_note/at, needs_review,
--      review_reason, pay_rate_type, payment_confirmed_at, is_favorite) in read
--      RPCs, add get_chat_context() single-RPC helper, create admin_audit_logs.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. FIX _protect_profile_server_fields() (CRITICAL)
--    In Postgres/PostgREST, SECURITY DEFINER RPCs change current_user (e.g. to
--    postgres), NOT current_setting('role') or auth.uid().
-- ----------------------------------------------------------------------------
create or replace function public._protect_profile_server_fields()
returns trigger
language plpgsql
as $$
begin
  -- Allow superuser/SECURITY DEFINER RPCs & triggers, service_role, and admins
  if current_user not in ('authenticated', 'anon')
     or auth.uid() is null
     or current_setting('role', true) = 'service_role'
     or public.is_admin()
  then
    return new;
  end if;

  -- Prevent privilege escalation to admin
  if new.role is distinct from old.role and new.role = 'admin' then
    raise exception 'Only an administrator can assign admin roles.';
  end if;

  -- Allow worker <-> employer role selection ONLY during initial unverified onboarding
  -- (required for Google OAuth employer signup). Lock role thereafter.
  if new.role is distinct from old.role then
    if coalesce(old.onboarding_completed, false) or coalesce(old.is_verified, false) then
      new.role := old.role;
    elsif new.role not in ('worker', 'employer') then
      new.role := old.role;
    end if;
  end if;

  -- Preserve server-owned verification, trust, tier, and money fields
  new.is_verified := old.is_verified;
  new.is_banned := old.is_banned;
  new.reliability_score := old.reliability_score;
  new.rating_avg := old.rating_avg;
  new.review_count := old.review_count;
  new.shifts_completed := old.shifts_completed;
  new.total_earned := old.total_earned;

  -- Allow user only to transition unverified/rejected -> pending when submitting NIC docs
  if new.verification_status is distinct from old.verification_status then
    if not (old.verification_status in ('unverified', 'rejected') and new.verification_status = 'pending') then
      new.verification_status := old.verification_status;
    end if;
  end if;

  -- Protect Phase 1.5 / 2.2 tier columns
  new.worker_tier := old.worker_tier;
  new.on_time_streak := old.on_time_streak;
  new.best_streak := old.best_streak;
  new.tier_shifts_completed := old.tier_shifts_completed;
  new.unique_employers_completed := old.unique_employers_completed;

  return new;
end;
$$;

drop trigger if exists trg_protect_profile_server_fields on public.profiles;
create trigger trg_protect_profile_server_fields
  before update on public.profiles
  for each row execute function public._protect_profile_server_fields();

-- ----------------------------------------------------------------------------
-- 2. LOCK DOWN RLS ON applications, reviews, favorite_crew, shift_messages
-- ----------------------------------------------------------------------------

-- 2A. Applications: All booking inserts MUST go through SECURITY DEFINER RPCs
drop policy if exists "Workers can apply to open shifts" on public.applications;

-- 2B. Reviews: Block self-review farming & non-participant griefing
drop policy if exists "Authenticated users can leave reviews" on public.reviews;
create policy "Authenticated users can leave reviews"
  on public.reviews for insert
  to authenticated
  with check (
    reviewer_id = auth.uid()
    and reviewee_id <> auth.uid()
    and exists (
      select 1
      from public.applications a
      join public.shifts s on s.id = a.shift_id
      where a.shift_id = reviews.shift_id
        and a.status = 'completed'
        and (
          (a.worker_id = auth.uid() and s.employer_id = reviews.reviewee_id)
          or (s.employer_id = auth.uid() and a.worker_id = reviews.reviewee_id)
        )
    )
  );

-- 2C. Favorite Crew: Direct table writes blocked (must use toggle_favorite_worker RPC)
drop policy if exists "Employers manage own favorites" on public.favorite_crew;
drop policy if exists "Employers view own favorites" on public.favorite_crew;
create policy "Employers view own favorites"
  on public.favorite_crew for select
  to authenticated
  using (employer_id = auth.uid() or public.is_admin());

revoke insert, update, delete on public.favorite_crew from anon, authenticated;

-- 2D. Shift Messages: Lock audio_path prefix + fix unqualified shift_id RLS bug
alter table public.shift_messages
  drop constraint if exists shift_messages_audio_path_prefix_check;
alter table public.shift_messages
  add constraint shift_messages_audio_path_prefix_check
  check (
    audio_path is null
    or (
      audio_path like (application_id::text || '/%')
      and audio_path !~ '\.\.'
      and array_length(string_to_array(audio_path, '/'), 1) = 2
    )
  );

drop policy if exists "Participants send shift messages" on public.shift_messages;
create policy "Participants send shift messages"
  on public.shift_messages for insert
  to authenticated
  with check (
    sender_id = auth.uid()
    and audio_deleted_at is null
    and exists (
      select 1
      from public.applications a
      join public.shifts s on s.id = a.shift_id
      where a.id = shift_messages.application_id
        and a.shift_id = shift_messages.shift_id
        and (
          (auth.uid() = a.worker_id and shift_messages.recipient_id = s.employer_id)
          or (auth.uid() = s.employer_id and shift_messages.recipient_id = a.worker_id)
        )
    )
  );

-- 2E. Voice Notes Storage: Allow Admin playback for dispute moderation (keep INSERT participant-only)
drop policy if exists "Chat participants read voice notes" on storage.objects;
create policy "Chat participants read voice notes"
  on storage.objects for select
  to authenticated
  using (
    bucket_id = 'chat-voice-notes'
    and array_length(storage.foldername(name), 1) = 1
    and (
      public.is_chat_participant((storage.foldername(name))[1])
      or public.is_admin()
    )
  );

-- ----------------------------------------------------------------------------
-- 3. HARDEN PUBLIC.SHIFTS INSERT & UPDATE GUARDS + LEGACY SEARCH_PATH
-- ----------------------------------------------------------------------------
alter function public.is_admin() set search_path = public, extensions;
alter function public.handle_shift_report() set search_path = public, extensions;

create or replace function public.set_initial_shift_status()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  emp_role     text;
  emp_verified boolean;
  emp_banned   boolean;
begin
  select role, is_verified, is_banned
    into emp_role, emp_verified, emp_banned
  from public.profiles
  where id = new.employer_id;

  if coalesce(emp_banned, false) then
    raise exception 'Banned accounts cannot post shifts.';
  end if;

  if coalesce(emp_role, 'worker') not in ('employer', 'admin') then
    raise exception 'Only employer accounts can post shifts.';
  end if;

  if coalesce(emp_verified, false) then
    new.status := 'open';
  else
    new.status := 'pending_approval';
  end if;

  -- Enforce visibility constraint: favorites_first must have public_release_at
  if new.visibility_mode = 'favorites_first' and new.public_release_at is null then
    new.public_release_at := now() + interval '30 minutes';
  end if;

  -- Server-owned counters always start clean
  new.slots_filled := 0;
  new.report_count := 0;
  return new;
end;
$$;

create or replace function public._protect_shift_server_fields()
returns trigger
language plpgsql
as $$
declare
  v_has_active_bookings boolean := false;
begin
  if current_user not in ('authenticated', 'anon')
     or auth.uid() is null
     or current_setting('role', true) = 'service_role'
     or public.is_admin()
  then
    return new;
  end if;

  -- Protect server-owned counters and standby columns from direct client writes
  new.slots_filled := old.slots_filled;
  new.report_count := old.report_count;
  new.standby_active := old.standby_active;
  new.standby_triggered_at := old.standby_triggered_at;
  new.standby_surge_bonus := old.standby_surge_bonus;
  new.standby_radius_km := old.standby_radius_km;

  -- Prevent self-approving pending_approval or unhiding reported/scam shifts
  if old.status in ('pending_approval', 'hidden', 'completed', 'cancelled')
     and new.status is distinct from old.status
  then
    -- Allow cancelling a pending_approval shift only via RPC (or keep status locked here)
    new.status := old.status;
  elsif new.status is distinct from old.status
        and new.status not in ('open', 'filled')
  then
    new.status := old.status;
  end if;

  -- Block lowering pay or changing pay_rate_type once workers are accepted/completed
  if new.pay_amount is distinct from old.pay_amount
     or new.hourly_rate is distinct from old.hourly_rate
     or new.pay_rate_type is distinct from old.pay_rate_type
  then
    select exists (
      select 1 from public.applications
      where shift_id = old.id
        and status in ('accepted', 'completed')
    ) into v_has_active_bookings;

    if v_has_active_bookings then
      if coalesce(new.pay_amount, 0) < coalesce(old.pay_amount, 0)
         or coalesce(new.hourly_rate, 0) < coalesce(old.hourly_rate, 0)
         or new.pay_rate_type is distinct from old.pay_rate_type
      then
        raise exception 'Pay rate cannot be reduced after workers are booked on this shift.';
      end if;
    end if;
  end if;

  return new;
end;
$$;

drop trigger if exists trg_protect_shift_server_fields on public.shifts;
create trigger trg_protect_shift_server_fields
  before update on public.shifts
  for each row execute function public._protect_shift_server_fields();

-- Enforce shift text validation on UPDATE too (not just INSERT)
drop trigger if exists trg_validate_shift_text_lengths on public.shifts;
create trigger trg_validate_shift_text_lengths
  before insert or update of title, venue_name, work_mode on public.shifts
  for each row execute function public._validate_shift_text_lengths();

-- ----------------------------------------------------------------------------
-- 4. REVOKE PUBLIC/AUTH EXECUTE ON INTERNAL SECURITY DEFINER HELPERS
-- ----------------------------------------------------------------------------
revoke all on function public._create_notification(uuid, uuid, uuid, text, text, text) from public, anon, authenticated;
revoke all on function public._trigger_standby_internal(uuid, numeric, double precision) from public, anon, authenticated;
revoke all on function public.recalculate_worker_trust(uuid, text, uuid, uuid, uuid, text) from public, anon, authenticated;
revoke all on function public.process_shift_lifecycle_jobs() from public, anon, authenticated;
grant execute on function public.process_shift_lifecycle_jobs() to service_role;

-- Harden _worker_can_view_shift against probing arbitrary third-party UUIDs
create or replace function public._worker_can_view_shift(
  p_shift_id          uuid,
  p_employer_id       uuid,
  p_visibility_mode   text,
  p_public_release_at timestamptz,
  p_uid               uuid
)
returns boolean
language plpgsql
stable
security definer
set search_path = public, extensions
as $$
declare
  v_effective_uid uuid;
begin
  -- Prevent anon/authenticated direct callers from probing arbitrary user IDs
  if current_user in ('authenticated', 'anon') and not public.is_admin() then
    v_effective_uid := auth.uid();
  else
    v_effective_uid := p_uid;
  end if;

  return (
    coalesce(p_visibility_mode, 'public') = 'public'
    or (
      p_visibility_mode = 'favorites_first'
      and p_public_release_at is not null
      and now() >= p_public_release_at
    )
    or (
      v_effective_uid is not null and (
        p_employer_id = v_effective_uid
        or exists (
          select 1 from public.profiles pr
          where pr.id = v_effective_uid and pr.role = 'admin'
        )
        or exists (
          select 1 from public.shift_invites si
          where si.shift_id = p_shift_id and si.worker_id = v_effective_uid
        )
        or exists (
          select 1 from public.applications a
          where a.shift_id = p_shift_id and a.worker_id = v_effective_uid
        )
        or exists (
          select 1 from public.standby_alerts sa
          where sa.shift_id = p_shift_id and sa.worker_id = v_effective_uid
        )
        or (
          p_visibility_mode = 'favorites_first'
          and exists (
            select 1 from public.favorite_crew fc
            where fc.employer_id = p_employer_id and fc.worker_id = v_effective_uid
          )
        )
      )
    )
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- 5. SANITIZE UNICODE SPACES (\u202F, \u00A0) IN TIME PARSERS
-- ----------------------------------------------------------------------------
create or replace function public._parse_shift_start_ts(
  p_shift_date date,
  p_start_time text
)
returns timestamptz
language plpgsql
immutable
as $$
declare
  v_clean text;
  v_time  time;
begin
  if p_shift_date is null or p_start_time is null then
    return null;
  end if;
  v_clean := trim(regexp_replace(p_start_time, E'[\\u00A0\\u202F\\u2007\\u2009]+', ' ', 'g'));
  if v_clean = '' then
    return null;
  end if;
  v_time := v_clean::time;
  return (p_shift_date + v_time) at time zone 'Asia/Colombo';
exception
  when others then
    return null;
end;
$$;

create or replace function public._parse_shift_end_ts(
  p_shift_date date,
  p_start_time text,
  p_end_time   text
)
returns timestamptz
language plpgsql
immutable
as $$
declare
  v_clean_start text;
  v_clean_end   text;
  v_start       time;
  v_end         time;
  v_ts          timestamptz;
begin
  if p_shift_date is null or p_end_time is null then
    return null;
  end if;
  v_clean_end := trim(regexp_replace(p_end_time, E'[\\u00A0\\u202F\\u2007\\u2009]+', ' ', 'g'));
  if v_clean_end = '' then
    return null;
  end if;
  v_end := v_clean_end::time;
  v_ts  := (p_shift_date + v_end) at time zone 'Asia/Colombo';
  if p_start_time is not null then
    v_clean_start := trim(regexp_replace(p_start_time, E'[\\u00A0\\u202F\\u2007\\u2009]+', ' ', 'g'));
    if v_clean_start <> '' then
      v_start := v_clean_start::time;
      if v_end <= v_start then
        v_ts := v_ts + interval '1 day';
      end if;
    end if;
  end if;
  return v_ts;
exception
  when others then
    return null;
end;
$$;

-- ----------------------------------------------------------------------------
-- 6. FIX TIER DOWNGRADE GUARD IN recalculate_worker_trust()
--    Positive / zero-penalty events may promote, NEVER demote a protected worker
-- ----------------------------------------------------------------------------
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
  elsif p_trigger_event_type is not null and trim(p_trigger_event_type) <> '' and not v_is_negative_evt then
    -- Positive / zero-penalty events may promote, NEVER demote
    v_new_rank := greatest(v_old_rank, v_target_rank);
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

revoke all on function public.recalculate_worker_trust(uuid, text, uuid, uuid, uuid, text) from public, anon, authenticated;

-- ----------------------------------------------------------------------------
-- 7. FIX SLOT SYNC, EXPIRY, LIFECYCLE CRON & ATTENDANCE/BOOKING RPCs
-- ----------------------------------------------------------------------------

-- 7A. sync_application_stats: Handle DELETE + never reopen already-ended shifts
create or replace function public.sync_application_stats()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_shift_id  uuid := coalesce(new.shift_id, old.shift_id);
  v_worker_id uuid := coalesce(new.worker_id, old.worker_id);
  filled_cnt  integer;
  total_slots integer;
  v_ended     boolean := false;
begin
  select count(*) into filled_cnt
  from public.applications
  where shift_id = v_shift_id
    and status in ('accepted', 'completed');

  select
    slots_total,
    coalesce(public._parse_shift_end_ts(shift_date, start_time, end_time) <= now(), false)
  into total_slots, v_ended
  from public.shifts
  where id = v_shift_id;

  update public.shifts
  set slots_filled = least(filled_cnt, coalesce(total_slots, 0)),
      status = case
        when status = 'open' and filled_cnt >= total_slots then 'filled'
        when status = 'filled' and filled_cnt < total_slots and not v_ended then 'open'
        else status
      end,
      standby_active = case
        when filled_cnt >= total_slots or v_ended then false
        else standby_active
      end,
      updated_at = now()
  where id = v_shift_id;

  if filled_cnt >= total_slots or v_ended then
    update public.standby_alerts
    set status = 'expired',
        responded_at = coalesce(responded_at, now())
    where shift_id = v_shift_id
      and status in ('notified', 'responded');

    update public.shift_invites
    set status = 'expired',
        responded_at = coalesce(responded_at, now())
    where shift_id = v_shift_id
      and status = 'pending';
  end if;

  if v_worker_id is not null then
    update public.profiles p
    set shifts_completed = (
          select count(*) from public.applications a
          where a.worker_id = v_worker_id and a.status = 'completed'
        ),
        total_earned = coalesce((
          select sum(e.calculated_amount)
          from public.shift_earnings e
          where e.worker_id = v_worker_id
            and e.payment_status = 'paid'
        ), 0),
        updated_at = now()
    where p.id = v_worker_id;
  end if;

  return coalesce(new, old);
end;
$$;

drop trigger if exists trg_sync_application_stats on public.applications;
create trigger trg_sync_application_stats
  after insert or update of status or delete on public.applications
  for each row execute function public.sync_application_stats();

-- 7B. expire_ended_shifts: Also clear standby_active & expire open alerts/invites
create or replace function public.expire_ended_shifts()
returns integer
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_now         timestamptz := now();
  v_shift       record;
  v_closed_cnt  integer := 0;
  v_end_ts      timestamptz;
  v_has_active  boolean;
begin
  for v_shift in
    select id, shift_date, start_time, end_time, status
    from public.shifts
    where status in ('open', 'filled')
      and shift_date <= ((v_now at time zone 'Asia/Colombo')::date)
    for update skip locked
  loop
    v_end_ts := public._parse_shift_end_ts(v_shift.shift_date, v_shift.start_time, v_shift.end_time);
    if v_end_ts is null or v_end_ts > (v_now - interval '2 hours') then
      continue;
    end if;

    select exists (
      select 1 from public.applications a
      where a.shift_id = v_shift.id
        and a.status = 'accepted'
        and a.attendance_status in ('check_in_pending', 'checked_in', 'check_out_pending')
    ) into v_has_active;

    if v_has_active then
      continue;
    end if;

    update public.shifts
    set status = 'completed',
        standby_active = false,
        updated_at = v_now
    where id = v_shift.id;

    update public.standby_alerts
    set status = 'expired',
        responded_at = coalesce(responded_at, v_now)
    where shift_id = v_shift.id
      and status in ('notified', 'responded');

    update public.shift_invites
    set status = 'expired',
        responded_at = coalesce(responded_at, v_now)
    where shift_id = v_shift.id
      and status = 'pending';

    v_closed_cnt := v_closed_cnt + 1;
  end loop;

  return v_closed_cnt;
end;
$$;

revoke all on function public.expire_ended_shifts() from public, anon, authenticated;
grant execute on function public.expire_ended_shifts() to service_role;

-- 7C. book_shift_slot: Enforce is_banned, block self-booking, Asia/Colombo date & end check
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
  v_today_lk          date := (now() at time zone 'Asia/Colombo')::date;
  v_onboarded         boolean;
  v_is_banned         boolean;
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
    coalesce(is_banned, false),
    coalesce(nullif(full_name, ''), 'A worker'),
    coalesce(worker_tier, 'bronze'),
    coalesce(tier_shifts_completed, 0),
    coalesce(reliability_score, 100)
  into
    v_onboarded,
    v_is_banned,
    v_worker_name,
    v_worker_tier,
    v_tier_shifts,
    v_reliability
  from public.profiles
  where id = v_worker_id;

  if coalesce(v_is_banned, false) then
    raise exception 'Your account is suspended and cannot apply for shifts.';
  end if;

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
    and shift_date >= v_today_lk
    and coalesce(public._parse_shift_end_ts(shift_date, start_time, end_time), v_now + interval '1 minute') > v_now
    and slots_filled < slots_total
  for update;

  if not found then
    raise exception 'Sorry, this shift is already FULL or no longer open.';
  end if;

  if v_shift.employer_id = v_worker_id then
    raise exception 'You cannot apply to your own shift.';
  end if;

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

-- 7D. worker_respond_standby_shift: Block absent/cancelled/unnotified penalty-erasure & self-booking & bans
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
  v_is_banned        boolean;
  v_worker_name      text;
  v_worker_tier      text;
  v_reliability      integer;
  v_is_favorite      boolean := false;
  v_can_instant      boolean := false;
  v_shift            public.shifts%rowtype;
  v_existing_app     public.applications%rowtype;
  v_has_alert        boolean := false;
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
    coalesce(is_banned, false),
    coalesce(nullif(full_name, ''), 'A worker'),
    coalesce(worker_tier, 'bronze'),
    coalesce(reliability_score, 100)
  into
    v_onboarded,
    v_is_banned,
    v_worker_name,
    v_worker_tier,
    v_reliability
  from public.profiles
  where id = v_uid;

  if coalesce(v_is_banned, false) then
    raise exception 'Your account is suspended and cannot respond to standby shifts.';
  end if;

  if not coalesce(v_onboarded, false) then
    raise exception 'Please finish your quick profile setup first.';
  end if;

  select * into v_shift
  from public.shifts
  where id = p_shift_id
    and status = 'open'
    and standby_active = true
    and coalesce(public._parse_shift_end_ts(shift_date, start_time, end_time), v_now + interval '1 minute') > v_now
    and slots_filled < slots_total
  for update;

  if not found then
    raise exception 'This urgent standby slot has already been filled.';
  end if;

  if v_shift.employer_id = v_uid then
    raise exception 'You cannot apply to your own shift.';
  end if;

  -- Must have received an active standby alert for this shift
  select exists (
    select 1 from public.standby_alerts
    where shift_id = p_shift_id
      and worker_id = v_uid
      and status in ('notified', 'responded')
  ) into v_has_alert;

  if not v_has_alert then
    raise exception 'This urgent standby alert is no longer active for your account.';
  end if;

  -- Never overwrite absent/no_show/cancelled/rejected/accepted/completed rows
  select * into v_existing_app
  from public.applications
  where shift_id = p_shift_id and worker_id = v_uid
  for update;

  if found then
    if v_existing_app.status in ('accepted', 'completed') then
      raise exception 'You are already booked on this shift.';
    elsif v_existing_app.status in ('absent', 'no_show', 'rejected', 'cancelled') then
      raise exception 'You are not eligible to rejoin this shift via Standby.';
    end if;
  end if;

  select exists (
    select 1 from public.favorite_crew
    where employer_id = v_shift.employer_id and worker_id = v_uid
  ) into v_is_favorite;

  v_can_instant := (v_worker_tier in ('gold', 'pro') or v_is_favorite);
  v_surge := greatest(coalesce(v_shift.standby_surge_bonus, 0), 0);
  v_bonus_text := case
    when v_surge > 0 then ' (+Rs. ' || to_char(round(v_surge), 'FM999,999,999') || ' Surge Bonus)'
    else ''
  end;

  if v_can_instant then
    insert into public.applications (
      shift_id, worker_id, status, attendance_status, auto_booked,
      booking_source, confirmation_status, confirmed_at,
      is_standby_replacement, surge_bonus_amount, note
    )
    values (
      p_shift_id, v_uid, 'accepted', 'not_started', true,
      'standby_instant', 'confirmed', v_now,
      true, v_surge, 'Urgent Standby Instant Accept'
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
    set status = 'accepted', responded_at = v_now
    where shift_id = p_shift_id and worker_id = v_uid;

    select slots_filled, status into v_slots_filled_now, v_shift_status_now
    from public.shifts where id = p_shift_id;

    perform public._create_notification(
      v_shift.employer_id, p_shift_id, v_app_id, 'standby_filled',
      '⚡ Standby Slot Filled • ' || v_worker_name,
      v_worker_name || ' (' ||
        case when v_is_favorite then 'Favorite Crew' else initcap(v_worker_tier) || ' Tier' end ||
        ' • ' || v_reliability || '% Reliable) instant-accepted your urgent slot' || v_bonus_text || '.'
    );

    perform public._create_notification(
      v_uid, p_shift_id, v_app_id, 'standby_accepted',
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
    insert into public.applications (
      shift_id, worker_id, status, attendance_status, auto_booked,
      booking_source, confirmation_status,
      is_standby_replacement, surge_bonus_amount, note
    )
    values (
      p_shift_id, v_uid, 'pending', 'not_started', false,
      'standby_pending', 'not_required',
      true, v_surge, 'Urgent Standby Response'
    )
    on conflict (shift_id, worker_id) do update
      set status = 'pending',
          booking_source = 'standby_pending',
          is_standby_replacement = true,
          surge_bonus_amount = v_surge,
          updated_at = v_now
    returning id into v_app_id;

    update public.standby_alerts
    set status = 'responded', responded_at = v_now
    where shift_id = p_shift_id and worker_id = v_uid;

    perform public._create_notification(
      v_shift.employer_id, p_shift_id, v_app_id, 'standby_response',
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

-- 7E. worker_respond_shift_invite: Enforce is_banned, onboarding, Colombo date, no penalty overwrite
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
  v_today_lk         date := (now() at time zone 'Asia/Colombo')::date;
  v_invite           public.shift_invites%rowtype;
  v_shift            public.shifts%rowtype;
  v_existing_app     public.applications%rowtype;
  v_onboarded        boolean;
  v_is_banned        boolean;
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

  select
    onboarding_completed,
    coalesce(is_banned, false),
    coalesce(nullif(full_name, ''), 'A worker')
  into v_onboarded, v_is_banned, v_worker_name
  from public.profiles where id = v_uid;

  if not coalesce(p_accept, false) then
    update public.shift_invites
    set status = 'declined', responded_at = v_now
    where id = p_invite_id;

    select * into v_shift from public.shifts where id = v_invite.shift_id;

    perform public._create_notification(
      v_invite.employer_id, v_invite.shift_id, null, 'invite_declined',
      'Invite Declined • ' || coalesce(v_shift.title, 'Shift'),
      v_worker_name || ' declined your private shift invitation.'
    );

    return jsonb_build_object('invite_id', p_invite_id, 'status', 'declined');
  end if;

  if coalesce(v_is_banned, false) then
    raise exception 'Your account is suspended and cannot accept shift invitations.';
  end if;

  if not coalesce(v_onboarded, false) then
    raise exception 'Please finish your quick profile setup first.';
  end if;

  select * into v_shift
  from public.shifts
  where id = v_invite.shift_id
    and status = 'open'
    and shift_date >= v_today_lk
    and coalesce(public._parse_shift_end_ts(shift_date, start_time, end_time), v_now + interval '1 minute') > v_now
    and slots_filled < slots_total
  for update;

  if not found then
    update public.shift_invites
    set status = 'expired', responded_at = v_now
    where id = p_invite_id;
    raise exception 'All slots for this shift are already filled or the shift has ended.';
  end if;

  if v_shift.employer_id = v_uid then
    raise exception 'You cannot apply to your own shift.';
  end if;

  select * into v_existing_app
  from public.applications
  where shift_id = v_shift.id and worker_id = v_uid
  for update;

  if found and v_existing_app.status in ('accepted', 'completed', 'absent', 'no_show', 'rejected', 'cancelled') then
    raise exception 'This shift invitation can no longer be accepted for your existing booking state.';
  end if;

  v_init_confirm := public._initial_confirmation_status(v_shift.shift_date, v_shift.start_time, false);

  insert into public.applications (
    shift_id, worker_id, status, attendance_status, auto_booked,
    booking_source, confirmation_status, confirmed_at, note
  )
  values (
    v_shift.id, v_uid, 'accepted', 'not_started', true,
    'favorite_invite', v_init_confirm,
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
  set status = 'accepted', responded_at = v_now
  where id = p_invite_id;

  select slots_filled, status into v_slots_filled_now, v_shift_status_now
  from public.shifts where id = v_shift.id;

  perform public._create_notification(
    v_shift.employer_id, v_shift.id, v_app_id, 'invite_accepted',
    'Favorite Invite Accepted • ' || v_shift.title,
    v_worker_name || ' accepted your Favorite Crew invitation and confirmed a slot.'
  );

  perform public._create_notification(
    v_uid, v_shift.id, v_app_id, 'application_accepted',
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

-- 7F. employer_accept_applicant: Check shift open, not ended, worker not banned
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
  v_worker_banned boolean := false;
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

  if v_shift.status <> 'open' then
    raise exception 'Cannot accept applicants because this shift is currently %.', v_shift.status;
  end if;

  if coalesce(public._parse_shift_end_ts(v_shift.shift_date, v_shift.start_time, v_shift.end_time) <= v_now, false) then
    raise exception 'This shift has already ended.';
  end if;

  if v_app.status <> 'pending' then
    raise exception 'Only pending applicants can be accepted.';
  end if;

  if v_shift.slots_filled >= v_shift.slots_total then
    raise exception 'All slots for this shift are already filled.';
  end if;

  select coalesce(is_banned, false) into v_worker_banned
  from public.profiles where id = v_app.worker_id;

  if v_worker_banned then
    raise exception 'This worker account is suspended and cannot be accepted.';
  end if;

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

  v_init_confirm := public._initial_confirmation_status(v_shift.shift_date, v_shift.start_time, v_is_standby);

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
    set status = 'accepted', responded_at = v_now
    where shift_id = v_shift.id and worker_id = v_app.worker_id;
  end if;

  select slots_filled, status into v_filled_after, v_status_after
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

  perform public._create_notification(v_app.worker_id, v_shift.id, v_app.id, 'application_accepted', v_title, v_body);

  return jsonb_build_object(
    'application_id', v_app.id,
    'shift_id', v_shift.id,
    'slots_total', v_shift.slots_total,
    'slots_filled', v_filled_after,
    'slots_remaining', greatest(v_shift.slots_total - v_filled_after, 0),
    'shift_status', v_status_after,
    'is_standby_replacement', v_is_standby,
    'surge_bonus_amount', v_surge
  );
end;
$$;

grant execute on function public.employer_accept_applicant(uuid, boolean) to authenticated;

-- 7G. employer_mark_absent: Block marking absent days before shift start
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
  v_shift_start   timestamptz;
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

  if v_shift.status not in ('open', 'filled') then
    raise exception 'Cannot mark absent on a % shift.', v_shift.status;
  end if;

  if v_app.status <> 'accepted' or v_app.attendance_status not in ('not_started', 'check_in_pending') then
    raise exception 'Only booked workers who have not checked in can be marked absent.';
  end if;

  v_shift_start := public._parse_shift_start_ts(v_shift.shift_date, v_shift.start_time);
  if v_shift_start is not null and v_now < v_shift_start then
    raise exception 'You can only mark a worker Absent once the shift start time has passed. Use Remove Worker before shift start.';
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

  select slots_filled, status into v_filled_after, v_status_after
  from public.shifts where id = v_shift.id;

  select count(*) into v_backup_count
  from public.applications
  where shift_id = v_shift.id and status = 'pending';

  perform public.recalculate_worker_trust(
    v_app.worker_id, 'absent', v_app.id, v_shift.id, v_shift.employer_id,
    'Marked Absent (No-Show) on "' || v_shift.title || '"'
  );

  perform public._create_notification(
    v_app.worker_id, v_shift.id, v_app.id, 'marked_absent',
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

-- 7H. employer_cancel_shift: Accept optional reason, expire standby/invites, support pending_approval
drop function if exists public.employer_cancel_shift(uuid);
create or replace function public.employer_cancel_shift(
  p_shift_id uuid,
  p_reason   text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid        uuid := auth.uid();
  v_now        timestamptz := now();
  v_shift      public.shifts%rowtype;
  v_clean_rsn  text := left(trim(coalesce(p_reason, '')), 200);
  v_rec        record;
  v_count      integer := 0;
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
      standby_active = false,
      updated_at = v_now
  where id = p_shift_id;

  update public.standby_alerts
  set status = 'expired', responded_at = coalesce(responded_at, v_now)
  where shift_id = p_shift_id and status in ('notified', 'responded');

  update public.shift_invites
  set status = 'expired', responded_at = coalesce(responded_at, v_now)
  where shift_id = p_shift_id and status = 'pending';

  for v_rec in
    select id, worker_id, status
    from public.applications
    where shift_id = p_shift_id
      and status in ('accepted', 'pending')
      and attendance_status in ('not_started', 'check_in_pending')
    for update
  loop
    update public.applications
    set status = 'cancelled',
        cancelled_by = 'employer',
        cancelled_at = v_now,
        is_late_cancel = false,
        removed_reason = nullif(v_clean_rsn, ''),
        updated_at = v_now
    where id = v_rec.id;

    if v_rec.status = 'accepted' then
      perform public.recalculate_worker_trust(
        v_rec.worker_id, 'employer_cancelled', v_rec.id, v_shift.id, v_shift.employer_id,
        'Employer cancelled "' || v_shift.title || '" — zero penalty'
      );
    end if;

    perform public._create_notification(
      v_rec.worker_id, v_shift.id, v_rec.id, 'shift_cancelled',
      'Shift Cancelled • ' || v_shift.title,
      'The employer cancelled this shift' ||
        case when v_clean_rsn <> '' then ' (' || v_clean_rsn || ')' else '' end ||
        '. Your Reliability Score and Streak were NOT penalized.'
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

grant execute on function public.employer_cancel_shift(uuid, text) to authenticated;

-- 7I. worker_confirm_attendance & worker_mark_on_my_way: Idempotent (never downgrade on_my_way)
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

  -- Idempotent: never downgrade on_my_way back to confirmed or spam notifications
  if v_app.confirmation_status in ('confirmed', 'on_my_way') then
    return jsonb_build_object(
      'application_id', v_app.id,
      'confirmation_status', v_app.confirmation_status,
      'confirmed_at', coalesce(v_app.confirmed_at, v_now)
    );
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
    v_shift.employer_id, v_shift.id, v_app.id, 'attendance_confirmed',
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

  if v_app.confirmation_status = 'on_my_way' then
    return jsonb_build_object(
      'application_id', v_app.id,
      'confirmation_status', 'on_my_way',
      'on_my_way_at', coalesce(v_app.on_my_way_at, v_now)
    );
  end if;

  if v_app.confirmation_status <> 'confirmed' then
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
    v_shift.employer_id, v_shift.id, v_app.id, 'worker_en_route',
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

-- 7J. worker_request_check_in & worker_cancel_booking: Guard shift status & time windows
create or replace function public.worker_request_check_in(
  p_application_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid         uuid := auth.uid();
  v_app         public.applications%rowtype;
  v_shift       public.shifts%rowtype;
  v_shift_start timestamptz;
  v_shift_end   timestamptz;
  v_worker_name text;
  v_now         timestamptz := now();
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
    raise exception 'Only the assigned worker can check in.';
  end if;

  if v_app.status <> 'accepted' then
    raise exception 'Only accepted/booked workers can check in.';
  end if;

  if v_app.attendance_status <> 'not_started' then
    raise exception 'Check-in has already been requested or confirmed.';
  end if;

  select * into v_shift from public.shifts where id = v_app.shift_id;
  if v_shift.status not in ('open', 'filled') then
    raise exception 'Cannot check in because this shift is %.', v_shift.status;
  end if;

  v_shift_start := public._parse_shift_start_ts(v_shift.shift_date, v_shift.start_time);
  v_shift_end   := public._parse_shift_end_ts(v_shift.shift_date, v_shift.start_time, v_shift.end_time);

  if v_shift_start is not null and v_now < (v_shift_start - interval '2 hours') then
    raise exception 'Check-in opens shortly before the shift starts.';
  end if;

  if v_shift_end is not null and v_now > (v_shift_end + interval '2 hours') then
    raise exception 'This shift has already ended.';
  end if;

  select coalesce(nullif(full_name, ''), 'Worker') into v_worker_name
  from public.profiles where id = v_uid;

  update public.applications
  set attendance_status = 'check_in_pending',
      check_in_at = v_now,
      check_in_source = 'worker',
      updated_at = v_now
  where id = p_application_id;

  perform public._create_notification(
    v_shift.employer_id, v_shift.id, v_app.id, 'check_in_requested',
    'Check-in Request • ' || v_worker_name,
    v_worker_name || ' tapped Check In for "' || v_shift.title || '". Tap to confirm arrival.'
  );

  return jsonb_build_object(
    'application_id', v_app.id,
    'attendance_status', 'check_in_pending',
    'check_in_at', v_now
  );
end;
$$;

grant execute on function public.worker_request_check_in(uuid) to authenticated;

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
  v_shift_end     timestamptz;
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

  select * into v_shift
  from public.shifts
  where id = v_app.shift_id
  for update;

  select coalesce(nullif(full_name, ''), 'Worker') into v_worker_name
  from public.profiles where id = v_uid;

  -- Case 1: Withdrawing a PENDING application -> always zero penalty
  if v_app.status = 'pending' then
    update public.applications
    set status = 'withdrawn',
        cancelled_by = 'worker',
        cancelled_at = v_now,
        is_late_cancel = false,
        updated_at = v_now
    where id = p_application_id;

    select slots_filled, status into v_filled_after, v_status_after
    from public.shifts where id = v_shift.id;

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

  if v_app.status <> 'accepted' or v_app.attendance_status <> 'not_started' then
    raise exception 'Only pending applications or upcoming bookings before check-in can be cancelled.';
  end if;

  if v_shift.status not in ('open', 'filled') then
    raise exception 'Cannot cancel booking because this shift is already %.', v_shift.status;
  end if;

  v_shift_end := public._parse_shift_end_ts(v_shift.shift_date, v_shift.start_time, v_shift.end_time);
  if v_shift_end is not null and v_now >= v_shift_end then
    raise exception 'Cannot cancel after the shift has already ended.';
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

  select slots_filled, status into v_filled_after, v_status_after
  from public.shifts where id = v_shift.id;

  if v_is_late then
    perform public.recalculate_worker_trust(
      v_uid, 'late_cancel', v_app.id, v_shift.id, v_shift.employer_id,
      'Late cancellation (< 12h before "' || v_shift.title || '")'
    );
  else
    perform public.recalculate_worker_trust(
      v_uid, 'early_cancel_free', v_app.id, v_shift.id, v_shift.employer_id,
      'Cancelled 12h+ before "' || v_shift.title || '" — zero penalty'
    );
  end if;

  perform public._create_notification(
    v_shift.employer_id, v_shift.id, v_app.id, 'worker_cancelled',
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

-- 7K. process_shift_lifecycle_jobs: Never penalize unprompted workers at T-2h
create or replace function public.process_shift_lifecycle_jobs()
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_now                timestamptz := now();
  v_today_lk           date := (now() at time zone 'Asia/Colombo')::date;
  v_published_count    integer := 0;
  v_t3h_prompted       integer := 0;
  v_t2h_flagged        integer := 0;
  v_t2h_auto_released  integer := 0;
  v_rec                record;
begin
  -- JOB A: Publish Favorites-First shifts whose priority window has expired
  update public.shifts
  set visibility_mode = 'public',
      public_release_at = null,
      updated_at = v_now
  where status = 'open'
    and visibility_mode = 'favorites_first'
    and public_release_at is not null
    and public_release_at <= v_now;
  get diagnostics v_published_count = row_count;

  -- JOB B: T-3h Mandatory "Confirm Attendance" Prompt
  for v_rec in
    select
      a.id as app_id,
      a.worker_id,
      s.id as shift_id,
      s.title as shift_title,
      s.venue_name,
      s.start_time
    from public.applications a
    join public.shifts s on s.id = a.shift_id
    where a.status = 'accepted'
      and a.attendance_status = 'not_started'
      and a.confirmation_status = 'not_required'
      and a.confirmation_prompted_at is null
      and s.status in ('open', 'filled')
      and s.shift_date between (v_today_lk - 1) and (v_today_lk + 1)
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
      v_rec.worker_id, v_rec.shift_id, v_rec.app_id, 'confirm_attendance_t3h',
      'Confirm Attendance • Starts in 3 Hours',
      'Confirm your attendance for "' || v_rec.shift_title || '" at ' || v_rec.venue_name || ' (' || v_rec.start_time || '). Please confirm within 1 hour.'
    );

    v_t3h_prompted := v_t3h_prompted + 1;
  end loop;

  -- JOB C: T-2h Unconfirmed Deadline (Only auto-release with penalty if T-3h prompt was actually sent)
  for v_rec in
    select
      a.id as app_id,
      a.worker_id,
      a.confirmation_prompted_at,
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
      and s.shift_date between (v_today_lk - 1) and (v_today_lk + 1)
      and public._parse_shift_start_ts(s.shift_date, s.start_time) is not null
      and public._parse_shift_start_ts(s.shift_date, s.start_time) <= (v_now + interval '2 hours')
      and public._parse_shift_start_ts(s.shift_date, s.start_time) > v_now
    for update of a skip locked
  loop
    if coalesce(v_rec.auto_release_unconfirmed, false) and v_rec.confirmation_prompted_at is not null then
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
        v_rec.worker_id, 'unconfirmed_release', v_rec.app_id, v_rec.shift_id, v_rec.employer_id,
        'Auto-released after missing T-2h attendance confirmation for "' || v_rec.shift_title || '"'
      );

      perform public._create_notification(
        v_rec.worker_id, v_rec.shift_id, v_rec.app_id, 'released_unconfirmed',
        'Booking Auto-Released • Unconfirmed',
        'Your booking for "' || v_rec.shift_title || '" was auto-released at T-2h because attendance was not confirmed.'
      );

      perform public._create_notification(
        v_rec.employer_id, v_rec.shift_id, v_rec.app_id, 'auto_released_standby',
        'Auto-Released Unconfirmed Worker • Standby Active',
        v_rec.worker_name || ' did not confirm by T-2h for "' || v_rec.shift_title || '". +1 slot reopened and Standby alerts were sent.'
      );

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
      update public.applications
      set confirmation_status = 'unconfirmed_risk',
          unconfirmed_alerted_at = v_now,
          updated_at = v_now
      where id = v_rec.app_id;

      perform public._create_notification(
        v_rec.employer_id, v_rec.shift_id, v_rec.app_id, 'unconfirmed_no_show_risk',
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

revoke all on function public.process_shift_lifecycle_jobs() from public, anon, authenticated;
grant execute on function public.process_shift_lifecycle_jobs() to service_role;

-- ----------------------------------------------------------------------------
-- 8. FIX PAYOUT, DISPUTE, TIME-EDIT & VOICE CLEANUP FUNCTIONS
-- ----------------------------------------------------------------------------

-- 8A. _stamp_payment_confirmed: Only stamp on worker-confirmed Cash receipt dismissal
create or replace function public._stamp_payment_confirmed()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
begin
  if new.payment_method = 'cash'
     and old.cash_receipt_dismissed_at is null
     and new.cash_receipt_dismissed_at is not null
     and new.payment_status = 'paid'
     and new.payment_confirmed_at is null
     and auth.uid() = new.worker_id
  then
    new.payment_confirmed_at := now();
  end if;
  return new;
end;
$$;

-- 8B. employer_mark_earnings_paid: Only set cash_receipt_dismissed_at for Cash
create or replace function public.employer_mark_earnings_paid(
  p_earning_ids    uuid[],
  p_payment_method text,
  p_payment_note   text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid           uuid := auth.uid();
  v_now           timestamptz := now();
  v_clean_method  text := lower(trim(coalesce(p_payment_method, '')));
  v_clean_note    text := left(trim(coalesce(p_payment_note, '')), 240);
  v_method_label  text;
  v_rec           record;
  v_count         integer := 0;
  v_resolved_cnt  integer := 0;
  v_total_amount  numeric(12,2) := 0;
  v_was_issue     boolean;
begin
  if v_uid is null then
    raise exception 'Authentication required.';
  end if;

  if p_earning_ids is null or cardinality(p_earning_ids) = 0 then
    raise exception 'Select at least one pending payout to mark as paid.';
  end if;

  if v_clean_method not in ('cash', 'bank_transfer') then
    raise exception 'Payment method must be Cash or Bank Transfer.';
  end if;

  if v_clean_method = 'bank_transfer' and char_length(v_clean_note) < 3 then
    raise exception 'Please enter a Bank Transfer reference or note (at least 3 characters).';
  end if;

  v_method_label := case when v_clean_method = 'cash' then 'Cash' else 'Bank Transfer' end;

  for v_rec in
    select e.*, s.title as shift_title
    from public.shift_earnings e
    join public.shifts s on s.id = e.shift_id
    where e.id = any(p_earning_ids)
    for update of e
  loop
    if v_rec.employer_id <> v_uid and not public.is_admin() then
      raise exception 'Only the shift employer can mark payouts as paid.';
    end if;

    if v_rec.payment_status not in ('pending', 'issue_reported') then
      continue;
    end if;

    v_was_issue := (v_rec.payment_status = 'issue_reported');

    update public.shift_earnings
    set payment_status = 'paid',
        payment_method = v_clean_method,
        payment_note = case
          when v_clean_note <> '' then v_clean_note
          else payment_note
        end,
        paid_at = v_now,
        paid_by = v_uid,
        cash_receipt_dismissed_at = case
          when v_was_issue and v_clean_method = 'cash' then coalesce(cash_receipt_dismissed_at, v_now)
          else null
        end,
        issue_resolved_at = case when v_was_issue then v_now else issue_resolved_at end,
        issue_resolution_note = case
          when v_was_issue then v_clean_note
          else issue_resolution_note
        end,
        updated_at = v_now
    where id = v_rec.id;

    if v_was_issue then
      v_resolved_cnt := v_resolved_cnt + 1;
      perform public._create_notification(
        v_rec.worker_id, v_rec.shift_id, v_rec.application_id, 'payment_issue_resolved',
        'Payment Issue Resolved • Rs. ' || to_char(round(v_rec.calculated_amount), 'FM999,999,999'),
        'Employer resolved your payment issue for "' || v_rec.shift_title || '" (' || v_method_label || ')' ||
          case when v_clean_note <> '' then ': ' || v_clean_note else '.' end
      );
    else
      perform public._create_notification(
        v_rec.worker_id, v_rec.shift_id, v_rec.application_id, 'payment_received',
        'Payment Received • Rs. ' || to_char(round(v_rec.calculated_amount), 'FM999,999,999'),
        'Your shift "' || v_rec.shift_title || '" was marked Paid via ' || v_method_label || '.'
      );
    end if;

    v_count := v_count + 1;
    v_total_amount := v_total_amount + v_rec.calculated_amount;
  end loop;

  if v_count = 0 then
    raise exception 'No pending or issue-reported payouts were eligible to mark as paid.';
  end if;

  return jsonb_build_object(
    'paid_count', v_count,
    'resolved_count', v_resolved_cnt,
    'payment_method', v_clean_method,
    'total_amount', v_total_amount
  );
end;
$$;

grant execute on function public.employer_mark_earnings_paid(uuid[], text, text) to authenticated;

-- 8C. worker_confirm_payment_received & worker_report_payment_issue alignment
create or replace function public.worker_confirm_payment_received(p_application_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid uuid := auth.uid();
  v_now timestamptz := now();
  v_row public.shift_earnings%rowtype;
begin
  if v_uid is null then
    raise exception 'Authentication required.';
  end if;

  select * into v_row
  from public.shift_earnings
  where application_id = p_application_id
  for update;

  if not found or v_row.worker_id <> v_uid then
    raise exception 'Earning record not found.';
  end if;

  if v_row.payment_status <> 'paid' then
    raise exception 'This shift has not been marked as paid yet.';
  end if;

  update public.shift_earnings
  set payment_confirmed_at = coalesce(payment_confirmed_at, v_now),
      cash_receipt_dismissed_at = case
        when payment_method = 'cash' then coalesce(cash_receipt_dismissed_at, v_now)
        else cash_receipt_dismissed_at
      end,
      updated_at = v_now
  where id = v_row.id;

  return jsonb_build_object('status', 'confirmed');
end;
$$;

grant execute on function public.worker_confirm_payment_received(uuid) to authenticated;

create or replace function public.worker_report_payment_issue(
  p_earning_id uuid,
  p_reason     text,
  p_note       text
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid          uuid := auth.uid();
  v_now          timestamptz := now();
  v_clean_reason text := left(trim(coalesce(p_reason, '')), 120);
  v_clean_note   text := left(trim(coalesce(p_note, '')), 500);
  v_earning      public.shift_earnings%rowtype;
  v_shift_title  text;
  v_worker_name  text;
begin
  if v_uid is null then
    raise exception 'Authentication required.';
  end if;

  if v_clean_reason = '' then
    raise exception 'Please select a reason for the payment issue.';
  end if;

  if char_length(v_clean_note) < 5 then
    raise exception 'Please write a short note explaining the issue (at least 5 characters).';
  end if;

  select * into v_earning
  from public.shift_earnings
  where id = p_earning_id
  for update;

  if not found then
    raise exception 'Earning record not found.';
  end if;

  if v_earning.worker_id <> v_uid then
    raise exception 'You can only report an issue on your own shift earning.';
  end if;

  if v_earning.issue_reported_at is not null then
    raise exception 'An issue has already been reported for this shift booking.';
  end if;

  if v_earning.payment_confirmed_at is not null then
    raise exception 'You have already confirmed receipt of this payment.';
  end if;

  if v_earning.payment_status <> 'paid' then
    raise exception 'Only shifts marked as Paid can have a payment issue reported.';
  end if;

  if v_earning.payment_method = 'cash' then
    if v_earning.cash_receipt_dismissed_at is not null then
      raise exception 'This Cash payment was already finalized when the receipt window was closed.';
    end if;
  elsif v_earning.payment_method = 'bank_transfer' then
    if v_earning.paid_at is null or v_now > (v_earning.paid_at + interval '48 hours') then
      raise exception 'The 48-hour window to report an issue for this Bank Transfer has expired.';
    end if;
  else
    raise exception 'Unsupported payment method for issue reporting.';
  end if;

  update public.shift_earnings
  set payment_status = 'issue_reported',
      issue_reason = v_clean_reason,
      issue_note = v_clean_note,
      issue_reported_at = v_now,
      cash_receipt_dismissed_at = case
        when payment_method = 'cash' then coalesce(cash_receipt_dismissed_at, v_now)
        else cash_receipt_dismissed_at
      end,
      updated_at = v_now
  where id = p_earning_id;

  select title into v_shift_title from public.shifts where id = v_earning.shift_id;
  select coalesce(nullif(full_name, ''), 'Worker') into v_worker_name
  from public.profiles where id = v_uid;

  perform public._create_notification(
    v_earning.employer_id, v_earning.shift_id, v_earning.application_id,
    'payment_issue_reported',
    'Payment Issue Reported • ' || v_worker_name,
    v_worker_name || ' reported "' || v_clean_reason || '" for "' || coalesce(v_shift_title, 'Shift') || '": ' || left(v_clean_note, 110)
  );

  return jsonb_build_object(
    'earning_id', p_earning_id,
    'payment_status', 'issue_reported',
    'issue_reported_at', v_now
  );
end;
$$;

grant execute on function public.worker_report_payment_issue(uuid, text, text) to authenticated;

-- 8D. _log_application_time_edit: Don't log employer rejections (setting time to NULL)
create or replace function public._log_application_time_edit()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid  uuid := auth.uid();
  v_role text;
begin
  if (old.check_in_at is not distinct from new.check_in_at)
     and (old.check_out_at is not distinct from new.check_out_at) then
    return new;
  end if;

  if v_uid is not null and v_uid = new.worker_id then
    return new;
  end if;

  if v_uid is null then
    return new;
  end if;

  -- Reversions (Not Yet Here / Still Working) clear timestamps to NULL; do not treat as manual employer entry
  if (old.check_in_at is distinct from new.check_in_at and new.check_in_at is null
      and old.check_out_at is not distinct from new.check_out_at)
     or (old.check_out_at is distinct from new.check_out_at and new.check_out_at is null
      and old.check_in_at is not distinct from new.check_in_at)
  then
    return new;
  end if;

  v_role := case when public.is_admin() then 'admin' else 'employer' end;

  insert into public.shift_time_edits (
    application_id, shift_id, worker_id, edited_by, edited_by_role,
    old_check_in_at, new_check_in_at, old_check_out_at, new_check_out_at
  )
  values (
    new.id, new.shift_id, new.worker_id, v_uid, v_role,
    old.check_in_at, new.check_in_at, old.check_out_at, new.check_out_at
  );

  return new;
end;
$$;

-- 8E. _flag_unusual_shift_earning: Only re-evaluate on INSERT or worked_minutes change
create or replace function public._flag_unusual_shift_earning()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_sched_mins integer;
begin
  if tg_op = 'UPDATE' and new.worked_minutes is not distinct from old.worked_minutes then
    return new;
  end if;

  select round(coalesce(s.duration_hours, 0) * 60)::integer
    into v_sched_mins
  from public.shifts s
  where s.id = new.shift_id;

  if v_sched_mins is not null
     and v_sched_mins >= 120
     and new.worked_minutes is not null
     and new.worked_minutes < floor(v_sched_mins * 0.5)
  then
    new.needs_review := true;
    new.review_reason := coalesce(
      new.review_reason,
      format('Short shift (%s min vs %s min scheduled)', new.worked_minutes, v_sched_mins)
    );
  end if;

  return new;
end;
$$;

-- 8F. get_expired_voice_notes: Protect time & absence disputes + include cancelled bookings in Rule 3
create or replace function public.get_expired_voice_notes(
  p_limit integer default 100
)
returns table (
  message_id     uuid,
  audio_path     text,
  cleanup_reason text
)
language sql
stable
security definer
set search_path = public, extensions
as $$
  select
    m.id as message_id,
    m.audio_path,
    case
      when e.payment_status = 'paid'
        and e.payment_method = 'cash'
        and e.cash_receipt_dismissed_at is not null
        then 'cash_receipt_confirmed'
      when e.payment_status = 'paid'
        and e.payment_method = 'bank_transfer'
        and (
          (e.paid_at is not null and now() > (e.paid_at + interval '48 hours'))
          or e.issue_resolved_at is not null
        )
        then 'bank_transfer_window_closed'
      when s.status = 'cancelled'
        or a.status in ('rejected', 'withdrawn', 'no_show', 'absent', 'cancelled')
        then 'cancelled_or_unbooked_7d'
      else 'abandoned_after_shift_end_14d'
    end as cleanup_reason
  from public.shift_messages m
  join public.applications a on a.id = m.application_id
  join public.shifts s on s.id = m.shift_id
  left join public.shift_earnings e on e.application_id = m.application_id
  where m.message_type = 'voice'
    and m.audio_deleted_at is null
    and m.audio_path is not null
    -- STRICT DISPUTE PROTECTION: payment, hourly-time, and absence disputes
    and coalesce(e.payment_status, '') <> 'issue_reported'
    and coalesce(e.time_confirmation_status, '') <> 'disputed'
    and a.absence_disputed_at is null
    and (
      (
        e.payment_status = 'paid'
        and e.payment_method = 'cash'
        and e.cash_receipt_dismissed_at is not null
      )
      or (
        e.payment_status = 'paid'
        and e.payment_method = 'bank_transfer'
        and (
          (e.paid_at is not null and now() > (e.paid_at + interval '48 hours'))
          or e.issue_resolved_at is not null
        )
      )
      or (
        (s.status = 'cancelled' or a.status in ('rejected', 'withdrawn', 'no_show', 'absent', 'cancelled'))
        and m.created_at < now() - interval '7 days'
      )
      or (
        e.id is null
        and coalesce(
          public._parse_shift_end_ts(s.shift_date, s.start_time, s.end_time),
          ((s.shift_date + interval '1 day') at time zone 'Asia/Colombo')
        ) < now() - interval '14 days'
      )
    )
  order by m.created_at asc
  limit greatest(1, least(coalesce(p_limit, 100), 500));
$$;

revoke all on function public.get_expired_voice_notes(integer) from public, anon, authenticated;
grant execute on function public.get_expired_voice_notes(integer) to service_role;

-- ----------------------------------------------------------------------------
-- 9. UPDATE READ RPCs (Colombo date, ended filter, anon phone mask, missing fields)
-- ----------------------------------------------------------------------------

-- 9A. discover_shifts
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
    case when auth.uid() is not null then coalesce(nullif(e.whatsapp, ''), e.phone) else null end as employer_whatsapp,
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
    and s.shift_date >= (now() at time zone 'Asia/Colombo')::date
    and coalesce(public._parse_shift_end_ts(s.shift_date, s.start_time, s.end_time), now() + interval '1 minute') > now()
    and s.slots_filled < s.slots_total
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

-- 9B. get_shift_public: Mask employer_whatsapp for anonymous guests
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
    'employer_whatsapp', case when auth.uid() is not null then coalesce(nullif(e.whatsapp, ''), e.phone) else null end,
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

-- 9C. get_my_shift_invites & get_my_standby_alerts: Asia/Colombo date + ended filter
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
      si.id, si.shift_id, si.employer_id, si.worker_id, si.status, si.created_at, si.responded_at,
      jsonb_build_object(
        'id', s.id, 'employer_id', s.employer_id,
        'employer_name', coalesce(nullif(e.business_name, ''), nullif(e.full_name, ''), 'EarnZI Partner'),
        'employer_verified', coalesce(e.is_verified, false),
        'title', s.title, 'category', s.category, 'work_mode', s.work_mode,
        'booking_mode', coalesce(s.booking_mode, 'manual'),
        'visibility_mode', coalesce(s.visibility_mode, 'public'),
        'public_release_at', s.public_release_at,
        'venue_name', s.venue_name, 'city', s.city, 'address', s.address, 'lat', s.lat, 'lng', s.lng,
        'shift_date', s.shift_date, 'start_time', s.start_time, 'end_time', s.end_time,
        'duration_hours', s.duration_hours, 'pay_rate_type', s.pay_rate_type,
        'pay_amount', s.pay_amount, 'hourly_rate', s.hourly_rate,
        'slots_total', s.slots_total, 'slots_filled', s.slots_filled,
        'meals_included', s.meals_included, 'transport_allowance', s.transport_allowance,
        'instant_payout', s.instant_payout, 'is_urgent', s.is_urgent,
        'description', s.description, 'requirements', s.requirements, 'status', s.status,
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
      and s.shift_date >= (now() at time zone 'Asia/Colombo')::date
      and coalesce(public._parse_shift_end_ts(s.shift_date, s.start_time, s.end_time), now() + interval '1 minute') > now()
      and s.slots_filled < s.slots_total
  ) t;
$$;

grant execute on function public.get_my_shift_invites() to authenticated;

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
      sa.id, sa.shift_id, sa.worker_id, sa.distance_km,
      coalesce(sa.surge_bonus_amount, s.standby_surge_bonus, 0) as surge_bonus_amount,
      sa.status, sa.created_at, sa.responded_at,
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
        'id', s.id, 'employer_id', s.employer_id,
        'employer_name', coalesce(nullif(e.business_name, ''), nullif(e.full_name, ''), 'EarnZI Partner'),
        'employer_verified', coalesce(e.is_verified, false),
        'title', s.title, 'category', s.category, 'work_mode', s.work_mode,
        'booking_mode', coalesce(s.booking_mode, 'manual'),
        'visibility_mode', coalesce(s.visibility_mode, 'public'),
        'standby_active', coalesce(s.standby_active, false),
        'standby_surge_bonus', coalesce(s.standby_surge_bonus, 0),
        'venue_name', s.venue_name, 'city', s.city, 'address', s.address, 'lat', s.lat, 'lng', s.lng,
        'shift_date', s.shift_date, 'start_time', s.start_time, 'end_time', s.end_time,
        'duration_hours', s.duration_hours, 'pay_rate_type', s.pay_rate_type,
        'pay_amount', s.pay_amount, 'hourly_rate', s.hourly_rate,
        'slots_total', s.slots_total, 'slots_filled', s.slots_filled,
        'meals_included', s.meals_included, 'transport_allowance', s.transport_allowance,
        'instant_payout', s.instant_payout, 'is_urgent', s.is_urgent,
        'description', s.description, 'requirements', s.requirements, 'status', s.status,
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
      and s.shift_date >= (now() at time zone 'Asia/Colombo')::date
      and coalesce(public._parse_shift_end_ts(s.shift_date, s.start_time, s.end_time), now() + interval '1 minute') > now()
  ) t;
$$;

grant execute on function public.get_my_standby_alerts() to authenticated;

-- 9D. get_favorite_crew_public: Include is_favorite = true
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
  is_favorite          boolean,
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
    p.id, p.full_name, p.avatar_url, p.city,
    coalesce(p.skills, '{}') as skills,
    coalesce(p.languages, '{}') as languages,
    coalesce(p.has_bike, false) as has_bike,
    coalesce(p.has_license, false) as has_license,
    coalesce(p.availability, '{}') as availability,
    coalesce(p.is_uni_student, false) as is_uni_student,
    p.university_name,
    coalesce(p.is_verified, false) as is_verified,
    true as is_favorite,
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
      where s.employer_id = auth.uid() and a.worker_id = p.id and a.status = 'completed'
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
    where s.employer_id = auth.uid() and a.worker_id = p.id
    order by a.applied_at desc
    limit 1
  ) last_app on true
  where fc.employer_id = auth.uid()
  order by
    case coalesce(p.worker_tier, 'bronze')
      when 'pro' then 1 when 'gold' then 2 when 'silver' then 3 else 4
    end asc,
    fc.created_at desc;
$$;

grant execute on function public.get_favorite_crew_public() to authenticated;

-- 9E. get_shift_applicants_public: Include absence_dispute_*, pay_rate_type, needs_review, review_reason, payment_confirmed_at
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
  absence_dispute_note       text,
  absence_disputed_at        timestamptz,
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
  earning_pay_rate_type      text,
  earning_surge_bonus        numeric,
  calculated_amount          numeric,
  payment_status             text,
  payment_method             text,
  payment_note               text,
  paid_at                    timestamptz,
  payment_confirmed_at       timestamptz,
  cash_receipt_dismissed_at  timestamptz,
  needs_review               boolean,
  review_reason              text,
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
    a.id as application_id, a.shift_id, a.worker_id, a.status, a.attendance_status,
    coalesce(a.auto_booked, false) as auto_booked,
    coalesce(a.booking_source, 'public') as booking_source,
    coalesce(a.confirmation_status, 'not_required') as confirmation_status,
    a.confirmation_prompted_at, a.confirmed_at, a.on_my_way_at, a.unconfirmed_alerted_at,
    coalesce(a.is_standby_replacement, false) as is_standby_replacement,
    coalesce(a.surge_bonus_amount, 0) as surge_bonus_amount,
    a.arrival_status, a.cancelled_by, coalesce(a.is_late_cancel, false) as is_late_cancel,
    a.check_in_at, a.check_out_at, a.check_in_source, a.check_out_source,
    a.check_in_confirmed_at, a.check_out_confirmed_at, a.worked_minutes,
    a.absent_marked_at, a.absence_dispute_note, a.absence_disputed_at,
    a.note, a.applied_at,
    p.full_name, p.avatar_url, p.city,
    coalesce(p.skills, '{}') as skills, coalesce(p.languages, '{}') as languages,
    coalesce(p.has_bike, false) as has_bike, coalesce(p.has_license, false) as has_license,
    coalesce(p.availability, '{}') as availability,
    coalesce(p.is_uni_student, false) as is_uni_student, p.university_name,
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
    coalesce(e.pay_rate_type, s.pay_rate_type, 'fixed') as earning_pay_rate_type,
    coalesce(e.surge_bonus_amount, 0) as earning_surge_bonus,
    e.calculated_amount, e.payment_status, e.payment_method, e.payment_note,
    e.paid_at, e.payment_confirmed_at, e.cash_receipt_dismissed_at,
    coalesce(e.needs_review, false) as needs_review, e.review_reason,
    e.issue_reason, e.issue_note, e.issue_reported_at, e.issue_resolved_at, e.issue_resolution_note
  from public.applications a
  join public.shifts s on s.id = a.shift_id
  join public.profiles p on p.id = a.worker_id
  left join public.shift_earnings e on e.application_id = a.id
  where a.shift_id = p_shift_id
    and (s.employer_id = auth.uid() or public.is_admin())
  order by
    case when a.status = 'pending' and a.booking_source = 'standby_pending' then 0 else 1 end asc,
    case coalesce(p.worker_tier, 'bronze') when 'pro' then 1 when 'gold' then 2 else 3 end asc,
    a.applied_at asc;
$$;

grant execute on function public.get_shift_applicants_public(uuid) to authenticated;

-- 9F. get_my_applications_with_shift: Include absence_dispute_*, needs_review, review_reason, payment_confirmed_at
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
      a.id, a.shift_id, a.worker_id, a.status, a.attendance_status,
      coalesce(a.auto_booked, false) as auto_booked,
      coalesce(a.booking_source, 'public') as booking_source,
      coalesce(a.confirmation_status, 'not_required') as confirmation_status,
      a.confirmation_prompted_at, a.confirmed_at, a.on_my_way_at, a.unconfirmed_alerted_at,
      coalesce(a.is_standby_replacement, false) as is_standby_replacement,
      coalesce(a.surge_bonus_amount, 0) as surge_bonus_amount,
      a.arrival_status, a.cancelled_by, a.cancelled_at,
      coalesce(a.is_late_cancel, false) as is_late_cancel,
      a.check_in_at, a.check_out_at, a.check_in_source, a.check_out_source,
      a.check_in_confirmed_at, a.check_out_confirmed_at, a.worked_minutes,
      a.absent_marked_at, a.absence_dispute_note, a.absence_disputed_at,
      a.note, a.applied_at,
      jsonb_build_object(
        'id', s.id, 'employer_id', s.employer_id,
        'employer_name', coalesce(nullif(e.business_name, ''), nullif(e.full_name, ''), 'EarnZI Partner'),
        'employer_whatsapp', coalesce(nullif(e.whatsapp, ''), e.phone),
        'employer_verified', coalesce(e.is_verified, false),
        'title', s.title, 'category', s.category, 'work_mode', s.work_mode,
        'booking_mode', coalesce(s.booking_mode, 'manual'),
        'visibility_mode', coalesce(s.visibility_mode, 'public'),
        'public_release_at', s.public_release_at,
        'auto_release_unconfirmed', coalesce(s.auto_release_unconfirmed, false),
        'standby_active', coalesce(s.standby_active, false),
        'standby_surge_bonus', coalesce(s.standby_surge_bonus, 0),
        'venue_name', s.venue_name, 'city', s.city, 'address', s.address,
        'map_url', s.map_url, 'lat', s.lat, 'lng', s.lng,
        'shift_date', s.shift_date, 'start_time', s.start_time, 'end_time', s.end_time,
        'duration_hours', s.duration_hours, 'pay_rate_type', s.pay_rate_type,
        'pay_amount', s.pay_amount, 'hourly_rate', s.hourly_rate,
        'slots_total', s.slots_total, 'slots_filled', s.slots_filled,
        'meals_included', s.meals_included, 'transport_allowance', s.transport_allowance,
        'instant_payout', s.instant_payout, 'is_urgent', s.is_urgent,
        'description', s.description, 'requirements', s.requirements, 'status', s.status
      ) as shift,
      case
        when se.id is not null then jsonb_build_object(
          'id', se.id, 'application_id', se.application_id, 'shift_id', se.shift_id,
          'worker_id', se.worker_id, 'employer_id', se.employer_id,
          'pay_rate_type', se.pay_rate_type, 'worked_minutes', se.worked_minutes,
          'surge_bonus_amount', coalesce(se.surge_bonus_amount, 0),
          'calculated_amount', se.calculated_amount,
          'payment_status', se.payment_status, 'payment_method', se.payment_method,
          'payment_note', se.payment_note, 'paid_at', se.paid_at,
          'payment_confirmed_at', se.payment_confirmed_at,
          'cash_receipt_dismissed_at', se.cash_receipt_dismissed_at,
          'needs_review', coalesce(se.needs_review, false),
          'review_reason', se.review_reason,
          'issue_reason', se.issue_reason, 'issue_note', se.issue_note,
          'issue_reported_at', se.issue_reported_at,
          'issue_resolved_at', se.issue_resolved_at,
          'issue_resolution_note', se.issue_resolution_note,
          'created_at', se.created_at,
          'shift_title', s.title, 'shift_venue', s.venue_name,
          'shift_date', s.shift_date, 'shift_category', s.category,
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

-- 9G. get_my_earnings: Include payment_confirmed_at, needs_review, review_reason & restore paid_at sort
create or replace function public.get_my_earnings()
returns jsonb
language sql
stable
security definer
set search_path = public, extensions
as $$
  select coalesce(jsonb_agg(row_to_json(t) order by coalesce(t.paid_at, t.created_at) desc), '[]'::jsonb)
  from (
    select
      se.id, se.application_id, se.shift_id, se.worker_id, se.employer_id,
      se.pay_rate_type, se.worked_minutes,
      coalesce(se.surge_bonus_amount, 0) as surge_bonus_amount,
      se.calculated_amount, se.payment_status, se.payment_method, se.payment_note,
      se.paid_at, se.payment_confirmed_at, se.cash_receipt_dismissed_at,
      coalesce(se.needs_review, false) as needs_review, se.review_reason,
      se.issue_reason, se.issue_note, se.issue_reported_at,
      se.issue_resolved_at, se.issue_resolution_note, se.created_at,
      s.title as shift_title, s.venue_name as shift_venue,
      s.shift_date, s.category as shift_category,
      coalesce(nullif(e.business_name, ''), nullif(e.full_name, ''), 'EarnZI Partner') as employer_name,
      a.check_in_at, a.check_out_at
    from public.shift_earnings se
    join public.shifts s on s.id = se.shift_id
    left join public.applications a on a.id = se.application_id
    left join public.profiles e on e.id = se.employer_id
    where se.worker_id = auth.uid()
  ) t;
$$;

grant execute on function public.get_my_earnings() to authenticated;

-- 9H. Single-round-trip chat context lookup (replaces Employer N+1 RPC storm on push tap)
create or replace function public.get_chat_context(p_application_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = public, extensions
as $$
  select jsonb_build_object(
    'shift_id', s.id,
    'application_id', a.id,
    'peer_id', case when auth.uid() = a.worker_id then s.employer_id else a.worker_id end,
    'peer_name', case
      when auth.uid() = a.worker_id then coalesce(nullif(e.business_name, ''), nullif(e.full_name, ''), 'Employer')
      else coalesce(nullif(w.full_name, ''), 'Worker')
    end,
    'shift_title', s.title
  )
  from public.applications a
  join public.shifts s on s.id = a.shift_id
  left join public.profiles e on e.id = s.employer_id
  left join public.profiles w on w.id = a.worker_id
  where a.id = p_application_id
    and (a.worker_id = auth.uid() or s.employer_id = auth.uid() or public.is_admin())
  limit 1;
$$;

grant execute on function public.get_chat_context(uuid) to authenticated;

-- ----------------------------------------------------------------------------
-- 10. PERSISTENT PDPA ADMIN AUDIT LOGS TABLE (Used by admin-panel/index.html)
-- ----------------------------------------------------------------------------
create table if not exists public.admin_audit_logs (
  id           uuid primary key default gen_random_uuid(),
  admin_id     uuid references public.profiles(id) on delete set null,
  admin_email  text,
  action       text not null,
  target_id    text,
  details      text,
  created_at   timestamptz not null default now()
);

create index if not exists idx_admin_audit_logs_created_at
  on public.admin_audit_logs (created_at desc);

alter table public.admin_audit_logs enable row level security;

drop policy if exists "Admins read audit logs" on public.admin_audit_logs;
create policy "Admins read audit logs"
  on public.admin_audit_logs for select
  to authenticated
  using (public.is_admin());

drop policy if exists "Admins append audit logs" on public.admin_audit_logs;
create policy "Admins append audit logs"
  on public.admin_audit_logs for insert
  to authenticated
  with check (public.is_admin());

grant select, insert on public.admin_audit_logs to authenticated;
