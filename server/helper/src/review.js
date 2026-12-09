// Review page (/review, HTML) and its JSON API (/review/api/*). Owen only: Cloudflare Access in front,
// verifyAccess() here, and POSTs need X-Colony-Review: 1.
import { verifyAccess } from "./access.js";
import { decideRequest, listRequests, spentToday } from "./db.js";
import { json, readBodyLimited, readConfig, utcDay } from "./util.js";

const SECURITY_HEADERS = {
  "cache-control": "no-store",
  "x-content-type-options": "nosniff",
  "referrer-policy": "no-referrer",
  "x-frame-options": "DENY",
};

const forbidden = (isApi) =>
  isApi
    ? json(403, { ok: false, error: "forbidden" }, SECURITY_HEADERS)
    : new Response("Forbidden", { status: 403, headers: { "content-type": "text/plain", ...SECURITY_HEADERS } });

async function overview(env, deps) {
  const cfg = readConfig(env);
  const nowMs = deps.now();
  const requests = await listRequests(env.DB, nowMs, cfg);
  return {
    ok: true,
    now: Math.floor(nowMs / 1000),
    day: utcDay(nowMs),
    spend: { micro_usd: await spentToday(env.DB, nowMs), cap_micro_usd: cfg.dailyCapMicroUsd },
    enabled: cfg.enabled,
    default_limit: cfg.dailyLimit,
    raised_limit: cfg.raisedLimit,
    pending: requests.filter((r) => r.status === "pending"),
    decided: requests.filter((r) => r.status !== "pending"),
  };
}

export async function handleReview(request, env, deps) {
  const url = new URL(request.url);
  const path = url.pathname.replace(/\/+$/, "") || "/";
  const isApi = path.startsWith("/review/api/");
  const auth = await verifyAccess(request, env, deps);
  if (!auth.ok) return forbidden(isApi);

  if (request.method === "POST") {
    if (request.headers.get("x-colony-review") !== "1") return forbidden(isApi);
    const m = path.match(/^\/review\/api\/requests\/(\d{1,12})\/(approve|deny)$/);
    if (!m) return json(404, { ok: false, error: "not_found" }, SECURITY_HEADERS);
    let action = "deny";
    if (m[2] === "approve") {
      const body = await readBodyLimited(request);
      let data = null;
      try {
        data = JSON.parse(body.text ?? "");
      } catch {
        // falls through to the check below
      }
      if (data?.mode !== "reset" && data?.mode !== "raise") {
        return json(400, { ok: false, error: "bad_request", message: 'mode must be "reset" or "raise"' }, SECURITY_HEADERS);
      }
      action = data.mode;
    }
    const done = await decideRequest(env.DB, Number(m[1]), action, deps.now(), readConfig(env));
    if (!done) return json(409, { ok: false, error: "not_pending" }, SECURITY_HEADERS);
    return json(200, { ok: true, decision: action }, SECURITY_HEADERS);
  }

  if (request.method !== "GET") return json(405, { ok: false, error: "method_not_allowed" }, SECURITY_HEADERS);
  if (path === "/review/api/overview") return json(200, await overview(env, deps), SECURITY_HEADERS);
  if (path === "/review") return renderPage(await overview(env, deps));
  return json(404, { ok: false, error: "not_found" }, SECURITY_HEADERS);
}

// ---- HTML ----

