extends SceneTree
## v0.2.3 landing sweep (cloud, headless; reads the sim, changes nothing): how often do gen 2 friends land on one sea,
## before (Player.land_water_on = false: today's landing exactly) and after the water rule?
##
## Per seed and mode: Sim.new_game(seed, -1, -1, 2) lands player 0 (Player.land_point, Sim._ocean_landing); players
## 1..PLAYERS-1 join through Player.pick_landing + Sim.add_player at that spot (as the server's player_join). After
## each landing with k = 2, 3, 4 players, for each R in RS: every home's sea is Player._water_body(home, R) (sea
## labels of Player._ocean_of: connected sure-ocean node groups; lakes and small seas count as no sea, so this is
## conservative) and the k players are CONNECTED at R when every home has one and all are the same sea; NEAR adds
## every pair within SHIP km (Chebyshev, x wraps).
## Times: land_point for player 0 with a cold sea cache, every pick_landing call, the whole new_game.
##
## Args (after --): --seeds=1-25 (or 1,2,5) --players=4 --modes=before,after
## Output: ROW lines (one per seed, mode, k, R), JOIN lines (one per landing), SEEDT lines, then SWEEP lines (this
## shard's totals). Aggregate shards with the ROW / JOIN lines.

const Sim = preload("res://sim/sim.gd")
const Player = preload("res://sim/player.gd")
const Defs = preload("res://sim/defs.gd")
const WorldGen = preload("res://sim/world_gen.gd")
const SaveSystem = preload("res://sim/save_system.gd")

const RS := [64, 128, 160]
const SHIP := 3000

func _initialize() -> void:
	var seeds: Array = []
	var players := 4
	var modes: Array = ["before", "after"]
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--seeds="):
			seeds = _parse_seeds(a.substr(8))
		elif a.begins_with("--players="):
			players = clampi(int(a.substr(10)), 2, 8)
		elif a.begins_with("--modes="):
			modes = Array(a.substr(8).split(","))
		elif a.begins_with("--diag-save="):
			_diag_save(int(a.substr(12)))
			quit(0)
			return
	if seeds.is_empty():
		seeds = _parse_seeds("1-10")
	# totals[mode][k][R] = [connected, near]; worst ms per mode
	var tot := {}
	var worst := {}
	var worst_p0 := {}
	var fallbacks := {}
	for m: String in modes:
		tot[m] = {}
		for k in range(2, players + 1):
			tot[m][k] = {}
			for r: int in RS:
				tot[m][k][r] = [0, 0]
		worst[m] = 0.0
		worst_p0[m] = 0.0
		fallbacks[m] = 0
	for sd: int in seeds:
		for m: String in modes:
			Player.land_water_on = m == "after"
			Player._ocean_cache.clear()
			Player._coast_cache.clear()
			Player.prof_on = true
			Player.prof.clear()
			var t0 := Time.get_ticks_usec()
			var p0 := Player.land_point(sd, 0)
			var p0_ms := (Time.get_ticks_usec() - t0) / 1000.0
			t0 = Time.get_ticks_usec()
			var s = Sim.new()
			s.new_game(sd, -1, -1, 2)
			var ng_ms := (Time.get_ticks_usec() - t0) / 1000.0
			worst_p0[m] = maxf(worst_p0[m], p0_ms)
			print("SEEDT %s %d p0_ms=%.1f new_game_ms=%.1f start=%d,%d home=%d,%d" % [m, sd, p0_ms, ng_ms, p0.x, p0.y,
					s.players[0].colony.home.x, s.players[0].colony.home.y])
			print("NPROF %s %d %s" % [m, sd, _prof_txt()])
			var homes: Array = [s.players[0].colony.home]
			var oc0 := Player._ocean_of(s.world.gen)
			var b0 := Player._water_body(s, {}, homes[0], Player.LAND_WATER_REACH)
			print("P0SEA %s %d sea=%d big=%d on_big=%d" % [m, sd, b0, oc0[2], int(b0 >= 0 and b0 == oc0[2])])
			for pid in range(1, players):
				Player.prof.clear()
				var gc0: int = s.world.gen_count
				t0 = Time.get_ticks_usec()
				var spot := Player.pick_landing(s, pid)
				var ms := (Time.get_ticks_usec() - t0) / 1000.0
				print("JPROF %s %d p%d chunks=%d %s" % [m, sd, pid, s.world.gen_count - gc0, _prof_txt()])
				worst[m] = maxf(worst[m], ms)
				var mode := Player.last_land_mode
				if m == "after" and mode != "water":
					fallbacks[m] += 1
				print("JOIN %s %d p%d ms=%.1f mode=%s floods=%d pops=%d at=%d,%d why=%s" % [m, sd, pid, ms, mode,
						Player.last_land_floods, Player.last_land_pops, spot.x, spot.y, Player.last_land_why])
				if spot.x < 0:
					break
				var pl = s.add_player("P%d" % pid, "Free Folk", pid % 8, spot)
				if pl == null or pl.colony == null:
					break
				homes.append(pl.colony.home)
				var k := homes.size()
				for r: int in RS:
					var memo := {}
					var lab := -2
					var conn := true
					for h: Vector2i in homes:
						var b := Player._water_body(s, memo, h, r)
						if b < 0 or (lab != -2 and b != lab):
							conn = false
						lab = b
					var near := conn
					if near:
						for i in homes.size():
							for j in range(i + 1, homes.size()):
								var a: Vector2i = homes[i]
								var c: Vector2i = homes[j]
								if maxi(absi(Defs.wrap_dx(a.x, c.x)), absi(a.y - c.y)) > SHIP:
									near = false
					print("ROW %s %d k=%d R=%d conn=%d near=%d" % [m, sd, k, r, int(conn), int(near)])
					if conn:
						tot[m][k][r][0] += 1
					if near:
						tot[m][k][r][1] += 1
	Player.land_water_on = true
	var n := seeds.size()
	for m: String in modes:
		for k in range(2, players + 1):
			var parts: Array = []
			for r: int in RS:
				var cn: int = tot[m][k][r][0]
				var nr: int = tot[m][k][r][1]
				parts.append("R%d conn %d/%d near %d/%d" % [r, cn, n, nr, n])
			print("SWEEP %s k=%d %s" % [m, k, " | ".join(parts)])
		print("SWEEP %s worst pick_landing ms=%.1f worst land_point ms=%.1f fallbacks=%d" % [m, worst[m], worst_p0[m],
				fallbacks[m]])
	quit(0)

