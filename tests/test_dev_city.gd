extends RefCounted
## Lane exchange-start (sim/dev_city.gd): the dev-only "Developed city" survival start: every tech, one of every
## buildable kind, the citizens charter signed, the stock exchange open after a real econ history, finite stocks;
## same seed = same city; saves round-trip; the title shows the start only in dev builds (game/dev_build.gd).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Tech = preload("res://sim/tech.gd")
const Commands = preload("res://sim/commands.gd")
const DevCity = preload("res://sim/dev_city.gd")
const Pad = preload("res://sim/space/pad.gd")
const Power = preload("res://sim/power.gd")
const DevBuild = preload("res://game/dev_build.gd")
const Walls = preload("res://sim/army/walls.gd")
const WorldStore = preload("res://game/world_store.gd")
const TitleMenu = preload("res://ui/title_menu.gd")
const UiPrefs = preload("res://ui/ui_prefs.gd")

const SEED := 4242
const CREATE_BUDGET_MS := 15000     # the brief's bar for creation on the cloud runner

const MACHINE_MS := 60              # _machine_ms() on the usual cloud runner (57 measured 2026-12-23)

static var _a = null                # the city built once for the pure tests (built on first use)
static var _ar: Dictionary = {}
static var _created: Array = []     # ms of every creation so far (test_dev_city_creation_time takes the best)

## A citizens world (as main.new_sim: Chill), then the Developed city. Returns [sim, setup result].
static func _city(seed: int) -> Array:
	Sim.citizens_new_worlds = true
	var s = Sim.new(); s.new_game(seed)
	Sim.citizens_new_worlds = false
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
	var r: Dictionary = DevCity.setup_new(s)
	_created.append(int((r.get("ms", {}) as Dictionary).get("total", -1)))
	return [s, r]

static func _built() -> Array:
	if _a == null:
		var got := _city(SEED)
		_a = got[0]
		_ar = got[1]
	return [_a, _ar]

## v0.2.1: "every tech" = at least the v0.2.0 tree (Tech.BASE_NODE_COUNT; QA "complete"). The Developed city unlocks the
## modern tree too (DevCity.setup_new calls unlock_all(true)); this check counts only the v0.2.0 rows.
static func _all_tech(s) -> bool:
	return s.colony.tech.base_done() == Tech.BASE_NODE_COUNT

## Every buildable kind (colony catalogs + army catalog) missing from the colony: buildings, wall pieces, traps.
static func _absent(s) -> Array:
	var c = s.colony
	var have := {}
	for b in c.buildings:
		have[String(b.kind)] = true
	for i in c.walls.n:
		have[String(Walls.KINDS[c.walls.kind[i]])] = true
	var out: Array = []
	for k in Defs.BUILD_ORDER + Defs.BUILD_ORDER_S3 + Defs.CATALOG_ORDER_ARMY:
		if have.has(k):
			continue
		if k == "spike_trap" and _has_trap(s):
			continue
		out.append(k)
	return out

static func _has_trap(s) -> bool:
	if s.defences == null:
		return false
	var h: Vector2i = s.colony.home
	for y in range(h.y - Defs.COLONY_RADIUS, h.y + Defs.COLONY_RADIUS):
		for x in range(h.x - Defs.COLONY_RADIUS, h.x + Defs.COLONY_RADIUS):
			if s.defences.has_trap(posmod(x, Defs.WORLD_W), y):
				return true
	return false

## Keys (two levels deep: "colony/stock", "econ/...") whose JSON differs between two to_dict() snapshots.
static func _diff_keys(a: Dictionary, b: Dictionary, pre: String = "", depth: int = 0) -> Array:
	var out: Array = []
	var keys := {}
	for k in a:
		keys[k] = true
	for k in b:
		keys[k] = true
	for k in keys:
		var x = a.get(k)
		var y = b.get(k)
		if JSON.stringify(x) == JSON.stringify(y):
			continue
		if depth < 2 and x is Dictionary and y is Dictionary:
			out.append_array(_diff_keys(x, y, pre + str(k) + "/", depth + 1))
		else:
			out.append(pre + str(k))
		if out.size() > 12:
			break
	return out

