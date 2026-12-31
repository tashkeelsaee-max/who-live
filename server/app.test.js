import test from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from './app.js';

async function setup(extra = {}) {
  const server = createApp({
    JWT_SECRET: 'x'.repeat(40), DB_PATH: ':memory:', DEV_TOPUP: '1', ADMIN_KEY: 'admin',
    LIVEKIT_API_KEY: 'k', LIVEKIT_API_SECRET: 's'.repeat(40), ...extra,
  });
  await new Promise((ok) => server.listen(0, ok));
  const base = `http://localhost:${server.address().port}`;
  const open = [];
  const api = async (who, method, path, body, headers = {}) => {
    const res = await fetch(base + path, {
      method, headers: { ...(who && { authorization: `Bearer ${who.token}` }), ...headers },
      body: body && JSON.stringify(body),
    });
    return { status: res.status, ...{ data: await res.json() } };
  };
  const signup = async (username) => (await api(null, 'POST', '/signup', { username, password: 'password123', adult: true })).data;
  const listen = async (who) => {
    const ctl = new AbortController();
    open.push(ctl);
    const res = await fetch(`${base}/events`, { headers: { authorization: `Bearer ${who.token}` }, signal: ctl.signal });
    const events = [];
    (async () => {
      let buf = '';
      for await (const chunk of res.body) {
        buf += Buffer.from(chunk).toString();
        const parts = buf.split('\n\n');
        buf = parts.pop();
        for (const p of parts) if (p.startsWith('data: ')) events.push(JSON.parse(p.slice(6)));
      }
    })().catch(() => {});
    return events;
  };
  const close = () => { open.forEach((c) => c.abort()); server.closeAllConnections(); server.close(); };
  return { base, api, signup, listen, close };
}
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
const me = async (t, u) => (await t.api(u, 'GET', '/me')).data;

test('signup: adults only, no duplicates', async () => {
  const t = await setup();
  const kid = await t.api(null, 'POST', '/signup', { username: 'kid', password: 'password123' });
  assert.equal(kid.status, 403);
  await t.signup('ali');
  assert.equal((await t.api(null, 'POST', '/signup', { username: 'ali', password: 'password123', adult: true })).status, 409);
  assert.equal((await t.api(null, 'POST', '/login', { username: 'ali', password: 'wrongpass1' })).status, 401);
  assert.equal((await t.api({ token: 'fake.fake.fake' }, 'GET', '/me')).status, 401);
  t.close();
});

test('gift turns coins into Gold; nothing moves without enough coins', async () => {
  const t = await setup();
  const host = await t.signup('host'), fan = await t.signup('fan');
  const { room } = (await t.api(host, 'POST', '/rooms', { title: 'Hi' })).data;
  await t.api(fan, 'POST', `/rooms/${room.id}/join`);
  assert.equal((await t.api(fan, 'POST', `/rooms/${room.id}/gift`, { giftId: 'crown' })).status, 402);
  assert.equal((await me(t, host)).gold, 0);
  await t.api(fan, 'POST', '/wallet/dev-topup');
  assert.equal((await t.api(fan, 'POST', `/rooms/${room.id}/gift`, { giftId: 'crown' })).status, 200);
  assert.equal((await me(t, fan)).coins, 801);
  assert.equal((await me(t, host)).gold, 99);
  t.close();
});

test('no free coins when dev top-up is off', async () => {
  const t = await setup({ DEV_TOPUP: '0' });
  const a = await t.signup('aaa');
  assert.equal((await t.api(a, 'POST', '/wallet/dev-topup')).status, 403);
  t.close();
});

test('only the host approves guests; kicked users stay out', async () => {
  const t = await setup();
  const host = await t.signup('host'), fan = await t.signup('fan');
  const hostEvents = await t.listen(host), fanEvents = await t.listen(fan);
  const { room } = (await t.api(host, 'POST', '/rooms', {})).data;
  await t.api(fan, 'POST', `/rooms/${room.id}/join`);
  await t.api(fan, 'POST', `/rooms/${room.id}/request`);
  assert.equal((await t.api(fan, 'POST', `/rooms/${room.id}/approve`, { userId: fan.user.id })).status, 403);
  await t.api(host, 'POST', `/rooms/${room.id}/approve`, { userId: fan.user.id });
  await wait(50);
  assert.ok(hostEvents.some((e) => e.type === 'guest_request'));
  assert.ok(fanEvents.some((e) => e.type === 'guest_approved' && e.token));
  await t.api(host, 'POST', `/rooms/${room.id}/kick`, { userId: fan.user.id });
  assert.equal((await t.api(fan, 'POST', `/rooms/${room.id}/join`)).status, 403);
  t.close();
});

