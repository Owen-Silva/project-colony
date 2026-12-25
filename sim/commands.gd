extends RefCounted
## Command constructors. A command is a plain Dictionary (JSON/network friendly):
##   { "type": String, "tick": int, ...payload }
## Types: move, pause, speed, place, cancel, workers, gather, difficulty, attack,
## deconstruct, pack_deposit, pack_withdraw, cheat (stage 2).
## "tick" is the sim tick the command takes effect on. The input layer stamps it with the
## sim's current tick; a future network layer would stamp current + input delay. The sim
## applies each command at the start of that tick, so results never depend on frame timing.

## gait: "walk", "sprint" (150 %) or "sneak" (40 %).
static func move(tick: int, dx: int, dy: int, gait: String = "walk") -> Dictionary:
	return {"type": "move", "tick": tick, "dx": dx, "dy": dy, "gait": gait}

static func set_paused(tick: int, on: bool) -> Dictionary:
	return {"type": "pause", "tick": tick, "on": on}

static func set_speed(tick: int, value: int) -> Dictionary:
	return {"type": "speed", "tick": tick, "value": value}

## Place a building with its top-left tile at (x, y). Ignored if the spot is invalid on that tick.
## v0.2.4 LV-A (building-levels 3.2, 3.9): lv >= 0 places that level directly (costs Levels.cost(kind, lv)); the "lv"
## key is added only then, so every older command, replay and hash is unchanged (absent = the kind's base level).
static func place(tick: int, kind: String, x: int, y: int, lv: int = -1) -> Dictionary:
	var c := {"type": "place", "tick": tick, "kind": kind, "x": x, "y": y}
	if lv >= 0:
		c["lv"] = lv
	return c

## v0.2.4 LV-A (building-levels 3.2): raise building `id` one level (`to` = its level + 1). `by` pays and must equal the
## building's owner: 0 = the government (Owen's UI always sends 0), a household id = that household. Sim._apply
## (LV-B) forces by = 0 (online "by" is the sender's pid): a command upgrade is always the government's.
static func upgrade(tick: int, id: int, to: int, by: int = 0) -> Dictionary:
	return {"type": "upgrade", "tick": tick, "id": id, "to": to, "by": by}

## v0.2.4 LV-A (building-levels 3.6): stop an upgrade; delivered goods go back to the payer.
static func upgrade_cancel(tick: int, id: int, by: int = 0) -> Dictionary:
	return {"type": "upgrade_cancel", "tick": tick, "id": id, "by": by}

## SPACE pad (sim/space/pad.gd): order a ship of `kind` (Ships.Kind) on launch pad `pad`, or stop the one being built
## (on = false). A transport's order has no "kind": it stays as it always was.
static func space_rocket(tick: int, pad: int, on: bool, by: int = 0, kind: int = 0) -> Dictionary:
	var cmd := {"type": "space_rocket", "tick": tick, "pad": pad, "on": on, "by": by}
	if kind != 0:
		cmd["kind"] = kind
	return cmd

## Cancel a construction site (refunds everything delivered or on its way).
static func cancel(tick: int, id: int) -> Dictionary:
	return {"type": "cancel", "tick": tick, "id": id}

## Set how many workers a finished building has (clamped to its cap and to idle colonists).
static func set_workers(tick: int, id: int, n: int) -> Dictionary:
	return {"type": "workers", "tick": tick, "id": id, "n": n}

## Hero gathers the tile at (x, y) by hand; x = -1 stops.
## Lane v021-qol2: dig = dig a stump out there (the player pressed on a bare stump); the key is only sent when set.
static func gather(tick: int, x: int, y: int, dig: bool = false) -> Dictionary:
	var d := {"type": "gather", "tick": tick, "x": x, "y": y}
	if dig:
		d["dig"] = 1
	return d

static func set_difficulty(tick: int, value: int) -> Dictionary:
	return {"type": "difficulty", "tick": tick, "value": value}

## Hero melee: while on, the hero swings whenever ready at the creature `id` if it is in reach,
## else the nearest creature in reach (id 0 = nearest). Held like the move intent.
static func attack(tick: int, on: bool, id: int = 0) -> Dictionary:
	return {"type": "attack", "tick": tick, "on": on, "id": id}

# --- Stage 2 (contract with the controls UI: exact shapes) -------------------------------------

## Remove a finished building (or cancel a site); its build cost comes back into storage
## (what fits). The supply crate can't be removed. The UI's hold-to-break sends this once.
static func deconstruct(tick: int, id: int) -> Dictionary:
	return {"type": "deconstruct", "tick": tick, "id": id}