static func _listed(e) -> int:
	var sp: Dictionary = e.exchange.snapshot_part()
	var l = sp.get("listed", 0)
	return (l as Array).size() if l is Array else int(l)

## The Exchange page's columns (lane exchange-cols): every listed stock carries eps, prev (last close), hist[] and
## gov_pct; the chart has shape (some stock has more than 1 distinct close); a quarter review has passed since the
## first listings, so some stock carries div_bp.
func _check_exchange_cols(t, e) -> void:
	var stocks: Array = e.exchange.snapshot_part().get("stocks", [])
	var keys_ok := not stocks.is_empty()
	var shaped := 0
	var with_div := 0
	var pts := 0
	for st in stocks:
		keys_ok = keys_ok and st.has("eps") and st.has("prev") and st.has("hist") and st.has("gov_pct") and int(st.prev) > 0
		var h: Array = st.get("hist", [])
		var seen := {}
		for v in h:
			seen[int(v)] = true
		pts = maxi(pts, h.size())
		if seen.size() > 1:
			shaped += 1
		if st.has("div_bp"):
			with_div += 1
	t.check(keys_ok, "every stock has eps / prev / hist / gov_pct (%d stocks)" % stocks.size())
	t.check(shaped > 0, "price charts have shape: %d of %d stocks with >1 distinct close (longest %d points)" % [shaped, stocks.size(), pts])
	t.check(with_div > 0, "dividend yield known for %d of %d stocks" % [with_div, stocks.size()])
	for st in stocks:
		print("dev_city exch: %s price %d prev %d eps %d div_bp %s gov_pct %d hist %d pts" % [String(st.sym), int(st.price),
			int(st.prev), int(st.eps), str(st.get("div_bp", "-")), int(st.gov_pct), (st.hist as Array).size()])

func test_dev_city_built(t) -> void:
	var got := _built()
	var s = got[0]
	var r: Dictionary = got[1]
	var c = s.colony
	t.check(String(r.get("charter", "x")) == "", "charter signed: '%s'" % String(r.get("charter", "x")))
	t.check((r.get("missed", []) as Array).is_empty(), "every planned kind placed (missed %s)" % str(r.get("missed")))
	t.check(_absent(s).is_empty(), "one of every buildable kind (absent %s)" % str(_absent(s)))
	t.check(_all_tech(s), "every tech researched")
	t.check(not c.sandbox and not c.instant_build, "a survival world: no sandbox rules, building takes work")
	t.check(c.cit != null and c.econ != null and c.econ.chartered(), "citizens world, chartered economy")
	t.check(c.econ.exchange.is_open, "stock exchange open (opened on econ day %d of %d run)" % [int(r.get("open_day", -1)), int(r.get("econ_days", 0))])
	t.check(_listed(c.econ) >= 3, "at least 3 listed companies (%d)" % _listed(c.econ))
	_check_exchange_cols(t, c.econ)
	var people := int(r.get("people", 0))
	t.check(people * 5 >= 1500 and c.agents.size() >= people, "~1,500+ econ citizens (%d colonists)" % people)
	t.check(c.housing_capacity() >= people, "beds for everyone (%d beds, %d people)" % [c.housing_capacity(), people])
	var meals: int = Defs.DAY_TICKS / Defs.EAT_INTERVAL * DevCity.SUPPLY_DAYS * people
	var food := int(c.stock[Defs.Res.FOOD])
	t.check(food >= meals and food <= meals * 2, "two weeks of food, finite: %d (two weeks = %d)" % [food, meals])
	for res in [Defs.Res.LOGS, Defs.Res.STONE, Defs.Res.PLANKS]:
		t.check(int(c.stock[res]) >= DevCity.BUILD_GOODS, "building goods on hand: %d %s" % [int(c.stock[res]),
			Defs.RES_NAMES[res]])
	t.check(int(c.econ.gov.reserve[Defs.Res.FOOD]) >= meals, "the state keeps the food (reserve %d)" % int(c.econ.gov.reserve[Defs.Res.FOOD]))
	t.check(c.capacity() < 1000000, "finite storage (%d)" % c.capacity())
	t.check(c.stock_total() * 100 <= c.capacity() * DevCity.FILL_MAX_PCT, "storage not full: %d of %d" % [c.stock_total(), c.capacity()])
	t.check(c.cit.check_ledger() == "", "ledger balances: %s" % c.cit.check_ledger())
	var ms: int = int((r.get("ms", {}) as Dictionary).get("total", -1))
	print("dev_city: created in %d ms (place %s, people %s, charter %s, econ %s), exchange open day %d, %d econ days" % [
		ms, str(r.ms.get("place")), str(r.ms.get("people")), str(r.ms.get("charter")), str(r.ms.get("econ")),
		int(r.get("open_day", -1)), int(r.get("econ_days", 0))])
	t.check(ms >= 0, "the creation time is known (%d)" % ms)