test('PK score follows gifts', async () => {
  const t = await setup();
  const a = await t.signup('aaa'), b = await t.signup('bbb'), fan = await t.signup('fan');
  const events = await t.listen(fan);
  const ra = (await t.api(a, 'POST', '/rooms', {})).data.room;
  const rb = (await t.api(b, 'POST', '/rooms', {})).data.room;
  await t.api(fan, 'POST', `/rooms/${ra.id}/join`);
  await t.api(a, 'POST', `/rooms/${ra.id}/pk/invite`, { roomId: rb.id });
  assert.equal((await t.api(b, 'POST', `/rooms/${rb.id}/pk/accept`)).status, 200);
  await t.api(fan, 'POST', '/wallet/dev-topup');
  await t.api(fan, 'POST', `/rooms/${ra.id}/gift`, { giftId: 'heart' });
  await wait(50);
  assert.ok(events.some((e) => e.type === 'pk_start' && e.opponentToken));
  assert.equal(events.find((e) => e.type === 'pk_score').score[ra.id], 10);
  t.close();
});

test('calls bill per minute and end when coins run out', async () => {
  const t = await setup({ MINUTE_MS: 40 });
  const caller = await t.signup('caller'), star = await t.signup('star');
  await t.api(star, 'POST', '/me/call-rate', { rate: 400 });
  const callerEvents = await t.listen(caller);
  await t.listen(star);
  await t.api(caller, 'POST', '/wallet/dev-topup');
  const { callId } = (await t.api(caller, 'POST', '/calls', { userId: star.user.id })).data;
  assert.equal((await t.api(star, 'POST', `/calls/${callId}/accept`)).status, 200);
  await wait(200);
  assert.equal((await me(t, caller)).coins, 200); // two minutes charged, no money for a third
  assert.equal((await me(t, star)).gold, 400);
  assert.ok(callerEvents.some((e) => e.type === 'call_end' && e.reason === 'no_coins'));
  t.close();
});

test('withdraw, block and ban', async () => {
  const t = await setup();
  const a = await t.signup('aaa'), b = await t.signup('bbb');
  assert.equal((await t.api(a, 'POST', '/wallet/withdraw', { gold: 1000, method: 'easypaisa', account: '0300' })).status, 402);
  await t.api(a, 'POST', `/users/${b.user.id}/block`);
  assert.equal((await t.api(b, 'GET', '/users')).data.length, 0);
  assert.equal((await t.api(null, 'GET', '/admin/queue')).status, 403);
  await t.api(null, 'POST', `/admin/ban/${b.user.id}`, undefined, { 'x-admin-key': 'admin' });
  assert.equal((await t.api(b, 'GET', '/me')).status, 401);
  t.close();
});

const env = {
  PUBLIC_URL: 'https://api.example', GOOGLE_CLIENT_ID: 'gid', GOOGLE_CLIENT_SECRET: 'sec',
  TIKTOK_CLIENT_KEY: 'tk', TIKTOK_CLIENT_SECRET: 'ts',
  TWILIO_ACCOUNT_SID: 'AC1', TWILIO_AUTH_TOKEN: 't', TWILIO_VERIFY_SID: 'VA1',
};
const json = (data) => ({ ok: true, status: 200, json: async () => data });
const fakeProviders = async (url, opts) => {
  const body = new URLSearchParams(opts.body);
  if (url.includes('googleapis')) return json({ id_token: `x.${Buffer.from('{"aud":"gid","sub":"g-1"}').toString('base64url')}.y` });
  if (url.includes('tiktokapis')) return json({ open_id: 't-1' });
  if (url.endsWith('VerificationCheck')) return json({ status: body.get('Code') === '1234' ? 'approved' : 'pending' });
  return json({});
};

for (const provider of ['google', 'tiktok']) {
  test(`${provider} sign-in needs the browser code and reuses the account`, async () => {
    const t = await setup({ ...env, fetch: fakeProviders });
    const login = async () => {
      const { ticket, url } = (await t.api(null, 'POST', '/auth/oauth/start', { provider, adult: true })).data;
      const state = new URL(url).searchParams.get('state');
      assert.equal((await t.api(null, 'POST', '/auth/oauth/finish', { ticket, code: '000000' })).status, 409);
      const html = await (await fetch(`${t.base}/auth/${provider}/callback?code=abc&state=${state}`)).text();
      const code = html.match(/>(\d{6})</)[1];
      assert.equal((await t.api(null, 'POST', '/auth/oauth/finish', { ticket, code: '000000' })).status, 401);
      return (await t.api(null, 'POST', '/auth/oauth/finish', { ticket, code })).data;
    };
    assert.equal((await login()).user.id, (await login()).user.id);
    assert.equal((await fetch(`${t.base}/auth/${provider}/callback?code=abc&state=forged`)).status, 400);
    t.close();
  });
}

