extends RefCounted
## Lane fix-1222: six bugs code reviews found. A company's building ("eo") and the auto staffing; the state removing a
## company's building; removing a storage building raised above its first level; an order nested so deep that the whole
## turn no longer parses; the picked building level in the next world. (The sixth, what a restore keeps, is in
## test_server_backup.gd.)

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const Industry = preload("res://sim/industry.gd")
const Commands = preload("res://sim/commands.gd")
const Lockstep = preload("res://net/lockstep.gd")
const CitFood = preload("res://tests/test_cit_food.gd")
const CrewPost = preload("res://tests/test_crew_post.gd")
const JobsUi = preload("res://tests/test_jobs_ui.gd")
const TestLockstep = preload("res://tests/test_lockstep.gd")

const FIRM := 48 + 1            # a company's account (DE.ACC_FIRM + its number)
const STATE := 0                # DE.ACC_GOV

func _sim(seed := 4242):
	var s = Sim.new()
	s.new_game(seed)
	for i in 3:
		s.step()
	return s

## A finished building the economy put up for account `acct`, as construction.gd does. 0 = no room.
func _econ(s, kind: String, acct: int, lv := 1) -> int:
	var c = s.colony
	for off: Vector2i in c._rings(24):
		if maxi(absi(off.x), absi(off.y)) < 5:
			continue
		var p := Vector2i(posmod(c.home.x + off.x, Defs.WORLD_W), c.home.y + off.y)
		if c.placement_error(kind, p.x, p.y) == "":
			var id: int = c.econ_place(kind, Defs.tkey(p.x, p.y), acct, lv)
			if id > 0:
				return id
	return 0

func _cell(b: Dictionary) -> int:
	return Defs.tkey(int(b.x), int(b.y))

# --- 1: auto staffing ----------------------------------------------------------------------------------------------

## An older company building with no workers does not stop the crew from filling the newer public one.
func test_company_building_does_not_stop_auto_staffing(t) -> void:
	for low in [false, true]:
		var f = CitFood.new()
		var s = f._world()
		var c = s.colony
		var crew: Array = f._crew(s, 2)
		var firm := _econ(s, "farm", FIRM)
		var pub: int = f._build(s, "farm")
		if crew.size() < 2 or firm == 0 or pub == 0:
			t.check(false, "setup: crew %d, company farm %d, public farm %d" % [crew.size(), firm, pub])
			return
		t.check(firm < pub and c.building(firm).has("eo"), "the company's is the older one")
		c.cit.gov.crew_pay = 5
		f._pub_food(s, 0 if low else 1000)
		f._income(s, 0 if low else 1000)
		f._step(s)
		t.check(f._workers(s, pub) == 2 and f._workers(s, firm) == 0,
			"food %s: both crew at the public farm (public %d, company's %d)" % ["low" if low else "fine", f._workers(s, pub), f._workers(s, firm)])

## Low food: a crew member moves from another public job to the public farm, past an older company farm.
func test_company_farm_does_not_stop_food_first(t) -> void:
	var f = CitFood.new()
	var s = f._world()
	var crew: Array = f._crew(s, 2)
	var firm := _econ(s, "farm", FIRM)
	var saw: int = f._build(s, "sawmill")
	var pub: int = f._build(s, "farm")
	if crew.size() < 2 or firm == 0 or saw == 0 or pub == 0:
		t.check(false, "setup: crew %d, company farm %d, sawmill %d, farm %d" % [crew.size(), firm, saw, pub])
		return
	s.colony.cit.gov.crew_pay = 5
	s.colony.set_workers(saw, 2)
	t.check(f._workers(s, saw) == 2, "both at the sawmill")
	f._pub_food(s, 0)
	f._income(s, 0)
	f._step(s)
	t.check(f._workers(s, pub) >= 1, "low food: someone moved to the public farm (%d)" % f._workers(s, pub))

