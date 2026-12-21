/**
 * EarnZI — Cloudflare R2 Storage Worker
 * Zero external dependencies: works via Wrangler deploy OR Cloudflare Dashboard Quick Edit.
 *
 * Buckets required (bind in Worker Settings -> Bindings):
 *   - PUBLIC_BUCKET  -> earnzi-public  (Public R2.dev / Custom CDN URL enabled)
 *   - PRIVATE_BUCKET -> earnzi-private (100% Private! Stores NIC Front/Back, Student ID, BR permanently)
 *
 * Environment Variables required (Worker Settings -> Variables):
 *   - SUPABASE_URL       e.g. https://xxxx.supabase.co
 *   - SUPABASE_ANON_KEY  e.g. eyJhbGci...
 *   - PUBLIC_CDN_URL     e.g. https://pub-xxxx.r2.dev (no trailing slash)
 */

const CORS_HEADERS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, POST, PUT, OPTIONS',
  'Access-Control-Allow-Headers': 'Authorization, Content-Type, X-Doc-Type',
};

const ALLOWED_IMAGE_TYPES = new Set([
  'image/jpeg',
  'image/jpg',
  'image/png',
  'image/webp',
  'application/pdf',
]);

const ALLOWED_DOC_TYPES = new Set([
  'nic_front',
  'nic_back',
  'student_id',
  'br_doc',
]);

function jsonResponse(data, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: {
      'Content-Type': 'application/json',
      ...CORS_HEADERS,
    },
  });
}

function getExtension(contentType) {
  switch (contentType) {
    case 'image/png': return 'png';
    case 'image/webp': return 'webp';
    case 'application/pdf': return 'pdf';
    default: return 'jpg';
  }
}

async function verifySupabaseUser(request, env) {
  const authHeader = request.headers.get('Authorization') || '';
  if (!authHeader.startsWith('Bearer ')) {
    return null;
  }
  const token = authHeader.slice(7).trim();
  if (!token) return null;

  const resp = await fetch(`${env.SUPABASE_URL}/auth/v1/user`, {
    headers: {
      Authorization: `Bearer ${token}`,
      apikey: env.SUPABASE_ANON_KEY,
    },
  });
  if (!resp.ok) return null;
  const user = await resp.json();
  return { user, token };
}

async function isSupabaseAdmin(userId, token, env) {
  const resp = await fetch(
    `${env.SUPABASE_URL}/rest/v1/profiles?id=eq.${encodeURIComponent(userId)}&select=role`,
    {
      headers: {
        Authorization: `Bearer ${token}`,
        apikey: env.SUPABASE_ANON_KEY,
      },
    }
  );
  if (!resp.ok) return false;
  const rows = await resp.json();
  return Array.isArray(rows) && rows.length > 0 && rows[0].role === 'admin';
}

export default {
  async fetch(request, env) {
    if (request.method === 'OPTIONS') {
      return new Response(null, { status: 204, headers: CORS_HEADERS });
    }

    const url = new URL(request.url);
    const path = url.pathname;

    // Health check
    if (path === '/' || path === '/health') {
      return jsonResponse({ service: 'EarnZI R2 Storage Worker', status: 'ok' });
    }

    // All upload & private document endpoints require valid Supabase Auth JWT
    const auth = await verifySupabaseUser(request, env);
    if (!auth) {
      return jsonResponse({ error: 'Unauthorized: valid Supabase session required' }, 401);
    }

    const userId = auth.user.id;

    // ------------------------------------------------------------------------
    // 1. PUBLIC IMAGE UPLOAD (Profile Avatars, Job Banners) -> earnzi-public
    // ------------------------------------------------------------------------
    if (path === '/upload/public' && (request.method === 'POST' || request.method === 'PUT')) {
      const contentType = (request.headers.get('Content-Type') || 'image/jpeg').split(';')[0].trim().toLowerCase();
      if (!ALLOWED_IMAGE_TYPES.has(contentType) || contentType === 'application/pdf') {
        return jsonResponse({ error: 'Only JPG, PNG, or WebP images allowed' }, 400);
      }

      const body = await request.arrayBuffer();
      if (body.byteLength === 0 || body.byteLength > 3 * 1024 * 1024) {
        return jsonResponse({ error: 'File must be under 3 MB' }, 400);
      }

      const ext = getExtension(contentType);
      const key = `avatars/${userId}/${Date.now()}.${ext}`;

      await env.PUBLIC_BUCKET.put(key, body, {
        httpMetadata: {
          contentType,
          cacheControl: 'public, max-age=31536000',
        },
      });

      const base = (env.PUBLIC_CDN_URL || '').replace(/\/+$/, '');
      return jsonResponse({
        ok: true,
        key,
        url: `${base}/${key}`,
      });
    }

    // ------------------------------------------------------------------------
    // 2. PRIVATE VERIFICATION DOC UPLOAD (NIC Front/Back, Uni ID, BR) -> earnzi-private
    //    Stored permanently (NO auto-delete), 100% locked from public access.
    // ------------------------------------------------------------------------
    if (path === '/upload/private' && (request.method === 'POST' || request.method === 'PUT')) {
      const docType = (request.headers.get('X-Doc-Type') || '').trim().toLowerCase();
      if (!ALLOWED_DOC_TYPES.has(docType)) {
        return jsonResponse({
          error: 'Invalid X-Doc-Type header. Use nic_front, nic_back, student_id, or br_doc',
        }, 400);
      }

      const contentType = (request.headers.get('Content-Type') || 'image/jpeg').split(';')[0].trim().toLowerCase();
      if (!ALLOWED_IMAGE_TYPES.has(contentType)) {
        return jsonResponse({ error: 'Only JPG, PNG, WebP, or PDF allowed' }, 400);
      }

      const body = await request.arrayBuffer();
      if (body.byteLength === 0 || body.byteLength > 5 * 1024 * 1024) {
        return jsonResponse({ error: 'File must be under 5 MB' }, 400);
      }

      const ext = getExtension(contentType);
      const key = `verification/${userId}/${docType}_${Date.now()}.${ext}`;

      await env.PRIVATE_BUCKET.put(key, body, {
        httpMetadata: {
          contentType,
          cacheControl: 'private, no-store',
        },
        customMetadata: {
          uploadedBy: userId,
          docType,
          uploadedAt: new Date().toISOString(),
        },
      });

      return jsonResponse({ ok: true, key });
    }

    // ------------------------------------------------------------------------
    // 3. SECURE PRIVATE DOC VIEWER (Admin ONLY, or Owner viewing own doc)
    // ------------------------------------------------------------------------
    if (path === '/private-doc' && request.method === 'GET') {
      const key = url.searchParams.get('key') || '';
      if (!key || key.includes('..')) {
        return jsonResponse({ error: 'Invalid key' }, 400);
      }

      const isOwner = key.startsWith(`verification/${userId}/`);
      const admin = isOwner ? false : await isSupabaseAdmin(userId, auth.token, env);

      if (!isOwner && !admin) {
        return jsonResponse({ error: 'Forbidden: Admin access required' }, 403);
      }

      const obj = await env.PRIVATE_BUCKET.get(key);
      if (!obj) {
        return jsonResponse({ error: 'Document not found' }, 404);
      }

      const headers = new Headers(CORS_HEADERS);
      obj.writeHttpMetadata(headers);
      headers.set('Cache-Control', 'private, no-store');
      return new Response(obj.body, { headers });
    }

    return jsonResponse({ error: 'Not found' }, 404);
  },
};
