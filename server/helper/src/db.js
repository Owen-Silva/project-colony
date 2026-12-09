// D1 queries. Every read of stored player data filters to the last 30 days, so expired rows never show
// even if the purge cron lags. Times: see migrations/0001_init.sql.
import { RETENTION_SECONDS, REVIEW_LOOKBACK_SECONDS, unixSeconds, utcDay } from "./util.js";

const cutoffOf = (nowMs) => unixSeconds(nowMs) - RETENTION_SECONDS;

// Effective limit: the approved override if it is higher than the default.
const LIMIT_SQL = "MAX(COALESCE(limit_override, 0), ?2)";

// Today's usage for one install (null if unknown or expired).
export async function getInstall(db, installId, nowMs, cfg) {
  const today = utcDay(nowMs);
  const row = await db
    .prepare(
      `SELECT CASE WHEN day = ?3 THEN day_count ELSE 0 END AS count, ${LIMIT_SQL} AS lim, last_ask_ms
         FROM installs
        WHERE install_id = ?1 AND COALESCE(last_active_at, first_seen_at) >= ?4`,
    )
    .bind(installId, cfg.dailyLimit, today, cutoffOf(nowMs))
    .first();
  return row ? { count: row.count, limit: row.lim, lastAskMs: row.last_ask_ms } : null;
}

export async function hasPendingRequest(db, installId, nowMs) {
  const row = await db
    .prepare("SELECT 1 AS x FROM limit_requests WHERE install_id = ?1 AND status = 'pending' AND requested_at >= ?2 LIMIT 1")
    .bind(installId, cutoffOf(nowMs))
    .first();
  return !!row;
}

export async function spentToday(db, nowMs) {
  const row = await db.prepare("SELECT micro_usd FROM spend WHERE day = ?1").bind(utcDay(nowMs)).first();
  return row ? row.micro_usd : 0;
}

// Atomically reserves one question: creates the install row or bumps today's count, but only if the
// install is under its limit and its last question was at least burstMs ago. Returns the new count,
// or null when nothing changed (limit or burst; the caller looks up which).
export async function reserveQuestion(db, installId, nowMs, cfg) {
  const today = utcDay(nowMs);
  const row = await db
    .prepare(
      `INSERT INTO installs (install_id, first_seen_at, last_active_at, day, day_count, last_ask_ms)
       VALUES (?1, ?5, NULL, ?3, 1, ?4)
       ON CONFLICT (install_id) DO UPDATE SET
         day_count = CASE WHEN installs.day = ?3 THEN installs.day_count + 1 ELSE 1 END,
         day = ?3,
         last_ask_ms = ?4,
         -- a row past retention that the purge has not reached yet starts over as a new install
         limit_override = CASE WHEN COALESCE(installs.last_active_at, installs.first_seen_at) < ?7
                               THEN NULL ELSE installs.limit_override END,
         first_seen_at = CASE WHEN COALESCE(installs.last_active_at, installs.first_seen_at) < ?7
                              THEN ?5 ELSE installs.first_seen_at END
       WHERE installs.last_ask_ms <= ?4 - ?6
         AND (CASE WHEN installs.day = ?3 THEN installs.day_count ELSE 0 END)
             < MAX(COALESCE(installs.limit_override, 0), ?2)
       RETURNING day_count AS count, MAX(COALESCE(limit_override, 0), ?2) AS lim`,
    )
    .bind(installId, cfg.dailyLimit, today, nowMs, unixSeconds(nowMs), cfg.burstMs, cutoffOf(nowMs))
    .first();
  return row ? { count: row.count, limit: row.lim } : null;
}

// Gives a reservation back after an upstream failure. Drops the install row again if this was its
// first-ever question (nothing about a failed call is kept).
export async function refundQuestion(db, installId, reservedDay) {
  await db.batch([
    db
      .prepare("UPDATE installs SET day_count = MAX(day_count - 1, 0) WHERE install_id = ?1 AND day = ?2")
      .bind(installId, reservedDay),
    db
      .prepare("DELETE FROM installs WHERE install_id = ?1 AND last_active_at IS NULL AND day_count = 0 AND limit_override IS NULL")
      .bind(installId),
  ]);
}

// Records an answered question (the question and its label, never the answer).
export async function recordQuestion(db, installId, nowMs, kind, question) {
  const at = unixSeconds(nowMs);
  await db.batch([
    db.prepare("INSERT INTO questions (install_id, asked_at, kind, question) VALUES (?1, ?2, ?3, ?4)").bind(installId, at, kind, question),
    db.prepare("UPDATE installs SET last_active_at = ?2 WHERE install_id = ?1").bind(installId, at),
  ]);
}

