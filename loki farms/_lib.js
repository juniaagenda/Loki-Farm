// Shared helpers for Netlify functions (Supabase REST + Brevo).
const { SUPABASE_URL: U, SUPABASE_ANON_KEY: A, SUPABASE_SERVICE_KEY: K, BREVO_API_KEY } = process.env;
// New-style secret keys (sb_secret_...) go in apikey only; legacy service_role keys are JWTs and also work as Bearer.
const svc = K && K.startsWith('eyJ') ? { apikey: K, Authorization: `Bearer ${K}` } : { apikey: K };
exports.json = (code, body) => ({ statusCode: code, headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) });
exports.get = (path) => fetch(`${U}/rest/v1/${path}`, { headers: svc }).then((r) => r.json());
exports.caller = async (event) => {               // returns active profile of the signed-in caller
  const token = (event.headers.authorization || '').replace(/^Bearer /i, '');
  const u = await fetch(`${U}/auth/v1/user`, { headers: { apikey: A, Authorization: `Bearer ${token}` } });
  if (!u.ok) return null;
  const [p] = await exports.get(`profiles?user_id=eq.${(await u.json()).id}&active=eq.true&select=*`);
  return p || null;
};
exports.sendMail = async (farmId, to, subject, html) => {
  const [s] = await exports.get(`settings?farm_id=eq.${farmId}&select=sender_email,sender_name`);
  if (!s || !s.sender_email) throw new Error('Set the sender email under Team, Business settings first.');
  const r = await fetch('https://api.brevo.com/v3/smtp/email', {
    method: 'POST',
    headers: { 'api-key': BREVO_API_KEY, 'Content-Type': 'application/json' },
    body: JSON.stringify({ sender: { email: s.sender_email, name: s.sender_name || undefined }, to, subject, htmlContent: html }),
  });
  if (!r.ok) throw new Error('Brevo rejected the email: ' + (await r.text()));
};
exports.money = (x) => 'GHS ' + Number(x || 0).toLocaleString('en-GH', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
