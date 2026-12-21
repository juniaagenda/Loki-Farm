// Sends a Supabase invitation email (delivered through Brevo SMTP).
// Netlify environment variables: SUPABASE_URL, SUPABASE_ANON_KEY, SUPABASE_SERVICE_KEY, SITE_URL
const json = (code, body) => ({ statusCode: code, headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) });

exports.handler = async (event) => {
  if (event.httpMethod !== 'POST') return json(405, { error: 'POST only' });
  const { SUPABASE_URL, SUPABASE_ANON_KEY, SUPABASE_SERVICE_KEY, SITE_URL } = process.env;
  const token = (event.headers.authorization || '').replace(/^Bearer /i, '');
  const { email } = JSON.parse(event.body || '{}');
  if (!token || !email) return json(400, { error: 'Missing token or email.' });

  // 1. Who is calling?
  const u = await fetch(`${SUPABASE_URL}/auth/v1/user`, { headers: { apikey: SUPABASE_ANON_KEY, Authorization: `Bearer ${token}` } });
  if (!u.ok) return json(401, { error: 'Not signed in.' });
  const user = await u.json();

  // 2. Must be an active owner
  const svc = SUPABASE_SERVICE_KEY.startsWith('eyJ') ? { apikey: SUPABASE_SERVICE_KEY, Authorization: `Bearer ${SUPABASE_SERVICE_KEY}` } : { apikey: SUPABASE_SERVICE_KEY };
  const p = await fetch(`${SUPABASE_URL}/rest/v1/profiles?user_id=eq.${user.id}&select=role,active`, { headers: svc });
  const [me] = await p.json();
  if (!me || !me.active || me.role !== 'owner') return json(403, { error: 'Only the owner can invite people.' });

  // 3. Must match a pending invitation (the app creates it first)
  const i = await fetch(`${SUPABASE_URL}/rest/v1/invitations?email=ilike.${encodeURIComponent(email)}&status=eq.pending&select=id`, { headers: svc });
  if (!(await i.json()).length) return json(400, { error: 'No pending invitation for that email.' });

  // 4. Create the user and email the invite
  const r = await fetch(`${SUPABASE_URL}/auth/v1/invite`, {
    method: 'POST',
    headers: { ...svc, 'Content-Type': 'application/json' },
    body: JSON.stringify({ email, redirect_to: SITE_URL }),
  });
  if (!r.ok) {
    const e = await r.json().catch(() => ({}));
    return json(400, { error: e.msg || e.message || 'Supabase could not send the invitation. If this person already has an account, ask them to sign in directly.' });
  }
  return json(200, { ok: true });
};
