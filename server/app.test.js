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
  const signup = async (username) => (await api(null, 'POST', '/signup', { username, password: 'password123', age: 20 })).data;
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
  return { api, signup, listen, close };
}
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
const me = async (t, u) => (await t.api(u, 'GET', '/me')).data;

test('signup: 18 se kam aur duplicate mana', async () => {
  const t = await setup();
  const kid = await t.api(null, 'POST', '/signup', { username: 'kid', password: 'password123', age: 15 });
  assert.equal(kid.status, 403);
  await t.signup('ali');
  assert.equal((await t.api(null, 'POST', '/signup', { username: 'ali', password: 'password123', age: 30 })).status, 409);
  assert.equal((await t.api(null, 'POST', '/login', { username: 'ali', password: 'wrongpass1' })).status, 401);
  assert.equal((await t.api({ token: 'fake.fake.fake' }, 'GET', '/me')).status, 401);
  t.close();
});

test('gift: coins katte hain, host ko diamonds, kam coins par kuch nahi', async () => {
  const t = await setup();
  const host = await t.signup('host'), fan = await t.signup('fan');
  const { room } = (await t.api(host, 'POST', '/rooms', { title: 'Hi' })).data;
  await t.api(fan, 'POST', `/rooms/${room.id}/join`);
  assert.equal((await t.api(fan, 'POST', `/rooms/${room.id}/gift`, { giftId: 'crown' })).status, 402);
  assert.equal((await me(t, host)).diamonds, 0);
  await t.api(fan, 'POST', '/wallet/dev-topup');
  assert.equal((await t.api(fan, 'POST', `/rooms/${room.id}/gift`, { giftId: 'crown' })).status, 200);
  assert.equal((await me(t, fan)).coins, 900);
  assert.equal((await me(t, host)).diamonds, 50);
  t.close();
});

test('dev topup band ho to muft coins nahi', async () => {
  const t = await setup({ DEV_TOPUP: '0' });
  const a = await t.signup('aaa');
  assert.equal((await t.api(a, 'POST', '/wallet/dev-topup')).status, 403);
  t.close();
});

test('guest sirf host approve kare; kick ke baad wapas nahi', async () => {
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

test('PK: gift se score barhta hai', async () => {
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

test('call: har minute billing, coins khatam to call band', async () => {
  const t = await setup({ MINUTE_MS: 40 });
  const caller = await t.signup('caller'), star = await t.signup('star');
  await t.api(star, 'POST', '/me/call-rate', { rate: 400 });
  const callerEvents = await t.listen(caller);
  await t.listen(star);
  await t.api(caller, 'POST', '/wallet/dev-topup');
  const { callId } = (await t.api(caller, 'POST', '/calls', { userId: star.user.id })).data;
  assert.equal((await t.api(star, 'POST', `/calls/${callId}/accept`)).status, 200);
  await wait(200);
  assert.equal((await me(t, caller)).coins, 200); // 2 minute katay, teesre ke paise nahi
  assert.equal((await me(t, star)).diamonds, 400);
  assert.ok(callerEvents.some((e) => e.type === 'call_end' && e.reason === 'no_coins'));
  t.close();
});

test('withdraw, block aur admin ban', async () => {
  const t = await setup();
  const a = await t.signup('aaa'), b = await t.signup('bbb');
  assert.equal((await t.api(a, 'POST', '/wallet/withdraw', { diamonds: 1000, account: '0300' })).status, 402);
  await t.api(a, 'POST', `/users/${b.user.id}/block`);
  assert.equal((await t.api(b, 'GET', '/users')).data.length, 0);
  assert.equal((await t.api(null, 'GET', '/admin/queue')).status, 403);
  await t.api(null, 'POST', `/admin/ban/${b.user.id}`, undefined, { 'x-admin-key': 'admin' });
  assert.equal((await t.api(b, 'GET', '/me')).status, 401);
  t.close();
});
