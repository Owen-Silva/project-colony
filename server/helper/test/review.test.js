import { test } from "node:test";
import assert from "node:assert/strict";
import { setup, askMany, id, makeKeys, signJwt, TEAM, AUD, OWNER, T0 } from "./helpers.js";

const KEYS = makeKeys();
const OTHER = makeKeys();
const DAY = 86400_000;

function claims(over = {}) {
  const now = Math.floor(T0 / 1000);
  return { aud: [AUD], email: OWNER, iss: `https://${TEAM}`, iat: now - 10, nbf: now - 10, exp: now + 3600, sub: "u1", type: "app", ...over };
}

function reviewSetup(opts) {
  const t = setup(opts);
  t.upstream.jwks = KEYS.jwks;
  t.token = (over, key = KEYS.privateKey, header) => signJwt(key, claims(over), header);
  t.review = (path, { token = t.token(), method = "GET", body, review = true } = {}) =>
    t.call(path, {
      method,
      body,
      headers: {
        ...(token ? { "cf-access-jwt-assertion": token } : {}),
        ...(method === "POST" && review ? { "x-colony-review": "1" } : {}),
      },
    });
  // keep claims valid as the test clock moves
  t.tokenAt = () => {
    const now = Math.floor(t.clock.now / 1000);
    return signJwt(KEYS.privateKey, claims({ iat: now, nbf: now, exp: now + 3600 }));
  };
  return t;
}

const requestMore = (t, installId = id(1)) => t.call("/v1/request-more", { body: { install_id: installId } });

test("request-more: 409 below limit, 200 at limit, already pending, one per UTC day", async () => {
  const t = reviewSetup();
  const below = await requestMore(t);
  assert.equal(below.status, 409);
  assert.deepEqual(below.data, { ok: false, error: "not_at_limit", remaining: 150 });
  await askMany(t, 149);
  assert.deepEqual((await requestMore(t)).data, { ok: false, error: "not_at_limit", remaining: 1 });
  await askMany(t, 1);
  assert.equal(t.db.dump("limit_requests").length, 0);

  const first = await requestMore(t);
  assert.equal(first.status, 200);
  assert.deepEqual(first.data, { ok: true, request_pending: true, already: false });
  const again = await requestMore(t);
  assert.deepEqual(again.data, { ok: true, request_pending: true, already: true });
  assert.equal(t.db.dump("limit_requests").length, 1);

  const lim = await t.ask("more?");
  assert.equal(lim.status, 429);
  assert.equal(lim.data.request_pending, true);
  const st = await t.call("/v1/status", { body: { install_id: id(1) } });
  assert.equal(st.data.request_pending, true);

  // Owen denies; another request the same UTC day -> 429 request_today
  const reqId = t.db.dump("limit_requests")[0].id;
  assert.equal((await t.review(`/review/api/requests/${reqId}/deny`, { method: "POST" })).status, 200);
  const today = await requestMore(t);
  assert.equal(today.status, 429);
  assert.deepEqual(today.data, { ok: false, error: "request_today" });

  // next day, at the limit again -> may file again
  t.clock.now = T0 + DAY;
  await askMany(t, 150);
  assert.equal((await requestMore(t)).data.already, false);
});

