// EarnZI Edge Function: send-push-notification
// Triggered by a Supabase Database Webhook on INSERT into `public.notifications`.
// Delivers FCM HTTP v1 push notifications using FIREBASE_SERVICE_ACCOUNT_JSON secret.
// Gracefully skips if FCM is not configured or the user has no saved fcm_token.

import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

interface NotificationRecord {
  id: string;
  user_id: string;
  shift_id?: string | null;
  application_id?: string | null;
  type: string;
  title: string;
  body: string;
}

interface ServiceAccount {
  project_id: string;
  client_email: string;
  private_key: string;
}

function base64UrlEncode(data: Uint8Array | string): string {
  const bytes = typeof data === 'string' ? new TextEncoder().encode(data) : data;
  let binary = '';
  for (const b of bytes) binary += String.fromCharCode(b);
  return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

async function getFirebaseAccessToken(sa: ServiceAccount): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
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
  const pemBody = sa.private_key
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
    throw new Error(`OAuth token error: ${await tokenRes.text()}`);
  }
  const tokenJson = await tokenRes.json();
  return tokenJson.access_token as string;
}

Deno.serve(async (req) => {
  if (req.method !== 'POST') {
    return new Response(JSON.stringify({ ok: false, error: 'Method not allowed' }), {
      status: 405,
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

    // Only genuinely urgent alerts (personal chat + time-sensitive shift/payment alerts)
    // trigger native OS heads-up FCM pushes. Routine/non-urgent notifications remain
    // quiet inside the in-app Notifications Page and Bell badge.
    const URGENT_PUSH_TYPES = new Set([
      // Personal In-App Chat (text & voice notes)
      'shift_message',
      // Booking & Standby
      'application_accepted',
      'backup_accepted',
      'instant_booked',
      'standby_urgent_shift',
      'standby_accepted',
      'standby_response',
      'favorite_shift_invite',
      'shift_cancelled',
      // Attendance & Time confirmation
      'confirm_attendance_t3h',
      'unconfirmed_no_show_risk',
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

    if (!URGENT_PUSH_TYPES.has(record.type)) {
      return new Response(
        JSON.stringify({ ok: true, skipped: 'non_urgent_type', type: record.type }),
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
    return new Response(
      JSON.stringify({ ok: fcmRes.ok, status: fcmRes.status, fcm: fcmBody }),
      {
        status: fcmRes.ok ? 200 : 502,
        headers: { 'Content-Type': 'application/json' },
      },
    );
  } catch (err) {
    return new Response(
      JSON.stringify({ ok: false, error: String(err) }),
      {
        status: 500,
        headers: { 'Content-Type': 'application/json' },
      },
    );
  }
});
