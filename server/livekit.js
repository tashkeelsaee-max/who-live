import { signJwt } from './auth.js';

export function livekit(cfg) {
  const token = (identity, name, grant, ttl = 6 * 3600) =>
    signJwt({ iss: cfg.LIVEKIT_API_KEY, sub: String(identity), name, video: grant }, cfg.LIVEKIT_API_SECRET, ttl);

  // Server-side commands to LiveKit (remove someone, close a room)
  async function admin(method, room, body) {
    if (!cfg.LIVEKIT_URL || !cfg.LIVEKIT_API_SECRET) return;
    const url = `${cfg.LIVEKIT_URL.replace(/^ws/, 'http')}/twirp/livekit.RoomService/${method}`;
    const auth = token('server', 'server', { roomAdmin: true, roomCreate: true, room }, 60);
    try {
      const res = await fetch(url, {
        method: 'POST',
        headers: { authorization: `Bearer ${auth}`, 'content-type': 'application/json' },
        body: JSON.stringify(body),
      });
      if (!res.ok) console.error('LiveKit', method, res.status);
    } catch (e) {
      console.error('LiveKit', method, e.message);
    }
  }

  return {
    url: cfg.LIVEKIT_URL ?? '',
    join: (user, room, canPublish) =>
      token(user.id, user.username, { room, roomJoin: true, canPublish, canSubscribe: true, canPublishData: false }),
    deleteRoom: (room) => admin('DeleteRoom', room, { room }),
    remove: (room, id) => admin('RemoveParticipant', room, { room, identity: String(id) }),
  };
}
