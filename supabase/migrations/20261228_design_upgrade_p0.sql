-- ============================================================================
-- EarnZI — Design Upgrade Blueprint · P0 (trust, money & safety)
-- Migration: 20261228_design_upgrade_p0.sql
--
--   1. Ended-shift lifecycle: server-side expiry + hard guards
--        (no new applications / standby alerts / cancels on ended shifts)
--   2. Time-edit audit log + worker confirmation of employer-entered hours
--        (hourly shifts only — daily/fixed pay is a flat fee, never pro-rated)
--   3. Worker payment confirmation ("Marked paid" -> "Paid ✓ confirmed")
--   4. Read-only RPC for the client to show the edit trail / confirm state
--
-- Safe to re-run (idempotent). Does NOT redefine any existing RPC.
-- Employer verification label needs no change: every shift RPC already returns
-- `employer_verified` straight from profiles.is_verified (backend source).
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1A. SHIFT END TIMESTAMP HELPER (Asia/Colombo wall clock, handles overnight)
-- ----------------------------------------------------------------------------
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
  v_start time;
  v_end   time;
  v_ts    timestamptz;
begin
  if p_shift_date is null or p_end_time is null or trim(p_end_time) = '' then
    return null;
  end if;
  v_end := trim(p_end_time)::time;
  v_ts  := (p_shift_date + v_end) at time zone 'Asia/Colombo';
  if p_start_time is not null and trim(p_start_time) <> '' then
    v_start := trim(p_start_time)::time;
    if v_end <= v_start then
      v_ts := v_ts + interval '1 day';  -- overnight shift ends next day
    end if;
  end if;
  return v_ts;
exception
  when others then
    return null;
end;
$$;

-- ----------------------------------------------------------------------------
-- 1B. SERVER JOB: retire shifts that have ended
--     * end + 2h grace and nobody still checked in  -> retire
--     * end + 24h hard stop                          -> retire regardless
--     * had at least one booking                     -> 'completed'
--     * never had a booking                          -> 'cancelled' (expired)
-- ----------------------------------------------------------------------------
create or replace function public.expire_ended_shifts()
returns integer
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_done integer := 0;
  v_gone integer := 0;
begin
  perform set_config('earnzi.allow_shift_expiry', 'true', true);

  with ended as (
    select s.id
    from public.shifts s
    where s.status in ('open', 'filled')
      and public._parse_shift_end_ts(s.shift_date, s.start_time, s.end_time) is not null
      and (
        (
          public._parse_shift_end_ts(s.shift_date, s.start_time, s.end_time) < now() - interval '2 hours'
          and not exists (
            select 1 from public.applications a
            where a.shift_id = s.id
              and a.status = 'accepted'
              and a.attendance_status in ('checked_in', 'check_out_pending')
          )
        )
        or public._parse_shift_end_ts(s.shift_date, s.start_time, s.end_time) < now() - interval '24 hours'
      )
  ),
  upd as (
    update public.shifts s
    set status = case
          when exists (
            select 1 from public.applications a
            where a.shift_id = s.id and a.status in ('accepted', 'completed')
          ) then 'completed'
          else 'cancelled'
        end,
        updated_at = now()
    from ended e
    where s.id = e.id
    returning s.status
  )
  select
    count(*) filter (where status = 'completed'),
    count(*) filter (where status = 'cancelled')
  into v_done, v_gone
  from upd;

  return coalesce(v_done, 0) + coalesce(v_gone, 0);
end;
$$;

revoke all on function public.expire_ended_shifts() from public;
grant execute on function public.expire_ended_shifts() to service_role;

-- ----------------------------------------------------------------------------
-- 1C. HARD GUARDS: ended shifts accept no new live actions
-- ----------------------------------------------------------------------------
create or replace function public._guard_application_on_ended_shift()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_end timestamptz;
begin
  select public._parse_shift_end_ts(s.shift_date, s.start_time, s.end_time)
    into v_end
  from public.shifts s
  where s.id = new.shift_id;

  if v_end is not null and v_end < now() then
    raise exception 'This shift has already ended and can no longer accept applications.';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_guard_application_on_ended_shift on public.applications;
