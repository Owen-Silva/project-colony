extends RefCounted
## Army command constructors and validators (stage 5, lane A1). Every army change goes through
## sim.enqueue(cmd) -> Sim._apply -> Army.apply_command, like every other command (lockstep-safe).
## Coordinates are TILES. Ints survive JSON as floats; apply_command casts every field with int().
## Lanes A2-A5 add their commands here (recruit, discharge, wall, gate_lock, set_wage, alert, set_make)
## through the lead, with a matching branch in Army.apply_command.

const AD = preload("res://sim/army/army_defs.gd")

const TYPES := ["army_order", "army_focus", "squad_set", "army_spawn", "ship_order", "unload_at", "return_to_base",
	"air_order", "ship_board"]       # navy-n5 appended four (PROTO 7), navy-n14 "ship_board" (still PROTO 7; never reorder)
const ORDER_OPS := ["idle", "move", "engage", "hold", "attack", "retreat", "stop", "patrol", "guard", "fire_area", "scout",
		"blockade"]     # map-command lane: scout / blockade appended (OrdersArmy.Kind SCOUT / BLOCKADE)
# army_order also takes "q" (bool: shift-queue) and "arg" (int: guard radius tiles / hold ticks); Army.apply_command
# hands army_order to orders_army.gd (OrdersArmy.validate + apply_order). Use Commands.army_order for q / arg.
const SQUAD_KEYS := ["formation", "stance", "rally"]

## Squads `squads` (ids) get order `op` at tile (x, y) (move/engage/retreat), or unit `target` (attack).
## x2, y2 are reserved for lane A2 (formation drag line, defend areas).
static func army_order(t: int, squads: Array, op: String, x: int = -1, y: int = -1, x2: int = -1, y2: int = -1, target: int = -1) -> Dictionary:
	return {"type": "army_order", "tick": t, "squads": squads.duplicate(), "op": op, "x": x, "y": y, "x2": x2, "y2": y2, "target": target}

## Camera / watched-fight focus for the level of detail: up to FOCUS_MAX tile points; [] clears.
## The view sends it when the camera settles over a different area (it is sim state: lockstep-safe).
static func army_focus(t: int, points: Array) -> Dictionary:
	return {"type": "army_focus", "tick": t, "points": points.duplicate(true)}

## Squad setting: "formation" (ArmyDefs.Form), "stance" (ArmyDefs.Stance), "rally" ([x, y] tile, [-1, -1] clears).
static func squad_set(t: int, sq: int, key: String, value) -> Dictionary:
	return {"type": "squad_set", "tick": t, "sq": sq, "key": key, "value": value}

## Dev/test spawn (lane A5 replaces it with recruit). squad -1 = none, -2 = a new squad.
static func army_spawn(t: int, kind: String, faction: int, x: int, y: int, count: int = 1, squad: int = -2) -> Dictionary:
	return {"type": "army_spawn", "tick": t, "kind": kind, "faction": faction, "x": x, "y": y, "n": count, "squad": squad}

# --- navy-n5: ship commands (PROTO 7; net/MP_CONTRACT.md 3). Squad `sq` (one squad per command, the sender's own:
# Sim._own_squads), waypoints `pts` = [[x, y], ...] tiles (JSON ints or floats; x wraps round the world). Army.apply_command
# runs them through Army.sail (WaterRoute.validate, the ship rule, SHIP_RANGE): a leg over land or a bridge deck is refused.
const T_SHIP_ORDER := "ship_order"
const T_UNLOAD_AT := "unload_at"
const T_RETURN_TO_BASE := "return_to_base"
const T_AIR_ORDER := "air_order"        # navy-n3: {sq, op, x, y}: a plane squad's mission (sim/army/air.gd)
## navy-n14: {sq}: squad `sq`'s landing craft take aboard own idle or moving squads within Ships.BOARD_R, whole squads,
## ascending id, while they fit (Army.board_squads; a vehicle takes its "board" places). Named "ship_board": "board"
## is the v0.2.3 transport command (passengers at a port).
const T_SHIP_BOARD := "ship_board"
const NAVY_TYPES := [T_SHIP_ORDER, T_UNLOAD_AT, T_RETURN_TO_BASE, T_AIR_ORDER, T_SHIP_BOARD]
const PTS_MAX := 1024                   # == WaterRoute.MAX_PTS
const AIR_OPS := ["go", "strike", "scout", "home", "base", "patrol"]   # navy-n3: == air.gd OPS keys ("home" needs no point)
const E_AIR_OP := "unknown air order"
const E_AIR_POINT := "no point given"
const E_ROUTE := "bad route"
const E_SQUAD := "no squad given"