## The public lists and counts leave a company's building out, and posting a crew member there says why not.
func test_company_building_is_no_public_job(t) -> void:
	var f = CitFood.new()
	var s = f._world()
	var crew: Array = f._crew(s, 1)
	var pub: int = f._build(s, "farm")
	var h = s.colony.cit_host
	s.step()
	var jobs: int = h.pub_staff_jobs()
	var firm := _econ(s, "sawmill", FIRM)
	if crew.is_empty() or pub == 0 or firm == 0:
		t.check(false, "setup: crew %d, farm %d, company sawmill %d" % [crew.size(), pub, firm])
		return
	h._psj_tick = -1
	t.check(h.pub_staff_jobs() == jobs, "the public jobs stay %d (%d)" % [jobs, h.pub_staff_jobs()])
	var ids: Array = h.pub_staff_rows().map(func(r): return int(r.id))
	t.check(ids.has(pub) and not ids.has(firm), "the Works list: the public farm, not the company's sawmill (%s)" % [ids])
	var why: String = CrewPost.new()._post(s, crew[0], firm)
	t.check(why.contains("company"), "a post there is refused with the reason ('%s')" % why)

# --- 2: removing a company's building ------------------------------------------------------------------------------

func test_state_cannot_remove_a_company_building(t) -> void:
	var s = _sim()
	var c = s.colony
	var id := _econ(s, "woodcutter", FIRM, 3)
	t.check(id > 0 and int(c.building(id).get("lv", 1)) == 3, "a company's level 3 woodcutter (%d)" % id)
	if id == 0:
		return
	var had: int = c.stock_total()
	t.check(c.deconstruct(id) == "a company owns it", "refused with the reason")
	s.enqueue(Commands.deconstruct(s.tick, id))
	s.step()
	s.step()
	t.check(c.building(id) != null and c.stock_total() <= had, "still there, and the state got nothing (%d, had %d)" % [c.stock_total(), had])
	# It closed: the empty building may go, for the goods in it only.
	var b = c.building(id)
	c.econ_abandon(_cell(b), 0)
	b.out[Defs.Res.LOGS] = 5
	had = c.stock_total()
	var share := 0   # what a public building would give back: it must fit, or the check below would prove nothing
	for n in Defs.cost_of(b):
		share += int(n) * Defs.DECONSTRUCT_REFUND_PCT / 100
	t.check(share > 0 and c.storage_free() >= share + 5, "room for a refund (%d free, the share is %d)" % [c.storage_free(), share])
	t.check(c.deconstruct(id) == "" and c.building(id) == null, "a closed company's building can be removed")
	t.check(c.stock_total() == had + 5, "only the 5 goods in it come back (%d)" % (c.stock_total() - had))

## An unfinished site of a company, and a public work the state ordered and paid for.
func test_company_site_and_public_work(t) -> void:
	var s = _sim()
	var c = s.colony
	var site: int = CitFood.new()._build(s, "woodcutter", true)
	t.check(site > 0 and not c.building(site).done, "a site (%d)" % site)
	if site == 0:
		return
	c.building(site)["eo"] = FIRM
	t.check(not c.cancel(site) and c.building(site) != null, "a company's site can't be cancelled")
	t.check(c.deconstruct(site) == "a company owns it" and c.building(site) != null, "nor removed")
	c.building(site).erase("eo")
	t.check(c.cancel(site) and c.building(site) == null, "the state's own site can")
	var work := _econ(s, "woodcutter", STATE)
	t.check(work > 0, "a public work (%d)" % work)
	if work == 0:
		return
	var want := 0
	var cost: Array = Defs.cost_of(c.building(work))
	for r in Defs.RES_COUNT:
		want += int(cost[r]) * Defs.DECONSTRUCT_REFUND_PCT / 100
	var had: int = c.stock_total()
	t.check(c.deconstruct(work) == "" and c.stock_total() == had + want and want > 0,
		"the state's own public work is removed for its share as before (%d, want %d)" % [c.stock_total() - had, want])

