extends RefCounted
## Lane small-5: a glassworks, cement works or kiln that stood still because the town kept its stone said "Stocked to its
## line. The crew works elsewhere until it runs down." with no glass at all, and its status was "target reached". Now it
## says what it waits for, that the town keeps it, and what the player can do. The same for every workshop and input.

const Defs = preload("res://sim/defs.gd")
const Automation = preload("res://sim/automation.gd")
const Contract = preload("res://ui/contract.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")
const GovScreen = preload("res://ui/gov_screen.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const BrickT = preload("res://tests/test_bricks.gd")
const FirstT = preload("res://tests/test_brick_first.gd")
const ToastT = preload("res://tests/test_toast_screens.gd")
const R = Defs.Res

const WHY_W := 212      # art px of a building row's reason in the Works list (test_play_fix.gd)
const KEPT := "Waits for stone: kept by the town. Lower the stone reserve (Economy, Taxes & levers) or get more stone."

# --- Helpers ---------------------------------------------------------------------------------------------------------

## Public workshops that make a good (not a meal: those never rest at a line) out of others.
static func _kinds() -> Array:
	var out := []
	for tab in [Defs.BUILDINGS, Defs.BUILDINGS_S3, Defs.BUILDINGS_MODERN]:
		for kind: String in tab:
			out.append(kind)
	out.append_array(Defs.TOWN_PLANTS)
	return out.filter(func(kind):
		var b := {"kind": kind}
		var d: Dictionary = Defs.bdef(kind)
		if not (d.has("recipe") or d.has("craft")) or Automation.inputs(b).is_empty():
			return false
		var o = d.recipe.out if d.has("recipe") else d.craft.out
		return typeof(o) == TYPE_INT and int(Defs.MEAL_VALUE[int(o)]) == 0)

static func _name(r: int) -> String:
	return String(Defs.RES_NAMES[r]).to_lower()

## Nobody works in it and the player set no count: the crew decides.
static func _empty(c, b: Dictionary) -> void:
	c.set_workers(int(b.id), 0)
	b.workers = 0
	c.cit_host.held.erase(int(b.id))

## Plenty of everything, no reserves, and of `good` just what open sites wait for (0 where none do).
static func _plenty(c, good: int) -> void:
	for r in Defs.RES_COUNT:
		c.econ.gov.set_reserve(r, 0)
		FirstT._hold(c, r, 5000)
	FirstT._hold(c, good, FirstT._need(c, good))

# --- The words -------------------------------------------------------------------------------------------------------

func test_kept_input_every_workshop(t) -> void:
	var s = BrickT._asking()
	var c = s.colony
	var h = c.cit_host
	var kinds := _kinds()
	t.check(kinds.size() >= 9 and Defs.TOWN_PLANTS.all(func(k): return kinds.has(k)), "setup: the workshops: %s" % [kinds])
	var seen := {}
	for kind: String in kinds:
		var size: Vector2i = Defs.bdef(kind).size
		var at: Vector2i = BrickT._spot(s, size.x, size.y)
		t.check(at.x >= 0, "setup: room for the %s" % kind)
		if at.x < 0:
			continue
		var b: Dictionary = BrickT._add(s, kind, at)
		_empty(c, b)
		var good: int = Automation.output_res(c, b)
		for row in Automation.inputs(b):
			var r := int(row[0])
			if int(Defs.MEAL_VALUE[r]) > 0:
				continue                       # no reserve holds food from anyone
			seen[r] = true
			var it := "%s, %s" % [kind, _name(r)]
			_plenty(c, good)
			c.econ.gov.set_reserve(r, 200)
			FirstT._hold(c, r, 150)
			t.check(FirstT._need(c, r) * 4 < 450 and h.pub_stocked(b), "%s: setup: it rests, 200 kept, 150 there" % it)
			var why: String = h.pub_staff_why(int(b.id))
			var face: String = GovScreen.pub_why_face(why)
			t.check(face.begins_with("Waits for %s: " % _name(r)), "%s: it waits, and for what: '%s'" % [it, why])
			t.check(why.contains("Lower the %s reserve" % _name(r)) and why.contains("get more %s" % _name(r)), "%s: what the player can do: '%s'" % [it, why])
			t.check(face.ends_with(".") and PixelFont.text_width(face) <= WHY_W, "%s: fits the row: %d '%s'" % [it, PixelFont.text_width(face), face])
			var st: String = c.building_status(b)
			t.check(st == "the town saves its %s" % _name(r), "%s: status '%s'" % [it, st])
			var lines := "\n".join(ColonyHud.building_lines(s, b))
			t.check(lines.contains("Status: the town saves its %s" % _name(r)) and not lines.contains("has enough"), "%s: its panel: %s" % [it, lines])
			FirstT._hold(c, r, 0)
			why = h.pub_staff_why(int(b.id))
			t.check(why == "Waits for %s: the town has none. Get more %s." % [_name(r), _name(r)], "%s: none there: '%s'" % [it, why])
			t.check(PixelFont.text_width(GovScreen.pub_why_face(why)) <= WHY_W, "%s: fits the row: '%s'" % [it, GovScreen.pub_why_face(why)])
			t.check(c.building_status(b) == "the town has no %s" % _name(r), "%s: none there: status '%s'" % [it, c.building_status(b)])
			# Enough of its own good: the old words are true, whatever is kept.
			FirstT._hold(c, good, FirstT._need(c, good) + 400)
			t.check(String(h.pub_staff_why(int(b.id))).begins_with("Stocked to its line.") and c.building_status(b) == "target reached",
				"%s: enough made: '%s', '%s'" % [it, h.pub_staff_why(int(b.id)), c.building_status(b)])
	t.check(seen.has(R.STONE) and seen.has(R.COAL) and seen.size() >= 5, "setup: inputs looked at: %s" % [seen.keys().map(_name)])

## A stop line of the player's own stays "at its line", and an input kept only for building sites or for the kiln does not
## tell him to lower a reserve.
func test_kept_input_other_reasons(t) -> void:
	var w := FirstT._waiting(BrickT._asking())
	var c = w[0].colony
	var h = c.cit_host
	var mason: Dictionary = w[2]
	_empty(c, mason)
	FirstT._hold(c, R.STONE, w[3])
	var why: String = h.pub_staff_why(int(mason.id))
	t.check(GovScreen.pub_why_face(why) == "Leaves the stone for the kiln." and why.contains("waiting for bricks") and not why.contains("reserve"), "left for the kiln: '%s'" % why)
	t.check(PixelFont.text_width(GovScreen.pub_why_face(why)) <= WHY_W, "fits the row")
	FirstT._hold(c, R.BRICKS, FirstT._need(c, R.BRICKS))
	c._add_building(c._new_building("barracks", posmod(c.home.x + 20, Defs.WORLD_W), c.home.y))
	for r in [R.LOGS, R.PLANKS, R.CUT_STONE, R.IRON, R.BRICKS]:
		FirstT._hold(c, r, FirstT._need(c, r))
	FirstT._hold(c, R.STONE, FirstT._need(c, R.STONE))
	why = h.pub_staff_why(int(mason.id))
	t.check(why == "Waits for stone: kept for building sites. Get more stone.", "a site waits for it: '%s'" % why)
	t.check(PixelFont.text_width(GovScreen.pub_why_face(why)) <= WHY_W, "fits the row")
	mason["target"] = 1
	FirstT._hold(c, R.CUT_STONE, 50)
	why = h.pub_staff_why(int(mason.id))
	t.check(why.begins_with("Stocked to its line.") and c.building_status(mason) == "target reached", "the player's own stop line: '%s', '%s'" % [why, c.building_status(mason)])

func scene_test_kept_input_card(t) -> void:
	for vp: Vector2i in [Vector2i(320, 568), Vector2i(393, 852), Vector2i(1280, 720)]:
		var s = BrickT._asking()
		var c = s.colony
		var b := FirstT._shop(s, "glassworks")
		_empty(c, b)
		_plenty(c, R.GLASS)
		c.econ.gov.set_reserve(R.STONE, 200)
		FirstT._hold(c, R.STONE, 150)
		var m = ToastT.new()._main_at(t, vp)
		m.sim = s
		m.select_building(int(b.id))
		var hc = m.hud_colony
		var cr = hc.crew
		cr.show_building(s, b)
		FirstT._settle(m)
		var view: Rect2 = m.get_viewport().get_visible_rect().grow(0.5)
		var turns := 0                               # of the mouse wheel over the card's middle part, until the sentence shows whole
		while turns < 60 and not FirstT._in_sight(hc, view, cr.add_why):
			turns += 1
			var e := InputEventMouseButton.new()
			e.button_index = MOUSE_BUTTON_WHEEL_DOWN
			e.pressed = true
			e.factor = 1.0
			e.position = hc._mid_box.get_global_rect().get_center()
			e.global_position = e.position
			m.get_viewport().push_input(e, true)
			FirstT._settle(m)
		print("KEPT card %d: '%s' box %s, wheel turns %d, panel %s" % [vp.x, cr.add_why.text, cr.add_why.get_global_rect(), turns, hc.panel.get_global_rect()])
		t.check(cr.add_why.text == KEPT and cr.add_why.visible, "%d: the card says '%s'" % [vp.x, cr.add_why.text])
		t.check(view.encloses(hc.panel.get_global_rect()), "%d: the card is inside the window: %s" % [vp.x, hc.panel.get_global_rect()])
		t.check(FirstT._in_sight(hc, view, cr.add_why), "%d: the sentence shows whole: %s in %s" % [vp.x, cr.add_why.get_global_rect(), hc._mid_box.get_global_rect()])
		t.check(cr.add_why.get_visible_line_count() == cr.add_why.get_line_count(), "%d: every line shows: %d of %d" % [vp.x, cr.add_why.get_visible_line_count(), cr.add_why.get_line_count()])
		m.get_viewport().queue_free()
