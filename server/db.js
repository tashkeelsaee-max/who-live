import { DatabaseSync } from 'node:sqlite';

export function openDb(path) {
  const db = new DatabaseSync(path);
  db.exec(`
    PRAGMA journal_mode = WAL;
    PRAGMA foreign_keys = ON;
    CREATE TABLE IF NOT EXISTS users(
      id INTEGER PRIMARY KEY, username TEXT UNIQUE NOT NULL, pass TEXT NOT NULL,
      coins INTEGER NOT NULL DEFAULT 0 CHECK(coins >= 0),
      diamonds INTEGER NOT NULL DEFAULT 0 CHECK(diamonds >= 0),
      call_rate INTEGER NOT NULL DEFAULT 60, banned INTEGER NOT NULL DEFAULT 0);
    CREATE TABLE IF NOT EXISTS ledger(
      id INTEGER PRIMARY KEY, user_id INTEGER NOT NULL, coins INTEGER NOT NULL DEFAULT 0,
      diamonds INTEGER NOT NULL DEFAULT 0, reason TEXT NOT NULL, at INTEGER NOT NULL);
    CREATE TABLE IF NOT EXISTS withdrawals(
      id INTEGER PRIMARY KEY, user_id INTEGER NOT NULL, diamonds INTEGER NOT NULL,
      account TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'pending', at INTEGER NOT NULL);
    CREATE TABLE IF NOT EXISTS blocks(user_id INTEGER, blocked_id INTEGER, PRIMARY KEY(user_id, blocked_id));
    CREATE TABLE IF NOT EXISTS reports(
      id INTEGER PRIMARY KEY, reporter INTEGER, target INTEGER, reason TEXT, at INTEGER);
  `);
  return db;
}

// Sab paise wale kaam ek transaction mein: ya poora ho, ya bilkul na ho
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