## Hero pack -> storage. res "" = everything in the pack; n -1 = all of that resource.
## res is a resource id ("cut_stone"; Defs.RES_IDS). The hero must be within HERO_USE_REACH of
## storage building `storage_id` (crate, storage, warehouse); capped by free storage space.
static func pack_deposit(tick: int, storage_id: int, res: String = "", n: int = -1) -> Dictionary:
	return {"type": "pack_deposit", "tick": tick, "storage_id": storage_id, "res": res, "n": n}

## Storage -> hero pack. n -1 = as much as fits. Capped by the pack limit and unreserved stock.
static func pack_withdraw(tick: int, storage_id: int, res: String, n: int) -> Dictionary:
	return {"type": "pack_withdraw", "tick": tick, "storage_id": storage_id, "res": res, "n": n}

## Console cheats (deterministic, replayable). name / args:
##   time_set ["day"|"noon"|"night"|"midnight"|ticks]   weather ["clear"|"storm", seconds?]
##   give [res, n] (into storage, what fits; n < 0 removes)   tp [x, y] (tiles)
##   spawn [kind ("grazer"|"stalker"), n = 1] (near the hero)   difficulty [name or 0..2]
##   speed [1..3]
## Multiplayer: WORLD scope (host only); `pid` = the player it acts on ("pid" is only in the dict when not 0).
static func cheat(tick: int, name: String, args: Array = [], pid: int = 0) -> Dictionary:
	var c := {"type": "cheat", "tick": tick, "name": name, "args": args}
	if pid != 0:
		c["pid"] = pid
	return c

# --- Stage 3 (NOTES "Stage 3 contract") ---------------------------------------------------

## Research project ("" = stop). The id goes in "node" (saved commands cast "id" to int).
static func research_set(tick: int, node: String) -> Dictionary:
	return {"type": "research_set", "tick": tick, "node": node}

## Goal cards (lane goal-cards, sim/goals.gd): op "pick" (the card id goes in "goal": saved commands cast "id" to
## int), "drop" (abandon the active goal), "dismiss" (hide the offer) or "show" (offer again).
static func goal_pick(tick: int, id: String) -> Dictionary:
	return {"type": "goal", "tick": tick, "op": "pick", "goal": id}

static func goal_op(tick: int, op: String) -> Dictionary:
	return {"type": "goal", "tick": tick, "op": op}

## op "add" (also queues missing prereqs first), "remove" or "clear".
static func research_queue(tick: int, node: String, op: String = "add") -> Dictionary:
	return {"type": "research_queue", "tick": tick, "node": node, "op": op}

## Production target: workers stop while storage holds >= n of the output (0 = off).
static func set_target(tick: int, id: int, n: int) -> Dictionary:
	return {"type": "set_target", "tick": tick, "id": id, "n": n}

## Auto-restock: haulers keep n of each input in the building (0 = the default 8).
static func set_restock(tick: int, id: int, n: int) -> Dictionary:
	return {"type": "set_restock", "tick": tick, "id": id, "n": n}

## Priority for haulers and auto-assign: 0 low, 1 normal, 2 high.
static func set_priority(tick: int, id: int, value: int) -> Dictionary:
	return {"type": "set_priority", "tick": tick, "id": id, "value": value}

static func auto_assign(tick: int, on: bool) -> Dictionary:
	return {"type": "auto_assign", "tick": tick, "on": on}

## Road on an L-shaped run (along x first, then y); one tile when x2/y2 are left out.
static func road(tick: int, x: int, y: int, x2: int = -999999, y2: int = -999999) -> Dictionary:
	return {"type": "road", "tick": tick, "x": x, "y": y, "x2": x if x2 == -999999 else x2, "y2": y if y2 == -999999 else y2}

## PLAYER (v0.2.2, sim/bridges.gd): a public works bridge of `kind` (bridge_wood / bridge_stone / bridge_steel) over
## the water a straight drag (x, y) -> (x2, y2) crosses bank to bank.
static func bridge(tick: int, x: int, y: int, x2: int, y2: int, kind: String) -> Dictionary:
	return {"type": "bridge", "tick": tick, "x": x, "y": y, "x2": x2, "y2": y2, "kind": kind}

## PLAYER (v0.2.2): upgrade the sender's bridge `id` in place to kind `to` ("" = the next one up).
static func bridge_upgrade(tick: int, id: int, to: String = "") -> Dictionary:
	return {"type": "bridge_upgrade", "tick": tick, "id": id, "to": to}

## PLAYER (v0.2.3 transport, sim/transport/API.md 3): a line between two of the sender's ports. v = DT.V_BARGE / V_SHIP /
## V_CARGO_PLANE / V_PASSENGER_PLANE; res = resource ids ([] = all bulk / all light goods); dir 0 a->b, 1 b->a, 2 both;
## pts = the client-planned water route [[x, y], ...] (planes: []); n = vessels to build; op = operator (0 public).
static func line(tick: int, a: int, b: int, v: int, res: Array = [], dir: int = 2, pts: Array = [], n: int = 1, op: int = 0) -> Dictionary:
	return {"type": "line", "tick": tick, "a": a, "b": b, "v": v, "res": res, "dir": dir, "pts": pts, "n": n, "op": op}