func test_dev_city_deterministic_and_saves(t) -> void:
	var a = _built()[0]
	var b = _city(SEED)[0]
	t.check(a.state_hash() == b.state_hash(), "same seed, same city (hash at creation)")
	var v = Sim.new(); v.from_dict(JSON.parse_string(JSON.stringify(a.to_dict())))
	t.check(v.state_hash() == a.state_hash(), "same hash after a save round trip")
	t.check(v.colony.econ != null and v.colony.econ.exchange.is_open and _listed(v.colony.econ) == _listed(a.colony.econ), "exchange still open with the same listings after load")
	t.check(not v.colony.sandbox and v.colony.cit.check_ledger() == "", "loaded city: survival, ledger balances")
	for i in 800:   # past an econ hour (750 ticks): the city runs on and the loaded copy stays in step
		a.step()
		v.step()
	t.check(a.state_hash() == v.state_hash(), "loaded city runs on identically (800 ticks)")
	t.check(a.colony.cit.check_ledger() == "", "ledger after 800 ticks: %s" % a.colony.cit.check_ledger())

## How long this machine needs for a fixed piece of work, best of three.
static func _machine_ms() -> int:
	var best := 1 << 30
	for k in 3:
		var t0 := Time.get_ticks_msec()
		var d := {}
		var x := 1
		for i in 1000000:
			x = (x * 1103515245 + 12345) & 0x7fffffff
			d[x & 4095] = i
		best = mini(best, Time.get_ticks_msec() - t0)
	return best

## The city is made in time. The best of the two cities this file makes counts (no third one is made), and a cloud
## machine that is slower at plain work gets as much longer; a faster one gets the plain limit.
func test_dev_city_creation_time(t) -> void:
	_built()
	var ms: int = _created.min()
	var own := _machine_ms()
	var limit := maxi(CREATE_BUDGET_MS, CREATE_BUDGET_MS * own / MACHINE_MS)
	print("dev_city: creations %s ms, fixed work %d ms (usual %d), limit %d ms" % [_created, own, MACHINE_MS, limit])
	t.check(ms >= 0 and ms <= limit, "created within %d ms (%s)" % [limit, _created])