## Squad `sq`'s ships sail waypoints `pts` (Vector2i or [x, y] tiles; the first is where they join the route).
static func ship_order(t: int, sq: int, pts: Array) -> Dictionary:
	return {"type": T_SHIP_ORDER, "tick": t, "sq": sq, "pts": pts_json(pts)}

## Squad `sq`'s landing craft run onto beach tile (x, y) (dry, next to open water) and its troops step ashore; the
## other ships stop at the last waypoint. `pts` = the route (its last point 4-next to the beach); [] = straight in from
## the first landing craft to the beach's open-water side nearest it (Army.unload_at).
static func unload_at(t: int, sq: int, x: int, y: int, pts: Array = []) -> Dictionary:
	return {"type": T_UNLOAD_AT, "tick": t, "sq": sq, "x": x, "y": y, "pts": pts_json(pts)}

## navy-n14: squad `sq`'s landing craft load the own troops standing within Ships.BOARD_R (whole squads, ascending id).
static func ship_board(t: int, sq: int) -> Dictionary:
	return {"type": T_SHIP_BOARD, "tick": t, "sq": sq}

## Squad `sq`'s ships sail back to the nearest own finished dock or harbour (home or outpost claim) and refuel there.
## `pts` = the route (it must end on that port's launch water, Army.navy_base); [] = one straight leg.
static func return_to_base(t: int, sq: int, pts: Array = []) -> Dictionary:
	return {"type": T_RETURN_TO_BASE, "tick": t, "sq": sq, "pts": pts_json(pts)}

## Reserved for planes (navy-air-plan; lane N3). Every client and host refuses it today (validate).
static func air_order(t: int, sq: int, op: String, x: int = -1, y: int = -1) -> Dictionary:
	return {"type": T_AIR_ORDER, "tick": t, "sq": sq, "op": op, "x": x, "y": y}

## [[x, y], ...] ints for the wire from Vector2i or [x, y] points.
static func pts_json(pts: Array) -> Array:
	var out: Array = []
	for p in pts:
		if typeof(p) == TYPE_VECTOR2I:
			out.append([int(p.x), int(p.y)])
		elif typeof(p) == TYPE_ARRAY and (p as Array).size() >= 2:
			out.append([int(p[0]), int(p[1])])
	return out

## The wire points as tile Vector2i (x wrapped round the world, y on the map), [] when malformed or fewer than two.
static func pts_of(raw) -> Array:
	if typeof(raw) != TYPE_ARRAY:
		return []
	var a: Array = raw
	if a.size() < 2 or a.size() > PTS_MAX:
		return []
	var out: Array = []
	for p in a:
		if typeof(p) != TYPE_ARRAY or (p as Array).size() != 2 or not _num(p[0]) or not _num(p[1]):
			return []
		var py := int(p[1])
		if py < 0 or py >= Defs.WORLD_H:
			return []
		out.append(Vector2i(posmod(int(p[0]), Defs.WORLD_W), py))
	return out

## Shape checks for the navy types (Army.apply_command does the world checks). `pts` optional where noted.
static func _validate_navy(cmd: Dictionary, ty: String) -> String:
	if not _num(cmd.get("sq")) or int(cmd.sq) < 0:
		return E_SQUAD
	if ty == T_AIR_ORDER:     # navy-n3: the shape only; air.gd checks the planes, their fuel and the airports
		var op = cmd.get("op")
		if (typeof(op) != TYPE_STRING and typeof(op) != TYPE_STRING_NAME) or not AIR_OPS.has(String(op)):
			return E_AIR_OP
		if String(op) != "home" and (not _num(cmd.get("x")) or not _num(cmd.get("y")) or int(cmd.y) < 0 \
				or int(cmd.y) >= Defs.WORLD_H):
			return E_AIR_POINT
		return ""
	if ty == T_SHIP_BOARD:
		return ""
	var raw = cmd.get("pts", [])
	if typeof(raw) != TYPE_ARRAY:
		return E_ROUTE
	if ty == T_SHIP_ORDER or not (raw as Array).is_empty():
		if pts_of(raw).is_empty():
			return E_ROUTE
	if ty == T_UNLOAD_AT and (not _num(cmd.get("x")) or not _num(cmd.get("y"))):
		return "no beach given"
	return ""

