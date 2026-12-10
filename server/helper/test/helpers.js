// Test harness: worker + D1 shim + injected clock + mock upstream (Anthropic API and Access certs).
import { generateKeyPairSync, createSign } from "node:crypto";
import { createWorker } from "../src/app.js";
import { _clearJwksCache } from "../src/access.js";
import { D1Shim } from "./d1-shim.js";

export const TEAM = "colonytest.cloudflareaccess.com";
export const AUD = "aud-tag-123";
export const OWNER = "owner@example.com";
export const BASE = "https://colony-helper.atlasstudio.software";
export const T0 = Date.UTC(2026, 11, 8, 12, 0, 0); // 2026-12-08 12:00 UTC

export const id = (n = 1) => n.toString(16).padStart(32, "0");

export function usage(o = {}) {
  return {
    input_tokens: 40,
    output_tokens: 250,
    cache_creation_input_tokens: 0,
    cache_read_input_tokens: 8000,
    cache_creation: { ephemeral_1h_input_tokens: 0, ephemeral_5m_input_tokens: 0 },
    ...o,
  };
}

export function message({ kind = "answer", answer = "Farms make food.", stop = "end_turn", text, usage: u } = {}) {
  return {
    id: "msg_test",
    type: "message",
    role: "assistant",
    model: "claude-haiku-5-5",
    content: [
      { type: "thinking", thinking: "", signature: "sig" },
      { type: "text", text: text ?? JSON.stringify({ kind, answer }) },
    ],
    stop_reason: stop,
    stop_sequence: null,
    stop_details: stop === "refusal" ? { type: "refusal", category: null, explanation: null } : null,
    usage: u ?? usage(),
  };
}

export function makeKeys() {
  const { publicKey, privateKey } = generateKeyPairSync("rsa", { modulusLength: 2048 });
  const jwk = publicKey.export({ format: "jwk" });
  return { privateKey, jwks: { keys: [{ ...jwk, kid: "k1", alg: "RS256", use: "sig" }] } };
}

const b64u = (obj) => Buffer.from(typeof obj === "string" ? obj : JSON.stringify(obj)).toString("base64url");

export function signJwt(privateKey, claims, header = { alg: "RS256", kid: "k1", typ: "JWT" }) {
  const data = `${b64u(header)}.${b64u(claims)}`;
  const sig = createSign("RSA-SHA256").update(data).sign(privateKey).toString("base64url");
  return `${data}.${sig}`;
}

export function setup({ env: envOver = {}, now = T0 } = {}) {
  _clearJwksCache();
  const db = new D1Shim();
  const clock = { now };
  const upstream = { queue: [], requests: [], certsCalls: 0, jwks: { keys: [] } };
  const logs = [];
  const fetchMock = async (input, init = {}) => {
    const req = input instanceof Request ? input : null;
    const url = String(req ? req.url : input);
    if (url === `https://${TEAM}/cdn-cgi/access/certs`) {
      upstream.certsCalls++;
      return new Response(JSON.stringify(upstream.jwks), { status: 200, headers: { "content-type": "application/json" } });
    }
    if (url.startsWith("https://api.anthropic.com/v1/messages")) {
      const bodyText = req ? await req.text() : String(init.body);
      const headers = new Headers(req ? req.headers : init.headers);
      upstream.requests.push({ url, body: JSON.parse(bodyText), headers });
      const next = upstream.queue.shift() ?? { status: 200, body: message() };
      if (next.throw) throw next.throw; // a network-level failure (the SDK wraps it in APIConnectionError)
      return new Response(JSON.stringify(next.body), {
        status: next.status,
        headers: { "content-type": "application/json", "request-id": "req_test" },
      });
    }
    throw new Error(`unexpected fetch ${url}`);
  };
  const worker = createWorker({
    now: () => clock.now,
    fetch: fetchMock,
    log: (...a) => logs.push(a.map(String).join(" ")),
    clientOptions: { maxRetries: 0 },
  });
  const env = {
    DB: db,
    ANTHROPIC_API_KEY: "sk-test",
    HELPER_ENABLED: "1",
    DAILY_LIMIT: "150",
    RAISED_LIMIT: "300",
    BURST_SECONDS: "3",
    DAILY_CAP_USD: "6.50",
    PRICE_INPUT_PER_MTOK: "0.10",
    PRICE_OUTPUT_PER_MTOK: "0.50",
    PRICE_CACHE_READ_PER_MTOK: "0.01",
    PRICE_CACHE_WRITE_5M_PER_MTOK: "0.125",
    PRICE_CACHE_WRITE_1H_PER_MTOK: "0.20",
    ACCESS_TEAM_DOMAIN: TEAM,
    ACCESS_AUD: AUD,
    REVIEW_EMAILS: `Someone@Example.org, ${OWNER.toUpperCase()}`,
    ...envOver,
  };

  async function call(path, { method = "POST", body, headers = {}, raw } = {}) {
    const init = { method, headers: { "content-type": "application/json", ...headers } };
    if (method !== "GET") init.body = raw ?? JSON.stringify(body ?? {});
    const res = await worker.fetch(new Request(BASE + path, init), env, {});
    const text = await res.text();
    let data = null;
    try {
      data = JSON.parse(text);
    } catch {
      data = text;
    }
    return { status: res.status, data, headers: res.headers };
  }

  const ask = (question, installId = id(1)) => call("/v1/ask", { body: { install_id: installId, question } });
  const advance = (ms) => (clock.now += ms);
  return { db, env, worker, clock, upstream, logs, call, ask, advance };
}

// Asks n questions from one install, moving the clock past the burst guard each time.
export async function askMany(t, n, installId = id(1)) {
  let last;
  for (let i = 0; i < n; i++) {
    last = await t.ask(`question ${i}`, installId);
    t.advance(3000);
  }
  return last;
}
