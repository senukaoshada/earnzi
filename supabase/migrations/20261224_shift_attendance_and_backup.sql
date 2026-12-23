-- ============================================================================
-- EarnZI Migration: 1.3 Shift Check-in / Check-out, Bulk Attendance,
-- In-App Notifications, In-App Shift Chat & Mark as Absent Backup Flow
-- Zero QR, zero PIN, zero selfie, zero GPS geofencing, zero paid APIs.
-- ============================================================================

-- ============================================================================
-- 1. EXTEND public.applications FOR ATTENDANCE & ABSENT STATUS
-- ============================================================================
alter table public.applications
  drop constraint if exists applications_status_check;

alter table public.applications
  add constraint applications_status_check
  check (status in ('pending', 'accepted', 'rejected', 'completed', 'no_show', 'absent', 'withdrawn'));

alter table public.applications
  add column if not exists attendance_status text not null default 'not_started',
  add column if not exists check_in_at timestamptz,
  add column if not exists check_out_at timestamptz,
  add column if not exists check_in_source text,
  add column if not exists check_out_source text,
  add column if not exists check_in_confirmed_at timestamptz,
  add column if not exists check_in_confirmed_by uuid references public.profiles(id) on delete set null,
  add column if not exists check_out_confirmed_at timestamptz,
  add column if not exists check_out_confirmed_by uuid references public.profiles(id) on delete set null,
  add column if not exists worked_minutes integer,
  add column if not exists absent_marked_at timestamptz;

alter table public.applications
  drop constraint if exists applications_attendance_status_check;
alter table public.applications
  add constraint applications_attendance_status_check
  check (attendance_status in (
    'not_started',
    'check_in_pending',
    'checked_in',
    'check_out_pending',
    'completed',
    'absent'
  ));

alter table public.applications
  drop constraint if exists applications_check_in_source_check;
alter table public.applications
  add constraint applications_check_in_source_check
  check (check_in_source is null or check_in_source in ('worker', 'employer_manual'));

alter table public.applications
  drop constraint if exists applications_check_out_source_check;
alter table public.applications
  add constraint applications_check_out_source_check
  check (check_out_source is null or check_out_source in ('worker', 'employer_manual'));

alter table public.applications
  drop constraint if exists applications_worked_minutes_check;
alter table public.applications
  add constraint applications_worked_minutes_check
  check (worked_minutes is null or worked_minutes >= 0);

alter table public.applications
  drop constraint if exists applications_checkout_after_checkin;
alter table public.applications
  add constraint applications_checkout_after_checkin
  check (check_out_at is null or (check_in_at is not null and check_out_at > check_in_at));

-- Backfill existing historical rows cleanly
update public.applications
set attendance_status = 'completed'
where status = 'completed' and attendance_status = 'not_started';

update public.applications
set attendance_status = 'absent'
where status in ('absent', 'no_show') and attendance_status = 'not_started';

create index if not exists idx_applications_shift_attendance
  on public.applications (shift_id, status, attendance_status);

-- ============================================================================
-- 2. IN-APP NOTIFICATIONS TABLE (Realtime on Web + Android, FCM-Ready)
-- ============================================================================
create table if not exists public.notifications (
  id uuid primary key default uuid_generate_v4(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  shift_id uuid references public.shifts(id) on delete cascade,
  application_id uuid references public.applications(id) on delete cascade,
  type text not null default 'general',
  title text not null,
  body text not null,
  is_read boolean not null default false,
  created_at timestamptz not null default now()
);

create index if not exists idx_notifications_user_created
  on public.notifications (user_id, created_at desc);

create index if not exists idx_notifications_user_unread
  on public.notifications (user_id, is_read);

alter table public.notifications enable row level security;

drop policy if exists "Users view own notifications" on public.notifications;
create policy "Users view own notifications"
  on public.notifications for select
  to authenticated
  using (user_id = auth.uid());

drop policy if exists "Users mark own notifications read" on public.notifications;
create policy "Users mark own notifications read"
  on public.notifications for update
  to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid());