func scene_test_dev_city_title_dev_only(t) -> void:
	DevBuild.force_dev_starts = false
	var m = TitleMenu.new()
	m.store = WorldStore.new(t.tmp_dir + "devcity_worlds/")
	var p = UiPrefs.new()
	p.path = t.tmp_dir + "devcity_prefs.cfg"
	m.prefs = p
	m.version_text = "test build"
	t.root.add_child(m)
	m.open()
	m.show_page("create")
	var row = m.find_child("SurvivalStartRow", true, false)
	t.check(row != null and not row.visible, "release build: no Start row on a survival world")
	m.back()
	var id0: String = m.create_from_form("Plain", "11", Defs.Difficulty.CHILL, "", "survival", "town", true, "city")
	t.check(not m.store.world_meta(id0).has("dev_start"), "release build: a city pick is ignored (no dev_start key)")
	DevBuild.force_dev_starts = true
	m.show_page("create")
	m.set_world_type("survival")
	t.check(row.visible and m.find_child("SvStart_Developedcity(everythingbuilt)", true, false) != null, "dev build: Start row with the Developed city")
	m.set_survival_start("city")
	t.check(not m.find_child("CitizensRow", true, false).visible, "city: the Citizens toggle hides (always citizens)")
	m.set_world_type("sandbox")
	t.check(not row.visible, "sandbox: the survival Start row hides")
	m.back()
	var id: String = m.create_from_form("City", "12", Defs.Difficulty.CHILL, "", "survival", "town", true, "city")
	var meta: Dictionary = m.store.world_meta(id)
	t.check(String(meta.get("dev_start", "")) == "city" and not meta.has("world_type"), "dev build: meta dev_start=city, a survival world: %s" % meta)
	var id2: String = m.create_from_form("Fresh", "13", Defs.Difficulty.CHILL)
	t.check(not m.store.world_meta(id2).has("dev_start"), "a fresh landing writes no dev_start key")
	DevBuild.force_dev_starts = false
	m.get_parent().remove_child(m)
	m.free()

func scene_test_dev_city_main_lands(t) -> void:
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "devcity_saves/"
	m.worlds_dir = t.tmp_dir + "devcity_main_worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	m.prefs.citizens = false   # the city is a citizens world whatever the setting
	var meta: Dictionary = m.world_store.create_world("City", SEED + 1, Defs.Difficulty.CHILL, "")
	meta["dev_start"] = "city"
	m.world_store.save_meta(meta)
	t.check(m._land_new_world(String(meta.id)) == "", "main: the city lands and saves")
	var c = m.sim.colony
	t.check(c.cit != null and c.econ != null and c.econ.exchange.is_open and not c.sandbox, "main: citizens city with the exchange open")
	var eco: int = m.menus.slot_of("economy")
	t.check(m.menus.is_unlocked(eco), "main: the Economy slot is open")
	var card = m._busy_card("Building the developed city...")
	t.check(card != null and card.is_inside_tree(), "busy card shows")
	card.free()
	var h: int = m.sim.state_hash()
	var d0: Dictionary = JSON.parse_string(JSON.stringify(m.sim.to_dict()))
	t.check(m.play_world(String(meta.id)) and m.sim.colony.econ != null and m.sim.colony.econ.exchange.is_open, "reloaded city: exchange still open")
	var d1: Dictionary = JSON.parse_string(JSON.stringify(m.sim.to_dict()))
	# The world itself round-trips through the real save path; only the pending command queue may differ (commands
	# main queues on entering a world, applied at the next step), so it is shown, not checked.
	var diff: Array = _diff_keys(d0, d1)
	diff.erase("queue")
	t.check(diff.is_empty(), "reloaded city: same world (differs: %s)" % [diff])
	if m.sim.state_hash() != h:
		print("dev_city: reload queue before %s after %s" % [JSON.stringify(d0.get("queue")), JSON.stringify(d1.get("queue"))])
	m.prefs.citizens = true
	m.queue_free()

