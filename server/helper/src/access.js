// Verifies the Cloudflare Access JWT (Cf-Access-Jwt-Assertion) on review requests, on top of the Access
// application itself, so a request that reaches the Worker any other way is refused. Fails closed:
// missing config or any doubt = not allowed.

const JWKS_TTL_MS = 60 * 60 * 1000;
const JWKS_MISS_REFETCH_MS = 60 * 1000;
const CLOCK_SKEW_S = 30;

// Module-level cache: survives between requests in the same isolate. Keyed by certs URL.
const jwksCache = new Map(); // url -> { keys: Map<kid, CryptoKey>, fetchedAt }

export function _clearJwksCache() {
  jwksCache.clear();
}

function b64urlBytes(s) {
  const b64 = s.replace(/-/g, "+").replace(/_/g, "/") + "===".slice((s.length + 3) % 4);
  const bin = atob(b64);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

const b64urlJson = (s) => JSON.parse(new TextDecoder().decode(b64urlBytes(s)));

export function teamDomainOf(env) {
  const raw = String(env.ACCESS_TEAM_DOMAIN ?? "").trim();
  const host = raw.replace(/^https?:\/\//i, "").replace(/\/+$/, "");
  return /^[a-z0-9.-]+$/i.test(host) ? host.toLowerCase() : "";
}

async function loadKeys(certsUrl, fetchFn, nowMs, force) {
  const hit = jwksCache.get(certsUrl);
  if (hit && !force && nowMs - hit.fetchedAt < JWKS_TTL_MS) return hit;
  if (hit && force && nowMs - hit.fetchedAt < JWKS_MISS_REFETCH_MS) return hit;
  const res = await fetchFn(certsUrl, { headers: { accept: "application/json" } });
  if (!res.ok) throw new Error(`certs ${res.status}`);
  const body = await res.json();
  const keys = new Map();
  for (const jwk of body?.keys ?? []) {
    if (jwk.kty !== "RSA" || !jwk.kid) continue;
    if (jwk.alg && jwk.alg !== "RS256") continue;
    try {
      const key = await crypto.subtle.importKey(
        "jwk",
        { kty: "RSA", n: jwk.n, e: jwk.e, alg: "RS256", ext: true },
        { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
        false,
        ["verify"],
      );
      keys.set(jwk.kid, key);
    } catch {
      // skip malformed keys
    }
  }
  const entry = { keys, fetchedAt: nowMs };
  jwksCache.set(certsUrl, entry);
  return entry;
}

// Returns { ok: true, email } or { ok: false, reason }.
export async function verifyAccess(request, env, deps) {
  const team = teamDomainOf(env);
  const aud = String(env.ACCESS_AUD ?? "").trim();
  const allowed = String(env.REVIEW_EMAILS ?? "")
    .split(",")
    .map((s) => s.trim().toLowerCase())
    .filter(Boolean);
  if (!team || !aud || allowed.length === 0) return { ok: false, reason: "not configured" };

  const token = request.headers.get("cf-access-jwt-assertion");
  if (!token) return { ok: false, reason: "no token" };
  const parts = token.split(".");
  if (parts.length !== 3) return { ok: false, reason: "malformed" };

  let header, payload, sig;
  try {
    header = b64urlJson(parts[0]);
    payload = b64urlJson(parts[1]);
    sig = b64urlBytes(parts[2]);
  } catch {
    return { ok: false, reason: "malformed" };
  }
  if (header?.alg !== "RS256" || typeof header.kid !== "string") return { ok: false, reason: "bad alg" };

  const nowMs = deps.now();
  const certsUrl = `https://${team}/cdn-cgi/access/certs`;
  let key;
  try {
    let entry = await loadKeys(certsUrl, deps.fetch, nowMs, false);
    key = entry.keys.get(header.kid);
    if (!key) {
      entry = await loadKeys(certsUrl, deps.fetch, nowMs, true); // key rotation
      key = entry.keys.get(header.kid);
    }
  } catch {
    return { ok: false, reason: "certs unavailable" };
  }
  if (!key) return { ok: false, reason: "unknown key" };

  const signed = new TextEncoder().encode(`${parts[0]}.${parts[1]}`);
  const good = await crypto.subtle.verify({ name: "RSASSA-PKCS1-v1_5" }, key, sig, signed);
  if (!good) return { ok: false, reason: "bad signature" };

  if (!payload || typeof payload !== "object") return { ok: false, reason: "bad payload" };
  const now = Math.floor(nowMs / 1000);
  const auds = Array.isArray(payload.aud) ? payload.aud : [payload.aud];
  if (!auds.includes(aud)) return { ok: false, reason: "wrong aud" };
  if (payload.iss !== `https://${team}`) return { ok: false, reason: "wrong iss" };
  if (typeof payload.exp !== "number" || payload.exp <= now - CLOCK_SKEW_S) return { ok: false, reason: "expired" };
  if (payload.nbf !== undefined && (typeof payload.nbf !== "number" || payload.nbf > now + CLOCK_SKEW_S)) {
    return { ok: false, reason: "not yet valid" };
  }
  const email = typeof payload.email === "string" ? payload.email.trim().toLowerCase() : "";
  if (!email || !allowed.includes(email)) return { ok: false, reason: "email not allowed" };
  return { ok: true, email };
}