## navy-n14: an army_spawn of a plane kind (Mover.FLY): Army parks it at an own airport berth (the port registry:
## Sim binds army.sim around it) or refuses it.
static func spawns_plane(cmd: Dictionary) -> bool:
	if String(cmd.get("type", "")) != "army_spawn":
		return false
	var ki := AD.kind_index(String(cmd.get("kind", "")))
	return ki >= 0 and int(AD.UNITS[ki].get("mover", 0)) == AD.Mover.FLY

## "" if the command is well formed, else the reason (shown as a refusal message).
static func validate(cmd: Dictionary) -> String:
	var ty := String(cmd.get("type", ""))
	match ty:
		"army_order":
			if not ORDER_OPS.has(String(cmd.get("op", ""))):
				return "unknown order"
			if typeof(cmd.get("squads")) != TYPE_ARRAY or (cmd.squads as Array).is_empty():
				return "no squads selected"
			var op := String(cmd.op)
			if (op == "move" or op == "engage" or op == "patrol" or op == "guard" or op == "fire_area" or op == "scout" \
					or op == "blockade") and int(cmd.get("x", -1)) < 0:
				return "no destination"
			if cmd.has("q") and typeof(cmd.q) != TYPE_BOOL and typeof(cmd.q) != TYPE_INT and typeof(cmd.q) != TYPE_FLOAT:
				return "bad order field"
			if op == "attack" and int(cmd.get("target", -1)) < 0:
				return "no target"
		"army_focus":
			if typeof(cmd.get("points")) != TYPE_ARRAY:
				return "bad focus"
			for p in cmd.points:
				if typeof(p) != TYPE_ARRAY or (p as Array).size() < 2:
					return "bad focus"
		"squad_set":
			if not SQUAD_KEYS.has(String(cmd.get("key", ""))):
				return "unknown setting"
			if String(cmd.key) == "rally" and (typeof(cmd.get("value")) != TYPE_ARRAY or (cmd.value as Array).size() < 2):
				return "bad rally point"
		"army_spawn":
			if AD.kind_index(String(cmd.get("kind", ""))) < 0:
				return "unknown unit"
			if int(cmd.get("n", 1)) < 1 or int(cmd.get("n", 1)) > 64:
				return "bad count"
			var f := int(cmd.get("faction", -1))
			if f < 0 or f >= AD.FACTION_MAX:
				return "bad faction"
		T_SHIP_ORDER, T_UNLOAD_AT, T_RETURN_TO_BASE, T_AIR_ORDER, T_SHIP_BOARD:
			return _validate_navy(cmd, ty)
		_:
			return "not an army command"
	return ""

# --- wire-b8: watchtower garrisons, the army-row side (defences.gd H4 / H3) ------------------------------------
# The Sim calls these (army rows are written here and in sim.gd, never in army.gd). A garrisoned soldier keeps its
# row id (no row swap), so the barracks soldier record (colony_army.gd sol[u]) needs no CA.rekey.

const Defs = preload("res://sim/defs.gd")
const Defences = preload("res://sim/army/defences.gd")
const Walls = preload("res://sim/army/walls.gd")

const GARRISON_REACH := 3   # tiles (Chebyshev, wrap-aware) a soldier may stand from the tower to climb in

