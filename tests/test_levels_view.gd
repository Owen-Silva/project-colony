extends RefCounted
## v0.2.4 LV-D: the building panel's levels section (ui/levels_panel.gd) in a live sim, headless. Every state the
## panel can be in (public, upgrading, blocked, private, top) shows the sim's own numbers and reasons: the stats and
## goods come from sim/levels.gd, the refusal is Levels.can_upgrade word for word, the spot score is
## levels_growth.desirability. Its buttons send the real commands (Upgrade starts a step, Cancel stops it).

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const Growth = preload("res://sim/levels_growth.gd")
const LevelsPanel = preload("res://ui/levels_panel.gd")
const LV = preload("res://tests/test_levels_sim.gd")
const Sim = preload("res://sim/sim.gd")
const Tech = preload("res://sim/tech.gd")
const TechScreen = preload("res://ui/tech_screen.gd")
const PixelFont = preload("res://ui/theme/pixel_font.gd")
const BuildDock = preload("res://ui/build_dock.gd")
const Contract = preload("res://ui/contract.gd")

## A panel on building `id`, its emitted commands collected in `sent`.
static func _panel(s, id: int, sent: Array):
	var p = LevelsPanel.new()
	p.command.connect(func(cmd: Dictionary): sent.append(cmd))
	p.show_building(s, id)
	return p

static func _has_line(lines: Array, want: String) -> bool:
	for l in lines:
		if String(l) == want:
			return true
	return false

static func _has_line_part(lines: Array, want: String) -> bool:
	for l in lines:
		if String(l).contains(want):
			return true
	return false

func test_levels_view_public_upgrade_and_cancel(t) -> void:
	var r: Array = LV._arena(7171)
	var s = r[0]
	var c = r[1]
	var h: Vector2i = r[2]
	var a = LV._built(c, h, "house", 12, 12)
	t.check(a != null, "a house placed")
	if a == null:
		return
	var aid := int(a.id)
	t.check(LevelsPanel.parts_line([["land", 45]]) == "" and LevelsPanel.parts_line([["land", 45], ["far", -5]]) == "land +45, far out -5",
		"parts line: %s" % LevelsPanel.parts_line([["land", 45], ["far", -5]]))
	t.check(LevelsPanel.badge_text(a) == "L1" and LevelsPanel.level_title(a) == Levels.level_name("house", 1),
		"title badge: '%s' '%s'" % [LevelsPanel.badge_text(a), LevelsPanel.level_title(a)])
	var st: Dictionary = LevelsPanel.state(c, a)
	t.check(String(st.mode) == "public" and String(st.head) == "Level 1 of %d" % LevelsPanel.top_here(c, "house", 1),
		"public house: %s / %s" % [st.mode, st.head])
	t.check(_has_line(st.lines, "Public. Next: L2 " + Levels.level_name("house", 2)), "names the next level: %s" % str(st.lines))
	t.check(_has_line(st.lines, "Beds %d -> %d" % [Levels.beds("house", 1), Levels.beds("house", 2)]),
		"beds now and next from the sim: %s" % str(st.lines))
	var need: Array = Levels.step_cost("house", 2)
	for rr in need.size():
		c.stock[rr] = maxi(int(c.stock[rr]), int(need[rr]))   # the step's goods are there: "all ready" must be true
	st = LevelsPanel.state(c, a)
	var gl: String = LevelsPanel.goods_line(c, need)
	var cl: String = "Costs: %s, %d work" % [gl, Levels.step_work("house", 2)]
	t.check(_has_line(st.lines, cl) and gl != "free", "goods and work of the step: %s / %s" % [cl, str(st.lines)])
	t.check(not str(st.lines).contains("[yes]") and not str(st.lines).contains("Owner: the town"), "plain words: %s" % str(st.lines))
	for rr in need.size():
		if int(need[rr]) > 0:
			t.check(gl.contains("%d %s (" % [int(need[rr]), Defs.RES_NAMES[rr]]), "goods line has %d %s" % [int(need[rr]), Defs.RES_NAMES[rr]])
	var sz := Levels.size("house", 2)
	if sz.x != int(a.w) or sz.y != int(a.h):
		t.check(_has_line(st.lines, "What it needs: " + LevelsPanel.TICK + " all ready"), "every need met, one line: %s" % str(st.lines))
	t.check(LevelsPanel.needs_line([["A", true], ["B", false]]) == "What it needs: %s A, %s B" % [LevelsPanel.TICK, LevelsPanel.CROSS]
		and LevelsPanel.needs_line([]) == "", "needs line folds the checklist: %s" % LevelsPanel.needs_line([["A", true], ["B", false]]))
	t.check(String(st.why) == "" and String(st.button) == "Upgrade to level 2", "can upgrade: why='%s' button='%s'" % [st.why, st.button])
	var sent: Array = []
	var p = _panel(s, aid, sent)
	t.check(p.visible and p.up_btn.visible and not p.up_btn.disabled and not p.why.visible and not p.cancel_btn.visible,
		"panel: Upgrade live, no red line, no Cancel")
	t.check(p.info.text == "\n".join(st.lines), "panel text = state lines")
	p.up_btn.pressed.emit()
	t.check(sent.size() == 1 and String(sent[0].type) == "upgrade" and int(sent[0].id) == aid and int(sent[0].to) == 2,
		"Upgrade sends upgrade id->2: %s" % str(sent))
	t.check(p.up_btn.disabled and p.up_btn.text == "Starting...", "pressed: waits for the sim")
	for cmd in sent:
		s.enqueue(cmd)
	s.step()
	t.check(a.has("up") and int(a.up) == 2, "the step started")
	p.refresh(s)
	var su: Dictionary = LevelsPanel.state(c, a)
	t.check(String(su.mode) == "upgrading" and String(su.head) == "Upgrading to L2 " + Levels.level_name("house", 2),
		"upgrading head: %s" % su.head)
	t.check(_has_line(su.lines, "Goods: " + LevelsPanel.delivered_line(a)) and LevelsPanel.delivered_line(a).begins_with("0/"),
		"delivered so far: %s" % LevelsPanel.delivered_line(a))
	t.check(_has_line(su.lines, "Work done: 0%"), "no work yet: %s" % str(su.lines))
	t.check(p.cancel_btn.visible and not p.cancel_btn.disabled and not p.up_btn.visible, "panel: Cancel live, no Upgrade")
	# progress maths: half the work = 50%
	a.up_prog = Levels.step_work("house", 2) * 50
	t.check(LevelsPanel.work_pct(a) == 50, "half the work reads 50%%: %d" % LevelsPanel.work_pct(a))
	a.up_prog = 0
	sent.clear()
	p.cancel_btn.pressed.emit()
	t.check(sent.size() == 1 and String(sent[0].type) == "upgrade_cancel" and int(sent[0].id) == aid, "Cancel sends upgrade_cancel")
	for cmd in sent:
		s.enqueue(cmd)
	s.step()
	p.refresh(s)
	t.check(not a.has("up") and String(LevelsPanel.state(c, a).mode) == "public" and p.up_btn.visible and not p.up_btn.disabled,
		"cancelled: back to public with Upgrade live (%s)" % p.up_btn.text)
	# a family pays: the step is theirs, no Cancel
	a.up = 2
	a.up_dl = Defs.zeros()
	a.up_inc = Defs.zeros()
	a.up_prog = 0
	a.up_by = 4
	var sf: Dictionary = LevelsPanel.state(c, a)
	t.check(not bool(sf.cancel) and _has_line(sf.lines, "A family is paying for this upgrade."), "a family's step: no Cancel")
	for k in ["up", "up_dl", "up_inc", "up_prog", "up_by"]:
		a.erase(k)
	p.free()

