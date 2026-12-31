import { DatabaseSync } from 'node:sqlite';
import { randomInt } from 'node:crypto';

export function assignUid(db, id) {
  for (;;) {
    const uid = randomInt(10_000_000, 100_000_000);
    if (!db.prepare('SELECT 1 FROM users WHERE uid=?').get(uid)) {
      db.prepare('UPDATE users SET uid=? WHERE id=?').run(uid, id);
      return;
    }
  }
}

export function openDb(path) {
  const db = new DatabaseSync(path);
  db.exec(`
    PRAGMA journal_mode = WAL;
    PRAGMA foreign_keys = ON;
    CREATE TABLE IF NOT EXISTS users(
      id INTEGER PRIMARY KEY, uid INTEGER, username TEXT UNIQUE NOT NULL, pass TEXT NOT NULL,
      coins INTEGER NOT NULL DEFAULT 0 CHECK(coins >= 0),
      gold INTEGER NOT NULL DEFAULT 0 CHECK(gold >= 0),
      call_rate INTEGER NOT NULL DEFAULT 60, banned INTEGER NOT NULL DEFAULT 0);
    CREATE TABLE IF NOT EXISTS follows(follower INTEGER, target INTEGER, PRIMARY KEY(follower, target));
    CREATE TABLE IF NOT EXISTS ledger(
      id INTEGER PRIMARY KEY, user_id INTEGER NOT NULL, coins INTEGER NOT NULL DEFAULT 0,
      gold INTEGER NOT NULL DEFAULT 0, reason TEXT NOT NULL, at INTEGER NOT NULL);
    CREATE TABLE IF NOT EXISTS withdrawals(
      id INTEGER PRIMARY KEY, user_id INTEGER NOT NULL, gold INTEGER NOT NULL, method TEXT NOT NULL,
      account TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'pending', at INTEGER NOT NULL);
    CREATE TABLE IF NOT EXISTS topups(
      id INTEGER PRIMARY KEY, user_id INTEGER NOT NULL, coins INTEGER NOT NULL, price INTEGER NOT NULL,
      currency TEXT NOT NULL, method TEXT NOT NULL, txn TEXT NOT NULL,
      status TEXT NOT NULL DEFAULT 'pending', at INTEGER NOT NULL);
    -- one real transaction ID can never be credited twice; a rejected one may be re-sent
    CREATE UNIQUE INDEX IF NOT EXISTS topup_txn ON topups(method, txn) WHERE status <> 'rejected';
    CREATE TABLE IF NOT EXISTS identities(
      provider TEXT NOT NULL, subject TEXT NOT NULL, user_id INTEGER NOT NULL, PRIMARY KEY(provider, subject));
    CREATE TABLE IF NOT EXISTS messages(
      id INTEGER PRIMARY KEY, sender INTEGER NOT NULL, receiver INTEGER NOT NULL, text TEXT NOT NULL, at INTEGER NOT NULL);
    CREATE TABLE IF NOT EXISTS blocks(user_id INTEGER, blocked_id INTEGER, PRIMARY KEY(user_id, blocked_id));
    CREATE TABLE IF NOT EXISTS reports(
      id INTEGER PRIMARY KEY, reporter INTEGER, target INTEGER, reason TEXT, at INTEGER);
  `);
  // UID: the public 8-digit number people use to find each other
  if (!db.prepare('PRAGMA table_info(users)').all().some((c) => c.name === 'uid')) db.exec('ALTER TABLE users ADD COLUMN uid INTEGER');
  db.exec('CREATE UNIQUE INDEX IF NOT EXISTS users_uid ON users(uid)');
  for (const { id } of db.prepare('SELECT id FROM users WHERE uid IS NULL').all()) assignUid(db, id);
  return db;
}

// Every money change runs in one transaction: all of it happens or none of it
export function tx(db, fn) {
  db.exec('BEGIN IMMEDIATE');
  try {
    const out = fn();
    db.exec('COMMIT');
    return out;
  } catch (e) {
    db.exec('ROLLBACK');
    throw e;
  }
}