## Soldier u of faction fac climbs into the tower at (tx, ty): "" = in, else the refusal reason. In: the defences
## slot, St.GARRISON, onto the tower tile, +Defences.GARRISON_RANGE reach, its target released.
static func garrison_in(army, defences, u: int, tx: int, ty: int, fac: int) -> String:
	if u < 0 or u >= int(army.n) or not army.is_live(u):
		return "no such soldier"
	if int(army.faction[u]) != fac:
		return "not your soldier"
	if not (int(army.cls[u]) in AD.CLIMBERS):   # the card never offers a tank, a gun, a horse or a ship; a hand-made order could
		return "that kind of unit cannot climb in"
	var st: int = army.state[u]
	if st == AD.St.DOWNED or st == AD.St.ROUT:
		return "that soldier cannot climb in now"
	if int(army.wet[u]) != 0:
		return "that soldier is swimming"
	if army.ships.riding.has(u):   # aboard he is off the map (no tile count): he would be in the tower and in the cargo
		return "that soldier is on a ship"
	if defences.garrison_tower(u) >= 0:
		return "already in a tower"
	var w = defences.walls
	var gk: int = int(w.kind_at(tx, ty)) if w != null else -1
	if w == null or (gk != Walls.TOWER and gk != Walls.BUNKER) or int(w.owner_at(tx, ty)) != fac:   # v0.2.1 L11: bunkers too
		return "no watchtower of yours there"
	if defences.garrison_count(tx, ty) >= defences.garrison_slots_at(tx, ty):
		return "the tower is full"
	var gain: int = defences.garrison_range_at(tx, ty)   # tower GARRISON_RANGE, bunker BUNKER_RANGE (read before the add)
	var dx: int = posmod(int(army.x[u]) / AD.SUB - tx + Defs.WORLD_W / 2, Defs.WORLD_W) - Defs.WORLD_W / 2
	if maxi(absi(dx), absi(int(army.y[u]) / AD.SUB - ty)) > GARRISON_REACH:
		return "too far from the tower"
	if not defences.garrison_add(tx, ty, u, fac):
		return "the tower is full"
	army.release_target(u)
	army.stand[u] = 0
	army.state[u] = AD.St.GARRISON
	army.rng[u] = int(army.rng[u]) + gain
	put(army, u, tx, ty)
	return ""

## Soldier u has left its tower's garrison (the caller already ran defences.garrison_remove(u), or the defences
## sweep evicted it): -GARRISON_RANGE reach; a GARRISON / FIGHT row goes IDLE (DOWNED / ROUT keep their state);
## standing on a tile it cannot walk (the tower still stands) it steps to the first walkable neighbour (E, W, S, N,
## then the diagonals). A row that is no longer live is left alone.
## v0.2.1 L11: `reach` = what entry gave (defences.garrison_reach(u) read BEFORE garrison_remove; a bunker's
## BUNKER_RANGE, else GARRISON_RANGE).
static func garrison_out(army, u: int, reach: int = Defences.GARRISON_RANGE) -> void:
	if u < 0 or u >= int(army.n) or not army.is_live(u):
		return
	army.rng[u] = int(army.rng[u]) - reach
	var st: int = army.state[u]
	if st == AD.St.GARRISON or st == AD.St.FIGHT:
		army.release_target(u)
		army.stand[u] = 0
		army.state[u] = AD.St.IDLE
	var k: int = army.tk[u]
	var tx: int = k % Defs.WORLD_W
	var ty: int = k / Defs.WORLD_W
	var fac: int = army.faction[u]
	if army.los.walkable(tx, ty, fac):
		return
	for d in 8:
		var nx: int = posmod(tx + _OX[d], Defs.WORLD_W)
		var ny: int = ty + _OY[d]
		if ny >= 0 and ny < Defs.WORLD_H and army.los.walkable(nx, ny, fac):
			put(army, u, nx, ny)
			return

const _OX := [1, -1, 0, 0, 1, -1, 1, -1]
const _OY := [0, 0, 1, -1, 1, 1, -1, -1]

## Moves row u to the middle of tile (tx, ty) at once (occupancy, tile caches, spatial grid and move goal kept in
## step, as army._enter does for a walking step).
static func put(army, u: int, tx: int, ty: int) -> void:
	var px: int = tx * AD.SUB + AD.SUB / 2
	var py: int = ty * AD.SUB + AD.SUB / 2
	var nk: int = ty * Defs.WORLD_W + tx
	var ok: int = army.tk[u]
	if ok != nk:
		if not army._aloft(u) and army.state[u] != AD.St.DOWNED:   # navy-n10: a based plane in the air holds no ground tile (air.gd _take_off / _land), nor does a man who is down
			army._occ_dec(ok, int(army.faction[u]))
			army._occ_inc(nk, int(army.faction[u]))
		army.tk[u] = nk
		army.elev[u] = army.los.elev(tx, ty)
		army.conc[u] = army.los.conceal(tx, ty)
	army.x[u] = px
	army.y[u] = py
	army.wet[u] = 1 if army.los.tile(tx, ty) == Defs.Terrain.WATER else 0   # put lands on walkable ground (dry)
	army.gx[u] = px
	army.gy[u] = py
	army.spatial.move(u, px, py)