test('phone sign-in: country code, 18+, right code', async () => {
  const t = await setup({ ...env, fetch: fakeProviders });
  const phone = '+923001234567';
  assert.equal((await t.api(null, 'POST', '/auth/phone/start', { phone: '+15550001111' })).status, 400);
  assert.equal((await t.api(null, 'POST', '/auth/phone/start', { phone })).status, 200);
  assert.equal((await t.api(null, 'POST', '/auth/phone/verify', { phone, code: '1234' })).status, 403);
  assert.equal((await t.api(null, 'POST', '/auth/phone/verify', { phone, code: '9999', adult: true })).status, 401);
  assert.ok((await t.api(null, 'POST', '/auth/phone/verify', { phone, code: '1234', adult: true })).data.token);
  t.close();
});

test('providers that are not configured are reported and refused', async () => {
  const t = await setup();
  assert.deepEqual((await t.api(null, 'GET', '/auth/providers')).data, { google: false, tiktok: false, phone: false });
  assert.equal((await t.api(null, 'POST', '/auth/oauth/start', { provider: 'google', adult: true })).status, 503);
  t.close();
});

test('real wallet: approve credits once, txn cannot be reused, rejected withdrawal refunds', async () => {
  const t = await setup({ PAY_EASYPAISA: '0300-0000000' });
  const a = await t.signup('buyer'), admin = { 'x-admin-key': 'admin' };
  const buy = () => t.api(a, 'POST', '/wallet/topup', { packId: 'c5000', method: 'easypaisa', txnId: 'abc 123456' });
  assert.equal((await buy()).status, 200);
  assert.equal((await buy()).status, 409);
  assert.equal((await me(t, a)).coins, 0);
  const { id } = (await t.api(null, 'GET', '/admin/queue', undefined, admin)).data.topups[0];
  assert.equal((await t.api(a, 'POST', `/admin/topups/${id}/approve`)).status, 403);
  await t.api(null, 'POST', `/admin/topups/${id}/approve`, undefined, admin);
  assert.equal((await t.api(null, 'POST', `/admin/topups/${id}/approve`, undefined, admin)).status, 409);
  assert.equal((await me(t, a)).coins, 5000);

  const host = await t.signup('host');
  const { room } = (await t.api(host, 'POST', '/rooms', {})).data;
  await t.api(a, 'POST', `/rooms/${room.id}/join`);
  await t.api(a, 'POST', `/rooms/${room.id}/gift`, { giftId: 'castle' });
  await t.api(host, 'POST', '/wallet/withdraw', { gold: 1000, method: 'easypaisa', account: '0300' });
  const w = (await t.api(null, 'GET', '/admin/queue', undefined, admin)).data.withdrawals[0];
  await t.api(null, 'POST', `/admin/withdrawals/${w.id}/reject`, undefined, admin);
  assert.equal((await me(t, host)).gold, 1499);
  t.close();
});

test('private chat, block, mute', async () => {
  const t = await setup();
  const a = await t.signup('aaa'), b = await t.signup('bbb');
  const events = await t.listen(b);
  assert.equal((await t.api(a, 'POST', `/dm/${b.user.id}`, { text: 'hi' })).status, 200);
  await wait(50);
  assert.ok(events.some((e) => e.type === 'dm' && e.message.text === 'hi'));
  assert.equal((await t.api(b, 'GET', '/dm')).data[0].peer.username, 'aaa');
  const { room } = (await t.api(a, 'POST', '/rooms', {})).data;
  await t.api(b, 'POST', `/rooms/${room.id}/join`);
  await t.api(a, 'POST', `/rooms/${room.id}/mute`, { userId: b.user.id });
  assert.equal((await t.api(b, 'POST', `/rooms/${room.id}/chat`, { text: 'x' })).status, 403);
  await t.api(b, 'POST', `/users/${a.user.id}/block`);
  assert.equal((await t.api(a, 'POST', `/dm/${b.user.id}`, { text: 'again' })).status, 403);
  t.close();
});

test('UID: unique 8 digits, search, follow, block hides', async () => {
  const t = await setup();
  const a = await t.signup('aaa'), b = await t.signup('bbb');
  assert.match(String(a.user.uid), /^\d{8}$/);
  assert.notEqual(a.user.uid, b.user.uid);
  assert.equal((await t.api(a, 'GET', `/uid/${b.user.uid}`)).data.username, 'bbb');
  const followed = (await t.api(a, 'POST', `/users/${b.user.id}/follow`)).data;
  assert.equal(followed.followers, 1);
  assert.equal(followed.isFollowing, true);
  assert.equal((await t.api(a, 'POST', `/users/${b.user.id}/follow`)).data.followers, 0);
  assert.equal((await t.api(a, 'POST', `/users/${a.user.id}/follow`)).status, 400);
  await t.api(b, 'POST', `/users/${a.user.id}/block`);
  assert.equal((await t.api(a, 'GET', `/uid/${b.user.uid}`)).status, 404);
  t.close();
});
