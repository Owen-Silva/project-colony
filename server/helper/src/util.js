// Small shared helpers: config, UTC days, JSON responses, bounded body reading, cost.

export const DAY_SECONDS = 86400;
export const RETENTION_SECONDS = 30 * DAY_SECONDS;
export const REVIEW_LOOKBACK_SECONDS = 7 * DAY_SECONDS;
// 16 KB: room for the optional world snapshot (6000 characters, mostly ASCII) plus the question.
export const MAX_BODY_BYTES = 16384;
export const MAX_QUESTION_CHARS = 400;
// The optional world snapshot is cut to this many characters (never rejected for length).
export const MAX_WORLD_CHARS = 6000;
export const INSTALL_ID_RE = /^[0-9a-f]{32}$/;

function num(value, fallback) {
  const n = Number(value);
  return Number.isFinite(n) && n >= 0 ? n : fallback;
}

// Reads the [vars] (strings) into numbers, with the contract's defaults when a var is missing.
export function readConfig(env) {
  return {
    enabled: String(env.HELPER_ENABLED ?? "1") === "1",
    dailyLimit: Math.floor(num(env.DAILY_LIMIT, 150)),
    raisedLimit: Math.floor(num(env.RAISED_LIMIT, 300)),
    burstMs: Math.round(num(env.BURST_SECONDS, 3) * 1000),
    dailyCapMicroUsd: Math.round(num(env.DAILY_CAP_USD, 6.5) * 1e6),
    prices: {
      input: num(env.PRICE_INPUT_PER_MTOK, 0.1),
      output: num(env.PRICE_OUTPUT_PER_MTOK, 0.5),
      cacheRead: num(env.PRICE_CACHE_READ_PER_MTOK, 0.01),
      cacheWrite5m: num(env.PRICE_CACHE_WRITE_5M_PER_MTOK, 0.125),
      cacheWrite1h: num(env.PRICE_CACHE_WRITE_1H_PER_MTOK, 0.2),
    },
  };
}

export const utcDay = (nowMs) => Math.floor(nowMs / 1000 / DAY_SECONDS);
export const nextMidnight = (nowMs) => (utcDay(nowMs) + 1) * DAY_SECONDS;
export const unixSeconds = (nowMs) => Math.floor(nowMs / 1000);

// Cost of one call in integer micro-dollars, from the API's usage numbers.
// A price in USD per million tokens equals micro-dollars per token, so micro = sum(tokens x price).
// Cache writes without a TTL breakdown are priced as 1-hour writes (the only TTL this Worker sends).
// Prompts over 100K tokens bill at 5x on Haiku 5.5; the guide is far below that, but the rule is applied anyway.
export function costMicroUsd(usage, prices) {
  const u = usage ?? {};
  const input = u.input_tokens ?? 0;
  const output = u.output_tokens ?? 0;
  const read = u.cache_read_input_tokens ?? 0;
  const written = u.cache_creation_input_tokens ?? 0;
  let w1h = written;
  let w5m = 0;
  if (u.cache_creation && typeof u.cache_creation === "object") {
    w5m = u.cache_creation.ephemeral_5m_input_tokens ?? 0;
    w1h = u.cache_creation.ephemeral_1h_input_tokens ?? 0;
    const rest = written - w5m - w1h;
    if (rest > 0) w1h += rest;
  }
  const longPrompt = input + read + written > 100_000 ? 5 : 1;
  const micro =
    longPrompt *
    (input * prices.input +
      read * prices.cacheRead +
      w5m * prices.cacheWrite5m +
      w1h * prices.cacheWrite1h +
      output * prices.output);
  return Math.ceil(micro);
}

// Log-safe text: anything that looks like an API key becomes "<redacted>". A header-value TypeError quotes the
// bad value, which can be the key (or a masked copy of it), so "sk-" runs (including mask characters such as
// * or the ellipsis) and any 20+ character base64/hex-like run that contains a digit are replaced. Exact
// values in `secrets` (e.g. the configured key) are replaced too. Pure; never throws.
const SK_RUN_RE = /sk-[^\s"'`<>()[\]{},;]+/g;
const LONG_TOKEN_RE = /[A-Za-z0-9+/=_-]{20,}/g;
export function redactSecrets(text, secrets = []) {
  let out = String(text ?? "");
  for (const s of secrets) {
    if (typeof s === "string" && s.length >= 8) out = out.split(s).join("<redacted>");
  }
  return out.replace(SK_RUN_RE, "<redacted>").replace(LONG_TOKEN_RE, (m) => (/\d/.test(m) ? "<redacted>" : m));
}

// "Name: message" for any thrown value, plus one level of `cause` (the SDK wraps fetch failures in an
// APIConnectionError whose cause is the real TypeError). Redacted, then cut to `max`.
export const MAX_ERROR_LOG_CHARS = 200;
export function describeError(err, secrets = [], max = MAX_ERROR_LOG_CHARS) {
  const one = (e) => {
    if (e === null || e === undefined) return String(e);
    if (typeof e !== "object") return `${typeof e}: ${String(e)}`;
    const name = typeof e.name === "string" && e.name ? e.name : "Error";
    return typeof e.message === "string" && e.message ? `${name}: ${e.message}` : name;
  };
  let text;
  try {
    text = one(err);
    const cause = err && typeof err === "object" ? err.cause : undefined;
    if (cause !== undefined && cause !== null) text += ` (cause ${one(cause)})`;
  } catch {
    text = "unreadable error";
  }
  const safe = redactSecrets(text, secrets).replace(/\s+/g, " ").trim();
  return safe.length > max ? safe.slice(0, max - 1) + "…" : safe;
}

export function json(status, body, extraHeaders = {}) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store",
      ...extraHeaders,
    },
  });
}

export const badRequest = (message) => json(400, { ok: false, error: "bad_request", message });

// Reads a request body, refusing more than maxBytes without buffering the rest.
export async function readBodyLimited(request, maxBytes = MAX_BODY_BYTES) {
  const declared = Number(request.headers.get("content-length"));
  if (Number.isFinite(declared) && declared > maxBytes) return { tooLarge: true };
  if (!request.body) return { text: "" };
  const reader = request.body.getReader();
  const chunks = [];
  let size = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.byteLength;
    if (size > maxBytes) {
      await reader.cancel().catch(() => {});
      return { tooLarge: true };
    }
    chunks.push(value);
  }
  const buf = new Uint8Array(size);
  let off = 0;
  for (const c of chunks) {
    buf.set(c, off);
    off += c.byteLength;
  }
  try {
    return { text: new TextDecoder("utf-8", { fatal: true }).decode(buf) };
  } catch {
    return { badEncoding: true };
  }
}

// Parses a player request body: JSON object with a valid install_id.
export async function readPlayerBody(request) {
  const body = await readBodyLimited(request);
  if (body.tooLarge) return { error: badRequest(`body over ${MAX_BODY_BYTES} bytes`) };
  if (body.badEncoding) return { error: badRequest("body is not UTF-8") };
  let data;
  try {
    data = JSON.parse(body.text);
  } catch {
    return { error: badRequest("body is not JSON") };
  }
  if (!data || typeof data !== "object" || Array.isArray(data)) return { error: badRequest("body is not a JSON object") };
  if (typeof data.install_id !== "string" || !INSTALL_ID_RE.test(data.install_id)) {
    return { error: badRequest("install_id must be 32 lowercase hex characters") };
  }
  return { data };
}
