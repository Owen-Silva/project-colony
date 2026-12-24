extends RefCounted
## Lane brick-first: v0.3.2 built 40 level 3 buildings where v0.3.1 built 82. Nearly every level 3 waits for bricks, and
## the town's other workshops used up the stone its kiln needed. While public sites lack a good that the town's own kiln,
## cement works or glassworks can make, the other workshops now leave the stone and coal for exactly that much of it.

const Defs = preload("res://sim/defs.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Sim = preload("res://sim/sim.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const BrickT = preload("res://tests/test_bricks.gd")
const CitT = preload("res://tests/test_citizens_charter.gd")
const ToastT = preload("res://tests/test_toast_screens.gd")
const Contract = preload("res://ui/contract.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")
const R = Defs.Res

const SAYS := "Leaves the stone for the kiln: public buildings are waiting for bricks."

# --- Helpers ---------------------------------------------------------------------------------------------------------

static func _hold(c, r: int, n: int) -> void:
	c.stock[r] = n
	c.cit.pub[r] = n
	c.cit_host._need_tick = -1

static func _need(c, r: int) -> int:
	c.cit_host._need_tick = -1
	return int(c.cit_host._site_need(0, r))

static func _shop(s, kind: String) -> Dictionary:
	var c = s.colony
	var b := BrickT._add(s, kind, BrickT._spot(s, 2, 2))
	c.set_workers(int(b.id), 2)
	c.cit_host.held.erase(int(b.id))
	for r in b.inp.size():
		b.inp[r] = 0
	return b

## A public sawmill waits for the bricks of its level 3 and for nothing else; the reserve names nothing.
## [sim, kiln, mason, the stone those bricks take]
static func _waiting(s) -> Array:
	var c = s.colony
	var kiln := _shop(s, "kiln")
	var mason := _shop(s, "mason")
	for r in Defs.RES_COUNT:
		if c.econ != null and c.econ.chartered():
			c.econ.gov.reserve[r] = 0
	for r in [R.LOGS, R.PLANKS, R.CUT_STONE, R.IRON]:
		_hold(c, r, _need(c, r))
	_hold(c, R.BRICKS, 0)
	var out_n := int(Defs.bdef("kiln").craft.out_n)
	return [s, kiln, mason, (_need(c, R.BRICKS) + out_n - 1) / out_n * 2]

# --- The rule --------------------------------------------------------------------------------------------------------

func test_brick_first_mason_leaves_the_stone(t) -> void:
	var w := _waiting(BrickT._asking())
	var c = w[0].colony
	var h = c.cit_host
	var stone: int = w[3]
	t.check(stone > 0 and _need(c, R.STONE) == 0 and _need(c, R.CUT_STONE) == int(c.cit.held(0, R.CUT_STONE)), "setup: only bricks are missing (%d stone for them)" % stone)
	_hold(c, R.STONE, stone)
	t.check(h.makers_need(R.STONE) == stone, "the kiln takes %d stone for them: %d" % [stone, h.makers_need(R.STONE)])
	t.check(h.makers_need(R.COAL) == stone / 2, "and %d coal: %d" % [stone / 2, h.makers_need(R.COAL)])
	t.check(h.avail_for(w[2], R.STONE) <= 0, "no stone is carried to the mason: %d" % h.avail_for(w[2], R.STONE))
	t.check(h.input_kept(w[2]) == R.STONE and h.pub_stocked(w[2]), "and its workers go: %d" % h.input_kept(w[2]))
	t.check(h.avail_for(w[1], R.STONE) == stone and h.input_kept(w[1]) == -1, "the kiln gets all of it: %d" % h.avail_for(w[1], R.STONE))
	_hold(c, R.STONE, stone + 10)
	t.check(h.avail_for(w[2], R.STONE) == 10 and h.input_kept(w[2]) == -1, "what is over is the mason's: %d" % h.avail_for(w[2], R.STONE))
	t.check(h.input_kept(w[2], 3) == R.STONE, "new workers come only a third above the line")
	_hold(c, R.STONE, stone * 4 / 3 + 1)
	t.check(h.input_kept(w[2], 3) == -1, "and there they come")
	_hold(c, R.STONE, stone)
	w[1].inp[R.STONE] = 6
	c.cit_host._need_tick = -1
	t.check(h.makers_need(R.STONE) == stone - 6, "stone that lies in the kiln counts: %d" % h.makers_need(R.STONE))
	w[1].inp[R.STONE] = 0
	w[1].out[R.BRICKS] = 4
	c.cit_host._need_tick = -1
	t.check(h.makers_need(R.STONE) == stone - 4, "so do bricks that lie in it: %d" % h.makers_need(R.STONE))
	w[1].out[R.BRICKS] = 0
	_hold(c, R.BRICKS, _need(c, R.BRICKS))
	t.check(h.makers_need(R.STONE) == 0 and h.avail_for(w[2], R.STONE) == stone and h.input_kept(w[2]) == -1, "the bricks are there: the mason works on")

func test_brick_first_only_for_a_kiln_that_can_work(t) -> void:
	var w := _waiting(BrickT._asking())
	var c = w[0].colony
	var h = c.cit_host
	var k: Dictionary = w[1]
	_hold(c, R.STONE, w[3])
	var none := func(why: String) -> void:
		h._need_tick = -1
		t.check(h.makers_need(R.STONE) == 0 and h.input_kept(w[2]) == -1 and h.avail_for(w[2], R.STONE) == int(w[3]), "%s: nothing is left lying (%d)" % [why, h.makers_need(R.STONE)])
	c.stock[R.BRICKS] = 0
	k["fire"] = 50
	none.call("it burns")
	k.erase("fire")
	k["unreach"] = int(c.tick) + 500
	none.call("no way to it")
	k.erase("unreach")
	k["eo"] = 1
	none.call("a company's")
	k.erase("eo")
	c.set_workers(int(k.id), 0)
	k["workers"] = 0
	h.held[int(k.id)] = 0
	none.call("the player sent its workers away")
	h.held.erase(int(k.id))
	h._need_tick = -1
	t.check(h.makers_need(R.STONE) == int(w[3]), "empty but open to workers: the stone waits for them (%d)" % h.makers_need(R.STONE))
	k.done = false
	none.call("not built yet")
	k.done = true

## The mason works on where public sites lack its cut stone too.
func test_brick_first_cut_stone_missing_too(t) -> void:
	var w := _waiting(BrickT._asking())
	var c = w[0].colony
	var h = c.cit_host
	_hold(c, R.STONE, w[3])
	_hold(c, R.CUT_STONE, _need(c, R.CUT_STONE) - 1)
	t.check(h.makers_need(R.STONE) == int(w[3]), "setup: the kiln waits for stone")
	t.check(h.input_kept(w[2]) == -1 and h.avail_for(w[2], R.STONE) == int(w[3]), "one cut stone is missing: the mason works (%d)" % h.avail_for(w[2], R.STONE))
	_hold(c, R.CUT_STONE, _need(c, R.CUT_STONE))
	t.check(h.input_kept(w[2]) == R.STONE and h.avail_for(w[2], R.STONE) <= 0, "it is there: the stone is the kiln's")

## With nothing in the reserve, the stone an open public site itself waits for keeps the mason's workers away too.
func test_brick_first_site_at_reserve_zero(t) -> void:
	var w := _waiting(BrickT._asking())
	var c = w[0].colony
	var h = c.cit_host
	_hold(c, R.BRICKS, _need(c, R.BRICKS))
	c._add_building(c._new_building("barracks", posmod(c.home.x + 20, Defs.WORLD_W), c.home.y))
	for r in [R.LOGS, R.PLANKS, R.CUT_STONE, R.IRON, R.BRICKS]:
		_hold(c, r, _need(c, r))
	var need := _need(c, R.STONE)
	t.check(need > 0 and h.makers_need(R.STONE) == 0 and h._state_keep(R.STONE) == 0, "setup: a site waits for %d stone, no kiln, no reserve" % need)
	_hold(c, R.STONE, need)
	t.check(h.avail_for(w[2], R.STONE) <= 0 and h.input_kept(w[2]) == R.STONE, "the mason rests: %d" % h.input_kept(w[2]))
	t.check(Contract.left_for(c, w[2]) == "" and Contract.saved_input(c, w[2]) == "stone", "and its card says the old words, no kiln")
	_hold(c, R.STONE, need + 1)
	t.check(h.input_kept(w[2]) == -1, "one more stone: it works")

## Before the charter nothing changes.
func test_brick_first_before_the_charter(t) -> void:
	var s = CitT._town(515)
	var c = s.colony
	BrickT._techs(c)
	BrickT._level_up(s)
	t.check(not c.cit.chartered, "setup: no charter")
	var w := _waiting(s)
	var h = c.cit_host
	_hold(c, R.STONE, int(w[3]) + _need(c, R.STONE))
	t.check(h.makers_need(R.STONE) > 0, "setup: bricks are missing")
	t.check(h.input_kept(w[2]) == -1, "nobody is sent away")
	t.check(h.avail_for(w[2], R.STONE) == int(w[3]), "and the mason has all but what sites need: %d of %d" % [h.avail_for(w[2], R.STONE), int(w[3])])

# --- The words -------------------------------------------------------------------------------------------------------

func test_brick_first_words(t) -> void:
	var w := _waiting(BrickT._asking())
	var c = w[0].colony
	_hold(c, R.STONE, w[3])
	t.check(Contract.left_for(c, w[2]) == SAYS, "the mason: '%s'" % Contract.left_for(c, w[2]))
	t.check(Contract.left_for(c, w[1]) == "", "the kiln itself: '%s'" % Contract.left_for(c, w[1]))
	var lines := "\n".join(ColonyHud.building_lines(w[0], w[2]))
	t.check(lines.contains("Status: leaves the stone") and not lines.contains("saves its"), "its panel: %s" % lines)
	c.econ.gov.reserve[R.STONE] = int(w[3])
	c.cit_host._need_tick = -1
	lines = "\n".join(ColonyHud.building_lines(w[0], w[2]))
	t.check(Contract.left_for(c, w[2]) == "" and lines.contains("the town saves its stone"), "the town keeps that stone anyway: the old words: %s" % lines)

func scene_test_brick_first_card(t) -> void:
	for vp: Vector2i in [Vector2i(393, 852), Vector2i(1280, 720)]:
		var w := _waiting(BrickT._asking())
		var c = w[0].colony
		_hold(c, R.STONE, w[3])
		var m = ToastT.new()._main_at(t, vp)
		m.sim = w[0]
		m.select_building(int(w[2].id))
		var cr = m.hud_colony.crew
		cr.show_building(m.sim, w[2])
		for i in 4:
			ToastT._sort(m.hud_colony.root)
		var why: String = load("res://ui/bldg_crew.gd").add_refusal(m.sim, int(w[2].id))
		var box: Rect2 = cr.add_why.get_global_rect()
		var font: Font = cr.add_why.get_theme_font("font")
		var size: int = cr.add_why.get_theme_font_size("font_size")
		var word := 0.0
		for p in SAYS.split(" "):
			word = maxf(word, font.get_string_size(p, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x)
		print("BRICKFIRST card %d: '%s' refusal '%s' box %s longest word %d" % [vp.x, cr.add_why.text, why, box, int(word)])
		t.check(why == "", "%d: setup: someone could be sent there: '%s'" % [vp.x, why])
		t.check(cr.add_why.text == SAYS and cr.add_why.visible, "%d: the card says '%s'" % [vp.x, cr.add_why.text])
		t.check(box.position.x >= 0.0 and box.end.x <= m.get_viewport().get_visible_rect().size.x + 0.5, "%d: inside the window: %s" % [vp.x, box])
		t.check(cr.add_why.autowrap_mode != TextServer.AUTOWRAP_OFF and word <= box.size.x and cr.add_why.get_visible_line_count() == cr.add_why.get_line_count(), "%d: every line shows: %d of %d" % [vp.x, cr.add_why.get_visible_line_count(), cr.add_why.get_line_count()])
		m.get_viewport().queue_free()

# --- The reserve on signing day --------------------------------------------------------------------------------------

func test_brick_first_floor_at_signing(t) -> void:
	var gov = BrickT._chartered().colony.econ.gov
	var pub: Array = []
	pub.resize(Defs.RES_COUNT)
	pub.fill(0)
	pub[R.PLANKS] = 250
	pub[R.IRON] = 7
	gov.charter_init({"public_stock": pub})
	# (iron: Defs.BUILDINGS, the first buildings, cost none, and the office never kept any)
	for row in [[R.LOGS, DC.store_base(R.LOGS)], [R.STONE, DC.store_base(R.STONE)], [R.CUT_STONE, DC.store_base(R.CUT_STONE)], [R.PLANKS, 250],
			[R.IRON, 0], [R.BRICKS, 0], [R.STEEL, 0], [R.FOOD, 0], [R.BREAD, 0], [R.CLOTH, 0]]:
		t.check(int(gov.reserve[row[0]]) == int(row[1]), "%s: keeps %d, wanted %d" % [Defs.RES_NAMES[row[0]], gov.reserve[row[0]], row[1]])
	gov.charter_init({})
	t.check(int(gov.reserve[R.LOGS]) == 0, "a town without citizens keeps what it kept: %d" % gov.reserve[R.LOGS])

## An older save keeps the reserve it signed with.
func test_brick_first_old_save(t) -> void:
	var s = BrickT._chartered()
	var gov = s.colony.econ.gov
	for r in [R.LOGS, R.STONE, R.CUT_STONE]:
		gov.reserve[r] = 3
	var s2 = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_json(s, 1), s2) == "", "it loads")
	for r in [R.LOGS, R.STONE, R.CUT_STONE]:
		t.check(int(s2.colony.econ.gov.reserve[r]) == 3, "%s: %d" % [Defs.RES_NAMES[r], s2.colony.econ.gov.reserve[r]])
	t.check(s2.state_hash() == s.state_hash(), "the same town")