grant select, update on public.notifications to authenticated;

-- Internal helper for creating notifications from SECURITY DEFINER RPCs
create or replace function public._create_notification(
  p_user_id uuid,
  p_shift_id uuid,
  p_application_id uuid,
  p_type text,
  p_title text,
  p_body text
)
returns void
language plpgsql
security definer
set search_path = public, extensions
as $$
begin
  if p_user_id is null then
    return;
  end if;
  insert into public.notifications (user_id, shift_id, application_id, type, title, body)
  values (p_user_id, p_shift_id, p_application_id, coalesce(p_type, 'general'), p_title, p_body);
end;
$$;

-- ============================================================================
-- 3. 100% IN-APP SHIFT CHAT TABLE (Employer <-> Applicant/Worker)
-- ============================================================================
create table if not exists public.shift_messages (
  id uuid primary key default uuid_generate_v4(),
  shift_id uuid not null references public.shifts(id) on delete cascade,
  application_id uuid not null references public.applications(id) on delete cascade,
  sender_id uuid not null references public.profiles(id) on delete cascade,
  recipient_id uuid not null references public.profiles(id) on delete cascade,
  body text not null check (char_length(trim(body)) > 0 and char_length(body) <= 1000),
  created_at timestamptz not null default now()
);

create index if not exists idx_shift_messages_app_created
  on public.shift_messages (application_id, created_at asc);

alter table public.shift_messages enable row level security;

drop policy if exists "Participants view shift messages" on public.shift_messages;
create policy "Participants view shift messages"
  on public.shift_messages for select
  to authenticated
  using (
    sender_id = auth.uid()
    or recipient_id = auth.uid()
    or public.is_admin()
  );

drop policy if exists "Participants send shift messages" on public.shift_messages;
create policy "Participants send shift messages"
  on public.shift_messages for insert
  to authenticated
  with check (
    sender_id = auth.uid()
    and exists (
      select 1
      from public.applications a
      join public.shifts s on s.id = a.shift_id
      where a.id = application_id
        and a.shift_id = shift_id
        and (
          (auth.uid() = a.worker_id and recipient_id = s.employer_id)
          or (auth.uid() = s.employer_id and recipient_id = a.worker_id)
        )
    )
  );

grant select, insert on public.shift_messages to authenticated;

-- Notify recipient when a new in-app shift message arrives
create or replace function public.notify_on_shift_message()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_sender_name text;
  v_shift_title text;
begin
  select coalesce(nullif(business_name, ''), nullif(full_name, ''), 'EarnZI User')
    into v_sender_name
  from public.profiles where id = new.sender_id;

  select title into v_shift_title
  from public.shifts where id = new.shift_id;

  perform public._create_notification(
    new.recipient_id,
    new.shift_id,
    new.application_id,
    'shift_message',
    coalesce(v_sender_name, 'New message') || ' • ' || coalesce(v_shift_title, 'Shift Chat'),
    left(trim(new.body), 120)
  );
  return new;
end;
$$;

drop trigger if exists trg_notify_on_shift_message on public.shift_messages;
create trigger trg_notify_on_shift_message
  after insert on public.shift_messages
  for each row execute function public.notify_on_shift_message();