func test_levels_view_blocked_private_top(t) -> void:
	var r: Array = LV._arena(7272)
	var s = r[0]
	var c = r[1]
	var h: Vector2i = r[2]
	var a = LV._built(c, h, "house", 12, 12)
	t.check(a != null, "a house placed")
	if a == null:
		return
	# blocked: on fire, the sim's reason word for word
	a.fire = 40
	var sb: Dictionary = LevelsPanel.state(c, a)
	t.check(String(sb.why) == "Can't upgrade: " + Levels.can_upgrade(c, a, 2) and Levels.can_upgrade(c, a, 2) == "it is on fire",
		"burning: '%s'" % sb.why)
	var sent: Array = []
	var p = _panel(s, int(a.id), sent)
	t.check(p.up_btn.visible and p.up_btn.disabled and p.why.visible and p.why.text == String(sb.why), "panel: greyed + red reason")
	p.up_btn.pressed.emit()   # a stray press on the greyed button sends nothing
	t.check(sent.is_empty(), "a greyed Upgrade sends nothing: %s" % str(sent))
	a.erase("fire")
	# blocked: L3 waits on research (or its stage)
	a.lv = 2
	a.kind = "stone_house"
	var st3: Dictionary = LevelsPanel.state(c, a)
	var why3: String = Levels.can_upgrade(c, a, 3)
	t.check(why3 != "" and String(st3.why) == "Can't upgrade: " + why3, "L3 gate: '%s' vs '%s'" % [st3.why, why3])
	var gate: String = Levels.gate_tech("stone_house", 3)
	t.check(_has_line_part(st3.lines, LevelsPanel.CROSS + " %s researched" % c.tech.name_of(gate)), "checklist says the research is missing: %s" % str(st3.lines))
	c.tech.unlock(gate)
	var st3b: Dictionary = LevelsPanel.state(c, a)
	t.check(_has_line_part(st3b.lines, LevelsPanel.TICK + " %s researched" % c.tech.name_of(gate)) or _has_line(st3b.lines, "What it needs: " + LevelsPanel.TICK + " all ready"),
		"researched: the row flips: %s" % str(st3b.lines))
	t.check(String(st3b.why) == ("" if Levels.can_upgrade(c, a, 3) == "" else "Can't upgrade: " + Levels.can_upgrade(c, a, 3)),
		"why follows the sim after research: '%s'" % st3b.why)
	# private: a family's house
	a.own = 3
	var sp: Dictionary = LevelsPanel.state(c, a)
	var d: Dictionary = Growth.desirability(c, a)
	t.check(String(sp.mode) == "private" and String(sp.button) == "" and _has_line(sp.lines, "Land value %d of %d" % [int(d.score), int(d.need)])
		and _has_line(sp.lines, "The owners upgrade it when it pays.") and _has_line(sp.lines, "Family-owned. Next: L%d %s" % [Levels.lv(a) + 1, Levels.level_name(String(a.kind), Levels.lv(a) + 1)]),
		"private: no button, spot score from the sim: %s" % str(sp.lines))
	if String(d.block) != "":
		t.check(_has_line(sp.lines, "Held back: " + LevelsPanel.held_text(c, a, d)), "says what holds it back")
	p.refresh(s)
	t.check(not p.up_btn.visible and not p.cancel_btn.visible and not p.why.visible, "panel: nothing to press on a family's house")
	a.erase("own")
	# top level
	a.lv = Levels.max_level("stone_house")
	var stp: Dictionary = LevelsPanel.state(c, a)
	t.check(String(stp.mode) == "top" and String(stp.button) == "", "top level: nothing to press")
	# the title row's badge folds the section: homes and storage start open, the rest folded (full panels at 1280x720)
	a.lv = 1
	p.show_building(s, int(a.id))
	t.check(p.visible and p.badge.visible and p.badge.text == "L1", "badge L1, section open: %s '%s'" % [p.visible, p.badge.text])
	p.press_badge()
	t.check(not p.visible and p.badge.visible, "badge press folds the section")
	a.up = 2
	p.refresh(s)
	t.check(p.badge.text == "L1 %d%%" % LevelsPanel.work_pct(a), "folded while upgrading: '%s'" % p.badge.text)
	a.erase("up")
	p.press_badge()
	t.check(p.visible and p.badge.text == "L1", "badge press unfolds it again")
	t.check(not p.is_open("machine_shop") and not p.is_open("woodcutter") and not p.is_open("coal_generator")
		and p.is_open("storage") and p.is_open("house"), "only homes and storage start open")
	# kinds without levels and sites: hidden
	var plain = null
	for pb in c.buildings:
		if not Levels.has_levels(String(pb.kind)):
			plain = pb
			break
	if plain != null:
		p.show_building(s, int(plain.id))
		t.check(not p.visible and not p.badge.visible and LevelsPanel.badge_text(plain) == "", "%s: no levels section" % plain.kind)
	var sid: int = c.place("house", h.x + 12, h.y + 18)
	p.show_building(s, sid)
	t.check(sid > 0 and not p.visible and not p.badge.visible, "a construction site: no levels section")
	p.badge.free()
	p.free()

