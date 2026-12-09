# Deploying the Colony helper proxy

Nothing here runs until Owen says go. The Worker lives at `https://colony-helper.atlasstudio.software`
(contract: `API.md`). This repo is public: real emails, account ids and keys never go in a committed file.
Placeholders below: `<owner-email>`, `<team>`, `<aud-tag>`, `<database-id>`.

## 1. What Owen clicks

### Anthropic Console (the money side)

1. **A dedicated workspace for the game.** Console -> Settings -> Workspaces -> Create workspace, e.g.
   "Project Colony helper". Keeping the game in its own workspace keeps its key, usage and spend separate.
2. **A monthly spend limit on that workspace.** Workspace -> Limits -> spend limit, e.g. $200/month (the plan's
   monthly API credits). This is the backstop behind the Worker's own daily cap ($6.50/day).
3. **An API key in that workspace.** Workspace -> API keys -> Create key, name it "colony-helper-worker". Copy it
   once; it goes straight into `wrangler secret put` (step 2 below), never into a file or a chat.
4. **Claim the plan's monthly API credits** (DESIGN.md, "Budget and limits"): claude.ai -> Settings -> Billing ->
   link the plan to the Console organization that holds this workspace. One-time link; credits don't roll over.
5. **No card, no auto-reload** on that Console organization. When the credits run out the API refuses calls,
   the helper shows its "unavailable" state, and nothing is ever charged.

### Cloudflare Zero Trust (the review page lock)

1. Cloudflare dashboard -> Zero Trust. First time: pick a team name (this is `<team>`; the team domain is
   `<team>.cloudflareaccess.com`) and the **Free** plan (up to 50 users, no card needed for Access).
2. Settings -> Authentication -> Login methods: make sure **One-time PIN** is enabled.
3. Access -> Applications -> Add an application -> **Self-hosted**:
   - Name: "Colony helper review". Session duration: 24 hours.
   - Public hostnames (add two): domain `colony-helper.atlasstudio.software` with path `review`, and the same
     domain with path `review/*`.
   - Policy: name "Owen only", action **Allow**, Include -> **Emails** -> `<owner-email>`. Nothing else.
   - Save.
4. Open the application again -> Overview (Basic information): copy the **Application Audience (AUD) Tag**
   (`<aud-tag>`). Send the lead the AUD tag and the team domain; the lead stores them as secrets.

The player endpoints (`/v1/*`) stay outside Access: only `/review` is locked.

## 2. What the lead runs (from `server/helper/`)

First, from the repo root on the commit players actually have (the released game, not unreleased work), make
sure the guide matches it: `<godot console exe> --headless --path . -s tools/gen_helper_guide.gd` and commit
any change (`tests/test_helper_guide.gd` fails while it is stale). Redeploy after each game release.

The SDK (1.18.0) sends the key as `Authorization: Bearer` with `anthropic-version: 2026-10-21`; that is the
documented form for API keys on that version, so the Console key works as-is.

```sh
npm ci
npx wrangler login                                # Owen's Cloudflare account, in the browser
npx wrangler d1 create colony-helper              # prints database_id
#   -> put it in wrangler.toml: [[d1_databases]] database_id = "<database-id>"
npx wrangler d1 migrations apply colony-helper --remote
npx wrangler secret put ANTHROPIC_API_KEY         # paste the Console key (step 1.3)
npx wrangler secret put ACCESS_TEAM_DOMAIN        # <team>.cloudflareaccess.com
npx wrangler secret put ACCESS_AUD                # <aud-tag>
npx wrangler secret put REVIEW_EMAILS             # <owner-email> (comma-separated list, case-insensitive)
npm test                                          # local tests, must say "fail 0"
npx wrangler deploy
```

Committing the real `database_id` is fine (it is not a secret; nothing can reach the database without the
account's credentials), but keep it out of commit messages and posts anyway.

`wrangler secret put` before the first deploy creates the Worker if it doesn't exist yet. If it complains,
run `npx wrangler deploy` once first (the helper answers `503 paused` until the key is set), then the secrets.

## 3. DNS

Nothing to add by hand. On deploy, the `custom_domain = true` route makes Cloudflare create the record and
its certificate. In the `atlasstudio.software` DNS tab you'll then see:

| Type | Name | Content | Proxy status |
|---|---|---|---|
| `Worker` | `colony-helper` | `colony-helper` | Proxied (read-only, managed by Workers) |

If a record named `colony-helper` already exists (A/AAAA/CNAME), the deploy fails: delete that record first.
The certificate is covered by the free Universal SSL (`*.atlasstudio.software`, one level deep), which is why
the host is the flat `colony-helper.` and not `helper.colony.`.

## 4. Smoke check

```sh
ID=0123456789abcdef0123456789abcdef   # any 32 lowercase hex chars; use a throwaway id
curl -s -X POST https://colony-helper.atlasstudio.software/v1/status \
  -H 'content-type: application/json' -d "{\"install_id\":\"$ID\"}"
# expect: {"ok":true,"remaining":150,"limit":150,"resets_at":...,"request_pending":false,"paused":false}

curl -s -o /dev/null -w '%{http_code}\n' https://colony-helper.atlasstudio.software/review
# expect: 302 (Access sends you to the one-time-PIN login), never 200
```

Optional end-to-end (one real question, about $0.002, stored for 30 days under that throwaway id):

```sh
curl -s -X POST https://colony-helper.atlasstudio.software/v1/ask \
  -H 'content-type: application/json' -d "{\"install_id\":\"$ID\",\"question\":\"How do farms work?\"}"
```

Then open `https://colony-helper.atlasstudio.software/review` in a browser, sign in with the PIN, and check that
today's spend moved.

Free-plan limits to keep in mind: Workers free = 100,000 requests/day and 10 ms CPU per request (time spent
waiting on Anthropic doesn't count); D1 free = 100,000 row writes/day (each question costs roughly 4-8 row writes counting index updates, so well over 10,000 questions/day);
the hourly purge cron uses 1 of the 5 free cron triggers.

## 5. Switching it off

Fastest to slowest; pick one:

- **Pause, keep everything:** set `HELPER_ENABLED = "0"` in `wrangler.toml` and `npx wrangler deploy`. Every ask
  gets `503 paused`; status/review keep working. (Changing the variable in the dashboard also works, but the
  next `wrangler deploy` puts the file's value back.)
- **Hard stop on spend:** delete or disable the API key in the Console workspace. Asks return `502 upstream`.
- **Take it offline:** dashboard -> Workers & Pages -> colony-helper -> Settings -> Domains & Routes -> remove
  `colony-helper.atlasstudio.software` (the `Worker` DNS record goes with it), or `npx wrangler delete`.
  To also remove stored questions: `npx wrangler d1 delete colony-helper`.