test("review API shows pending requests with the last 7 days of questions", async () => {
  const t = reviewSetup({ now: T0 - 9 * DAY });
  await t.ask("nine days ago question");
  t.clock.now = T0 - 2 * DAY;
  t.upstream.queue.push({ status: 200, body: (await import("./helpers.js")).message({ kind: "strategy" }) });
  await t.ask("two days ago <b>strategy</b>");
  t.clock.now = T0;
  await askMany(t, 150);
  await requestMore(t);
  t.advance(1000);
  await t.ask("after the request", id(1)); // limited: not stored
  // a second install with no request
  await t.ask("unrelated", id(2));

  const r = await t.review("/review/api/overview", { token: t.tokenAt() });
  assert.equal(r.status, 200);
  assert.equal(r.data.pending.length, 1);
  const p = r.data.pending[0];
  assert.equal(p.install_id, id(1));
  assert.equal(p.today_count, 150);
  assert.equal(p.limit, 150);
  const texts = p.questions.map((q) => q.question);
  assert.equal(texts.length, 151);
  assert.ok(texts.includes("two days ago <b>strategy</b>"));
  assert.ok(!texts.includes("nine days ago question"), "older than 7 days before the request");
  assert.equal(p.questions.find((q) => q.question.startsWith("two days")).kind, "strategy");
  assert.ok(r.data.spend.micro_usd > 0);
  assert.equal(r.data.spend.cap_micro_usd, 6_500_000);

  // HTML page renders, escapes player text, has no external assets
  const page = await t.review("/review", { token: t.tokenAt() });
  assert.equal(page.status, 200);
  assert.match(page.headers.get("content-type"), /text\/html/);
  assert.ok(page.data.includes("two days ago &lt;b&gt;strategy&lt;/b&gt;"));
  assert.ok(!page.data.includes("<b>strategy</b>"));
  assert.ok(!/(src|href)=["']?https?:/i.test(page.data), "no external assets");
  assert.match(page.headers.get("content-security-policy"), /default-src 'none'/);
  assert.ok(page.data.includes("Approve: reset today"));
  assert.ok(page.data.includes("Approve: raise to 300/day"));
  assert.ok(page.data.includes("Deny"));
});

test("approve reset and approve raise change the limit; decided requests can't be decided again", async () => {
  const t = reviewSetup();
  await askMany(t, 150, id(1));
  await askMany(t, 150, id(2));
  await requestMore(t, id(1));
  await requestMore(t, id(2));
  const [r1, r2] = t.db.dump("limit_requests");

  const bad = await t.review(`/review/api/requests/${r1.id}/approve`, { method: "POST", body: { mode: "double" }, token: t.tokenAt() });
  assert.equal(bad.status, 400);

  const a = await t.review(`/review/api/requests/${r1.id}/approve`, { method: "POST", body: { mode: "reset" }, token: t.tokenAt() });
  assert.deepEqual(a.data, { ok: true, decision: "reset" });
  let s = await t.call("/v1/status", { body: { install_id: id(1) } });
  assert.deepEqual([s.data.remaining, s.data.limit, s.data.request_pending], [150, 150, false]);
  assert.equal((await t.ask("after reset", id(1))).data.remaining, 149);

  const b = await t.review(`/review/api/requests/${r2.id}/approve`, { method: "POST", body: { mode: "raise" }, token: t.tokenAt() });
  assert.equal(b.status, 200);
  s = await t.call("/v1/status", { body: { install_id: id(2) } });
  assert.deepEqual([s.data.remaining, s.data.limit], [150, 300]);
  t.clock.now = T0 + DAY; // raise holds on later days
  s = await t.call("/v1/status", { body: { install_id: id(2) } });
  assert.deepEqual([s.data.remaining, s.data.limit], [300, 300]);

  const again = await t.review(`/review/api/requests/${r2.id}/deny`, { method: "POST", token: t.tokenAt() });
  assert.equal(again.status, 409);
  const rows = t.db.dump("limit_requests");
  assert.deepEqual(rows.map((r) => [r.status, r.decision]), [["approved", "reset"], ["approved", "raise"]]);
});

test("30-day expiry: read filter hides old rows before the purge, cron deletes them", async () => {
  const t = reviewSetup();
  await askMany(t, 150);
  await requestMore(t);
  t.advance(60_000);
  await t.ask("other install", id(2)); // asked 60 s after the request
  t.clock.now = T0 + 29 * DAY;
  await t.ask("still here", id(2)); // keeps install 2 active
  t.clock.now = T0 + 30 * DAY + 480_000; // request (T0+450 s) expired, "other install" (T0+510 s) not

  // before any purge: reads ignore expired rows
  const ov = await t.review("/review/api/overview", { token: t.tokenAt() });
  assert.equal(ov.data.pending.length, 0, "expired request hidden");
  assert.equal(ov.data.decided.length, 0);
  const st = await t.call("/v1/status", { body: { install_id: id(1) } });
  assert.deepEqual([st.data.remaining, st.data.request_pending], [150, false]);
  assert.equal(t.db.dump("questions").length, 152, "rows still physically present before the purge");

  const res = await t.worker.scheduled({ cron: "17 * * * *" }, t.env, { waitUntil() {} });
  assert.deepEqual(res, { questions: 150, requests: 1, installs: 1 });
  assert.deepEqual(t.db.dump("questions").map((q) => q.question), ["other install", "still here"]);
  assert.deepEqual(t.db.dump("installs").map((i) => i.install_id), [id(2)]);
  assert.equal(t.db.dump("limit_requests").length, 0);

  // an approved override from a row past retention does not come back
  t.db.exec(`UPDATE installs SET limit_override = 300, last_active_at = ${Math.floor((T0 - 31 * DAY) / 1000)}`);
  const r = await t.ask("back after a month", id(2));
  assert.equal(r.data.limit, 150);
});

test("review refuses unauthenticated or invalid access", async () => {
  const t = reviewSetup();
  await askMany(t, 150);
  await requestMore(t);
  const reqId = t.db.dump("limit_requests")[0].id;
  const now = Math.floor(T0 / 1000);
  const cases = {
    "no header": null,
    "garbage": "abc.def",
    "bad signature": t.token({}, OTHER.privateKey),
    "tampered payload": (() => {
      const [h, , s] = t.token().split(".");
      const p = Buffer.from(JSON.stringify(claims({ email: "attacker@example.com" }))).toString("base64url");
      return `${h}.${p}.${s}`;
    })(),
    "alg none": (() => {
      const h = Buffer.from(JSON.stringify({ alg: "none", kid: "k1" })).toString("base64url");
      const p = Buffer.from(JSON.stringify(claims())).toString("base64url");
      return `${h}.${p}.`;
    })(),
    "unknown kid": t.token({}, KEYS.privateKey, { alg: "RS256", kid: "nope" }),
    "wrong aud": t.token({ aud: ["other-aud"] }),
    "wrong iss": t.token({ iss: "https://evil.cloudflareaccess.com" }),
    "expired": t.token({ exp: now - 120 }),
    "not yet valid": t.token({ nbf: now + 600 }),
    "email not allowed": t.token({ email: "friend@example.com" }),
    "no email": t.token({ email: undefined }),
  };
  for (const [label, token] of Object.entries(cases)) {
    for (const path of ["/review", "/review/api/overview"]) {
      const r = await t.review(path, { token });
      assert.equal(r.status, 403, `${label} ${path}`);
    }
    const p = await t.review(`/review/api/requests/${reqId}/deny`, { method: "POST", token });
    assert.equal(p.status, 403, `${label} POST`);
  }
  assert.equal(t.db.dump("limit_requests")[0].status, "pending");

  // POST without X-Colony-Review, even with a valid token
  const noHdr = await t.review(`/review/api/requests/${reqId}/deny`, { method: "POST", review: false });
  assert.equal(noHdr.status, 403);
  assert.equal(t.db.dump("limit_requests")[0].status, "pending");

  // missing config fails closed, even with a valid token
  for (const missing of ["ACCESS_TEAM_DOMAIN", "ACCESS_AUD", "REVIEW_EMAILS"]) {
    const saved = t.env[missing];
    t.env[missing] = "";
    assert.equal((await t.review("/review/api/overview")).status, 403, missing);
    delete t.env[missing];
    assert.equal((await t.review("/review/api/overview")).status, 403, `${missing} unset`);
    t.env[missing] = saved;
  }

  // valid token works (email match is case-insensitive) and JWKS is cached
  const calls = t.upstream.certsCalls;
  const ok = await t.review("/review/api/overview", { token: t.token({ email: "Owner@Example.com" }) });
  assert.equal(ok.status, 200);
  await t.review("/review/api/overview");
  assert.ok(t.upstream.certsCalls - calls <= 1, "certs cached");
  // a single-string aud claim is accepted too
  assert.equal((await t.review("/review/api/overview", { token: t.token({ aud: AUD }) })).status, 200);
  // team domain given with scheme still checks iss correctly
  t.env.ACCESS_TEAM_DOMAIN = `https://${TEAM}/`;
  assert.equal((await t.review("/review/api/overview")).status, 200);
});

test("review: unknown routes and methods", async () => {
  const t = reviewSetup();
  assert.equal((await t.review("/review/api/nope")).status, 404);
  assert.equal((await t.review("/review/api/requests/1/explode", { method: "POST" })).status, 404);
  assert.equal((await t.review("/review/api/requests/999/deny", { method: "POST" })).status, 409);
  assert.equal((await t.review("/review/api/nope", { token: null })).status, 403, "auth checked before routing");
});
