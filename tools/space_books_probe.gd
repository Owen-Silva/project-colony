extends SceneTree
## Lane space-books: ten days of books against ten days of the real thing. For a seed and a size: a town runs WARM days,
## goes to sleep, and its twin plays on for DAYS days. Prints one SBD row a sunrise of the real town (for tuning the
## books offline), the SBT row with the gaps, the SBW row with the times of waking and the SBH row with the digest
## (compare Linux with Windows).
##   Godot --headless --path . -s tools/space_books_probe.gd -- seed=1 size=first|sixty|late [warm=7] [days=10]
## first: a citizens landing left to itself. sixty: the citizens town of 60 people with 8 more farms. late: a plain town
## of 150 with up to 40 farms (as many as find a place). Both live off their own work: the developer town's full stores are taken away first.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const Books = preload("res://sim/space/books.gd")
const Charter = preload("res://tests/test_citizens_charter.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Big = preload("res://tools/bigtown_bench.gd")

var opt := {"seed": 1, "size": "first", "warm": 7, "days": 10, "raw": 0}

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := a.split("=")
		if kv.size() == 2:
			opt[kv[0]] = int(kv[1]) if kv[1].is_valid_int() else kv[1]
	_run()
	quit()

func _build():
	var s
	match String(opt.size):
		"first":
			Sim.citizens_new_worlds = true
			s = Sim.new()
			s.new_game(int(opt.seed))
			Sim.citizens_new_worlds = false
			s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
			s.step()
		"sixty":
			s = Charter._town(int(opt.seed))
			var c = s.colony
			var founder := 0
			var k := 0
			for off: Vector2i in c._rings(14):
				if c.population() >= 60:
					break
				var p := Vector2i(posmod(c.home.x + off.x, Defs.WORLD_W), c.home.y + off.y)
				if off == Vector2i.ZERO or not c.world.passable(p.x, p.y):
					continue
				var a: Dictionary = c._new_agent(p)
				c.agents.append(a)
				c.cit_host.added(a, founder if k % 2 == 1 else 0, true)
				founder = int(a.id)
				k += 1
			# Two days with full stores so that the families finish their homes (SB_ARGS raw=1: not), then the developer
			# town's 10,000 of everything goes; farms enough to feed 60 (a farm feeds about 6).
			if int(opt.raw) == 0:
				for i in 2 * Defs.DAY_TICKS:
					if i % 3000 == 0:
						Sandbox.top_up(s)
					s.step()
			_live_off(c, 8, 2, {Defs.Res.LOGS: 300, Defs.Res.STONE: 200, Defs.Res.PLANKS: 100, Defs.Res.FOOD: 700,
				Defs.Res.WHEAT: 40, Defs.Res.WOOL: 30, Defs.Res.CLOTH: 30, Defs.Res.CUT_STONE: 40, Defs.Res.COAL: 40})
		"late":
			s = Sim.new()
			s.new_game(int(opt.seed))
			s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
			s.step()
			Big._build_town(s.colony, 150)
			_live_off(s.colony, 30, 12, {Defs.Res.LOGS: 500, Defs.Res.STONE: 250, Defs.Res.FOOD: 1400})
	return s

## More farms and storage, and only `keep` of each good in store: a town that lives off its own work.
func _live_off(c, farms: int, storages: int, keep: Dictionary) -> void:
	for i in farms + storages:
		var kind := "farm" if i < farms else "storage"
		var id: int = Big._place(c, kind)
		if id > 0 and kind == "farm":
			c.set_workers(id, int(Defs.bdef(kind).cap))
	for r in Defs.RES_COUNT:
		var extra: int = int(c.stock[r]) - int(keep.get(r, 0))
		if c.cit != null:
			extra = mini(extra, int(c.cit.pub[r]))
		if extra > 0:
			c.stock_take(r, extra)

func _row(s) -> void:
	var c = s.colony
	var st := {}
	for r in Defs.RES_COUNT:
		if int(c.stock[r]) != 0:
			st[r] = int(c.stock[r])
	print("SBD ", JSON.stringify({"seed": opt.seed, "size": opt.size, "day": s.day, "pop": c.population(),
		"beds": c.housing_capacity(), "cap": c.capacity(), "room": c.food_room(), "hunger": c.hunger, "stock": st,
		"made": Array(c.produced), "blds": c.buildings.size()}))

func _run() -> void:
	var s = _build()
	var diary = Books.Diary.new()
	diary.note(s)
	var t0 := Time.get_ticks_usec()
	var end: int = int(opt.warm) * Defs.DAY_TICKS + 5000
	var was: int = s.day
	for i in end:
		s.step()
		diary.note(s)
		if s.day != was:
			was = s.day
			_row(s)
	print("SBR seed=%s size=%s warm us a tick=%d" % [opt.seed, opt.size, (Time.get_ticks_usec() - t0) / end])
	_row(s)
	t0 = Time.get_ticks_usec()
	var bed: Dictionary = Books.sleep(s, diary)
	var ms_sleep := (Time.get_ticks_usec() - t0) / 1000.0
	print("SBB ", JSON.stringify(bed.books))
	var ticks: int = int(opt.days) * Defs.DAY_TICKS
	for i in ticks:
		s.step()
		if s.day != was:
			was = s.day
			_row(s)
	_row(s)
	# Waking, five times over: the reading (worker) and the landing (agreed turn) apart.
	var read_ms: Array = []
	var land_ms: Array = []
	var from_ms: Array = []
	var got: Dictionary
	for k in 5:
		t0 = Time.get_ticks_usec()
		var rd: Dictionary = Books.read(String(bed.text))
		var t1 := Time.get_ticks_usec()
		got = Books.land(rd, bed.books.duplicate(true), ticks)
		var t2 := Time.get_ticks_usec()
		read_ms.append((t1 - t0) / 1000.0)
		land_ms.append((t2 - t1) / 1000.0)
		var b2 = Sim.new()
		t1 = Time.get_ticks_usec()
		b2.from_dict(rd.sim)
		from_ms.append((Time.get_ticks_usec() - t1) / 1000.0)
	for a in [read_ms, land_ms, from_ms]:
		a.sort()
	var w = got.sim
	print("SBW seed=%s size=%s people=%d text_kb=%d sleep_ms=%.1f read_ms=%.1f land_ms=%.1f (max %.1f) of it from_dict=%.1f" % [opt.seed,
		opt.size, int(bed.books.towns[0].pop0) / Books.K, String(bed.text).length() / 1024, ms_sleep, read_ms[2], land_ms[2], land_ms[4], from_ms[2]])
	var c0 = s.colony
	var c1 = w.colony
	var a0 := _sums(c0)
	var a1 := _sums(c1)
	var line := "SBT seed=%s size=%s" % [opt.seed, opt.size]
	for k in 4:
		line += " %s real=%d books=%d gap=%s" % [["food", "goods", "people", "money"][k], a0[k], a1[k], _gap(a0[k], a1[k])]
	print(line, " ledger=", "none" if c1.cit == null else ("clean" if c1.cit.check_ledger() == "" else c1.cit.check_ledger()))
	print("SBN ", JSON.stringify(got.news))
	for i in 3000:
		w.step()
	print("SBH seed=%s size=%s asleep=%d books=%d after3000=%d" % [opt.seed, opt.size, int(bed.hash),
		Books.books_hash(bed.books), w.state_hash()])

## food in meals, everything else in pieces, people, money (0 without a charter)
static func _sums(c) -> Array:
	var food := 0
	var goods := 0
	for r in Defs.RES_COUNT:
		if int(Defs.MEAL_VALUE[r]) > 0:
			food += int(c.stock[r]) * int(Defs.MEAL_VALUE[r])
		else:
			goods += int(c.stock[r])
	return [food, goods, c.population(), 0]

static func _gap(real: int, books: int) -> String:
	if real == 0:
		return "0%" if books == 0 else "none/%d" % books
	return "%+.1f%%" % ((books - real) * 100.0 / real)