## Every tick with a garrison (from the Sim's _defences_tick, after defences.tick): a DOWNED or routing row leaves
## the tower (garrison_remove + garrison_out). army.gd's think handles St.GARRISON itself (wire-c: a garrisoned row
## never moves, never leaves GARRISON, shoots only what is in reach), so nothing else needs pinning. Ascending-id
## order is not needed (each row is independent); runs from the top so removals do not skip a row.
static func pin(army, defences) -> void:
	for i in range(defences.g_u.size() - 1, -1, -1):
		var u: int = defences.g_u[i]
		if not army.is_live(u):
			continue
		var st: int = army.state[u]
		if st == AD.St.DOWNED or st == AD.St.ROUT:
			var reach: int = defences.garrison_reach(u)
			defences.garrison_remove(u)
			garrison_out(army, u, reach)

# --- v0.2.1 L11: arms, retrain, wall upgrades, landmines (army-modern s7) ---------------------------------------
# Colony-side PLAYER commands (Commands.SCOPE). Sim._apply runs them on the acting colony: apply_v021 for all but
# "retrain" (Sim calls ColonyArmy.retrain after validate_v021). Every one returns "" or the refusal reason, which the
# Sim shows as "Can't <verb>: <reason>." to the sender only. Ints arrive as JSON floats: every field goes through
# int(). Items are an Arms id (int) or its enum name ("RIFLE", "landmine"; case-insensitive).

const ArmsScr = preload("res://sim/army/arms.gd")

const TYPES_V021 := ["arms_order", "arms_offer", "arms_request", "arms_deal", "retrain", "wall_upgrade",
	"wall_upgrade_cancel", "mine"]
const ARMS_ORDER_OPS := ["add", "remove", "reorder", "keep"]
const ARMS_OFFER_OPS := ["accept", "decline"]
const ARMS_REQUEST_OPS := ["post", "cancel", "pick", "auto"]
const ARMS_DEAL_OPS := ["cancel"]
const RETRAIN_MAX := 64        # soldier ids per retrain command
const MINE_TECH := "explosives"

## Public workshops' arms queue: add {item, n, keep}, remove {row}, reorder {row, to}, keep {row, keep}.
static func arms_order(t: int, op: String, fields: Dictionary = {}) -> Dictionary:
	var d := {"type": "arms_order", "tick": t, "op": op}
	d.merge(fields)
	return d

## A family maker's offer: op accept / decline.
static func arms_offer(t: int, id: int, op: String) -> Dictionary:
	return {"type": "arms_offer", "tick": t, "id": id, "op": op}

## post {item, count, due_day, max_price, auto} / cancel {id} / pick {id, row: 0-2 a bid, -1 public} / auto {id, on}.
static func arms_request(t: int, op: String, fields: Dictionary = {}) -> Dictionary:
	var d := {"type": "arms_request", "tick": t, "op": op}
	d.merge(fields)
	return d

## Cancel a deal (before the maker starts, or 2+ days late).
static func arms_deal(t: int, id: int, op: String = "cancel") -> Dictionary:
	return {"type": "arms_deal", "tick": t, "op": op, "id": id}

## Soldier ids retrain to class cls (ColonyArmy.retrain: all or nothing, rank kept).
static func retrain(t: int, ids: Array, cls: String) -> Dictionary:
	return {"type": "retrain", "tick": t, "ids": ids.duplicate(), "cls": cls}

## Order the piece at (x, y) upgraded in place to kind `to` (name or id); paid now, built by a colonist.
static func wall_upgrade(t: int, x: int, y: int, to) -> Dictionary:
	return {"type": "wall_upgrade", "tick": t, "x": x, "y": y, "to": to}

