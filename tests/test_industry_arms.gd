extends RefCounted
## v0.2.1 L12: menu workshops ("crafts" rows) in sim/industry.gd. A public smithy fills the public
## arms order queue from the public stockpile into the armoury at Arms.grade_for; a family workshop
## fills its ArmsMarket deal (made); tech-locked rows are skipped; a short input waits and says so,
## then resumes; single-"craft" buildings keep the old path; Res-row rotation; same seed, same hash.
## Pure sim. The tests swap in their own colony.arms / colony.arms_market (real fields since L5).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Industry = preload("res://sim/industry.gd")
const ArmsScr = preload("res://sim/army/arms.gd")
const MarketScr = preload("res://sim/army/arms_market.gd")
const R = Defs.Res
const D = Defs.Difficulty
const A = ArmsScr.Arms

const SEED := 1

# --- Helpers (as tests/test_stage3_sim.gd) ----------------------------------------------------

func _sim(techs: Array = []):
	var s = Sim.new()
	s.new_game(SEED)
	s.enqueue(Commands.set_difficulty(0, D.PEACEFUL))
	s.step()
	for id in techs:
		_cheat(s, "unlock_tech", [id])
	return s

func _steps(s, n: int) -> void:
	for i in n:
		if s.day_time > Defs.NIGHT_START - Defs.DUSK_CALL - 600:
			s.enqueue(Commands.cheat(s.tick, "time_set", ["day"]))
		s.step()

func _cheat(s, name: String, args: Array = []) -> void:
	s.enqueue(Commands.cheat(s.tick, name, args))
	s.step()

func _cmd(s, cmd: Dictionary) -> void:
	s.enqueue(cmd)
	s.step()

func _clear(s, x: int, y: int, w: int, h: int, ht: Vector2i) -> bool:
	var c = s.colony
	for oy in h:
		for ox in w:
			var p := Vector2i(posmod(x + ox, Defs.WORLD_W), y + oy)
			if not s.world.passable(p.x, p.y) or c.is_road(p.x, p.y):
				return false
			if Defs.tile_dist(p, c.home) > Defs.COLONY_RADIUS - 2 or Defs.tile_dist(p, ht) <= 3:
				return false
	return true

func _build(t, s, kind: String) -> int:
	var c = s.colony
	var sz: Vector2i = Defs.bdef(kind).size
	var n: Vector2i = c.home + Vector2i(10, 0)
	var ht: Vector2i = s.hero_tile()
	for r in range(0, 40):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				if not _clear(s, n.x + dx - 1, n.y + dy - 1, sz.x + 2, sz.y + 2, ht):
					continue
				var x := posmod(n.x + dx, Defs.WORLD_W)
				var y := n.y + dy
				if s.placement_error(kind, x, y) != "":
					continue
				var id: int = c.next_id
				_cmd(s, Commands.place(s.tick, kind, x, y))
				var b = c.building(id)
				t.check(b != null and b.kind == kind, "%s not placed" % kind)
				if b == null:
					return 0
				c.debug_complete(id)
				return id
	t.check(false, "no spot for %s" % kind)
	return 0

func _attach(c, key: String, v) -> void:
	c.set(key, v)                      # colony.arms / colony.arms_market are real fields since L5

func _armoury(c):
	var arms = ArmsScr.new()
	_attach(c, "arms", arms)
	return arms

## A smithy, staffed by one, with the public armoury attached.
func _smithy(t, s) -> Dictionary:
	var c = s.colony
	var arms = _armoury(c)
	var id := _build(t, s, "smithy")
	_cmd(s, Commands.set_workers(s.tick, id, 1))
	return {"id": id, "arms": arms}

# --- Tests ----------------------------------------------------------------------------------------------