create trigger trg_guard_application_on_ended_shift
  before insert on public.applications
  for each row execute function public._guard_application_on_ended_shift();

create or replace function public._guard_standby_on_ended_shift()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_end timestamptz;
begin
  select public._parse_shift_end_ts(s.shift_date, s.start_time, s.end_time)
    into v_end
  from public.shifts s
  where s.id = new.shift_id;

  if v_end is not null and v_end < now() then
    raise exception 'This shift has already ended. Standby alerts are no longer available.';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_guard_standby_on_ended_shift on public.standby_alerts;
create trigger trg_guard_standby_on_ended_shift
  before insert on public.standby_alerts
  for each row execute function public._guard_standby_on_ended_shift();

create or replace function public._guard_cancel_ended_shift()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_end timestamptz;
begin
  if new.status = 'cancelled'
     and old.status in ('open', 'filled')
     and coalesce(current_setting('earnzi.allow_shift_expiry', true), '') <> 'true'
  then
    v_end := public._parse_shift_end_ts(new.shift_date, new.start_time, new.end_time);
    if v_end is not null and v_end < now() then
      raise exception 'This shift has already ended and can no longer be cancelled.';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_guard_cancel_ended_shift on public.shifts;
create trigger trg_guard_cancel_ended_shift
  before update of status on public.shifts
  for each row execute function public._guard_cancel_ended_shift();

