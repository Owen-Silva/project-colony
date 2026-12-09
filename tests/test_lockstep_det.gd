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

static func _bad_leaves(v, path: String, out: Array) -> void:
	if out.size() >= 8:
		return
	match typeof(v):
		TYPE_FLOAT:
			out.append("%s = float %s" % [path, str(v)])
		TYPE_OBJECT, TYPE_CALLABLE, TYPE_SIGNAL, TYPE_RID:
			out.append("%s = %s" % [path, type_string(typeof(v))])
		TYPE_DICTIONARY:
			for k in v:
				_bad_leaves(v[k], "%s.%s" % [path, str(k)], out)
		TYPE_ARRAY:
			for i in v.size():
				_bad_leaves(v[i], "%s[%d]" % [path, i], out)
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
	_bad_leaves(s.to_dict(), "to_dict", bad)
	t.check(bad.is_empty(), "saved state holds no floats/objects: %s" % str(bad))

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