func test_levels_view_stats_match_sim(t) -> void:
	for kind in ["house", "storage", "woodcutter", "sawmill", "coal_generator", "wind_turbine", "farm", "mine"]:
		for at in range(Levels.min_level(kind), Levels.max_level(kind)):
			var lines: Array = LevelsPanel.stat_lines(kind, at, at + 1)
			var fam := Levels.family(kind)
			for l in lines:
				var two: PackedStringArray = String(l).get_slice(" -> ", 0).split(" ")
				t.check(two[two.size() - 1] != String(l).get_slice(" -> ", 1), "%s L%d: only what changes: %s" % [kind, at, l])
			if fam == "homes":
				t.check(lines.has("Beds %d -> %d" % [Levels.beds(kind, at), Levels.beds(kind, at + 1)]), "%s L%d beds" % [kind, at])
			elif fam == "storage":
				t.check(lines.has("Storage %d -> %d" % [Levels.store(kind, at), Levels.store(kind, at + 1)]), "%s L%d store" % [kind, at])
			elif fam == "farm":   # lane farm-levels: "Output x2" was never true of a farm that works its fields; a company's keeps it
				t.check(lines.has("Food a day, about %d -> %d" % [Levels.farm_day(at), Levels.farm_day(at + 1)]), "farm L%d food: %s" % [at, str(lines)])
				t.check(LevelsPanel.stat_lines(kind, at, at + 1, true).has("Output x%d -> x%d" % [Levels.out_mult(kind, at), Levels.out_mult(kind, at + 1)]), "a company's farm L%d" % at)
			elif fam != "power" and fam != "wind":
				t.check(lines.has("Output x%d -> x%d" % [Levels.out_mult(kind, at), Levels.out_mult(kind, at + 1)]), "%s L%d output: %s" % [kind, at, str(lines)])
			var g := Levels.power_gen(kind, at + 1)
			if g > 0 and g != Levels.power_gen(kind, at):
				t.check(lines.has("Makes power %d -> %d" % [Levels.power_gen(kind, at), g]), "%s L%d power made: %s" % [kind, at, str(lines)])
			var u := Levels.power_use(kind, at + 1)
			if u > 0 and u != Levels.power_use(kind, at):
				t.check(lines.has("Uses power %d -> %d" % [Levels.power_use(kind, at), u]), "%s L%d power use: %s" % [kind, at, str(lines)])

## v024-carry play gate 49885789185: with the levels research live, describe() of a levels card named its kinds through
## Defs.bdef, which has no row for kiln .. alloy_foundry (SCRIPT ERROR 'kiln' x3 from tech_screen.refresh). Every listed card
## must describe itself and name its buildings.
func test_levels_view_tech_describe_levels_cards(t) -> void:
	var tech = Tech.new()
	tech.levels_switch_on()
	for n in tech.nodes():
		var txt = TechScreen.describe(tech, String(n.id))
		t.check(txt is String and String(txt) != "", "card %s describes itself" % n.id)
	var brick = TechScreen.describe(tech, "brickmaking")
	t.check(brick is String and String(brick).contains("Kiln"), "Brickmaking names the Kiln: %s" % str(brick))

# --- The tech screen's stage pages (building-levels 2.9) ------------------------------------------------------------

