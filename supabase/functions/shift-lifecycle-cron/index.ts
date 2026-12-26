// EarnZI Edge Function: shift-lifecycle-cron
// Runs scheduled maintenance jobs every 5 minutes:
// 1. Publishes expired Favorites-First shifts to Public
// 2. Fires T-3h "Confirm Attendance" prompts (Asia/Colombo)
// 3. Flags T-2h unconfirmed workers (or auto-releases + triggers Standby if enabled)
// 4. Retires ended shifts (expire_ended_shifts)
// 5. Auto-deletes eligible chat voice notes from private Storage (idempotent)
//
// Can be triggered via pg_cron + pg_net, GitHub Actions schedule, or manual invoke.

import { createClient, SupabaseClient } from 'https://esm.sh/@supabase/supabase-js@2';

interface ExpiredVoiceNote {
  message_id: string;
  audio_path: string;
  cleanup_reason: string;
}

function isNotFoundStorageError(err: unknown): boolean {
  const msg = String((err as { message?: string })?.message ?? err ?? '').toLowerCase();
  const status = Number((err as { statusCode?: number | string; status?: number })?.statusCode ??
    (err as { status?: number })?.status ?? 0);
  return (
    status === 404 ||
    msg.includes('not found') ||
    msg.includes('nosuchkey') ||
    msg.includes('does not exist')
  );
}

async function cleanupExpiredVoiceNotes(supabase: SupabaseClient) {
  const { data: rows, error: fetchError } = await supabase.rpc('get_expired_voice_notes', {
    p_limit: 100,
  });

  if (fetchError) {
    return { deleted_count: 0, error: fetchError.message };
  }

  const items = (rows ?? []) as ExpiredVoiceNote[];
  if (items.length === 0) {
    return { deleted_count: 0, checked_count: 0 };
  }

  const bucket = supabase.storage.from('chat-voice-notes');
  const paths = items.map((r) => r.audio_path).filter((p) => Boolean(p));
  const deletableIds: string[] = [];
  const failedPaths: string[] = [];

  // Attempt batch delete first (Supabase Storage remove is idempotent for missing keys)
  const { error: batchErr } = await bucket.remove(paths);
  if (!batchErr) {
    for (const item of items) {
      deletableIds.push(item.message_id);
    }
  } else {
    // Fallback to per-file removal so one transient error never blocks other files,
    // and already-missing files (404/Not Found) are still marked deleted cleanly.
    for (const item of items) {
      if (!item.audio_path) {
        deletableIds.push(item.message_id);
        continue;
      }
      const { error: singleErr } = await bucket.remove([item.audio_path]);
      if (!singleErr || isNotFoundStorageError(singleErr)) {
        deletableIds.push(item.message_id);
      } else {
        failedPaths.push(item.audio_path);
      }
    }
  }

  let markedCount = 0;
  let markError: string | null = null;
  if (deletableIds.length > 0) {
    const { data: marked, error: mErr } = await supabase.rpc('mark_voice_notes_deleted', {
      p_message_ids: deletableIds,
    });
    if (mErr) {
      markError = mErr.message;
    } else {
      markedCount = Number(marked ?? deletableIds.length);
    }
  }

  return {
    checked_count: items.length,
    deleted_count: markedCount,
    failed_count: failedPaths.length,
    mark_error: markError,
  };
}

Deno.serve(async (req) => {
  if (req.method !== 'POST' && req.method !== 'GET') {
    return new Response(JSON.stringify({ ok: false, error: 'Method not allowed' }), {
      status: 405,
      headers: { 'Content-Type': 'application/json' },
    });
  }

  // Optional shared secret check when CRON_SECRET is configured in Edge Function secrets
  const expectedSecret = Deno.env.get('CRON_SECRET');
  if (expectedSecret && expectedSecret.trim().length > 0) {
    const provided =
      req.headers.get('x-cron-secret') ??
      req.headers.get('authorization')?.replace(/^Bearer\s+/i, '');
    if (provided !== expectedSecret) {
      return new Response(JSON.stringify({ ok: false, error: 'Unauthorized' }), {
        status: 401,
        headers: { 'Content-Type': 'application/json' },
      });
    }
  }

  try {
    const supabaseUrl = Deno.env.get('SUPABASE_URL')!;
    const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
    const supabase = createClient(supabaseUrl, serviceRoleKey);

    const { data, error } = await supabase.rpc('process_shift_lifecycle_jobs');
    if (error) {
      return new Response(
        JSON.stringify({ ok: false, error: error.message }),
        { status: 500, headers: { 'Content-Type': 'application/json' } },
      );
    }

    // Retire shifts that have already ended (Design Upgrade P0). Non-fatal if the
    // migration 20261228_design_upgrade_p0.sql has not been applied yet.
    const { data: expired, error: expireError } = await supabase.rpc('expire_ended_shifts');

    // Clean up payment-finalized & expired chat voice notes (non-fatal if migration
    // 20261230_chat_voice_notes.sql has not been applied yet).
    const voiceCleanup = await cleanupExpiredVoiceNotes(supabase);

    return new Response(
      JSON.stringify({
        ok: true,
        result: data,
        expired_shifts: expireError ? null : expired,
        expire_error: expireError ? expireError.message : null,
        voice_notes_cleanup: voiceCleanup,
      }),
      { headers: { 'Content-Type': 'application/json' } },
    );
  } catch (err) {
    return new Response(
      JSON.stringify({ ok: false, error: String(err) }),
      { status: 500, headers: { 'Content-Type': 'application/json' } },
    );
  }
});