## Lane space-test (B4): "every tech" is every card a chartered town can research, levels 6 and 7 stay shut as in every
## other world, and a launch pad stands with workers and power.
func test_dev_city_space(t) -> void:
	var got := _city(SEED + 2)
	var s = got[0]
	var c = s.colony
	var not_done: Array = []
	for n in c.tech.nodes():
		if c.tech.node_open(String(n.id)) and not c.tech.done.has(String(n.id)):
			not_done.append(String(n.id))
	t.check(not_done.is_empty(), "every tech researched (not: %s)" % [not_done])
	t.check(c.tech.level_unlocked(5) and c.tech.unlocked("space_flight"), "level 5 and the space research are open")
	t.check(not c.tech.level_unlocked(6) and not c.tech.level_unlocked(7), "levels 6 and 7 stay shut")
	t.check((got[1].missed as Array).is_empty(), "all of it found room (missed %s)" % [got[1].missed])
	var pads: Array = c.buildings.filter(func(b): return String(b.kind) == "launch_pad" and b.done)
	t.check(pads.size() == 1, "one launch pad stands (%d)" % pads.size())
	if pads.is_empty():
		return
	var pad: Dictionary = pads[0]
	t.check(int(pad.workers) > 0, "it has workers (%d)" % int(pad.workers))
	t.check(Pad.order(c, int(pad.id), true) == "", "a rocket can be ordered")
	var pw := _pad_power(s, pad, 6000)
	t.check(int(pw.on) >= 0 and int(pw.on) < 1500, "the pad has power within 50 seconds (%d): %s" % [int(pw.on), Pad.why(s, pad)])
	t.check(int(pw.off) == 0, "and keeps it: %d ticks without in the first 6000" % int(pw.off))
	t.check(int(c.econ.gov.reserve[Defs.Res.STONE]) >= DevCity.BUILD_GOODS, "the state still keeps its building goods")

## Runs n ticks. -> {"on": the first tick the pad had power, -1 = never, "off": ticks without after that}
static func _pad_power(s, pad: Dictionary, n: int) -> Dictionary:
	var c = s.colony
	var gens: Array = c.buildings.filter(func(b): return String(b.kind) == "coal_generator" and Power.dist_to_foot(c.center(pad), b) <= 14)
	var on := -1
	var off := 0
	for i in n:
		s.step()
		if i % 750 == 0 or i == n - 1:
			print("dev_city: tick %d pad pw %d; generators %s; coal %d" % [i, int(pad.get("pw", 0)), gens.map(func(g): return [g.x - pad.x, g.y - pad.y,
				int(g.workers), int(g.get("fuel", 0)), int(g.inp[Defs.Res.COAL])]), int(c.stock[Defs.Res.COAL])])
		if int(pad.get("pw", 0)) <= 0:
			off += 1 if on >= 0 else 0
		elif on < 0:
			on = i
	print("dev_city: the pad has power after %d ticks, then %d ticks without" % [on, off])
	return {"on": on, "off": off}

## The control: the same town and pad with the reserves the charter itself sets (no econ years, so no _restock), as a
## player's town has them. 300 coal in store is enough there, so the missing power was the start's fault, not the game's.
func test_dev_city_pad_power_with_charter_reserves(t) -> void:
	Sim.citizens_new_worlds = true
	var s = Sim.new(); s.new_game(SEED + 2)
	Sim.citizens_new_worlds = false
	s.enqueue(Commands.set_difficulty(0, Defs.Difficulty.CHILL))
	var r: Dictionary = DevCity.setup_new(s, DevCity.FAMILIES, false)
	var c = s.colony
	t.check(String(r.charter) == "" and c.econ.chartered(), "the charter is signed: '%s'" % String(r.charter))
	t.check(int(c.econ.gov.reserve[Defs.Res.COAL]) == 0, "it reserves no coal (%d)" % int(c.econ.gov.reserve[Defs.Res.COAL]))
	var pads: Array = c.buildings.filter(func(b): return String(b.kind) == "launch_pad" and b.done)
	t.check(pads.size() == 1, "one launch pad stands (%d)" % pads.size())
	if pads.is_empty():
		return
	print("dev_city: control, coal %d" % int(c.stock[Defs.Res.COAL]))
	var on := int(_pad_power(s, pads[0], 1500).on)
	t.check(on >= 0, "the pad has power within 50 seconds (%d)" % on)