## The 10 levels cards live on stage pages 3/4/6/8; the tabs switch the grid; each page says if its stage is open,
## in the sim's own terms (Tech.stage_open); "Research complete" only when no page has a card left to start.
func test_levels_view_tech_stage_pages(t) -> void:
	var wide: Vector2 = TechScreen.card_size([{"name": "High-rise construction"}])
	t.check(TechScreen.card_size([{"name": "Mining"}]) == TechScreen.CARD and wide.x > TechScreen.CARD.x and wide.y == TechScreen.CARD.y,
		"cards widen only for a long name: %s" % str(wide))
	# v024-simp (item 11): a name too long for the widest card breaks at a word onto two lines (the card taller)
	var long_name := "Orbital space elevator anchor foundations"
	var two: Vector2 = TechScreen.card_size([{"name": long_name}])
	t.check(two.x == TechScreen.CARD_MAX_W and two.y > TechScreen.CARD.y, "capped width, one line taller: %s" % str(two))
	var inner := two.x - TechScreen.PAD.x * 2 - 4
	var nl: String = TechScreen.name_lines(long_name, inner)
	var ls := nl.split("\n")
	t.check(ls.size() == 2 and ls[0] + " " + ls[1] == long_name and PixelFont.text_width(ls[0]) <= inner,
		"broken at a word: %s" % [ls])
	t.check(TechScreen.name_lines("Mining", inner) == "Mining", "a short name stays one line")
	var s = Sim.new()
	s.new_game(4242)
	var tech = s.colony.tech
	t.check(tech.levels_on, "new game: levels cards are part of the tree")
	var all: Array = tech.nodes()
	t.check(TechScreen.stages_of(all) == [3, 4, 6, 8], "stages: %s" % [TechScreen.stages_of(all)])
	var four: Array = []
	for n in TechScreen.page_nodes(all, 4):
		four.append(String(n.id))
	four.sort()
	t.check(four == ["cement", "glassmaking", "high_rise", "reinforced_concrete"], "stage 4 page: %s" % [four])
	for n in Tech.LEVELS_NODES + Tech.TRANSPORT_NODES:
		t.check(String(TechScreen._node(String(n.id)).get("name", "")) == String(n.name), "card found: %s" % n.id)
		t.check(tech.node_stage(String(n.id)) == int(n.get("stage", 3)), "stage of %s matches the sim" % n.id)
	t.check(TechScreen.stage_line(tech, 3) == "", "stage 3: no note")
	t.check(not tech.stage_open(4) and TechScreen.stage_line(tech, 4).begins_with("Town cards open when you sign the town charter"),
		"stage 4 closed: %s" % TechScreen.stage_line(tech, 4))
	t.check(not tech.stage_open(6) and TechScreen.stage_line(tech, 6) == "After the town charter: Electronics. Not in the game yet: Skyscrapers.",
		"stage 6 closed: %s" % TechScreen.stage_line(tech, 6))
	var ts = TechScreen.new()
	ts.refresh(s)
	t.check(ts.stage_tabs.keys() == [3, 4, 6, 8] and ts.stage_row.visible, "tabs: %s" % [ts.stage_tabs.keys()])
	t.check(ts.page == 3 and ts.cards.has("mining") and ts.cards.has("brickmaking") and not ts.cards.has("cement"),
		"opens on stage 3: mining + brickmaking, no cement")
	t.check(ts.cards.has("boatbuilding"), "transport cards shown on stage 3")
	(ts.stage_tabs[4] as Button).pressed.emit()          # the real tab
	t.check(ts.page == 4 and ts.cards.has("cement") and ts.cards.has("high_rise") and not ts.cards.has("mining"),
		"Stage 4 tab: cement, high-rise, no mining")
	t.check(ts.stage_note.visible and ts.stage_note.text == TechScreen.stage_line(tech, 4), "stage 4 note: %s" % ts.stage_note.text)
	t.check(ts.node_state(tech, "cement") != TechScreen.State.AVAILABLE, "closed stage: cement can't be started")
	tech.chartered = true                                # the host mirrors the signed charter
	ts.refresh(s)
	t.check(ts.stage_note.text == "Town cards are open: the town charter is signed.", "charter signed: %s" % ts.stage_note.text)
	tech.sandbox = true
	ts.refresh(s)
	t.check(ts.stage_note.text == "Sandbox: every stage is open.", "sandbox: %s" % ts.stage_note.text)
	tech.sandbox = false
	tech.chartered = false
	(ts.stage_tabs[3] as Button).pressed.emit()
	tech.unlock_all(true)
	for n in Tech.TRANSPORT_NODES:
		tech.unlock(String(n.id))
	tech.queue_clear()
	ts.refresh(s)
	t.check(ts.status.text == "Research complete: every card you can research now is done. More open when you sign the town charter (Town Hall).",
		"stage 3 done, 4 shut: %s" % ts.status.text)
	tech.chartered = true                                # stage 4 opens: its cards can start, so not "complete"
	ts.refresh(s)
	t.check(ts.status.text == "Every card on this page is done. Open cards wait on Stage 4.", "stage 4 open: %s" % ts.status.text)
	ts.free()

# --- The build dock's level picker (building-levels 3.9) -------------------------------------------------------------

## Homes and storage are one entry each with a Level strip; it starts on the highest unlocked level, a chip shows that
## level's row and puts it in the hand, and a level picked elsewhere (E's picker) moves the strip with it.
func test_levels_view_dock_level_picker(t) -> void:
	var s = Sim.new()
	s.new_game(4242)
	var dock = BuildDock.new()
	t.root.add_child(dock)
	var got: Array = []
	dock.picked.connect(func(id: String): got.append(id))
	dock.refresh(s)
	t.check(BuildDock.place_levels("homes") == [["shelter", 0], ["house", 1], ["stone_house", 2]], "homes levels: %s" % [BuildDock.place_levels("homes")])
	for fam in ["homes", "storage"]:
		var want := ""
		var shown := 0
		for pr in BuildDock.place_levels(fam):
			if Contract.locked_text(s, String(pr[0])) == "":
				want = String(pr[0])
			if (dock.rows[pr[0]] as Control).visible:
				shown += 1
		if want == "":
			want = String(BuildDock.place_levels(fam)[0][0])
		t.check(dock.family_shown(fam) == want and shown == 1 and (dock.rows[want] as Control).visible,
			"%s: one row, the highest unlocked level (%s, shown %s)" % [fam, want, dock.family_shown(fam)])
	var house_chips: Array = dock._chips[dock.family_shown("homes")]
	t.check(house_chips.size() == 8, "homes strip: 8 chips (L0-L7): %d" % house_chips.size())
	t.check(BuildDock.level_chips("homes").slice(0, 3) == BuildDock.place_levels("homes") and BuildDock.level_chips("homes")[3] == ["stone_house", 3],
		"homes chips: the kinds, then the stone house L3+ (%s)" % [BuildDock.level_chips("homes")])
	t.check(BuildDock.level_chips("woodcutter") == [["woodcutter", 1], ["woodcutter", 2], ["woodcutter", 3], ["woodcutter", 4]],
		"woodcutter chips L1-L4 (%s)" % [BuildDock.level_chips("woodcutter")])
	t.check(dock._chips.has("woodcutter") and dock._chips["woodcutter"].size() == 4, "the woodcutter row has a level strip")
	t.check(dock._chip_lock.has("stone_house:3"), "L3 homes greyed before brickmaking")
	(house_chips[0][0] as Button).pressed.emit()          # the real chip: Level 0
	t.check(dock.family_shown("homes") == "shelter" and (dock.rows["shelter"] as Control).visible
		and not (dock.rows["house"] as Control).visible, "chip 0: the Shelter row")
	t.check(got == ["shelter"], "chip 0 puts the Shelter in the hand: %s" % [got])
	t.check((dock._chips["shelter"][0][0] as Button).button_pressed and not (dock._chips["shelter"][1][0] as Button).button_pressed,
		"chip 0 pressed, chip 1 not")
	dock.set_hand("warehouse")                            # picked on E: the storage entry follows
	t.check(dock.family_shown("storage") == "warehouse" and (dock.rows["warehouse"] as Control).visible
		and not (dock.rows["storage"] as Control).visible, "hand from E: storage shows the Warehouse")
	s.colony.tech.unlock_all(true)
	dock.refresh(s)
	t.check(dock.family_shown("homes") == "shelter", "a chosen level stays after research")
	t.check(not dock._chip_lock.has("stone_house:3"), "L3 homes open after research")
	got.clear()
	for ch in dock._chips["stone_house"]:
		if int(ch[2]) == 3:
			(ch[0] as Button).pressed.emit()                 # the real chip: Level 3 (L4+ wait for a later stage)
	t.check(got == ["stone_house"] and dock.level_of_pick("stone_house") == 3, "chip 3 holds the stone house at L3: %s %d" % [got, dock.level_of_pick("stone_house")])
	t.check(dock._chip_lock.has("stone_house:4"), "L4 still waits for its stage: %s" % str(dock._chip_lock.get("stone_house:4", "")))
	t.check(String(dock._names["stone_house"].text).find("(L3)") >= 0, "the row names the level: %s" % dock._names["stone_house"].text)
	t.check(String(dock._cost_text["stone_house"]) == Contract.cost_text(Levels.cost("stone_house", 3)), "the row costs C(3): %s" % dock._cost_text["stone_house"])
	var wl := dock.level_of_pick("woodcutter")
	t.check(wl == 3, "woodcutter defaults to its highest unlocked level (L3 after research; L4 waits for a stage): %d" % wl)
	# v024-simp 6d: the chosen level lasts the session (the dock outlives a world: build_mode makes it once), like the
	# hand and the off-hand; in a world where it is still gated its row stays, greyed, saying why.
	var s2 = Sim.new()
	s2.new_game(4243)
	dock.refresh(s2)
	t.check(dock.family_shown("homes") == "stone_house" and int(dock._pick_lv["homes"]) == 3 and dock.level_of_pick("stone_house") == 3,
		"the chosen L3 stays in the next world: %s L%d" % [dock.family_shown("homes"), int(dock._pick_lv["homes"])])
	t.check(dock.is_locked("stone_house") and dock._lock_of("stone_house") != "", "gated there: the row says why (%s)" % dock._lock_of("stone_house"))
	t.root.remove_child(dock)
	dock.free()

