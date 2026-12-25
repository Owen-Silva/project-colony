extends RefCounted
## Lane small-9: the small faults the play test of v0.3.3 found. One block per fault; the red proofs are in
## tools/qa/cloud_small9.sh.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const HUD = preload("res://tests/test_uifix_hud.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const Panels = preload("res://tests/test_panel1222.gd")
const CH = preload("res://ui/colony_hud.gd")

const SEED := 43
const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(844, 390), Vector2i(393, 852), Vector2i(320, 568)]
const REASONS := ["Status:", "No power", "Not connected", "ON FIRE", "No ore or coal", "Needs "]

# --- 1: the line that says why a building stands still ---------------------------------------------------------------

## Every building's card at the five sizes, finished, with nothing it needs: the reason is outside the scrolling details,
## whole, inside the panel and on the screen.
func scene_test_small9_reason_always_shows(t) -> void:
	var keep: int = GameTheme.ui_scale
	var hud = HUD.new()
	for vp: Vector2i in SIZES:
		var m = hud._main_at(t, vp)
		hud._rich(m)
		var c = m.sim.colony
		var hc = m.hud_colony
		var h: Vector2i = m.sim.hero_tile()
		var view := Rect2(Vector2.ZERO, Vector2(vp))
		var seen := {}
		var bad: Array = []
		for kind: String in Panels.new()._kinds():
			var b: Dictionary = c._new_building(kind, posmod(h.x + 20, Defs.WORLD_W), h.y + 40)
			b.done = true
			c._add_building(b)
			c.power.refresh(c)
			m.select_building(int(b.id))
			for i in 2:
				hc.show_building(m.sim, int(b.id))
				hud._settle(m)
			for l: String in hc._info.text.split("\n"):
				if REASONS.any(func(w): return l.begins_with(w)):
					bad.append("%s: '%s' is among the details that scroll" % [kind, l])
			if hc._why.is_visible_in_tree():
				seen[kind] = hc._why.text
				var r: Rect2 = hc._why.get_global_rect()
				if not hc.panel.get_global_rect().grow(1).encloses(r) or not view.grow(1).encloses(r) or r.size.y < hc._why.get_minimum_size().y - 1:
					bad.append("%s: reason %s, panel %s" % [kind, r, hc.panel.get_global_rect()])
				if hc._why.get_global_rect().end.y > hc._mid_box.get_global_rect().position.y + 1:
					bad.append("%s: the reason stands below the details" % kind)
			m.deselect()
			c.buildings.erase(b)
			c._by_id.erase(int(b.id))
		t.check(bad.is_empty(), "%s: %d bad cards: %s" % [vp, bad.size(), bad.slice(0, 6)])
		t.check(String(seen.get("coal_generator", "")).contains("no fuel") or String(seen.get("coal_generator", "")).begins_with("No coal"), "%s: the power station says why: %s" % [vp, seen.get("coal_generator", "")])
		t.check(seen.size() >= 6, "%s: only %d cards gave a reason: %s" % [vp, seen.size(), seen.keys()])
		print("  small9 %s: %d cards with a reason" % [vp, seen.size()])
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

func scene_test_small9_reason_colour(t) -> void:
	var keep: int = GameTheme.ui_scale
	var m = HUD.new()._main_at(t, SIZES[0])
	var hc = m.hud_colony
	hc._show_why("Status: paused till below 5")
	t.check(hc._why.visible and not hc._why.has_theme_color_override("font_color"), "it rests on purpose: plain ink")
	hc._show_why("Status: no fuel\nNot connected: needs a power pole in reach")
	t.check(hc._why.get_theme_color("font_color") == CH.ALERT_RED, "it stands still: red")
	hc._show_why("")
	t.check(not hc._why.visible, "no reason: no line")
	m.get_parent().queue_free()
	GameTheme.ui_scale = keep

# --- 3: the outline of a hero who swims is red, and says why, before the click ----------------------------------------

const Maps = preload("res://tests/test_map_overlays.gd")
const SWIM := "You can't build while swimming."

