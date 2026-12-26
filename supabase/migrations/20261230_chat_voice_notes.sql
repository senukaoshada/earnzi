-- ============================================================================
-- EarnZI Migration: In-App Chat Voice Notes (Android APK + Web)
-- 100% Free-Tier (Supabase Storage + Realtime + shift-lifecycle-cron + FCM)
-- Strict Participant-Only Private Bucket, Payment-Linked Auto-Delete,
-- Dispute Protection, and Scheduled End-Time Anchored Safety Fallback.
-- Safe to re-run (idempotent).
-- ============================================================================

-- ============================================================================
-- 1. EXTEND public.shift_messages FOR VOICE NOTES (BACKWARD COMPATIBLE)
-- ============================================================================
alter table public.shift_messages
  add column if not exists message_type text not null default 'text',
  add column if not exists audio_path text,
  add column if not exists audio_mime text,
  add column if not exists audio_duration_sec integer,
  add column if not exists audio_deleted_at timestamptz;

alter table public.shift_messages
  drop constraint if exists shift_messages_message_type_check;
alter table public.shift_messages
  add constraint shift_messages_message_type_check
  check (message_type in ('text', 'voice'));

alter table public.shift_messages
  drop constraint if exists shift_messages_audio_duration_check;
alter table public.shift_messages
  add constraint shift_messages_audio_duration_check
  check (
    audio_duration_sec is null
    or (audio_duration_sec >= 1 and audio_duration_sec <= 60)
  );

-- Replace strict text-only body check with type-aware content validation
alter table public.shift_messages
  drop constraint if exists shift_messages_body_check;
alter table public.shift_messages
  drop constraint if exists shift_messages_content_check;
alter table public.shift_messages
  add constraint shift_messages_content_check
  check (
    (
      message_type = 'text'
      and char_length(trim(body)) > 0
      and char_length(body) <= 1000
    )
    or (
      message_type = 'voice'
      and char_length(body) <= 200
      and audio_duration_sec is not null
      and audio_duration_sec between 1 and 60
      and (audio_path is not null or audio_deleted_at is not null)
    )
  );

-- Fast partial index for scheduled voice note cleanup
create index if not exists idx_shift_messages_active_voice
  on public.shift_messages (application_id, created_at)
  where message_type = 'voice'
    and audio_deleted_at is null
    and audio_path is not null;

-- Ensure Realtime broadcasts full rows on UPDATE (e.g. when audio_deleted_at is set)
alter table public.shift_messages replica identity full;

-- ============================================================================
-- 2. UPDATE CHAT NOTIFICATION TRIGGER FOR VOICE NOTE PREVIEWS
-- ============================================================================
create or replace function public.notify_on_shift_message()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_sender_name text;
  v_shift_title text;
  v_preview     text;
begin
  select coalesce(nullif(business_name, ''), nullif(full_name, ''), 'EarnZI User')
    into v_sender_name
  from public.profiles where id = new.sender_id;

  select title into v_shift_title
  from public.shifts where id = new.shift_id;

  if new.message_type = 'voice' then
    v_preview := 'Sent a voice note';
  else
    v_preview := left(trim(new.body), 120);
  end if;

  perform public._create_notification(
    new.recipient_id,
    new.shift_id,
    new.application_id,
    'shift_message',
    coalesce(v_sender_name, 'New message') || ' • ' || coalesce(v_shift_title, 'Shift Chat'),
    v_preview
  );
  return new;
end;
$$;

-- ============================================================================
-- 3. PRIVATE SUPABASE STORAGE BUCKET & STRICT PARTICIPANT-ONLY RLS
--    Path convention: <application_id>/<message_uuid>.<ext>
--    Max 512 KB per voice note (60s @ 24-32 kbps mono is ~180-240 KB).
-- ============================================================================
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'chat-voice-notes',
  'chat-voice-notes',
  false,
  524288,
  array[
    'audio/mp4',
    'audio/aac',
    'audio/m4a',
    'audio/x-m4a',
    'audio/webm',
    'audio/ogg',
    'audio/mpeg'
  ]
)
on conflict (id) do update
set public = false,
    file_size_limit = 524288,
    allowed_mime_types = excluded.allowed_mime_types;