-- ============================================================================
-- 4. FIX SLOT COUNTING FOR BACKUP POOL & MARK-AS-ABSENT (+1 SLOT REOPENING)
--    Confirmed slots = accepted + completed (pending applicants remain in the
--    shift's Other Applicants backup pool without blocking new slots).
-- ============================================================================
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
  -- Only accepted & completed workers occupy confirmed shift slots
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

-- Re-sync existing shift slot counters so confirmed slots match accepted + completed
update public.shifts s
set slots_filled = least(
      coalesce((
        select count(*) from public.applications a
        where a.shift_id = s.id and a.status in ('accepted', 'completed')
      ), 0),
      s.slots_total
    ),
    status = case
      when s.status = 'filled' and coalesce((
        select count(*) from public.applications a
        where a.shift_id = s.id and a.status in ('accepted', 'completed')
      ), 0) < s.slots_total then 'open'
      when s.status = 'open' and coalesce((
        select count(*) from public.applications a
        where a.shift_id = s.id and a.status in ('accepted', 'completed')
      ), 0) >= s.slots_total then 'filled'
      else s.status
    end;

-- Update book_shift_slot: workers apply into pending applicant pool while shift is open;
-- atomic slot allocation happens when Employer accepts via employer_accept_applicant.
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
  v_worker_name  text;
  v_employer_id  uuid;
  v_shift_title  text;
  v_slots_total  integer;
  v_slots_filled integer;
  v_status       text;
  v_app_id       uuid;
begin
  if v_worker_id is null then
    raise exception 'Authentication required to apply for a shift.';
  end if;

  select onboarding_completed, coalesce(nullif(full_name, ''), 'A worker')
    into v_onboarded, v_worker_name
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

  select employer_id, title, slots_total, slots_filled, status
    into v_employer_id, v_shift_title, v_slots_total, v_slots_filled, v_status
  from public.shifts
  where id = p_shift_id
    and status = 'open'
    and shift_date >= current_date
    and slots_filled < slots_total
  for share;

  if not found then
    raise exception 'Sorry, this shift is already FULL or no longer open.';
  end if;

  insert into public.applications (shift_id, worker_id, status, attendance_status, note)
  values (p_shift_id, v_worker_id, 'pending', 'not_started', coalesce(trim(p_note), ''))
  returning id into v_app_id;

  perform public._create_notification(
    v_employer_id,
    p_shift_id,
    v_app_id,
    'new_applicant',
    'New Applicant • ' || v_shift_title,
    v_worker_name || ' applied for your shift.'
  );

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
-- 5. ROLE-ENFORCED ATTENDANCE, BULK & BACKUP REPLACEMENT RPCs
-- ============================================================================

-- 5A. Employer Accept Applicant (Atomic Overbooking-Safe + Backup Notification)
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
  v_uid          uuid := auth.uid();
  v_app          public.applications%rowtype;
  v_shift        public.shifts%rowtype;
  v_filled_after integer;
  v_status_after text;
  v_title        text;
  v_body         text;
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

  -- Lock shift row to prevent concurrent overbooking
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

  update public.applications
  set status = 'accepted',
      attendance_status = 'not_started',
      updated_at = now()
  where id = p_application_id;

  select slots_filled, status
    into v_filled_after, v_status_after
  from public.shifts
  where id = v_app.shift_id;

  if p_is_backup then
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
    case when p_is_backup then 'backup_accepted' else 'application_accepted' end,
    v_title,
    v_body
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

grant execute on function public.employer_accept_applicant(uuid, boolean) to authenticated;

-- 5B. Worker Request Check-in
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
  select coalesce(nullif(full_name, ''), 'Worker') into v_worker_name
  from public.profiles where id = v_uid;

  update public.applications
  set attendance_status = 'check_in_pending',
      check_in_at = v_now,
      check_in_source = 'worker',
      updated_at = v_now
  where id = p_application_id;

  perform public._create_notification(
    v_shift.employer_id,
    v_shift.id,
    v_app.id,
    'check_in_requested',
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

-- 5C. Worker Request Check-out
create or replace function public.worker_request_check_out(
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
    raise exception 'Only the assigned worker can check out.';
  end if;

  if v_app.status <> 'accepted' or v_app.attendance_status <> 'checked_in' then
    raise exception 'You must be confirmed as Checked In before checking out.';
  end if;

  if v_app.check_in_at is null or v_now <= v_app.check_in_at then
    raise exception 'Check-out time must be after your check-in time.';
  end if;

  select * into v_shift from public.shifts where id = v_app.shift_id;
  select coalesce(nullif(full_name, ''), 'Worker') into v_worker_name
  from public.profiles where id = v_uid;

  update public.applications
  set attendance_status = 'check_out_pending',
      check_out_at = v_now,
      check_out_source = 'worker',
      updated_at = v_now
  where id = p_application_id;

  perform public._create_notification(
    v_shift.employer_id,
    v_shift.id,
    v_app.id,
    'check_out_requested',
    'Check-out Request • ' || v_worker_name,
    v_worker_name || ' tapped Check Out for "' || v_shift.title || '". Tap to confirm completion.'
  );

  return jsonb_build_object(
    'application_id', v_app.id,
    'attendance_status', 'check_out_pending',
    'check_out_at', v_now
  );
end;
$$;

grant execute on function public.worker_request_check_out(uuid) to authenticated;

-- 5D. Employer Confirm Check-in (Single OR Bulk Confirm All — preserves worker timestamp)
create or replace function public.employer_confirm_check_in(
  p_application_ids uuid[]
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid   uuid := auth.uid();
  v_now   timestamptz := now();
  v_rec   record;
  v_count integer := 0;
begin
  if v_uid is null then
    raise exception 'Authentication required.';
  end if;

  if p_application_ids is null or cardinality(p_application_ids) = 0 then
    raise exception 'No check-in requests selected.';
  end if;

  for v_rec in
    select a.id, a.worker_id, a.shift_id, a.status, a.attendance_status, a.check_in_at,
           s.employer_id, s.title as shift_title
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

    update public.applications
    set attendance_status = 'checked_in',
        check_in_at = coalesce(check_in_at, v_now),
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
      'You are now Checked In & Working for "' || v_rec.shift_title || '".'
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

-- 5E. Employer "Not Yet Here" (Reverts premature Check-in cleanly)
create or replace function public.employer_reject_check_in(
  p_application_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid   uuid := auth.uid();
  v_app   public.applications%rowtype;
  v_shift public.shifts%rowtype;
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

  select * into v_shift from public.shifts where id = v_app.shift_id;
  if v_shift.employer_id <> v_uid and not public.is_admin() then
    raise exception 'Only the shift employer can update arrival status.';
  end if;

  if v_app.status <> 'accepted' or v_app.attendance_status <> 'check_in_pending' then
    raise exception 'This worker does not have a pending check-in request.';
  end if;

  update public.applications
  set attendance_status = 'not_started',
      check_in_at = null,
      check_in_source = null,
      updated_at = now()
  where id = p_application_id;

  perform public._create_notification(
    v_app.worker_id,
    v_shift.id,
    v_app.id,
    'check_in_reverted',
    'Arrival Not Yet Confirmed',
    'Employer marked "Not Yet Here" for "' || v_shift.title || '". Tap Check In again once you arrive on site.'
  );

  return jsonb_build_object(
    'application_id', v_app.id,
    'attendance_status', 'not_started'
  );
end;
$$;

grant execute on function public.employer_reject_check_in(uuid) to authenticated;

-- 5F. Employer Confirm Check-out (Single OR Bulk Confirm All — preserves worker timestamp)
create or replace function public.employer_confirm_check_out(
  p_application_ids uuid[]
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid         uuid := auth.uid();
  v_now         timestamptz := now();
  v_rec         record;
  v_worked_mins integer;
  v_count       integer := 0;
begin
  if v_uid is null then
    raise exception 'Authentication required.';
  end if;

  if p_application_ids is null or cardinality(p_application_ids) = 0 then
    raise exception 'No check-out requests selected.';
  end if;

  for v_rec in
    select a.id, a.worker_id, a.shift_id, a.status, a.attendance_status,
           a.check_in_at, a.check_out_at,
           s.employer_id, s.title as shift_title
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

    update public.applications
    set attendance_status = 'completed',
        status = 'completed',
        worked_minutes = v_worked_mins,
        check_out_confirmed_at = v_now,
        check_out_confirmed_by = v_uid,
        updated_at = v_now
    where id = v_rec.id;

    perform public._create_notification(
      v_rec.worker_id,
      v_rec.shift_id,
      v_rec.id,
      'shift_completed',
      'Shift Completed!',
      'Your check-out for "' || v_rec.shift_title || '" is confirmed. Open My Shifts to view your Shift Summary.'
    );

    v_count := v_count + 1;
  end loop;

  if v_count = 0 then
    raise exception 'No pending check-out requests were eligible to confirm.';
  end if;

  return jsonb_build_object('confirmed_count', v_count);
end;
$$;

grant execute on function public.employer_confirm_check_out(uuid[]) to authenticated;

-- 5G. Employer "Still Working / Decline" on Check-out Pending (reverts accidental early check-out)
create or replace function public.employer_reject_check_out(
  p_application_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid   uuid := auth.uid();
  v_app   public.applications%rowtype;
  v_shift public.shifts%rowtype;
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

  select * into v_shift from public.shifts where id = v_app.shift_id;
  if v_shift.employer_id <> v_uid and not public.is_admin() then
    raise exception 'Only the shift employer can decline a check-out request.';
  end if;

  if v_app.status <> 'accepted' or v_app.attendance_status <> 'check_out_pending' then
    raise exception 'This worker does not have a pending check-out request.';
  end if;

  update public.applications
  set attendance_status = 'checked_in',
      check_out_at = null,
      check_out_source = null,
      updated_at = now()
  where id = p_application_id;

  perform public._create_notification(
    v_app.worker_id,
    v_shift.id,
    v_app.id,
    'check_out_reverted',
    'Still Working — Check-out Declined',
    'Employer marked you as still working on "' || v_shift.title || '". Tap Check Out again when your shift finishes.'
  );

  return jsonb_build_object(
    'application_id', v_app.id,
    'attendance_status', 'checked_in'
  );
end;
$$;

grant execute on function public.employer_reject_check_out(uuid) to authenticated;

-- 5H. Employer Manual Check-in (Single OR Multi-Select / All Eligible, Optional Custom Time)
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

-- 5I. Employer Manual Check-out (Single OR Multi-Select / All Checked-in, Strict Validation)
create or replace function public.employer_manual_check_out(
  p_application_ids uuid[],
  p_check_out_at    timestamptz default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_uid         uuid := auth.uid();
  v_now         timestamptz := now();
  v_time        timestamptz := coalesce(p_check_out_at, v_now);
  v_rec         record;
  v_worked_mins integer;
  v_count       integer := 0;
begin
  if v_uid is null then
    raise exception 'Authentication required.';
  end if;

  if p_application_ids is null or cardinality(p_application_ids) = 0 then
    raise exception 'Select at least one checked-in worker to check out.';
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

  -- Second pass: apply updates atomically
  for v_rec in
    select a.id, a.worker_id, a.shift_id, a.check_in_at,
           s.title as shift_title
    from public.applications a
    join public.shifts s on s.id = a.shift_id
    where a.id = any(p_application_ids)
      and a.status = 'accepted'
      and a.attendance_status in ('checked_in', 'check_out_pending')
  loop
    v_worked_mins := greatest(1, floor(extract(epoch from (v_time - v_rec.check_in_at)) / 60)::integer);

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

    perform public._create_notification(
      v_rec.worker_id,
      v_rec.shift_id,
      v_rec.id,
      'manual_check_out',
      'Shift Completed (Employer Check-out)',
      'Your employer recorded your check-out for "' || v_rec.shift_title || '". View your Shift Summary in My Shifts.'
    );

    v_count := v_count + 1;
  end loop;

  if v_count = 0 then
    raise exception 'No eligible checked-in workers were updated.';
  end if;

  return jsonb_build_object(
    'updated_count', v_count,
    'check_out_at', v_time
  );
end;
$$;

grant execute on function public.employer_manual_check_out(uuid[], timestamptz) to authenticated;

-- 5J. Employer Mark as Absent (Reopens +1 Slot & Surfaces Backup Pool)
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
      updated_at = v_now
  where id = p_application_id;

  -- Trigger sync_application_stats() automatically decrements slots_filled & reopens shift
  select slots_filled, status
    into v_filled_after, v_status_after
  from public.shifts
  where id = v_shift.id;

  select count(*) into v_backup_count
  from public.applications
  where shift_id = v_shift.id and status = 'pending';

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
-- 6. TIGHTEN DIRECT UPDATE RLS ON public.applications
--    All attendance, accept, and absent transitions must go through the
--    role-enforced SECURITY DEFINER RPCs above.
-- ============================================================================
drop policy if exists "Workers withdraw own; Employers accept/reject/complete" on public.applications;
drop policy if exists "Workers can withdraw own pending application" on public.applications;
drop policy if exists "Employers can reject pending applications" on public.applications;
drop policy if exists "Admins can update all applications" on public.applications;

create policy "Workers can withdraw own pending application"
  on public.applications for update
  to authenticated
  using (worker_id = auth.uid() and status = 'pending')
  with check (worker_id = auth.uid() and status = 'withdrawn' and attendance_status = 'not_started');

create policy "Employers can reject pending applications"
  on public.applications for update
  to authenticated
  using (
    exists (select 1 from public.shifts s where s.id = shift_id and s.employer_id = auth.uid())
    and status = 'pending'
  )
  with check (
    exists (select 1 from public.shifts s where s.id = shift_id and s.employer_id = auth.uid())
    and status = 'rejected'
  );

create policy "Admins can update all applications"
  on public.applications for update
  to authenticated
  using (public.is_admin())
  with check (public.is_admin());

-- ============================================================================
-- 7. UPDATE PUBLIC READ RPCs TO INCLUDE ATTENDANCE FIELDS
-- ============================================================================
drop function if exists public.get_shift_applicants_public(uuid);

create or replace function public.get_shift_applicants_public(p_shift_id uuid)
returns table (
  application_id        uuid,
  shift_id              uuid,
  worker_id             uuid,
  status                text,
  attendance_status     text,
  check_in_at           timestamptz,
  check_out_at          timestamptz,
  check_in_source       text,
  check_out_source      text,
  check_in_confirmed_at timestamptz,
  check_out_confirmed_at timestamptz,
  worked_minutes        integer,
  absent_marked_at      timestamptz,
  note                  text,
  applied_at            timestamptz,
  full_name             text,
  avatar_url            text,
  city                  text,
  skills                text[],
  languages             text[],
  has_bike              boolean,
  has_license           boolean,
  availability          text[],
  is_uni_student        boolean,
  university_name       text,
  is_verified           boolean,
  reliability_score     integer,
  rating_avg            numeric,
  review_count          integer,
  shifts_completed      integer,
  contact_whatsapp      text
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
    coalesce(nullif(p.whatsapp, ''), p.phone) as contact_whatsapp
  from public.applications a
  join public.shifts s on s.id = a.shift_id
  join public.profiles p on p.id = a.worker_id
  where a.shift_id = p_shift_id
    and (s.employer_id = auth.uid() or public.is_admin())
  order by a.applied_at desc;
$$;

grant execute on function public.get_shift_applicants_public(uuid) to authenticated;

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
      ) as shift
    from public.applications a
    join public.shifts s on s.id = a.shift_id
    left join public.profiles e on e.id = s.employer_id
    where a.worker_id = auth.uid()
  ) t;
$$;

grant execute on function public.get_my_applications_with_shift() to authenticated;

-- ============================================================================
-- 8. SUPABASE REALTIME FOR LIVE ATTENDANCE, NOTIFICATIONS & IN-APP CHAT
-- ============================================================================
alter table public.applications replica identity full;
alter table public.notifications replica identity full;
alter table public.shift_messages replica identity full;

do $$
declare
  v_tbl text;
begin
  foreach v_tbl in array array['applications', 'notifications', 'shift_messages'] loop
    if not exists (
      select 1
      from pg_publication_tables
      where pubname = 'supabase_realtime'
        and schemaname = 'public'
        and tablename = v_tbl
    ) then
      execute format('alter publication supabase_realtime add table public.%I', v_tbl);
    end if;
  end loop;
end $$;
