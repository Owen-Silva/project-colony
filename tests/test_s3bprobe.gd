extends RefCounted
## TEMPORARY probe (lane s3bflake): runs the three flaky s3b scene tests' setups over many world seeds and
## prints why each one fails. Removed before the lane lands.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Industry = preload("res://sim/industry.gd")
const ChunkRenderer = preload("res://game/chunk_renderer.gd")
const S3B = preload("res://tests/test_s3b_chunks.gd")

static func _seeds() -> Array:
	return [1117860461, 1431382115, 1507110001, 450620775, 1822907911, 511624598]

func _main(t):
	var m = load("res://game/main.gd").new()
	m.show_title = false
	var dir := "user://test_tmp/s3bprobe_%d/" % OS.get_process_id()
	m.save_dir = dir + "saves/"
	m.worlds_dir = dir + "worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	m.chunks.async_gen = false
	return m

func _attach(m, sd: int):
	var s = Sim.new()
	s.new_game(sd)
	m._attach(s)
	m.chunks.async_gen = false
	m.chunks._find_colony()
	return s

func _apply(s, cmd: Dictionary) -> void:
	cmd.tick = s.tick
	s.enqueue(cmd)
	s.step()

func scene_test_probe_spent(t) -> void:
	var m = _main(t)
	var bad := 0
	for sd in _seeds():
		var s = _attach(m, sd)
		var r = m.chunks
		var d: Dictionary = S3B._deposit_near(s.world, s.colony.home, 96)
		if d.is_empty():
			print("PROBE spent seed %d: no deposit" % sd)
			continue
		var k: Vector2i = S3B._chunk_of(d.cx, d.cy)
		var why := []
		for p: Vector2i in d.tiles:
			var tk := Defs.tkey(p.x, p.y)
			if S3B._chunk_of(p.x, p.y) != k:
				why.append("tile %s outside chunk %s" % [p, k])
			if s.world.blocked.has(tk):
				var b = s.colony._by_id.get(s.world.blocked[tk])
				why.append("tile %s blocked by %s" % [p, b.kind if b != null else str(s.world.blocked[tk])])
			if s.colony.roads.has(tk):
				why.append("tile %s under road" % p)
		if not why.is_empty():
			bad += 1
		print("PROBE spent seed %d: deposit %d tiles=%d chunk %s home %s %s" % [sd, int(d.id), d.tiles.size(), k, s.colony.home, "OK" if why.is_empty() else "; ".join(why)])
	print("PROBE spent: %d of %d seeds have an undrawable tile" % [bad, _seeds().size()])
	m.queue_free()

static func _find_run(s, h: Vector2i) -> Vector2i:
	for dy in range(-20, 21):
		var y := h.y + dy
		var xe := (floori(float(h.x) / 32.0) + (1 if dy % 2 == 0 else 0)) * 32 - 1
		var ok := true
		for x in range(xe - 2, xe + 4):
			if not Industry.road_ground(s.world, x, y) or Defs.tile_dist(Vector2i(x, y), h) > Defs.COLONY_RADIUS - 2:
				ok = false
				break
		if ok:
			return Vector2i(xe - 2, y)
	return Vector2i(-1, -1)

func scene_test_probe_road(t) -> void:
	var m = _main(t)
	var bad := 0
	for sd in _seeds():
		var s = _attach(m, sd)
		var h: Vector2i = s.colony.home
		var run := _find_run(s, h)
		var edges := []
		for cx in range(floori(float(h.x - Defs.COLONY_RADIUS) / 32.0), floori(float(h.x + Defs.COLONY_RADIUS) / 32.0) + 2):
			edges.append(cx * 32 - 1 - h.x)
		if run.y < 0:
			bad += 1
		if run.y < 0: print("PROBE road seed %d: home %s (x%%32=%d) radius %d run %s; edge dx from home %s" % [sd, h, posmod(h.x, 32), Defs.COLONY_RADIUS, run, edges])
	print("PROBE road: %d of %d seeds find no run" % [bad, _seeds().size()])
	m.queue_free()

static func _snap(r) -> Dictionary:
	var out := {}
	for k in r._live:
		var g0 = r._live[k].get_child(0)
		var g1 = r._live[k].get_child(1)
		out[k] = [g0.queued, g1.queued, g0.items.duplicate(true), g1.items.duplicate(true)]
	return out

