extends RefCounted
## Lane level-nums: an upgraded building uses its own level's numbers. A rented store's room follows its level (family
## upgrade, company expansion, a store registered after it grew, a save from before the fix), the save round trip keeps
## the hash, and a renter's goods stay its own when the store gets smaller or burns. Auto-discovered.

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const Citizens = preload("res://sim/citizens/citizens.gd")
const Sim = preload("res://sim/sim.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const Hazards = preload("res://sim/hazards.gd")
const Relations = preload("res://sim/army/relations.gd")
const NT = preload("res://tests/test_notables.gd")
const HT = preload("res://tests/test_citizens_housing.gd")
const Housing = preload("res://sim/citizens/housing.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const PeopleScreen = preload("res://ui/people_screen.gd")
const EconSource = preload("res://ui/econ/econ_source.gd")
const AutoPanel = preload("res://ui/automation_panel.gd")
const Automation = preload("res://sim/automation.gd")
const TS = preload("res://tests/test_citizens_storage.gd")

const STONE := Defs.Res.STONE

func _eq(t, got, want, msg: String) -> void:
	t.check(got == want, "%s: got %s, want %s" % [msg, got, want])

## The storage fixture with family B renting in A's store: [host, cit, store id, A, B].
func _let(ts) -> Array:
	var col: Array = ts._colony(45, true)
	var m: Array = ts._market(col[0], col[1])
	var st = col[1].hh.st()
	st._rent(col[1], ts._snap(col[1], m[1]), m[1], int(col[0].cit_day()), 0)
	ts._done(col[1])
	return [col[0], col[1], m[2], m[0], m[1]]

func test_level_nums_store_room_by_level(t) -> void:
	var ts = TS.new()
	var f := _let(ts)
	var host = f[0]
	var cit = f[1]
	var b: int = f[2]
	var st = cit.hh.st()
	var let0: int = st.let_of(b)
	t.check(let0 > 0, "family B rents room (%d)" % let0)
	_eq(t, st.cap[st._find(b)], 300, "a level 1 store has 300 room")
	var rate0: int = st.rate_of(b)
	for step in [["warehouse", 2, 800], ["warehouse", 3, 2000], ["warehouse", 4, 5000], ["warehouse", 5, 12000]]:
		host._b[b]["kind"] = step[0]
		if int(step[1]) > 2:
			host._b[b]["lv"] = step[1]
		cit.on_building_rekind(b)
		cit.on_building_level(b)
		_eq(t, st.cap[st._find(b)], step[2], "level %d room" % step[1])
	_eq(t, st.free_of(cit, b), 12000 - st.used_of(cit, b), "the new room is free to let")
	_eq(t, st.let_of(b), let0, "the lease is untouched by the upgrade")
	_eq(t, st.rate_of(b), rate0, "so is its rent per unit")
	# a store that joins the registry after it grew
	var i: int = st._find(b)
	st._remove(i)
	st._add(cit, b, f[3], "warehouse")
	_eq(t, st.cap[st._find(b)], 12000, "registered at level 5 with level 5 room")

func test_level_nums_old_save_room(t) -> void:
	var ts = TS.new()
	var f := _let(ts)
	var host = f[0]
	var cit = f[1]
	var b: int = f[2]
	host._b[b]["kind"] = "warehouse"
	host._b[b]["lv"] = 3
	cit.on_building_rekind(b)
	cit.on_building_level(b)
	var h0: String = ts._hash(cit)
	var d: Dictionary = JSON.parse_string(JSON.stringify(cit.to_save()))
	var c2 = Citizens.new()
	c2.setup(host, 45, 1, d)
	t.check(ts._hash(c2) == h0, "a new save round trip keeps the hash")
	var old: Dictionary = d.duplicate(true)
	old["hh"]["stores"].erase("lv_room")
	for k in old["hh"]["stores"]["cap"].size():
		old["hh"]["stores"]["cap"][k] = 300
	var c3 = Citizens.new()
	c3.setup(host, 45, 1, old)
	_eq(t, c3.hh.stores.cap[c3.hh.stores._find(b)], 2000, "an old save's level 3 store gets its room at load")
	t.check(ts._hash(c3) == h0, "and is the same world as the new save")
	# a save that has the mark is taken as it is (set once, never again)
	var kept: Dictionary = d.duplicate(true)
	kept["hh"]["stores"]["cap"][0] = 1234
	var c4 = Citizens.new()
	c4.setup(host, 45, 1, kept)
	_eq(t, c4.hh.stores.cap[0], 1234, "a marked save is not worked out again")

func test_level_nums_goods_safe_when_smaller_or_burnt(t) -> void:
	var ts = TS.new()
	var f := _let(ts)
	var host = f[0]
	var cit = f[1]
	var b: int = f[2]
	var rb: int = f[4]
	var st = cit.hh.st()
	var i: int = st._find(b)
	var goods: int = cit.held(rb, STONE)
	var stock: int = ts._stock(host)
	host._b[b]["kind"] = "warehouse"
	host._b[b]["lv"] = 3
	cit.on_building_level(b)
	st.l_units[st._lfind(b, rb)] = 1000         # more than level 1 or 2 holds
	host._b[b].erase("lv")
	cit.on_building_level(b)
	_eq(t, st.cap[i], 800, "level taken away: level 2 room")
	_eq(t, st.let_of(b), 800, "no more is let out than fits")
	_eq(t, cit.held(rb, STONE), goods, "the renter keeps every good")
	_eq(t, ts._stock(host), stock, "and nothing left the stockpile")
	host._b.erase(b)
	cit.on_building_removed(b)
	st._daily(cit, int(host.cit_day()) + 1)
	t.check(st._find(b) < 0 and st._lfind(b, rb) < 0, "burnt: the store and its lease are gone")
	_eq(t, cit.held(rb, STONE), goods, "the renter still keeps every good")
	t.check(cit.check_ledger() == "", "ledger balanced: %s" % cit.check_ledger())

## A real town: [sim, a finished public storage listed for rent] (0 = no site).
func _town() -> Array:
	Sim.citizens_new_worlds = true
	HostColony.jobs_new_worlds = true
	var s = Sim.new()
	s.new_game(4242)
	Sim.citizens_new_worlds = false
	HostColony.jobs_new_worlds = false
	if not s.colony.cit.jobs_on:
		HostColony.jobs_after_load(s, true)
	var h: Vector2i = s.hero_tile()
	for dx in range(-14, 15):
		for dy in range(-14, 15):
			var p := Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)
			if Defs.tile_dist(p, h) >= 3 and s.colony.placement_error("storage", p.x, p.y) == "":
				var id: int = s.colony.place_for("storage", p.x, p.y, 0)
				if id > 0:
					s.colony.debug_complete(id)
					return [s, id]
	return [s, 0]

func test_level_nums_real_upgrade_and_expansion(t) -> void:
	var w := _town()
	var s = w[0]
	var id: int = w[1]
	t.check(id > 0, "a public storage (%d)" % id)
	if id <= 0:
		return
	var c = s.colony
	_eq(t, c.cit.hh.st().list_public(c.cit, id, true), "", "listed for rent")
	var st = c.cit.hh.stores
	var b: Dictionary = c.building(id)
	b["up"] = 2
	Levels.finish_upgrade(c, b)
	_eq(t, String(b.kind), "warehouse", "level 2 is a warehouse")
	_eq(t, st.cap[st._find(id)], 800, "the builders' upgrade to level 2 gives 800 room")
	b["up"] = 3
	Levels.finish_upgrade(c, b)
	_eq(t, st.cap[st._find(id)], 2000, "and to level 3 gives 2000 (same kind)")
	if c._econ_level(b, 4):
		_eq(t, st.cap[st._find(id)], 5000, "a company expansion to level 4 gives 5000")
	else:
		t.check(int(b.w) != 3, "no room to grow (the lot is %d wide)" % int(b.w))
	var s2 = Sim.new()
	s2.from_dict(JSON.parse_string(JSON.stringify(s.to_dict())))
	var st2 = s2.colony.cit.hh.stores
	_eq(t, st2.cap[st2._find(id)], st.cap[st._find(id)], "the room comes back from the save")
	t.check(JSON.stringify(s2.colony.cit.canonical()) == JSON.stringify(c.cit.canonical()), "same families after the load")

## A finished `kind` in the town, grown to level `lv` by the builders' own last step (null = no site).
func _grown(s, kind: String, lv: int) -> Variant:
	var c = s.colony
	for off: Vector2i in c._rings(24):
		if maxi(absi(off.x), absi(off.y)) < 5:
			continue
		var p := Vector2i(posmod(c.home.x + off.x, Defs.WORLD_W), c.home.y + off.y)
		if c.placement_error(kind, p.x, p.y) == "":
			var id: int = c.place_for(kind, p.x, p.y, 0)
			if id <= 0:
				continue
			c.debug_complete(id)
			var b = c.building(id)
			if lv > Levels.lv(b):
				b["up"] = lv
				Levels.finish_upgrade(c, b)
			return b
	return null

func test_level_nums_fire_by_level(t) -> void:
	var s = Sim.new()
	s.new_game(4242)
	s.colony.tech.unlock_all()
	var b1 = _grown(s, "sawmill", 1)
	var b3 = _grown(s, "sawmill", 3)
	t.check(b1 != null and b3 != null, "two sawmills")
	if b1 == null or b3 == null:
		return
	_eq(t, Levels.lv(b3), 3, "one is level 3")
	t.check(Hazards.ignite(s.colony, b1), "a level 1 sawmill is wood and burns")
	t.check(not Hazards.ignite(s.colony, b3) and int(b3.get("fire", 0)) == 0, "a level 3 sawmill never burns")
	b1["up"] = 2
	Levels.finish_upgrade(s.colony, b1)
	t.check(not Hazards.can_burn(b1), "nor does the first one at level 2")

func test_level_nums_refund_by_level(t) -> void:
	var s = Sim.new()
	s.new_game(4242)
	var c = s.colony
	c.tech.unlock_all()
	var big = _grown(s, "warehouse", 2)
	var b = _grown(s, "sawmill", 3)
	t.check(big != null and b != null, "a warehouse and a sawmill")
	if big == null or b == null:
		return
	for r in Defs.RES_COUNT:
		c.stock[r] = 0
	var want: Array = Levels.cost("sawmill", 3)
	var one: Array = Defs.bdef("sawmill").cost
	var before: Array = c.stock.duplicate()   # a copy: Array(x) is the same array
	_eq(t, c.deconstruct(int(b.id)), "", "a level 3 sawmill comes down")
	var more := 0
	for r in Defs.RES_COUNT:
		var got: int = int(c.stock[r]) - int(before[r])
		_eq(t, got, int(want[r]) * Defs.DECONSTRUCT_REFUND_PCT / 100, "refund of good %d" % r)
		more += got - int(one[r]) * Defs.DECONSTRUCT_REFUND_PCT / 100
	t.check(more > 0, "that is more than a level 1 sawmill gives (%d more)" % more)

func test_level_nums_raid_wealth_by_level(t) -> void:
	var s = Sim.new()
	s.new_game(4242)
	var c = s.colony
	c.tech.unlock_all()
	var b = _grown(s, "sawmill", 1)
	if b == null:
		t.check(false, "no room for a sawmill")
		return
	var stock: int = c.stock_total()
	var w1: int = Sim._raid_wealth(c) - stock
	b["up"] = 3
	Levels.finish_upgrade(c, b)
	var w3: int = Sim._raid_wealth(c) - c.stock_total()
	var more := 0
	for r in Defs.RES_COUNT:
		more += int(Levels.cost("sawmill", 3)[r]) - int(Defs.bdef("sawmill").cost[r])
	t.check(more > 0 and absi(w3 - w1 - more / 2) <= 1, "bandits see half of what level 3 cost (%d to %d, %d more goods)" % [w1, w3, more])

func test_level_nums_siege_hp_by_level(t) -> void:
	var last: int = Sim._bld_hp({"kind": "sawmill"})
	_eq(t, last, Relations.building_hp("sawmill"), "level 1 as before")
	for lv in [2, 3, 4, 5]:
		var hp: int = Sim._bld_hp({"kind": "sawmill", "lv": lv})
		var n := 0
		for v in Levels.cost("sawmill", lv):
			n += int(v)
		_eq(t, hp, maxi(Relations.BLD_HP_MIN, n * Relations.BLD_HP_PER_COST), "level %d hit points" % lv)
		t.check(hp > last, "more than the level below (%d, %d)" % [hp, last])
		last = hp
	_eq(t, Sim._bld_hp({"kind": "warehouse"}), Relations.building_hp("warehouse"), "a warehouse as before")
	t.check(Sim._bld_hp({"kind": "warehouse", "lv": 4}) > Relations.building_hp("warehouse"), "a level 4 one is tougher")

func test_level_nums_names_by_level(t) -> void:
	var s = Sim.new()
	s.new_game(4242)
	var c = s.colony
	c.tech.unlock_all()
	_eq(t, Levels.name_of({"kind": "warehouse"}), "Warehouse", "no level key: the kind's name")
	_eq(t, Levels.name_of({"kind": "warehouse", "lv": 4}), "Distribution centre", "level 4")
	var big = _grown(s, "warehouse", 2)
	var b = _grown(s, "sawmill", 4)
	t.check(big != null and b != null, "a warehouse and a sawmill")
	if big == null or b == null:
		return
	_eq(t, c.deconstruct(int(b.id)), "", "the level 4 sawmill comes down")
	var last := ""
	for e in s.events:
		if str(e).contains(" removed: "):
			last = str(e)
	t.check(last.contains("Plank factory removed"), "the news says its own name: '%s'" % last)

func test_level_nums_stump_plot_by_level(t) -> void:
	var ts = TS.new()
	var col: Array = ts._colony(45, true)
	var host = col[0]
	var cit = col[1]
	var fam := 0
	for h in cit.hh.ids():
		if fam == 0 and cit.hh.home[h] > 0:
			fam = h
	if fam == 0:
		fam = cit.hh.ids()[0]
		cit.hh.home[fam] = 9001
		host._b[9001] = {"id": 9001, "kind": "house", "x": 40, "y": 40, "own": fam, "done": true, "beds": 6}
	var b: Dictionary = host._b[cit.hh.home[fam]]
	b["kind"] = "house"
	b.erase("lv")
	var r: int = 2 * int(Citizens.DC.PET_STUMPS_R)
	_eq(t, cit.gov._stump_plot(cit, fam).size, Vector2i(2 + r, 2 + r), "a wood house's plot")
	b["kind"] = "stone_house"
	b["lv"] = 4
	_eq(t, cit.gov._stump_plot(cit, fam).size, Vector2i(3 + r, 3 + r), "an apartment block's plot")

func test_level_nums_family_property_by_level(t) -> void:
	var w: Dictionary = NT._made(2)
	var n = w.e.notables
	n._cit = w.c.cit
	var one: int = n._property(1)
	t.check(one > 0, "family 1's wood house is worth something (%d)" % one)
	w.c.blds[0]["kind"] = "stone_house"
	w.c.blds[0]["lv"] = 4
	var want := 0
	var cost: Array = Levels.cost("stone_house", 4)
	for r in Defs.RES_COUNT:
		var g: int = NT.DE.good_of_res(r)
		if g >= 0:
			want += int(cost[r]) * int(w.e.market.prices[g])
	_eq(t, n._property(1), want, "an apartment block counts at its own level's cost")
	t.check(want > one, "more than the wood house (%d, %d)" % [want, one])
	n._end()

func test_level_nums_house_price_by_level(t) -> void:
	var hz = HT.new()
	var col: Array = hz._colony(45, true)
	var host = col[0]
	var cit = col[1]
	var ids: PackedInt32Array = cit.hh.ids()
	var b: int = hz._spare(host, cit, ids[0], "stone_house", Housing.Mode.RENT)
	t.check(b > 0, "a spare stone house (%d)" % b)
	if b == 0:
		return
	var hs = cit.hh.hs()
	var p2: int = hs.price[hs._find(b)]
	_eq(t, p2, Housing.price_for(cit, "stone_house"), "level 2: its kind's price")
	var i: int = hs._find(b)
	hs.tenant[i] = ids[1]
	var r2: int = hs.rent[i]
	host._b[b]["lv"] = 4
	host._b[b]["beds"] = Levels.beds("stone_house", 4)
	cit.on_building_level(b)
	var goods: int = Citizens.DC.goods_vp(Levels.cost("stone_house", 4))
	t.check(hs.price[i] > p2 and hs.price[i] >= goods * 120 / 100, "level 4: %d, its materials alone are %d (was %d)" % [hs.price[i], goods, p2])
	_eq(t, hs.beds[i], Levels.beds("stone_house", 4), "and its beds")
	_eq(t, hs.rent[i], r2, "the tenant keeps the rent it agreed to")
	hs.tenant[i] = 0
	hs._owner_listings(cit, null, ids[0])
	_eq(t, hs.rent[i], hs.price[i] / Housing.RENT_DIV, "the next one pays the new rent")
	# an older save: the kind's price and beds, worked out once at load
	var d: Dictionary = JSON.parse_string(JSON.stringify(cit.to_save()))
	var h0: String = hz._hash(cit)
	var c2 = Citizens.new()
	c2.setup(host, 45, 1, d)
	t.check(hz._hash(c2) == h0, "a new save round trip keeps the hash")
	var old: Dictionary = d.duplicate(true)
	old["hh"]["housing"].erase("lv_price")
	old["hh"]["housing"]["price"][0] = p2
	old["hh"]["housing"]["rent"][0] = r2
	old["hh"]["housing"]["beds"][0] = 12
	var c3 = Citizens.new()
	c3.setup(host, 45, 1, old)
	t.check(hz._hash(c3) == h0, "an old save comes to the same world")

func test_level_nums_screens_by_level(t) -> void:
	var s = _town()[0]
	var c = s.colony
	c.tech.unlock_all()
	var b = _grown(s, "sawmill", 4)
	t.check(b != null, "a level 4 sawmill")
	if b == null:
		return
	var cap: int = Defs.SAWMILL_INPUT_CAP
	_eq(t, Automation.in_cap(b), cap * int(Levels.LOAD[4]), "haulers fill it to its own level's buffer")
	_eq(t, Automation.auto_cap(b), Automation.in_cap(b), "and the panel's auto says the same")
	var top: int = AutoPanel.stepped("restock", Defs.RESTOCK_MAX, 1, false, Automation.auto_cap(b), Automation.load_of(b))
	t.check(top > Defs.RESTOCK_MAX, "plus goes past %d (%d)" % [Defs.RESTOCK_MAX, top])
	_eq(t, Automation.set_rule(c, int(b.id), "restock", top), "", "the rule is set")
	_eq(t, int(b.get("restock", 0)), top, "as the panel showed")
	b.erase("restock")
	var src = EconSource.new()
	src.sim = s
	_eq(t, src.building_name(int(b.id)), "Plank factory", "the Businesses page's name")
	_eq(t, UiApi.where_text({"job": "sawmill", "job_name": Levels.name_of(b), "jid": int(b.id), "n": 1, "cap": 2}),
		"Plank factory (1/2 working)", "a crew member's job")
	var hb = _grown(s, "stone_house", 3)
	t.check(hb != null and c.cit != null, "a level 3 home")
	if hb == null or c.cit == null:
		return
	for i in 5:
		s.step()          # the first families form in the first steps
	t.check(UiApi.family_ids(s).size() > 0, "the town has families")
	if UiApi.family_ids(s).is_empty():
		return
	var fam: int = UiApi.family_ids(s)[0]
	c.cit._set_owner(int(hb.id), fam)
	c.cit.hh.home[fam] = int(hb.id)
	var d2: Dictionary = UiApi.family(s, fam)
	_eq(t, String(d2.home_name), Levels.level_name("stone_house", 3), "the family's home by its level")
	t.check(PeopleScreen.home_text(d2).begins_with(Levels.level_name("stone_house", 3)), "and in words: " + PeopleScreen.home_text(d2))
	t.check((d2.owned as Dictionary).has(Levels.level_name("stone_house", 3)), "and in what it owns: %s" % str(d2.owned))

## The real buttons: a level 4 sawmill says "auto 32", plus goes on past 60 to its own top, and every number shown is
## the one the sim keeps.
func scene_test_level_nums_restock_buttons(t) -> void:
	var s = _town()[0]
	var c = s.colony
	c.tech.unlock_all()
	var b = _grown(s, "sawmill", 4)
	t.check(b != null, "a level 4 sawmill")
	if b == null:
		return
	var ap = AutoPanel.new()
	t.root.add_child(ap)
	var said := []
	ap.command.connect(func(cmd): said.append(cmd))
	ap.show_building(s, int(b.id))
	var value: Label = ap.values.restock
	t.check(ap.visible and value.is_visible_in_tree() and not ap.plus.restock.disabled, "the row is there to press")
	_eq(t, value.text, "auto %d" % (Defs.SAWMILL_INPUT_CAP * int(Levels.LOAD[4])), "auto says its own level's buffer")
	var last := ""
	var presses := 0
	while value.text != last and presses < 500:
		last = value.text
		ap.plus.restock.pressed.emit()
		presses += 1
		if value.text != last:
			_eq(t, Automation.set_rule(c, int(b.id), "restock", int(value.text)), "", "the sim takes %s" % value.text)
			if str(int(b.get("restock", 0))) != value.text:
				t.check(false, "shown %s, kept %d" % [value.text, int(b.get("restock", 0))])
				break
	_eq(t, int(value.text), Defs.RESTOCK_MAX * int(Levels.LOAD[4]), "plus stops at its own level's top")
	_eq(t, said.size(), presses - 1, "one order per press that changed it")
	ap.queue_free()