## PLAYER (v0.2.3): delete line `id` (docked vessels unload and go, underway ones finish the leg first).
static func line_del(tick: int, id: int) -> Dictionary:
	return {"type": "line_del", "tick": tick, "line": id}

## PLAYER (v0.2.3): build one more vessel on line `id`.
static func vessel(tick: int, id: int) -> Dictionary:
	return {"type": "vessel", "tick": tick, "line": id}

## PLAYER (reach-3): take one vessel off line `id` (a docked one first, else the one that gets home first).
static func vessel_del(tick: int, id: int) -> Dictionary:
	return {"type": "vessel_del", "tick": tick, "line": id}

## PLAYER (v0.2.3): the sender's hero boards a vessel at port `at` bound for port `to` (hero within 4 tiles).
static func board(tick: int, at: int, to: int) -> Dictionary:
	return {"type": "board", "tick": tick, "port": at, "to": to}

static func road_remove(tick: int, x: int, y: int, x2: int = -999999, y2: int = -999999) -> Dictionary:
	return {"type": "road_remove", "tick": tick, "x": x, "y": y, "x2": x if x2 == -999999 else x2, "y2": y if y2 == -999999 else y2}

## Waypoints (lane mapfog; applied by sim/explore.gd). color = index into Explore.WP_COLORS.
static func waypoint_add(tick: int, x: int, y: int, name: String, color: int) -> Dictionary:
	return {"type": "waypoint", "tick": tick, "op": "add", "x": x, "y": y, "name": name, "color": color}

## lane qol-wp: with `at` (a tile; Surveying's X / Y boxes) the edit also moves it (x wraps, y clamps; not Home).
static func waypoint_edit(tick: int, id: int, name: String, color: int, at = null) -> Dictionary:
	var c := {"type": "waypoint", "tick": tick, "op": "edit", "id": id, "name": name, "color": color}
	if at is Vector2i:
		c["x"] = at.x
		c["y"] = at.y
	return c

## lane qol-wp: death waypoints on / off (Options "Death waypoint"); off also removes the current one.
static func waypoint_ko_auto(tick: int, on: bool) -> Dictionary:
	return {"type": "waypoint", "tick": tick, "op": "ko_auto", "on": on}

static func waypoint_hide(tick: int, id: int, on: bool) -> Dictionary:
	return {"type": "waypoint", "tick": tick, "op": "hide", "id": id, "on": on}

static func waypoint_delete(tick: int, id: int) -> Dictionary:
	return {"type": "waypoint", "tick": tick, "op": "delete", "id": id}

## Orders (lane orders; sim/orders.gd): the player's selected colonists `ids`. op "target" = right-click on
## tile (x, y) (the sim decides chop / mine / pick / harvest / build / work / walk from what is there);
## "area" = a work area from (x, y) to (x2, y2), corners inclusive; "stop" = back to normal work.
static func order(tick: int, op: String, ids: Array, x: int = 0, y: int = 0, x2: int = -999999, y2: int = -999999) -> Dictionary:
	return {"type": "order", "tick": tick, "op": op, "ids": ids.duplicate(), "x": x, "y": y,
		"x2": x if x2 == -999999 else x2, "y2": y if y2 == -999999 else y2}

# --- Multiplayer stage 2 (lane MP-CORE, net/MP_CONTRACT.md section 3) -----------------------------------------------
## Every command may carry "by" (int), set ONLY by the lockstep from the bundle: absent = single player (acts on
## player 0, every scope allowed), >= 0 = the sender's pid (PLAYER commands only), -1 = the host's system list
## (WORLD and SYS commands only). Anything else is ignored by Sim._apply.

const PLAYER := "player"   # acts only on the sender's own colony, hero, fog, orders, trade
const WORLD := "world"     # changes everyone's world: host's system list only (after agreement or as host admin)
const SYS := "sys"         # roster commands the host writes itself; no client ever sends them