export async function addSpend(db, day, microUsd) {
  await db
    .prepare(
      `INSERT INTO spend (day, micro_usd, calls) VALUES (?1, ?2, 1)
       ON CONFLICT (day) DO UPDATE SET micro_usd = spend.micro_usd + excluded.micro_usd, calls = spend.calls + 1`,
    )
    .bind(day, microUsd)
    .run();
}

// Files a limit request. Returns "created" | "already" | "request_today".
export async function fileLimitRequest(db, installId, nowMs) {
  if (await hasPendingRequest(db, installId, nowMs)) return "already";
  const today = utcDay(nowMs);
  const res = await db
    .prepare("INSERT INTO limit_requests (install_id, requested_at, day) VALUES (?1, ?2, ?3) ON CONFLICT DO NOTHING")
    .bind(installId, unixSeconds(nowMs), today)
    .run();
  if (res.meta.changes === 1) return "created";
  // Lost a race or one exists today: report which.
  return (await hasPendingRequest(db, installId, nowMs)) ? "already" : "request_today";
}

// Purge: everything the contract says is deleted after 30 days.
export async function purgeExpired(db, nowMs) {
  const cutoff = cutoffOf(nowMs);
  const res = await db.batch([
    db.prepare("DELETE FROM questions WHERE asked_at < ?1").bind(cutoff),
    db.prepare("DELETE FROM limit_requests WHERE requested_at < ?1").bind(cutoff),
    db.prepare("DELETE FROM installs WHERE COALESCE(last_active_at, first_seen_at) < ?1").bind(cutoff),
  ]);
  return { questions: res[0].meta.changes, requests: res[1].meta.changes, installs: res[2].meta.changes };
}

// ---- review ----

export async function listRequests(db, nowMs, cfg) {
  const cutoff = cutoffOf(nowMs);
  const today = utcDay(nowMs);
  const { results } = await db
    .prepare(
      `SELECT r.id, r.install_id, r.requested_at, r.status, r.decision, r.decided_at,
              CASE WHEN i.day = ?3 THEN i.day_count ELSE 0 END AS today_count,
              MAX(COALESCE(i.limit_override, 0), ?2) AS lim
         FROM limit_requests r
         LEFT JOIN installs i ON i.install_id = r.install_id
        WHERE r.requested_at >= ?1
        ORDER BY (r.status = 'pending') DESC, r.requested_at DESC
        LIMIT 200`,
    )
    .bind(cutoff, cfg.dailyLimit, today)
    .all();
  const out = [];
  for (const r of results) {
    const item = {
      id: r.id,
      install_id: r.install_id,
      requested_at: r.requested_at,
      status: r.status,
      decision: r.decision ?? null,
      decided_at: r.decided_at ?? null,
      today_count: r.today_count ?? 0,
      limit: r.lim ?? cfg.dailyLimit,
    };
    if (r.status === "pending") item.questions = await questionsBefore(db, r.install_id, r.requested_at, nowMs);
    out.push(item);
  }
  return out;
}

// The install's questions from the 7 days before the request (and never older than 30 days).
export async function questionsBefore(db, installId, requestedAt, nowMs) {
  const from = Math.max(requestedAt - REVIEW_LOOKBACK_SECONDS, cutoffOf(nowMs));
  const { results } = await db
    .prepare(
      `SELECT asked_at, kind, question FROM questions
        WHERE install_id = ?1 AND asked_at >= ?2 AND asked_at <= ?3
        ORDER BY asked_at ASC, id ASC LIMIT 1000`,
    )
    .bind(installId, from, requestedAt)
    .all();
  return results.map((q) => ({ asked_at: q.asked_at, kind: q.kind, question: q.question }));
}

// Approve (mode "reset" | "raise") or deny a pending request. Returns false if it is not pending.
export async function decideRequest(db, id, action, nowMs, cfg) {
  const at = unixSeconds(nowMs);
  const status = action === "deny" ? "denied" : "approved";
  const row = await db
    .prepare(
      `UPDATE limit_requests SET status = ?2, decision = ?3, decided_at = ?4
        WHERE id = ?1 AND status = 'pending' AND requested_at >= ?5
        RETURNING install_id`,
    )
    .bind(id, status, action, at, cutoffOf(nowMs))
    .first();
  if (!row) return false;
  if (action === "reset") {
    await db.prepare("UPDATE installs SET day = ?2, day_count = 0 WHERE install_id = ?1").bind(row.install_id, utcDay(nowMs)).run();
  } else if (action === "raise") {
    await db
      .prepare("UPDATE installs SET limit_override = MAX(COALESCE(limit_override, 0), ?2) WHERE install_id = ?1")
      .bind(row.install_id, cfg.raisedLimit)
      .run();
  }
  return true;
}