## Water, or land again, under the hero.
static func _swim(s, on: bool) -> void:
	var h: Vector2i = s.hero_tile()
	s.world.set_tile(h.x, h.y, Defs.Terrain.WATER if on else Defs.Terrain.GRASS)

func scene_test_small9_outline_knows_he_swims(t) -> void:
	var keep: int = GameTheme.ui_scale
	var m = HUD.new()._main_at(t, SIZES[0])
	var s = m.sim
	_swim(s, false)
	var h: Vector2i = s.hero_tile()
	var at := Vector2i(-1, -1)
	var ring := []
	for dy in range(-12, 13):
		for dx in range(-12, 13):
			ring.append(Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy))
	for p: Vector2i in ring:
		if at.x < 0 and s.placement_error("house", p.x, p.y) == "" and p != h:
			at = p
	t.check(at.x >= 0 and m.my_placement_error("house", at.x, at.y) == "", "on land a house may stand at %s: '%s'" % [at, m.my_placement_error("house", at.x, at.y)])
	var on_land: String = m.road_error(at)
	_swim(s, true)
	t.check(s.hero_swimming(), "he swims")
	var n: int = s.events.size()
	s._run("place", {"id": "house", "x": at.x, "y": at.y})
	var said := String(s.events[-1]) if s.events.size() > n else ""
	t.check(said == SWIM, "the game refuses the click: '%s'" % said)
	t.check(m.my_placement_error("house", at.x, at.y) == said, "the house: '%s'" % m.my_placement_error("house", at.x, at.y))
	t.check(m.road_error(at) == said, "the road: '%s'" % m.road_error(at))
	m.build_kind = "house"
	m._update_ghost_at(Vector2(640, 300))
	t.check(not m.ghost_ok and not m.colony_view.ghost_ok, "the outline is red")
	t.check(m.hud_colony._tip_box.visible and GameTheme.note_text(m.hud_colony.tip).contains(SWIM), "the tip says why: '%s'" % m.hud_colony.tip.text)
	t.check(m.refusal_words(SWIM, "Can't lay road: ") == SWIM, "a whole sentence keeps its own words")
	_swim(s, false)
	t.check(m.my_placement_error("house", at.x, at.y) == "" and m.road_error(at) == on_land, "on land again: as before")
	m.build_kind = ""
	m.get_parent().queue_free()
	GameTheme.ui_scale = keep

## The army's own tool on the big map: walls, traps, guns and the barracks.
func scene_test_small9_wall_tool_knows_what_refuses_it(t) -> void:
	var maps = Maps.new()
	var rig: Array = maps._rig(t)
	var s = rig[0]
	var ov = rig[2]
	var c = s.colony
	var home: Vector2i = c.home
	rig[4].map_view.origin = Vector2(home.x, home.y)
	_swim(s, false)
	for r in c.stock.size():
		c.stock[r] = 500
	var at := Vector2i(-1, -1)
	for dy in range(3, 15):
		for dx in range(-10, 11):
			var p := Vector2i(posmod(home.x + dx, Defs.WORLD_W), home.y + dy)
			if at.x < 0 and s._wall_tile_why(c, p.x, p.y) == "" and not s.shore_tile(p.x, p.y):
				at = p
	ov.start_place("palisade")
	ov.map_input(Maps._move(Maps._at(ov, at.x, at.y)))
	t.check(ov._run_ok.size() == 1 and ov._run_ok[0] == 1 and ov._why == "", "on land, with the goods: green ('%s')" % ov._why)
	_swim(s, true)
	ov._process(0.1)
	t.check(ov._run_ok[0] == 0 and ov._why == SWIM, "he swims now, the mouse at rest: red, '%s'" % ov._why)
	_swim(s, false)
	ov._process(0.1)
	t.check(ov._run_ok[0] == 1 and ov._why == "", "on land again: green ('%s')" % ov._why)
	var cost: Array = Defs.BUILDINGS_ARMY["palisade"]["cost"]
	var good := -1
	for r in cost.size():
		if good < 0 and int(cost[r]) > 0:
			good = r
	c.stock[good] = int(cost[good]) - 1
	ov._process(0.1)
	t.check(ov._run_ok[0] == 0 and ov._why == "not enough %s" % Defs.RES_NAMES[good], "the store is empty: red, '%s'" % ov._why)
	var n: int = s.events.size()
	s._run("wall", {"kind": "palisade", "x": at.x, "y": at.y, "x2": at.x, "y2": at.y})
	t.check(s.events.size() > n and c.walls.piece_at(at.x, at.y) < 0, "and the game refuses the click: %s" % [s.events.slice(n)])
	c.stock[good] = 500
	ov.cancel_place()
	ov.start_place("coastal_gun")
	ov.map_input(Maps._move(Maps._at(ov, at.x, at.y)))
	t.check(ov._run_ok[0] == 0 and ov._why != "", "a coastal gun inland: red, '%s'" % ov._why)
	ov.cancel_place()
	Maps._free(rig)