static func wall_upgrade_cancel(t: int, x: int, y: int) -> Dictionary:
	return {"type": "wall_upgrade_cancel", "tick": t, "x": x, "y": y}

## Lay one landmine (1 LANDMINE from the armoury) at (x, y).
static func mine(t: int, x: int, y: int) -> Dictionary:
	return {"type": "mine", "tick": t, "x": x, "y": y}

static func _num(v) -> bool:
	return typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT

## Arms id of v (int / float id or enum name), -1 unknown.
static func item_of(v) -> int:
	if _num(v):
		var i := int(v)
		return i if ArmsScr.valid_item(i) else -1
	if typeof(v) == TYPE_STRING or typeof(v) == TYPE_STRING_NAME:
		return ArmsScr.Arms.keys().find(String(v).to_upper())
	return -1

## Structural check of a v0.2.1 colony command (no colony needed): "" = well formed.
static func validate_v021(cmd: Dictionary) -> String:
	var op := String(cmd.get("op", ""))
	match String(cmd.get("type", "")):
		"arms_order":
			if not ARMS_ORDER_OPS.has(op):
				return "unknown op"
			if op == "add":
				if item_of(cmd.get("item")) < 0:
					return "bad item"
				if not _num(cmd.get("n", 0)) or not _num(cmd.get("keep", 0)):
					return "bad count"
				var n := int(cmd.get("n", 0))
				var k := int(cmd.get("keep", 0))
				if n < 0 or k < 0 or n > ArmsScr.QTY_MAX or k > ArmsScr.QTY_MAX or (n == 0 and k == 0):
					return "bad count"
			else:
				if not _num(cmd.get("row")):
					return "no row"
				if op == "reorder" and not _num(cmd.get("to")):
					return "no row"
				if op == "keep" and (not _num(cmd.get("keep")) or int(cmd.keep) < 0 or int(cmd.keep) > ArmsScr.QTY_MAX):
					return "bad count"
		"arms_offer":
			if not ARMS_OFFER_OPS.has(op):
				return "unknown op"
			if not _num(cmd.get("id")):
				return "no offer"
		"arms_request":
			if not ARMS_REQUEST_OPS.has(op):
				return "unknown op"
			if op == "post":
				if item_of(cmd.get("item")) < 0:
					return "bad item"
				if not _num(cmd.get("count")) or not _num(cmd.get("due_day")) or not _num(cmd.get("max_price", 0)):
					return "bad request"
			else:
				if not _num(cmd.get("id")):
					return "no request"
				if op == "pick" and not _num(cmd.get("row")):
					return "no row"
		"arms_deal":
			if not ARMS_DEAL_OPS.has(op):
				return "unknown op"
			if not _num(cmd.get("id")):
				return "no deal"
		"retrain":
			if typeof(cmd.get("ids")) != TYPE_ARRAY or (cmd.ids as Array).is_empty():
				return "no soldiers selected"
			if (cmd.ids as Array).size() > RETRAIN_MAX:
				return "too many soldiers"
			for v in cmd.ids:
				if not _num(v):
					return "bad soldier id"
			if String(cmd.get("cls", "")) == "":
				return "no class"
		"wall_upgrade":
			if not _num(cmd.get("x")) or not _num(cmd.get("y")):
				return "no tile"
			var tv = cmd.get("to")
			var tk: int = int(tv) if _num(tv) else (Walls.kind_id(String(tv)) if typeof(tv) == TYPE_STRING else -1)
			if tk < 0 or tk >= Walls.kind_count():
				return "unknown wall piece"
		"wall_upgrade_cancel", "mine":
			if not _num(cmd.get("x")) or not _num(cmd.get("y")):
				return "no tile"
		_:
			return "not an arms command"
	return ""