## The real hold to remove, and the panel's hint, on a company's building and on one whose company closed.
func scene_test_company_building_remove_button(t) -> void:
	var u = JobsUi.new()
	var m = u._new_main(t, true, true)
	u._steps(m, 3)
	var s = m.sim
	var c = s.colony
	var id := _econ(s, "farm", FIRM)
	t.check(id > 0, "a company's farm (%d)" % id)
	if id == 0:
		m.free()
		return
	var b = c.building(id)
	var bt := Vector2i(int(b.x), int(b.y))
	s.hero_x = bt.x * Defs.SUB + Defs.SUB / 2
	s.hero_y = bt.y * Defs.SUB + Defs.SUB / 2
	m.select_building(id)
	u._hud_refresh(m, id)
	t.check(not m.hud_colony._hint.visible, "no remove hint ('%s')" % m.hud_colony._hint.text)
	m._left_press(m.tile_to_screen(bt))
	t.check(m._left_mode != "decon" and m._decon_id == 0, "hold to remove does not start ('%s')" % m._left_mode)
	t.check(String(m.hud.toast_text()).begins_with("A company owns that"), "it says why ('%s')" % m.hud.toast_text())
	m._left_released()
	c.econ_abandon(_cell(b), 0)
	m.select_building(id)
	u._hud_refresh(m, id)
	t.check(m.hud_colony._hint.visible and m.hud_colony._hint.text == "Hold left click to remove it. Only the goods inside come back.", "closed: the hint ('%s')" % m.hud_colony._hint.text)
	var said := 0                         # lane nits: the owner line and the hint both said it
	for l: Label in m.hud_colony.panel.find_children("*", "Label", true, false):
		if l.is_visible_in_tree():
			said += l.text.count("no refund")
	t.check(said == 1, "closed: the panel says no refund once (%d)" % said)
	m._left_press(m.tile_to_screen(bt))
	t.check(m._left_mode == "decon" and m._decon_id == id, "closed: hold to remove starts ('%s')" % m._left_mode)
	m._left_released()
	m.free()

# --- 3: removing a bigger store ------------------------------------------------------------------------------------

func test_remove_upgraded_store_checks_its_real_room(t) -> void:
	for how in ["level", "tech"]:
		var s = _sim()
		var c = s.colony
		var id: int = CitFood.new()._build(s, "warehouse")
		if id == 0:
			t.check(false, "setup: a warehouse")
			return
		var b = c.building(id)
		var base := int(Defs.bdef("warehouse").store)
		if how == "level":
			c.set_lv(b, 4)
		else:
			c.tech.unlock_all(true)
		c._bld_changed()
		var room := int(Levels.row(b).get("store", 0)) + Industry.store_bonus(c, b)
		t.check(room > base + 20, "%s: it holds %d, its kind's first size %d" % [how, room, base])
		var cap: int = c.capacity()
		c.stock = Defs.zeros()
		c.stock[Defs.Res.STONE] = cap - base - 10     # fits without its first size, not without its real room
		var had: int = c.stock_total()
		t.check(c.deconstruct(id) != "" and c.building(id) != null, "%s: refused, its goods fit nowhere else (%d of %d)" % [how, had, cap])
		c.stock[Defs.Res.STONE] -= 10 + room - base
		if c.building(id) != null:
			t.check(c.stock[Defs.Res.STONE] >= 0 and c.deconstruct(id) == "", "%s: with room for all of them it goes" % how)
			t.check(c.capacity() == cap - room, "%s: and takes exactly that room along (%d)" % [how, cap - c.capacity()])

# --- 5: a command nested too deep ----------------------------------------------------------------------------------

func _deep_text(n: int) -> String:
	return JSON.stringify(Commands.attack(0, false)).trim_suffix("}") + ",\"deep\":" + "[".repeat(n) + "]".repeat(n) + "}"

static func _reads(text: String) -> bool:
	return JSON.new().parse(text) == OK

class Refused extends RefCounted:
	var got: Array = []
	func add(slot: int, why: String) -> void:
		got.append([slot, why])