## v024-simp 6e: the E picker's "Build as level:" strip (the dock's words and chips) follows the building pointed at; a
## chip holds that building at its level (picked_level: base = -1), a gated chip is greyed and its tip says why.
func test_levels_view_picker_level_strip(t) -> void:
	var s = Sim.new()
	s.new_game(4242)
	var Inv = load("res://ui/inventory.gd")
	var inv = Inv.new()
	t.root.add_child(inv)
	var got: Array = []
	inv.picked_level.connect(func(id: String, lv: int): got.append([id, lv]))
	inv.open(s)
	t.check(inv.LEVEL_HEAD == "Build as level:" and String(inv._lv_name.text) == inv.LEVEL_NONE, "nothing pointed at yet: %s" % inv._lv_name.text)
	inv.show_levels("woodcutter")
	t.check(inv.lv_chips.size() == 4 and String((inv.lv_chips[0][0] as Button).text) == "1", "woodcutter: chips 1-4 (%d)" % inv.lv_chips.size())
	t.check(String(inv._lv_name.text) == String(Contract.entry("woodcutter").get("name", "")), "the strip names it: %s" % inv._lv_name.text)
	t.check(String((inv.lv_chips[0][0] as Button).tooltip_text).begins_with("Level 1: "), "the dock's tip words: %s" % (inv.lv_chips[0][0] as Button).tooltip_text)
	(inv.lv_chips[0][0] as Button).pressed.emit()
	t.check(got == [["woodcutter", -1]], "chip 1 = the woodcutter at its base: %s" % [got])
	inv.show_levels("house")
	t.check(String(inv._lv_name.text) == "Homes" and inv.lv_chips.size() == 8, "a home: the Homes strip L0-L7 (%s, %d)" % [inv._lv_name.text, inv.lv_chips.size()])
	var l3: Button = null
	for ch in inv.lv_chips:
		if int(ch[2]) == 3:
			l3 = ch[0]
	t.check(l3 != null and l3.disabled and String(l3.tooltip_text).split("\n").size() == 2, "L3 homes greyed before brickmaking, tip says why: %s" % (l3.tooltip_text if l3 != null else "-"))
	s.colony.tech.unlock_all(true)
	inv.refresh(s)
	t.check(l3 != null and not l3.disabled, "L3 open after research")
	got.clear()
	l3.pressed.emit()
	t.check(got == [["stone_house", 3]], "chip 3 = the stone house at L3: %s" % [got])
	inv.show_levels("road")
	t.check(inv.lv_chips.is_empty() and String(inv._lv_name.text).ends_with("one level"), "a road: one level, no chips (%s)" % inv._lv_name.text)
	t.root.remove_child(inv)
	inv.free()

## v0.2.4 wire (doc 3.9): a leveled kind never shows its L1 icon above its base: Inventory.level_icon is the level's
## sprite once the lazy atlas has drawn it (before that the highest ready level below), the base is the plain icon.
func test_levels_view_level_icon(t) -> void:
	var Inv = load("res://ui/inventory.gd")
	var Art = load("res://game/art/art.gd")
	var LL = load("res://game/art/levels_ladder.gd")
	var s = Art.get_set()
	if s.levels == null:
		s.levels = load("res://game/art/levels_atlas.gd").new(s)
	t.check(Inv.level_icon("woodcutter", -1) == Inv.icon("woodcutter") and Inv.level_icon("woodcutter", 1) == Inv.icon("woodcutter"),
		"the base level is the plain icon")
	t.check(Inv.level_icon("bakery_x_not_a_kind", 3) == Inv.icon("bakery_x_not_a_kind"), "a kind without levels: the plain icon")
	Inv.level_icon("woodcutter", 3)                       # asks the atlas for the L3 sprite
	s.levels.flush()
	var want: String = LL.sprite_name(Levels.look({"kind": "woodcutter", "lv": 3}), "woodcutter")
	t.check(want.begins_with("lv/") and s.has(want), "the L3 sprite is drawn after the ask: %s" % want)
	var tex: Texture2D = Inv.level_icon("woodcutter", 3)
	t.check(tex != null and tex != Inv.icon("woodcutter") and tex == s.tex(want), "woodcutter L3 icon = its level sprite, not the L1 icon")
	t.check(Inv.level_icon("stone_house", 2) == Inv.icon("stone_house"), "stone house at its own base: its icon")

