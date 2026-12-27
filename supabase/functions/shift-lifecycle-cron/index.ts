// EarnZI Edge Function: shift-lifecycle-cron
// Runs scheduled maintenance jobs every 5 minutes (POST only, requires CRON_SECRET):
// 1. Publishes expired Favorites-First shifts to Public
// 2. Fires T-3h "Confirm Attendance" prompts (Asia/Colombo)
// 3. Flags T-2h unconfirmed workers (or auto-releases + triggers Standby if enabled)
// 4. Retires ended shifts (expire_ended_shifts)
// 5. Auto-deletes eligible chat voice notes from private Storage (idempotent)

import { createClient, SupabaseClient } from 'https://esm.sh/@supabase/supabase-js@2';

interface ExpiredVoiceNote {
  message_id: string;
  audio_path: string;
  cleanup_reason: string;
}

function constantTimeEqual(a: string, b: string): boolean {
  const enc = new TextEncoder();
  const ab = enc.encode(a);
  const bb = enc.encode(b);
  if (ab.length !== bb.length) return false;
  let diff = 0;
  for (let i = 0; i < ab.length; i++) {
    diff |= ab[i] ^ bb[i];
  }
  return diff === 0;
}

function isNotFoundStorageError(err: unknown): boolean {
  const msg = String((err as { message?: string })?.message ?? err ?? '').toLowerCase();
  const status = Number(
    (err as { statusCode?: number | string; status?: number })?.statusCode ??
      (err as { status?: number })?.status ??
      0,
  );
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
    return { checked_count: 0, deleted_count: 0, failed_count: 0, error: fetchError.message };
  }

  const items = (rows ?? []) as ExpiredVoiceNote[];
  if (items.length === 0) {
    return { checked_count: 0, deleted_count: 0, failed_count: 0, error: null };
  }

  const bucket = supabase.storage.from('chat-voice-notes');
  const paths = items.map((r) => r.audio_path).filter((p): p is string => Boolean(p && p.trim()));
  const deletableIds: string[] = [];
  const failedPaths: string[] = [];

  for (const item of items) {
    if (!item.audio_path || !item.audio_path.trim()) {
      deletableIds.push(item.message_id);
    }
  }

  if (paths.length > 0) {
    const { data: removedList, error: batchErr } = await bucket.remove(paths);
    if (!batchErr && Array.isArray(removedList)) {
      const removedSet = new Set(
        removedList
          .map((o) => (typeof o?.name === 'string' ? o.name : ''))
          .filter((n) => n.length > 0),
      );
      for (const item of items) {
        if (!item.audio_path) continue;
        if (removedSet.has(item.audio_path)) {
          deletableIds.push(item.message_id);
        } else {
          // Verify individually in case key was already missing (404) vs transient error
          const { error: singleErr } = await bucket.remove([item.audio_path]);
          if (!singleErr || isNotFoundStorageError(singleErr)) {
            deletableIds.push(item.message_id);
          } else {
            failedPaths.push(item.audio_path);
          }
        }
      }
    } else {
      for (const item of items) {
        if (!item.audio_path) continue;
        const { error: singleErr } = await bucket.remove([item.audio_path]);
        if (!singleErr || isNotFoundStorageError(singleErr)) {
          deletableIds.push(item.message_id);
        } else {
          failedPaths.push(item.audio_path);
        }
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
    error: null,
  };
}

Deno.serve(async (req) => {
  // Mutating cron endpoint strictly requires POST
  if (req.method !== 'POST') {
    return new Response(JSON.stringify({ ok: false, error: 'Method not allowed' }), {
      status: 405,
      headers: { 'Content-Type': 'application/json' },
    });
  }

  // Mandatory fail-closed CRON_SECRET verification
  const expectedSecret = (Deno.env.get('CRON_SECRET') ?? '').trim();
  if (expectedSecret.length < 16) {
    console.error('shift-lifecycle-cron: CRON_SECRET is not configured');
    return new Response(JSON.stringify({ ok: false, error: 'Cron authentication not configured' }), {
      status: 500,
      headers: { 'Content-Type': 'application/json' },
    });
  }

  const provided = (
    req.headers.get('x-cron-secret') ??
    req.headers.get('authorization')?.replace(/^Bearer\s+/i, '') ??
    ''
  ).trim();
  if (!provided || !constantTimeEqual(provided, expectedSecret)) {
    return new Response(JSON.stringify({ ok: false, error: 'Unauthorized' }), {
      status: 401,
      headers: { 'Content-Type': 'application/json' },
    });
  }

  try {
    const supabaseUrl = Deno.env.get('SUPABASE_URL')!;
    const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
    const supabase = createClient(supabaseUrl, serviceRoleKey);

    // Run all 3 maintenance jobs independently so one failure never starves the others
    const [lifecycleRes, expireRes, voiceCleanup] = await Promise.all([
      supabase.rpc('process_shift_lifecycle_jobs'),
      supabase.rpc('expire_ended_shifts'),
      cleanupExpiredVoiceNotes(supabase),
    ]);

    const hasError = Boolean(
      lifecycleRes.error ||
        expireRes.error ||
        voiceCleanup.error ||
        voiceCleanup.mark_error ||
        (voiceCleanup.failed_count ?? 0) > 0,
    );

    return new Response(
      JSON.stringify({
        ok: !hasError,
        result: lifecycleRes.error ? null : lifecycleRes.data,
        lifecycle_error: lifecycleRes.error ? lifecycleRes.error.message : null,
        expired_shifts: expireRes.error ? null : expireRes.data,
        expire_error: expireRes.error ? expireRes.error.message : null,
        voice_notes_cleanup: voiceCleanup,
      }),
      {
        status: hasError ? 500 : 200,
        headers: { 'Content-Type': 'application/json' },
      },
    );
  } catch (err) {
    console.error('shift-lifecycle-cron error:', err);
    return new Response(
      JSON.stringify({ ok: false, error: 'Internal cron execution error' }),
      { status: 500, headers: { 'Content-Type': 'application/json' } },
    );
  }
});
