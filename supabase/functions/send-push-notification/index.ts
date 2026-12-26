// EarnZI Edge Function: send-push-notification
// Triggered by a Supabase Database Webhook on INSERT into `public.notifications`.
// Delivers FCM HTTP v1 push notifications using FIREBASE_SERVICE_ACCOUNT_JSON secret.
// Requires WEBHOOK_SECRET env var + matching `x-webhook-secret` header (fail-closed).

import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

interface NotificationRecord {
  id?: string;
  user_id: string;
  shift_id?: string | null;
  application_id?: string | null;
  type: string;
  title: string;
  body?: string;
}

interface ServiceAccount {
  project_id: string;
  client_email: string;
  private_key: string;
}

let cachedAccessToken: { token: string; expiresAtMs: number; clientEmail: string } | null = null;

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

function base64UrlEncode(data: Uint8Array | string): string {
  const bytes = typeof data === 'string' ? new TextEncoder().encode(data) : data;
  let binary = '';
  for (const b of bytes) binary += String.fromCharCode(b);
  return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

async function getFirebaseAccessToken(sa: ServiceAccount): Promise<string> {
  const nowMs = Date.now();
  if (
    cachedAccessToken &&
    cachedAccessToken.clientEmail === sa.client_email &&
    nowMs < cachedAccessToken.expiresAtMs - 120_000
  ) {
    return cachedAccessToken.token;
  }

  const now = Math.floor(nowMs / 1000);
  const header = base64UrlEncode(JSON.stringify({ alg: 'RS256', typ: 'JWT' }));
  const claimSet = base64UrlEncode(
    JSON.stringify({
      iss: sa.client_email,
      scope: 'https://www.googleapis.com/auth/firebase.messaging',
      aud: 'https://oauth2.googleapis.com/token',
      iat: now,
      exp: now + 3600,
    }),
  );

  const unsigned = `${header}.${claimSet}`;
  const normalizedPem = sa.private_key.replace(/\\n/g, '\n');
  const pemBody = normalizedPem
    .replace(/-----BEGIN PRIVATE KEY-----/g, '')
    .replace(/-----END PRIVATE KEY-----/g, '')
    .replace(/\s+/g, '');

  const keyBytes = Uint8Array.from(atob(pemBody), (c) => c.charCodeAt(0));
  const cryptoKey = await crypto.subtle.importKey(
    'pkcs8',
    keyBytes.buffer,
    { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' },
    false,
    ['sign'],
  );

  const sigBuffer = await crypto.subtle.sign(
    'RSASSA-PKCS1-v1_5',
    cryptoKey,
    new TextEncoder().encode(unsigned),
  );
  const jwt = `${unsigned}.${base64UrlEncode(new Uint8Array(sigBuffer))}`;

  const tokenRes = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
      assertion: jwt,
    }),
  });

  if (!tokenRes.ok) {
    throw new Error(`OAuth token exchange failed (${tokenRes.status})`);
  }
  const tokenJson = await tokenRes.json();
  const accessToken = tokenJson.access_token as string;
  const expiresInSec = Number(tokenJson.expires_in ?? 3600);
  cachedAccessToken = {
    token: accessToken,
    expiresAtMs: nowMs + expiresInSec * 1000,
    clientEmail: sa.client_email,
  };
  return accessToken;
}

function isUnregisteredFcmError(status: number, bodyText: string): boolean {
  if (status === 404) return true;
  try {
    const parsed = JSON.parse(bodyText);
    const errCode = parsed?.error?.status;
    if (errCode === 'NOT_FOUND') return true;
    const details = parsed?.error?.details;
    if (Array.isArray(details)) {
      for (const d of details) {
        if (d?.errorCode === 'UNREGISTERED') return true;
      }
    }
  } catch {
    if (bodyText.includes('UNREGISTERED')) return true;
  }
  return false;
}

// Only genuinely urgent alerts (personal chat + time-sensitive shift/payment alerts)
// trigger native OS heads-up FCM pushes. Routine/non-urgent notifications remain
// quiet inside the in-app Notifications Page and Bell badge.
const URGENT_PUSH_TYPES = new Set([
  // Personal In-App Chat (text & voice notes)
  'shift_message',
  // Booking, Cancellations & Standby
  'application_accepted',
  'backup_accepted',
  'instant_booked',
  'standby_urgent_shift',
  'standby_accepted',
  'standby_response',
  'standby_filled',
  'favorite_shift_invite',
  'shift_cancelled',
  'booking_removed',
  'worker_cancelled',
  // Attendance, No-Show Prevention & Time confirmation
  'confirm_attendance_t3h',
  'unconfirmed_no_show_risk',
  'released_unconfirmed',
  'auto_released_standby',
  'marked_absent',
  'check_in_requested',
  'check_out_requested',
  'time_confirmation',
  'time_disputed',
  'absence_disputed',
  // Payments & Disputes
  'payment_received',
  'payment_issue_reported',
  'payment_issue_resolved',
]);