## The scope of every command type Sim._apply handles (tests/test_mp_core.gd fails on a type missing here).
## "cit_*" and "econ_*" types are PLAYER (see scope_of).
const SCOPE := {
	"move": PLAYER, "place": PLAYER, "cancel": PLAYER, "workers": PLAYER, "gather": PLAYER, "attack": PLAYER,
	"deconstruct": PLAYER, "pack_deposit": PLAYER, "pack_withdraw": PLAYER, "research_set": PLAYER,
	"research_queue": PLAYER, "set_target": PLAYER, "set_restock": PLAYER, "set_priority": PLAYER,
	"auto_assign": PLAYER, "road": PLAYER, "road_remove": PLAYER, "waypoint": PLAYER, "order": PLAYER,
	"trade": PLAYER, "set_immigration_policy": PLAYER, "army_order": PLAYER, "army_focus": PLAYER,
	"squad_set": PLAYER, "wall": PLAYER, "wall_remove": PLAYER, "gate_lock": PLAYER,
	"recruit": PLAYER, "discharge": PLAYER,   # army wave 1b (barracks.gd B1/B2)
	"trap": PLAYER, "trap_remove": PLAYER, "garrison": PLAYER, "ungarrison": PLAYER,   # army wire-b8 (defences.gd H4)
	"goal": PLAYER,   # lane goal-cards (sim/goals.gd)
	"arms_order": PLAYER, "arms_offer": PLAYER, "arms_request": PLAYER, "arms_deal": PLAYER, "retrain": PLAYER,
	"wall_upgrade": PLAYER, "wall_upgrade_cancel": PLAYER, "mine": PLAYER,   # v0.2.1 L11 (CommandsArmy.TYPES_V021)
	"letter": PLAYER, "letter_read": PLAYER,   # lane letters (sim/letters.gd)
	"bridge": PLAYER, "bridge_upgrade": PLAYER,   # v0.2.2 bridges (sim/bridges.gd)
	"line": PLAYER, "line_del": PLAYER, "vessel": PLAYER, "vessel_del": PLAYER, "board": PLAYER,   # v0.2.3 transport (sim/transport/API.md 3)
	"ship_order": PLAYER, "unload_at": PLAYER, "return_to_base": PLAYER, "air_order": PLAYER,   # navy-n5 (PROTO 7)
	"ship_board": PLAYER,   # navy-n14 (PROTO 7: unreleased, joins the navy set)
	"upgrade": PLAYER, "upgrade_cancel": PLAYER,   # v0.2.4 building levels (sim.gd -> sim/levels.gd)
	"space_rocket": PLAYER,   # SPACE pad (sim/space/pad.gd)
	"space_load": PLAYER, "space_unload": PLAYER, "space_launch": PLAYER,   # SPACE ships (sim/space/universe.gd)
	"space_land": PLAYER, "space_name": PLAYER, "space_route": PLAYER,
	"orbit_go": PLAYER, "orbit_task": PLAYER, "orbit_drop": PLAYER, "orbit_fire": PLAYER, "orbit_lift": PLAYER,   # ships in orbit (sim/space/orbit.gd)
	"pause": WORLD, "speed": WORLD, "difficulty": WORLD, "cheat": WORLD, "army_spawn": WORLD, "pvp": WORLD,
	"towns_home": SYS,   # war-l6: the host banned a player (net/session.gd ban); a client can't even ask for it
	"deal": PLAYER,   # civs-b1 (PROTO 10, sim/deals.gd)
	"diplo": PLAYER,  # civs-c1 (PROTO 12, sim/civs/diplo.gd)
	"held_town": PLAYER,   # war-l6 (sim/civs/held_towns.gd)
	"pact": PLAYER,   # pacts-a1 (PROTO 9, sim/army/relations.gd H16)
	"player_join": SYS, "player_online": SYS, "player_offline": SYS, "player_names": SYS, "player_banned": SYS,
	"world_opened": SYS,
}

## PLAYER / WORLD / SYS, or "" for an unknown type.
static func scope_of(type: String) -> String:
	var s = SCOPE.get(type)
	if s != null:
		return s
	if type.begins_with("cit_") or type.begins_with("econ_"):
		return PLAYER
	return ""

## PLAYER (lane letters, sim/letters.gd): send a letter to player `to`, carried by a courier colonist who walks there and
## back. text is plain (Letters.clean, max 280 chars); optional gift: n (1..Letters.GIFT_CAP) of GIFTABLE resource res.
## A letter with a gift may have empty text. route = CourierRoute.encode(keys) of the sender's planned land route
## from its colony.home to the recipient's colony.home (the sim checks its geometry, never plans).
## v0.2.3 (lane v023-wire): mode 1 barge / 2 ship / 3 plane (DT.M_*; the gift cap is Letters.gift_cap(mode)) and pts, the
## water polyline sender's berth -> recipient's berth (Vector2i or [x, y] points; sent as [[x, y], ...] so it survives
## JSON; planes ignore it, and empty pts adds no key). Send the foot route too: the sim walks the letter when the recipient has no port of the
## kind. Both keys are added only when mode != 0, so a foot letter is the old dict.
static func letter(tick: int, to: int, text: String, res := "", n := 0, route := "", mode := 0, pts := []) -> Dictionary:
	var d := {"type": "letter", "tick": tick, "to": to, "text": text, "res": res, "n": n, "route": route}
	if mode != 0:
		d["mode"] = mode
		if not pts.is_empty():   # planes: no pts key (the sim flies berth to berth)
			var wp: Array = []
			for p in pts:
				wp.append([int(p.x), int(p.y)] if p is Vector2i else p)
			d["pts"] = wp
	return d

