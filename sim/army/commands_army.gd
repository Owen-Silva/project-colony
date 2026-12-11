extends RefCounted
## Army command constructors and validators (stage 5, lane A1). Every army change goes through
## sim.enqueue(cmd) -> Sim._apply -> Army.apply_command, like every other command (lockstep-safe).
## Coordinates are TILES. Ints survive JSON as floats; apply_command casts every field with int().
## Lanes A2-A5 add their commands here (recruit, discharge, wall, gate_lock, set_wage, alert, set_make)
## through the lead, with a matching branch in Army.apply_command.

const AD = preload("res://sim/army/army_defs.gd")

const TYPES := ["army_order", "army_focus", "squad_set", "army_spawn"]
const ORDER_OPS := ["idle", "move", "engage", "hold", "attack", "retreat", "stop", "patrol", "guard", "fire_area"]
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
			if (op == "move" or op == "engage" or op == "patrol" or op == "guard" or op == "fire_area") and int(cmd.get("x", -1)) < 0:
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
	var st: int = army.state[u]
	if st == AD.St.DOWNED or st == AD.St.ROUT:
		return "that soldier cannot climb in now"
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
		army._occ_dec(ok)
		army._occ_inc(nk, int(army.faction[u]))
		army.tk[u] = nk
		army.elev[u] = army.los.elev(tx, ty)
		army.conc[u] = army.los.conceal(tx, ty)
	army.x[u] = px
	army.y[u] = py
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
