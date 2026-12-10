extends RefCounted
## Lane lockstep-audit: determinism checks for lockstep multiplayer (every machine runs the same sim from the same
## save; only commands travel; a state hash catches desyncs). Pure tests, no nodes.
##
## - two independent runs of one seed end in the same state (state_hash and the whole saved state);
## - a run whose caches are disturbed the way another player's VIEW disturbs them (chunks generated / evicted around
##   a different camera, deposit cells, Pathfind's static component labels, the colony's reach memos, the UI's read
##   queries) ends in the same state as an undisturbed run;
## - a save -> load at a tick plays on like the unbroken run (single-player save/load parity; the join protocol);
## - saved and hashed state holds no floats and no Objects (JSON / hash() stay exact and machine-independent);
## - fingerprints printed for cross-OS comparison (`LOCKSTEP fp ...`): raw WorldGen terrain (pinned: the cloud suite
##   runs on Linux, so a Windows/Linux difference in FastNoiseLite or sin/cos fails it there), raw noise float bits,
##   and a short town run's full-state md5 (printed only).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const WorldGen = preload("res://sim/world_gen.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const Orders = preload("res://sim/orders.gd")
const AD = preload("res://sim/army/army_defs.gd")
const CA = preload("res://sim/army/commands_army.gd")

const SEED := 4242
## 80 s of game time on a developed, chartered town with a skirmish beside it. COLONY_LOCKSTEP_TICKS=N runs longer
## (cloud soaks: e.g. 54000 = 3 game days, nights, storms, dawns).
var TICKS := maxi(600, int(OS.get_environment("COLONY_LOCKSTEP_TICKS"))) if OS.get_environment("COLONY_LOCKSTEP_TICKS") != "" else 2400
const CHECK_EVERY := 600
## md5 of 48 raw WorldGen chunks (no settlements) for seed 77, made on Windows x86-64 (Godot 4.7.2). If world
## generation is changed on purpose, update it; if it differs on another OS only, terrain is not cross-platform.
const TERRAIN_FP := "d0d9ed26b67bbe70629f6006d11d75ce"

static func _town(sd: int):
	var s = Sim.new()
	s.new_game(sd)
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
	Sandbox.setup_new(s, "town", true)
	# A skirmish 40 tiles east of the crate (army rows, squads, combat, morale in the state too).
	var ax: int = posmod(s.colony.home.x + 40, Defs.WORLD_W)
	var ay: int = s.colony.home.y
	s.enqueue(CA.army_spawn(0, "militia", AD.Faction.PLAYER, ax, ay, 5))
	s.enqueue(CA.army_spawn(0, "bandit_thug", AD.Faction.BANDIT, ax + 7, ay, 5))
	s.enqueue(CA.squad_set(0, 0, "stance", AD.Stance.AGGRESSIVE))
	s.enqueue(CA.squad_set(0, 1, "stance", AD.Stance.AGGRESSIVE))
	s.enqueue(CA.army_order(0, [0], "engage", ax + 7, ay))
	s.enqueue(CA.army_order(0, [1], "engage", ax, ay))
	return s

## The whole saved state (what a joining machine receives), canonical: sorted-key JSON.
static func _full(s) -> String:
	return JSON.stringify(s.to_dict(), "", true).md5_text()

## Same tiny LCG on every machine: the "other player's view" below must itself be reproducible.
class Lcg:
	var v := 12345
	func next(n: int) -> int:
		v = (v * 1103515245 + 12345) & 0x7fffffff
		return v % maxi(1, n)