## Lane ui-left 18: a dock made for a new game asks the lazy atlas for no locked level's art, so that stays undrawn (the
## picker used to ask for each family's top level at once, tall towers too). What it may ask for: the row it shows.
func test_levels_view_new_game_asks_for_no_locked_art(t) -> void:
	var Inv = load("res://ui/inventory.gd")
	var Art = load("res://game/art/art.gd")
	var aset = Art.get_set()
	if aset.levels == null:
		aset.levels = load("res://game/art/levels_atlas.gd").new(aset)
	var icons: Dictionary = Inv._icons.duplicate()
	var want: Dictionary = aset.levels._want.duplicate()
	for k in Inv._icons.keys():
		if String(k).contains("@"):
			Inv._icons.erase(k)          # an earlier test's level icons must not hide an ask
	aset.levels._want.clear()
	var s = Sim.new()
	s.new_game(4343)
	var dock = BuildDock.new()
	t.root.add_child(dock)
	dock.refresh(s)
	t.check(not dock._fam_kinds.is_empty(), "the dock has level pickers")
	t.check(not dock._chip_lock.is_empty(), "a new game has locked levels")
	var shown := {}
	for fam in dock._fam_kinds:
		var kid := String(dock._fam_pick[fam])
		var lv := int(dock._pick_lv[fam])
		var open: bool = lv == Levels.base_level(kid) or Levels.place_level_error(s.colony, kid, lv) == ""
		if open:
			shown[load("res://game/art/levels_ladder.gd").sprite_name(Levels.look({"kind": kid, "lv": lv}), kid)] = true
	for n in aset.levels._want:
		t.check(shown.has(n), "a new game's dock asks for a locked level's art: %s" % n)
	aset.levels._want.clear()
	for l in range(7, 1, -1):
		Inv.level_icon("woodcutter", l)
	var ladder = load("res://game/art/levels_ladder.gd")
	var drawn := false
	for l in range(2, 8):
		drawn = drawn or aset.has(ladder.sprite_name(Levels.look({"kind": "woodcutter", "lv": l}), "woodcutter"))
	t.check(drawn or not aset.levels._want.is_empty(), "asking for a level's icon does reach the atlas")
	dock.queue_free()
	Inv._icons.merge(icons)
	aset.levels._want.merge(want)

# --- Very tall towers (lane towers-t3): early loading, people behind them, the one-time hint ------------------------

const LevelsAtlas = preload("res://game/art/levels_atlas.gd")
const LevelsView = preload("res://game/levels_view.gd")
const TallFade = preload("res://game/tall_fade.gd")

## Just what LevelsAtlas asks an ArtSet before it draws: nothing is ready.
class NoArt extends RefCounted:
	var levels = null

	func has(_n: String) -> bool:
		return false

class FakeColony extends RefCounted:
	var buildings: Array = []
	var tech = null

class FakeSim extends RefCounted:
	var players: Array = []
	var colony = null

class TowerView extends Node2D:
	var art = null
	var sim = null
	var me := 0
	var _bld := {}
	var _ags := {}
	var ghost_kind := ""
	var ghost_tile := Vector2i.ZERO
	var hero_node: Node2D = null
	var zoom := 1.0
	var origin := Vector2.ZERO

	func _tile_pos(tx: int, ty: int) -> Vector2:
		return Vector2(tx * 32, ty * 32)

static func _bdict(id: int, kind: String, l: int) -> Dictionary:
	return {"id": id, "kind": kind, "done": true, "lv": l, "x": 0, "y": 0, "w": 3, "h": 3}

func test_levels_view_ahead_levels_follow_the_cards(t) -> void:
	var tech = Tech.new()
	t.check(LevelsView.ahead_levels(tech).is_empty(), "no card started, but levels are asked for ahead")
	tech.current = "skyscrapers"
	t.check(LevelsView.ahead_levels(tech) == [6], "skyscrapers started: %s" % str(LevelsView.ahead_levels(tech)))
	tech.queue = ["arcologies"]
	t.check(LevelsView.ahead_levels(tech) == [6, 7], "arcologies queued: %s" % str(LevelsView.ahead_levels(tech)))
	tech.current = ""
	tech.queue = []
	tech.done["skyscrapers"] = true
	t.check(LevelsView.ahead_levels(tech) == [6], "skyscrapers done: %s" % str(LevelsView.ahead_levels(tech)))
	for l: int in LevelsView.AHEAD_CARDS:
		t.check(Levels.gate_tech("stone_house", l) == String(LevelsView.AHEAD_CARDS[l]),
			"L%d opens with %s in the sim, not %s" % [l, Levels.gate_tech("stone_house", l), LevelsView.AHEAD_CARDS[l]])

func test_levels_view_atlas_draws_nearest_first(t) -> void:
	var no := NoArt.new()
	var atlas = LevelsAtlas.new(no)
	for i in LevelsAtlas.BATCH + 3:
		atlas.request("lv/t_%d" % i)
	t.check(atlas.crowded(), "%d waiting is not crowded" % (LevelsAtlas.BATCH + 3))
	t.check(atlas.next_names()[0] == "lv/t_0", "nothing known about the screen: not by name")
	atlas.near = {"lv/t_8": 0.0, "lv/t_7": 40.0}
	var got: Array = atlas.next_names()
	t.check(got.size() == LevelsAtlas.BATCH and got.slice(0, 3) == ["lv/t_8", "lv/t_7", "lv/t_0"], "order: %s" % str(got))