func test_l12_public_smithy_fills_the_queue_into_the_armoury(t) -> void:
	var s = _sim(["armoury"])
	var c = s.colony
	var w := _smithy(t, s)
	var arms = w.arms
	var id: int = w.id
	t.check(id > 0 and Industry.uses_crafts(Defs.bdef("smithy")), "smithy runs on its crafts menu")
	_cheat(s, "give", ["iron", 6])
	var iron0: int = c.stock[R.IRON]
	arms.queue_add(A.SWORD, 2)
	_steps(s, 2400)
	var g := ArmsScr.grade_for(c, id)
	t.check(arms.count(A.SWORD, g) == 2, "2 swords at grade %d in the armoury, got %d (total %d)" % [g, arms.count(A.SWORD, g), arms.total(A.SWORD)])
	t.check(arms.queue_size() == 0, "the order is filled and gone, %d rows left" % arms.queue_size())
	var b = c.building(id)
	t.check(iron0 - c.stock[R.IRON] - b.inp[R.IRON] == 4, "2 swords cost 4 iron from the public stockpile (used %d)" % (iron0 - c.stock[R.IRON] - b.inp[R.IRON]))
	t.check(arms.total(A.SPEAR) == 0 and arms.total(A.AXE) == 0, "nothing made that was not ordered")
	t.check(Industry.status(c, b) == "no orders", "idle smithy says no orders, got '%s'" % Industry.status(c, b))

func test_l12_family_workshop_fills_its_market_deal(t) -> void:
	var s = _sim(["armoury"])
	var c = s.colony
	var w := _smithy(t, s)
	var arms = w.arms
	var id: int = w.id
	var b = c.building(id)
	b["own"] = 1                       # a family's workshop: market deals, never the public queue
	var market = MarketScr.new(null)
	_attach(c, "arms_market", market)
	arms.queue_add(A.AXE, 3)           # public order: must be ignored by a family shop
	market._new_deal(id, A.SPEAR, 2, 0, 10, s.tick, 0)
	t.check(market.next_job(id) == A.SPEAR, "deal wants spears")
	_cheat(s, "give", ["iron", 4])
	_cheat(s, "give", ["planks", 4])
	_steps(s, 2400)
	var made: int = market.dl[MarketScr.D_MADE]
	t.check(made == 2, "the deal got its 2 spears, got %d" % made)
	t.check(market.next_job(id) == -1, "deal finished, no job left")
	t.check(arms.total(A.SPEAR) == 0 and arms.total(A.AXE) == 0, "family output never lands in the public armoury")
	t.check(arms.queue_size() == 1, "public queue untouched by a family shop")

func test_l12_tech_locked_recipe_is_skipped(t) -> void:
	var s = _sim(["armoury"])
	var c = s.colony
	var w := _smithy(t, s)
	var arms = w.arms
	t.check(not c.tech.has("crossbows"), "test needs crossbows locked")
	arms.queue_add(A.CROSSBOW, 2)      # first in the queue, but locked
	arms.queue_add(A.SWORD, 1)
	_cheat(s, "give", ["iron", 10])
	_cheat(s, "give", ["planks", 10])
	_cheat(s, "give", ["wool", 10])
	_steps(s, 1600)
	t.check(arms.total(A.CROSSBOW) == 0, "a locked crossbow was made")
	t.check(arms.total(A.SWORD) == 1, "the sword behind it was made, got %d" % arms.total(A.SWORD))
	var b = c.building(w.id)
	t.check(Industry.status(c, b) == "no orders", "only a locked order left = no orders, got '%s'" % Industry.status(c, b))

func test_l12_missing_input_waits_reports_and_resumes(t) -> void:
	var s = _sim(["armoury"])
	var c = s.colony
	t.check(c.stock[R.IRON] == 0, "test needs no iron at start (has %d)" % c.stock[R.IRON])
	var w := _smithy(t, s)
	var arms = w.arms
	var id: int = w.id
	var b = c.building(id)
	arms.queue_add(A.SWORD, 2)
	_steps(s, 600)
	t.check(arms.total(A.SWORD) == 0, "a sword with no iron")
	t.check(Industry.waiting_for(b) == R.IRON, "waiting for iron, got %d" % Industry.waiting_for(b))
	t.check(Industry.waiting_text(b) == "waiting for iron", "text: '%s'" % Industry.waiting_text(b))
	t.check(Industry.status(c, b) == "waiting for iron", "status: '%s'" % Industry.status(c, b))
	_cheat(s, "give", ["iron", 4])
	_steps(s, 2400)
	t.check(arms.total(A.SWORD) == 2, "resumed once iron came, made %d" % arms.total(A.SWORD))
	t.check(Industry.waiting_for(b) != R.IRON, "no longer waiting for iron")