## What another machine's view/UI does to shared caches and read paths, without commands.
static func _disturb(s, r: Lcg, hard: bool) -> void:
	var w = s.world
	var c = s.colony
	var h: Vector2i = c.home
	# A camera elsewhere: chunks generated into the World cache (and, hard, the cache evicted wholesale).
	for i in 3:
		var cx := posmod(h.x / Defs.CHUNK_SIZE + r.next(41) - 20, Defs.WORLD_WIDTH_CHUNKS)
		var cy := clampi(h.y / Defs.CHUNK_SIZE + r.next(21) - 10, 0, Defs.WORLD_HEIGHT_CHUNKS - 1)
		w.get_chunk(cx, cy)
		w.tile(cx * Defs.CHUNK_SIZE + r.next(32), cy * Defs.CHUNK_SIZE + r.next(32))
	w.deposits_in_rect(h.x - 60 + r.next(40), h.y - 60 + r.next(40), 80, 80)
	if hard:
		SaveSystem.to_json(s, 1)          # one machine autosaves (wall-clock: 180 real s) where another doesn't
		s.state_hash()                    # a debug overlay / desync check run on one machine only
		w._cache.clear()
		w._dep_cache.clear()
		Pathfind._ow = -1                 # the static component labels start over (another call history)
		c._reach_memo.clear()
		c._reach_area_memo.clear()
		c._gcand.clear()
	# UI read queries (ghost, building panel, HUD, map, trade/civ panels).
	var kinds: Array = Defs.BUILD_ORDER
	for i in 4:
		var x := h.x - 25 + r.next(50)
		var y := h.y - 25 + r.next(50)
		if not kinds.is_empty():
			s.placement_error(String(kinds[r.next(kinds.size())]), x, y)
		s.can_hero_gather(Vector2i(x, y))
		Orders.gatherable(c, Defs.tkey(posmod(x, Defs.WORLD_W), y))
		w.deposit_id_at(x, y)
	c.capacity()
	c.stock_total()
	for b in c.buildings:
		c.building(int(b.id))
		break
	s.orders.idle_count(c)
	s.orders.workers_by_area(c)
	if s.trade != null:
		s.trade.any_met()
		s.trade.keep_of(c, 0)
	if s.civs != null:
		for st in s.civs.settlements_in_rect(h.x - 400, h.y - 200, 800, 400):
			if typeof(st) == TYPE_DICTIONARY and st.has("id"):
				s.civs.layout(int(st.id))
			break
	# A path query from the hero toward home (non-full component checks spend label budget, move serials).
	Pathfind.connected(w, s.hero_tile(), {Defs.tkey(posmod(h.x, Defs.WORLD_W), h.y): true})

func test_lockstep_two_runs_same_state(t) -> void:
	var a = _town(SEED)
	var b = _town(SEED)
	var ok := true
	for i in TICKS:
		a.step()
		b.step()                          # interleaved: the static Pathfind caches flip between the two worlds
		if (i + 1) % CHECK_EVERY == 0 and a.state_hash() != b.state_hash():
			ok = false
			t.check(false, "state_hash differs at tick %d" % a.tick)
			break
	print("LOCKSTEP two runs: %d ticks, day %d, pop %d, end state_hash %d" % [TICKS, a.day, a.colony.population(), a.state_hash()])
	t.check(ok and _full(a) == _full(b), "two runs of one seed: same full saved state after %d ticks" % TICKS)

func test_lockstep_view_disturbance_changes_nothing(t) -> void:
	var a = _town(SEED + 1)
	for i in TICKS:
		a.step()
	var b = _town(SEED + 1)
	var r := Lcg.new()
	for i in TICKS:
		if i % 7 == 0:
			_disturb(b, r, i % 140 == 0)
		b.step()
	t.check(a.state_hash() == b.state_hash(), "a disturbed view (caches, read queries) leaves state_hash alone")
	t.check(_full(a) == _full(b), "a disturbed view leaves the whole saved state alone")

func test_lockstep_save_load_plays_on(t) -> void:
	var a = _town(SEED + 2)
	for i in TICKS / 2:
		a.step()
	var b = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_json(a, 1), b) == "", "mid-run save loads")
	t.check(a.state_hash() == b.state_hash(), "state_hash right after the load == before the save")
	for i in TICKS / 2:
		a.step()
		b.step()
	t.check(a.state_hash() == b.state_hash(), "a loaded game plays on like the unbroken run (state_hash)")
	t.check(_full(a) == _full(b), "a loaded game plays on like the unbroken run (whole saved state)")
	# The join protocol: two machines doing the same round trip at the same tick stay equal.
	var c = Sim.new()
	SaveSystem.from_json(SaveSystem.to_json(b, 1), c)
	var d = Sim.new()
	SaveSystem.from_json(SaveSystem.to_json(b, 1), d)
	for i in 300:
		c.step()
		d.step()
	t.check(_full(c) == _full(d), "two machines joining from one save stay equal")

static func _bad_leaves(v, path: String, out: Array, big := false) -> void:
	if out.size() >= 8:
		return
	match typeof(v):
		TYPE_FLOAT:
			out.append("%s = float %s" % [path, str(v)])
		TYPE_INT:
			if big and int(float(v)) != v:     # JSON numbers are doubles: this would come back rounded after a load
				out.append("%s = int %d not exact as a double" % [path, v])
		TYPE_OBJECT, TYPE_CALLABLE, TYPE_SIGNAL, TYPE_RID:
			out.append("%s = %s" % [path, type_string(typeof(v))])
		TYPE_DICTIONARY:
			for k in v:
				_bad_leaves(v[k], "%s.%s" % [path, str(k)], out, big)
		TYPE_ARRAY:
			for i in v.size():
				_bad_leaves(v[i], "%s[%d]" % [path, i], out, big)
		TYPE_PACKED_FLOAT32_ARRAY, TYPE_PACKED_FLOAT64_ARRAY, TYPE_VECTOR2, TYPE_VECTOR3:
			out.append("%s = %s" % [path, type_string(typeof(v))])