Deno.serve(async (req) => {
  if (req.method !== 'POST') {
    return new Response(JSON.stringify({ ok: false, error: 'Method not allowed' }), {
      status: 405,
      headers: { 'Content-Type': 'application/json' },
    });
  }

  // Mandatory fail-closed webhook secret check (prevents anon-key spoofing)
  const expectedSecret = (Deno.env.get('WEBHOOK_SECRET') ?? '').trim();
  if (expectedSecret.length < 16) {
    console.error('send-push-notification: WEBHOOK_SECRET is not configured');
    return new Response(JSON.stringify({ ok: false, error: 'Webhook authentication not configured' }), {
      status: 500,
      headers: { 'Content-Type': 'application/json' },
    });
  }

  const providedSecret = (req.headers.get('x-webhook-secret') ?? '').trim();
  if (!providedSecret || !constantTimeEqual(providedSecret, expectedSecret)) {
    return new Response(JSON.stringify({ ok: false, error: 'Unauthorized' }), {
      status: 401,
      headers: { 'Content-Type': 'application/json' },
    });
  }

  try {
    const payload = await req.json();
    const record: NotificationRecord | undefined = payload?.record ?? payload;

    if (!record?.user_id || !record?.title) {
      return new Response(JSON.stringify({ ok: true, skipped: 'missing_record' }), {
        headers: { 'Content-Type': 'application/json' },
      });
    }

    if (!URGENT_PUSH_TYPES.has(record.type)) {
      return new Response(
        JSON.stringify({ ok: true, skipped: 'non_urgent_type', type: record.type }),
        { headers: { 'Content-Type': 'application/json' } },
      );
    }

    const saRaw = Deno.env.get('FIREBASE_SERVICE_ACCOUNT_JSON');
    if (!saRaw || saRaw.trim().length < 20) {
      return new Response(
        JSON.stringify({ ok: true, skipped: 'fcm_not_configured' }),
        { headers: { 'Content-Type': 'application/json' } },
      );
    }

    const supabaseUrl = Deno.env.get('SUPABASE_URL')!;
    const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
    const supabase = createClient(supabaseUrl, serviceRoleKey);

    const { data: profile, error: profErr } = await supabase
      .from('profiles')
      .select('fcm_token')
      .eq('id', record.user_id)
      .maybeSingle();

    if (profErr || !profile?.fcm_token) {
      return new Response(
        JSON.stringify({ ok: true, skipped: 'no_fcm_token' }),
        { headers: { 'Content-Type': 'application/json' } },
      );
    }

    const sa: ServiceAccount = JSON.parse(saRaw);
    const accessToken = await getFirebaseAccessToken(sa);

    const fcmRes = await fetch(
      `https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`,
      {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${accessToken}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          message: {
            token: profile.fcm_token,
            notification: {
              title: record.title,
              body: record.body ?? '',
            },
            data: {
              notification_id: record.id ?? '',
              type: record.type ?? 'general',
              shift_id: record.shift_id ?? '',
              application_id: record.application_id ?? '',
              title: record.title ?? '',
              body: record.body ?? '',
            },
            android: {
              priority: 'high',
              notification: {
                channel_id: 'earnzi_urgent_alerts',
                sound: 'default',
                default_sound: true,
                default_vibrate_timings: true,
                notification_priority: 'PRIORITY_MAX',
              },
            },
          },
        }),
      },
    );

    const fcmBody = await fcmRes.text();

    // Clean up dead/uninstalled FCM tokens with a CAS guard so a refreshed token is never cleared
    if (!fcmRes.ok && isUnregisteredFcmError(fcmRes.status, fcmBody)) {
      await supabase
        .from('profiles')
        .update({ fcm_token: null })
        .eq('id', record.user_id)
        .eq('fcm_token', profile.fcm_token);
      return new Response(
        JSON.stringify({ ok: true, skipped: 'stale_token_cleared', status: fcmRes.status }),
        { status: 200, headers: { 'Content-Type': 'application/json' } },
      );
    }

    return new Response(
      JSON.stringify({ ok: fcmRes.ok, status: fcmRes.status }),
      {
        status: fcmRes.ok ? 200 : 502,
        headers: { 'Content-Type': 'application/json' },
      },
    );
  } catch (err) {
    console.error('send-push-notification error:', err);
    return new Response(
      JSON.stringify({ ok: false, error: 'Internal push delivery error' }),
      {
        status: 500,
        headers: { 'Content-Type': 'application/json' },
      },
    );
  }
});
