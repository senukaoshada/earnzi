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

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const PRIVATE_KEY_RE =
  /^verification\/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\/(nic_front|nic_back|student_id|br_doc)_[a-zA-Z0-9_-]+\.(jpg|png|webp|pdf)$/i;

function getCorsHeaders(request, env) {
  const origin = request.headers.get('Origin') || '';
  const extraOrigins = (env.ALLOWED_ORIGINS || '')
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean);
  const allowed =
    origin === 'https://earnzi.pages.dev' ||
    origin.endsWith('.earnzi.pages.dev') ||
    origin.startsWith('http://localhost:') ||
    origin.startsWith('http://127.0.0.1:') ||
    extraOrigins.includes(origin);

  const headers = {
    'Access-Control-Allow-Methods': 'GET, POST, PUT, OPTIONS',
    'Access-Control-Allow-Headers': 'Authorization, Content-Type, X-Doc-Type',
    'Vary': 'Origin',
  };
  if (allowed) {
    headers['Access-Control-Allow-Origin'] = origin;
  }
  return headers;
}

function jsonResponse(request, env, data, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: {
      'Content-Type': 'application/json',
      'X-Content-Type-Options': 'nosniff',
      ...getCorsHeaders(request, env),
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

/**
 * Verifies actual file magic bytes against declared Content-Type to block
 * disguised HTML/SVG/JS uploads.
 */
function matchesMagicBytes(buf, contentType) {
  const b = new Uint8Array(buf);
  if (b.length < 4) return false;
  if (contentType === 'image/jpeg' || contentType === 'image/jpg') {
    return b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff;
  }
  if (contentType === 'image/png') {
    return (
      b.length >= 8 &&
      b[0] === 0x89 &&
      b[1] === 0x50 &&
      b[2] === 0x4e &&
      b[3] === 0x47 &&
      b[4] === 0x0d &&
      b[5] === 0x0a &&
      b[6] === 0x1a &&
      b[7] === 0x0a
    );
  }
  if (contentType === 'image/webp') {
    return (
      b.length >= 12 &&
      b[0] === 0x52 &&
      b[1] === 0x49 &&
      b[2] === 0x46 &&
      b[3] === 0x46 &&
      b[8] === 0x57 &&
      b[9] === 0x45 &&
      b[10] === 0x42 &&
      b[11] === 0x50
    );
  }
  if (contentType === 'application/pdf') {
    return b[0] === 0x25 && b[1] === 0x50 && b[2] === 0x44 && b[3] === 0x46;
  }
  return false;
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
  if (!user || typeof user.id !== 'string' || !UUID_RE.test(user.id)) {
    return null;
  }
  return { user, token };
}

async function getProfileRoleAndBan(userId, token, env) {
  const resp = await fetch(
    `${env.SUPABASE_URL}/rest/v1/profiles?id=eq.${encodeURIComponent(userId)}&select=role,is_banned`,
    {
      headers: {
        Authorization: `Bearer ${token}`,
        apikey: env.SUPABASE_ANON_KEY,
      },
    }
  );
  if (!resp.ok) return { isAdmin: false, isBanned: false };
  const rows = await resp.json();
  if (!Array.isArray(rows) || rows.length === 0) {
    return { isAdmin: false, isBanned: false };
  }
  return {
    isAdmin: rows[0].role === 'admin',
    isBanned: rows[0].is_banned === true,
  };
}

export default {
  async fetch(request, env) {
    try {
      if (request.method === 'OPTIONS') {
        return new Response(null, { status: 204, headers: getCorsHeaders(request, env) });
      }

      const url = new URL(request.url);
      const path = url.pathname;

      if (path === '/' || path === '/health') {
        return jsonResponse(request, env, { service: 'EarnZI R2 Storage Worker', status: 'ok' });
      }

      const auth = await verifySupabaseUser(request, env);
      if (!auth) {
        return jsonResponse(request, env, { error: 'Unauthorized: valid Supabase session required' }, 401);
      }

      const userId = auth.user.id;

      // ----------------------------------------------------------------------
      // 1. PUBLIC IMAGE UPLOAD (Profile Avatars, Job Banners) -> earnzi-public
      // ----------------------------------------------------------------------
      if (path === '/upload/public' && (request.method === 'POST' || request.method === 'PUT')) {
        const contentType = (request.headers.get('Content-Type') || 'image/jpeg').split(';')[0].trim().toLowerCase();
        if (!ALLOWED_IMAGE_TYPES.has(contentType) || contentType === 'application/pdf') {
          return jsonResponse(request, env, { error: 'Only JPG, PNG, or WebP images allowed' }, 400);
        }

        const contentLen = Number(request.headers.get('Content-Length') || 0);
        if (contentLen > 3 * 1024 * 1024) {
          return jsonResponse(request, env, { error: 'File must be under 3 MB' }, 413);
        }

        const profileFlags = await getProfileRoleAndBan(userId, auth.token, env);
        if (profileFlags.isBanned) {
          return jsonResponse(request, env, { error: 'Suspended accounts cannot upload files' }, 403);
        }

        const body = await request.arrayBuffer();
        if (body.byteLength === 0 || body.byteLength > 3 * 1024 * 1024) {
          return jsonResponse(request, env, { error: 'File must be under 3 MB' }, 400);
        }

        if (!matchesMagicBytes(body, contentType)) {
          return jsonResponse(request, env, { error: 'File content does not match declared image type' }, 400);
        }

        const ext = getExtension(contentType);
        const uniqueId = `${Date.now()}_${crypto.randomUUID().slice(0, 8)}`;
        const key = `avatars/${userId}/${uniqueId}.${ext}`;

        await env.PUBLIC_BUCKET.put(key, body, {
          httpMetadata: {
            contentType: contentType === 'image/jpg' ? 'image/jpeg' : contentType,
            cacheControl: 'public, max-age=31536000',
          },
        });

        const base = (env.PUBLIC_CDN_URL || '').replace(/\/+$/, '');
        return jsonResponse(request, env, {
          ok: true,
          key,
          url: `${base}/${key}`,
        });
      }

      // ----------------------------------------------------------------------
      // 2. PRIVATE VERIFICATION DOC UPLOAD (NIC Front/Back, Uni ID, BR) -> earnzi-private
      // ----------------------------------------------------------------------
      if (path === '/upload/private' && (request.method === 'POST' || request.method === 'PUT')) {
        const docType = (request.headers.get('X-Doc-Type') || '').trim().toLowerCase();
        if (!ALLOWED_DOC_TYPES.has(docType)) {
          return jsonResponse(request, env, {
            error: 'Invalid X-Doc-Type header. Use nic_front, nic_back, student_id, or br_doc',
          }, 400);
        }

        const contentType = (request.headers.get('Content-Type') || 'image/jpeg').split(';')[0].trim().toLowerCase();
        if (!ALLOWED_IMAGE_TYPES.has(contentType)) {
          return jsonResponse(request, env, { error: 'Only JPG, PNG, WebP, or PDF allowed' }, 400);
        }

        const contentLen = Number(request.headers.get('Content-Length') || 0);
        if (contentLen > 5 * 1024 * 1024) {
          return jsonResponse(request, env, { error: 'File must be under 5 MB' }, 413);
        }

        const profileFlags = await getProfileRoleAndBan(userId, auth.token, env);
        if (profileFlags.isBanned) {
          return jsonResponse(request, env, { error: 'Suspended accounts cannot upload documents' }, 403);
        }

        const body = await request.arrayBuffer();
        if (body.byteLength === 0 || body.byteLength > 5 * 1024 * 1024) {
          return jsonResponse(request, env, { error: 'File must be under 5 MB' }, 400);
        }

        if (!matchesMagicBytes(body, contentType)) {
          return jsonResponse(request, env, { error: 'File content does not match declared file type' }, 400);
        }

        const ext = getExtension(contentType);
        const uniqueId = `${Date.now()}_${crypto.randomUUID().slice(0, 8)}`;
        const key = `verification/${userId}/${docType}_${uniqueId}.${ext}`;

        await env.PRIVATE_BUCKET.put(key, body, {
          httpMetadata: {
            contentType: contentType === 'image/jpg' ? 'image/jpeg' : contentType,
            cacheControl: 'private, no-store',
          },
          customMetadata: {
            uploadedBy: userId,
            docType,
            uploadedAt: new Date().toISOString(),
          },
        });

        return jsonResponse(request, env, { ok: true, key });
      }

      // ----------------------------------------------------------------------
      // 3. SECURE PRIVATE DOC VIEWER (Admin ONLY, or Owner viewing own doc)
      // ----------------------------------------------------------------------
      if (path === '/private-doc' && request.method === 'GET') {
        const key = url.searchParams.get('key') || '';
        if (!PRIVATE_KEY_RE.test(key)) {
          return jsonResponse(request, env, { error: 'Invalid document key' }, 400);
        }

        const isOwner = key.startsWith(`verification/${userId}/`);
        const profileFlags = isOwner
          ? { isAdmin: false, isBanned: false }
          : await getProfileRoleAndBan(userId, auth.token, env);

        if (!isOwner && !profileFlags.isAdmin) {
          return jsonResponse(request, env, { error: 'Forbidden: Admin access required' }, 403);
        }

        const obj = await env.PRIVATE_BUCKET.get(key);
        if (!obj) {
          return jsonResponse(request, env, { error: 'Document not found' }, 404);
        }

        const headers = new Headers(getCorsHeaders(request, env));
        obj.writeHttpMetadata(headers);
        headers.set('Cache-Control', 'private, no-store');
        headers.set('X-Content-Type-Options', 'nosniff');
        headers.set('X-Frame-Options', 'DENY');
        headers.set('Content-Security-Policy', "default-src 'none'; sandbox");
        return new Response(obj.body, { headers });
      }

      return jsonResponse(request, env, { error: 'Not found' }, 404);
    } catch (err) {
      return jsonResponse(request, env, { error: 'Internal storage error' }, 500);
    }
  },
};
