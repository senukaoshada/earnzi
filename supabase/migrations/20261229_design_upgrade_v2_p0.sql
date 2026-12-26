-- ============================================================================
-- EarnZI — Design Upgrade Blueprint v2 · P0 Trust, Money & Security Hardening
-- Migration: 20261229_design_upgrade_v2_p0.sql
--
--   1. Server-only field guard on public.profiles (blocks modified clients
--      from tampering with verified, tier, reliability, earnings, role, bans)
--   2. Short-hours / unusual-pay review flag on public.shift_earnings
--   3. Bank-transfer reference requirement on employer-initiated payouts
--   4. Shift title & venue minimum-length guard (prevents test junk like "my")
--   5. Worker dispute-absence RPC (backs the "Dispute" button on Absent cards)
--
-- Safe to re-run (100% idempotent).
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. SERVER-ONLY FIELD GUARD ON public.profiles
--    Blocks direct PostgREST client updates to server-owned columns while
--    allowing SECURITY DEFINER RPCs/triggers (current_user = postgres/supabase_admin)
--    and verified Admins.
-- ----------------------------------------------------------------------------
create or replace function public._protect_profile_server_fields()
returns trigger
language plpgsql
as $$
begin
  -- Allow service_role, superuser/definer triggers, and verified admins
  if auth.uid() is null
     or current_setting('role', true) = 'service_role'
     or public.is_admin()
  then
    return new;
  end if;

  -- Prevent privilege escalation to admin
  if new.role is distinct from old.role and new.role = 'admin' then
    raise exception 'Only an administrator can assign admin roles.';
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

  -- Protect Phase 1.5 / 2.2 tier columns if present
  if new.worker_tier is distinct from old.worker_tier then
    new.worker_tier := old.worker_tier;
  end if;
  if new.on_time_streak is distinct from old.on_time_streak then
    new.on_time_streak := old.on_time_streak;
  end if;
  if new.best_streak is distinct from old.best_streak then
    new.best_streak := old.best_streak;
  end if;
  if new.tier_shifts_completed is distinct from old.tier_shifts_completed then
    new.tier_shifts_completed := old.tier_shifts_completed;
  end if;
  if new.unique_employers_completed is distinct from old.unique_employers_completed then
    new.unique_employers_completed := old.unique_employers_completed;
  end if;

  return new;
end;
$$;

drop trigger if exists trg_protect_profile_server_fields on public.profiles;
create trigger trg_protect_profile_server_fields
  before update on public.profiles
  for each row execute function public._protect_profile_server_fields();

-- ----------------------------------------------------------------------------
-- 2. UNUSUAL PAY / SHORT-HOURS REVIEW FLAG ON public.shift_earnings
--    Holds/flags any shift whose worked_minutes is under 50% of scheduled
--    duration (for shifts >= 2h) so unusual payouts surface in Admin review.
-- ----------------------------------------------------------------------------
alter table public.shift_earnings
  add column if not exists needs_review boolean not null default false,
  add column if not exists review_reason text;

create or replace function public._flag_unusual_shift_earning()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_sched_mins integer;
begin
  select round(coalesce(s.duration_hours, 0) * 60)::integer
    into v_sched_mins
  from public.shifts s
  where s.id = new.shift_id;

  if v_sched_mins is not null
     and v_sched_mins >= 120
     and new.worked_minutes > 0
     and new.worked_minutes < (v_sched_mins * 0.5)
  then
    new.needs_review := true;
    new.review_reason := coalesce(
      nullif(trim(coalesce(new.review_reason, '')), ''),
      'Worked duration (' || new.worked_minutes || 'm) is less than half of scheduled shift (' || v_sched_mins || 'm).'
    );
  end if;

  -- Require a non-empty transfer reference whenever an employer marks a Bank Transfer paid
  if new.payment_status = 'paid'
     and new.payment_method = 'bank_transfer'
     and auth.uid() is not null
     and not public.is_admin()
     and (tg_op = 'INSERT' or old.payment_status is distinct from 'paid' or old.payment_method is distinct from 'bank_transfer')
  then
    if char_length(trim(coalesce(new.payment_note, ''))) < 3 then
      raise exception 'Please enter a bank transfer reference (at least 3 characters) before marking paid.';
    end if;
  end if;

  return new;
end;
$$;

drop trigger if exists trg_flag_unusual_shift_earning on public.shift_earnings;
create trigger trg_flag_unusual_shift_earning
  before insert or update on public.shift_earnings
  for each row execute function public._flag_unusual_shift_earning();

-- ----------------------------------------------------------------------------
-- 3. SHIFT TITLE & VENUE MINIMUM-LENGTH GUARD (P2: prevent junk entries)
-- ----------------------------------------------------------------------------
create or replace function public._validate_shift_text_lengths()
returns trigger
language plpgsql
as $$
begin
  if char_length(trim(coalesce(new.title, ''))) < 4 then
    raise exception 'Shift title must be at least 4 characters.';
  end if;
  if lower(coalesce(new.work_mode, 'physical')) = 'physical'
     and char_length(trim(coalesce(new.venue_name, ''))) < 3 then
    raise exception 'Venue name must be at least 3 characters.';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_validate_shift_text_lengths on public.shifts;
create trigger trg_validate_shift_text_lengths
  before insert on public.shifts
  for each row execute function public._validate_shift_text_lengths();

-- ----------------------------------------------------------------------------
-- 4. WORKER ABSENCE DISPUTE SUPPORT (backs "Dispute" button on Absent cards)
-- ----------------------------------------------------------------------------
alter table public.applications
  add column if not exists absence_dispute_note text,
  add column if not exists absence_disputed_at timestamptz;

create or replace function public.worker_dispute_absence(
  p_application_id uuid,
  p_note text
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid uuid := auth.uid();
  v_app public.applications%rowtype;
  v_shift public.shifts%rowtype;
  v_note text := left(trim(coalesce(p_note, '')), 300);
begin
  if v_uid is null then
    raise exception 'Authentication required.';
  end if;

  if char_length(v_note) < 5 then
    raise exception 'Please briefly explain why this absence mark is wrong.';
  end if;

  select * into v_app
  from public.applications
  where id = p_application_id
  for update;

  if not found or v_app.worker_id <> v_uid then
    raise exception 'Booking not found.';
  end if;

  if v_app.status not in ('absent', 'no_show') and v_app.attendance_status <> 'absent' then
    raise exception 'This booking is not marked absent.';
  end if;

  if v_app.absence_disputed_at is not null then
    raise exception 'You have already submitted a dispute for this shift.';
  end if;

  update public.applications
  set absence_dispute_note = v_note,
      absence_disputed_at = now(),
      updated_at = now()
  where id = v_app.id;

  select * into v_shift from public.shifts where id = v_app.shift_id;
  if found then
    perform public._create_notification(
      v_shift.employer_id,
      v_shift.id,
      v_app.id,
      'absence_disputed',
      'Worker disputed absence mark',
      'The worker disputed being marked absent for "' || coalesce(v_shift.title, 'your shift') || '": ' || v_note
    );
  end if;

  return jsonb_build_object('status', 'disputed');
end;
$$;

grant execute on function public.worker_dispute_absence(uuid, text) to authenticated;