func scene_test_probe_idle(t) -> void:
	var m = _main(t)
	var bad := 0
	for sd in _seeds():
		var s = _attach(m, sd)
		var r = m.chunks
		var h: Vector2i = s.colony.home
		_apply(s, Commands.cheat(0, "unlock_tech", ["roads"]))
		_apply(s, Commands.cheat(0, "give", ["stone", 200]))
		var laid := 0
		for y in range(h.y - 10, h.y + 11):
			for x in range(h.x - 10, h.x + 11):
				if laid < 12 and Industry.road_ground(s.world, x, y) and not s.world.blocked.has(Defs.tkey(x, y)):
					_apply(s, Commands.road(0, x, y))
					laid = s.colony.roads.size()
					if laid == 0 and y == h.y:
						print("PROBE idle seed %d: road at %s refused: %s" % [sd, Vector2i(x, y), s.events.back() if not s.events.is_empty() else "-"])
		var cand := 0
		for y in range(h.y - 10, h.y + 11):
			for x in range(h.x - 10, h.x + 11):
				if Industry.road_ground(s.world, x, y) and not s.world.blocked.has(Defs.tkey(x, y)):
					cand += 1
		print("PROBE idle seed %d: home %s roads %d candidates %d tech %s stone %s" % [sd, h, s.colony.roads.size(), cand, s.colony.tech.rule_unlocked("roads"), s.colony.stock if "stock" in s.colony else "?"])
		var c := Vector2((h.x + 0.5) * Defs.TILE_PX, (h.y + 0.5) * Defs.TILE_PX)
		var view := Vector2(1920, 1080)
		for i in 400:
			r.update_view(c.x, c.y, view)
		var live: int = r.loaded_count()
		var a := _snap(r)
		var blk0: Dictionary = s.world.blocked.duplicate()
		var roads0: Dictionary = s.colony.roads.duplicate()
		var mined0: Dictionary = s.colony.mined.duplicate()
		var nb0: int = s.colony.buildings.size()
		for i in 240:
			s.step()
			r.update_view(c.x, c.y, view)
		var b := _snap(r)
		var lines := []
		if r.loaded_count() != live:
			lines.append("loaded %d -> %d" % [live, r.loaded_count()])
		for k in b:
			if not a.has(k):
				lines.append("chunk %s new" % k)
				continue
			for li in 2:
				if b[k][li] != a[k][li]:
					var add := []
					var gone := []
					for it in b[k][2 + li]:
						if not a[k][2 + li].has(it):
							add.append(it)
					for it in a[k][2 + li]:
						if not b[k][2 + li].has(it):
							gone.append(it)
					lines.append("chunk %s layer %d queued +%d; added %s; gone %s" % [k, li, b[k][li] - a[k][li], add.slice(0, 4), gone.slice(0, 4)])
		if not lines.is_empty():
			bad += 1
			var nblk := []
			for tk in s.world.blocked:
				if not blk0.has(tk):
					var bb = s.colony._by_id.get(s.world.blocked[tk])
					nblk.append("%s:%s" % [Defs.key_tile(tk), bb.kind if bb != null else "?"])
			for tk in blk0:
				if not s.world.blocked.has(tk):
					nblk.append("-%s" % Defs.key_tile(tk))
			var nroad := []
			for tk in s.colony.roads:
				if not roads0.has(tk):
					nroad.append(Defs.key_tile(tk))
			for tk in roads0:
				if not s.colony.roads.has(tk):
					nroad.append("-%s" % Defs.key_tile(tk))
			var nmined := []
			for id in s.colony.mined:
				if mined0.get(id, 0) != s.colony.mined[id]:
					nmined.append("%s:%s->%s left %d" % [id, mined0.get(id, 0), s.colony.mined[id], s.colony.deposit_left(int(id))])
			lines.append("buildings %d -> %d; blocked diff %s; roads diff %s; mined diff %s" % [nb0, s.colony.buildings.size(), nblk.slice(0, 8), nroad.slice(0, 8), nmined])
		if not lines.is_empty(): print("PROBE idle seed %d: %s" % [sd, " | ".join(lines)])
	print("PROBE idle: %d of %d seeds re-record" % [bad, _seeds().size()])
	m.queue_free()
