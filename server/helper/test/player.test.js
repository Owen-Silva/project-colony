import { test } from "node:test";
import assert from "node:assert/strict";
import { setup, askMany, id, message, usage, T0 } from "./helpers.js";
import { FIXED_LINES, SYSTEM_TEXT } from "../src/rules.js";
import { costMicroUsd, readConfig } from "../src/util.js";

const NEXT_MIDNIGHT = Date.UTC(2026, 11, 9) / 1000;

test("ask happy path: answer, counts, upstream request shape", async () => {
  const t = setup();
  t.upstream.queue.push({ status: 200, body: message({ answer: "Farms need a worker — and water → food." }) });
  const r = await t.ask("  How do farms work?  ");
  assert.equal(r.status, 200);
  assert.deepEqual(r.data, {
    ok: true,
    kind: "answer",
    answer: 'Farms need a worker - and water -> food.',
    remaining: 149,
    limit: 150,
    resets_at: NEXT_MIDNIGHT,
  });

  assert.equal(t.upstream.requests.length, 1);
  const { body, headers } = t.upstream.requests[0];
  assert.equal(body.model, "claude-haiku-5-5");
  assert.equal(headers.get("authorization"), "Bearer sk-test"); // SDK 1.x sends the key as a bearer token
  assert.ok(body.max_tokens >= 512);
  assert.equal(body.system.length, 1);
  assert.deepEqual(body.system[0], { type: "text", text: SYSTEM_TEXT, cache_control: { type: "ephemeral", ttl: "1h" } });
  assert.equal(body.output_config.effort, "low");
  assert.equal(body.output_config.format.type, "json_schema");
  assert.deepEqual(body.output_config.format.schema.properties.kind.enum, ["answer", "strategy", "off_topic"]);
  for (const k of ["temperature", "top_p", "top_k", "thinking", "fallbacks", "stop_sequences"]) assert.ok(!(k in body), k);
  assert.equal(body.messages.length, 1, "single turn, no history");
  assert.equal(body.messages[0].role, "user");
  assert.match(body.messages[0].content, /How do farms work\?/);

  // second question: still exactly one message, no history of the first
  t.advance(3000);
  await t.ask("What is a stage?");
  assert.equal(t.upstream.requests[1].body.messages.length, 1);
  assert.equal(t.upstream.requests[1].body.system[0].text, SYSTEM_TEXT, "system text byte-stable");

  const qs = t.db.dump("questions");
  assert.equal(qs.length, 2);
  assert.equal(qs[0].question, "How do farms work?");
  assert.equal(qs[0].kind, "answer");
  const inst = t.db.dump("installs")[0];
  assert.equal(inst.day_count, 2);
  assert.equal(inst.last_active_at, T0 / 1000 + 3);
});

test("system text has no volatile content and fits the contract", () => {
  assert.ok(!/\d{4}-\d{2}-\d{2}T/.test(SYSTEM_TEXT));
  assert.match(SYSTEM_TEXT, /ASCII/);
  for (const line of Object.values(FIXED_LINES)) assert.match(line, /^[\x20-\x7e]+$/);
});

test("per-install limit 150, the 429 limit body, other installs unaffected", async () => {
  const t = setup();
  const last = await askMany(t, 150);
  assert.equal(last.status, 200);
  assert.equal(last.data.remaining, 0);
  const r = await t.ask("one more");
  assert.equal(r.status, 429);
  assert.deepEqual(r.data, { ok: false, error: "limit", remaining: 0, limit: 150, resets_at: NEXT_MIDNIGHT, request_pending: false });
  assert.equal(t.upstream.requests.length, 150, "no upstream call at the limit");
  assert.equal((await t.ask("hi", id(2))).status, 200);
  // next UTC day resets
  t.clock.now = Date.UTC(2026, 11, 9, 0, 0, 1);
  const n = await t.ask("new day");
  assert.equal(n.status, 200);
  assert.equal(n.data.remaining, 149);
});

