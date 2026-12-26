// EarnZI Edge Function: shift-lifecycle-cron
// Runs public.process_shift_lifecycle_jobs() on a schedule (every 5 minutes):
// 1. Publishes expired Favorites-First shifts to Public
// 2. Fires T-3h "Confirm Attendance" prompts (Asia/Colombo)
// 3. Flags T-2h unconfirmed workers (or auto-releases + triggers Standby if enabled)
//
// Can be triggered via pg_cron + pg_net, GitHub Actions schedule, or manual invoke.

import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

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

    return new Response(
      JSON.stringify({
        ok: true,
        result: data,
        expired_shifts: expireError ? null : expired,
        expire_error: expireError ? expireError.message : null,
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
