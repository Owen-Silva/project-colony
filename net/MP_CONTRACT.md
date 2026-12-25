## Multiplayer stage 2 contract (lane MP-CORE, 2026-12-08)

MP-WORLD, MP-NET, MP-VIEW, MP-UI (and later MP-CREATURES, MP-VIEW2) build against this file. Plan:
`research/multiplayer-stage2.md` (sections 1, 3-7, 9). Changes after the first commit are listed at the end.

**The one-line rule.** One `Sim`, one shared world, `sim.players[pid]` per player. With one player and no `by` on any
command, every line of today's behaviour, save text and `state_hash` is unchanged.

### 1. Player and Hero

`const Player = preload("res://sim/player.gd")`, `const Hero = preload("res://sim/hero.gd")` (RefCounted, no
`class_name`).

**`sim.players: Array`**, index == pid, pid order, never reordered, never shrinks; a pid is never reused, except
the pid of a colony that never landed (see "A landing that fails" at the end).
A fresh `Sim.new()` already holds player 0, and `new_game` / `from_dict` rebuild it.

| Player field | Type | Saved | Meaning |
|---|---|---|---|
| `pid` | int | yes | 0..5, the seat in the world |
| `name`, `civ` | String | yes | username, civilization name; "" in single player (MP-NET validates and locks them) |
| `color` | int | yes | index into `Player.COLORS` (6 colours; the sim never reads them) |
| `joined` | int | yes | tick the player landed (0 for the founder) |
| `present` | bool | yes, hashed | online: the hero is in the world. Player 0 in single player is always present |
| `defeated` | bool | yes, hashed | Hard: colony lost and hero down (was `sim.game_over`) |
| `hero` | Hero | yes | below |
| `colony` | `sim/colony.gd` | yes | `colony.pid == pid` |
| `explore` | `sim/explore.gd` | yes | this player's fog, last-seen terrain, waypoints, `ko_auto` |
| `orders` | `sim/orders.gd` | yes | `== colony.orders` |
| `trade` | `sim/trade.gd` or null | yes | per player |
| `families` | `sim/families.gd` or null | yes | `== colony.families` |

Constants and helpers: `Player.MAX := 6`; `Player.COLORS` (PackedColorArray, 6); `Player.FACTION_BASE := 16`;
`Player.faction_of(pid)` = `ArmyDefs.Faction.PLAYER` (0) for pid 0, else `FACTION_BASE + pid - 1` (16..20);
`Player.CIV_BASE := 1000`; `Player.civ_id_of(pid)` = `CIV_BASE + pid` (the player's virtual civ id, plan 1.4);
`Player.pid_of_civ(id)` = pid or -1; `p.home()` = `p.colony.home`.
Sleep: the v0.2.1 multiplayer vote (`sim.sleep_ready`) is retired in PROTO 8; single player keeps Sleep (section "Sun").

**Hero fields** (moved off `Sim`; same meaning, same units): `x, y, prev_x, prev_y, move_dx, move_dy, gait,
gather, work, hp, down, calm, cold, cd, swing, guard, stuck, attack_on, attack_id, pack` (Dictionary res id -> n).
`hero.tile() -> Vector2i`. Everything else about the hero goes through the Sim functions in section 2.

### 2. Sim API

**Compat (single player and ~1,600 test references keep working).** These stay readable and writable on `Sim` and
resolve to **`players[sim.acting]`**: `colony, hero, explore, explored, orders, trade, families, ground, pack,
game_over, hero_x, hero_y, prev_x, prev_y, move_dx, move_dy, gait, hero_gather, hero_work, hero_hp, hero_down,
hero_calm, hero_cold, hero_cd, hero_swing, hero_guard, hero_stuck, attack_on, attack_id`.

**`sim.acting: int`** is the pid whose command or per-player phase is running, and **0 at every other moment**
(between steps, in shared phases, in views, in tests). Never saved, never hashed. Lanes must not set it.
Views and UI: never use the compat names for anyone but player 0. Use `sim.players[me]` or a function's `pid`.

Functions (the trailing `pid` defaults to -1 = `sim.acting`, so every existing call is unchanged):

| Function | Notes |
|---|---|
| `add_player(name, civ, color, at := Vector2i(-1, -1)) -> Player` | pid = `players.size()`; null when `Player.MAX` are in. Lands at `at` (tests, bench) or `pick_landing(pid)`. Builds the colony with the normal landing party, copying the world's rules from player 0's colony (difficulty, sandbox, citizens on/off); hero, Explore (revealed round the landing), Orders, Families, Trade. `joined = tick`, `present = true`. Others get the event "<name> (the <civ>) has landed" (to -1). |
| `pick_landing(pid) -> Vector2i` | plan section 4 rules, deterministic; its own RNG from (seed, pid), never `sim.rng` |
| `set_present(pid, on)` | offline: the hero leaves the world (not moved, no health tick, no damage, not a vision source; intents cleared; pack kept). Online: the hero stands at home (`_safe_spot` rules). Also for single player opening a multiplayer world (every pid >= 1 offline) |
| `player(pid) -> Player` | null when out of range |
| `building_owner(id) -> int`, `agent_owner(id) -> int` | pid or -1 (ids are world-unique, section 4) |
| `owner_at(x, y) -> int` | pid of the building whose footprint covers the tile, -1 none (`world.blocked` + `building_owner`) |
| `land_owner(x, y) -> int` | pid whose `Defs.COLONY_RADIUS` disc holds the tile, -1 none |
| `placement_error(kind, x, y)`, `placement_error_for(kind, x, y, pid)` | the colony's check, plus: no PRESENT hero on the footprint, never wall any present hero in, and "that land belongs to the <civ>" inside another player's disc |
| `hero_tile()`, `hero_step(p)`, `hero_work_frac()`, `hero_near_shelter()`, `hero_warm()`, `hero_exposed()`, `can_hero_gather(p)`, `pack_total()`, `pack_limit()`, `pack_count(r)` | as today, for the acting player (no pid argument: the hot paths pay nothing) |
| `hero_tile_for(pid)`, `hero_step_for(p, pid)`, `hero_work_frac_for(pid)`, `hero_near_shelter_for(pid)`, `hero_warm_for(pid)`, `hero_exposed_for(pid)`, `can_hero_gather_for(p, pid)`, `pack_total_for(pid)`, `pack_limit_for(pid)`, `pack_count_for(r, pid)` | the same for player `pid` (-1 = the acting player) |
| `hurt_hero(dmg, cause, pid := -1)` | `pid` -1 = the acting player's hero; another pid acts for the call |
| `event(msg, to := -1)` | `to` = recipient pid, -1 = everyone |
| `mp_world() -> bool` | `players.size() > 1 or players[0].name != ""` (the save then carries `players`) |
| `world_state() -> Array`, `player_state(pid, with_colony := true) -> Array` | the hashed state split into its shared part and one player's part (for MP-NET's sliced hash) |
| `Explore.coords_on(sim, pid := -1)` | the one view-facing Explore static that reads a colony |

**Events.** `sim.events` stays an Array of Strings (view-only, not saved, not hashed); new **`sim.event_to`**, an
Array of int of the same length: the recipient pid, -1 = everyone. Colony messages go to that colony's pid; world
messages (clock, weather) to -1. A view toasts entries with `event_to[i] == -1 or == me`.

**Step order** (plan 1.2; pid order in every per-player loop; `acting` = that pid inside it, 0 elsewhere):
commands -> per player `orders.scan_more` -> `creatures.refresh` -> per PRESENT hero (move, unstick, gather,
attack) -> clock -> per colony night warnings -> weather -> per present hero health -> per colony
`night_call/cold_now/storm_now/move_pct` -> `creatures.step`, `army.tick` -> per colony `step`, `econ.tick`,
`cit_host.step`, sandbox top-up -> per player `explore.step` -> `civs.step` -> per player `trade.step` -> per player
`sync_home` -> every 30 ticks per player `orders.tick`, `families.step` -> per player defeat check.
With one player this is today's order exactly (`Sim.step` itself; two or more run `Sim._step_multi`). With two or more, `Sim.step` merges neighbouring
per-player loops (changes 11): commands -> `creatures.refresh` -> per player {`orders.scan_more`, PRESENT hero}
-> clock -> weather -> per player {night warnings, present hero health}, last pid first (independent players) -> per colony flags -> `creatures.step`,
`army.tick` -> per player {colony `step`, `econ.tick`, `cit_host.step`, sandbox} -> per player `explore.step`, last
pid first -> `civs.step` -> per player with something due {`trade.step`, `sync_home`, the 30-tick pass, defeat check}.

### 3. Commands: `by`, scopes, `sys`

**`by`** (int, set ONLY by the lockstep from the bundle, never trusted from a client):
- absent: single player, tests, replays. Every command acts on player 0 and every scope is allowed: today exactly.
- `>= 0`: the sender's pid. PLAYER commands act on `players[by]` only; WORLD and SYS commands are ignored.
- `-1`: the host's system list. WORLD and SYS commands apply; PLAYER commands are ignored.
A PLAYER command whose `by` is out of range or names an offline player is ignored. Ignored = a no-op (an event at
most, which is view-only).

**`Commands.SCOPE`** (Dictionary type -> `Commands.PLAYER` "player" / `Commands.WORLD` "world" / `Commands.SYS`
"sys") and `Commands.scope_of(type) -> String` ("" = unknown; also resolves the `cit_` and `econ_` prefixes).
A test fails when any type `Sim._apply` handles has no scope.

