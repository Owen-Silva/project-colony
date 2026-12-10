// Player endpoints: POST /v1/ask, /v1/status, /v1/request-more (API.md "Player endpoints").
// Never logs question text, world snapshots or install ids; never stores the world snapshot.
import Anthropic from "@anthropic-ai/sdk";
import { FIXED_LINES, MAX_TOKENS, MODEL, OUTPUT_SCHEMA, SYSTEM_TEXT, cleanAnswer } from "./rules.js";
import {
  MAX_QUESTION_CHARS,
  MAX_WORLD_CHARS,
  badRequest,
  costMicroUsd,
  describeError,
  json,
  nextMidnight,
  readConfig,
  readPlayerBody,
  utcDay,
} from "./util.js";
import * as q from "./db.js";

// The optional world snapshot (API.md /v1/ask): cut to MAX_WORLD_CHARS code points, control characters other
// than newline and tab removed, and anything that could close or open the wrapping tag defused, so player-typed
// names inside it can't break out of the block. Returns "" when there is nothing to send.
export function cleanWorld(world) {
  if (typeof world !== "string") return "";
  let s = world.replace(/\r\n?/g, "\n").replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/g, "");
  s = s.replace(/<\s*\/?\s*(world_snapshot|question)\b[^>\n]{0,40}>?/gi, "[tag]");
  const chars = [...s];
  if (chars.length > MAX_WORLD_CHARS) s = chars.slice(0, MAX_WORLD_CHARS).join("");
  return s.trim();
}

// The request body sent to the Messages API. Single turn, no history, no sampling parameters, no
// prefill, thinking left at the model default (adaptive) with low effort. The world snapshot (when sent) goes in
// the user turn, after the cached system prompt, so the cache still hits; without one the user turn is unchanged.
export function buildMessageParams(question, world = "") {
  const q = `<question>\n${question}\n</question>`;
  const content = world ? `<world_snapshot>\n${world}\n</world_snapshot>\n\n${q}` : q;
  return {
    model: MODEL,
    max_tokens: MAX_TOKENS,
    system: [{ type: "text", text: SYSTEM_TEXT, cache_control: { type: "ephemeral", ttl: "1h" } }],
    messages: [{ role: "user", content }],
    output_config: { effort: "low", format: { type: "json_schema", schema: OUTPUT_SCHEMA } },
  };
}

class UpstreamError extends Error {}

// Calls Claude and turns the response into { kind, answer, usage }. Throws UpstreamError (with any
// usage already billed attached) when there is no usable answer.
async function callClaude(client, question, world) {
  const msg = await client.messages.create(buildMessageParams(question, world));
  const usage = msg.usage;
  if (msg.stop_reason === "refusal") return { kind: "declined", answer: FIXED_LINES.declined, usage };
  if (msg.stop_reason !== "end_turn") {
    // max_tokens (thinking plus answer ran out) or anything unexpected: an upstream failure, not counted.
    throw Object.assign(new UpstreamError(`stop_reason ${msg.stop_reason}`), { usage });
  }
  const text = msg.content
    .filter((b) => b.type === "text")
    .map((b) => b.text)
    .join("");
  let parsed;
  try {
    parsed = JSON.parse(text);
  } catch {
    throw Object.assign(new UpstreamError("output is not JSON"), { usage });
  }
  const kind = parsed?.kind;
  if (kind === "strategy" || kind === "off_topic") return { kind, answer: FIXED_LINES[kind], usage };
  if (kind !== "answer") throw Object.assign(new UpstreamError("unknown kind"), { usage });
  const answer = cleanAnswer(parsed.answer ?? "");
  if (!answer) throw Object.assign(new UpstreamError("empty answer"), { usage });
  return { kind, answer, usage };
}

// Why asks are refused right now: "off" (HELPER_ENABLED = "0" or no API key: paused by hand, no set end),
// "budget" (the day's global spend cap is used up: back at the next 00:00 UTC), or null (open).
async function pauseReason(env, db, cfg, nowMs) {
  if (!cfg.enabled || !env.ANTHROPIC_API_KEY) return "off";
  return (await q.spentToday(db, nowMs)) >= cfg.dailyCapMicroUsd ? "budget" : null;
}