## A sprite asked for again every frame while the worker draws it (what resolve() and _look_ahead() do) is drawn once.
func test_levels_view_atlas_draws_a_sprite_once(t) -> void:
	var art = preload("res://game/art/art.gd").build(77, true)
	var atlas = LevelsAtlas.new(art)
	art.levels = atlas
	atlas.request("lv/homes_6")
	atlas.request("lv/power_6")
	atlas.pump()                                  # the job starts and takes both
	atlas.request("lv/homes_6")
	atlas.request("lv/power_6")
	t.check(atlas._want.is_empty(), "asked for again while it is drawn: %s" % str(atlas._want.keys()))
	atlas.flush()
	t.check(atlas.adopted == 2 and atlas.names().size() == 2, "2 sprites, %d adopted: %s" % [atlas.adopted, str(atlas.names())])
	t.check(art.has("lv/homes_6") and art.has("lv/power_6"), "not in the atlas")

## My colony's kinds at the levels being researched; a rival's buildings the fog hides, at the level they stand at.
func test_levels_view_looks_ahead_mine_and_rivals(t) -> void:
	var view := TowerView.new()
	view.art = NoArt.new()
	var mine := FakeColony.new()
	mine.tech = Tech.new()
	for i in 60:                                  # more than one frame's share, the bakery last
		mine.buildings.append(_bdict(i + 1, "stone_house" if i < 59 else "bakery", 3))
	mine.buildings.append(_bdict(90, "wind_turbine", 3))   # stops at L3: never asked at L6
	var rival := FakeColony.new()
	rival.tech = Tech.new()
	rival.tech.current = "arcologies"             # a rival's research is not my business
	rival.buildings = [_bdict(200, "stone_house", 5), _bdict(201, "warehouse", 4)]
	var sim := FakeSim.new()
	sim.colony = mine
	sim.players = [{"colony": mine}]
	view.sim = sim
	var lvw = LevelsView.new(view)
	for i in 10:
		lvw._look_ahead()
	t.check(lvw.atlas._want.is_empty(), "no card started, but asked for %s" % str(lvw.atlas._want.keys()))
	mine.tech.current = "skyscrapers"
	lvw._look_ahead()
	t.check(lvw.atlas._want.keys() == ["lv/homes_6"], "first frame asked for %s" % str(lvw.atlas._want.keys()))
	for i in 5:
		lvw._look_ahead()
	var bakery := LevelsAtlas.wanted("works", 6, "bakery")
	var w: Array = lvw.atlas._want.keys()
	w.sort()
	var exp_w := ["lv/homes_6", bakery]
	exp_w.sort()
	t.check(w == exp_w, "L6 card: asked for %s, not %s" % [str(w), str(exp_w)])
	lvw.atlas._want.clear()
	lvw._ahead_until = Time.get_ticks_msec() + 60000   # the round is over: it rests
	for i in 5:
		lvw._look_ahead()
	t.check(lvw.atlas._want.is_empty(), "asked while it rests: %s" % str(lvw.atlas._want.keys()))
	lvw._ahead_until = 0                          # the rest is over: the next round asks again
	for i in 5:
		lvw._look_ahead()
	t.check(lvw.atlas._want.size() == 2, "after the rest: asked for %s" % str(lvw.atlas._want.keys()))
	t.check(lvw._ahead_until > Time.get_ticks_msec(), "no rest after a whole round")
	lvw.atlas._want.clear()
	lvw._ahead_until = Time.get_ticks_msec() + 60000   # a changed card must end the rest
	mine.tech.current = ""
	sim.players = [{"colony": mine}, {"colony": rival}]
	view._bld[201] = {}                           # the warehouse is in sight: it asks for its own sprite
	for i in 8:
		lvw._look_ahead()
	t.check(lvw.atlas._want.keys() == [LevelsAtlas.wanted("homes", 5, "stone_house")],
		"rival in the fog: asked for %s" % str(lvw.atlas._want.keys()))
	view.free()
	lvw.shade.free()

func _person(view, id: int, p: Vector2) -> void:
	var n := Node2D.new()
	view.add_child(n)
	n.global_position = p
	view._ags[id] = {"n": n}

static func _people_pts(fade) -> int:
	var n := 0
	for p in fade.pts:
		if p.z == 10.0 and p.w == 13.0:
			n += 1
	return n

func scene_test_levels_view_people_take_only_free_places(t) -> void:
	var view := TowerView.new()
	t.root.add_child(view)
	var fade = TallFade.new()
	view.add_child(fade)
	var cc: Vector2 = view.get_viewport().get_visible_rect().size * 0.5
	# the headless mouse stands somewhere in the window and is a point of its own: the tower goes to its other side
	var foot := cc + Vector2(220 if view.get_global_mouse_position().x <= cc.x else -220, 200)
	var s := Sprite2D.new()
	view.add_child(s)
	s.position = foot
	var box := Rect2(-60, -398, 120, 400)
	var lv := {5: {"s": s, "key": "", "cut": null, "box": box, "gbox": Rect2(foot + box.position, box.size)}}
	for i in 20:                                  # hidden behind the tower
		_person(view, 100 + i, foot + Vector2(-50 + 5 * i, -150))
	fade.update(0.0, lv, view)
	t.check(_people_pts(fade) == TallFade.PEOPLE, "%d people points, not %d" % [_people_pts(fade), TallFade.PEOPLE])
	t.check(fade.fading == 1, "the tower in front of them did not fade")
	fade.people = 16
	fade.extra = []
	for i in 12:                                  # a big selection behind it
		fade.extra.append(Vector4(foot.x - 50 + i * 8, foot.y - 60, 11.5, 12.5))
	fade.update(0.0, lv, view)
	var kept := 0
	for p in fade.pts:
		if p.z == 11.5:
			kept += 1
	t.check(fade.pts.size() == TallFade.MAX_PTS and kept == 12, "a crowd pushed the selection out: %d of 12 kept, %d points" % [kept, fade.pts.size()])
	t.check(_people_pts(fade) >= 3, "the free places went unused: %d people" % _people_pts(fade))
	fade.extra = []
	for id in view._ags:                          # all in front of the tower, in the open
		view._ags[id].n.global_position = foot + Vector2(0, 20)
	fade.update(0.0, lv, view)
	t.check(_people_pts(fade) == 0 and fade.fading == 0, "people in the open: %d points, %d towers faded, points %s" % [_people_pts(fade), fade.fading, str(fade.pts)])
	_person(view, 300, foot + Vector2(0, -150))   # farther than they are from nothing: the one hidden still gets his
	fade.update(0.0, lv, view)
	t.check(_people_pts(fade) == 1 and fade.fading == 1, "the one hidden colonist got no point")
	view.zoom = 0.5
	fade.update(0.0, lv, view)
	t.check(_people_pts(fade) == 0, "people points while zoomed out")
	t.root.remove_child(view)
	view.free()