test("approved override raises the limit (raise) via the DB", async () => {
  const t = setup();
  await askMany(t, 150);
  t.db.exec(`UPDATE installs SET limit_override = 300`);
  const r = await t.ask("more please");
  assert.equal(r.status, 200);
  assert.equal(r.data.limit, 300);
  assert.equal(r.data.remaining, 149);
  const s = await t.call("/v1/status", { body: { install_id: id(1) } });
  assert.equal(s.data.limit, 300);
});

test("burst guard: one question per 3 s per install", async () => {
  const t = setup();
  assert.equal((await t.ask("a")).status, 200);
  t.advance(1200);
  const r = await t.ask("b");
  assert.equal(r.status, 429);
  assert.deepEqual(r.data, { ok: false, error: "burst", retry_after: 2 });
  assert.equal(t.upstream.requests.length, 1);
  assert.equal(t.db.dump("installs")[0].day_count, 1, "burst does not count");
  assert.equal((await t.ask("c", id(2))).status, 200, "other installs unaffected");
  t.advance(1800);
  assert.equal((await t.ask("d")).status, 200);
});

test("cost formula: cache hit and 1h cache write", () => {
  const { prices } = readConfig({});
  // 8000 cached read + 40 in + 250 out = 80 + 4 + 125 micro-dollars
  assert.equal(costMicroUsd(usage(), prices), 209);
  // 8000 written to the 1h cache + 40 in + 250 out = 1600 + 4 + 125
  assert.equal(
    costMicroUsd(usage({ cache_read_input_tokens: 0, cache_creation_input_tokens: 8000, cache_creation: { ephemeral_1h_input_tokens: 8000, ephemeral_5m_input_tokens: 0 } }), prices),
    1729,
  );
  // no breakdown: priced as 1h writes
  assert.equal(costMicroUsd({ input_tokens: 0, output_tokens: 0, cache_creation_input_tokens: 1000 }, prices), 200);
  // 5m writes at 1.25x
  assert.equal(
    costMicroUsd({ input_tokens: 0, output_tokens: 0, cache_creation_input_tokens: 1000, cache_creation: { ephemeral_5m_input_tokens: 1000, ephemeral_1h_input_tokens: 0 } }, prices),
    125,
  );
});

test("global daily cap: spend from usage, paused 503 once over, resets next day", async () => {
  const t = setup({ env: { DAILY_CAP_USD: "0.003" } }); // 3000 micro-dollars
  t.upstream.queue.push({ status: 200, body: message({ usage: usage({ cache_read_input_tokens: 0, cache_creation_input_tokens: 8000, cache_creation: { ephemeral_1h_input_tokens: 8000, ephemeral_5m_input_tokens: 0 } }) }) });
  assert.equal((await t.ask("a")).status, 200); // 1729
  assert.deepEqual(t.db.dump("spend"), [{ day: Math.floor(T0 / 86400000), micro_usd: 1729, calls: 1 }]);
  t.advance(3000);
  t.upstream.queue.push({ status: 200, body: message({ usage: usage({ output_tokens: 2600 }) }) }); // 80+4+1300 = 1384
  assert.equal((await t.ask("b")).status, 200);
  assert.equal(t.db.dump("spend")[0].micro_usd, 3113);
  t.advance(3000);
  const r = await t.ask("c");
  assert.equal(r.status, 503);
  assert.deepEqual(r.data, { ok: false, error: "paused", resets_at: NEXT_MIDNIGHT });
  assert.equal(t.upstream.requests.length, 2);
  assert.equal(t.db.dump("installs")[0].day_count, 2, "paused is not counted");
  const s = await t.call("/v1/status", { body: { install_id: id(1) } });
  assert.equal(s.data.paused, true);
  assert.equal(s.data.unavailable, false, "the budget pause is not the manual pause");
  t.clock.now = Date.UTC(2026, 11, 9, 0, 0, 5);
  assert.equal((await t.ask("d")).status, 200);
});