# --- 7: a quarry without rock --------------------------------------------------------------------------------------------

static func _new_world():
	var s = Sim.new()
	s.new_game(SEED)
	return s

## The town has stone enough and the quarry's rock is gone: the card says so, not "paused, town has enough".
func test_small9_worked_out_quarry_says_so(t) -> void:
	var s = _new_world()
	var c = s.colony
	var p: Vector2i = preload("res://tests/test_simfix2.gd").new()._spot(s, "quarry", c.home)
	t.check(p.x != -1, "a spot for a quarry")
	if p.x == -1:
		return
	var id: int = c.place("quarry", p.x, p.y)
	c.debug_complete(id)
	var b = c.building(id)
	b.erase("dry")
	b.target = 5
	c.stock[Defs.Res.STONE] = 500
	t.check(c.gather_tiles("quarry", b.x, b.y) > 0, "it has rock (%d tiles)" % c.gather_tiles("quarry", b.x, b.y))
	t.check(_why_of(s, b) == "Status: paused till below 5", "rock left: it is paused, as before: '%s'" % _why_of(s, b))
	b["dry"] = 1
	t.check(_why_of(s, b).begins_with("Status: worked out"), "its rock is gone: '%s'" % _why_of(s, b))
	b["dry"] = 2
	t.check(_why_of(s, b).contains("cannot get to its rock"), "rock nobody reaches: '%s'" % _why_of(s, b))
	b.erase("dry")
	preload("res://tests/test_stone_dry.gd")._clear(s, p, 20)
	t.check(c.gather_tiles("quarry", b.x, b.y) == 0, "no rock round it any more")
	var said := _why_of(s, b)
	t.check(said.begins_with("Status: worked out") and not said.contains("paused"), "at once, before the crew looked: '%s'" % said)
	t.check(said.length() > "Status: worked out".length() + 5, "and what to do: '%s'" % said)

static func _why_of(s, b: Dictionary) -> String:
	return "\n".join(CH.building_parts(s, b)[0])

# --- 2: the fuel line ------------------------------------------------------------------------------------------------------

## Stokers stop AT 180 s, so the last coal may take it over: the line must not call 180 the most it can be.
func test_small9_fuel_line_is_true(t) -> void:
	var s = _new_world()
	var c = s.colony
	c.tech.unlock_all()     # a new town must research it first ("locked: research ... first" at every tile)
	var p: Vector2i = preload("res://tests/test_simfix2.gd").new()._spot(s, "coal_generator", c.home)
	t.check(p.x != -1, "a spot for a power station")
	if p.x == -1:
		return
	var id: int = c.place("coal_generator", p.x, p.y)
	c.debug_complete(id)
	var b = c.building(id)
	b.fuel = Defs.GEN_FUEL_MAX + 18
	var said := ""
	for line: String in CH.building_parts(s, b)[1]:
		if line.begins_with("Fuel "):
			said = line
	t.check(said.begins_with("Fuel 198 s"), "the fuel line: '%s'" % said)
	t.check(not said.contains("max") and said.contains("refilled below %d s" % Defs.GEN_FUEL_MAX), "it calls 180 s what it is: '%s'" % said)

# --- 10: whose lock is it: Windows takes its time to say -------------------------------------------------------------------

const WorldLock = preload("res://game/world_lock.gd")