## Runs a v0.2.1 colony command (not "retrain") on colony c for player pid at tick now. `world` = the Sim's World
## (mine: passable ground). "" = done, else the refusal reason (nothing changed).
static func apply_v021(c, defences, world, cmd: Dictionary, pid: int, now: int) -> String:
	var e := validate_v021(cmd)
	if e != "":
		return e
	if c == null:
		return "no colony"
	var op := String(cmd.get("op", ""))
	match String(cmd.type):
		"arms_order":
			var a = c.get("arms")
			if a == null:
				return "no armoury"
			match op:
				"add":
					if int(a.queue_size()) >= ArmsScr.QUEUE_CAP:
						return "the order list is full"
					if a.queue_add(item_of(cmd.item), int(cmd.get("n", 0)), int(cmd.get("keep", 0))) < 0:
						return "bad count"
				"remove":
					if not a.queue_remove(int(cmd.row)):
						return "no such row"
				"reorder":
					if not a.queue_move(int(cmd.row), int(cmd.to)):
						return "no such row"
				"keep":
					if not a.queue_set_keep(int(cmd.row), int(cmd.keep)):
						return "no such row"
		"arms_offer":
			var m = c.get("arms_market")
			var id := int(cmd.id)
			if m == null or not m.offer_open(id):
				return "no such offer"
			if op == "accept":
				if not m.accept(id):
					return "too many open deals"
			elif not m.decline(id):
				return "no such offer"
		"arms_request":
			var m = c.get("arms_market")
			if m == null:
				return "no colony"
			match op:
				"post":
					var it := item_of(cmd.item)
					var why: String = m.can_post(it, int(cmd.count), int(cmd.due_day))
					if why != "":
						return why
					if int(m.post(it, int(cmd.count), int(cmd.due_day), int(cmd.get("max_price", 0)), bool(cmd.get("auto", true)))) < 0:
						return "not posted"
				"cancel":
					if not m.cancel(int(cmd.id)):
						return "no such request"
				"pick":
					if not m.request_open(int(cmd.id)):
						return "no such request"
					if not m.pick(int(cmd.id), int(cmd.row)):
						return "that choice is not open"
				"auto":
					if not m.set_auto(int(cmd.id), bool(cmd.get("on", true))):
						return "no such request"
		"arms_deal":
			var m = c.get("arms_market")
			if m == null or not m.deal_exists(int(cmd.id)):
				return "no such deal"
			if not m.cancel_deal(int(cmd.id)):
				return "too late to cancel (or not late enough)"
		"wall_upgrade":
			var tv = cmd.to
			var tk: int = int(tv) if _num(tv) else Walls.kind_id(String(tv))
			var why: String = c.walls.can_upgrade(int(cmd.x), int(cmd.y), tk, pid)
			if why != "":
				return why
			if c.get("tech") != null and not c.tech.kind_unlocked(Walls.kind_name(tk)):
				return "not researched"
			why = c.walls.upgrade_order(c.stock, int(cmd.x), int(cmd.y), tk, pid)
			if why != "":
				return why
			if c.has_method("wupg_dirty"):
				c.wupg_dirty()
		"wall_upgrade_cancel":
			var why: String = c.walls.upgrade_cancel(c.stock, int(cmd.x), int(cmd.y), pid)
			if why != "":
				return why
			if c.has_method("wupg_dirty"):
				c.wupg_dirty()
		"mine":
			return _lay_mine(c, defences, world, int(cmd.x), int(cmd.y), pid, now)
	return ""

static func _lay_mine(c, defences, world, x: int, y: int, pid: int, now: int) -> String:
	var tx := posmod(x, Defs.WORLD_W)
	if y < 0 or y >= Defs.WORLD_H:
		return "off the map"
	if c.get("tech") != null and not c.tech.has(MINE_TECH):
		return "not researched"
	if defences == null:
		return "no defences"
	if Defs.tile_dist(Vector2i(tx, y), c.home) > Defs.COLONY_RADIUS:
		return "too far from your colony"
	if world != null and not world.passable(tx, y):
		return "the ground there is blocked"
	var why: String = defences.can_add_trap(tx, y)
	if why != "":
		return why
	var a = c.get("arms")
	if a == null or int(a.total(ArmsScr.Arms.LANDMINE)) < Defences.MINE_REARM:
		return "no landmine in the armoury"
	var got: Array = a.take_best(ArmsScr.Arms.LANDMINE, Defences.MINE_REARM)
	why = defences.add_trap(tx, y, pid, now, Defences.TRAP_MINE)
	if why != "":   # can_add_trap passed: unreachable, but never lose the mine
		for row in got:
			a.add(ArmsScr.Arms.LANDMINE, int(row[0]), int(row[1]))
		return why
	return ""
