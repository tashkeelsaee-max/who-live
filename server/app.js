import http from 'node:http';
import { readFileSync } from 'node:fs';
import { randomBytes, randomInt, randomUUID, timingSafeEqual } from 'node:crypto';
import { openDb, tx, assignUid } from './db.js';
import { signJwt, verifyJwt, hashPassword, checkPassword } from './auth.js';
import { livekit } from './livekit.js';
import { providers, HttpError, fail } from './providers.js';

// Gifts with their own animation in app/assets/gifts/<id>.gif
const ANIMATED = ['giftbox', 'teddyfamily', 'helicopter', 'royalcar', 'goldmountain', 'jets', 'coronation'];
export const GIFTS = [
  ['rose', 'Rose', '🌹', 1], ['lollipop', 'Lollipop', '🍭', 5], ['heart', 'Heart', '💖', 10],
  ['icecream', 'Ice Cream', '🍦', 20], ['coffee', 'Coffee', '☕', 30], ['cake', 'Cake', '🎂', 50],
  ['teddy', 'Teddy', '🧸', 99], ['crown', 'Crown', '👑', 199], ['ring', 'Diamond Ring', '💍', 299],
  ['fireworks', 'Fireworks', '🎆', 399], ['car', 'Sports Car', '🏎️', 500], ['yacht', 'Yacht', '🛥️', 999],
  ['rocket', 'Rocket', '🚀', 1500], ['castle', 'Castle', '🏰', 2999], ['lion', 'Lion King', '🦁', 4999],
  ['galaxy', 'Galaxy', '🌌', 9999],
  ['giftbox', 'Surprise Box', '🎁', 99],
  ['teddyfamily', 'Teddy Family', '🧸', 999],
  ['helicopter', 'Royal Helicopter', '🚁', 2999],
  ['royalcar', 'Royal Car', '🚘', 4999],
  ['goldmountain', 'Gold Mountain', '💎', 9999],
  ['jets', 'Jet Squadron', '✈️', 19999],
  ['coronation', 'Coronation', '🤴', 29999],
].map(([id, name, emoji, coins]) => ({ id, name, emoji, coins, animated: ANIMATED.includes(id) }))
  .sort((a, b) => a.coins - b.coins);
// Example prices. Change them to your own before taking real payments.
export const COIN_PACKS = [[100, 150], [500, 700], [1000, 1350], [5000, 6500], [10000, 12500]]
  .map(([coins, price]) => ({ id: `c${coins}`, coins, price }));
const METHODS = { easypaisa: 'Easypaisa', jazzcash: 'JazzCash', bank: 'Bank transfer' };
const HOST_SHARE = 0.5; // share of a gift or call that the host earns as Gold
const MAX_GUESTS = 8;
const PK_SECONDS = 300;