test("HELPER_ENABLED=0 or missing key: 503 unavailable (no reset time), distinct from the budget pause", async () => {
  const t = setup({ env: { HELPER_ENABLED: "0" } });
  const r = await t.ask("a");
  assert.equal(r.status, 503);
  assert.deepEqual(r.data, { ok: false, error: "unavailable" });
  const s = await t.call("/v1/status", { body: { install_id: id(1) } });
  assert.equal(s.data.paused, true);
  assert.equal(s.data.unavailable, true);
  const t2 = setup({ env: { ANTHROPIC_API_KEY: "" } });
  const r2 = await t2.ask("a");
  assert.equal(r2.status, 503);
  assert.deepEqual(r2.data, { ok: false, error: "unavailable" });
  const s2 = await t2.call("/v1/status", { body: { install_id: id(1) } });
  assert.equal(s2.data.paused, true);
  assert.equal(s2.data.unavailable, true);
  assert.equal(t.upstream.requests.length + t2.upstream.requests.length, 0);
  assert.equal(t.db.dump("installs").length + t2.db.dump("installs").length, 0);
});

test("strategy and off_topic: fixed lines, counted, stored with kind", async () => {
  const t = setup();
  t.upstream.queue.push({ status: 200, body: message({ kind: "strategy", answer: "Put your army on the hill." }) });
  const r = await t.ask("Where should I put my army?");
  assert.equal(r.status, 200);
  assert.equal(r.data.kind, "strategy");
  assert.equal(r.data.answer, FIXED_LINES.strategy);
  assert.equal(r.data.remaining, 149);
  t.advance(3000);
  t.upstream.queue.push({ status: 200, body: message({ kind: "off_topic", answer: "Paris." }) });
  const o = await t.ask("What is the capital of France?");
  assert.equal(o.data.kind, "off_topic");
  assert.equal(o.data.answer, FIXED_LINES.off_topic);
  assert.deepEqual(t.db.dump("questions").map((q) => q.kind), ["strategy", "off_topic"]);
  assert.equal(t.db.dump("installs")[0].day_count, 2);
});

test("stop_reason refusal -> declined fixed line, counted, stored", async () => {
  const t = setup();
  t.upstream.queue.push({ status: 200, body: message({ stop: "refusal", text: "" }) });
  const r = await t.ask("something bad");
  assert.equal(r.status, 200);
  assert.equal(r.data.kind, "declined");
  assert.equal(r.data.answer, FIXED_LINES.declined);
  assert.equal(r.data.remaining, 149);
  assert.equal(t.db.dump("questions")[0].kind, "declined");
  assert.equal(t.db.dump("spend")[0].micro_usd, 209, "refused call still adds its spend");
});

for (const [label, reply] of [
  ["500", { status: 500, body: { type: "error", error: { type: "api_error", message: "boom" } } }],
  ["429", { status: 429, body: { type: "error", error: { type: "rate_limit_error", message: "slow" } } }],
  ["529", { status: 529, body: { type: "error", error: { type: "overloaded_error", message: "busy" } } }],
  ["max_tokens", { status: 200, body: message({ stop: "max_tokens", text: '{"kind":"answer","answer":"Far' }) }],
  ["not JSON", { status: 200, body: message({ text: "Farms make food." }) }],
  ["empty answer", { status: 200, body: message({ answer: "   " }) }],
]) {
  test(`upstream ${label} -> 502, not counted, not stored`, async () => {
    const t = setup();
    t.upstream.queue.push(reply);
    const r = await t.ask("How do farms work?");
    assert.equal(r.status, 502);
    assert.deepEqual(r.data, { ok: false, error: "upstream" });
    assert.equal(t.db.dump("questions").length, 0);
    assert.equal(t.db.dump("installs").length, 0, "first-ever failed question leaves no install row");
    for (const line of t.logs) assert.ok(!line.includes("farms") && !line.includes(id(1)), "no question text or id in logs");
    // a later success counts from zero
    t.advance(3000);
    const ok = await t.ask("again");
    assert.equal(ok.data.remaining, 149);
  });
}

