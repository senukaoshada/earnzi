-- ============================================================================
-- EarnZI Migration: 1.4 Earnings Wallet & Direct Payouts (MVP)
-- 100% Free-Tier, Direct Cash & Bank Transfer Settlement, Auto LKR Calculation,
-- Cash Receipt Window Finalization, 48-Hour Bank Transfer Issue Window,
-- Single-Report Dispute Safeguard & Optional Worker Bank Details.
-- ============================================================================

-- ============================================================================
-- 1. OPTIONAL WORKER BANK DETAILS ON public.profiles
--    Completely nullable so cash-only workers are never cluttered.
--    Protected by existing owner/admin-only SELECT RLS on public.profiles;
--    exposed to employers ONLY via get_shift_applicants_public for accepted/
--    completed bookings on their own shift.
-- ============================================================================
alter table public.profiles
  add column if not exists bank_name text,
  add column if not exists bank_branch text,
  add column if not exists bank_account_number text,
  add column if not exists bank_account_holder text;

-- ============================================================================
-- 2. SHIFT EARNINGS TABLE (Strict 1-to-1 with applications to prevent duplicates)
-- ============================================================================
create table if not exists public.shift_earnings (
  id uuid primary key default uuid_generate_v4(),
  application_id uuid not null unique references public.applications(id) on delete cascade,
  shift_id uuid not null references public.shifts(id) on delete cascade,
  worker_id uuid not null references public.profiles(id) on delete cascade,
  employer_id uuid not null references public.profiles(id) on delete cascade,

  -- Snapshot of pay calculation on check-out confirmation
  pay_rate_type text not null default 'fixed'
    check (pay_rate_type in ('fixed', 'daily', 'hourly')),
  worked_minutes integer not null default 0 check (worked_minutes >= 0),
  calculated_amount numeric(12,2) not null check (calculated_amount >= 0),

  -- Settlement state
  payment_status text not null default 'pending'
    check (payment_status in ('pending', 'paid', 'issue_reported')),
  payment_method text
    check (payment_method is null or payment_method in ('cash', 'bank_transfer')),
  payment_note text not null default '',
  paid_at timestamptz,
  paid_by uuid references public.profiles(id) on delete set null,

  -- Cash Receipt Window finalization (once set, Report Issue is permanently gone for Cash)
  cash_receipt_dismissed_at timestamptz,

  -- Single-use Issue Reporting & Employer Resolution (at most 1 report per shift booking)
  issue_reason text,
  issue_note text,
  issue_reported_at timestamptz,
  issue_resolved_at timestamptz,
  issue_resolution_note text,

  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists idx_shift_earnings_worker_created
  on public.shift_earnings (worker_id, created_at desc);

create index if not exists idx_shift_earnings_shift_status
  on public.shift_earnings (shift_id, payment_status);

create index if not exists idx_shift_earnings_employer_status
  on public.shift_earnings (employer_id, payment_status);

alter table public.shift_earnings enable row level security;

drop policy if exists "Participants view own shift earnings" on public.shift_earnings;
create policy "Participants view own shift earnings"
  on public.shift_earnings for select
  to authenticated
  using (
    worker_id = auth.uid()
    or employer_id = auth.uid()
    or public.is_admin()
  );

-- All INSERT/UPDATE/DELETE operations are strictly performed by SECURITY DEFINER RPCs
grant select on public.shift_earnings to authenticated;

-- ============================================================================
-- 3. AUTO LKR EARNINGS CALCULATION HELPER & PROFILE TOTAL SYNC TRIGGER
-- ============================================================================
create or replace function public._calculate_shift_earning(
  p_pay_rate_type  text,
  p_pay_amount     numeric,
  p_hourly_rate    numeric,
  p_worked_minutes integer
)
returns numeric
language plpgsql
immutable
as $$
declare
  v_mins integer := greatest(coalesce(p_worked_minutes, 0), 1);
begin
  if lower(coalesce(p_pay_rate_type, 'fixed')) = 'hourly' then
    return round((coalesce(p_hourly_rate, 0) * (v_mins::numeric / 60.0))::numeric, 2);
  end if;
  return round(coalesce(p_pay_amount, 0)::numeric, 2);
end;
$$;

-- Keep profiles.total_earned synced strictly from confirmed PAID earnings
-- (automatically excludes pending and issue_reported rows)
create or replace function public.sync_profile_total_earned()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_worker_id uuid;
begin
  v_worker_id := coalesce(new.worker_id, old.worker_id);
  if v_worker_id is null then
    return coalesce(new, old);
  end if;

  update public.profiles p
  set total_earned = coalesce((
        select sum(e.calculated_amount)
        from public.shift_earnings e
        where e.worker_id = v_worker_id
          and e.payment_status = 'paid'
      ), 0),
      updated_at = now()
  where p.id = v_worker_id;

  return coalesce(new, old);
end;
$$;

drop trigger if exists trg_sync_profile_total_earned on public.shift_earnings;
create trigger trg_sync_profile_total_earned
  after insert or update of payment_status, calculated_amount or delete
  on public.shift_earnings
  for each row execute function public.sync_profile_total_earned();

-- Update sync_application_stats() so it no longer overwrites total_earned with raw shifts.pay_amount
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
      reliability_score = coalesce((
        select case
          when count(*) filter (where a.status in ('completed', 'no_show', 'absent')) = 0 then 100
          else round(
            (count(*) filter (where a.status = 'completed')::numeric /
             count(*) filter (where a.status in ('completed', 'no_show', 'absent'))::numeric) * 100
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

-- Backfill pre-1.4 completed bookings as settled Cash with receipt already dismissed
-- so existing accounts do not get bombarded with legacy receipt popups.
insert into public.shift_earnings (
  application_id,
  shift_id,
  worker_id,
  employer_id,
  pay_rate_type,
  worked_minutes,
  calculated_amount,
  payment_status,
  payment_method,
  payment_note,
  paid_at,
  paid_by,
  cash_receipt_dismissed_at,
  created_at,
  updated_at
)
select
  a.id,
  a.shift_id,
  a.worker_id,
  s.employer_id,
  coalesce(s.pay_rate_type, 'fixed'),
  coalesce(a.worked_minutes, greatest(1, round(coalesce(s.duration_hours, 5.0) * 60)::integer)),
  public._calculate_shift_earning(
    s.pay_rate_type,
    s.pay_amount,
    s.hourly_rate,
    coalesce(a.worked_minutes, greatest(1, round(coalesce(s.duration_hours, 5.0) * 60)::integer))
  ),
  'paid',
  'cash',
  'Completed prior to Wallet rollout',
  coalesce(a.check_out_confirmed_at, a.updated_at, now()),
  a.check_out_confirmed_by,
  coalesce(a.check_out_confirmed_at, a.updated_at, now()),
  coalesce(a.check_out_confirmed_at, a.updated_at, now()),
  now()
from public.applications a
join public.shifts s on s.id = a.shift_id
where a.status = 'completed'
on conflict (application_id) do nothing;

-- Re-sync profiles.total_earned after backfill
update public.profiles p
set total_earned = coalesce((
  select sum(e.calculated_amount)
  from public.shift_earnings e
  where e.worker_id = p.id and e.payment_status = 'paid'
), 0);

-- ============================================================================
-- 4. COMBINED EMPLOYER CHECK-OUT & PAYOUT RPCs (SINGLE, BULK & MANUAL)
-- ============================================================================

-- 4A. Employer Confirm Check-out (Single OR Bulk Confirm All) + Optional Instant Payout
drop function if exists public.employer_confirm_check_out(uuid[]);
drop function if exists public.employer_confirm_check_out(uuid[], boolean, text, text);

create or replace function public.employer_confirm_check_out(
  p_application_ids uuid[],
  p_pay_now         boolean default false,
  p_payment_method  text default null,
  p_payment_note    text default ''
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

  for v_rec in
    select a.id, a.worker_id, a.shift_id, a.status, a.attendance_status,
           a.check_in_at, a.check_out_at,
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

    update public.applications
    set attendance_status = 'completed',
        status = 'completed',
        worked_minutes = v_worked_mins,
        check_out_confirmed_at = v_now,
        check_out_confirmed_by = v_uid,
        updated_at = v_now
    where id = v_rec.id;

    -- Prevent duplicate earning records via UNIQUE(application_id)
    insert into public.shift_earnings (
      application_id,
      shift_id,
      worker_id,
      employer_id,
      pay_rate_type,
      worked_minutes,
      calculated_amount,
      payment_status,
      payment_method,
      payment_note,
      paid_at,
      paid_by,
      created_at,
      updated_at
    )
    values (
      v_rec.id,
      v_rec.shift_id,
      v_rec.worker_id,
      v_rec.employer_id,
      coalesce(v_rec.pay_rate_type, 'fixed'),
      v_worked_mins,
      v_amount,
      v_pay_status,
      v_clean_method,
      v_clean_note,
      case when v_pay_status = 'paid' then v_now else null end,
      case when v_pay_status = 'paid' then v_uid else null end,
      v_now,
      v_now
    )
    on conflict (application_id) do nothing;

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

grant execute on function public.employer_confirm_check_out(uuid[], boolean, text, text) to authenticated;

-- 4B. Employer Manual Check-out (Single OR Bulk) + Optional Instant Payout
drop function if exists public.employer_manual_check_out(uuid[], timestamptz);
drop function if exists public.employer_manual_check_out(uuid[], timestamptz, boolean, text, text);

create or replace function public.employer_manual_check_out(
  p_application_ids uuid[],
  p_check_out_at    timestamptz default null,
  p_pay_now         boolean default false,
  p_payment_method  text default null,
  p_payment_note    text default ''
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

  -- Second pass: apply updates & insert earnings atomically
  for v_rec in
    select a.id, a.worker_id, a.shift_id, a.check_in_at,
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

    update public.applications
    set attendance_status = 'completed',
        status = 'completed',
        check_out_at = v_time,
        check_out_source = 'employer_manual',
        worked_minutes = v_worked_mins,
        check_out_confirmed_at = v_now,
        check_out_confirmed_by = v_uid,
        updated_at = v_now
    where id = v_rec.id;

    insert into public.shift_earnings (
      application_id,
      shift_id,
      worker_id,
      employer_id,
      pay_rate_type,
      worked_minutes,
      calculated_amount,
      payment_status,
      payment_method,
      payment_note,
      paid_at,
      paid_by,
      created_at,
      updated_at
    )
    values (
      v_rec.id,
      v_rec.shift_id,
      v_rec.worker_id,
      v_rec.employer_id,
      coalesce(v_rec.pay_rate_type, 'fixed'),
      v_worked_mins,
      v_amount,
      v_pay_status,
      v_clean_method,
      v_clean_note,
      case when v_pay_status = 'paid' then v_now else null end,
      case when v_pay_status = 'paid' then v_uid else null end,
      v_now,
      v_now
    )
    on conflict (application_id) do nothing;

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

grant execute on function public.employer_manual_check_out(uuid[], timestamptz, boolean, text, text) to authenticated;

-- ============================================================================
-- 5. EMPLOYER SETTLE PENDING PAYOUTS (SINGLE / MARK ALL PAID) & ISSUE RESOLUTION
-- ============================================================================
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
        -- If resolving a previously reported issue, do not reopen a Cash dispute loop
        cash_receipt_dismissed_at = case
          when v_was_issue then coalesce(cash_receipt_dismissed_at, v_now)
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
        v_rec.worker_id,
        v_rec.shift_id,
        v_rec.application_id,
        'payment_issue_resolved',
        'Payment Issue Resolved • Rs. ' || to_char(round(v_rec.calculated_amount), 'FM999,999,999'),
        'Employer resolved your payment issue for "' || v_rec.shift_title || '" (' || v_method_label || ')' ||
          case when v_clean_note <> '' then ': ' || v_clean_note else '.' end
      );
    else
      perform public._create_notification(
        v_rec.worker_id,
        v_rec.shift_id,
        v_rec.application_id,
        'payment_received',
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

-- ============================================================================
-- 6. WORKER CASH RECEIPT FINALIZATION & SINGLE-USE ISSUE REPORTING RPCs
-- ============================================================================

-- 6A. Worker Explicitly Closes Cash Payment Receipt Window (Finalizes Permanently)
create or replace function public.worker_dismiss_cash_receipt(
  p_earning_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid     uuid := auth.uid();
  v_now     timestamptz := now();
  v_earning public.shift_earnings%rowtype;
begin
  if v_uid is null then
    raise exception 'Authentication required.';
  end if;

  select * into v_earning
  from public.shift_earnings
  where id = p_earning_id
  for update;

  if not found then
    raise exception 'Earning record not found.';
  end if;

  if v_earning.worker_id <> v_uid then
    raise exception 'You can only confirm your own cash payment receipt.';
  end if;

  if v_earning.payment_status <> 'paid' or v_earning.payment_method <> 'cash' then
    raise exception 'This shift is not an active Cash payment receipt.';
  end if;

  update public.shift_earnings
  set cash_receipt_dismissed_at = coalesce(cash_receipt_dismissed_at, v_now),
      updated_at = v_now
  where id = p_earning_id;

  return jsonb_build_object(
    'earning_id', p_earning_id,
    'cash_receipt_dismissed_at', coalesce(v_earning.cash_receipt_dismissed_at, v_now)
  );
end;
$$;

grant execute on function public.worker_dismiss_cash_receipt(uuid) to authenticated;

-- 6B. Worker Report Payment Issue (Strict Safeguards: At Most Once Per Shift Booking,
--     Cash ONLY while receipt window is open, Bank Transfer ONLY within 48 hours)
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

  -- Safeguard #2: Limit "Report Issue" to at most once per shift booking
  if v_earning.issue_reported_at is not null then
    raise exception 'An issue has already been reported for this shift booking.';
  end if;

  if v_earning.payment_status <> 'paid' then
    raise exception 'Only shifts marked as Paid can have a payment issue reported.';
  end if;

  -- Strict method-specific eligibility rules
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
      -- Close Cash receipt window so it does not reappear after reporting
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
    v_earning.employer_id,
    v_earning.shift_id,
    v_earning.application_id,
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

-- ============================================================================
-- 7. READ RPCs: WORKER WALLET EARNINGS & EMPLOYER SHIFT APPLICANTS + BANK DETAILS
-- ============================================================================

-- 7A. Worker Chronological Earnings History RPC
create or replace function public.get_my_earnings()
returns jsonb
language sql
stable
security definer
set search_path = public, extensions
as $$
  select coalesce(
    jsonb_agg(row_to_json(t) order by coalesce(t.paid_at, t.created_at) desc, t.created_at desc),
    '[]'::jsonb
  )
  from (
    select
      e.id,
      e.application_id,
      e.shift_id,
      e.worker_id,
      e.employer_id,
      e.pay_rate_type,
      e.worked_minutes,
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
      e.issue_resolution_note,
      e.created_at,
      s.title as shift_title,
      s.venue_name as shift_venue,
      s.shift_date,
      s.category as shift_category,
      coalesce(nullif(emp.business_name, ''), nullif(emp.full_name, ''), 'EarnZI Partner') as employer_name,
      a.check_in_at,
      a.check_out_at
    from public.shift_earnings e
    join public.shifts s on s.id = e.shift_id
    left join public.applications a on a.id = e.application_id
    left join public.profiles emp on emp.id = e.employer_id
    where e.worker_id = auth.uid()
  ) t;
$$;

grant execute on function public.get_my_earnings() to authenticated;

-- 7B. Update get_shift_applicants_public to include shift_earnings & optional bank details
--     (Bank details strictly exposed ONLY for accepted/completed workers on employer's shift)
drop function if exists public.get_shift_applicants_public(uuid);

create or replace function public.get_shift_applicants_public(p_shift_id uuid)
returns table (
  application_id            uuid,
  shift_id                  uuid,
  worker_id                 uuid,
  status                    text,
  attendance_status         text,
  check_in_at               timestamptz,
  check_out_at              timestamptz,
  check_in_source           text,
  check_out_source          text,
  check_in_confirmed_at     timestamptz,
  check_out_confirmed_at    timestamptz,
  worked_minutes            integer,
  absent_marked_at          timestamptz,
  note                      text,
  applied_at                timestamptz,
  full_name                 text,
  avatar_url                text,
  city                      text,
  skills                    text[],
  languages                 text[],
  has_bike                  boolean,
  has_license               boolean,
  availability              text[],
  is_uni_student            boolean,
  university_name           text,
  is_verified               boolean,
  reliability_score         integer,
  rating_avg                numeric,
  review_count              integer,
  shifts_completed          integer,
  contact_whatsapp          text,
  bank_name                 text,
  bank_branch               text,
  bank_account_number       text,
  bank_account_holder       text,
  earning_id                uuid,
  calculated_amount         numeric,
  payment_status            text,
  payment_method            text,
  payment_note              text,
  paid_at                   timestamptz,
  cash_receipt_dismissed_at timestamptz,
  issue_reason              text,
  issue_note                text,
  issue_reported_at         timestamptz,
  issue_resolved_at         timestamptz,
  issue_resolution_note     text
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
    coalesce(p.rating_avg, 5.00) as rating_avg,
    coalesce(p.review_count, 0) as review_count,
    coalesce(p.shifts_completed, 0) as shifts_completed,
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
  order by a.applied_at desc;
$$;

grant execute on function public.get_shift_applicants_public(uuid) to authenticated;

-- 7C. Update get_my_applications_with_shift to include attached earning snapshot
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

-- ============================================================================
-- 8. SUPABASE REALTIME FOR INSTANT EARNINGS WALLET & PAYOUT UPDATES
-- ============================================================================
alter table public.shift_earnings replica identity full;

do $$
begin
  if not exists (
    select 1
    from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'shift_earnings'
  ) then
    alter publication supabase_realtime add table public.shift_earnings;
  end if;
end $$;