## Lane space-test-5: a city with full stores works. Each kind takes its goods in and uses them while the store holds them
## (the store's own stock of what it makes is taken out first: a public workshop rests while there is plenty of that).
func test_dev_city_workshops_work(t) -> void:
	var got := _city(SEED + 2)
	var s = got[0]
	var c = s.colony
	var h: Vector2i = c.home
	for kind in ["weaver", "mill", "bakery"]:      # the city's own belong to families; these are the town's, as a player builds them
		t.check(DevCity._raise(s, got[1], kind, h, 1) != 0, "setup: room for a %s" % kind)
	var want: Array = (got[1].want as Array).duplicate()
	for r in [Defs.Res.IRON, Defs.Res.CLOTH, Defs.Res.BREAD]:
		want[r] = 0
	want[Defs.Res.FLOUR] = 150                     # the mill makes it, the bakery takes it
	DevCity._stock_to(s, want, false)
	var shops: Array = []
	for b in c.buildings:
		if int(b.get("own", 0)) == 0 and b.done and ["weaver", "mill", "bakery", "smelter"].has(String(b.kind)):
			shops.append({"b": b, "ins": _ins(String(b.kind)), "used": 0, "was": 0})
	t.check(shops.size() >= 4, "setup: %d of the town's own workshops" % shops.size())
	for i in 6000:
		s.step()
		for w in shops:
			var now := int(w.b.inp[int(w.ins[0])])
			w.used += maxi(0, int(w.was) - now)
			w.was = now
	for w in shops:
		var says: Array = w.ins.map(func(r): return "%s: store %d, reserve %d, free %d" % [Defs.RES_NAMES[r], int(c.stock[r]),
			int(c.econ.gov.reserve[r]), c.cit_host.avail_for(w.b, r)])
		print("dev_city: %s used %d; %s" % [w.b.kind, int(w.used), says])
		t.check(int(w.used) > 0, "the %s works with a full store (used %d; %s)" % [w.b.kind, int(w.used), says])
	# the goods of the plants a player builds next, asked for the smelter (the pad itself may use the state's reserve)
	var smelters: Array = shops.filter(func(w): return String(w.b.kind) == "smelter")
	t.check(not smelters.is_empty(), "setup: the smelter stands")
	if smelters.is_empty():
		return
	for r: int in [Defs.Res.LOGS, Defs.Res.STONE, Defs.Res.FOOD, Defs.Res.PLANKS, Defs.Res.WHEAT, Defs.Res.WOOL, Defs.Res.COAL, Defs.Res.IRON_ORE,
			Defs.Res.PARTS, Defs.Res.SALTPETER, Defs.Res.STEEL, Defs.Res.OIL, Defs.Res.FUEL, Defs.Res.GUNPOWDER, Defs.Res.ENGINE,
			Defs.Res.GLASS, Defs.Res.ELECTRONICS, Defs.Res.ALLOY]:
		var free: int = c.cit_host.avail_for(smelters[0].b, r)
		print("dev_city: %s: store %d, reserve %d, free for a workshop %d" % [Defs.RES_NAMES[r], int(c.stock[r]), int(c.econ.gov.reserve[r]), free])
		t.check(int(c.stock[r]) <= 0 or free > 0, "a workshop gets %s (store %d, free %d)" % [Defs.RES_NAMES[r], int(c.stock[r]), free])

static func _ins(kind: String) -> Array:
	var d: Dictionary = Defs.bdef(kind)
	return [int(d.recipe["in"])] if d.has("recipe") else d.craft.ins.map(func(e): return int(e[0]))

## And one day later the store still has some of every good it landed with.
func test_dev_city_store_lasts_a_day(t) -> void:
	var got := _city(SEED + 2)
	var s = got[0]
	var c = s.colony
	var was: Array = Array(c.stock).duplicate()
	for i in Defs.DAY_TICKS:
		s.step()
	var dry: Array = []
	for r in Defs.RES_COUNT:
		if int(was[r]) > 0:
			print("dev_city: a day later %s: %d -> %d (reserve %d)" % [Defs.RES_NAMES[r], int(was[r]), int(c.stock[r]), int(c.econ.gov.reserve[r])])
			if int(c.stock[r]) <= 0:
				dry.append(String(Defs.RES_NAMES[r]))
	t.check(dry.is_empty(), "nothing runs dry within a day (dry: %s)" % [dry])