func test_lockstep_state_is_exact_data(t) -> void:
	var s = _town(SEED + 3)
	for i in 600:
		s.step()
	var bad: Array = []
	_bad_leaves(s.state_array(), "state_array", bad)
	t.check(bad.is_empty(), "hashed state holds only ints/strings/bools/packed ints: %s" % str(bad))
	bad.clear()
	_bad_leaves(s.to_dict(), "to_dict", bad, true)
	t.check(bad.is_empty(), "saved state holds no floats/objects/ints a double rounds: %s" % str(bad))

func test_lockstep_fingerprints(t) -> void:
	var g = WorldGen.new(77)
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_MD5)
	var noise := PackedFloat64Array()
	var cyn := Defs.WORLD_HEIGHT_CHUNKS
	for i in 48:
		var cx := (i * 7919) % Defs.WORLD_WIDTH_CHUNKS
		var cy := (i * 31) % cyn
		ctx.update(g.generate_chunk(cx, cy))
		noise.append(g.elevation_at(cx * Defs.CHUNK_SIZE + i, cy * Defs.CHUNK_SIZE + 3))
	var tfp := ctx.finish().hex_encode()
	var nfp := noise.to_byte_array().hex_encode().md5_text()
	var s = _town(SEED + 4)
	for i in 900:
		s.step()
	print("LOCKSTEP rich econ=%s pop=%d buildings=%d civs=%d trade=%s families=%s army_rows=%d" % [
		s.colony.econ != null and s.colony.econ.chartered(), s.colony.population(), s.colony.buildings.size(),
		(s.civs.to_save().get("civs", []) as Array).size(), s.trade.has_state(), s.families.has_state(), s.army.live])
	print("LOCKSTEP fp terrain=%s noise=%s sim900=%s state_hash=%d os=%s" % [tfp, nfp, _full(s), s.state_hash(),
		OS.get_name()])
	t.check(TERRAIN_FP == "pin-me" or tfp == TERRAIN_FP, "raw terrain fingerprint %s == pinned %s" % [tfp, TERRAIN_FP])

## A big melee 100 tiles east of the hero (12 v 12, two squads a side so units die with several attackers on them).
static func _melee(sd: int):
	var s = Sim.new()
	s.new_game(sd)
	var ax: int = posmod(s.hero_x / Defs.SUB + 100, Defs.WORLD_W)
	var ay: int = s.hero_y / Defs.SUB
	for yy in range(-16, 17):
		for xx in range(-16, 17):
			s.world.set_tile(posmod(ax + 3 + xx, Defs.WORLD_W), ay + yy, Defs.Terrain.GRASS)
	s.enqueue(CA.army_spawn(0, "militia", AD.Faction.PLAYER, ax, ay - 2, 6))
	s.enqueue(CA.army_spawn(0, "militia", AD.Faction.PLAYER, ax, ay + 2, 6))
	s.enqueue(CA.army_spawn(0, "bandit_thug", AD.Faction.BANDIT, ax + 7, ay - 2, 6))
	s.enqueue(CA.army_spawn(0, "bandit_thug", AD.Faction.BANDIT, ax + 7, ay + 2, 6))
	for sq in 4:
		s.enqueue(CA.squad_set(0, sq, "stance", AD.Stance.AGGRESSIVE))
	s.enqueue(CA.army_order(0, [0, 1], "engage", ax + 7, ay))
	s.enqueue(CA.army_order(0, [2, 3], "engage", ax, ay))
	return s

## Army: a game saved mid-fight and loaded plays on like the unbroken one (the spatial chains are rebuilt in id
## order on load, so nothing may depend on chain order: Army._clear_attackers used to think in it).
func test_lockstep_army_save_load_mid_melee(t) -> void:
	for sd in [SEED, SEED + 7, SEED + 13]:
		var a = _melee(sd)
		var saves: Array = []
		for i in 900:
			a.step()
			if i % 45 == 44 and a.army.live > 0:
				saves.append(JSON.parse_string(JSON.stringify(a.to_dict())))
		var end_hash: int = a.state_hash()
		var bad := 0
		var first := -1
		for d in saves:
			var c = Sim.new()
			c.from_dict(d)
			while c.tick < a.tick:
				c.step()
			if c.state_hash() != end_hash:
				bad += 1
				if first < 0:
					first = int(d.tick)
		t.check(saves.size() >= 3, "seed %d: the melee lasted: %d mid-fight saves" % [sd, saves.size()])
		t.check(bad == 0, "seed %d: %d of %d mid-melee saves play on differently (first saved at tick %d)" % [sd, bad,
			saves.size(), first])