## PLAYER (lane letters): mark letters `ids` (Array of letter ids sent to the acting player) as read.
static func letter_read(tick: int, ids: Array) -> Dictionary:
	return {"type": "letter_read", "tick": tick, "ids": ids}

## PLAYER (civs-b1, sim/deals.gd): offer player `to` a deal. I give gn of `give` ("" / 0 = nothing), you give wn of `want`;
## gmap / wmap = 1: that side also shares a copy of its map. route, mode, pts = the way there, exactly as `letter`; the
## offer goes by it and, once accepted, so do the goods.
static func deal_offer(tick: int, to: int, give: String, gn: int, want: String, wn: int, gmap: int, wmap: int,
		route: String, mode := 0, pts := []) -> Dictionary:
	return _deal_way({"type": "deal", "tick": tick, "op": "offer", "to": to, "give": give, "gn": gn, "want": want, "wn": wn,
		"gmap": gmap, "wmap": wmap}, route, mode, pts)

## PLAYER: turn offer `id` down and send this one back instead (give = what the counterer gives).
static func deal_counter(tick: int, id: int, give: String, gn: int, want: String, wn: int, gmap: int, wmap: int,
		route: String, mode := 0, pts := []) -> Dictionary:
	return _deal_way({"type": "deal", "tick": tick, "op": "counter", "id": id, "give": give, "gn": gn, "want": want, "wn": wn,
		"gmap": gmap, "wmap": wmap}, route, mode, pts)

## PLAYER: accept offer `id`. The way is only needed when the accepter gives goods.
static func deal_accept(tick: int, id: int, route := "", mode := 0, pts := []) -> Dictionary:
	return _deal_way({"type": "deal", "tick": tick, "op": "accept", "id": id}, route, mode, pts)

static func deal_decline(tick: int, id: int) -> Dictionary:
	return {"type": "deal", "tick": tick, "op": "decline", "id": id}

## PLAYER: take my own open offer `id` back.
static func deal_withdraw(tick: int, id: int) -> Dictionary:
	return {"type": "deal", "tick": tick, "op": "withdraw", "id": id}

static func _deal_way(d: Dictionary, route: String, mode: int, pts: Array) -> Dictionary:
	var l := letter(0, 0, "", "", 0, route, mode, pts)
	for k in ["route", "mode", "pts"]:
		if l.has(k):
			d[k] = l[k]
	return d

## PLAYER (civs-c1, sim/civs/diplo.gd): offer civ `civ` an agreement. terms = [{"k": Diplo.KINDS, "s": 0 you / 1 they,
## "n": int, "res": tribute only}], days = how long it runs (0 = no end date), renew 1 = ask to renew it at the end.
static func diplo_offer(tick: int, civ: int, terms: Array, days := 0, renew := 0) -> Dictionary:
	return {"type": "diplo", "tick": tick, "op": "offer", "civ": civ, "terms": terms, "days": days, "renew": renew}

## PLAYER: answer the civ's open paper `id` with these terms instead.
static func diplo_counter(tick: int, id: int, terms: Array, days := 0, renew := 0) -> Dictionary:
	return {"type": "diplo", "tick": tick, "op": "counter", "id": id, "terms": terms, "days": days, "renew": renew}

static func diplo_accept(tick: int, id: int) -> Dictionary:
	return {"type": "diplo", "tick": tick, "op": "accept", "id": id}

## PLAYER: turn the civ's paper down, take my own back before they answer, or stop a signed one from being renewed.
static func diplo_decline(tick: int, id: int) -> Dictionary:
	return {"type": "diplo", "tick": tick, "op": "decline", "id": id}

## PLAYER: break term `term` of signed paper `id` (-1 = all of it). Costs Diplo.break_cost standing.
static func diplo_break(tick: int, id: int, term := -1) -> Dictionary:
	return {"type": "diplo", "tick": tick, "op": "break", "id": id, "term": term}

## PLAYER (war-l4): declare war on civ `civ`. It starts a day later; refused in a Peaceful world.
static func diplo_war(tick: int, civ: int) -> Dictionary:
	return {"type": "diplo", "tick": tick, "op": "war", "civ": civ}

## PLAYER (war-l6): a town he took. op "keep" | "loot" = what to do with it (one day to choose), "tax" (v = Tax), "back".
static func held_town(tick: int, op: String, sid: int, v := 0) -> Dictionary:
	return {"type": "held_town", "tick": tick, "op": op, "sid": sid, "v": v}

## SYS (war-l6): player pid was banned, so every town he holds goes back to its people. His colony stays as it is.
static func towns_home(tick: int, pid: int) -> Dictionary:
	return {"type": "towns_home", "tick": tick, "pid": pid}