export async function handleAsk(request, env, deps) {
  const parsed = await readPlayerBody(request);
  if (parsed.error) return parsed.error;
  const { install_id: installId } = parsed.data;
  if (typeof parsed.data.question !== "string") return badRequest("question must be a string");
  const question = parsed.data.question.trim();
  const chars = [...question].length;
  if (chars < 1) return badRequest("question is empty");
  if (chars > MAX_QUESTION_CHARS) return badRequest(`question over ${MAX_QUESTION_CHARS} characters`);
  // Optional (older game builds send none). Too long is cut, never refused; it is never stored or logged.
  const rawWorld = parsed.data.world;
  if (rawWorld !== undefined && typeof rawWorld !== "string") return badRequest("world must be a string");
  const world = cleanWorld(rawWorld);

  const cfg = readConfig(env);
  const db = env.DB;
  const nowMs = deps.now();
  const resetsAt = nextMidnight(nowMs);
  const day = utcDay(nowMs);

  // Global switch and daily budget, checked before the call. Calls already in flight can still finish,
  // so the day's spend can overshoot the cap by at most (calls in flight) x (cost of one call).
  // "off" gets its own error (no reset time: it isn't coming back at midnight). Older game builds don't know
  // "unavailable" and show their generic "try again later" line, which is still true.
  const pause = await pauseReason(env, db, cfg, nowMs);
  if (pause === "off") return json(503, { ok: false, error: "unavailable" });
  if (pause === "budget") return json(503, { ok: false, error: "paused", resets_at: resetsAt });

  const reserved = await q.reserveQuestion(db, installId, nowMs, cfg);
  if (!reserved) {
    const cur = await q.getInstall(db, installId, nowMs, cfg);
    if (cur && cur.count >= cur.limit) {
      return json(429, {
        ok: false,
        error: "limit",
        remaining: 0,
        limit: cur.limit,
        resets_at: resetsAt,
        request_pending: await q.hasPendingRequest(db, installId, nowMs),
      });
    }
    const waitMs = cur ? cur.lastAskMs + cfg.burstMs - nowMs : cfg.burstMs;
    return json(429, { ok: false, error: "burst", retry_after: Math.max(1, Math.ceil(waitMs / 1000)) });
  }

  const client = deps.makeClient(env);
  let result;
  try {
    result = await callClaude(client, question, world);
  } catch (err) {
    await q.refundQuestion(db, installId, day);
    if (err?.usage) await q.addSpend(db, day, costMicroUsd(err.usage, cfg.prices));
    const status = err instanceof Anthropic.APIError ? (err.status ?? "connection") : err?.name;
    // UpstreamError messages are our own fixed strings. Anything else (SDK API/connection errors, a TypeError from
    // a bad header value, ...) logs its name and message, redacted so a quoted key never reaches the log.
    deps.log("upstream failure", status, err instanceof UpstreamError ? err.message : describeError(err, [env.ANTHROPIC_API_KEY]));
    return json(502, { ok: false, error: "upstream" });
  }

  await q.addSpend(db, day, costMicroUsd(result.usage, cfg.prices));
  await q.recordQuestion(db, installId, nowMs, result.kind, question);
  return json(200, {
    ok: true,
    kind: result.kind,
    answer: result.answer,
    remaining: Math.max(0, reserved.limit - reserved.count),
    limit: reserved.limit,
    resets_at: resetsAt,
  });
}

export async function handleStatus(request, env, deps) {
  const parsed = await readPlayerBody(request);
  if (parsed.error) return parsed.error;
  const installId = parsed.data.install_id;
  const cfg = readConfig(env);
  const nowMs = deps.now();
  const cur = await q.getInstall(env.DB, installId, nowMs, cfg);
  const limit = cur ? cur.limit : cfg.dailyLimit;
  const count = cur ? cur.count : 0;
  const pause = await pauseReason(env, env.DB, cfg, nowMs);
  return json(200, {
    ok: true,
    remaining: Math.max(0, limit - count),
    limit,
    resets_at: nextMidnight(nowMs),
    request_pending: await q.hasPendingRequest(env.DB, installId, nowMs),
    paused: pause !== null,
    unavailable: pause === "off",
  });
}

export async function handleRequestMore(request, env, deps) {
  const parsed = await readPlayerBody(request);
  if (parsed.error) return parsed.error;
  const installId = parsed.data.install_id;
  const cfg = readConfig(env);
  const nowMs = deps.now();
  const cur = await q.getInstall(env.DB, installId, nowMs, cfg);
  const remaining = cur ? Math.max(0, cur.limit - cur.count) : cfg.dailyLimit;
  if (remaining > 0) return json(409, { ok: false, error: "not_at_limit", remaining });
  const outcome = await q.fileLimitRequest(env.DB, installId, nowMs);
  if (outcome === "request_today") return json(429, { ok: false, error: "request_today" });
  return json(200, { ok: true, request_pending: true, already: outcome === "already" });
}
