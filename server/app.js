import http from 'node:http';
import { randomUUID, timingSafeEqual } from 'node:crypto';
import { openDb, tx } from './db.js';
import { signJwt, verifyJwt, hashPassword, checkPassword } from './auth.js';
import { livekit } from './livekit.js';

export const GIFTS = [
  { id: 'rose', name: 'Rose', emoji: '🌹', coins: 1 },
  { id: 'heart', name: 'Heart', emoji: '💖', coins: 10 },
  { id: 'crown', name: 'Crown', emoji: '👑', coins: 100 },
  { id: 'car', name: 'Car', emoji: '🏎️', coins: 500 },
  { id: 'rocket', name: 'Rocket', emoji: '🚀', coins: 1000 },
];
const HOST_SHARE = 0.5; // gift/call ka kitna hissa host ko (diamonds)
const MAX_GUESTS = 8;
const PK_SECONDS = 300;

class HttpError extends Error {
  constructor(status, message) { super(message); this.status = status; }
}
const fail = (status, message) => { throw new HttpError(status, message); };

export function createApp(cfg) {
  if (!cfg.JWT_SECRET || cfg.JWT_SECRET.length < 32) throw new Error('JWT_SECRET kam az kam 32 characters ka ho');
  const db = openDb(cfg.DB_PATH ?? 'wholive.db');
  const lk = livekit(cfg);
  const rooms = new Map();   // id -> live room
  const calls = new Map();   // id -> 1-on-1 call
  const streams = new Map(); // userId -> Set of SSE responses
  const hits = new Map();    // rate limit
  const minute = cfg.MINUTE_MS ?? 60_000;

  const q = (sql, ...a) => db.prepare(sql).get(...a);
  const all = (sql, ...a) => db.prepare(sql).all(...a);
  const run = (sql, ...a) => db.prepare(sql).run(...a);
  const userById = (id) => q('SELECT * FROM users WHERE id=?', id);
  const publicUser = (u) => ({ id: u.id, username: u.username, callRate: u.call_rate });
  const blocked = (a, b) => !!q('SELECT 1 FROM blocks WHERE (user_id=? AND blocked_id=?) OR (user_id=? AND blocked_id=?)', a, b, b, a);

  function send(userId, event) {
    for (const res of streams.get(userId) ?? []) res.write(`data: ${JSON.stringify(event)}\n\n`);
  }
  const broadcast = (room, event) => { for (const id of room.members) send(id, { roomId: room.id, ...event }); };

  function move(userId, coins, diamonds, reason) {
    const r = run('UPDATE users SET coins=coins+?, diamonds=diamonds+? WHERE id=? AND coins+?>=0 AND diamonds+?>=0',
      coins, diamonds, userId, coins, diamonds);
    if (!r.changes) fail(402, coins < 0 ? 'Coins kam hain' : 'Diamonds kam hain');
    run('INSERT INTO ledger(user_id,coins,diamonds,reason,at) VALUES(?,?,?,?,?)', userId, coins, diamonds, reason, Date.now());
  }

  const summary = (r) => ({
    id: r.id, title: r.title, host: r.host, viewers: Math.max(0, r.members.size - 1),
    guests: [...r.guests], pk: r.pk && { ...r.pk.view(), opponentRoom: r.pk.other(r.id) },
  });
  const getRoom = (id) => rooms.get(id) ?? fail(404, 'Live khatam ho chuki hai');
  const ownRoom = (id, user) => {
    const r = getRoom(id);
    if (r.host.id !== user.id) fail(403, 'Sirf host ye kar sakta hai');
    return r;
  };

  function endPk(pk) {
    clearTimeout(pk.timer);
    const [a, b] = pk.rooms;
    const winner = pk.score[a] === pk.score[b] ? null : pk.score[a] > pk.score[b] ? a : b;
    for (const id of pk.rooms) {
      const r = rooms.get(id);
      if (!r) continue;
      r.pk = null;
      broadcast(r, { type: 'pk_end', score: pk.score, winner });
    }
  }

  function endRoom(r) {
    if (r.pk) endPk(r.pk);
    broadcast(r, { type: 'room_end' });
    rooms.delete(r.id);
    lk.deleteRoom(r.id);
  }

  function endCall(c, reason) {
    if (!calls.delete(c.id)) return;
    clearInterval(c.timer);
    for (const id of [c.from, c.to]) send(id, { type: 'call_end', callId: c.id, reason });
    lk.deleteRoom(c.id);
  }

  // Har minute caller se coins katte hain; paise server par katte hain, app par nahi
  function billCall(c) {
    const host = userById(c.to);
    try {
      tx(db, () => {
        move(c.from, -c.rate, 0, `call:${host.id}`);
        move(host.id, 0, Math.floor(c.rate * HOST_SHARE), `call_earning:${c.from}`);
      });
      return true;
    } catch {
      endCall(c, 'no_coins');
      return false;
    }
  }

  const routes = [];
  const on = (method, path, handler, open = false) =>
    routes.push({ method, re: new RegExp(`^${path.replace(/:\w+/g, '([\\w-]+)')}$`), handler, open });
  const session = (u) => ({ token: signJwt({ uid: u.id }, cfg.JWT_SECRET, 30 * 86400), user: publicUser(u) });
  const creds = (b) => {
    const username = String(b.username ?? '').trim().toLowerCase();
    const password = String(b.password ?? '');
    if (!/^[a-z0-9_]{3,20}$/.test(username)) fail(400, 'Username 3-20 (a-z, 0-9, _)');
    if (password.length < 8 || password.length > 100) fail(400, 'Password kam az kam 8 characters');
    return { username, password };
  };

  on('POST', '/signup', ({ body }) => {
    const { username, password } = creds(body);
    if (!(Number(body.age) >= 18)) fail(403, 'Sirf 18 saal ya us se bare');
    if (q('SELECT 1 FROM users WHERE username=?', username)) fail(409, 'Ye username le liya gaya hai');
    const { lastInsertRowid } = run('INSERT INTO users(username,pass) VALUES(?,?)', username, hashPassword(password));
    return session(userById(lastInsertRowid));
  }, true);

  on('POST', '/login', ({ body }) => {
    const { username, password } = creds(body);
    const u = q('SELECT * FROM users WHERE username=?', username);
    if (!u || !checkPassword(password, u.pass)) fail(401, 'Username ya password ghalat');
    if (u.banned) fail(403, 'Account band hai');
    return session(u);
  }, true);

  on('GET', '/me', ({ user }) => ({ ...publicUser(user), coins: user.coins, diamonds: user.diamonds }));
  on('GET', '/gifts', () => GIFTS);
  on('GET', '/users', ({ user }) =>
    all('SELECT * FROM users WHERE id<>? AND banned=0 LIMIT 100', user.id)
      .filter((u) => !blocked(user.id, u.id))
      .map((u) => ({ ...publicUser(u), online: streams.has(u.id) })));

  // ---- Live ----
  on('GET', '/rooms', ({ user }) => [...rooms.values()].filter((r) => !blocked(user.id, r.host.id)).map(summary));
  on('POST', '/rooms', ({ user, body }) => {
    for (const r of rooms.values()) if (r.host.id === user.id) endRoom(r);
    const r = {
      id: `live-${randomUUID()}`, title: String(body.title || `${user.username} ki live`).slice(0, 60),
      host: publicUser(user), members: new Set([user.id]), guests: new Set(), requests: new Set(),
      kicked: new Set(), pk: null,
    };
    rooms.set(r.id, r);
    return { room: summary(r), url: lk.url, token: lk.join(user, r.id, true) };
  });
  on('POST', '/rooms/:id/join', ({ user, params: [id] }) => {
    const r = getRoom(id);
    if (r.kicked.has(user.id) || blocked(user.id, r.host.id)) fail(403, 'Aap is live mein nahi aa sakte');
    r.members.add(user.id);
    broadcast(r, { type: 'join', user: publicUser(user), viewers: r.members.size - 1 });
    const opp = r.pk?.other(r.id);
    return {
      room: summary(r), url: lk.url, token: lk.join(user, r.id, r.host.id === user.id || r.guests.has(user.id)),
      opponentToken: opp ? lk.join(user, opp, false) : null,
    };
  });
  on('POST', '/rooms/:id/leave', ({ user, params: [id] }) => {
    const r = getRoom(id);
    if (r.host.id === user.id) endRoom(r);
    else {
      r.members.delete(user.id); r.guests.delete(user.id); r.requests.delete(user.id);
      broadcast(r, { type: 'leave', user: publicUser(user), viewers: r.members.size - 1 });
    }
    return {};
  });
  on('POST', '/rooms/:id/chat', ({ user, params: [id], body }) => {
    const r = getRoom(id);
    if (!r.members.has(user.id)) fail(403, 'Pehle live join karein');
    const text = String(body.text ?? '').trim().slice(0, 200);
    if (!text) fail(400, 'Khali message');
    broadcast(r, { type: 'chat', user: publicUser(user), text });
    return {};
  });
  on('POST', '/rooms/:id/gift', ({ user, params: [id], body }) => {
    const r = getRoom(id);
    const gift = GIFTS.find((g) => g.id === body.giftId) ?? fail(400, 'Gift nahi mila');
    if (!r.members.has(user.id)) fail(403, 'Pehle live join karein');
    if (r.host.id === user.id) fail(400, 'Khud ko gift nahi bhej sakte');
    tx(db, () => {
      move(user.id, -gift.coins, 0, `gift:${gift.id}:${r.host.id}`);
      move(r.host.id, 0, Math.floor(gift.coins * HOST_SHARE), `gift_earning:${user.id}`);
    });
    broadcast(r, { type: 'gift', user: publicUser(user), gift });
    if (r.pk) {
      r.pk.score[r.id] += gift.coins;
      for (const rid of r.pk.rooms) broadcast(rooms.get(rid), { type: 'pk_score', score: r.pk.score });
    }
    return { coins: userById(user.id).coins };
  });

  // ---- Multi-guest ----
  on('POST', '/rooms/:id/request', ({ user, params: [id] }) => {
    const r = getRoom(id);
    if (!r.members.has(user.id)) fail(403, 'Pehle live join karein');
    r.requests.add(user.id);
    send(r.host.id, { type: 'guest_request', roomId: r.id, user: publicUser(user) });
    return {};
  });
  on('POST', '/rooms/:id/approve', ({ user, params: [id], body }) => {
    const r = ownRoom(id, user);
    const guest = userById(Number(body.userId));
    if (!guest || !r.requests.has(guest.id)) fail(400, 'Request nahi mili');
    if (r.guests.size >= MAX_GUESTS) fail(409, 'Guest seats full hain');
    r.requests.delete(guest.id); r.guests.add(guest.id);
    send(guest.id, { type: 'guest_approved', roomId: r.id, token: lk.join(guest, r.id, true) });
    return {};
  });
  on('POST', '/rooms/:id/kick', ({ user, params: [id], body }) => {
    const r = ownRoom(id, user);
    const target = Number(body.userId);
    if (target === user.id) fail(400, 'Khud ko nahi nikal sakte');
    r.kicked.add(target); r.guests.delete(target); r.requests.delete(target);
    send(target, { type: 'kicked', roomId: r.id });
    r.members.delete(target);
    lk.remove(r.id, target);
    return {};
  });

  // ---- PK battle ----
  on('POST', '/rooms/:id/pk/invite', ({ user, params: [id], body }) => {
    const mine = ownRoom(id, user);
    const theirs = getRoom(body.roomId);
    if (mine === theirs || mine.pk || theirs.pk || blocked(user.id, theirs.host.id)) fail(409, 'PK mumkin nahi');
    theirs.pkInvite = mine.id;
    send(theirs.host.id, { type: 'pk_invite', roomId: theirs.id, from: summary(mine) });
    return {};
  });
  on('POST', '/rooms/:id/pk/accept', ({ user, params: [id] }) => {
    const mine = ownRoom(id, user);
    const theirs = getRoom(mine.pkInvite);
    mine.pkInvite = null;
    if (mine.pk || theirs.pk) fail(409, 'PK pehle se chal rahi hai');
    const pk = {
      rooms: [mine.id, theirs.id], score: { [mine.id]: 0, [theirs.id]: 0 }, endsAt: Date.now() + PK_SECONDS * 1000,
      other: (rid) => (rid === mine.id ? theirs.id : mine.id),
      view: () => ({ score: pk.score, endsAt: pk.endsAt }),
    };
    pk.timer = setTimeout(() => endPk(pk), PK_SECONDS * 1000);
    mine.pk = theirs.pk = pk;
    for (const [r, opp] of [[mine, theirs], [theirs, mine]]) {
      for (const uid of r.members) {
        send(uid, { type: 'pk_start', roomId: r.id, ...pk.view(), opponentRoom: opp.id,
          opponent: opp.host, opponentToken: lk.join(userById(uid), opp.id, false) });
      }
    }
    return {};
  });

  // ---- 1-on-1 video call ----
  on('POST', '/calls', ({ user, body }) => {
    const to = userById(Number(body.userId));
    if (!to || to.id === user.id || to.banned || blocked(user.id, to.id)) fail(400, 'Call nahi ho sakti');
    if (!streams.has(to.id)) fail(409, 'User online nahi');
    if (user.coins < to.call_rate) fail(402, 'Coins kam hain');
    for (const c of calls.values()) if ([c.from, c.to].some((x) => x === user.id || x === to.id)) fail(409, 'Line busy hai');
    const c = { id: `call-${randomUUID()}`, from: user.id, to: to.id, rate: to.call_rate, active: false };
    calls.set(c.id, c);
    send(to.id, { type: 'call_invite', callId: c.id, from: publicUser(user), rate: c.rate });
    c.timer = setTimeout(() => endCall(c, 'no_answer'), 30_000);
    return { callId: c.id, rate: c.rate };
  });
  on('POST', '/calls/:id/accept', ({ user, params: [id] }) => {
    const c = calls.get(id);
    if (!c || c.to !== user.id || c.active) fail(404, 'Call nahi mili');
    clearTimeout(c.timer);
    c.active = true;
    if (!billCall(c)) fail(402, 'Caller ke coins kam hain');
    c.timer = setInterval(() => billCall(c), minute);
    send(c.from, { type: 'call_accepted', callId: c.id, url: lk.url, token: lk.join(userById(c.from), c.id, true) });
    return { url: lk.url, token: lk.join(user, c.id, true) };
  });
  on('POST', '/calls/:id/end', ({ user, params: [id] }) => {
    const c = calls.get(id);
    if (c && (c.from === user.id || c.to === user.id)) endCall(c, 'ended');
    return {};
  });
  on('POST', '/me/call-rate', ({ user, body }) => {
    const rate = Number(body.rate);
    if (!Number.isInteger(rate) || rate < 10 || rate > 5000) fail(400, 'Rate 10 se 5000');
    run('UPDATE users SET call_rate=? WHERE id=?', rate, user.id);
    return {};
  });

  // ---- Paise ----
  on('POST', '/wallet/dev-topup', ({ user }) => {
    if (cfg.DEV_TOPUP !== '1') fail(403, 'Coins sirf store purchase se');
    tx(db, () => move(user.id, 1000, 0, 'dev_topup'));
    return { coins: userById(user.id).coins };
  });
  on('POST', '/wallet/withdraw', ({ user, body }) => {
    const diamonds = Number(body.diamonds);
    const account = String(body.account ?? '').trim().slice(0, 100);
    if (!Number.isInteger(diamonds) || diamonds < 1000 || !account) fail(400, 'Kam az kam 1000 diamonds aur account likhein');
    tx(db, () => {
      move(user.id, 0, -diamonds, 'withdraw');
      run('INSERT INTO withdrawals(user_id,diamonds,account,at) VALUES(?,?,?,?)', user.id, diamonds, account, Date.now());
    });
    return {};
  });

  // ---- Safety ----
  on('POST', '/users/:id/block', ({ user, params: [id] }) => {
    run('INSERT OR IGNORE INTO blocks VALUES(?,?)', user.id, Number(id));
    return {};
  });
  on('POST', '/users/:id/report', ({ user, params: [id], body }) => {
    run('INSERT INTO reports(reporter,target,reason,at) VALUES(?,?,?,?)',
      user.id, Number(id), String(body.reason ?? '').slice(0, 300), Date.now());
    return {};
  });

  // ---- Admin (x-admin-key header) ----
  on('GET', '/admin/queue', () => ({
    reports: all('SELECT * FROM reports ORDER BY id DESC LIMIT 100'),
    withdrawals: all("SELECT * FROM withdrawals WHERE status='pending'"),
  }), 'admin');
  on('POST', '/admin/ban/:id', ({ params: [id] }) => {
    const uid = Number(id);
    run('UPDATE users SET banned=1 WHERE id=?', uid);
    for (const r of rooms.values()) {
      if (r.host.id === uid) endRoom(r);
      else if (r.members.delete(uid)) lk.remove(r.id, uid);
    }
    for (const c of calls.values()) if (c.from === uid || c.to === uid) endCall(c, 'ended');
    return {};
  }, 'admin');

  const sameKey = (a = '', b = '') => !!b && a.length === b.length && timingSafeEqual(Buffer.from(a), Buffer.from(b));

  function limit(key, max) {
    const now = Date.now();
    const h = hits.get(key);
    if (!h || now - h.start > 60_000) hits.set(key, { start: now, n: 1 });
    else if (++h.n > max) fail(429, 'Thora ruk kar koshish karein');
  }

  async function readBody(req) {
    let raw = '';
    for await (const chunk of req) {
      raw += chunk;
      if (raw.length > 10_000) fail(413, 'Request bari hai');
    }
    try { return raw ? JSON.parse(raw) ?? {} : {}; } catch { return fail(400, 'Ghalat JSON'); }
  }

  const server = http.createServer(async (req, res) => {
    const reply = (status, data) => {
      res.writeHead(status, { 'content-type': 'application/json' });
      res.end(JSON.stringify(data));
    };
    try {
      const path = req.url.split('?')[0];
      const auth = () => {
        const data = verifyJwt((req.headers.authorization ?? '').replace('Bearer ', ''), cfg.JWT_SECRET);
        const u = data && userById(data.uid);
        if (!u || u.banned) fail(401, 'Dobara login karein');
        return u;
      };

      if (req.method === 'GET' && path === '/events') {
        const u = auth();
        res.writeHead(200, { 'content-type': 'text/event-stream', 'cache-control': 'no-cache', 'x-accel-buffering': 'no' });
        res.write(': connected\n\n');
        if (!streams.has(u.id)) streams.set(u.id, new Set());
        streams.get(u.id).add(res);
        const ping = setInterval(() => res.write(': ping\n\n'), 20_000);
        req.on('close', () => {
          clearInterval(ping);
          streams.get(u.id)?.delete(res);
          if (streams.get(u.id)?.size) return;
          streams.delete(u.id);
          // Connection toot jaye to live aur call band, taake billing na chalti rahe
          for (const c of calls.values()) if (c.from === u.id || c.to === u.id) endCall(c, 'disconnected');
          for (const r of rooms.values()) if (r.host.id === u.id) endRoom(r);
        });
        return;
      }

      for (const r of routes) {
        const m = r.method === req.method && path.match(r.re);
        if (!m) continue;
        let user;
        if (r.open === 'admin') {
          if (!sameKey(req.headers['x-admin-key'], cfg.ADMIN_KEY)) fail(403, 'Admin key ghalat');
        } else if (r.open) limit(`auth:${req.socket.remoteAddress}`, 20);
        else { user = auth(); limit(`user:${user.id}`, 240); }
        const body = await readBody(req);
        return reply(200, r.handler({ user, body, params: m.slice(1) }));
      }
      fail(404, 'Nahi mila');
    } catch (e) {
      if (!e.status) console.error(e);
      reply(e.status ?? 500, { error: e.status ? e.message : 'Server error' });
    }
  });

  server.on('close', () => {
    for (const c of calls.values()) clearInterval(c.timer);
    for (const r of rooms.values()) clearTimeout(r.pk?.timer);
    db.close();
  });
  return server;
}