## Raw goods and food only: crafted goods (planks, flour, cloth, cut stone, iron, parts) stay with the colony that made
## them, so each colony still climbs its own workshop and smelter ladder.
const GIFTABLE := ["logs", "stone", "food", "wheat", "wool", "meat", "bread", "coal", "iron_ore"]

## SYS: a new player lands (Sim.add_player). Ignored unless pid == sim.players.size().
## v0.2.3 JOINSPREAD: `spread` (the host's mid-game joins) = the landing search runs over ticks (Sim.joining) and the
## colony lands on the tick it answers; without it (fixtures, older replays) it lands in this command, as before.
static func player_join(tick: int, pid: int, name: String, civ: String, color: int, spread := false) -> Dictionary:
	var c := {"type": "player_join", "tick": tick, "pid": pid, "name": name, "civ": civ, "color": color}
	if spread:
		c["spread"] = true
	return c

## SYS: the player's hero comes back into the world, at home.
static func player_online(tick: int, pid: int) -> Dictionary:
	return {"type": "player_online", "tick": tick, "pid": pid}

## SYS: the player's hero leaves the world (the colony keeps running).
static func player_offline(tick: int, pid: int) -> Dictionary:
	return {"type": "player_offline", "tick": tick, "pid": pid}

## SYS: the host banned the player: open offers made to them end (they would wait for ever).
static func player_banned(tick: int, pid: int) -> Dictionary:
	return {"type": "player_banned", "tick": tick, "pid": pid}

## SYS: a host or a server opened this world: who is away has his shield now. `pid`: the host's own colony, -1 = a server.
static func world_opened(tick: int, pid: int) -> Dictionary:
	return {"type": "world_opened", "tick": tick, "pid": pid}

## SYS: set a player's identity (first host locks the host's names on pid 0; host admin rename).
static func player_names(tick: int, pid: int, name: String, civ: String, color: int) -> Dictionary:
	return {"type": "player_names", "tick": tick, "pid": pid, "name": name, "civ": civ, "color": color}

# --- Stage 5 army wiring (lane army-wire-sim; sim/army/ARMY_CONTRACT.md) ------------------------------------------
const OrdersArmy = preload("res://sim/army/orders_army.gd")

## PLAYER: army order (sim/army/orders_army.gd). op: move, attack, engage, hold, patrol, retreat, guard, stop, idle at
## tile (x, y); q = shift-queue behind the running order; arg = guard radius tiles / hold ticks (0 = default);
## (x2, y2) = the formation drag line's end; target = unit id (attack). All squads must be the sender's.
static func army_order(tick: int, squads: Array, op: String, x: int = -1, y: int = -1, q: bool = false, arg: int = 0,
		x2: int = -1, y2: int = -1, target: int = -1) -> Dictionary:
	return OrdersArmy.order(tick, squads, op, x, y, q, arg, x2, y2, target)

## PLAYER: wall pieces (sim/army/walls.gd KINDS id or name) on an L-shaped run like road (along x first, then y);
## pass x2 = x, y2 = y for one tile. Each tile is checked and paid on its own; a piece on a road tile is a gate.
static func wall(tick: int, x: int, y: int, x2: int, y2: int, kind) -> Dictionary:
	return {"type": "wall", "tick": tick, "x": x, "y": y, "x2": x2, "y2": y2, "kind": kind}

## PLAYER: take down the sender's own wall pieces on the run (refund into its stock: cost x hp / hpmax).
static func wall_remove(tick: int, x: int, y: int, x2: int = -999999, y2: int = -999999) -> Dictionary:
	return {"type": "wall_remove", "tick": tick, "x": x, "y": y, "x2": x if x2 == -999999 else x2, "y2": y if y2 == -999999 else y2}

## PLAYER: lock (on) or unlock the sender's own gate at (x, y) (defences.gd H4 / colony.gd gate_lock: a locked gate is a
## wall to everyone, its own colonists included, and enters world.blocked).
static func gate_lock(tick: int, x: int, y: int, on: bool) -> Dictionary:
	return {"type": "gate_lock", "tick": tick, "x": x, "y": y, "on": on}

## PLAYER: spike traps (Defs.BUILDINGS_ARMY.spike_trap cost each) on the L-shaped run like wall; one tile = x2 = x,
## y2 = y. Each tile is checked and paid on its own; stops at the first it cannot pay for (defences.gd H4).
static func trap(tick: int, x: int, y: int, x2: int = -999999, y2: int = -999999) -> Dictionary:
	return {"type": "trap", "tick": tick, "x": x, "y": y, "x2": x if x2 == -999999 else x2, "y2": y if y2 == -999999 else y2}