## The deepest command a client's message can carry must not make the turn it lands in unreadable.
func test_deep_command_does_not_stop_the_turns(t) -> void:
	var lo := 1
	var hi := 5000
	while hi - lo > 1:
		var mid := (lo + hi) / 2
		if _reads("{\"t\":\"in\",\"u\":1,\"c\":[%s]}" % _deep_text(mid)):
			lo = mid
		else:
			hi = mid
	print("  [fix-1222] deepest list a message can carry: %d; the same command in a bundle reads: %s" % [lo,
		_reads("{\"u\":1,\"c\":[[1,[%s]]]}" % _deep_text(lo))])
	var L = TestLockstep.Loop.new(737373)
	var no := Refused.new()
	L.host.input_refused.connect(no.add)
	L.run(20)
	L.join()
	L.run(60)
	var m = JSON.parse_string("{\"t\":\"in\",\"u\":1,\"c\":[%s]}" % _deep_text(lo))
	t.check(m is Dictionary, "the client's message reads")
	var turn: int = L.host.turn
	L.host.host_input(1, turn + 1, m.c)
	L.run(40)
	t.check(L.host.turn > turn + 5, "the turns go on (%d, was %d)" % [L.host.turn, turn])
	t.check(no.got.size() == 1 and int(no.got[0][0]) == 1, "the command is refused, once (%s)" % [no.got])
	L.dispose()

## 16 levels pass, 17 do not; every real command is far under that.
func test_command_depth_limit(t) -> void:
	var L = TestLockstep.Loop.new(737373)
	L.run(20)
	L.join()
	L.run(60)
	var ok = JSON.parse_string(_deep_text(15))     # the command itself is the first level
	var bad = JSON.parse_string(_deep_text(16))
	t.check(L.host._allowed(1, [ok]).size() == 1, "16 deep is taken")
	t.check(L.host._allowed(1, [bad]).is_empty(), "17 deep is not")
	t.check(L.host._allowed(1, [bad, Commands.attack(0, false)]).size() == 1, "the others with it still are")
	L.dispose()

# --- 6: the picked level in the next world -------------------------------------------------------------------------

func scene_test_next_world_forgets_picked_levels(t) -> void:
	var u = JobsUi.new()
	var m = u._new_main(t, false, false)
	var dock = m.build_mode.dock
	m.sim.colony.tech.unlock_all(true)
	dock.refresh(m.sim)
	for ch in dock._chips["woodcutter"]:
		if int(ch[2]) == 3:
			(ch[0] as Button).pressed.emit()             # the real level chip
	t.check(m.build_kind == "woodcutter" and m.build_lv == 3 and dock.level_of_pick("woodcutter") == 3,
		"Level 3 picked and in the hand (%s L%d)" % [m.build_kind, m.build_lv])
	m.set_hand("farm")
	m.set_hand("woodcutter")
	t.check(m.build_lv == 3, "in this world the pick is kept (L%d)" % m.build_lv)
	var s2 = Sim.new()
	s2.new_game(4243)
	m._attach(s2)
	t.check(m._hand_lv.is_empty(), "the next world starts with no picked levels (%s)" % [m._hand_lv])
	m.set_hand("farm")
	dock.refresh(s2)
	var fresh = load("res://ui/build_dock.gd").new()
	t.root.add_child(fresh)
	fresh.refresh(s2)
	t.check(dock.level_of_pick("woodcutter") == fresh.level_of_pick("woodcutter"),
		"the dock shows what a new one would (L%d, want L%d)" % [dock.level_of_pick("woodcutter"), fresh.level_of_pick("woodcutter")])
	t.check(dock.family_shown("homes") == fresh.family_shown("homes") and dock._chip_lock == fresh._chip_lock, "homes and the locks too")
	m.set_hand("woodcutter")
	t.check(m.build_lv < 3, "and the hand holds the base level (L%d)" % m.build_lv)
	t.root.remove_child(fresh)
	fresh.free()
	m.free()