| Scope | Types |
|---|---|
| player | `move, place, cancel, workers, gather, attack, deconstruct, pack_deposit, pack_withdraw, research_set, research_queue, set_target, set_restock, set_priority, auto_assign, road, road_remove, waypoint` (every op, `ko_auto` included), `order, trade, set_immigration_policy, army_order, army_focus, squad_set, wall, wall_remove, gate_lock, recruit, discharge, trap, trap_remove, garrison, ungarrison, cit_*, econ_*, goal, letter, letter_read, ship_order, unload_at, return_to_base, air_order, upgrade, upgrade_cancel` (PROTO 10: `deal`, section "Deals"; PROTO 8: `sleep_ready`, the v0.2.1 night-skip vote, is retired, section "Sun"; PROTO 7: the navy commands, section "Navy commands"; `air_order` is reserved and always refused; v0.2.4: `upgrade`, `upgrade_cancel` = building levels, section "Building levels"; v0.2.0: `letter` / `letter_read` = courier letters, section "Letters and couriers"; `goal` = the goal cards, state per player in `Player.goals`, sim/goals.gd; `wall` .. `ungarrison` = army wave 1, sim/army/walls.gd, barracks.gd, defences.gd) |
| world | `pause, speed, difficulty, cheat, army_spawn, pvp` (v0.2.0: `pvp` = the host's lobby setting, section 11) |
| sys | `player_join, player_online, player_offline, player_names, player_banned, world_opened, towns_home` |

**Ownership is structural.** A PLAYER command resolves every id inside the sender's own things: buildings and
colonists in `players[by].colony`, waypoints in its Explore, areas in its Orders, firms and contracts in its econ.
Another player's id is "not found". Army: for `by >= 0`, `Sim._apply` drops every squad in `army_order.squads` /
`squad_set.sq` (and the navy commands' `sq`) whose `army.squads.faction[sq] != Player.faction_of(by)` before
`army.apply_command` (no squads left = no-op).

**`cheat`** is WORLD (host only in multiplayer; the console stays as it is in single player). It acts on player
`int(cmd.get("pid", 0))` (`give`, `tp`, `spawn`, `unlockall`, `charter`, `sandbox`, `instant`).
`Commands.cheat(tick, name, args, pid := 0)` adds `"pid"` only when it is not 0.

**SYS commands** (constructors in `sim/commands.gd`, all `{type, tick, ...}`):

| Type | Payload | Effect |
|---|---|---|
| `player_join` | `pid, name, civ, color` | `add_player(name, civ, color)`; ignored unless `pid == players.size()` |
| `player_online` | `pid` | `set_present(pid, true)` |
| `player_offline` | `pid` | `set_present(pid, false)` |
| `player_banned` | `pid` | the trade and peace offers to and from him end (on a planet asleep: when it wakes, by `towns_home`) |
| `world_opened` | `pid` | a saved world is open again: whoever is offline but `pid` has his shield at once |
| `towns_home` | `pid` | he was banned: the towns he holds go home |
| `player_names` | `pid, name, civ, color` | sets the identity (first host of a single-player world locks the host's names on pid 0; host admin rename) |

Phase 2 sleep (plan 6): the v0.2.1 vote (`sleep_ready`, `sim.sleeping`, `sim.turn_steps()`) is retired in PROTO 8;
there is no night skip in multiplayer (section "Sun").

### 4. Colonies in one world (MP-CORE inside `colony.gd` / `world.gd`)

- **World-unique ids.** Buildings and colonists draw ids from one counter, `world.next_id` (`colony.next_id` reads
  and writes it). One player gets the same ids as today. `world.blocked[tile] = building id` of ANY colony.
  Per-player id spaces stay per player: waypoints, order areas, trade caravans and deals, econ firms and contracts
  (a view keys those by (pid, id)).
- **Footprints after a load** keep every colony's buildings (`colony.from_dict` no longer wipes the other colonies'
  footprints).
- **The building change log** that keeps `_reach_memo` honest lives on `World`, so a colony sees the others'
  buildings come and go (a loaded or rejoined machine then equals a live one). Each colony keeps a cursor.
- **Seeds.** `colony.salted_seed(base) -> int` returns `base` for pid 0 and a distinct deterministic value for
  every other pid. Econ uses it now; citizens and families use it after the hand-offs (section 7).
- **Shared trees.** A colony's workers skip a tile another colony has reserved (plan bug 4).
- **Hash slices for MP-NET.** `colony.canonical_keys() -> PackedStringArray` and
  `colony.canonical_part(key, lo := 0, hi := -1) -> String` (lo/hi = an id range for `buildings` and `agents`;
  for `econ` with hi >= 0 the piece `lo` of `Econ.pieces()`; ignored for other keys). `canonical()` is unchanged.

### 5. Save: the optional `players` key (no version bump)

`SAVE_VERSION` stays 5. Player 0 stays at the top level exactly as today. The key is written only when
`sim.mp_world()`, so a single-player save is byte-identical. Older builds ignore it.

```
"players": [
  {"pid": 0, "name", "civ", "color", "joined", "present"},                      // identity only
  {"pid": 1, "name", "civ", "color", "joined", "present",
   "hero": [x, y], "prev", "move", "gait", "hero_gather", "hero_work", "hero_health", "attack", "game_over", "pack",
   "colony", "ground", "explore", "orders", "families", "trade", "citizens"},   // same key names as the top level
  ...
]
```

Load: no key = one player. The world counter takes the largest `next_id` of all colonies. Keys and mappings
(`mp.json`) are never in the save (MP-NET).

### 6. Hashing

`sim.state_array()` / `state_hash()`: one player, not `mp_world()` = today's array exactly (cross-OS fixtures need
no re-record). `mp_world()` adds player 0's identity and `player_state(p)` for every p >= 1. `Lockstep.state_hash`
(MP-NET's) keeps calling it; slicing uses `world_state()`, `player_state()` and `colony.canonical_part()`.

Every part `state_array()` appends must also have a slice (`Lockstep.WORLD_SLICES`, `player_state()` or a colony key):
the machines compare slices, never the full hash, so a part without one can differ unseen. `w:defences` = guns,
traps and who mans a tower; `w:war` = raids, civ wars, town fights; `w:traffic` = letters, transport;
`w:rules` = players on their way in, a world's landing rules and the id counter of a planet without a town; `w:war` also holds
towns players took, `w:drops` = soldiers from orbit; colony key `walls`.
`tests/test_net_slices_all.gd` reads the source of `state_array()` and names a part that was forgotten.
What the save keeps and the whole-world hash leaves out (the tile to dig, open jobs, skipped plants, the households' books)
goes into the slice only (`Lockstep._seat_more`), so no pinned hash moves. `tests/test_net_slices_saved.gd` changes every
saved value alone and names one that no slice shows.

### 7. What each lane may rely on, and what it owes

**MP-NET** (`net/*`):
- `_run_bundle` sets `cmd.by = roster[slot].pid` on every `c` command, overwriting anything a client sent.
- A new bundle key **`sys`** (host-authored commands) is stamped `by = -1` and enqueued BEFORE `c` in the same turn;
  everything gets `tick = sim.tick`, then one `apply_due()`, as today.
- The host never puts a non-player-scope command from any slot (its own included) into `c`. It drops SYS ones and
  turns WORLD ones into requests (votes, or host admin into `sys`). The sim ignores them anyway.
- Join: `player_join` goes in `sys` and `j` carries `{slot, name, from, pid}` in the same bundle; rejoin:
  `player_online`; leave or drop: `player_offline`.
- Desync recovery (PROTO 3): a desync never stops the run. The host lists the slots whose checkpoint differed in the
  next bundle's **`rs`**; after that turn every machine reloads its own world from JSON (as for `j`), except a slot in
  `rs`, which waits for the host's world (the `snap` message, as for a join) and goes on from it. The view gets
  `Lockstep.reloaded(new_sim)` (Session `attached(sim, false)`) exactly as after a join. A slot that needs a 4th reload
  within 5 minutes is dropped with a reason instead (it can rejoin).
- On first host of a world: `player_names` for pid 0. When hosting starts: `player_offline` for every present pid
  without a connection.
- Until `by` is stamped, lockstep runs exactly as today (no `by` = player 0).

**MP-VIEW / MP-VIEW2** (`game/*`):
- Draw every `p` in `sim.players`: a present hero at `prev -> x/y` (`p.hero`), its colony with the
  `Player.COLORS[p.color]` tint, name labels. My fog: `sim.players[me].explore`.
- Building and colonist ids are world-unique, so selection by id stays unambiguous. Owner: `sim.building_owner(id)`
  / `sim.agent_owner(id)` / `sim.owner_at(x, y)`.
- Toasts: section 2 "Events". Pass `me` to the section 2 functions.
- `qol_wp._sync_death`: `waypoint_ko_auto` is now PLAYER-scope on my own Explore. Send it once on join or when the
  option changes, never per frame.

**MP-UI** (`ui/*`): my colony, explore, orders, trade, families = `sim.players[me].*`. Cheats are WORLD-scope:
host only.

**MP-WORLD** (`trade, families, civ_life, civs, army*`):
- Inside per-player phases and PLAYER commands, `sim.colony` / `sim.explore` / `sim.hero_*` already resolve to that
  player (`sim.acting`), so `trade.step`, `trade.apply_cmd`, `families.step` and `families.setup` act on the right
  colony unchanged. Anything a view or a shared phase calls must take the player explicitly.
- Shared phases (`civs.step`, `civ_life`, `army.tick`) see `acting == 0`: iterate `sim.players` yourselves.
- Factions: `Player.faction_of(pid)`; raise `FACTION_MAX` to 24; two player factions are never hostile.
  `army_spawn` is WORLD.
- **`army_focus` is per player** (found here, not in the plan): every camera sends it, so two players
  ping-pong one list (the death-waypoint bug class). Keep one focus list per pid; the LOD uses the union.
  Until then the last sender wins: deterministic, LOD only.
- Virtual civ ids: `Player.civ_id_of(pid)` / `Player.pid_of_civ(id)`. `Families.seed` should use
  `sim.colony.salted_seed(int(sim.seed))`.

**MP-CREATURES**: targets = PRESENT heroes (`p.present and p.hero.down == 0`) and any colony's colonists (agent ids
are world-unique); light = every colony's fires; spawn and safe zones per present player.

### 8. Hand-offs to files owned by running lanes (MP-CORE does not edit them)

| File (owner) | Change | Until then |
|---|---|---|
| `sim/sandbox.gd` (cit-sbx) | none needed: cheats are gated as WORLD in `Commands.SCOPE`; `econ_command`, `charter`, `cheat` and `top_up` read `sim.colony`, which is the acting player's | |
| `sim/citizens/host_colony.gd` (cit-crew) | `:65` and `:131`: `c.salted_seed(int(sim.seed))` instead of `int(sim.seed)` | neighbours' households draw the same seed: deterministic, cosmetic |
| `sim/citizens/host_colony.gd:401` | none: ids are world-unique, so another colony's building is simply not in `_by_id` (stage B confirms in a test) | |
| `sim/citizens/ui_api.gd`, `view_api.gd` (cit-crew) | take a `pid` (8 + 2 reads of `sim.colony`) for MP-UI | they show player 0 |
| `sim/creatures.gd` (creature-perf, then MP-CREATURES) | section 7 | creatures see player 0's hero and colony only |
| `game/citizen_view.gd`, `game/art/citizens_art.gd`, `ui/cit_ui.gd`, `ui/cit_why.gd` (cit-view2, then MP-VIEW2) | read `sim.players[me]` | they show player 0 |
| `sim/econ/econ.gd` (no running owner) | MP-CORE does it (lead, decision C): the econ is bound to its own colony, so `host()` is right for views too | |

### 9. Deviations from the plan

1. **`sim.acting` instead of "compat always means player 0".** Outside the sim's own per-player work it IS player
   0, so views, tests and single player see exactly the plan's behaviour. Inside a player's command or phase the
   compat names follow that player, so citizens, sandbox, econ, trade, families and orders act on the right colony
   without edits. That removes hand-offs to two running lanes, and phase 1 is not blocked on them. The sim's own
   code still passes the player explicitly in its hot paths.
2. **The army ownership check sits in `Sim._apply`** (routing, MP-CORE), not in `army.gd`, so MP-CORE's proof
   covers "another player's squad is a no-op". MP-WORLD keeps `hostile`, `army_spawn` and `FACTION_MAX`.
3. **`sandbox.gd` is not edited** (the plan's MP-CORE row listed it): `SCOPE` covers the cheat gate.
4. **Scopes are Strings** ("player" / "world" / "sys"), so test failures and logs read plainly.
5. **The plan's bug 4 (shared trees)** is fixed rather than left as a wasted trip. One-player cost: one
   `is_empty()` per candidate tile.

### 10. MP-CORE proof (stage B)

N=1 bit for bit: cross-OS replay fixtures (seed 11 480/480, town 200/200); main-vs-lane state-hash A/B on several
seeds and the sandbox Developed town with citizens off and on; old saves load and hash the same. N=1 tick cost:
mean / p99 / worst, main vs lane. N=2 headless, 60 game minutes (`tests/test_mp_core.gd`): both colonies grow;
commands on the other player's building, squad or waypoint are no-ops; a mid-run save/load hashes equal to the live
run; the scope test. Full suite: 0 failed, 0 script errors.

**Two-player cost gate** (lead decision, lane mp-core6; the one place this threshold lives). Over 3 A/B runs,
the median two-player step must cost at most 2.1x a one-player step, at citizens off and on (`MPAB n2 ratio ... step
mean N2/N1`), and no single run may be over 2.2x. The colony part of the step (slot 5) must stay at most 2.5x one
player with citizens off and at most 2.2x with them on. Slot 5 at citizens off measured 2.382x (2.079x with them on).
On 84fc6c3 the whole two-player step measured 1.960 / 2.089 / 2.097x one player with citizens off and
1.935 / 1.943 / 1.995x with them on (cloudtest runs 20261209-072044-3b286e, 20261209-072046-836fb0,
20261209-072041-0b8d3f). The lead accepted this as real two-player work: of the ~5.6 us over 2x, ~3.5 us is the
switch to the second player, and a ~70 us two-player step is ~0.4% of a 16.6 ms frame.
The seven hero setters and the Hero layout stay as they are. The N=1 cost check (main vs lane, balance) passes when
the median lane/base ratio of 3 runs is at most 1.015 at both citizens settings and no run exceeds 1.035 (an A/A run
of one commit measured 1.033).

### 11. Lobby settings (host only; lane army-pvp-lobby, relations H10)

The host's lobby settings live in `mp.json` under the optional key `"settings"` (`net/world_mp.gd`
`SETTINGS_DEFAULT`, `setting(k)`, `set_setting(k, v) -> changed`); a missing key, a missing file or a value of the
wrong type reads as the default, unknown keys are ignored. The key is written only once a setting differs from its
default (v0.2.0: an untouched world keeps the pre-settings `mp.json` shape, as `linked` / `links` do). They never go into the save or the hash themselves: each
reaches the sim only as a WORLD command the host grants (`Session.grant` -> `ls.host_sys`, stamped `by = -1` and the
turn's tick by the lockstep). Single player has no session and sends nothing (the sim default applies).

| Key | Type, default | Who sets it | Command it emits | When |
|---|---|---|---|---|
| `pvp` | bool, `true` | the host only: `Session.set_pvp(on) -> ""` or why refused (not the host); read with `Session.pvp()` | `{"type": "pvp", "on": bool}` (`Session.pvp_cmd(on)`; WORLD scope, sim side relations H9) | `start_host` (host start = world open): `on: false` once, only when the setting is off (the sim default is on). During play: `set_pvp(on)` only when the value changes; the same value grants nothing |

`difficulty` joins this table later (wave 2 lobby UI); it is not wired here.

### Changes after the first commit

1. (lead review, decision A) **Compat names cost nothing to read.** They are plain fields that Sim repoints when
   it switches the acting player (no GDScript getters). The hero values (`hero_x` ... `pack`, `game_over`) write
   through to the acting player's `Hero` / `Player`, so `sim.players[p].hero` is always current for every p. Write
   a hero only through Sim. The hero logic stays in `sim.gd` and runs on the acting player; `sim/hero.gd` holds the
   values.
2. **`sim.acting` is read-only.** Its setter refuses. Sim switches only through `_enter_player(p)` /
   `_leave_player()`. `tests/test_mp_core.gd` fails if `acting != 0` after any `step()` or any command apply,
   early-returning and refused commands included.
3. `sim/econ/econ.gd`: MP-CORE binds the econ to its colony (decision C; section 8).
4. `army_focus` per player goes to MP-WORLD as written (decision B).
5. **`Explore.hero_on`** (`sim/explore.gd`): Sim sets it when a player goes on or offline (`Sim.set_present`).
   An offline hero is not a vision source; its source comes back when it is on again. Default `true`, so one
   player is unchanged.
6. **A pid >= 1 colony load moves the change-log base past every existing stamp.** `colony.from_dict(d, true)`
   (`keep_blocked`, how Sim loads players >= 1) adds `world.chg.size() + 1` to `world.chg_base` before clearing
   `world.chg`, so every `_reach_memo` stamp the other colonies hold is stale and recomputes. Player 0's load
   (`keep_blocked = false`) keeps today's reset.
7. **The gather "skip until the world changes" mark stays per colony.** `colony.world_mark()` reads the colony's
   own `buildings` only, so another colony's placement or removal does not clear a worker's skipped tile. Cost: a
   tile that a neighbour's building change made reachable stays skipped until this colony's own buildings change
   (a missed gather tile at worst, never a wrong state); the mark comes from saved state, so lockstep and loads agree.
8. **Multi-player placement messages** (`Sim.placement_error`; each names another player,
   so one player never sees them):
   "<name>'s hero is standing there", "that would wall <name>'s hero in", "that land belongs to the <civ>"
   ("that land belongs to another colony" when that player has no civ yet).
   The land check covers each other colony's Defs.COLONY_RADIUS square around its home.
9. **`sim/citizens/host_colony.gd:401` needs no change** (section 8 row confirmed): ids are world-unique.
10. **Renaming hazard:** `Player.pick_landing` (`sim/player.gd`) calls Sim's private `_clear3`, `_forest_sat`,
    `_sat_count` and `_open_land`. Renaming or changing any of them must update `player.gd` too.
11. (MP-CORE perf, supersedes the write-through in item 1) **Hero values do not write through.**
    `players[p].hero` is current at phase boundaries and inside shared phases; during a player's own phase, that
    player's live values are the compat fields. Sim copies them into the acting player's `Hero` (`_flush_hero()`,
    one `Hero.put` call) when it switches away from that player, at the top of `player_state` and `_player_dict`,
    before the shared phases with two or more players, and at the end of a step with two or more players. With one
    player it flushes only where something may read the Hero: before `army.tick` when the army has units and before a
    due `civs.step`; between ticks players[0].hero may lag the compat fields until a reader flushes (`player_state`,
    `_player_dict`, the switch in `add_player`); lane mp-core5 dropped the end-of-tick flush (perf). Readers of `p.hero` are acting-aware: the `_for(..., pid)` helpers (section 2 table) and the
    defeat check read the compat fields for the acting player and `players[pid].hero` for the others;
    `hurt_hero(dmg, cause, pid)` enters that player for the call. The rare fields (`colony`, `explore`, `orders`,
    `families`, `trade`, `game_over`) still write through. `Sim.event` puts `event_to` back to `events`' length
    before it appends (a caller that cleared only `events` left them out of step); clear both.
    Each colony reads the world's change log through its own `_chg` (the same Array as `world.chg`, trimmed in
    place, never reassigned) and `_chg_base` (set with `world.chg_base` on every colony by `_set_chg_base`;
    `sync_chg()` at colony `_init` and in `Sim._wire_others`).
12. (merge of main 2933164, cit-bal) **"citizens" is always written, per player.** A colony without citizens saves
    `CitHost.OFF_SAVE` (`{"off": 1}`); with them, its state. Every player (top level and each `"players"` entry) loads
    through `CitHost.on_load(sim, saved)` as the acting player: state = attach, the off marker = stays off, no key =
    an old save, adopted only when `HostColony.adopt_old_saves` (the game) and not sandbox/chartered. A one-player
    save is byte-equal to main's.

### Who a player is (lane net-key, 2026-12-21, PROTO 11)

Join-3 released it as **PROTO 13**: signed joins (11) and the civ commands (12, "Civ diplomacy") together. A peer that has
only one of the two is refused at `hello`.

A player is an RSA-2048 key made on their PC (`net/player_id.gd`: `user://player_id.key`, `player_id_N.key` with
`--profile=N`). The private half never leaves the PC and is never logged. The **id** is `"id1-" + sha256(public key
text)`; it is public. Everything below that says "key" or "key hash" for a player in `mp.json` means this id.

- **Wire:** `hello {proto, ver, code, pub[, claim]}` -> `prove {nonce}` -> `proof {addr, sig[, old]}` -> `who`.
  - `nonce`: 32 random bytes as 64 hex characters, new for each connection, used up by the first `proof`.
  - `addr`: the address the player dialled, as `PlayerId.address_of` writes it (`play.example.org`, `127.0.0.1:47123`).
  - `sig`: 512 hex characters, RSA PKCS#1 v1.5 with SHA-256 over
    `"colony-join-1\n" + nonce + "\n" + id + "\n" + addr`.
- **Order on the host:** the version (before anything about the key is read), the form of `pub`, then a nonce. Nothing
  about colonies, codes, bans or the admin is looked up before the signature is checked, and what the host says until
  then is the same for everyone. The state between is `proving`: it shares the `hello` time-out (10 s from connecting),
  the 4096-byte size cap and the waiting room. Any other message there, a second hello or an early proof hangs up.
- **Addresses:** `Session.own_addresses` (`--address=A[,B]` in game/server_main.gd, `address` in the host kit's
  host.json). A proof for another address is refused (`WRONG_ADDRESS`): a bad host that passes on this server's nonce
  gets a signature for the bad host's address. This PC's own addresses always count. Another PC's address in the home
  network does not: that PC could pass a proof on. None set = every address is taken, with one warning at the start.
- **Old keys** (`user://player_key.txt`; `mp.json` has `sha256(key)`, without the prefix). `old` =
  `HMAC-SHA256(key = the old hash's hex text, text = the signed text)`, sent only by a player who has such a file. The
  host tries it on the old entries of `mp.json` (`WorldMp.old_entry`). A match that is banned keeps the player out.
  Otherwise, if the new id has no colony yet, the entry is renamed to the new id once (`WorldMp.carry`; own key or
  linked PC, time kept) and the old one is gone.
  - `Session.old_keys()` = `{on, pids}`: which colonies still have an old entry. `set_old_keys(on)`, admin op
    `old_keys` with id `"on"` / `"off"`, or `--old-keys=on|off`. Off is `"old_off": true` in `mp.json` (written only when off): the player reads
    `OLD_KEY_OFF` and needs a claim code.
- **The key file** is made once, on a worker thread (0.3 to 1.3 s), written under another name and moved into place. A
  damaged one is kept as `player_id.key.bad-<unix time>`, a new one is made, and for 30 days the player is told to ask
  the host for a claim code wherever a server does not know them. A file that is there but can not be read is an error,
  never a new player.
- **What this does not stop:** whoever saw an old key, or its hash in an `mp.json`, can move that colony first while old
  keys are on; two hosts can see that the same id plays on both; invite, claim and link codes go to whichever host was
  dialled; a banned player with the invite code can come back with a new key; with no address set, a join can be passed on.
- A world opened again by an older version does not know the players who have moved.
- **Tests:** `tests/test_player_id.gd`, `tests/test_net_key.gd`.

### Move a colony to a new PC: claim codes (lane mp-claim, 2026-12-09)

A colony belongs to one player key ("Who a player is" above; the host keeps `id -> pid` in
`user://worlds/<id>/mp.json`). A friend on a new PC, or one who lost the key file, gets the colony back only through
the host. Ownership data only: the sim, pids, `Lockstep.state_hash` and `PROTO` (3 at the time; 4 since lane ping-list) are unchanged.

- **Host:** Players panel > "Move to new PC" on another player's row = `Session.new_claim(pid)` (`""` or why:
  "The host's own colony can't be moved." for pid 0, "That colony has not joined yet." for an unlanded pid, "Only the
  host can move a colony." on a client). The code is 8 characters from the invite-code alphabet (`ABCD-EFGH`, 31^8),
  never equal to the invite code or another claim, works for `WorldMp.CLAIM_TTL` (86400 s of real time) and once.
  A new one replaces the colony's old one; `cancel_claim(pid)` stops it ("That colony has no claim code." if none).
  `claim_info(pid)` = `{code, expires}` or `{}`; `players_info()` rows carry `"claim"` (host only, `""` otherwise).
  The host sends the code to the friend privately; it is never in any message the session sends.
- **Joiner:** Join page > "Claim code" (optional) -> `start_join(url, code, name, civ, claim)` (8 characters after
  `normalize_code` or empty, else "A claim code has 8 letters and numbers."). The hello is
  `{t: "hello", proto, ver, code, pub, claim}`; `claim` is present only when non-empty. No invite code is needed with a
  claim: the claim code is the stronger, one-colony secret.
- **Host `_admit` order (after the proof):** banned key, the host's own key, then with a claim:
  1. expired -> "That claim code has expired. Ask the host for a new one."
  2. unknown, used, cancelled, pid 0 or an unlanded pid -> "Wrong claim code. Check it, or ask the host for a new one
     (each code works once)."
  3. the key already owns another landed colony -> "This PC already has a colony in this world, so it can't take
     another one."
  4. else: the old PC's live connection (if any) loses its slot (as kick) and gets `_refuse` "The host moved your colony to another PC." (refuse + 4001 close
     carrying the reason, so the close frame cannot overtake it); `WorldMp.take_claim(pid, kh)` (claim erased, old key -> `moved`, new key locked to pid, saved); then
     `who {known: true}` and `welcome {slot, pid, name, civ, code}` with the colony's own names and
     `code` = the invite code (the client keeps it for the title's Rejoin list). The join itself is an ordinary
     rejoin (`player_online`).
  Without a claim, a key in `moved` (owning nothing) -> "The host moved your colony to another PC. Ask the host if that
  was a mistake.", before the invite-code check. Every refusal closes the connection: one guess per connection, as for
  invite codes.
- **mp.json:** adds `"claims": {"<pid>": {"code": "ABCD-EFGH", "expires": unix seconds}}` and
  `"moved": ["<sha256 hex>"]`. Pending claims survive a new host session (expiry still applies). An mp.json without
  them loads with none. Tests: `tests/test_mp_claim.gd`.

### Ping: the online list with ping (lane ping-list, 2026-12-10, PROTO 4)

Session layer only: no ping data ever enters the sim, the lockstep turns, `Lockstep.state_hash` or a save. `PROTO`
3 -> 4 (a PROTO 3 peer is refused with the usual version message). Math in `net/ping.gd`.

- **Every `Session.PING_EVERY_MS` (2000 ms)**, from `tick()` while a world is attached (`ls.sim != null`, a role set;
  one int compare per frame otherwise; single player has no session at all):
  - **Host:** builds `{pid: ms}` from its active peers' smoothed round trips (peers not measured yet are left out),
    sends every active peer `{t: "pings", p: {"<pid>": ms}, late: [pid]}` then `{t: "ping", ms: <host ticks>}`, and
    emits `pings_changed`.
  - **Client:** sends `{t: "ping", ms: <client ticks>}`.
- **Echo:** either side answers `{t: "ping", ms}` with `{t: "pong", ms}` (same value) at once; the host only for an
  active peer. The pinger smooths `now - ms` into its round trip (`Ping.smooth`: EMA 0.3, the first sample as is,
  samples < 0 or > 60000 ignored): host per peer (`_peers[id].rtt`), client its own (`my_ping`).
- **Client on `pings`:** replaces its table and late list, emits `pings_changed`.
- **`wait`** gains `pids` (the lockstep pids the world waits for, alongside the `who` names); the host sets its own
  late list from `ls.missing()`, sends it whatever its own line shows (`_tell_waits`), and both sides emit `pings_changed` when it changes. `{who: [], pids: []}` = nobody.
- **Reads:** `players_info()` rows gain `"ping"` (ms; -1 = none: offline, the host's own row, not measured yet) and
  `"late"` (bool). `ping_of(pid)`: pid 0 -> -1 (the list shows "Host"); a client's own row -> `my_ping`; else the table.
  `late_pids()`, `world_title()` (the planet name, as the title's Rejoin list). `signal pings_changed`. `close()`
  resets it all.
- **UI:** In multiplayer, hold Tab for the player list with ping and press 4 for People. `ui/tab_list.gd` (redraws only
  on `pings_changed` / `roster_changed` while shown), `ui/players_panel.gd` online rows (bars + ms updated in place),
  `ui/ping_bars.gd` (3 bars: green < 100 ms, yellow < 250 ms, red >= 250 ms). Tests: `tests/test_ping_list.gd`.

### Server mode + Link another PC (lane server-mode, 2026-12-10, PROTO stays 4)

Normal hosting is byte-identical: a world with no links keeps the old mp.json shape, and hello/welcome gain fields
only when the world runs as a server. The sim, pids and `Lockstep.state_hash` are unchanged.

- **Server mode:** set `Session.server = true` before `start_host`. The host process plays no colony
  (`my_pid = -1`; lockstep slot 0 has pid -1), and colony 0 goes offline with everyone else at the start.
  `server_mode()` is true on the server and on every client whose welcome said `"server": true`.
  `idle()` is true while no peer is joining or active and no roster change is pending; `tick()` then runs no turns
  until someone joins.
- **Colony 0 on a server:** the server's own key (`_host_kh`, never refused) or any key linked to pid 0 plays
  colony 0 from a client. Its welcome adds `"admin": true`, and it is the admin (`is_admin()`; on a normal host,
  only the host is the admin). Its WORLD changes (pause, speed up) are granted at once (`host_sys`). Other players'
  WORLD requests go to the admin (next item).
- **WORLD requests** (lane sm2-net): a client's WORLD command that the lockstep does not run at once (pause, speed
  up, difficulty, cheat, army_spawn; resume and slowing down still run at once) reaches the host as `ls.request`.
  The session keeps one request per colony per type (a newer one replaces it) for `Session.ASK_SECONDS` (30 s), each
  with an id. `world_requests()` = `[{id, pid, cmd}]`, oldest first, on whichever end answers.
  A cheat asked for by player p always carries `"pid": p` there (his own colony, whatever he sent); a broken one
  (`CmdCheck.refusal`) never becomes a request.
  - Normal hosting: `world_request(pid, cmd)` on the host; `grant(cmd, pid := -1)` runs cmd in the next bundle and
    `deny(cmd, pid := -1)` drops it (both return "" or why not; the host's grant runs any cmd, as before).
    Nothing new on the wire: hello/welcome and every message are unchanged.
  - Server: the server queues `{t: "world_ask", id, pid, cmd}` to the admin (the pid-0 peer, joining or active) and
    does not emit `world_request` itself. The admin client keeps it and emits `world_request(pid, cmd)`, so it has
    the same `grant` / `deny`; they send `{t: "admin", op: "grant"|"deny", pid, id}` ("" once sent;
    "That request is gone (it was answered or it ran out of time)." = `Session.ASK_GONE` when it holds no such
    request; `NOT_ADMIN` on a plain client). The server checks that the sender is the pid-0 peer and that the id is
    still waiting, then runs the cmd IT holds (`host_sys`, next bundle; never the admin's copy) or forgets it, and
    answers `{t: "world_done", id, op, why}` (not admin_result, so the player list shows no note). why is "" (done),
    ASK_GONE, or NOT_ADMIN for anyone else (the request stays waiting). A client gets `world_note(why)` for a
    non-empty why.
  - No admin online on a server: the request is dropped with a log line (nobody is asked; the player sees nothing
    happen). An admin who joins later does not get requests made before it joined.
  - UI: `ui/world_requests.gd` (attached by main) shows "<name> asks to <plain words>" with Allow / Deny on whichever
    end `is_admin()`.
- **One PC per colony:** a key that gets in on a colony (a rejoin or a link) drops any other live connection playing
  that pid. That slot goes now, and the reason is "Opened on another PC" (refuse + 4001 close).
- **Admin over the wire** (server only): client `{t: "admin", op, pid, id}`, where op is kick, ban, rotate_code,
  new_claim, cancel_claim, new_link, cancel_link, unlink or stop. The server answers
  `{t: "admin_result", op, why}` ("" = done, which a client receives as `admin_note(op, why)`), then
  `{t: "admin_info", code, claims, links, pcs, banned}`. admin_info is also sent to pid-0 peers on every roster change.
  On a client, kick/ban/new_claim/cancel_claim/new_link/cancel_link/unlink/stop_server return "" once asked, or
  "Only the host can do that." (`Session.NOT_ADMIN`) without asking when not the admin. rotate_code returns "".
  claim_info/link_info/linked_pcs/players_info "banned" read the last admin_info. A non-admin's admin message
  gets admin_result NOT_ADMIN. Ops from anyone except a pid-0 peer are refused.
- **Link another PC:** `new_link(pid)` gives a one-time code (`CLAIM_TTL`, unique across the invite code and every
  claim and link; a new code replaces the old one). Errors: "The host's colony can be linked only when the world runs
  as a server." for pid 0 on a normal host; "That colony has not joined yet.". The code itself is `link_info(pid).code`.
  `cancel_link(pid)` ("That colony has no link code."). The joiner sends it in hello `claim` (the same Join-page
  field). The host checks claim codes first, then link codes:
  - an expired link code: "That link code has expired. Ask the host for a new one.";
  - an unlanded pid: WRONG;
  - pid 0 on a normal host: "The host's colony is played on the host's PC.";
  - the key owns another landed colony: TAKEN;
  - otherwise the key is ADDED to the colony (`WorldMp.take_link`), and the welcome carries `code`.
  On a normal host, a key mapped to pid 0 by a link is refused with the same host-colony line.
- **Linked PCs:** `linked_pcs(pid)` = `[{id, added, linked, online}]`. id is the first 8 hex characters
  after the `id1-` of the PC's id (of the hash, for an old key). added is the unix time it was linked (0 = the colony's own PC). The own PC comes first, then
  linked PCs by time. `unlink(pid, id)` forgets a linked key and drops it if it is playing ("This PC was unlinked
  from its colony."). Errors: "Only a linked PC can be removed." and "That PC is not linked to this colony.".
  ban bans every key of the colony. Move to new PC (`take_claim`) drops every older key, linked ones too.
- **Stop:** `stop_server()` (the admin's "stop"; "This world is not running as a server." otherwise) refuses every
  peer with "The server was stopped.", then emits `stop_requested`. game/server_main.gd saves, never quits inside
  the session's tick, and quits on the 3rd frame counting the Stop's own (the session polls first each frame, so 2
  full polls send the refusals and close frames), and not before `STOP_FLUSH_MS` (500 ms) on a real launch.
- **mp.json:** adds `"linked": {"<key hash>": unix seconds}` (keys added by a link; `lock` keeps them, and only the
  colony's own key is replaced) and `"links": {"<pid>": {code, expires}}`, each only when non-empty. `keys_of(pid)`
  lists the own key first, then linked keys by time; `pid_key(pid)` is the first. Tests: `tests/test_mp_link.gd`,
  `tests/test_server_mode.gd`.

### Letters and couriers (lane letters-net, 2026-12-10, PROTO stays 5, v0.2.0)

Free-text chat is GONE (Owen, 12-10: "insted of a regular chat i want it to be letters that are sent and someone has
to deliver it to other colonys"). A letter is a PLAYER command; a colonist of the sender walks it, with any gift, to
the other colony (sim/letters.gd, sim/courier_route.gd; data shape and read API binding there and in
handoffs/letters.md). Only system lines stay in the session.

- **Commands (PLAYER scope, `by` = sender):** `Commands.letter(tick, to, text, res := "", n := 0, route := "")` ->
  `{type: "letter", tick, to, text, res (GIFTABLE resource id or ""), n, route}` (`route` always present);
  `Commands.letter_read(tick, ids)` ->
  `{type: "letter_read", tick, ids}`. `Commands.gift`, `Sim._gift` and `sim.gifts` are removed; goods ride with the
  courier (at most `Letters.GIFT_CAP` 20 units of one GIFTABLE resource).
- **Gift-only letters (route3, coordinator 12-10):** a letter HAS A GIFT when `res` is a non-empty GIFTABLE name and
  `n > 0`. A letter with a gift may have empty (cleaned) text; a letter with no gift must have text. The UI shows a
  gift-only letter as "A gift from X".
- **Route (route3):** the letter command carries `route` = `CourierRoute.encode(keys)` of the road the SENDER planned
  (the UI's sliced `CourierRoute.Job`) from the sender's `colony.home` to the recipient's: one char per step, each
  '0'-'7' (a direction: 0 E, 1 SE, 2 S, 3 SW, 4 W, 5 NW, 6 N, 7 NE), 1..4096 chars (`CourierRoute.MAX_STEPS` ==
  `Lockstep.LETTER_ROUTE`). The sim checks only its shape (`CourierRoute.check`) and refuses "No land route to X's
  colony." otherwise; it never plans a route itself.
  - **Swimming couriers (v0.21, lane v021-courier, Owen 12-12: "if the distance through the water is too far they
    need to find another route").** A route may cross water, but no run of consecutive water tiles longer than
    `CourierRoute.SWIM_RUN` = `Defs.SWIM_RUN_MAX` 8 (the army's swim rule; a colonist's breath lasts ~10 tiles, so 8
    leaves a margin). The planner (UI-side Job) only uses water within `NEAR_R` 4 four-way water steps of land, tracks
    the run in its fine state, and widens the coarse window (`WIDEN` 32 -> 64 -> 128 blocks, inside MAX_REACH,
    MAX_COARSE, MAX_BLOCKS and MAX_STEPS) before giving up; integer costs and fixed tie-breaks, so step(1),
    step(2000) and plan() give the same keys. A failed Job carries `reason`: `R_FAR` 1 ("X is too far for a
    courier."), `R_WATER` 2 ("Too much open water between you and X. It needs a bridge or a boat."), `R_NONE` 3
    ("No land route to X's colony."); the letter window hides the ETA line and disables Send while it shows one.
  - **Sim swim rule:** `Letters.apply_letter` reads the route's terrain with `World.terrain_peek` (never generates a
    chunk, so every peer reads the same generator + diffs) into `CourierRoute.wet_of` flags (1 = water, the last
    tile exempt). A run > 8 refuses the letter with "Too much open water between you and X." and nothing leaves.
    A step onto a water tile costs `Letters.STEP_W` 40 / `STEP_WD` 57 ticks (Defs.SWIM_SPEED_PCT 40 %) instead of
    16 / 23; the way home walks the same flags reversed. Gifts ride unchanged.
  - **Save / hash of the flags:** a courier's `wet` (PackedByteArray, one per path tile) is saved as an int array and
    hashed (`Letters.canonical` appends it) ONLY when it contains a 1, so all-land couriers, old saves and every
    existing fixture hash are unchanged.
  - **Courier reveal (v0.21):** while a player's courier is on the road (either leg) it is a vision source on THAT
    player's map only (`Explore.src_k`, radius `COURIER_VISION` 6 tiles at `Letters.tile_at`, re-checked every
    `COURIER_STRIDE` 4 ticks and in `reveal_now`); another player's map is never touched. When the courier is home
    (or lost / stopped) its source goes and the strip stays explored. Explore state is per player and outside the
    lockstep hash, as before.
  - Route trust: the sender's client plans the route and the sim checks only its shape (CourierRoute.check: 1..4096 chars '0'-'7', every tile on the map, last tile within 2 tiles of the target home); the host's net gate rejects the letter (letter_dropped "route") unless CourierRoute.land_ok passes on the host's map: no step tile except the two homes is inside a building, and every one is passable land, or water in runs of at most SWIM_RUN 8, wherever the host has that chunk loaded (terrain in chunks the host has not loaded is trusted: same generator, same seed). v0.21: the SIM itself also refuses any water run > 8 on every peer (terrain_peek reads unloaded chunks from the generator + diffs without generating them), so a long swim cannot slip through unloaded terrain any more. What is left to trust: a route through an unloaded MOUNTAIN (impassable land) is accepted; there is no speed gain over the straight 8-neighbour line (swim steps are slower).
  - Host time: `land_ok` runs AFTER the letter's rate-limit credit is consumed, so a bad route still costs credit and
    the rate limit caps how often it runs. Worst case ~1.5 ms of host time for a hand-built 4096-step route (1483 us
    on a GitHub Linux runner); real planned routes take 0.1-0.35 ms. Accepted (coordinator 12-10, call A); MAX_STEPS
    stays 4096 because far colonies may need long routes.
- **Host gate (`Lockstep.letter_gate`, inside `_build_bundle`, before the command enters the turn bundle).** It runs
  on whatever process is the lockstep host: a player's PC, or the friends server (a dedicated headless relay running
  Session with `server = true`, pid -1, which is the lockstep host; tools/cloud_server_gate.sh). The host runs the
  same JSON it broadcasts, so a dropped or rebuilt command keeps every peer identical. Dropped, never forwarded:
  - malformed: keys other than `type, tick, to, text, res, n, route` (+ `by`); `route` missing, not a String, empty,
    over `LETTER_ROUTE` 4096 chars or any char outside '0'-'7'; `to` not a whole number in 0..4095; `text`
    not a String or over `LETTER_CHARS` 280 characters or `LETTER_BYTES` 1120 UTF-8 bytes; `res` not "" or a
    GIFTABLE id; `n` not whole or outside 0..20; `n > 0` with no `res`; empty text (after `Letters.clean`) with no
    gift (empty text WITH a gift passes). Kept letters are REBUILT from the known keys with the cleaned text (plain
    text only: `Letters.clean` strips control characters and BBCode brackets) and the route unchanged.
  - `letter_read`: `ids` must be an Array of at most `Letters.KEEP` 50 whole ids >= 0; rebuilt.
  - rate: a token bucket per pid counted in lockstep TURNS (deterministic, testable): burst `LETTER_BURST` 3, then
    one per `LETTER_EVERY` = `TURN_HZ * 10` turns (10 s). A letter over the limit is dropped and
    `letter_dropped(pid, "slow")` fires. The sim still refuses a 4th courier on the road (`Letters.MAX_OUT` 3), a
    colony with <= 1 colonist, an unknown recipient or the sender itself, and goods the sender lacks (sim lane).
  - land: after the credit is consumed, `CourierRoute.land_ok(sim.world, sim.players[pid].colony.home, route)` on
    the host's map; any non-empty reason ("length", "start", "char", "edge", "building", "terrain" = an impassable
    land tile such as a mountain, "water" = a water run longer than SWIM_RUN 8; v0.21) drops the letter
    and `letter_dropped(pid, "route")` fires. Host only (letter_gate runs only inside the host's `_build_bundle`);
    land_ok never generates chunks, so sim state and hashes are unchanged.
  - `pid < 0` (the host's own system slot) never sends letters: dropped silently.
- **Packet size (route3):** the text cap `LETTER_BYTES` 1120 covers text only; the route has its own cap
  `LETTER_ROUTE` 4096 (ASCII, so chars == bytes). A max letter (280 four-byte chars, a 4096-char route, a gift) is
  ~5.3 KB of JSON; the rate limit lets at most 3 per colony into one bundle, so 3 max letters ~16 KB and 6 colonies
  x 3 ~96 KB per turn: under `MAX_BUFFERED` (256 KiB, a send hold) and `WS_BUFFER` (1 MiB, the socket buffer = the
  real per-message limit). Bundles are sent whole (only snapshots use the 32 KiB chunks). tests/test_letters_net.gd
  measures it.
- **Session system lines** (replace `chat_line` / `chat_lines`): `signal sys_line(line: Dictionary)` and
  `var sys_lines: Array` (the last `SYS_KEEP` 100, oldest first). A line is
  `{kind, text, pid, color, ms}`: kind `join | leave | letter | gift | lost | stopped | slow | route`; pid = the other player
  (-1 none); color = that player's colour int (-1 none); ms = `Time.get_ticks_msec()` (or `ms_override` in tests).
  Lines are VIEW ONLY: never saved, never hashed, never in a command.
- **Letter lines** come from `sim.letters.news`, drained by `Session.tick()` right after `ls.advance` and then
  cleared; each peer words only the news about ITS OWN player (`my_pid`), so nobody sees other players' mail:
  - sender: `sent` -> "Your courier left for X's colony" (+ " with 20 logs"); `home` -> "Your courier is back from
    X's colony" (+ " with N <res> that didn't fit"), or "Your courier is back home." after a loss; `lost` /
    `stopped` -> "Your courier to X never arrived." (once per letter);
  - recipient: `arrived` -> "A letter from X arrived (L to read)" ("A gift from X arrived (L to read)" for a
    gift-only letter: only the text's emptiness is read, never the text), and with goods "X sent you 20 logs", or
    "X sent you 20 logs: K fit in storage, M went back", or "X sent you 20 logs: none fit in storage, so it all went
    back";
  - stopper: `stopped` news may carry `by` (the pid whose soldiers stopped it; SIM LANE OWES this key) ->
    "Your soldiers stopped a courier from X's colony.".
- **Wire messages** (PROTO 5; the old `chat` / `chat_no` are gone): host -> peers `{"t": "sys", kind: "join" |
  "leave", pid, name, color, why}` (join/leave lines; names cut to 40 chars and cleaned on receipt); host -> the
  sender's peer `{"t": "letter_no", why: "slow"}` -> "Slow down: one letter every 10 seconds." (at most one per pid
  per second, so a flood cannot flood the notes); `{"t": "letter_no", why: "route"}` -> "That road crosses water or
  a building." (each one already spent a letter credit, so the rate limit bounds them). v0.21: the wording is unchanged (net/session.gd
  `T_ROUTE` was out of this lane's scope); since couriers swim short water it now means a wall, a building, a
  mountain or more than 8 tiles of water in a row.
- **PROTO stays 5** for `route`: the key is optional on the wire and the old build never sends letters; a current
  host's gate drops any letter without a valid route.
- **Letters by vessel (v0.2.3, lanes v023-f + v023-wire, PROTO stays 5).** Two optional keys on `letter`:
  - `mode`: a whole number 0..3 (`DT.M_FOOT` 0, `M_BARGE` 1, `M_SHIP` 2, `M_PLANE` 3; absent = 0). Anything else drops
    the letter. With mode 0 (or no mode) the gate's rules and the cleaned dict are EXACTLY the foot rules above: no
    `mode` / `pts` key comes out, so a foot letter's bundle bytes, the sim stream and the letters XPLAT fixture are
    unchanged; a foot letter that carries `pts` is dropped.
  - `pts` (mode 1..3 only, optional): the client-planned water polyline `[[x, y], ...]` (sender's berth first,
    recipient's berth last; `WaterRoute.result`), 2..`Lockstep.LETTER_PTS` 1024 points (`== WaterRoute.MAX_PTS`: the
    transport refuses a longer route anyway), each point a pair of whole numbers; rebuilt as int pairs
    (`Commands.letter` turns Vector2i points into pairs so they survive JSON). A wrong shape (not an Array, 1 point,
    over 1024, a non-pair) drops the letter silently. Planes ignore it (they fly berth to berth, `AirRoute.route`).
  - `route` stays REQUIRED for mode 0 and is OPTIONAL for modes 1..3 (an empty `""`, Commands.letter's default, counts as absent and is not forwarded); when present it must pass the same shape check and
    the host's `CourierRoute.land_ok` (a bad one drops the letter with `letter_dropped(pid, "route")`). The UI always
    sends the foot route with a vessel letter: when the recipient has no port of the kind the sim sends it on foot
    ("X has no harbour, so the letter goes on foot."); with no route it is then refused ("No land route ...").
  - Gift cap by mode: `n` must be 0..`Letters.gift_cap(mode)` = 20 foot / 40 barge / 80 ship / 40 plane (planes carry
    light goods only; the sim checks that).
  - Everything else (ports at both ends, berths, the water route, light goods, fuel) is checked by the SIM on every
    peer (`Letters.apply_letter` + `Transport.apply_ship_letter`); a refusal is a sim event to the sender, never a
    drop, so all peers stay identical.
  - **Plane letters burn fuel (Owen, 12-13):** `Letters.plane_fuel(pts)` = 1 per `DT.FUEL_TILES` 40 tiles of the
    flight (rounded up, at least 1), taken ONCE from the sender's stock when the letter leaves (the return flight is
    free). Short of fuel: the letter is not sent and nothing is taken; the sender reads "Not enough fuel for the plane:
    needs N, have M.". The fuel is not counted in `transport.burned` (letters keep their own state).
  - Packet size: one 1024-point polyline is ~13 KB of JSON, so 6 colonies x 3 max vessel letters are ~0.35 MB per
    bundle: under `WS_BUFFER` (1 MiB).
  - News: a vessel letter's `arrived` news carries a ready-made `line` (`Letters.arrival_text`, "A ship from Owen
    arrived at the harbour"); the recipient's session shows that line + " (L to read)" instead of "A letter from X
    arrived"; the gift line is unchanged.
- **Save and hash:** the `letters` save key and `Sim.state_array` entry are optional and appear only after the first
  letter, so a world with no letters saves and hashes exactly as before (fixtures unchanged). Letters on the road
  keep walking while the recipient is offline and are delivered into their inbox (offline delivery).
- **Helper privacy:** `ui/helper/world_snapshot.gd` `mail()` reads ONLY `sim.letters.visible_to(me)` and
  `out_count(me)`: counts, and for the latest 5 letters who, which way, the state and any gift, NEVER the text. A
  letter between two other players never reaches the summary (tests/test_letters_net.gd). The helper's privacy line
  reads "never what letters say".
- Tests: `tests/test_letters_net.gd` (gate, rate limit, wording per role, sys lines over a real websocket, helper
  filter); the sim side in `tests/test_letters.gd`.

### Input delay (lane v021-mp-lag, 2026-12-12, PROTO 6, v0.2.1)

The delay between pressing a key and the command running is no longer a fixed 6 turns (200 ms): the host picks it from
measured round trips. Lockstep layer only: the sim, `Lockstep.state_hash`, the checkpoints and saves never see the
delay (a command runs at one stated turn on every machine, as before). `PROTO` 5 -> 6 (a PROTO 5 peer is refused with
the usual version message).

- **Send-through rule.** Bundle u means "send your inputs through turn u + delay". Every machine keeps `next_in` (its
  first input turn not sent yet) and, for bundle u, sends inputs `next_in .. u + delay` (its commands in the first,
  the rest empty), then `next_in = u + delay + 1`. A client does it when bundle u ARRIVES (`_pump_sends`, pace on), the
  host after running u. A raise sends the extra empty turns at once; a drop sends nothing until `u + delay` passes
  `next_in` again, so no turn is ever skipped or sent twice.
- **`"dl"` in a bundle** states a new delay; every machine switches at that bundle, before its send-through. The host
  restates it in the bundle after a join (`_dl_again`): the joiner starts there. A joiner's input is required from
  `u + 1 + delay` (u = the bundle that lists it in `"j"`).
- **The host's pick** (`_pick_delay`, before each bundle; adaptive only with pace, i.e. real games):
  - one sample per remote input = now - when the bundle asking for that turn left (`_sent_at`); the last 90 kept
    (`RT_KEEP`), the two worst dropped when there are more than 10 (one-off spikes);
  - need = ceil((that round trip + `DELAY_MARGIN_MS` 12 ms) * 30 / 1000) turns, the slowest player decides;
  - floor `DELAY_MIN` 2 turns (67 ms), ceiling `DELAY_MAX` 12 turns (400 ms: a worse link stalls rather than lag
    further); start and join `DELAY_JOIN` / `INPUT_DELAY` 6;
  - a raise is at once; a drop is ONE turn after the need stayed below the delay for `DELAY_DROP_HOLD` 90 turns (3 s);
    no drop while a player has fewer than 8 samples (`RT_MIN_SAMPLES`); a bundle with a join waiting is at least 6;
  - samples are skipped for 60 turns after a join (`RT_SKIP_JOIN`), 120 after a reload (`RT_SKIP_RS`) and while a
    world round trip stalled every machine (`RT_SKIP_TRIP`): those are not the link.
- **Fixed delay without pace** (tests, the recorded replay tools, headless tools): `delay` stays `INPUT_DELAY` 6
  unless a tool calls `host_set_delay(d)`. The committed xplat fixtures replay unchanged.
- **Late input** (the rule makes this impossible; kept as a guard): an input for a turn the host already ran is never
  dropped and history is never re-ordered: its commands go first in the next bundle the host builds, so every machine
  runs them at that same turn (`late_carried` counts them; it should stay 0). Two inputs for one turn are appended,
  never replaced.
- **Own-hero prediction (view only, `game/hero_predict.gd`).** The view draws MY hero ahead of the sim by stepping a
  copy with `Lockstep.my_pending()` (my commands sent but not run, plus the unsent outbox) over the input window,
  with the sim's own integer move math (gait, road, the colony `move_pct` weather slow, cold, pack, swim, collision) and the sim's map read-only.
  The lead over the sim's drawn hero is rate-limited per frame and any jump fades out (`CORR_TAU` 0.08 s; over 4
  tiles snaps). It never writes to the sim, the commands or the hash; other players' heroes, the camera and single
  player are unchanged. Accessors: `Lockstep.current()`, `my_pending()`, `horizon()`.
- Tests: `tests/test_mplag.gd` (changes up and down with equal hashes and every command run, join during changes, late
  carry, append, pending/horizon, the forecast lands where the sim does, the pick). Real-time proof:
  `tools/qa/cloud_mplag.sh` (latency probe over a ping proxy; `MODE=soak` for the varying-ping desync soak).

### Sun (lanes sun-l1 / sun-l2, merged in sun-a, 2026-12-21, PROTO 8)

Owen: "you can't skip the night". The world gets a real moving sun: every place has its own local time, set by its
longitude, and the lit band sweeps west around the planet once a day. The multiplayer sleep vote (v0.2.1, lane
v021-sleepvote) is retired with it; single player keeps Sleep. Running worlds keep the old shared clock until their
host turns the sun on (below). Names below are sun-l1's shipped API (handoffs/sun-l1.md "API"). sim/sun.gd is static,
integers only, no floats (a source scan in tests/test_sun.gd enforces it).

- **Planet clock (unchanged, hashed as today):** `sim.day`, `sim.day_time` (0..`DAY_TICKS`-1) and everything that keys
  off the planet day (citizens, econ, officials, contracts, market, household days, prices, seasons) stay planet-wide.
- **Local time (derived, never hashed, never saved):** `Sun.offset(x)` = `posmod(x, WORLD_W) * DAY_TICKS / WORLD_W`
  (exact integer; east is ahead; one tile = 0 or 1 tick, the wrap seam too); `Sun.local_time(planet_t, x)` =
  `posmod(planet_t + offset(x), DAY_TICKS)`; `Sun.is_night(lt)` = `lt >= NIGHT_START`; `Sun.dusk_call(lt)` =
  `lt >= NIGHT_START - DUSK_CALL`; `Sun.night_arc(planet_t)` = `Vector2i(n0, nlen)`, the night columns at planet_t
  (column x is night iff `posmod(x - n0, WORLD_W) < nlen`, the same answer as `is_night(local_time(...))`; one call per
  step, then a compare per thing). On the sim: `sim.local_time_at(x)` (= `day_time` when the sun is off),
  `sim.is_night_at(x)`, `sim.hero_is_night()` (the ACTING hero's tile x), `sim.is_night()` (night at the ACTING
  colony's home; with the sun off, the old shared test), `sim.shelter_call()` (the dusk call at the acting colony's
  home).
- **Local day (display only):** `Sun.local_day(day, day_time, x)` = `day + (day_time + offset(x)) / DAY_TICKS`, so a
  HUD "Day N" can agree with the local clock. A new sun world keeps `day` = 1, so an eastern home's local day reads 2
  on its first day.
- **What is "a place":** colony state (the shelter call `night_call`, `cold_now`, the stalker spawn gate) uses the
  colony home x; a hero uses its tile x; a creature or army unit its own x (`sim/army/combat.gd`: `env_sun`,
  `sun_sight(xs)`, `sun_hit(xs)`, exact per tile column). All of it is recomputed from `day_time` and positions every
  tick on every machine, so none of it adds hash or save state.
- **Switch state (hashed, saved, only once set):** `sim.sun_on`, `sim.sun_pending` (the host ran `/sun on`; flips at
  the next planet day boundary) and `sim.sun_since` (the tick the sun came on). While `sun_on or sun_pending`,
  `["sun", sun_on, sun_pending, sun_since]` is appended to `state_array()` and to the lockstep `w:clock` slice
  (net/lockstep.gd `slice_hash`), and the save's sim dict carries `"sun": [sun_on, sun_pending, sun_since]`. A world
  with the sun off hashes and saves exactly as before (fixtures unchanged).
- **Off (`sun_on == false`, every running world and, for now, every new world):** local time == planet time
  everywhere: the old clock, tick for tick. Turning it on for new worlds is one named constant, `Defs.SUN_NEW_WORLDS`
  (sim/defs.gd, false), copied into `static var Sim.sun_new_worlds` (tests and the bench flip that). A new sun world
  starts with `sun_on`, `sun_since` = 0 and the HOME's local clock at `START_DAY_TIME`
  (`day_time = posmod(START_DAY_TIME - offset(home.x), DAY_TICKS)`).
- **`/sun on`:** the host's console, through the WORLD `cheat` command (`Commands.cheat(tick, "sun", ["on"])`;
  section 3: host only in multiplayer, hashed and run on every machine at the same turn, the same path as `/time`).
  It calls `sim.sun_switch_on()`, which arms `sun_pending` and returns the chat line ("comes on at the next dawn" /
  "already on"); any other argument prints the usage line. At the next planet day boundary (`_tick_clock`) the sun
  comes on: `sun_on = true`, `sun_pending = false`, `sun_since = tick`, and `day_time = DAY_TICKS - offset(host home)`
  with `day -= 1` when that offset is > 0, so the HOST's local clock and local day run on with no jump (planet day N
  simply runs `offset` ticks longer). One-way: there is no `/sun off`. Players far from the host see their clock jump
  once, to their longitude's time.
- **First-night grace (Owen Q1):** every colony with pid > 0 (joiners; after `/sun on`, every non-host) gets, on its
  first local night since `max(joined, sun_since)`: colony cold held off for `COLD_GRACE x (SUN_GRACE_COLD_MULT - 1)`
  extra, hero cold grace x `SUN_GRACE_COLD_MULT` (`Defs.SUN_GRACE_COLD_MULT` = 2), and the stalkers' night age counted
  from the landing (`sim.sun_night_age(pid, x)`, -1 = day). It only bites while that colony is in local night.
- **Saves:** `SaveSystem.SAVE_VERSION` stays 7; `SUN_SAVE_VERSION` = 8 and `save_version_for(sim)` is 8 only when
  `sun_on or sun_pending`. A v8 save must carry `"sun"` (else refused). Pre-sun builds read 1..7, so they refuse a sun
  save; an old save loads with the sun off and plays the same ticks.
- **Sleep:** no skip in multiplayer: the night passes at 1x for everyone, on every machine (`game/sleep.gd` says
  "Sleep is single player only: in a shared world the night can't be skipped." and sends nothing). The
  `sleep_ready` command, `sim.turn_steps()` fast turns, `sim.sleeping` / `sleep_ready` / `sleep_note`,
  sim/sleep_vote.gd, `Lockstep` `SLEEP_TURNS_PER_FRAME`, the `["sleep", ...]` hash append, the `"sleep"` save key and
  the Tab list moon are gone; `Lockstep._run_bundle` steps `sim.speed` ticks a turn. Single player Sleep is
  unchanged: it runs ticks until `is_night()` is false, which with the sun on is dawn at the home city (the planet and
  the weather keep moving during the skip). A local `--mp-players` world without a session keeps the refusal
  (`Sleep.MP_BLOCKED`).
- **PROTO 8:** a PROTO 7 peer could still send `sleep_ready`, so it is refused at hello ("Version mismatch ...") even
  on the same game version. Proof: `tools/qa/mp_real.gd` (titlemp: a raw hello with `PROTO - 1` and this version) and
  `tools/cloud_server_gate.sh` (the dedicated server: the same raw hello must be refused, the a/b/c clients join on 8).
- **Own-hero prediction:** `game/hero_predict.gd` steps `sim.speed` ticks per turn and takes the weather slow from the
  colony's `move_pct` (the value the sim derives each tick), never from `sim.storm_t`, which stays 0 once weather is on.

### Weather (API frozen in wave A, built in wave B; still PROTO 8)

Weather becomes seeded drifting systems (rain, snow, fog, gale, heat/drought) that move with latitude wind belts, so
players see a storm coming. Until wave B lands, sim/weather.gd is a stub that returns "clear / no effect", and the
existing `storm_t` / `STORM_*` path stays as the flag-off path.
The stub's frozen names (sun-l1, static, `sim` first): `CLEAR RAIN SNOW FOG GALE HEAT`, `refresh(sim)`,
`cell_at(sim, tx, ty)`, `kind_at`, `level_at`, `move_pct_at`, `sight_pct_at`, `cold_at`, `shelter_at`, `eta`,
`wind_pct(sim, c)`; wave B (lane sun-l3) fills them in.

- **A pure function of (seed, tick):** for each `EPOCH` (7200 ticks) and each `GEN` cell (1024 x 1024 tiles) a hash of
  (world seed, epoch, cell) decides whether a system spawns there and its birth tick, origin, radius, life, level 1-3,
  kind and velocity. Its position at tick t is `origin*SUB + v*(t - born)` (x wrapped, y clamped). Nothing about a
  system is stored as state: every machine computes the same systems from the seed and the tick.
- **Derived env table (never hashed, never saved, rebuilt on load and join):** every 30 ticks `Weather.refresh(sim)`
  stamps the live systems into one byte per 256 x 256-tile cell (`kind | level << 3 | wind dir << 5`); the live
  system list is rebuilt only when the epoch changes, or on load/join. The sim reads weather only through
  `Weather.cell_at(tx, ty)`. A refresh at tick t equals a cold refresh at tick t (a test proves it).
- **Effects are per colony, from the cell at its home** (`move_pct`, `storm_now`, `cold_now`, lightning, sight), per
  hero / unit from its own cell; all integer. Difficulty: Peaceful = looks + slow only; Chill = rain/snow slow,
  lightning fires, drought -20 %; Hard = all of it. Numbers live in one balance file (sim/weather_defs.gd, wave B).
- **Hashed weather state, only a few per-colony counters:** `drought_days` and `rain_s`, hashed and saved only while
  weather is on. The debug override `/weather rain|snow|fog|storm|clear` keeps a short list of forced systems in
  `sim.wx_force`, hashed and saved only while non-empty (WORLD `cheat`, host only). Everything else is derived.
- **Late joiners need no snapshot:** a joiner already gets the seed, the tick, the counters and `wx_force` in the
  world save it loads; it rebuilds the system list and the env table from them and matches the host on the next
  refresh. No weather message, no weather field in the welcome.
- **Views:** the HUD chip ("Rain in 40 s, from the west" via `Weather.eta(tx, ty)`), the map overlay and the screen
  edge haze read the same pure function / table and never write to the sim.

### World name in the welcome (lane v021-names, 2026-12-12, PROTO stays 6, v0.2.1)

One world, one name: the host's saved meta `planet_name` (the title's Reroll pick or a typed name) is the name every
player sees. UI/meta only: it is not in the sim, the save, `Lockstep.state_hash`, any checkpoint or the xplat fixtures.

- **Host:** set `Session.world_name` before `start_host` (game/main.gd host_world: the world's meta name;
  game/server_main.gd: the served world's meta name). `welcome` gains `"world": <name>` whenever it is non-empty.
  An optional field: an older client ignores it, so PROTO stays 6.
- **Client on `welcome`:** `world_name` = the field run through `WorldStore.clean_text`, cut to 40 characters
  (`WORLD_NAME_MAX`); missing or not a string = "". `close()` clears a client's `world_name` (a host keeps its own).
- **Rule (`WorldStore.shown_planet(meta_name, seed)`):** the cleaned meta name wins; `Names.planet_name(seed)` only when
  it is empty (an old save, an older host). `world_title()` = `shown_planet(world_name, sim.seed)` ("" before a world).
- **Shown:** the guest's HUD planet and pause menu (main `_net_attached` enters the world with `world_title()`), the
  Tab list header (`world_title()`) and the joined world's Recent row (title `_net_world`). Tests:
  `tests/test_world_name.gd`.

### Silence and time-outs (lane v021-drop, 2026-12-12, PROTO stays 6, v0.2.1)

The host drops a connected player it hears nothing from, so a dead line never freezes the world. One rule,
`Session.peer_late(p, now)` (tests/test_mp_drop.gd):

- Silence counts from the last packet the host has READ. `_poll_host` reads every waiting packet before it judges, so
  what a player sent while the host itself was busy (its own join round trip, a long frame) is a word, not silence.
- `hello` and `proving`: `HELLO_TIMEOUT_MS` (10 s) from connecting, both together. `naming`: `NAMING_TIMEOUT_MS` (5 min; a person typing).
- **Loading a world: `LOAD_MS` (120 s)** from the later of its last word and the load's start, never the 10 s rule:
  - a joiner from its welcome on (waiting for its join turn, then the world arrives, loads and its view is built: it
    says nothing until then);
  - every player at a join's or a resync's round trip (every machine re-loads its own world at that turn, and the one
    resynced waits for the host's), from that player's `loading` until it says `loaded` or the host has its
    checkpoint `hash`, of the load's turn or later (`Session.load_done`; inputs are sent ahead, so they do not count).
- **`{"t": "loading", "u": turn}`** (client to host, lane join-wait, 2026-12-24, PROTO unchanged): the client has the turn
  or the world that makes it load, and starts on the slow part now. Sent once a load, before the slow part. Until it
  comes the player keeps the deadline it had: a line that was dead before somebody joined gets no new 120 s. The host
  takes it once, and only for a load it told that player of (`Session.loads`, `_load_told`). An older client never says
  it and keeps the 10 s rule at a round trip (a joiner's own first load does not need the word).
- **`{"t": "loaded", "u": turn}`** (client to host, lane join-hitch, 2026-12-23, PROTO unchanged): the world of turn `u`
  stands and its view is built; sent at the client's next frame. A line that dies right after a join is waited for
  30 s (next point), not up to 120 s because no checkpoint came. It may come before the host is done itself: the 30 s
  start when it comes, not when the host is done. Each load the host told of takes one answer (`_load_answered`); one
  that nobody told of, or for a turn the host has not reached, is ignored. An older host ignores the message;
  an older client is cleared by its `hash`.
- **Just loaded: `SETTLE_KICK_MS` (30 s)** (lane v031-settle, 2026-12-24, PROTO unchanged, host side only). When a load
  ends (by `loaded` or by a `hash`, also a `loaded` that came before the host was done), the host notes the time
  (`settle_ms`); the next load clears it. While a player's last word came within `SETTLE_FOR_MS` (30 s) of that time
  (`Session.settling`), it may be silent for 30 s instead of 10, and hold the world up for 30 s instead of 15. The
  second is there once: what it holds up in that time is added up over the turns (`settle_held`), and past 30 s the
  ordinary 15 s are back.
  Reason: `loaded` goes out after ONE frame, and a slow PC can stand still again right after it. In two release checks
  such a frame took 11.1 s and 13.4 s, and with the 10 s rule a friend was thrown out just after joining, or because
  somebody else joined. The others read "Waiting for <name>..." all that time.
- **Holding the world up** (`Session.input_late`, tests/test_net_alive.gd): a player the world has waited for at one turn
  for `NO_INPUT_MS` (15 s) is out, even if it still sends pings. While it loads the limit is `LOAD_MS`, just loaded
  30 s. What it held up while loading does not count once the load is over.
- The same key joins again while its first window is still in: the first connection closes with 4001 and
  "You joined this world from another window or computer, so it closed here." (`T_ELSEWHERE`).
- Otherwise (in the world, its last load longer ago): `KICK_AFTER_MS` (10 s; 20 s before Owen 12-16).
- A refused player (`closing`) keeps its connection `KICK_AFTER_MS` to take the close.
- **A time-out is never silent.** The host removes the player (its colony stays, offline; it can join again), shows
  "<name> timed out (nothing heard from their game for N s). They can join again." (`T_TIMED_OUT_HOST`), the others
  get the usual "<name> lost connection" line, and the guest is refused with
  "Timed out: the host heard nothing from your game for N seconds. Join again to carry on." (`T_TIMED_OUT_GUEST`, a
  `refuse` message plus a 4001 close carrying it, so `close_why` shows it even if the close overtakes the message).
- A closed socket (the game quit or crashed) is "left" at once, as before.
- **The client has a silence timer of its own** (`Session._watch_host`, lane srv-fin, 2026-12-22; tests/test_mp_quiet.gd).
  A host in a world is never quiet on purpose: it sends a bundle every turn, paused or not, and a `ping` every 2 s.
  Nothing at all for `QUIET_NOTE_MS` (4 s): the line at the top says "Waiting for the server..." ("the host" in a
  friend's game), whoever the host was waiting for when it last spoke. `QUIET_END_MS` (20 s): the client closes the
  connection and ends with the usual "Lost connection to the server. It may have closed, or the network dropped."
  20 s and not 10: a host playing in his own game may freeze for seconds while it saves. Not counted before the
  client is in the world (joining, naming, downloading) nor while it waits for the host's world (out of step); after
  a round trip's re-load the host gets `LOAD_MS` until its next word. A long frame of the client's own counts 250 ms.
- **The round trip itself must not stall the game.** Re-attaching the view to the round trip's new World never waits
  on the main thread for background work: `ChunkRenderer.setup` marks a still-running chunk-gen task stale (dropped
  when it finishes) instead of waiting for it. That low-priority task could sit behind a just-joined game's warm-up
  tasks (biome bake, army/civ art) and froze a guest 17-45 s on a busy PC (tests/test_mp_drop.gd
  `scene_test_mp_drop_world_swap_never_waits`). View only: the chunk bytes are a cache, the sim never sees the change.

### Bridges (lane v022-bridges, 2026-12-13, PROTO stays 6, v0.2.2)

Owen's v0.2.2 transport rules: three bridge kinds (wooden footbridge, stone, steel road bridge), public works ordered
by the government, upgraded in place, with health, so they are choke points. Host-authoritative like every building:
the host's sim decides; views only draw what the sim holds.

- **Commands (PLAYER scope, `by` = sender):**
  - `Commands.bridge(tick, x, y, x2, y2, kind)` -> `{"type": "bridge", "tick", "x", "y", "x2", "y2", "kind"}`: a
    drag from (x, y) to (x2, y2); the sim takes the water stretch between the two banks (`Bridges.span`) and starts a
    site of `kind` (`bridge_wood` / `bridge_stone` / `bridge_steel`) in the sender's colony, or refuses with an event
    "Can't build a bridge: <reason>" (`Bridges.error`, the same words the bridge tool's label shows).
  - `Commands.bridge_upgrade(tick, id, to := "")` -> `{"type": "bridge_upgrade", "tick", "id", "to"}`: the sender's
    finished bridge `id` becomes a site of `to` ("" = the next kind up); the old deck stays open until it is done.
    Refusal: "Can't upgrade that bridge: <reason>" (`Bridges.upgrade_error`). Cancel = the usual `cancel` command.
- **Ids are structural:** `id` resolves inside the sender's own colony only (an id of another colony is "no such
  bridge").
- **State:** a bridge is an ordinary building (saved, hashed) with `ax` (0 east-west, 1 north-south), `cost`, `bt`
  and, while upgrading, `was`. A finished deck is GRAVEL terrain (the existing terrain diff carries it) plus the
  derived `world.decks` (tile key -> level 1-3, rebuilt on load, never saved, never on the wire). `World.is_deck(x, y)`
  is the public predicate. A destroyed deck goes back to WATER at once in every peer's sim (same step, lockstep).
- **No new message types**, no welcome or snapshot fields: worlds without bridges hash and save exactly as before.

### Building levels (v0.2.4, no new message types)

Raising a public building one level (Workshop to Factory and so on, `sim/levels.gd`). Two ordinary commands: the host
stamps and orders them like every other, and every peer's sim decides the same way.

- **Commands (PLAYER scope, `by` = sender):**
  - `Commands.upgrade(tick, id, to)` -> `{"type": "upgrade", "tick", "id", "to", "by"}`: the sender's own finished
    building `id` starts its next level; `to` is its level now + 1, so a command sent twice can't raise it twice. The
    government pays (the public stores): families start their own upgrades inside the sim, never by command.
    Refusal: an event "Can't upgrade that: <reason>." (`Levels.can_upgrade`, the same words the building panel shows).
  - `Commands.upgrade_cancel(tick, id)` -> `{"type": "upgrade_cancel", "tick", "id", "by"}`: stops that upgrade and
    gives back the goods already brought; what the stores can't hold is lost, and the event says so. A lot that grew
    for it shrinks back. Refusal: "Can't cancel that upgrade: <reason>." (a family is paying for it, for one).
- **Ids are structural:** `id` resolves inside the sender's own colony only (an id of another colony is "no such
  building").
- **State:** the building keeps its id and stays one building (saved, hashed). While it upgrades it also carries `up`
  (the level it is going to), `up_dl` and `up_inc` (goods brought and on the way), `up_prog` (work done), `up_by` (who
  pays, 0 = the government) and `up_from` (the old lot, only when the lot grew). They go when it is done or cancelled.
- **No new message types**, no welcome or snapshot fields.

### A landing that fails (lane fix13-joinfail, 2026-12-15, PROTO stays 6)

- **When:** a joiner's colony is queued in `sim.joining` (JOINSPREAD); only the head searches, one `Player.spread_step`
  per sim step. If its search ends with no site, the colony is dropped. Before this lane the queue stalled for good:
  every joiner behind it, and every later joiner, waited on "Finding a place to land..." forever.
- **Sim (every machine, same step):** `_join_step` pops the failed head, records its pid in `sim.join_failed`
  (transient: not saved, not hashed) and renumbers the queue behind it to `players.size() + i` with a fresh
  `Player.spread_new` search each. A search that fails inside the `player_join` command itself is not dropped there:
  it is marked `"fail"` (saved in the `joining` save entry, hashed in `_joining_state` only when set) and dropped at the
  next `step()`, so a failure always happens after every SYS command of that turn and the host numbers the next join
  against the moved queue. Event line: "A colony on its way found no place to land."
- **Lockstep (every machine, after each turn's steps and roster entries, before the round trip):**
  `sim.take_join_failed()`; for each failed pid `f`: the roster slot with pid `f` gets pid -1 (its commands are
  skipped), every roster pid > `f` moves down one. The host also moves `_next_pid`, waiting `_joins` and waiting SYS
  `player_join` / `player_online` / `player_offline` pids above `f` down one, and drops the waiting ones that name `f`
  itself (an offline or rejoin of `f` sent before its search failed; `f` now names the colony behind it). Then signal
  `landing_failed(pid, slot)`.
  No new command or message: every machine runs the same sim, so every roster moves the same way.
  `host_remove_player` sends no `player_offline` for a pid -1 slot.
- **Session:** the host moves `mp.json` (`players` key -> pid, `claims`, `links`), `_new_seats` and every peer's pid
  the same way (the failed key forgets its colony: a rejoin is a new colony), removes the failed peer's slot and
  refuses it with `T_NO_LAND` = "No place to land: this world has no free spot for a new colony." A client whose slot
  failed ends with the same line (whichever of the refuse and its own sim comes first); every other client takes
  `my_pid` from the roster (also right after `start_client`, since a welcome's pid can move before the world arrives).
- **Proof:** `tests/test_join_fail_fix13.gd` (fails on fc91c099).

### Navy commands (lane navy-n5, 2026-12-16, PROTO 7)

- **`PROTO` 6 -> 7.** Four PLAYER command types are appended (`Commands.SCOPE`, `CommandsArmy.TYPES` /
  `NAVY_TYPES`; nothing reordered). A PROTO 6 peer is refused at `hello` with the usual version message, so no
  machine that cannot run them ever joins a world that may send them. Unknown types from any peer stay as before:
  `Lockstep` drops a player's unknown or SYS type before the bundle (never relayed), and `Sim._apply` ignores an
  unknown type on every machine (`scope_of` = "", a warning), so a stray type can never desync.
- **Rows** (tiles; ints may arrive as JSON floats, every field goes through `int()`; `pts` = `[[x, y], ...]`, 2..1024
  points, x wraps round the world, y on the map). All four carry one squad `sq`; for `by >= 0`, `Sim._apply` keeps
  the command only when `sq` is the sender's own (as `squad_set`). `Army.apply_command` runs them; a refusal is the
  usual "Can't order that: <reason>." event to the sender.

| type | fields | effect |
|---|---|---|
| `ship_order` | `sq, pts` | the squad's ships sail the waypoints (`Army.sail`: `WaterRoute.validate`, ship rule, `SHIP_RANGE` 3000). A leg over land or a bridge deck is refused ("a leg crosses land or a bridge deck"). |
| `unload_at` | `sq, x, y, pts?` | the squad's landing craft run onto dry beach tile (x, y) at the route's end and their troops step ashore (N2's unload); other ships stop at the last waypoint. `pts` empty = one straight leg from the first landing craft to the beach's open-water side nearest it. No landing craft = "only a landing craft unloads". |
| `return_to_base` | `sq, pts?` | the squad's ships sail to the nearest own finished dock or harbour (`Army.navy_base`: berth nearest the first ship, ties the lower port id; home or outpost claim) and end on its launch water; `pts`, when given, must end there. In port (leader within 10 tiles of an own dock / harbour berth) the squad counts as home for supply, so `Supply.top_up_units` refuels it. |
| `air_order` | `sq, op, x, y` | **reserved** for planes (lane N3). Every machine refuses it ("air orders come later") until N3 gives it a body; the id is fixed now so N3 needs no further PROTO bump for the type itself. |

- **Recruiting ships** uses the existing `recruit` command (no new type): `barracks` = a finished own dock or harbour
  (home or outpost claim), class `patrol_boat` / `landing_craft` (dock or harbour) or `destroyer` (harbour). Plane
  classes are refused ("Air force comes later") behind `Barracks.AIR_RECRUIT`.
- **Save / hash:** no new saved state (routes are N2's `army.ships`, already saved when non-empty); `SAVE_VERSION`
  stays 7. A world with no ships hashes and saves exactly as before.
- **Proof:** `tests/test_navy_cmds.gd`; the two-peer net-path check `tools/cloud_navy_cmd_xplat.sh` (Linux and Windows).

#### navy-n14 additions (2026-12-17, still PROTO 7: the navy set is unreleased, main is on 6)

- **`ship_board`** (`sq`; PLAYER; appended last to `CommandsArmy.TYPES` / `NAVY_TYPES`; in `Sim.NAVY_SQ`, so for
  `by >= 0` only the sender's own squad is kept). The squad's landing craft (ascending id) take aboard the sender's
  own squads standing within `Ships.BOARD_R` (2) tiles of one of them: whole squads only (every live member idle or
  moving), ascending squad id, while each fits the craft's free places (`carry` 12 minus `Army.held_places`). Places
  (`Army.places`): foot soldier 1, armored car / APC 4, light tank 6 (army_defs `"board"`); heavy tank, SP gun,
  ships and planes never board. Refusals: "no such squad", "only a landing craft takes troops aboard", "no idle
  troops of yours within 2 tiles of the landing craft (...)", "the landing craft is full (H of C places taken)".
  `unload_at` lands vehicle riders as it lands foot ones. The name `board` was taken by the v0.2.3 transport
  command. The map's Load troops button sends it and shows "Aboard: N of M" (places).
- **`army_spawn` of a plane kind** (dev/test, WORLD): the planes park on the berth of the nearest own finished
  airport (Manhattan distance from (x, y), x wraps; ties the lower port id) with `n` free berths, based there as a
  recruit (`Air.park`: `base`, not airborne). Refused, nothing spawned, when the faction is not a player's ("planes
  spawn only for a player's faction") or no own airport has `n` free berths ("no own airport with n free berths
  (...)"). Land kinds spawn as before.
- **Save / hash:** no new saved state; a world that never sends these hashes as before.
- **Proof:** `tests/test_navy_n14.gd`.

### Pacts (lane pacts, 2026-12-21, PROTO 9)

- **`PROTO` 8 -> 9.** One PLAYER command type is added (`Commands.SCOPE`): `pact {to, op, kind}`. A PROTO 8 peer is
  refused at `hello` as usual, so no machine that cannot run it joins a world that may send it.
- **Sender:** the session stamps `by` from the slot, so nobody can offer, accept or break for someone else. `to` is the
  other player's pid; `kind` is "peace" or "ally". A refusal is a "Can't do that: <reason>." event to the sender only.

| op | effect |
|---|---|
| `offer` | stands for 1 in-game day (`Rel.PACT_OFFER_TICKS`), one per direction; the other kind replaces it. If the other side already offered the same kind, this is an accept. |
| `accept` | takes the other side's standing offer of that kind. Peace or alliance from this tick; it ends a notice that is running. |
| `decline` | removes the other side's offer. |
| `withdraw` | takes back the sender's own open offer of that kind. Without one it is refused (the sender alone is told) and changes nothing, so it can never touch a pact accepted a moment earlier. |
| `break` | needs a pact of that kind: 1 in-game day of notice (`Rel.PACT_NOTICE_TICKS`), the pact holds until it ends, a second break changes nothing. |

- **Meaning:** `Relations.pact_of(a, b)` 0 none, 1 peace, 2 ally. Not 0 = `pair_war` is false, so the one hostility table
  (`army.HOS` / `HOSM`), `can_damage` and `can_rob` all say no. Ally also opens unlocked gates to the partner's soldiers
  (`Walls.friend_mask`); in peace they stay shut (`Walls.shut_mask`). No shared vision, no joining of wars.
- **On accept** both sides' squads with an attack order on the partner stand down in the same tick. An attack order on a
  partner (`attack`, `engage`, `fire_area`, `air_order strike`) is refused: "You have a peace with Sam. Break it first."
- **Slots:** `colony_founded`, `remove_colony` and elimination clear every pact and offer of that pid, unless he has a
  town on another planet.
- **Other planets:** a pact is between two players, so it holds on every planet. Home's table is the only one: the order
  runs at home wherever they stand (`Universe.HOME_ONLY`), on home's clock, and says its one line there. The relations
  of every other planet hold home's Sim (`Relations.lead`) and ask it, so nothing is carried, saved or hashed there. A
  player whose only town is on another planet may deal (`has_town`), and so may two of whom one has soldiers down against the other (`came`); with no town left
  anywhere and nobody down his pacts end. A planet
  that falls asleep keeps the pairs who only have peace through a pact (nap key `pact`, hashed): when the pact is over it
  wakes for their war like for any other.
- **Older saves with a table on each planet:** `Relations.take_over` once on loading: a pact on any planet counts, the
  strongest wins (one nobody broke, then an alliance, then the later end), offers made there are dropped.
- **Save / hash:** key `relations.pacts`, own words in `canonical()`, both only while a pact or offer stands. A world
  without one saves and hashes exactly as before; older saves load with none. `SAVE_VERSION` stays 7.
- **Proof:** `tests/test_pacts.gd`, `tests/test_pacts_ui.gd`; `tools/cloud_pacts_xplat.sh` (Linux and Windows).

### Deals (lane civs-b1, 2026-12-21, PROTO 10)

- **`PROTO` 9 -> 10.** One PLAYER command type is added: `deal {op, ...}` (builders `Commands.deal_*`, sim `sim/deals.gd`).
- **Sender:** the session stamps `by`. A side's goods only ever leave because that side offered or accepted. Every
  refusal is one event to the sender and changes nothing; the first command in the bundle's order wins a race.

| op | fields | effect |
|---|---|---|
| `offer` | `to, give, gn, want, wn, gmap, wmap, route, mode, pts` | a letter carries the offer; goods are not held. At most 3 open per sender (`Deals.MAX_OPEN`). |
| `accept` | `id, route, mode, pts` (the accepter's own courier; empty when it gives no goods) | both sides are checked in full at this tick, then both goods leave both stores in the same tick, one courier each, and the maps are copied. |
| `decline` | `id` | closes a waiting offer. |
| `withdraw` | `id` | the sender takes back an open offer. |
| `counter` | `id` + the offer's fields without `to` | declines and sends a new offer the other way; `prev` / `next` link them. Refused as a whole when the new offer can't go. |

- **Waiting:** 3 in-game days (`Deals.WAIT`) from the tick the offer arrives, then it lapses. The receiver cannot see or
  answer an offer before it arrives.
- **Goods:** `Commands.GIFTABLE`, the cap of the way they travel by (letters' rules). Lost on the road = lost, no refund;
  the party's `goods` says "lost" to both sides. War or the end of a pact changes nothing on the road.
- **Maps:** `gmap` / `wmap` = one copy, at the tick of the accept, of every cell the giver has explored, as the giver last
  saw it (`Explore.copy_chunks`, at most `Deals.COPY_CHUNKS` 1000 chunks a tick: a larger map arrives over the next
  ticks, the rest is saved and hashed as `copies`; the deal's state does not wait for it). No live vision, no units, no hidden traps.
- **Restart:** `on_restart` ends that player's open offers ("void").
- **Host gate** (`Lockstep.deal_gate`): `Deals.read` rebuilds the command from its known keys only. `offer`, `counter` and
  `accept` spend a letter credit (the same bucket as letters) and pass the land check; the host drops them when the other
  player is banned (`letter_no` "banned"). The sim never knows bans.
- **Save / hash:** keys `deals` and, on a deal's letters only, `deal`; hashed only once a deal exists. A world without one
  saves and hashes exactly as before. `SAVE_VERSION` stays 7.
- **Proof:** `tests/test_deals.gd`; `tools/cloud_deals_xplat.sh` (Linux and Windows).

### Civ diplomacy (civs-c1, PROTO 12, `sim/civs/diplo.gd`)

PLAYER command `diplo {op, ...}`: a player's agreements with the planet's own civilizations. No courier and no route.

| op | fields | effect |
|---|---|---|
| `offer` | `civ, terms, days, renew` | one open paper per (civ, player). The civ answers `Diplo.ANSWER_TICKS` later: signs, declines or counters. |
| `counter` | `id, terms, days, renew` | the player's changed terms for a civ's open paper; `prev` / `next` link the thread. |
| `accept` | `id` | signs a civ's open paper. |
| `decline` | `id` | closes an open paper; on a signed one with `renew` it only stops the renewal. |
| `break` | `id, term` (-1 = all) | ends the term; costs `Diplo.break_cost` standing. |

- **Terms:** `{k, s, n, res}`, at most 6; see the header of `diplo.gd`. `s` 0 = the player gives it, 1 = the civ.
- **Per player:** standing, grudge and papers belong to one (civ, player). A civ the player has not met refuses by "You have
  not met them yet." and is never named.
- **Trade:** `Diplo.barred` and `Diplo.price_pct` are read by `trade.plan` and the swap. Caravans on the road finish.
- **War:** a bit in `Diplo.wars` that `Sim._rel_sync` lays over the army tables. Players and civs are at peace by default
  (`ArmyDefs.hostile`).
- **Host gate** (`Lockstep.diplo_gate`): `Diplo.read` rebuilds the command; `offer` and `counter` spend a letter credit.
- **Save / hash:** key `diplo`, only once a player used it. Everything derived (`next_due`, `wars`, `CivLife.bans`) is rebuilt
  on load.
- **Proof:** `tests/test_civ_diplo.gd`; `tools/cloud_diplo_xplat.sh` (Linux and Windows).

### Planets and ships (lane space-wire, 2026-12-22, PROTO 21; the orders of orbit PROTO 23; both with the rules of 24 = PROTO 25, `sim/space/universe.gd`)

- **One game, many planets.** `Lockstep` drives a `Universe`: `sim` is its home planet, `uni.bodies` the planets awake. One
  turn steps every planet awake and the ship clock (`Universe.step`), all at home's speed. A pause stops everything.
- **Command:** a command may carry `body`, a planet id. None = home; an unknown planet, a fraction, a text or a list = the
  command is dropped. Pause, speed, joins, leaves, names, difficulty and the war setting reach every planet, awake or asleep.
- **New PLAYER commands:** `space_load`, `space_unload`, `space_launch`, `space_land`, `space_name` (builders in
  `sim/commands.gd`). Numbers must be whole; every refusal is one event to the sender and changes nothing. `space_unload` {pad,
  want: {goods: [[res, n], ...]}} takes off only these goods; without `want` it takes off everything.
- **A full town** (over `POP_MAX`): the hero lands alone, everybody and everything else stays in the ship, which waits and lands by
  itself once there is room. `space_launch` with `pad` = minus the id of a ship that waits over a planet sends it on; send it
  with no `body`. It always has the fuel for that.
- **Orders from afar** (`sim/space/order_table.gd`): a town's orders work on every planet where the sender has a town. Orders
  to a hero's body work only on the planet he stands on.
- **A town whose owner is elsewhere in the game** (`Sim.online`: present here, or away and online) is played like any other:
  civs march on it with the usual warning, bandits raid it, its herds and night animals come. Offline it is sheltered.
  A town founded for a player who is out of the game starts sheltered (`Relations.shelter`) until he is back. Its protection
  counts from the tick it was founded, on that planet's clock: `founded` in the player's row, saved only for such a town.
- **Hard:** a player is defeated only when no town of his is left on any planet (`Sim.kept`, filled before every step). Knocked out
  where his town is dead, he gets up after the usual wait in his town on another planet, home first (`Universe._bring_back`).
- **The way home:** a ship that lands away from home keeps the fuel for one flight (`fuel` in its row), in the open and on a pad.
  A ship that landed away keeps it when its pad is lost and stands in the open. Fuel its crew had pumped in goes back to storage
  when it leaves on its own fuel; what finds no room stays on the pad.
- **Where a player is:** `uni.where(pid)` = a planet id, or minus a ship's id. A leave keeps it; a join puts him back there.
  `player_online` for another planet carries `hero: false`.
- **Sleep** (`sim/space/rest.gd`): decided at the end of a tick from hashed state only. A sleeping planet is a text, its hash
  and its books. An order to one waits (`naps[id].held`, at most 64) and wakes it 30 ticks later. Reading ahead runs on a
  worker; no step looks at how far it is, the turn that needs the planet waits for it.
- **A war keeps a planet awake** while a player with a town in it is online: a civ's warning, a war he declared, a war that is on,
  a war between players (`Relations.at_odds`: a shield of the moment does not count), his soldiers on the march. Only inside the caps (1 away town each, 4 planets in all): when somebody
  needs the room it sleeps, its own clock stands still and the war waits as it was. `naps[id].war` = the players at war there;
  the planet wakes for them once there is room and one of them is online.
- **Host gate:** letters, deals and diplo are checked against the planet they are for. The host has no map of a sleeping
  planet, so every machine checks the road when it wakes. A yes or a counter to a deal from a town asleep is refused with "That
  town is resting. Wake it before you answer the deal.": nobody can say there whose deal it is (he may be banned). A no goes through.
- **Orders of one who left** (`Universe.left`): a ship order that waited for a sleeping planet does nothing when its player is out of the
  game. He gets one line 90 ticks after he is back, behind the reload of a join. `space.left`, saved and hashed only while there is one.
- **Lines** (`Sim.events`, in no save and no hash): the answer to an order goes to the planet the order names, to land and name (they
  name none) where the sender's hero is. Which planet a player looks at only his own machine knows, so his screens read every planet
  awake (`game/planet_view.gd`, `other_news`), in turn, with the planet's name in front when he looks elsewhere.
- **Join and resync:** the snapshot is the whole save: planets, ships, sleeping planets with the orders that wait. A planet that
  wakes at the end of a tick hands its ship orders over for the next one: `space.orders`, saved only while there are some and
  hashed by content (`w:space`).
- **Hash:** `uni.space_hash()` and every planet's; a mismatch names the planet and the part (`b<id>/<part>` for a planet away, `w:space`).
- **Save:** `sim.space`, only once a rocket was loaded or a planet away exists; then save version 10, which older games refuse. A world
  without it saves and hashes exactly as before. A player without a name whose hero is not on a planet has `absent` in that planet's save.
- **Proof:** `tests/test_space_wire.gd`, `test_space_flights.gd`, `test_space_rest.gd`, `test_space_net.gd`, `test_space_town.gd`,
  `test_space_apart.gd`; `tools/space_findings.py` puts each old mistake back and wants its test to fail.
- **Orbit** (PROTO 23, `sim/space/orbit.gd`, `sim/space/drops.gd`): `space_rocket` may carry `kind` (0 = a transport, 1 = a space
  fighter, 2 = a platform; none = a transport). The orders for ships that are up: `orbit_go` {ship, or pad for one still on the
  ground; to}, `orbit_task` {ships, task, foe, aim}, `orbit_drop` and `orbit_fire` {ship, x, y}, `orbit_lift` {ship, x, y: where they came down}. They
  work from any planet, as every order of a town. A ship that is up gives its own planet; only `orbit_go` with a pad takes `body`.
- **Saved and hashed for orbit**, each only while there is some: `orbit` in `space`, `drops` in a planet (soldiers down from a ship),
  `came` in its relations. Save version 11 = a ship in orbit, a fighter or a platform (built or being built), or soldiers down;
  games without orbit refuse it.
- **Proof of orbit:** `tests/test_orbit.gd`, `test_orbit_drops.gd`, `test_orbit_ground.gd`, `test_orbit_craft.gd`, `test_orbit_away.gd`, `test_orbit_play.gd` (Linux and Windows);
  `tools/qa/red_orbit_drops.py` takes one rule out at a time and wants a test to fail.