## A world another program holds, on a machine that takes 1.2 s to say whether that program runs: the press, the frames and
## the Host list go on, the answer is asked for once, and a game that quits meanwhile does not wait for it.
func scene_test_small9_refused_world_keeps_drawing(t) -> void:
	var rig = preload("res://tests/test_small7.gd").new()
	var asked := [0]
	var slow := func(_pid: int, _exe: String) -> bool:
		asked[0] += 1
		var until := Time.get_ticks_msec() + 1200
		while Time.get_ticks_msec() < until and not WorldLock.stop:
			OS.delay_msec(5)
		return true
	for what in ["play", "quit", "hosts"]:
		var r: Array = rig._menu(t, Vector2i(1280, 720))
		var m = r[0]
		var id: String = r[1]
		var dir: String = m.store.world_dir(id)
		var got := []
		m.play_world.connect(func(w): got.append([w, WorldLock.take(dir, "game")]))
		rig._put(WorldLock.path(dir), JSON.stringify({"pid": rig.OTHER, "port": 0, "kind": "server" if what == "hosts" else "game",
			"started": int(Time.get_unix_time_from_system()), "exe": "Other.exe"}))
		WorldLock._told.clear()
		WorldLock.ask = slow
		asked[0] = 0
		var t0 := Time.get_ticks_msec()
		if what == "hosts":
			m.show_page("multiplayer")
		else:
			m.play_selected()
		var ms := Time.get_ticks_msec() - t0
		t.check(ms < 600, "%s: the press took %d ms" % [what, ms])
		if what == "quit":
			OS.delay_msec(100)
			t0 = Time.get_ticks_msec()
			r[2].free()
			ms = Time.get_ticks_msec() - t0
			t.check(ms < 500, "the game quits meanwhile: %d ms" % ms)
			t.check(got.is_empty() and not WorldLock.stop, "and opens nothing")
			t.check(int(WorldLock.read(dir).get("pid", 0)) == rig.OTHER, "the other one's lock stays")
		else:
			var worst := 0
			while (m._lock_wait != null or m._hosts_ask != null) and Time.get_ticks_msec() - t0 < 10000:
				var f0 := Time.get_ticks_msec()
				m._process(0.016)
				worst = maxi(worst, Time.get_ticks_msec() - f0)
				OS.delay_msec(10)
			t.check(worst < 600, "%s: the longest frame %d ms" % [what, worst])
			t.check(asked[0] == 1, "%s: asked once (%d)" % [what, asked[0]])
			if what == "play":
				t.check(got.size() == 1 and got[0][0] == id and int(got[0][1].get("pid", 0)) == rig.OTHER, "then it is refused: %s" % [got])
			else:
				t.check(m._running.has(id), "the Host list knows then that it runs")
			r[2].free()
		WorldLock.ask = Callable()
		WorldLock._told.clear()
		rig._reset()

## What Windows' list says, by its bytes.
func test_small9_process_list(t) -> void:
	var row := "\r\n\"Project Colony.exe\",\"4711\",\"Console\",\"1\",\"250.000 K\"\r\n"
	t.check(WorldLock._in_list(row.to_ascii_buffer(), 4711, "project colony.exe"), "it runs")
	t.check(WorldLock._in_list(row.to_ascii_buffer(), 4711, ""), "it runs, whatever its name")
	t.check(not WorldLock._in_list(row.to_ascii_buffer(), 4711, "other.exe"), "its number has gone to another program")
	t.check(not WorldLock._in_list(row.to_ascii_buffer(), 471, "Project Colony.exe"), "another number")
	t.check(not WorldLock._in_list("INFO: No tasks are running which match the specified criteria.\r\n".to_ascii_buffer(), 4711, ""), "no such process")
	var b := row.to_ascii_buffer()
	b[4] = 0xE9
	t.check(WorldLock._in_list(b, 4711, "Pr\u00f6ject.exe"), "a name it can't compare: the number counts")