## Orders: a town whose colonists are all ordered to clear a 30x30 area. A save at any tick of the first orders
## plays on like the unbroken game (sliced searches are saved as `pr`; a found path waits in Orders._ready).
func test_lockstep_orders_save_load(t) -> void:
	var a = _town(SEED + 5)
	for i in 30:
		a.step()
	var ids: Array = []
	for g in a.colony.agents:
		ids.append(int(g.id))
	var h: Vector2i = a.colony.home
	a.enqueue(Commands.order(a.tick, "area", ids, h.x - 15, h.y + 6, h.x + 15, h.y + 36))
	var saves: Array = []
	var ready_ticks := 0
	for i in 240:
		a.step()
		if not a.orders._ready.is_empty():
			ready_ticks += 1
		if i % 10 == 0 or not a.orders._ready.is_empty():
			saves.append(SaveSystem.to_json(a, 1))
	for i in 300:
		a.step()
	var bad := 0
	var first := -1
	for j in saves:
		var c = Sim.new()
		SaveSystem.from_json(j, c)
		var t0: int = c.tick
		while c.tick < a.tick:
			c.step()
		if c.state_hash() != a.state_hash():
			bad += 1
			if first < 0:
				first = t0
	print("LOCKSTEP orders: %d saves, %d ticks ended with a found path waiting, order areas %d" % [saves.size(),
		ready_ticks, a.orders.areas.size()])
	t.check(bad == 0, "%d of %d saves during the first orders play on differently (first at tick %d)" % [bad,
		saves.size(), first])

## Commands that crossed a JSON wire (numbers come back as floats) change the game exactly like the originals,
## for the netcode's sake: orders (agent ids), placement, workers, roads, research, waypoints, army spawn / squad
## settings (a rally [x, y] array) / orders. One machine applies the originals, the other the JSON copies.
func test_lockstep_json_commands_same_game(t) -> void:
	var a = _town(SEED + 6)
	var b = _town(SEED + 6)
	for i in 30:
		a.step()
		b.step()
	var c = a.colony
	var h: Vector2i = c.home
	var ids: Array = []
	for g in c.agents:
		ids.append(int(g.id))
	var wb := -1
	for bd in c.buildings:
		if bd.done and int(Defs.bdef(bd.kind).get("cap", 0)) > 1:
			wb = int(bd.id)
	var tk: int = a.tick
	var ax: int = posmod(h.x - 40, Defs.WORLD_W)
	var cmds: Array = [
		Commands.order(tk, "area", ids.slice(0, ids.size() / 2), h.x - 12, h.y + 8, h.x + 12, h.y + 30),
		Commands.set_workers(tk, wb, 1),
		Commands.place(tk, "house", h.x + 14, h.y - 14),
		Commands.road(tk, h.x - 3, h.y + 4, h.x + 9, h.y + 4),
		Commands.research_set(tk, String(preload("res://sim/tech.gd").NODES[0].id)),
		Commands.waypoint_add(tk, h.x + 30, h.y, "Ford", 2),
		CA.army_spawn(tk, "militia", AD.Faction.PLAYER, ax, h.y, 4),
		CA.army_spawn(tk, "bandit_thug", AD.Faction.BANDIT, ax - 6, h.y, 4),
		CA.squad_set(tk, 0, "rally", [ax + 2, h.y + 2]),
		CA.army_order(tk, [0], "engage", ax - 6, h.y),
		CA.army_order(tk, [1], "engage", ax, h.y),
	]
	for cmd in cmds:
		a.enqueue(cmd.duplicate(true))
		b.enqueue(JSON.parse_string(JSON.stringify(cmd)))
	var first := -1
	for i in 900:
		a.step()
		b.step()
		if first < 0 and i % 30 == 29 and a.state_hash() != b.state_hash():
			first = a.tick
	print("LOCKSTEP json cmds: areas %d buildings %d army %d roads %d research '%s' waypoints %d workers %d" % [
		a.orders.areas.size(), c.buildings.size(), a.army.live, c.roads.size(), c.tech.current,
		a.explore.waypoints.size(), int(c.building(wb).workers) if wb > 0 else -1])
	t.check(first < 0 and _full(a) == _full(b), "JSON-decoded commands play like the originals (first difference at tick %d)" % first)