export function createApp(cfg) {
  if (!cfg.JWT_SECRET || cfg.JWT_SECRET.length < 32) throw new Error('JWT_SECRET must be at least 32 characters');
  const db = openDb(cfg.DB_PATH ?? 'wholive.db');
  const lk = livekit(cfg);
  const idp = providers(cfg);
  const logins = new Map();  // ticket -> pending Google/TikTok sign-in
  const currency = cfg.CURRENCY || 'PKR';
  const accounts = () => Object.entries(METHODS)
    .map(([id, name]) => ({ id, name, account: cfg[`PAY_${id.toUpperCase()}`] })).filter((m) => m.account);
  const adminPage = readFileSync(new URL('./admin.html', import.meta.url));
  const rooms = new Map();   // id -> live room
  const calls = new Map();   // id -> 1-on-1 call
  const streams = new Map(); // userId -> Set of SSE responses
  const hits = new Map();    // rate limit
  const minute = cfg.MINUTE_MS ?? 60_000;

  const q = (sql, ...a) => db.prepare(sql).get(...a);
  const all = (sql, ...a) => db.prepare(sql).all(...a);
  const run = (sql, ...a) => db.prepare(sql).run(...a);
  const userById = (id) => q('SELECT * FROM users WHERE id=?', id);
  const publicUser = (u) => ({ id: u.id, uid: u.uid, username: u.username, callRate: u.call_rate });
  const count = (sql, id) => q(sql, id).n;
  const profile = (viewer, u) => ({
    ...publicUser(u), online: streams.has(u.id),
    followers: count('SELECT COUNT(*) AS n FROM follows WHERE target=?', u.id),
    following: count('SELECT COUNT(*) AS n FROM follows WHERE follower=?', u.id),
    isFollowing: !!q('SELECT 1 FROM follows WHERE follower=? AND target=?', viewer, u.id),
  });
  const newUser = (username, pass) => {
    const { lastInsertRowid } = run('INSERT INTO users(username,pass) VALUES(?,?)', username, pass);
    assignUid(db, lastInsertRowid);
    return userById(lastInsertRowid);
  };
  const blocked = (a, b) => !!q('SELECT 1 FROM blocks WHERE (user_id=? AND blocked_id=?) OR (user_id=? AND blocked_id=?)', a, b, b, a);

  function send(userId, event) {
    for (const res of streams.get(userId) ?? []) res.write(`data: ${JSON.stringify(event)}\n\n`);
  }
  const broadcast = (room, event) => { for (const id of room.members) send(id, { roomId: room.id, ...event }); };

  function move(userId, coins, gold, reason) {
    const r = run('UPDATE users SET coins=coins+?, gold=gold+? WHERE id=? AND coins+?>=0 AND gold+?>=0',
      coins, gold, userId, coins, gold);
    if (!r.changes) fail(402, coins < 0 ? 'Not enough coins' : 'Not enough Gold');
    run('INSERT INTO ledger(user_id,coins,gold,reason,at) VALUES(?,?,?,?,?)', userId, coins, gold, reason, Date.now());
  }

  const summary = (r) => ({
    id: r.id, title: r.title, host: r.host, viewers: Math.max(0, r.members.size - 1),
    guests: [...r.guests], pk: r.pk && { ...r.pk.view(), opponentRoom: r.pk.other(r.id) },
  });
  const getRoom = (id) => rooms.get(id) ?? fail(404, 'This live has ended');
  const ownRoom = (id, user) => {
    const r = getRoom(id);
    if (r.host.id !== user.id) fail(403, 'Only the host can do that');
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

  // The caller is charged every minute, always on the server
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
    if (!/^[a-z0-9_]{3,20}$/.test(username)) fail(400, 'Username: 3-20 characters (a-z, 0-9, _)');
    if (password.length < 8 || password.length > 100) fail(400, 'Password must be at least 8 characters');
    return { username, password };
  };
  const needAdult = (adult) => { if (adult !== true) fail(403, 'You must confirm you are 18 or older'); };

  // Finds the account for a Google/TikTok/phone identity, or creates one
  function sessionFor(provider, subject, adult) {
    const found = q('SELECT user_id FROM identities WHERE provider=? AND subject=?', provider, subject);
    if (found) {
      const u = userById(found.user_id);
      if (u.banned) fail(403, 'This account is banned');
      return session(u);
    }
    needAdult(adult);
    return tx(db, () => {
      const u = newUser(`user_${randomBytes(5).toString('hex')}`, '');
      run('INSERT INTO identities VALUES(?,?,?)', provider, subject, u.id);
      return session(u);
    });
  }

  on('GET', '/auth/providers', () => idp.enabled(), true);

  on('POST', '/signup', ({ body }) => {
    const { username, password } = creds(body);
    needAdult(body.adult);
    if (q('SELECT 1 FROM users WHERE username=?', username)) fail(409, 'That username is taken');
    return session(newUser(username, hashPassword(password)));
  }, true);

  on('POST', '/login', ({ body }) => {
    const { username, password } = creds(body);
    const u = q('SELECT * FROM users WHERE username=?', username);
    if (!u?.pass || !checkPassword(password, u.pass)) fail(401, 'Wrong username or password');
    if (u.banned) fail(403, 'This account is banned');
    return session(u);
  }, true);

  // Google / TikTok: the app opens `url` in a browser; the browser then shows a code
  // that the person types back into the app. A link sent by someone else is useless
  // without that code, so it cannot be used to take over an account.
  on('POST', '/auth/oauth/start', ({ body }) => {
    const provider = String(body.provider);
    if (!['google', 'tiktok'].includes(provider) || !idp.enabled()[provider]) fail(503, 'This sign-in is not set up yet');
    for (const [k, v] of logins) if (v.expires < Date.now()) logins.delete(k);
    if (logins.size > 5000) fail(429, 'Too many requests, try again shortly');
    const ticket = randomBytes(24).toString('base64url');
    const state = randomBytes(24).toString('base64url');
    logins.set(ticket, { provider, state, adult: body.adult === true, expires: Date.now() + 10 * 60_000, tries: 0 });
    return { ticket, url: idp.authorizeUrl(provider, state) };
  }, true);

  on('POST', '/auth/oauth/finish', ({ body }) => {
    const ticket = String(body.ticket);
    const l = logins.get(ticket);
    if (!l || l.expires < Date.now()) fail(410, 'Sign-in expired, please start again');
    if (!l.code) fail(409, 'Finish signing in in the browser first');
    if (String(body.code).trim() !== l.code) {
      if (++l.tries >= 5) logins.delete(ticket);
      fail(401, 'Wrong code');
    }
    logins.delete(ticket);
    return sessionFor(l.provider, l.subject, l.adult);
  }, true);

  async function oauthCallback(provider, params) {
    const l = [...logins.values()].find((v) => v.provider === provider && v.state === params.get('state'));
    if (!l || l.expires < Date.now() || l.used || !params.get('code')) fail(400, 'Sign-in expired or cancelled');
    l.used = true;
    l.subject = await idp.subject(provider, params.get('code'));
    l.code = String(randomInt(100000, 1000000));
    return l.code;
  }

  // Phone: only listed country codes, to stop SMS abuse running up your bill
  const phoneNumber = (raw) => {
    const phone = String(raw ?? '').replace(/[\s-]/g, '');
    const prefixes = String(cfg.PHONE_PREFIXES || '+92').split(',').map((p) => p.trim());
    if (!/^\+\d{9,15}$/.test(phone) || !prefixes.some((p) => phone.startsWith(p))) {
      fail(400, `Use the international format, starting with ${prefixes.join(' or ')}`);
    }
    return phone;
  };
  on('POST', '/auth/phone/start', async ({ body }) => {
    if (!idp.enabled().phone) fail(503, 'Phone sign-in is not set up yet');
    const phone = phoneNumber(body.phone);
    limit(`sms:${phone}`, 3, 10 * 60_000);
    limit('sms:all', 100, 60 * 60_000);
    await idp.sendSms(phone);
    return {};
  }, true);
  on('POST', '/auth/phone/verify', async ({ body }) => {
    if (!idp.enabled().phone) fail(503, 'Phone sign-in is not set up yet');
    const phone = phoneNumber(body.phone);
    limit(`otp:${phone}`, 6, 10 * 60_000);
    // Checked before the code is used up, so the person can tick the box and retry
    if (!q('SELECT 1 FROM identities WHERE provider=? AND subject=?', 'phone', phone)) needAdult(body.adult);
    await idp.checkSms(phone, String(body.code ?? ''));
    return sessionFor('phone', phone, body.adult);
  }, true);

  on('POST', '/me/name', ({ user, body }) => {
    const username = String(body.username ?? '').trim().toLowerCase();
    if (!/^[a-z0-9_]{3,20}$/.test(username)) fail(400, 'Username: 3-20 characters (a-z, 0-9, _)');
    if (q('SELECT 1 FROM users WHERE username=? AND id<>?', username, user.id)) fail(409, 'That username is taken');
    run('UPDATE users SET username=? WHERE id=?', username, user.id);
    return publicUser(userById(user.id));
  });

  on('GET', '/me', ({ user }) => ({ ...profile(user.id, user), coins: user.coins, gold: user.gold }));

  // ---- Profiles, search by UID, follow ----
  const visible = (viewer, u) => (u && !u.banned && !blocked(viewer.id, u.id) ? u : fail(404, 'User not found'));
  on('GET', '/users/:id', ({ user, params: [id] }) => profile(user.id, visible(user, userById(Number(id)))));
  on('GET', '/uid/:uid', ({ user, params: [uid] }) => profile(user.id, visible(user, q('SELECT * FROM users WHERE uid=?', Number(uid)))));
  on('POST', '/users/:id/follow', ({ user, params: [id] }) => {
    const target = visible(user, userById(Number(id)));
    if (target.id === user.id) fail(400, 'You cannot follow yourself');
    if (q('SELECT 1 FROM follows WHERE follower=? AND target=?', user.id, target.id)) {
      run('DELETE FROM follows WHERE follower=? AND target=?', user.id, target.id);
    } else run('INSERT INTO follows VALUES(?,?)', user.id, target.id);
    return profile(user.id, target);
  });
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
      id: `live-${randomUUID()}`, title: String(body.title || `${user.username}'s live`).slice(0, 60),
      host: publicUser(user), members: new Set([user.id]), guests: new Set(), requests: new Set(),
      kicked: new Set(), muted: new Set(), pk: null,
    };
    rooms.set(r.id, r);
    return { room: summary(r), url: lk.url, token: lk.join(user, r.id, true) };
  });
  on('POST', '/rooms/:id/join', ({ user, params: [id] }) => {
    const r = getRoom(id);
    if (r.kicked.has(user.id) || blocked(user.id, r.host.id)) fail(403, 'You cannot join this live');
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
    if (!r.members.has(user.id)) fail(403, 'Join the live first');
    if (r.muted.has(user.id)) fail(403, 'The host muted you');
    const text = String(body.text ?? '').trim().slice(0, 200);
    if (!text) fail(400, 'Empty message');
    broadcast(r, { type: 'chat', user: publicUser(user), text });
    return {};
  });
  on('POST', '/rooms/:id/gift', ({ user, params: [id], body }) => {
    const r = getRoom(id);
    const gift = GIFTS.find((g) => g.id === body.giftId) ?? fail(400, 'Gift not found');
    if (!r.members.has(user.id)) fail(403, 'Join the live first');
    if (r.host.id === user.id) fail(400, 'You cannot send a gift to yourself');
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

  on('POST', '/rooms/:id/mute', ({ user, params: [id], body }) => {
    const r = ownRoom(id, user);
    const target = Number(body.userId);
    r.muted.add(target);
    send(target, { type: 'muted', roomId: r.id });
    return {};
  });

  // ---- Private chat ----
  const messageView = (m) => ({ id: m.id, from: m.sender, to: m.receiver, text: m.text, at: m.at });
  on('GET', '/dm', ({ user }) =>
    all(`SELECT * FROM messages WHERE id IN (
           SELECT MAX(id) FROM messages WHERE sender=? OR receiver=?
           GROUP BY CASE WHEN sender=? THEN receiver ELSE sender END)
         ORDER BY id DESC LIMIT 100`, user.id, user.id, user.id)
      .map((m) => ({ ...messageView(m), peer: publicUser(userById(m.sender === user.id ? m.receiver : m.sender)) }))
      .filter((m) => !blocked(user.id, m.peer.id)));
  on('GET', '/dm/:id', ({ user, params: [id] }) =>
    all('SELECT * FROM messages WHERE (sender=? AND receiver=?) OR (sender=? AND receiver=?) ORDER BY id DESC LIMIT 100',
      user.id, Number(id), Number(id), user.id).map(messageView));
  on('POST', '/dm/:id', ({ user, params: [id], body }) => {
    const to = userById(Number(id));
    if (!to || to.id === user.id || to.banned || blocked(user.id, to.id)) fail(403, 'You cannot message this user');
    const text = String(body.text ?? '').trim().slice(0, 500);
    if (!text) fail(400, 'Empty message');
    limit(`dm:${user.id}`, 40);
    const { lastInsertRowid } = run('INSERT INTO messages(sender,receiver,text,at) VALUES(?,?,?,?)', user.id, to.id, text, Date.now());
    const message = messageView(q('SELECT * FROM messages WHERE id=?', lastInsertRowid));
    send(to.id, { type: 'dm', message, peer: publicUser(user) });
    return message;
  });

  // ---- Multi-guest ----
  on('POST', '/rooms/:id/request', ({ user, params: [id] }) => {
    const r = getRoom(id);
    if (!r.members.has(user.id)) fail(403, 'Join the live first');
    r.requests.add(user.id);
    send(r.host.id, { type: 'guest_request', roomId: r.id, user: publicUser(user) });
    return {};
  });
  on('POST', '/rooms/:id/approve', ({ user, params: [id], body }) => {
    const r = ownRoom(id, user);
    const guest = userById(Number(body.userId));
    if (!guest || !r.requests.has(guest.id)) fail(400, 'Request not found');
    if (r.guests.size >= MAX_GUESTS) fail(409, 'Guest seats are full');
    r.requests.delete(guest.id); r.guests.add(guest.id);
    send(guest.id, { type: 'guest_approved', roomId: r.id, token: lk.join(guest, r.id, true) });
    return {};
  });
  on('POST', '/rooms/:id/kick', ({ user, params: [id], body }) => {
    const r = ownRoom(id, user);
    const target = Number(body.userId);
    if (target === user.id) fail(400, 'You cannot remove yourself');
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
    if (mine === theirs || mine.pk || theirs.pk || blocked(user.id, theirs.host.id)) fail(409, 'PK is not possible');
    theirs.pkInvite = mine.id;
    send(theirs.host.id, { type: 'pk_invite', roomId: theirs.id, from: summary(mine) });
    return {};
  });
  on('POST', '/rooms/:id/pk/accept', ({ user, params: [id] }) => {
    const mine = ownRoom(id, user);
    const theirs = getRoom(mine.pkInvite);
    mine.pkInvite = null;
    if (mine.pk || theirs.pk) fail(409, 'A PK is already running');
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
    if (!to || to.id === user.id || to.banned || blocked(user.id, to.id)) fail(400, 'Call not possible');
    if (!streams.has(to.id)) fail(409, 'User is offline');
    if (user.coins < to.call_rate) fail(402, 'Not enough coins');
    for (const c of calls.values()) if ([c.from, c.to].some((x) => x === user.id || x === to.id)) fail(409, 'Line is busy');
    const c = { id: `call-${randomUUID()}`, from: user.id, to: to.id, rate: to.call_rate, active: false };
    calls.set(c.id, c);
    send(to.id, { type: 'call_invite', callId: c.id, from: publicUser(user), rate: c.rate });
    c.timer = setTimeout(() => endCall(c, 'no_answer'), 30_000);
    return { callId: c.id, rate: c.rate };
  });
  on('POST', '/calls/:id/accept', ({ user, params: [id] }) => {
    const c = calls.get(id);
    if (!c || c.to !== user.id || c.active) fail(404, 'Call not found');
    clearTimeout(c.timer);
    c.active = true;
    if (!billCall(c)) fail(402, 'Caller does not have enough coins');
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
    if (!Number.isInteger(rate) || rate < 10 || rate > 5000) fail(400, 'Rate must be 10 to 5000');
    run('UPDATE users SET call_rate=? WHERE id=?', rate, user.id);
    return {};
  });

  // ---- Wallet ----
  on('GET', '/wallet', ({ user }) => ({
    coins: user.coins, gold: user.gold, currency, packs: COIN_PACKS, methods: accounts(), minWithdraw: 1000,
    devTopup: cfg.DEV_TOPUP === '1',
    history: all('SELECT coins,gold,reason,at FROM ledger WHERE user_id=? ORDER BY id DESC LIMIT 50', user.id),
    purchases: all('SELECT coins,price,currency,status,at FROM topups WHERE user_id=? ORDER BY id DESC LIMIT 10', user.id),
    withdrawals: all('SELECT gold,status,at FROM withdrawals WHERE user_id=? ORDER BY id DESC LIMIT 10', user.id),
  }));
  on('POST', '/wallet/dev-topup', ({ user }) => {
    if (cfg.DEV_TOPUP !== '1') fail(403, 'Free test coins are turned off');
    tx(db, () => move(user.id, 1000, 0, 'dev_topup'));
    return { coins: userById(user.id).coins };
  });
  // Real money: the buyer sends it to your account, then you verify it in /admin
  on('POST', '/wallet/topup', ({ user, body }) => {
    const pack = COIN_PACKS.find((p) => p.id === body.packId) ?? fail(400, 'Unknown coin pack');
    const method = accounts().find((m) => m.id === body.method) ?? fail(400, 'Payment method not available');
    const txn = String(body.txnId ?? '').replace(/\s/g, '').toUpperCase();
    if (!/^[A-Z0-9-]{6,40}$/.test(txn)) fail(400, 'Enter the transaction ID from your payment receipt');
    if (q("SELECT COUNT(*) AS n FROM topups WHERE user_id=? AND status='pending'", user.id).n >= 5) fail(429, 'Wait for your pending purchases to be checked');
    if (q("SELECT 1 FROM topups WHERE method=? AND txn=? AND status<>'rejected'", method.id, txn)) fail(409, 'This transaction ID was already used');
    run('INSERT INTO topups(user_id,coins,price,currency,method,txn,at) VALUES(?,?,?,?,?,?,?)',
      user.id, pack.coins, pack.price, currency, method.id, txn, Date.now());
    return {};
  });
  on('POST', '/wallet/withdraw', ({ user, body }) => {
    const gold = Number(body.gold);
    const method = Object.hasOwn(METHODS, body.method) ? body.method : fail(400, 'Choose a payment method');
    const account = String(body.account ?? '').trim().slice(0, 100);
    if (!Number.isInteger(gold) || gold < 1000 || !account) fail(400, 'Minimum 1000 Gold, and enter your account number');
    tx(db, () => {
      move(user.id, 0, -gold, 'withdraw');
      run('INSERT INTO withdrawals(user_id,gold,method,account,at) VALUES(?,?,?,?,?)', user.id, gold, method, account, Date.now());
    });
    return {};
  });

  // ---- Safety ----
  on('POST', '/users/:id/block', ({ user, params: [id] }) => {
    run('INSERT OR IGNORE INTO blocks VALUES(?,?)', user.id, Number(id));
    run('DELETE FROM follows WHERE (follower=? AND target=?) OR (follower=? AND target=?)', user.id, Number(id), Number(id), user.id);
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
    topups: all("SELECT t.*, u.username, u.uid FROM topups t JOIN users u ON u.id=t.user_id WHERE status='pending' ORDER BY t.id"),
    withdrawals: all("SELECT w.*, u.username, u.uid FROM withdrawals w JOIN users u ON u.id=w.user_id WHERE status='pending' ORDER BY w.id"),
  }), 'admin');
  // Only a pending row can be decided, so nothing is ever credited or refunded twice
  function decide(table, id, action, apply) {
    if (!['approve', 'reject'].includes(action)) fail(404, 'Not found');
    tx(db, () => {
      const row = q(`SELECT * FROM ${table} WHERE id=? AND status='pending'`, Number(id)) ?? fail(409, 'Already decided');
      run(`UPDATE ${table} SET status=? WHERE id=?`, action === 'approve' ? 'approved' : 'rejected', row.id);
      apply(row);
    });
    return {};
  }
  on('POST', '/admin/topups/:id/:action', ({ params: [id, action] }) => decide('topups', id, action, (t) => {
    if (action === 'approve') move(t.user_id, t.coins, 0, 'purchase');
  }), 'admin');
  on('POST', '/admin/withdrawals/:id/:action', ({ params: [id, action] }) => decide('withdrawals', id, action, (w) => {
    if (action === 'reject') move(w.user_id, 0, w.gold, 'withdraw_refund');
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

  function limit(key, max, windowMs = 60_000) {
    const now = Date.now();
    const h = hits.get(key);
    if (!h || now - h.start > h.windowMs) hits.set(key, { start: now, n: 1, windowMs });
    else if (++h.n > max) fail(429, 'Too many requests, try again shortly');
  }
  // Behind a hosting proxy (TRUST_PROXY=1) every socket has the proxy's address
  const clientIp = (req) => (cfg.TRUST_PROXY === '1' && String(req.headers['x-forwarded-for'] ?? '').split(',').pop().trim())
    || req.socket.remoteAddress;
  const page = (res, status, html) => {
    res.writeHead(status, { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store' });
    res.end(html);
  };
  const note = (title, big = '') => `<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><body style="font-family:system-ui;text-align:center;padding:40px"><h2>${title}</h2><h1 style="font-size:48px;letter-spacing:6px">${big}</h1>`;

  async function readBody(req) {
    let raw = '';
    for await (const chunk of req) {
      raw += chunk;
      if (raw.length > 10_000) fail(413, 'Request too large');
    }
    try { return raw ? JSON.parse(raw) ?? {} : {}; } catch { return fail(400, 'Invalid JSON'); }
  }

  const server = http.createServer(async (req, res) => {
    const reply = (status, data) => {
      res.writeHead(status, { 'content-type': 'application/json' });
      res.end(JSON.stringify(data));
    };
    // The browser version lives on another domain. Sign-in uses a header, not cookies.
    res.setHeader('access-control-allow-origin', '*');
    res.setHeader('access-control-allow-headers', 'authorization, content-type');
    res.setHeader('access-control-allow-methods', 'GET, POST');
    if (req.method === 'OPTIONS') return res.writeHead(204).end();
    try {
      const path = req.url.split('?')[0];
      const auth = () => {
        const data = verifyJwt((req.headers.authorization ?? '').replace('Bearer ', ''), cfg.JWT_SECRET);
        const u = data && userById(data.uid);
        if (!u || u.banned) fail(401, 'Please sign in again');
        return u;
      };

      if (req.method === 'GET' && path === '/admin') return page(res, 200, adminPage);
      const callback = req.method === 'GET' && path.match(/^\/auth\/(google|tiktok)\/callback$/);
      if (callback) {
        limit(`auth:${clientIp(req)}`, 30);
        try {
          const code = await oauthCallback(callback[1], new URL(req.url, 'http://x').searchParams);
          return page(res, 200, note('Enter this code in the Who Live app. Never share it with anyone.', code));
        } catch (e) {
          if (!e.status) console.error(e);
          return page(res, e.status ?? 500, note('Sign-in failed. Close this page and try again.'));
        }
      }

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
          // Lost connection ends lives and calls so billing cannot keep running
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
          if (!sameKey(req.headers['x-admin-key'], cfg.ADMIN_KEY)) fail(403, 'Wrong admin key');
        } else if (r.open) limit(`auth:${clientIp(req)}`, 30);
        else { user = auth(); limit(`user:${user.id}`, 240); }
        const body = await readBody(req);
        return reply(200, await r.handler({ user, body, params: m.slice(1) }));
      }
      fail(404, 'Not found');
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