func test_l12_craft_only_building_unchanged(t) -> void:
	for k in ["smelter", "mine", "sawmill", "research_hut", "steel_mill", "saltpeter_works", "oil_pump", "engine_works", "vehicle_depot"]:
		var d := Defs.bdef(k)
		if d.is_empty():
			continue
		t.check(not Industry.uses_crafts(d), "%s keeps the old single-recipe path" % k)
	for k in ["smithy", "arsenal", "arms_factory", "vehicle_factory", "powder_mill", "refinery"]:
		t.check(Industry.uses_crafts(Defs.bdef(k)), "%s runs on its crafts menu" % k)
	var s = _sim(["mining", "smelting"])
	var c = s.colony
	var id := _build(t, s, "smelter")
	_cheat(s, "give", ["iron_ore", 5])
	_cheat(s, "give", ["coal", 5])
	_cmd(s, Commands.set_workers(s.tick, id, 1))
	var rc_seen := false
	for i in 1500:
		_steps(s, 1)
		for a in c.agents:
			rc_seen = rc_seen or a.task.has("rc")
	t.check(c.produced[R.IRON] >= 3, "smelter made only %d iron" % c.produced[R.IRON])
	t.check(not rc_seen, "a single-craft task carried a crafts row")
	t.check(not c.building(id).has("need") and not c.building(id).has("rr"), "no crafts keys on an old building")

func test_l12_res_rows_rotate_and_prefer_the_first_source(t) -> void:
	var s = _sim([])
	var c = s.colony
	var nres: int = Defs.RES_IDS.size()
	var z := []
	z.resize(nres)
	z.fill(0)
	var b := {"id": 999999, "kind": "refinery", "own": 0, "inp": z.duplicate(), "inp_inc": z.duplicate()}
	var d := Defs.bdef("refinery")
	t.check(Industry.pick_row(c, b, d) == -1 and Industry.waiting_for(b) == R.OIL, "empty refinery waits for oil (need %d)" % Industry.waiting_for(b))
	b.inp[R.COAL] = 3
	t.check(Industry.pick_row(c, b, d) == 1, "coal only: the coal row")
	b.inp[R.OIL] = 2
	b["rr"] = 0
	t.check(Industry.pick_row(c, b, d) == 0, "oil there: oil row first even after an oil cycle")
	t.check(not b.has("need"), "need cleared once a row can run")
	var pm := Defs.bdef("powder_mill")
	var p := {"id": 999998, "kind": "powder_mill", "own": 0, "inp": z.duplicate(), "inp_inc": z.duplicate()}
	p.inp[R.SALTPETER] = 5
	p.inp[R.COAL] = 5
	p.inp[R.GUNPOWDER] = 5
	p.inp[R.FUEL] = 5
	p["rr"] = 0
	t.check(Industry.pick_row(c, p, pm) == 0, "explosive row locked without the tech")
	c.tech.done["explosives"] = true
	t.check(Industry.pick_row(c, p, pm) == 1, "with explosives the mill takes turns")
	p["rr"] = 1
	t.check(Industry.pick_row(c, p, pm) == 0, "and back to gunpowder")

func _run_hash() -> int:
	var s = _sim(["armoury"])
	var c = s.colony
	var arms = _armoury(c)
	var id := _build(_Null.new(), s, "smithy")   # same placement path, no test object
	_cmd(s, Commands.set_workers(s.tick, id, 2))
	arms.queue_add(A.SWORD, 2)
	arms.queue_add(A.SPEAR, 3)
	_cheat(s, "give", ["iron", 3])
	_steps(s, 900)
	_cheat(s, "give", ["iron", 6])
	_steps(s, 1500)
	return int(s.state_hash()) * 1000 + arms.total(A.SWORD) * 10 + arms.total(A.SPEAR)

class _Null:
	func check(_c, _m = "") -> void:
		pass

func test_l12_same_seed_same_hash(t) -> void:
	var h1 := _run_hash()
	var h2 := _run_hash()
	t.check(h1 == h2, "two runs differ: %d vs %d" % [h1, h2])
	t.check(h1 % 1000 != 0, "the runs made something (%d)" % (h1 % 1000))