## PLAYER: take up the sender's own spike traps on the run (refund into its stock: cost x hp / hpmax, as walls).
static func trap_remove(tick: int, x: int, y: int, x2: int = -999999, y2: int = -999999) -> Dictionary:
	return {"type": "trap_remove", "tick": tick, "x": x, "y": y, "x2": x if x2 == -999999 else x2, "y2": y if y2 == -999999 else y2}

## PLAYER: the sender's soldiers `ids` (army row ids) climb into its watchtower at (x, y) (defences.gd GARRISON_SLOTS;
## each must stand within CommandsArmy.GARRISON_REACH tiles of it). In the tower: +Defences.GARRISON_RANGE reach.
static func garrison(tick: int, x: int, y: int, ids: Array) -> Dictionary:
	return {"type": "garrison", "tick": tick, "x": x, "y": y, "ids": ids.duplicate()}

## PLAYER: the sender's garrisoned soldiers `ids` climb down (onto a free tile next to their tower).
static func ungarrison(tick: int, ids: Array) -> Dictionary:
	return {"type": "ungarrison", "tick": tick, "ids": ids.duplicate()}

## v0.2.1 L11 (PLAYER; CommandsArmy.validate_v021 / apply_v021, "" or a refusal shown to the sender). Arms items are
## an Arms id or its enum name. arms_order op: add {item, n, keep} / remove {row} / reorder {row, to} / keep {row, keep}.
static func arms_order(tick: int, op: String, fields: Dictionary = {}) -> Dictionary:
	var d := {"type": "arms_order", "tick": tick, "op": op}
	d.merge(fields)
	return d

## PLAYER: accept / decline a family maker's offer `id`.
static func arms_offer(tick: int, id: int, op: String) -> Dictionary:
	return {"type": "arms_offer", "tick": tick, "id": id, "op": op}

## PLAYER: op post {item, count, due_day, max_price, auto} / cancel {id} / pick {id, row: 0-2 bid, -1 public} / auto {id, on}.
static func arms_request(tick: int, op: String, fields: Dictionary = {}) -> Dictionary:
	var d := {"type": "arms_request", "tick": tick, "op": op}
	d.merge(fields)
	return d

## PLAYER: cancel deal `id` (before the maker starts, or 2+ days late).
static func arms_deal(tick: int, id: int) -> Dictionary:
	return {"type": "arms_deal", "tick": tick, "op": "cancel", "id": id}

## PLAYER: soldiers `ids` retrain to class `cls` (ColonyArmy.retrain: all or nothing, 1 day, rank kept).
static func retrain(tick: int, ids: Array, cls: String) -> Dictionary:
	return {"type": "retrain", "tick": tick, "ids": ids.duplicate(), "cls": cls}

## PLAYER: upgrade the sender's piece at (x, y) in place to kind `to` (name or id; Walls.UPGRADE): paid now, built by
## a colonist (colony task "wupg"). wall_upgrade_cancel refunds a pending one.
static func wall_upgrade(tick: int, x: int, y: int, to) -> Dictionary:
	return {"type": "wall_upgrade", "tick": tick, "x": x, "y": y, "to": to}

static func wall_upgrade_cancel(tick: int, x: int, y: int) -> Dictionary:
	return {"type": "wall_upgrade_cancel", "tick": tick, "x": x, "y": y}

## PLAYER: lay one landmine at (x, y) (tech explosives; 1 LANDMINE from the armoury; open ground in the colony radius).
static func mine(tick: int, x: int, y: int) -> Dictionary:
	return {"type": "mine", "tick": tick, "x": x, "y": y}

## navy-n5 (PROTO 7; sim/army/commands_army.gd NAVY_TYPES, Army.apply_command). PLAYER: squad `sq` (the sender's own)
## ships sail waypoints `pts` ([x, y] or Vector2i tiles); a leg over land or a bridge deck is refused (WaterRoute).
static func ship_order(tick: int, sq: int, pts: Array) -> Dictionary:
	return load("res://sim/army/commands_army.gd").ship_order(tick, sq, pts)

## PLAYER: squad `sq`'s landing craft beach on dry tile (x, y) and unload; pts [] = straight in (Army.unload_at).
static func unload_at(tick: int, sq: int, x: int, y: int, pts: Array = []) -> Dictionary:
	return load("res://sim/army/commands_army.gd").unload_at(tick, sq, x, y, pts)

## navy-n14 PLAYER: squad `sq`'s landing craft take aboard own troops within Ships.BOARD_R (Army.board_squads).
static func ship_board(tick: int, sq: int) -> Dictionary:
	return load("res://sim/army/commands_army.gd").ship_board(tick, sq)

## PLAYER: squad `sq`'s ships sail back to the nearest own finished dock / harbour and refuel there.
static func return_to_base(tick: int, sq: int, pts: Array = []) -> Dictionary:
	return load("res://sim/army/commands_army.gd").return_to_base(tick, sq, pts)