## The real question, on Windows only (tools/qa/cloud_save_safe.sh).
func test_small9_windows_answers(t) -> void:
	if OS.get_name() != "Windows":
		return
	var exe := OS.get_executable_path().get_file()
	var mine := OS.get_process_id()
	t.check(WorldLock._ask_windows(mine, exe), "this program runs")
	t.check(not WorldLock._ask_windows(mine, "somebody.exe"), "but not under that name")
	t.check(not WorldLock._ask_windows(999999996, ""), "no such process")
	WorldLock.stop = true
	var t0 := Time.get_ticks_msec()
	var said := WorldLock._ask_windows(999999996, "")
	WorldLock.stop = false
	print("SMALL9 windows asked, stopped after %d ms" % (Time.get_ticks_msec() - t0))
	t.check(said and Time.get_ticks_msec() - t0 < 1000, "a quitting game does not wait")

## 4: "Loading world..." lay over the landing laws' cards while the dark faded.
func scene_test_small9_loading_words_go_first(t) -> void:
	var view := Node2D.new()
	t.root.add_child(view)
	var c = preload("res://game/landing_cover.gd").new(view)
	view.add_child(c)
	c.set_process(false)
	c._process(0.01)
	t.check(c.label.is_visible_in_tree() and c.bg.modulate.a == 1.0, "while loading the words stand on the dark")
	c.fade()
	c._process(0.05)
	t.check(c.bg.modulate.a < 1.0 and c.bg.modulate.a > 0.0, "the dark is half gone (%.2f)" % c.bg.modulate.a)
	for l in c.find_children("*", "Label", true, false) + c.find_children("*", "ProgressBar", true, false):
		t.check(not l.is_visible_in_tree(), "%s is not drawn over what comes through" % l.name)
	c.up()
	t.check(c.label.is_visible_in_tree() and c.bg.modulate.a == 1.0, "a new landing brings the words back")
	view.free()

# --- the Build page's hover card -------------------------------------------------------------------------------------

## Every tile of the Build page at the five sizes: in a new town, after the charter (one more line), with the old research
## done (the first modern works show, locked) and with all of it done (the town's own works still wait for power). The card
## is wholly on the screen, beside its tile, with all its words and no empty room under them.
func scene_test_small9_hover_card_of_every_tile(t) -> void:
	var keep: int = GameTheme.ui_scale
	var hud = HUD.new()
	for vp: Vector2i in SIZES:
		var m = hud._main_at(t, vp)
		hud._settle(m)
		var inv = m.inventory
		var view := Rect2(Vector2.ZERO, Vector2(vp))
		var all := {}
		var why := {}
		for step: String in ["new", "charter", "old research", "all research"]:
			var tech = m.sim.colony.tech
			if step == "charter":
				t.check(Sandbox.charter(m.sim) == "", "%s: chartered" % vp)
			elif step == "old research":
				tech.unlock_all()
			elif step == "all research":
				tech.levels_switch_on()
				tech.unlock_all(true)
				for node: String in ["brickmaking", "cement", "glassmaking", "electronics", "space_alloys"]:
					tech.done[node] = true
			inv.open(m.sim)
			for i in 3:
				HUD._sort(inv.root)
			var seen := 0
			var locked := 0
			var big := Rect2()
			var off: Array = []
			var cut: Array = []
			var empty: Array = []
			var over: Array = []
			for id: String in inv.tiles:
				var tile: Control = inv.tiles[id]
				if not tile.is_visible_in_tree():
					continue
				inv.scroll.ensure_control_visible(tile)
				HUD._sort(inv.scroll)
				inv._hover(id, tile)
				for i in 2:
					HUD._sort(inv.tip)
				var r: Rect2 = inv.tip.get_global_rect()
				seen += 1
				all[id] = true
				if inv._tip_lock.visible:
					locked += 1
					why[id] = inv._tip_lock.text
				if r.size.y > big.size.y:
					big = r
				if not view.encloses(r):
					off.append("%s %s" % [id, r])
				if r.intersects(tile.get_global_rect()):
					over.append("%s %s, tile %s" % [id, r, tile.get_global_rect()])
				var last := 0.0
				for l: Label in inv.tip.find_children("*", "Label", true, false):
					if not l.is_visible_in_tree():
						continue
					var need: Vector2 = l.get_combined_minimum_size()
					if need.x > l.size.x + 0.5 or need.y > l.size.y + 0.5 or l.get_visible_line_count() < l.get_line_count() \
							or not r.encloses(l.get_global_rect()):
						cut.append("%s '%s' %s needs %s" % [id, l.text.left(24), l.get_global_rect(), need])
					last = maxf(last, l.get_global_rect().end.y)
				inv.tip.update_minimum_size()
				var want: float = inv.tip.get_combined_minimum_size().y
				if r.size.y > want + 0.5 or r.end.y - last > GameTheme.px(12):
					empty.append("%s %d high, needs %d, last word ends %d before its edge" % [id, r.size.y, want, r.end.y - last])
			print("SAY small9 hover %s %s: %d tiles, %d locked, highest card %s, off %s, on its tile %s, cut %s, empty %s" % [vp, step,
				seen, locked, big, off.slice(0, 3), over.slice(0, 3), cut.slice(0, 3), empty.slice(0, 3)])
			t.check(off.is_empty(), "%s: %d hover cards run off the screen: %s" % [vp, off.size(), off.slice(0, 4)])
			t.check(over.is_empty(), "%s: %d hover cards lie on their own tile: %s" % [vp, over.size(), over.slice(0, 4)])
			t.check(cut.is_empty(), "%s: %d texts cut: %s" % [vp, cut.size(), cut.slice(0, 4)])
			t.check(empty.is_empty(), "%s: %d hover cards with empty room: %s" % [vp, empty.size(), empty.slice(0, 4)])
			inv.close()
		var never: Array = inv.tiles.keys().filter(func(id): return not all.has(id))
		t.check(never.is_empty(), "%s: tiles never looked at: %s" % [vp, never])
		for id: String in ["glassworks", "cement_works", "kiln"]:      # these had the longest lines
			t.check(why.has(id), "%s: %s was looked at locked" % [vp, id])
		print("SAY small9 hover %s: %d tiles, %d of them locked, the longest line %d letters" % [vp, all.size(), why.size(), why.values().map(func(w): return w.length()).max()])
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep

## The hover card of a tile with no room for it at the left or the right (it goes under or over the tile), and of a building
## whose name is wider than the card's words (they are laid out at that width: no empty room under them).
func scene_test_small9_hover_card_in_the_middle_and_with_a_long_name(t) -> void:
	var keep: int = GameTheme.ui_scale
	var hud = HUD.new()
	for vp: Vector2i in SIZES:
		var m = hud._main_at(t, vp)
		hud._settle(m)
		var inv = m.inventory
		inv.open(m.sim)
		HUD._sort(inv.root)
		var view := Rect2(Vector2.ZERO, Vector2(vp))
		var side := float(GameTheme.px(50))      # less than the card is wide
		var tile := Control.new()
		inv.root.add_child(tile)
		tile.size = Vector2(vp.x - side * 2.0, GameTheme.px(20))
		for y: float in [GameTheme.px(8), vp.y - GameTheme.px(28)]:
			tile.global_position = Vector2(side, y)
			inv._hover("house", tile)
			for i in 2:
				HUD._sort(inv.tip)
			var r: Rect2 = inv.tip.get_global_rect()
			print("SAY small9 middle %s: tile %s, card %s" % [vp, tile.get_global_rect(), r])
			t.check(r.size.x > side, "%s: the card %s has no room beside the tile" % [vp, r])
			t.check(view.encloses(r), "%s: the card %s is wholly on the screen" % [vp, r])
			t.check(not r.intersects(tile.get_global_rect()), "%s: the card %s is not on its tile %s" % [vp, r, tile.get_global_rect()])
		inv._tip_name.text = "A building with a very long name indeed, longer than its words"
		inv._fit_tip()
		for i in 2:
			HUD._sort(inv.tip)
		inv.tip.update_minimum_size()
		var high: float = inv.tip.get_global_rect().size.y
		var want: float = inv.tip.get_combined_minimum_size().y
		print("SAY small9 long name %s: %s, needs %s" % [vp, inv.tip.size, want])
		t.check(high <= want + 0.5, "%s: the card with a long name is %d high, its words need %d" % [vp, high, want])
		m.get_parent().queue_free()
	GameTheme.ui_scale = keep