func scene_test_levels_view_first_l6_hint_and_ready_sprite(t) -> void:
	var r: Array = LV._arena(7171)
	var s = r[0]
	var c = r[1]
	var a = LV._built(c, r[2], "house", 12, 12)
	var a2 = LV._built(c, r[2], "house", 17, 12)
	t.check(a != null and a2 != null, "two houses placed")
	if a == null or a2 == null:
		return
	for b in [a, a2]:                             # hook: L5 homes (L6 is still locked in the game)
		b.kind = "stone_house"
		b.lv = 5
	var m = load("res://tests/test_build_mode.gd").new()._new_main(t)
	var old_scene = t.root.get_tree().current_scene
	t.root.get_tree().current_scene = m
	m.prefs.path = String(t.tmp_dir) + "towers_prefs.cfg"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(m.prefs.path))
	m._attach(s)
	s.paused = true
	var v = m.colony_view
	v.sim = s                                     # main hands it over in its next _process
	var lvw = v.levels_view
	v.update_sprites(0.016)
	lvw.flush()
	v.update_sprites(0.016)
	t.check(String(v._bld[a.id].key) == "lv/homes_5", "the L5 home drew %s" % v._bld[a.id].key)
	t.check(not v.art.has("lv/homes_6"), "homes_6 was there before anybody asked")
	c.tech.levels_switch_on()
	c.tech.current = "skyscrapers"                # hook: the card's stage is still locked
	for i in 1 + c.buildings.size() / LevelsView.AHEAD_N:
		v.update_sprites(0.016)
	lvw.flush()
	t.check(v.art.has("lv/homes_6"), "starting the card did not load homes_6")
	t.check(lvw.hints_shown == 0, "the hint came before any L6")
	a.lv = 6
	v.update_sprites(0.016)
	t.check(String(v._bld[a.id].key) == "lv/homes_6" and String(v._bld[a.id].wt) == "",
		"the first L6 showed %s first, waiting for '%s'" % [v._bld[a.id].key, v._bld[a.id].wt])
	t.check(lvw.hints_shown == 1 and String(m.hud.notice_text).contains(LevelsView.HINT_TITLE), "no hint at the first L6: '%s'" % m.hud.notice_text)
	a2.lv = 6
	v.update_sprites(0.016)
	t.check(lvw.hints_shown == 1, "the hint came again at the second L6")
	# A save that already has an L6 says nothing, even on a computer that never showed the hint.
	DirAccess.remove_absolute(ProjectSettings.globalize_path(m.prefs.path))
	v.reset()
	v.update_sprites(0.016)
	v.update_sprites(0.016)
	t.check(lvw.hints_shown == 1, "loading a colony with an L6 showed the hint")
	# The preferences file keeps both: the game's own save does not lose the hint's mark.
	a2.lv = 5
	v.update_sprites(0.016)
	a2.lv = 6
	v.update_sprites(0.016)
	t.check(lvw.hints_shown == 2, "after a fresh preferences file the next new L6 did not explain itself")
	m.prefs.save_cfg()
	var cf := ConfigFile.new()
	cf.load(m.prefs.path)
	t.check(bool(cf.get_value("hints", LevelsView.HINT_KEY, false)), "saving the preferences lost the hint's mark")
	t.root.get_tree().current_scene = old_scene
	t.root.remove_child(m)
	m.free()

## The article follows the name: every building at every level.
func test_level_names_take_the_right_article(t) -> void:
	t.check(Levels.a_name("research_hut", 5) == "a university", "university takes a")
	var seen := {}
	for kind: String in Defs.BUILDINGS:
		for l in range(1, 8):
			var s := Levels.a_name(kind, l)
			seen[s] = true
			var word := s.get_slice(" ", 1)
			var an := word.left(1) in ["a", "e", "i", "o", "u"] and word != "university"
			t.check(s.begins_with("an " if an else "a "), "%s level %d: %s" % [kind, l, s])
	t.check(seen.has("an apartment block") and seen.has("a wood house"), "both articles are used")

## Lane space-test (B4): the power plant's row says what the level shown does: only levels 1 to 5 burn coal.
func test_levels_view_power_words(t) -> void:
	var s = Sim.new()
	s.new_game(4242)
	var dock = BuildDock.new()
	t.root.add_child(dock)
	dock.refresh(s)
	var fam := String(dock._fam_of.get("coal_generator", ""))
	t.check(fam != "", "setup: the power plant has a level picker")
	for l in range(1, 8):
		dock.choose_level(fam, "coal_generator", l)
		var tip := String((dock.rows["coal_generator"] as Control).tooltip_text)
		var low := tip.to_lower()
		t.check(low.contains("%d power" % Levels.GEN[l]), "level %d says its power: %s" % [l, tip])
		if l < 6:
			t.check(low.contains("burn"), "level %d burns coal: %s" % [l, tip])
		else:
			t.check(not low.contains("stoker") and not low.contains("burn") and low.contains("needs no coal"), "level %d burns none: %s" % [l, tip])
	dock.queue_free()