## PLAYER: draft n colonists at barracks building id `barracks` as class `cls` (barracks.gd B1; colony_army.gd recruit:
## all or nothing; Barracks.validate checks the fields, n = 1..RECRUIT_MAX_PER_CMD).
static func recruit(tick: int, barracks: int, cls: String, n: int) -> Dictionary:
	return {"type": "recruit", "tick": tick, "barracks": barracks, "cls": cls, "n": n}

## PLAYER: return soldiers to the labour pool (barracks.gd B1): army unit ids, or squad >= 0 = every soldier of the
## sender's colony in that squad. All or nothing.
static func discharge(tick: int, ids: Array, squad: int = -1) -> Dictionary:
	return {"type": "discharge", "tick": tick, "ids": ids, "squad": squad}

## WORLD (host only): PvP on / off (sim/army/relations.gd set_pvp). The sim default is ON; an unchanged value is a
## no-op (no notice re-arm, no hash change); OFF -> ON re-arms the 1-day notice.
static func pvp(tick: int, on: bool) -> Dictionary:
	return {"type": "pvp", "tick": tick, "on": on}

## PLAYER: peace or an alliance with player `to` (sim/army/relations.gd H16). op "offer" / "accept" / "decline" /
## "withdraw" (take back my own open offer of that kind) / "break" (give a day's notice), kind "peace" / "ally".
static func pact(tick: int, to: int, op: String, kind: String) -> Dictionary:
	return {"type": "pact", "tick": tick, "to": to, "op": op, "kind": kind}

# --- SPACE ships (sim/space/universe.gd). `pad` = the launch pad's building id on the body the command is sent to; `ship`
# = the ship's id. want = {hero: bool, people: [ids], squads: [ids], goods: [[res, n], ...]}, any key may be left out.

static func space_load(tick: int, pad: int, want: Dictionary) -> Dictionary:
	return {"type": "space_load", "tick": tick, "pad": pad, "want": want}

## `want` {} = all of it, {"goods": [[res, n]..]} = only these goods.
static func space_unload(tick: int, pad: int, want := {}) -> Dictionary:
	var cmd := {"type": "space_unload", "tick": tick, "pad": pad}
	if not want.is_empty():
		cmd["want"] = want
	return cmd

## x = -1: the place is picked on the way (space_land).
static func space_launch(tick: int, pad: int, to: int, x := -1, y := -1) -> Dictionary:
	return {"type": "space_launch", "tick": tick, "pad": pad, "to": to, "x": x, "y": y}

static func space_land(tick: int, ship: int, x: int, y: int) -> Dictionary:
	return {"type": "space_land", "tick": tick, "ship": ship, "x": x, "y": y}

static func space_name(tick: int, ship: int, name: String) -> Dictionary:
	return {"type": "space_name", "tick": tick, "ship": ship, "name": name}

## A ship that is up goes to stand over planet `to`.
static func orbit_go(tick: int, ship: int, to: int) -> Dictionary:
	return {"type": "orbit_go", "tick": tick, "ship": ship, "to": to}

## The loaded ship on `pad` does (pad < 0: ship -pad, in the open).
static func orbit_up(tick: int, pad: int, to: int) -> Dictionary:
	return {"type": "orbit_go", "tick": tick, "pad": pad, "to": to}

## task = Orbit.Task; foe = a player, -1 = nobody; aim 0 = ships that can shoot first, 1 = transports first.
static func orbit_task(tick: int, ships: Array, task: int, foe := -1, aim := 0) -> Dictionary:
	return {"type": "orbit_task", "tick": tick, "ships": ships, "task": task, "foe": foe, "aim": aim}

static func orbit_drop(tick: int, ship: int, x: int, y: int) -> Dictionary:
	return {"type": "orbit_drop", "tick": tick, "ship": ship, "x": x, "y": y}

static func orbit_fire(tick: int, ship: int, x: int, y: int) -> Dictionary:
	return {"type": "orbit_fire", "tick": tick, "ship": ship, "x": x, "y": y}

## x, y = where they came down (sim.drops), never the number of their row: that shifts when others are gone before the order comes.
static func orbit_lift(tick: int, ship: int, x: int, y: int) -> Dictionary:
	return {"type": "orbit_lift", "tick": tick, "ship": ship, "x": x, "y": y}

## A ship that keeps flying the same trip (sim/space/routes.gd). `ship` = its id, or 0 and `pad` = the home pad its rocket
## stands on. route = {a, b: pads (b 0 = any place), out, back: [[res, n, keep], ...], days, on}, {} = no route any more.
static func space_route(tick: int, ship: int, pad: int, route: Dictionary) -> Dictionary:
	return {"type": "space_route", "tick": tick, "ship": ship, "pad": pad, "route": route}
