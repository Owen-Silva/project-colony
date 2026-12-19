extends SceneTree
## Lane navy-n12: create the navy soak's world on a COASTAL seed.
##   godot --headless --path . -s tools/qa/navy_soak_world.gd -- --create=<name>
## Tries seeds in order. For each one it lands the world the way the server does (Sim.new + new_game(seed, -1, -1,
## GEN_GAME)), lands a second player the way a joining friend lands (add_player -> Player.pick_landing), opens every
## tech on both colonies (the soak's admin turns the sandbox on, which does the same) and asks the real placement
## check (placement_error_for) where a dock and an airport could go near each home, scanning like the driver does
## (rings 2..33, even parity, 10 tiles between two ports). A seed is good when BOTH players have 2 dock spots on the
## same water body (a boat freight line between own ports) and 2 airport spots (an air freight line).
## The first good seed wins, else the best score. Prints "NAVYWORLD ..." lines (one per seed, then the pick and why),
## creates the world with WorldStore like tools/server_join_check.gd and prints "CHECK WORLD <id>".
## Tick 0 only: a friend who joins later can land elsewhere (AI civs grow), so the soak logs what it really got.

const WorldStore = preload("res://game/world_store.gd")
const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const WaterRoute = preload("res://sim/transport/water_route.gd")

var errs := {}                 # placement refusal -> count (the last player's scan, for the NAVYWORLD line)

const SEEDS := [424242, 515151, 727272, 131313, 909090, 246810, 112358, 314159]

func _initialize() -> void:
	var name := ""
	for a in OS.get_cmdline_user_args():
		var s := String(a)
		if s.begins_with("--create="):
			name = s.substr(9)
	if name == "":
		print("CHECK BAD usage: --create=<name>")
		quit(1)
		return
	var best_seed: int = SEEDS[0]
	var best_score := -1
	var best_why := "no seed scored"
	for sd in SEEDS:
		var r := _score(sd)
		print("NAVYWORLD seed=%d score=%d %s" % [sd, int(r.score), String(r.why)])
		if int(r.score) > best_score:
			best_score = int(r.score)
			best_seed = sd
			best_why = String(r.why)
		if bool(r.good):
			break
	print("NAVYWORLD pick seed=%d score=%d why=%s" % [best_seed, best_score, best_why])
	var meta: Dictionary = WorldStore.new().create_world(name, best_seed, 1, "")
	if meta.is_empty():
		print("CHECK BAD could not create the world")
		quit(1)
		return
	print("CHECK WORLD %s" % meta.id)
	quit(0)

func _score(sd: int) -> Dictionary:
	var s = Sim.new()
	s.new_game(sd, -1, -1, Sim.GEN_GAME)
	var p1 = s.add_player("Friend1", "", 1)
	if p1 == null:
		return {"score": 0, "good": false, "why": "p1 could not land"}
	var why: Array = []
	var score := 0
	var good := true
	for pid in 2:
		var c = s.players[pid].colony
		c.tech.unlock_all(true)
		for id in ["boatbuilding", "seafaring", "aviation", "naval_yards", "shipbuilding_heavy", "radar_aa"]:
			c.tech.unlock(id)   # unlock_all skips the transport / navy nodes (the driver sends the same unlock_tech cheats)
		var docks := _spots(s, pid, "dock", 4)
		var airs := _spots(s, pid, "airport", 2)
		var comps := {}
		var pair := false
		for d in docks:
			var k := _water_comp(s, d)
			if k == -1:
				continue
			if comps.has(k):
				pair = true
			comps[k] = true
		score += mini(docks.size(), 3) + mini(airs.size(), 2) * 2 + (4 if pair else 0)
		if not pair or airs.size() < 2:
			good = false
		var water := 0
		for dy in range(-20, 21):
			for dx in range(-20, 21):
				if s.world.tile(Defs.wrap_x(c.home.x + dx), c.home.y + dy) == Defs.Terrain.WATER:
					water += 1
		var top: Array = []
		for e in errs:
			top.append([int(errs[e]), String(e)])
		top.sort()
		top.reverse()
		why.append("p%d home=%d,%d water20=%d docks=%d same_water=%s airports=%d errs=%s" % [pid, c.home.x, c.home.y, water,
			docks.size(), str(pair), airs.size(), str(top.slice(0, 4))])
		errs.clear()
	if good:
		score += 100
	return {"score": score, "good": good, "why": "|".join(why)}

func _spots(s, pid: int, kind: String, want: int) -> Array:
	var home: Vector2i = s.players[pid].colony.home
	var got: Array = []
	for d in range(2, 34):
		for dy in range(-d, d + 1):
			for dx in range(-d, d + 1):
				if maxi(absi(dx), absi(dy)) != d or (dx + dy) % 2 != 0:
					continue
				var t := Vector2i(Defs.wrap_x(home.x + dx), home.y + dy)
				if t.y < 1 or t.y >= Defs.WORLD_H - 1:
					continue
				var near := false
				for o in got:
					if Defs.tile_dist(o, t) < 10:
						near = true
						break
				if near:
					continue
				var e: String = s.placement_error_for(kind, t.x, t.y, pid)
				if e != "":
					var ek := kind + ":" + e.left(50)
					errs[ek] = int(errs.get(ek, 0)) + 1
				if e == "":
					got.append(t)
					if got.size() >= want:
						return got
	return got

func _water_comp(s, t: Vector2i) -> int:
	for r in range(1, 4):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var k := WaterRoute.component_of(s.world, Vector2i(Defs.wrap_x(t.x + dx), t.y + dy))
				if k != -1:
					return k
	return -1
