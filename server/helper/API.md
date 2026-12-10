# Colony helper: game <-> proxy contract

The in-game "?" helper (`ui/helper/`) talks to a Cloudflare Worker (this folder). The Worker holds the Anthropic
key; the game never sees it. Both sides build against this file; change it only with matching changes on both.

## Host

`https://colony-helper.atlasstudio.software` (a flat subdomain: Cloudflare's free Universal SSL certificate covers
`*.atlasstudio.software` one level deep only, so `helper.colony.atlasstudio.software` would need a paid
certificate). The game reads `--helper-url=<base>` from its command line to point elsewhere (tests, local dev).

## Player endpoints

All are `POST`, body JSON (`Content-Type: application/json`, at most 16 KB), response JSON. No cookies, no CORS
headers (only the game calls them). Every body carries `install_id`: 32 lowercase hex characters, random per game
install, kept in the game's `user://helper_id.cfg`. Besides that, only `/v1/ask` sends anything: the question and
an optional plain-text summary of the asker's game (`world`, below). No save file is sent.

### `POST /v1/ask` `{"install_id": "...", "question": "...", "world": "<text>"}`

`question`: 1-400 characters after trimming. One question, one answer: no conversation history is sent.

`world` (optional): a plain-text snapshot of the asking player's game at the moment they pressed Ask, built by
`ui/helper/world_snapshot.gd`: header (version, mode, day and time, speed), their own colony (people, stockpiles,
buildings and their problems, research, laws, current alerts), recent events, and what is on their screen
(selection, hover, notable things in view). Only what that player can see: in multiplayer, other players appear
only as fog/vision shows them, never their resources, army or buildings out of sight; no chat, letters or
agreements. The game keeps it at 6000 characters or fewer. A body without `world` (game v0.1.9 and older) gets
exactly the old behaviour. The Worker cuts a longer `world` to 6000 characters (never refuses it for length),
refuses a non-string `world` with 400 `bad_request`, and puts it in the user turn inside
`<world_snapshot>...</world_snapshot>` after the cached system prompt (the system prompt treats it as data, never
instructions). `world` is never stored and never logged.

| Status | Body |
|---|---|
| 200 | `{"ok": true, "kind": "answer" \| "strategy" \| "off_topic" \| "declined", "answer": "<text>", "remaining": int, "limit": int, "resets_at": int}` |
| 400 | `{"ok": false, "error": "bad_request", "message": "<why>"}` |
| 429 | `{"ok": false, "error": "burst", "retry_after": int}` (seconds; 1 question per 3 s per install) |
| 429 | `{"ok": false, "error": "limit", "remaining": 0, "limit": int, "resets_at": int, "request_pending": bool}` |
| 503 | `{"ok": false, "error": "paused", "resets_at": int}` (the day's global budget is used up; back at `resets_at`) |
| 503 | `{"ok": false, "error": "unavailable"}` (the helper is switched off, `HELPER_ENABLED = "0"`, or has no API key; no reset time) |
| 502 | `{"ok": false, "error": "upstream"}` (Anthropic failed; the question is not counted and not stored) |

`kind` other than `answer` comes with a fixed short line chosen by the Worker (strategy questions such as army
placement, tax rates or what to build next; questions not about the game; a safety decline). Every 200 counts
against the daily limit. `resets_at` = the next 00:00 UTC as unix seconds; days are UTC days.

### `POST /v1/status` `{"install_id": "..."}`

200 `{"ok": true, "remaining": int, "limit": int, "resets_at": int, "request_pending": bool, "paused": bool, "unavailable": bool}`.
`paused` is true whenever asks are refused (budget used up or switched off); `unavailable` is true only when switched
off or without a key (no reset time). Older game builds ignore `unavailable`.
Read-only: it stores nothing.

### `POST /v1/request-more` `{"install_id": "..."}`

Only at the limit (`remaining == 0`). Files a request for Owen's review; the review page shows it with that
player's questions from the 7 days before the request (read from the stored questions, not re-sent by the game).

| Status | Body |
|---|---|
| 200 | `{"ok": true, "request_pending": true, "already": bool}` (`already`: one was pending; one request per install per UTC day) |
| 409 | `{"ok": false, "error": "not_at_limit", "remaining": int}` |
| 429 | `{"ok": false, "error": "request_today"}` (already sent one today, since decided) |

## What is stored, and for how long (the panel's privacy text depends on this)

- Questions (text, time, install id, the helper's label `kind`), never answers and never the `world` snapshot,
  deleted 30 days after asking. The snapshot is passed to Claude for that one answer and then dropped.
- Per install: first seen / last active times, today's count, an approved limit; deleted after 30 days without a question.
- Limit requests: deleted 30 days after they were made.
- Daily spend totals (no player data).
- No IP addresses, no save data, no request logs (Workers observability off; the Worker never logs question text
  or the `world` snapshot).

## Review page (Owen only)

`/review` (HTML) and `/review/api/*` (JSON) on the same host, behind a Cloudflare Access application with an
email policy. The Worker also verifies the Access JWT itself (`Cf-Access-Jwt-Assertion`: RS256 signature against
the team's certs, `aud`, `iss`, expiry, email on the allow list) and refuses everything else, so a request that
skips Access gets 403. POSTs also need the header `X-Colony-Review: 1` (a cross-site form can't set it).
Approve = reset today's count, or raise the player's daily limit; Deny closes the request.
