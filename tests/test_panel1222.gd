extends RefCounted
## Lane panel-1222 (the building panel, playtest rows 3, 4, 5, 6, 10, 25): a level's crew everywhere, the panel never
## past the screen, the panel's numbers at the building's level, a public level up that gets its goods and hands, no
## "all ready" beside "have 0", and plain words.

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const Automation = preload("res://sim/automation.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")
const ColonyHud = preload("res://ui/colony_hud.gd")
const LevelsPanel = preload("res://ui/levels_panel.gd")
const BldgCrew = preload("res://ui/bldg_crew.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const CP = preload("res://tests/test_crew_post.gd")
const CW = preload("res://tests/test_crew_wage.gd")
const LV = preload("res://tests/test_levels_sim.gd")
const HUD = preload("res://tests/test_uifix_hud.gd")

# --- Row 3: a level's crew ---------------------------------------------------------------------------------------

func test_public_building_takes_its_levels_crew(t) -> void:
	var filled := 0
	for kind: String in ["farm", "woodcutter", "sawmill"]:
		var w = CP.new()
		var s = w._world(1222)
		var c = s.colony
		c.cit.pub[Defs.Res.FOOD] = int(c.cit.pub[Defs.Res.FOOD]) + 1000
		c.cit.gov.food_in = PackedInt32Array([0, 1000, 1000])
		var bid: int = w._build(s, kind)
		var b = c.building(bid)
		if b == null:
			t.check(false, "%s: no room to place it" % kind)
			continue
		var one := Levels.workers(kind, 1)
		var lv := 2
		while Levels.workers(kind, lv) <= one:
			lv += 1
		t.check(Levels.crew_max(b) == one, "%s: level 1 takes %d: %d" % [kind, one, Levels.crew_max(b)])
		b.lv = lv
		var want := Levels.workers(kind, lv)
		var h = w._host(s)
		t.check(Levels.crew_max(b) == want and h.pub_staff_want(bid) == want,
			"%s level %d takes %d: crew_max %d, the town wants %d" % [kind, lv, want, Levels.crew_max(b), h.pub_staff_want(bid)])
		var crew: Array = w._crew(s, want + 1)
		if crew.size() <= want:
			t.check(false, "%s: only %d crew for %d places" % [kind, crew.size(), want])
			continue
		if Automation._can_work(c, b) and not h.pub_stocked(b, 3):   # a woodcutter with no tree in reach gets nobody
			h._staff_step(h.STAFF_TICKS - 1)
			t.check(int(b.workers) == want, "%s level %d: the town fills all %d places: %d" % [kind, lv, want, int(b.workers)])
			filled += 1
		c.set_workers(bid, 0)
		for i in want:
			t.check(w._post(s, crew[i], bid) == "", "%s level %d: place %d of %d by hand" % [kind, lv, i + 1, want])
		t.check(int(b.workers) == want, "%s level %d: %d of %d by hand" % [kind, lv, int(b.workers), want])
		t.check(w._post(s, crew[want], bid) != "", "%s level %d: one more is refused" % [kind, lv])
		var full: Dictionary = {}
		for row: Dictionary in UiApi.pub_staff(s):
			if int(row.get("bid", row.get("id", 0))) == bid:
				full = row
		t.check(int(full.get("cap", -1)) == want, "%s: the Government list says %d places: %s" % [kind, want, str(full)])
	t.check(filled >= 2, "the town itself filled %d of the 3 kinds" % filled)

func test_firm_building_wants_its_levels_crew(t) -> void:
	var s = CW._town(43, true)
	var c = s.colony
	var h = c.cit_host
	h._firm_sync()
	var seen := 0
	for i in h._fs_bid.size():
		var b = c.building(int(h._fs_bid[i]))
		if b == null or not b.done or not Levels.has_levels(String(b.kind)) or Levels.crew_max(b) <= 0:
			continue
		var was := Levels.crew_max(b)
		h._fs_need[i] = 99
		b.lv = 4 if Levels.valid_level(String(b.kind), 4) else 3
		h._firm_sync()
		t.check(Levels.crew_max(b) > was and int(h._fs_want[i]) == Levels.crew_max(b),
			"%s at level %d: the firm fills %d, crew_max %d (was %d)" % [b.kind, int(b.lv), int(h._fs_want[i]), Levels.crew_max(b), was])
		seen += 1
	t.check(seen > 0, "the town has a firm's building with levels: %d" % seen)

# --- Row 5: the panel's numbers at the level the building stands at --------------------------------------------------

static func _text(s, b) -> String:
	return "\n".join(ColonyHud.building_lines(s, b))

func test_panel_lines_follow_the_level(t) -> void:
	var r: Array = LV._arena(1223)
	var s = r[0]
	var c = r[1]
	var h: Vector2i = r[2]
	var house = LV._built(c, h, "house", 12, 12)
	var saw = LV._built(c, h, "sawmill", 12, 4)
	t.check(house != null and saw != null, "a house and a sawmill placed")
	if house == null or saw == null:
		return
	var rc: Dictionary = Defs.bdef("sawmill").recipe
	for lv in [1, 2, 4, 6]:
		saw.lv = lv
		var d := Levels.row(saw)
		var bt := Levels.batch_of(d)
		var secs := float(rc.ticks) * 100.0 / Levels.speed_of(d) / Defs.TICK_RATE
		var tx := _text(s, saw)
		t.check(tx.contains("(%.0f s per worker)" % secs) and tx.contains("%d " % (int(rc.out_n) * bt)),
			"sawmill level %d: %.1f s a cycle, x%d: %s" % [lv, secs, bt, tx])
		t.check(tx.contains("waiting: %d/%d" % [int(saw.inp[int(rc["in"])]), Automation.in_cap(saw)]), "sawmill level %d: room for %d: %s"
			% [lv, Automation.in_cap(saw), tx])
	saw.erase("lv")
	t.check(_text(s, saw).contains("(%.0f s per worker)" % (float(rc.ticks) / Defs.TICK_RATE)), "sawmill level 1: its old numbers")
	# through the real level up: the numbers change with it
	t.check(_text(s, house).contains("Beds used: 0/%d" % Levels.beds("house", 1)), "wood house beds: %s" % _text(s, house))
	house.kind = "stone_house"
	for lv in [3, 4]:
		house.up = lv
		house.up_dl = Defs.zeros()
		house.up_inc = Defs.zeros()
		house.up_prog = 0
		house.up_by = 0
		Levels.finish_upgrade(c, house)
		t.check(Levels.lv(house) == lv and _text(s, house).contains("Beds used: 0/%d" % Levels.beds("stone_house", lv)),
			"home level %d has %d beds: %s" % [lv, Levels.beds("stone_house", lv), _text(s, house)])
	for b in c.buildings:
		if b.kind == "storage" and b.done:
			b.kind = "warehouse"
			b.lv = 4
			t.check(_text(s, b).contains("Holds %d goods" % Levels.store("warehouse", 4)), "storage level 4: %s" % _text(s, b))
			break

# --- Row 10: missing goods are never "all ready" ---------------------------------------------------------------------

static func _needs(st: Dictionary) -> String:
	for l in st.lines:
		if String(l).begins_with("What it needs:"):
			return String(l)
	return ""

func test_missing_goods_are_not_all_ready(t) -> void:
	var r: Array = LV._arena(1224)
	var c = r[1]
	var b = LV._built(c, r[2], "house", 12, 12)
	t.check(b != null, "a house placed")
	if b == null:
		return
	c.tech.unlock_all()
	var cost: Array = Levels.step_cost("house", 2)
	for q in cost.size():
		c.stock[q] = 0
	var st: Dictionary = LevelsPanel.state(c, b)
	t.check(not _needs(st).contains("all ready") and _needs(st).contains(LevelsPanel.CROSS), "nothing in storage: %s" % _needs(st))
	for q in cost.size():
		if int(cost[q]) > 0:
			t.check(_needs(st).contains("%d more %s" % [int(cost[q]), Defs.RES_NAMES[q]]), "names %s: %s" % [Defs.RES_NAMES[q], _needs(st)])
	t.check(String(st.why) == "" and st.lines.has("You can start now. The work waits for the missing goods."), "says the start is allowed: %s" % str(st.lines))
	t.check(Levels.can_upgrade(c, b, 2) == "", "and the sim allows it")
	LV._fill(c, b, 2)
	st = LevelsPanel.state(c, b)
	t.check(_needs(st).contains("all ready") and not st.lines.has("You can start now. The work waits for the missing goods."),
		"every good there: %s" % str(st.lines))

# --- Row 6: a public level up gets its goods and its hands -----------------------------------------------------------

func test_public_level_up_finishes(t) -> void:
	var s = CW._town(43, true)
	var c = s.colony
	var h = c.cit_host
	c.tech.unlock_all()
	var w = CP.new()
	var b = null
	for kind: String in ["warehouse", "storage", "stone_house", "woodcutter"]:
		var id: int = w._build(s, kind)
		var x = c.building(id)
		if x == null or int(x.get("own", 0)) != 0:
			continue
		if kind == "storage":
			x.kind = "warehouse"
		x.lv = 3
		if Levels.can_upgrade(c, x, 4) == "":
			b = x
			break
	t.check(b != null, "a public building ready for level 4")
	if b == null:
		return
	w._crew(s, 4)
	var cost: Array = Levels.step_cost(String(b.kind), 4)
	var idle: int = h.staff_keep()
	var before: Array = []
	h._need_tick = -1
	for r in cost.size():
		before.append(h.build_want(r))
	t.check(Levels.apply_upgrade(c, {"id": int(b.id), "to": 4}) == "", "the level up starts")
	h._need_tick = -1
	for r in cost.size():
		if int(cost[r]) > 0:
			t.check(h.build_want(r) == int(before[r]) + int(cost[r]), "the state office wants the %d %s too: %d, was %d"
				% [int(cost[r]), Defs.RES_NAMES[r], h.build_want(r), int(before[r])])
			var more := maxi(0, int(cost[r]) - int(c.cit.held(0, r)))
			c.stock[r] = int(c.stock[r]) + more
			c.cit.pub[r] = int(c.cit.pub[r]) + more
			c.econ.gov.reserve[r] = maxi(int(c.econ.gov.reserve[r]), int(cost[r]))
			t.check(h.avail_up(b, r) > 0, "the crew may carry the reserve's %s to it: %d" % [Defs.RES_NAMES[r], h.avail_up(b, r)])
	t.check(h.staff_keep() > 0, "someone is kept free for it: %d (before: %d)" % [h.staff_keep(), idle])
	for day in 2:
		if b.has("up"):
			CW._sunrise(s)
	t.check(Levels.lv(b) == 4 and not b.has("up"), "%s is level 4 within two days: level %d, delivered %s of %s, work %d" % [b.kind,
		Levels.lv(b), str(b.get("up_dl", [])), str(cost), int(b.get("up_prog", 0))])

# --- Row 4 and 25: the panel on the screen -----------------------------------------------------------------------------

static func _kinds() -> Array:
	var out: Array = []
	for d: Dictionary in [Defs.BUILDINGS, Defs.BUILDINGS_S3, Defs.BUILDINGS_ARMY, Defs.BUILDINGS_MODERN,
			Defs.BUILDINGS_OUTPOST, Defs.BUILDINGS_JOBS, Defs.transport_rows()]:
		for k in d:
			if not out.has(k) and not Defs.is_army_piece(k):   # walls and guns are not colony buildings
				out.append(k)
	return out

func scene_test_panel1222_buttons_stay_on_screen(t) -> void:
	var keep: int = GameTheme.ui_scale
	var hud = HUD.new()
	for vp: Vector2i in HUD.SIZES:
		var m = hud._main_at(t, vp)
		hud._rich(m)
		var shown := 0
		var scrolled := 0
		var warned := 0
		var clicked := 0
		var at := _open_spot(m.sim)
		t.check(at.x >= 0, "%s: open ground to grow on" % vp)
		var shut: Dictionary = {}                 # why a panel had no live Upgrade button -> how many
		for kind: String in _kinds():
			for lv in _levels_of(kind):
				var r: Dictionary = _one_panel(t, hud, m, vp, kind, lv, at)
				shown += 1
				scrolled += int(r.scrolled)
				warned += int(r.warned)
				clicked += int(r.clicked)
				if not r.clicked:
					shut[r.shut] = int(shut.get(r.shut, 0)) + 1
		print("  panel1222 %s: %d panels, %d scroll their middle, %d with the power warning, %d Upgrade clicks" % [vp, shown, scrolled,
			warned, clicked])
		print("  panel1222 (%d) no live Upgrade button: %s" % [vp.y, str(shut)])
		t.check(warned > 0 and clicked > 0, "%s: the power warning and the Upgrade button were seen: %d, %d" % [vp, warned, clicked])
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

## A coal plant's panel from short to far too tall, a line at a time, with one to four red lines: it stays on the screen
## and stands still.
func scene_test_panel1222_every_height_stands_still(t) -> void:
	var keep: int = GameTheme.ui_scale
	var hud = HUD.new()
	for vp: Vector2i in HUD.SIZES:
		var m = hud._main_at(t, vp)
		hud._rich(m)
		var c = m.sim.colony
		var hc = m.hud_colony
		var h: Vector2i = m.sim.hero_tile()
		var bad: Array = []
		for kind: String in ["coal_generator", "sawmill", "stone_house"]:
			var b: Dictionary = c._new_building(kind, posmod(h.x + 20, Defs.WORLD_W), h.y + 40)
			b.done = true
			b.lv = 4
			c._add_building(b)
			hc.levels.unfold[Levels.family(kind)] = true
			m.select_building(int(b.id))
			hc.show_building(m.sim, int(b.id))
			var info: String = hc._info.text
			for red in 4:
				for n in 24:
					hc._alert.visible = true
					hc._alert.text = "No worker can walk to it from here. ".repeat(red + 1)
					hc._info.text = info + "\nOne more line.".repeat(n)
					hud._settle(m)
					var was: Rect2 = hc.panel.get_global_rect()
					hud._settle(m)
					var now: Rect2 = hc.panel.get_global_rect()
					if was != now or not Rect2(Vector2.ZERO, Vector2(vp)).encloses(now):
						bad.append("%s red %d lines %d: %s then %s" % [kind, red + 1, n, was, now])
			m.deselect()
			c.buildings.erase(b)
			c._by_id.erase(int(b.id))
		print("  panel1222 heights %s: %d of 288 bad" % [vp, bad.size()])
		t.check(bad.is_empty(), "%s: %d panels off the screen or moving: %s" % [vp, bad.size(), str(bad.slice(0, 4))])
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

static func _levels_of(kind: String) -> Array:
	if not Levels.has_levels(kind):
		return [-1]
	var out: Array = []
	for lv in [1, 3, 4, Levels.max_level(kind) - 1, Levels.max_level(kind)]:
		if Levels.valid_level(kind, lv) and not out.has(lv) and (Levels.family(kind) not in ["homes", "storage"] or lv > 2 or kind in ["house", "storage"]):
			out.append(lv)
	return out

## Open ground where a level 3 sawmill has room to grow, so the Upgrade buttons are live in every random world.
static func _open_spot(s) -> Vector2i:
	var c = s.colony
	var h: Vector2i = s.hero_tile()
	for d in range(6, 80):
		for dy in range(-20, 21):
			for x in [h.x + d, h.x - d]:
				var at := Vector2i(posmod(x, Defs.WORLD_W), h.y + dy)
				if c.placement_error("sawmill", at.x, at.y) != "":
					continue
				var b: Dictionary = c._new_building("sawmill", at.x, at.y)
				b.done = true
				b.lv = 3
				if Levels.grow_anchor(c, b, 4).x >= 0:
					return at
	return Vector2i(-1, -1)

func _one_panel(t, hud, m, vp: Vector2i, kind: String, lv: int, at: Vector2i) -> Dictionary:
	var s = m.sim
	var c = s.colony
	var hc = m.hud_colony
	var b: Dictionary = c._new_building(kind, at.x, at.y)
	b.done = true
	if lv > 0:
		b.lv = lv
	c._add_building(b)
	hc.levels.unfold[Levels.family(kind)] = true
	m.select_building(int(b.id))
	for i in 3:
		m._process(0.3)
		b["unreach"] = c.tick + 100000                # the red "can't reach" lines too: the tallest panel
		c.tech.chartered = true                       # stage 4 open: the big steps can start, with their power warning
		for g: String in Levels.gate_techs(kind, lv + 1):
			c.tech.done[g] = true                     # and the step's own research
		hc.show_building(s, int(b.id))
		hud._settle(m)
	var who := "%s %s level %d" % [vp, kind, lv]
	var view := Rect2(Vector2.ZERO, Vector2(vp))
	var pr: Rect2 = hc.panel.get_global_rect()
	var out := {"scrolled": hc._mid_box.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED, "warned": false, "clicked": false,
		"shut": "%s / %s" % ["off" if hc.levels.up_btn.is_visible_in_tree() else "hidden", hc.levels.why.text]}
	t.check(hc.panel.visible and view.encloses(pr), "%s: panel %s on the screen (needs %s, the middle scrolls: %s)" % [who, pr,
		hc.panel.get_combined_minimum_size(), out.scrolled])
	for n: Control in [hc._title, hc._hint, hc.levels.up_btn, hc.levels.warn, hc.levels.why, hc.levels.cancel_btn]:
		if n.is_visible_in_tree():
			t.check(pr.encloses(n.get_global_rect()), "%s: %s %s inside the panel %s" % [who, n.name, n.get_global_rect(), pr])
	t.check(not hc._hint.text.contains("refund"), "%s: plain words: %s" % [who, hc._hint.text])
	if out.scrolled:
		var full: float = hc._mid.get_combined_minimum_size().y
		t.check(hc._mid_box.size.y >= GameTheme.px(ColonyHud.MID_MIN) - 0.5 and hc._mid_box.get_v_scroll_bar().max_value >= full - 0.5,
			"%s: the middle %s scrolls to its last line (%d)" % [who, hc._mid_box.size, int(full)])
	out.warned = hc.levels.warn.is_visible_in_tree()
	if hc.levels.up_btn.is_visible_in_tree() and not hc.levels.up_btn.disabled:
		var sent: Array = []
		var hear := func(cmd: Dictionary): sent.append(cmd)
		hc.levels.command.connect(hear)
		_click(m.get_viewport(), hc.levels.up_btn.get_global_rect().get_center())
		hc.levels.command.disconnect(hear)
		t.check(sent.size() == 1 and String(sent[0].type) == "upgrade" and int(sent[0].id) == int(b.id), "%s: a click on Upgrade starts it: %s"
			% [who, str(sent)])
		out.clicked = sent.size() == 1
	m.deselect()
	c.buildings.erase(b)
	c._by_id.erase(int(b.id))
	return out

static func _click(vp: Viewport, at: Vector2) -> void:
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = down
		e.position = at
		e.global_position = at
		if down:
			var mv := InputEventMouseMotion.new()
			mv.position = at
			mv.global_position = at
			vp.push_input(mv, true)
		vp.push_input(e, true)