-- Helper: checks whether auth.uid() is strictly the Worker or Employer
-- participating in the given application's chat.
create or replace function public.is_chat_participant(p_application_id_text text)
returns boolean
language plpgsql
stable
security definer
set search_path = public, extensions
as $$
declare
  v_uid    uuid := auth.uid();
  v_app_id uuid;
begin
  if v_uid is null or p_application_id_text is null or trim(p_application_id_text) = '' then
    return false;
  end if;

  begin
    v_app_id := trim(p_application_id_text)::uuid;
  exception
    when invalid_text_representation then
      return false;
  end;

  return exists (
    select 1
    from public.applications a
    join public.shifts s on s.id = a.shift_id
    where a.id = v_app_id
      and (a.worker_id = v_uid or s.employer_id = v_uid)
  );
end;
$$;

revoke all on function public.is_chat_participant(text) from public;
grant execute on function public.is_chat_participant(text) to authenticated;

-- Strict participant-only INSERT & SELECT on chat-voice-notes bucket.
-- No UPDATE or DELETE policy for authenticated users so dispute evidence
-- cannot be tampered with; automated cleanup runs via service_role.
drop policy if exists "Chat participants upload voice notes" on storage.objects;
create policy "Chat participants upload voice notes"
  on storage.objects for insert
  to authenticated
  with check (
    bucket_id = 'chat-voice-notes'
    and array_length(storage.foldername(name), 1) = 1
    and public.is_chat_participant((storage.foldername(name))[1])
  );

drop policy if exists "Chat participants read voice notes" on storage.objects;
create policy "Chat participants read voice notes"
  on storage.objects for select
  to authenticated
  using (
    bucket_id = 'chat-voice-notes'
    and array_length(storage.foldername(name), 1) = 1
    and public.is_chat_participant((storage.foldername(name))[1])
  );

-- ============================================================================
-- 4. PAYMENT-LINKED AUTO-DELETE & DISPUTE-PROTECTED CLEANUP RPCs (service_role)
-- ============================================================================

-- Ensure _parse_shift_end_ts exists even if migration 20261228 was not yet run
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
      v_ts := v_ts + interval '1 day';
    end if;
  end if;
  return v_ts;
exception
  when others then
    return null;
end;
$$;

-- Returns voice note rows eligible for storage deletion while strictly
-- protecting any booking with an active payment dispute (`issue_reported`).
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
        or a.status in ('rejected', 'withdrawn', 'no_show', 'absent')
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
    -- STRICT DISPUTE PROTECTION: never delete while an issue is active
    and coalesce(e.payment_status, '') <> 'issue_reported'
    and (
      -- Rule 1: Cash payment finalized (Paid + Cash receipt confirmed/closed)
      (
        e.payment_status = 'paid'
        and e.payment_method = 'cash'
        and e.cash_receipt_dismissed_at is not null
      )
      -- Rule 2: Bank Transfer 48h Report Issue window closed (or dispute resolved)
      or (
        e.payment_status = 'paid'
        and e.payment_method = 'bank_transfer'
        and (
          (e.paid_at is not null and now() > (e.paid_at + interval '48 hours'))
          or e.issue_resolved_at is not null
        )
      )
      -- Rule 3: Safety fallback for cancelled shifts or rejected/unbooked applicants (7 days)
      or (
        (s.status = 'cancelled' or a.status in ('rejected', 'withdrawn', 'no_show', 'absent'))
        and m.created_at < now() - interval '7 days'
      )
      -- Rule 4: Safety fallback for uncompleted/abandoned chats (14 days AFTER shift's scheduled end time)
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

revoke all on function public.get_expired_voice_notes(integer) from public;
grant execute on function public.get_expired_voice_notes(integer) to service_role;

-- Marks voice note rows cleanly deleted AFTER Storage removal succeeds
-- (or when the file is already absent in Storage).
create or replace function public.mark_voice_notes_deleted(
  p_message_ids uuid[]
)
returns integer
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_updated integer := 0;
begin
  if p_message_ids is null or cardinality(p_message_ids) = 0 then
    return 0;
  end if;

  update public.shift_messages
  set audio_deleted_at = now(),
      audio_path = null
  where id = any(p_message_ids)
    and message_type = 'voice'
    and audio_deleted_at is null;

  get diagnostics v_updated = row_count;
  return v_updated;
end;
$$;

revoke all on function public.mark_voice_notes_deleted(uuid[]) from public;
grant execute on function public.mark_voice_notes_deleted(uuid[]) to service_role;
