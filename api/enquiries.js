const SUPABASE_URL = process.env.SUPABASE_URL;
const SUPABASE_ANON_KEY = process.env.SUPABASE_ANON_KEY;
const SUPABASE_SERVICE_ROLE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY;

const send = (res, status, payload) => res.status(status).json(payload);
const clean = (value, max) => typeof value === 'string' ? value.trim().slice(0, max) : '';

module.exports = async function handler(req, res) {
  if (req.method !== 'POST') {
    res.setHeader('Allow', 'POST');
    return send(res, 405, { error: 'Method not allowed.' });
  }
  if (!SUPABASE_URL || !SUPABASE_ANON_KEY || !SUPABASE_SERVICE_ROLE_KEY) {
    return send(res, 500, { error: 'The website server is missing its Supabase environment configuration.' });
  }
  const authHeader = req.headers.authorization || '';
  const match = authHeader.match(/^Bearer\s+(.+)$/i);
  if (!match) return send(res, 401, { error: 'Please sign in before submitting an enquiry.' });

  try {
    const token = match[1];
    const userResponse = await fetch(`${SUPABASE_URL}/auth/v1/user`, {
      headers: { apikey: SUPABASE_ANON_KEY, Authorization: `Bearer ${token}` }
    });
    if (!userResponse.ok) return send(res, 401, { error: 'Your session is invalid or has expired. Please sign in again.' });
    const user = await userResponse.json();
    if (!user || !user.id || !user.email) return send(res, 401, { error: 'A verified signed-in account is required.' });

    const body = req.body && typeof req.body === 'object' ? req.body : {};
    const name = clean(body.name, 100);
    const phone = clean(body.phone, 40);
    const service = clean(body.service, 120);
    const budget = clean(body.budget, 80);
    const subject = clean(body.subject, 160);
    const message = clean(body.message, 7000);
    if (name.length < 2 || service.length < 2 || subject.length < 2 || message.length < 10) {
      return send(res, 400, { error: 'Please complete your name, service, subject and project details.' });
    }

    const rpcResponse = await fetch(`${SUPABASE_URL}/rest/v1/rpc/create_customer_enquiry`, {
      method: 'POST',
      headers: {
        apikey: SUPABASE_SERVICE_ROLE_KEY,
        Authorization: `Bearer ${SUPABASE_SERVICE_ROLE_KEY}`,
        'Content-Type': 'application/json'
      },
      body: JSON.stringify({
        p_user_id: user.id,
        p_name: name,
        p_email: user.email,
        p_phone: phone || null,
        p_service: service,
        p_budget: budget || null,
        p_subject: subject,
        p_message: message
      })
    });
    if (!rpcResponse.ok) {
      const detail = await rpcResponse.text();
      return send(res, 400, { error: 'Supabase could not save the enquiry.', detail: detail.slice(0, 500) });
    }
    const enquiryId = await rpcResponse.json();
    return send(res, 201, { ok: true, enquiryId });
  } catch (error) {
    return send(res, 500, { error: 'The enquiry could not be submitted right now.' });
  }
};
