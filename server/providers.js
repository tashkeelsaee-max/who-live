// Google, TikTok and phone (Twilio Verify) sign-in. All secrets stay on the server.
export class HttpError extends Error {
  constructor(status, message) { super(message); this.status = status; }
}
export const fail = (status, message) => { throw new HttpError(status, message); };

export function providers(cfg) {
  const fetcher = cfg.fetch ?? fetch;
  const redirect = (p) => `${String(cfg.PUBLIC_URL).replace(/\/$/, '')}/auth/${p}/callback`;

  const enabled = () => ({
    google: !!(cfg.PUBLIC_URL && cfg.GOOGLE_CLIENT_ID && cfg.GOOGLE_CLIENT_SECRET),
    tiktok: !!(cfg.PUBLIC_URL && cfg.TIKTOK_CLIENT_KEY && cfg.TIKTOK_CLIENT_SECRET),
    phone: !!(cfg.TWILIO_ACCOUNT_SID && cfg.TWILIO_AUTH_TOKEN && cfg.TWILIO_VERIFY_SID),
  });

  function authorizeUrl(provider, state) {
    const u = new URL(provider === 'google'
      ? 'https://accounts.google.com/o/oauth2/v2/auth'
      : 'https://www.tiktok.com/v2/auth/authorize/');
    const params = provider === 'google'
      ? { client_id: cfg.GOOGLE_CLIENT_ID, scope: 'openid', prompt: 'select_account' }
      : { client_key: cfg.TIKTOK_CLIENT_KEY, scope: 'user.info.basic' };
    for (const [k, v] of Object.entries({ ...params, response_type: 'code', redirect_uri: redirect(provider), state }))
      u.searchParams.set(k, v);
    return u.toString();
  }

  async function form(url, body, headers = {}) {
    const res = await fetcher(url, {
      method: 'POST',
      headers: { 'content-type': 'application/x-www-form-urlencoded', ...headers },
      body: new URLSearchParams(body).toString(),
    });
    const data = await res.json().catch(() => ({}));
    return { ok: res.ok, status: res.status, data };
  }

  // Exchanges the authorization code and returns the provider's stable user id
  async function subject(provider, code) {
    if (provider === 'google') {
      const { ok, data } = await form('https://oauth2.googleapis.com/token', {
        client_id: cfg.GOOGLE_CLIENT_ID, client_secret: cfg.GOOGLE_CLIENT_SECRET,
        code, grant_type: 'authorization_code', redirect_uri: redirect(provider),
      });
      if (!ok || !data.id_token) fail(401, 'Google sign-in failed');
      // Received directly from Google over TLS, so the claims can be read here
      const claims = JSON.parse(Buffer.from(data.id_token.split('.')[1], 'base64url'));
      if (claims.aud !== cfg.GOOGLE_CLIENT_ID || !claims.sub) fail(401, 'Google sign-in failed');
      return claims.sub;
    }
    const { ok, data } = await form('https://open.tiktokapis.com/v2/oauth/token/', {
      client_key: cfg.TIKTOK_CLIENT_KEY, client_secret: cfg.TIKTOK_CLIENT_SECRET,
      code, grant_type: 'authorization_code', redirect_uri: redirect(provider),
    });
    if (!ok || !data.open_id) fail(401, 'TikTok sign-in failed');
    return data.open_id;
  }

  async function twilio(path, body) {
    const auth = Buffer.from(`${cfg.TWILIO_ACCOUNT_SID}:${cfg.TWILIO_AUTH_TOKEN}`).toString('base64');
    return form(`https://verify.twilio.com/v2/Services/${cfg.TWILIO_VERIFY_SID}/${path}`, body,
      { authorization: `Basic ${auth}` });
  }

  return {
    enabled, authorizeUrl, subject,
    async sendSms(phone) {
      const { ok } = await twilio('Verifications', { To: phone, Channel: 'sms' });
      if (!ok) fail(502, 'Could not send the SMS');
    },
    async checkSms(phone, code) {
      const { ok, data } = await twilio('VerificationCheck', { To: phone, Code: code });
      if (!ok || data.status !== 'approved') fail(401, 'Wrong or expired code');
    },
  };
}