## Player.prof as "part=ms/calls ..." (sorted by part), for the JPROF / NPROF lines.
static func _prof_txt() -> String:
	var keys: Array = Player.prof.keys()
	keys.sort()
	var parts: Array = []
	for k: String in keys:
		var e: Array = Player.prof[k]
		parts.append("%s=%.1f/%d" % [k, e[0] / 1000.0, e[1]])
	return " ".join(parts)

static func _parse_seeds(txt: String) -> Array:
	var out: Array = []
	for part: String in txt.split(","):
		if part.contains("-"):
			var ab := part.split("-")
			for v in range(int(ab[0]), int(ab[1]) + 1):
				out.append(v)
		elif part != "":
			out.append(int(part))
	return out

## --diag-save=SEED: tests/test_biomes_gen.gd test_biomes_gen2_save's old-save digest (generator terrain and biome
## on a 1200-tile grid round home, v6 save loaded vs WorldGen.new(seed, 2)), before and after, as is and with the
## loaded world's civ_sites (AI settlement clearings) copied onto the reference: is a digest gap the generator or
## the clearings?
func _diag_save(sd: int) -> void:
	for m: String in ["before", "after"]:
		Player.land_water_on = m == "after"
		var s = Sim.new()
		s.new_game(sd, -1, -1, 2)
		var hx: int = s.hero_x / Defs.SUB
		var hy: int = s.hero_y / Defs.SUB
		var d: Dictionary = JSON.parse_string(SaveSystem.to_json(s, 1))
		d["version"] = 6
		d["sim"].erase("biomes")
		var s5 = Sim.new()
		var err := SaveSystem.from_json(JSON.stringify(d, "", true, true), s5)
		var ref = WorldGen.new(s.seed, 2)
		var near := 0
		for k in s5.world.gen.civ_sites:
			var cx: int = (int(k) % Defs.WORLD_WIDTH_CHUNKS) * Defs.CHUNK_SIZE
			var cy: int = (int(k) / Defs.WORLD_WIDTH_CHUNKS) * Defs.CHUNK_SIZE
			if absi(Defs.wrap_dx(hx, cx)) <= 600 + Defs.CHUNK_SIZE and absi(hy - cy) <= 600 + Defs.CHUNK_SIZE:
				near += 1
		var a0 := _digest(s5.world.gen, hx, hy)
		var b0 := _digest(ref, hx, hy)
		ref.civ_sites = s5.world.gen.civ_sites
		var b1 := _digest(ref, hx, hy)
		print("DIAGSAVE %s seed %d err=%s home %d,%d civ chunks %d (near home %d) loaded %s ref %s same=%d | ref+civ %s same=%d"
				% [m, sd, err, hx, hy, s5.world.gen.civ_sites.size(), near, a0, b0, int(a0 == b0), b1, int(a0 == b1)])
	Player.land_water_on = true

func _digest(g, hx: int, hy: int) -> String:
	var h := HashingContext.new()
	h.start(HashingContext.HASH_MD5)
	for y in range(hy - 600, hy + 601, 12):
		var r := PackedByteArray()
		for x in range(hx - 600, hx + 601, 12):
			r.append(g.terrain_at(x, y))
			r.append(g.biome_at(x, y))
		h.update(r)
	return h.finish().hex_encode()