const esc = (s) =>
  String(s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
const when = (t) => (t ? new Date(t * 1000).toISOString().replace("T", " ").slice(0, 16) + " UTC" : "");
const usd = (micro) => `$${(micro / 1e6).toFixed(4)}`;

function renderPage(data) {
  const nonce = crypto.randomUUID().replace(/-/g, "");
  const pct = data.spend.cap_micro_usd ? Math.min(100, (100 * data.spend.micro_usd) / data.spend.cap_micro_usd) : 100;
  const pending = data.pending
    .map((r) => {
      const qs = r.questions.length
        ? r.questions
            .map(
              (q) =>
                `<li><span class="t">${esc(when(q.asked_at))}</span> <span class="k k-${esc(q.kind)}">${esc(q.kind)}</span> ${esc(q.question)}</li>`,
            )
            .join("")
        : "<li class=\"muted\">No stored questions in the 7 days before this request.</li>";
      return `<section class="card">
  <h3>Install <code>${esc(r.install_id.slice(0, 8))}...</code></h3>
  <p class="muted">Requested ${esc(when(r.requested_at))} - today ${esc(r.today_count)} / ${esc(r.limit)} questions - ${r.questions.length} question(s) in the 7 days before</p>
  <ol class="qs">${qs}</ol>
  <div class="actions">
    <button data-id="${esc(r.id)}" data-act="reset">Approve: reset today</button>
    <button data-id="${esc(r.id)}" data-act="raise">Approve: raise to ${esc(data.raised_limit)}/day</button>
    <button data-id="${esc(r.id)}" data-act="deny" class="deny">Deny</button>
  </div>
</section>`;
    })
    .join("\n");
  const decided = data.decided
    .map(
      (r) =>
        `<tr><td><code>${esc(r.install_id.slice(0, 8))}...</code></td><td>${esc(when(r.requested_at))}</td><td>${esc(r.status)} (${esc(r.decision ?? "")})</td><td>${esc(when(r.decided_at))}</td><td>${esc(r.today_count)} / ${esc(r.limit)}</td></tr>`,
    )
    .join("");
  const html = `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex"><title>Colony helper review</title>
<style nonce="${nonce}">
body{font:15px/1.5 system-ui,-apple-system,"Segoe UI",sans-serif;margin:0 auto;max-width:860px;padding:20px;color:#1d1d1f;background:#f6f6f4}
h1{font-size:22px;margin:0 0 4px}h2{font-size:17px;margin:28px 0 8px}h3{font-size:15px;margin:0 0 4px}
.muted{color:#666}.card{background:#fff;border:1px solid #ddd;border-radius:8px;padding:14px 16px;margin:12px 0}
.qs{margin:8px 0;padding-left:22px;max-height:420px;overflow:auto}.qs li{margin:3px 0;overflow-wrap:anywhere}
.t{color:#777;font-size:12px}.k{font-size:11px;padding:1px 6px;border-radius:9px;background:#e6eef8;color:#234}
.k-strategy{background:#fbecd5;color:#6a4100}.k-off_topic{background:#eee;color:#444}.k-declined{background:#f8dede;color:#7a1a1a}
meter{width:min(420px,70%);height:14px}
.actions{display:flex;gap:8px;flex-wrap:wrap;margin-top:8px}button{font:inherit;padding:6px 12px;border-radius:6px;border:1px solid #999;background:#fff;cursor:pointer}
button:hover{background:#f0f0f0}button.deny{border-color:#b55;color:#933}button:disabled{opacity:.5;cursor:default}
table{border-collapse:collapse;width:100%;background:#fff}td{border-top:1px solid #eee;padding:4px 8px;font-size:13px}
code{font-size:13px}
</style></head><body>
<h1>Colony helper review</h1>
<p class="muted">${data.enabled ? "Helper on" : "Helper switched OFF"} - default limit ${esc(data.default_limit)}/day - day resets 00:00 UTC</p>
<p>Spend today: <b>${esc(usd(data.spend.micro_usd))}</b> of ${esc(usd(data.spend.cap_micro_usd))} cap</p>
<meter min="0" max="100" value="${pct.toFixed(1)}" title="${pct.toFixed(1)}% of the cap"></meter> ${pct.toFixed(0)}%
<h2>Pending requests (${data.pending.length})</h2>
${pending || '<p class="muted">None.</p>'}
<h2>Decided (last 30 days)</h2>
${decided ? `<table>${decided}</table>` : '<p class="muted">None.</p>'}
<p id="msg" class="muted"></p>
<script nonce="${nonce}">
document.addEventListener("click", async (e) => {
  const b = e.target.closest("button[data-act]");
  if (!b) return;
  const act = b.dataset.act;
  const url = "/review/api/requests/" + b.dataset.id + "/" + (act === "deny" ? "deny" : "approve");
  b.closest(".actions").querySelectorAll("button").forEach((x) => (x.disabled = true));
  try {
    const r = await fetch(url, { method: "POST", credentials: "same-origin",
      headers: { "content-type": "application/json", "x-colony-review": "1" },
      body: act === "deny" ? "{}" : JSON.stringify({ mode: act }) });
    if (!r.ok) throw new Error("HTTP " + r.status);
    location.reload();
  } catch (err) {
    document.getElementById("msg").textContent = "Failed: " + err.message;
    b.closest(".actions").querySelectorAll("button").forEach((x) => (x.disabled = false));
  }
});
</script>
</body></html>`;
  return new Response(html, {
    status: 200,
    headers: {
      "content-type": "text/html; charset=utf-8",
      "content-security-policy": `default-src 'none'; script-src 'nonce-${nonce}'; style-src 'nonce-${nonce}'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'`,
      ...SECURITY_HEADERS,
    },
  });
}
