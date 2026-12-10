// Request routing and the cron purge. createWorker(deps) lets tests inject the clock, the upstream
// fetch (Anthropic + Access certs) and the SDK client options; index.js uses the real ones.
import Anthropic from "@anthropic-ai/sdk";
import { purgeExpired } from "./db.js";
import { handleAsk, handleRequestMore, handleStatus } from "./player.js";
import { handleReview } from "./review.js";
import { json } from "./util.js";

export function createWorker(overrides = {}) {
  const deps = {
    now: () => Date.now(),
    fetch: (...args) => fetch(...args),
    // Never pass question text, world snapshots or install ids here.
    log: (...args) => console.error(...args),
    clientOptions: {},
    ...overrides,
  };
  deps.makeClient ??= (env) =>
    new Anthropic({
      apiKey: env.ANTHROPIC_API_KEY,
      maxRetries: 1,
      timeout: 25_000,
      ...(overrides.fetch ? { fetch: deps.fetch } : {}),
      ...deps.clientOptions,
    });

  const player = { "/v1/ask": handleAsk, "/v1/status": handleStatus, "/v1/request-more": handleRequestMore };

  return {
    async fetch(request, env) {
      const { pathname } = new URL(request.url);
      try {
        if (pathname === "/review" || pathname === "/review/" || pathname.startsWith("/review/")) {
          return await handleReview(request, env, deps);
        }
        const handler = player[pathname];
        if (!handler) return json(404, { ok: false, error: "not_found" });
        if (request.method !== "POST") return json(405, { ok: false, error: "method_not_allowed" }, { allow: "POST" });
        return await handler(request, env, deps);
      } catch (err) {
        deps.log("internal error", err?.name ?? "error");
        return json(500, { ok: false, error: "internal" });
      }
    },

    async scheduled(_event, env, ctx) {
      const run = purgeExpired(env.DB, deps.now());
      if (ctx?.waitUntil) ctx.waitUntil(run);
      return run;
    },
  };
}