-- ----------------------------------------------------------------------------
-- 2A. TIME-EDIT AUDIT LOG
-- ----------------------------------------------------------------------------
create table if not exists public.shift_time_edits (
  id uuid primary key default uuid_generate_v4(),
  application_id uuid not null references public.applications(id) on delete cascade,
  shift_id uuid not null references public.shifts(id) on delete cascade,
  worker_id uuid not null references public.profiles(id) on delete cascade,
  edited_by uuid references public.profiles(id) on delete set null,
  edited_by_role text not null default 'employer'
    check (edited_by_role in ('employer', 'worker', 'admin', 'system')),
  old_check_in_at timestamptz,
  new_check_in_at timestamptz,
  old_check_out_at timestamptz,
  new_check_out_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists idx_shift_time_edits_app
  on public.shift_time_edits (application_id, created_at desc);

alter table public.shift_time_edits enable row level security;

drop policy if exists "Participants view own time edits" on public.shift_time_edits;
create policy "Participants view own time edits"
  on public.shift_time_edits for select
  to authenticated
  using (
    worker_id = auth.uid()
    or exists (select 1 from public.shifts s where s.id = shift_id and s.employer_id = auth.uid())
    or public.is_admin()
  );

grant select on public.shift_time_edits to authenticated;

-- Log every change of check-in / check-out time made by someone other than the worker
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

  -- Worker's own tap-based check-in/out is not an "edit"
  if v_uid is not null and v_uid = new.worker_id then
    return new;
  end if;

  -- Normal first-time system stamping (no authenticated user, e.g. cron) is not an edit
  if v_uid is null then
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

drop trigger if exists trg_log_application_time_edit on public.applications;
create trigger trg_log_application_time_edit
  after update of check_in_at, check_out_at on public.applications
  for each row execute function public._log_application_time_edit();

-- ----------------------------------------------------------------------------
-- 2B. WORKER CONFIRMATION COLUMNS ON shift_earnings
--     not_required   -> flat fee (daily/fixed) or worker-initiated times
--     pending_worker -> HOURLY pay computed from employer-entered times
--     confirmed      -> worker confirmed the hours
--     disputed       -> worker disputed the hours (needs resolution)
-- ----------------------------------------------------------------------------
alter table public.shift_earnings
  add column if not exists time_confirmation_status text not null default 'not_required',
  add column if not exists time_confirmed_at timestamptz,
  add column if not exists time_dispute_note text,
  add column if not exists payment_confirmed_at timestamptz;

alter table public.shift_earnings
  drop constraint if exists shift_earnings_time_confirmation_status_check;
alter table public.shift_earnings
  add constraint shift_earnings_time_confirmation_status_check
  check (time_confirmation_status in ('not_required', 'pending_worker', 'confirmed', 'disputed'));

-- On creation: hourly pay + employer-entered hours => worker must confirm
create or replace function public._flag_employer_entered_hours()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_rate text := lower(coalesce(new.pay_rate_type, 'fixed'));
begin
  if v_rate = 'hourly'
     and exists (
       select 1 from public.shift_time_edits e
       where e.application_id = new.application_id
         and e.edited_by is distinct from e.worker_id
     )
  then
    new.time_confirmation_status := 'pending_worker';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_flag_employer_entered_hours on public.shift_earnings;
create trigger trg_flag_employer_entered_hours
  before insert on public.shift_earnings
  for each row execute function public._flag_employer_entered_hours();

create or replace function public._notify_pending_time_confirmation()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_title text;
begin
  if new.time_confirmation_status = 'pending_worker' then
    select title into v_title from public.shifts where id = new.shift_id;
    perform public._create_notification(
      new.worker_id,
      new.shift_id,
      new.application_id,
      'time_confirmation',
      'Please confirm your hours',
      'Your employer entered your hours for "' || coalesce(v_title, 'your shift') ||
        '". Check them and confirm, or tell us if something is wrong.'
    );
  end if;
  return new;
end;
$$;

drop trigger if exists trg_notify_pending_time_confirmation on public.shift_earnings;
create trigger trg_notify_pending_time_confirmation
  after insert on public.shift_earnings
  for each row execute function public._notify_pending_time_confirmation();

-- Cash receipt dismissal by the worker == worker confirmed they received the money
create or replace function public._stamp_payment_confirmed()
returns trigger
language plpgsql
as $$
begin
  if new.cash_receipt_dismissed_at is not null
     and old.cash_receipt_dismissed_at is null
     and new.payment_status = 'paid'
     and new.payment_confirmed_at is null then
    new.payment_confirmed_at := now();
  end if;
  return new;
end;
$$;

drop trigger if exists trg_stamp_payment_confirmed on public.shift_earnings;
create trigger trg_stamp_payment_confirmed
  before update of cash_receipt_dismissed_at on public.shift_earnings
  for each row execute function public._stamp_payment_confirmed();

-- ----------------------------------------------------------------------------
-- 3. WORKER RPCs
-- ----------------------------------------------------------------------------
create or replace function public.worker_confirm_shift_times(p_application_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid uuid := auth.uid();
  v_row public.shift_earnings%rowtype;
  v_title text;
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

  if v_row.time_confirmation_status not in ('pending_worker', 'disputed') then
    return jsonb_build_object('status', v_row.time_confirmation_status);
  end if;

  update public.shift_earnings
  set time_confirmation_status = 'confirmed',
      time_confirmed_at = now(),
      updated_at = now()
  where id = v_row.id;

  select title into v_title from public.shifts where id = v_row.shift_id;
  perform public._create_notification(
    v_row.employer_id, v_row.shift_id, v_row.application_id,
    'time_confirmed',
    'Worker confirmed hours',
    'The worker confirmed the hours for "' || coalesce(v_title, 'your shift') || '".'
  );

  return jsonb_build_object('status', 'confirmed');
end;
$$;

grant execute on function public.worker_confirm_shift_times(uuid) to authenticated;

create or replace function public.worker_dispute_shift_times(
  p_application_id uuid,
  p_note text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid uuid := auth.uid();
  v_row public.shift_earnings%rowtype;
  v_note text := left(trim(coalesce(p_note, '')), 300);
  v_title text;
begin
  if v_uid is null then
    raise exception 'Authentication required.';
  end if;

  if char_length(v_note) < 3 then
    raise exception 'Please tell us briefly what is wrong with the hours.';
  end if;

  select * into v_row
  from public.shift_earnings
  where application_id = p_application_id
  for update;

  if not found or v_row.worker_id <> v_uid then
    raise exception 'Earning record not found.';
  end if;

  if v_row.time_confirmation_status <> 'pending_worker' then
    raise exception 'These hours are not waiting for your confirmation.';
  end if;

  update public.shift_earnings
  set time_confirmation_status = 'disputed',
      time_dispute_note = v_note,
      updated_at = now()
  where id = v_row.id;

  select title into v_title from public.shifts where id = v_row.shift_id;
  perform public._create_notification(
    v_row.employer_id, v_row.shift_id, v_row.application_id,
    'time_disputed',
    'Worker disputed hours',
    'The worker says the hours for "' || coalesce(v_title, 'your shift') ||
      '" are wrong: ' || v_note
  );

  return jsonb_build_object('status', 'disputed');
end;
$$;

grant execute on function public.worker_dispute_shift_times(uuid, text) to authenticated;

create or replace function public.worker_confirm_payment_received(p_application_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid uuid := auth.uid();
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

  if v_row.payment_confirmed_at is null then
    update public.shift_earnings
    set payment_confirmed_at = now(),
        updated_at = now()
    where id = v_row.id;
  end if;

  return jsonb_build_object('status', 'confirmed');
end;
$$;

grant execute on function public.worker_confirm_payment_received(uuid) to authenticated;

-- ----------------------------------------------------------------------------
-- 4. READ RPC: confirmation state + edit trail (worker, employer of the shift, admin)
-- ----------------------------------------------------------------------------
create or replace function public.get_earning_trust_info(p_application_ids uuid[])
returns jsonb
language plpgsql
stable
security definer
set search_path = public, extensions
as $$
declare
  v_uid uuid := auth.uid();
  v_out jsonb := '{}'::jsonb;
  v_row record;
begin
  if v_uid is null then
    raise exception 'Authentication required.';
  end if;

  if p_application_ids is null or cardinality(p_application_ids) = 0 then
    return v_out;
  end if;

  for v_row in
    select
      e.application_id,
      e.time_confirmation_status,
      e.time_confirmed_at,
      e.time_dispute_note,
      e.payment_confirmed_at,
      coalesce((
        select jsonb_agg(jsonb_build_object(
          'created_at', t.created_at,
          'edited_by_role', t.edited_by_role,
          'old_check_in_at', t.old_check_in_at,
          'new_check_in_at', t.new_check_in_at,
          'old_check_out_at', t.old_check_out_at,
          'new_check_out_at', t.new_check_out_at
        ) order by t.created_at)
        from public.shift_time_edits t
        where t.application_id = e.application_id
      ), '[]'::jsonb) as edits
    from public.shift_earnings e
    where e.application_id = any(p_application_ids)
      and (e.worker_id = v_uid or e.employer_id = v_uid or public.is_admin())
  loop
    v_out := v_out || jsonb_build_object(
      v_row.application_id::text,
      jsonb_build_object(
        'time_confirmation_status', v_row.time_confirmation_status,
        'time_confirmed_at', v_row.time_confirmed_at,
        'time_dispute_note', v_row.time_dispute_note,
        'payment_confirmed_at', v_row.payment_confirmed_at,
        'edits', v_row.edits
      )
    );
  end loop;

  return v_out;
end;
$$;

grant execute on function public.get_earning_trust_info(uuid[]) to authenticated;

-- ----------------------------------------------------------------------------
-- 5. Run once now so already-ended shifts are retired immediately
-- ----------------------------------------------------------------------------
select public.expire_ended_shifts();