test("upstream failure after earlier questions refunds only the failed one", async () => {
  const t = setup();
  await askMany(t, 3);
  t.upstream.queue.push({ status: 500, body: { type: "error", error: { type: "api_error", message: "x" } } });
  assert.equal((await t.ask("fails")).status, 502);
  const inst = t.db.dump("installs")[0];
  assert.equal(inst.day_count, 3);
  assert.equal(t.db.dump("questions").length, 3);
});

test("answers are never stored in any table", async () => {
  const t = setup();
  const SECRET = "Granaries hold 40 grain each zqxj";
  t.upstream.queue.push({ status: 200, body: message({ answer: SECRET }) });
  const r = await t.ask("How much does a granary hold?");
  assert.equal(r.data.answer, SECRET);
  t.advance(3000);
  t.upstream.queue.push({ status: 200, body: message({ kind: "strategy", answer: "zqxj strategy text" }) });
  await t.ask("what next?");
  for (const table of t.db.tables()) {
    const blob = JSON.stringify(t.db.dump(table));
    assert.ok(!blob.includes("zqxj"), `answer text found in ${table}`);
  }
});

test("status: correct numbers and stores nothing", async () => {
  const t = setup();
  const s = await t.call("/v1/status", { body: { install_id: id(9) } });
  assert.equal(s.status, 200);
  assert.deepEqual(s.data, { ok: true, remaining: 150, limit: 150, resets_at: NEXT_MIDNIGHT, request_pending: false, paused: false, unavailable: false });
  for (const table of t.db.tables()) assert.equal(t.db.dump(table).length, 0, table);
  await askMany(t, 2, id(9));
  const before = JSON.stringify(t.db.tables().map((x) => t.db.dump(x)));
  const s2 = await t.call("/v1/status", { body: { install_id: id(9) } });
  assert.equal(s2.data.remaining, 148);
  assert.equal(JSON.stringify(t.db.tables().map((x) => t.db.dump(x))), before);
});

test("bad requests -> 400", async () => {
  const t = setup();
  const bad = [
    { install_id: "ABC", question: "hi" },
    { install_id: id(1).toUpperCase().replace(/0/g, "A"), question: "hi" },
    { install_id: id(1) + "0", question: "hi" },
    { question: "hi" },
    { install_id: id(1), question: "   " },
    { install_id: id(1), question: "" },
    { install_id: id(1), question: 42 },
    { install_id: id(1) },
    { install_id: id(1), question: "x".repeat(401) },
  ];
  for (const body of bad) {
    const r = await t.call("/v1/ask", { body });
    assert.equal(r.status, 400, JSON.stringify(body).slice(0, 80));
    assert.equal(r.data.error, "bad_request");
    assert.equal(typeof r.data.message, "string");
  }
  // 400 characters (multi-byte) is fine
  assert.equal((await t.ask("é".repeat(400))).status, 200);
  // not JSON / array / oversized body
  assert.equal((await t.call("/v1/ask", { raw: "{not json" })).status, 400);
  assert.equal((await t.call("/v1/ask", { raw: "[]" })).status, 400);
  const big = JSON.stringify({ install_id: id(1), question: "hi", pad: "x".repeat(5000) });
  const r = await t.call("/v1/ask", { raw: big });
  assert.equal(r.status, 400);
  assert.match(r.data.message, /4096/);
  assert.equal((await t.call("/v1/status", { body: { install_id: "nope" } })).status, 400);
  assert.equal((await t.call("/v1/request-more", { raw: "" })).status, 400);
  assert.equal(t.upstream.requests.length, 1);
});

test("routing: unknown path 404, GET on player endpoint 405", async () => {
  const t = setup();
  assert.equal((await t.call("/v1/nope")).status, 404);
  assert.equal((await t.call("/v1/ask", { method: "GET" })).status, 405);
});
