extends SceneTree
## The owner's way to his first rocket, walked once with the mouse and the keys (tools/qa/cloud_first_rocket.sh): title,
## Create New World, More options, Sandbox + Developed town, Build mode, launch pad, power, crew, rocket, Load, Where to,
## Launch, landing. No clock is turned and nothing is given: what is missing on the way is said, with the time of each step.
## --gen=1: the generators at level 1 (coal, a stoker each) instead of the level the Build list offers by itself.
## --city: no walk; what the start "Developed city" can do about space, before and after /sandbox on.
## Prints "ROCKET PASS|FAIL|STEP|note ..", "ROCKET GATE OK|BAD". Shots into --out=DIR.

const QA = preload("res://tools/qa/qa_lib.gd")
const TitleMore = preload("res://tools/qa/title_more.gd")
const Defs = preload("res://sim/defs.gd")
const Pad = preload("res://sim/space/pad.gd")
const Power = preload("res://sim/power.gd")
const Levels = preload("res://sim/levels.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const DevBuild = preload("res://game/dev_build.gd")
const Prewarm = preload("res://game/prewarm.gd")
const LandingCover = preload("res://game/landing_cover.gd")

const NODES := ["electronics", "space_alloys", "rocketry", "space_flight"]
const GEN := "coal_generator"
const STUCK := 10800                   # ticks without any progress on the rocket (longer than a night, when the crew sleeps)
const PACE := 1800                     # ticks between two lines about the rocket

var main
var qa
var out := "shots"
var city := false
var gen_lv := -1                       # -1 = the level the Build list offers
var fails := 0
var passes := 0
var finished := false                  # the last step was reached: a script error on the way must never end in OK
var t0 := 0                            # msec at the start of the walk
var last_ms := 0
var last_tick := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a == "--city":
			city = true
		elif a.begins_with("--gen="):
			gen_lv = int(a.substr(6))
	DirAccess.make_dir_recursive_absolute(out)
	DevBuild.force_space_test = true       # as in the exported build: its words, its starts, its badge
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QA.new(self, out)
	qa.main = main
	_run.call_deferred()

func check(what: String, ok: bool, detail := "") -> bool:
	passes += int(ok)
	fails += int(not ok)
	print("ROCKET %s %s %s" % ["PASS" if ok else "FAIL", what, detail])
	return ok

func note(t: String) -> void:
	print("ROCKET note " + t)

func _end() -> void:
	await qa.shot("99-end")
	check("the walk came to its end", finished)
	print("ROCKET summary: %d pass, %d fail" % [passes, fails])
	print("ROCKET GATE %s" % ("OK" if fails == 0 and passes > 0 else "BAD"))
	quit(0 if fails == 0 else 1)

## One step of the way is done: how long it took in the game and on this machine.
func step(what: String) -> void:
	var now := Time.get_ticks_msec()
	var tick := int(main.uni.tick) if main.uni != null else 0
	var d := tick - last_tick
	print("ROCKET STEP %s: %d ticks = %.1f game min at 1x, %.0f s here at speed %s; since the start %d ticks, %.0f s" % [
		what, d, d / 1800.0, (now - last_ms) / 1000.0, main.uni.speed if main.uni != null else 0, tick, (now - t0) / 1000.0])
	last_ms = now
	last_tick = tick

# ---------------------------------------------------------------- mouse and keys

func _press(nm: String) -> bool:
	var b = qa.node(nm)
	if not check("'%s' can be pressed" % nm, b != null and not b.disabled, "" if b == null else "'%s' %s" % [b.text, b.tooltip_text]):
		return false
	await _in_list(b)
	await qa.click(b)
	await qa.wait(0.4)
	return true

## Turn the wheel over the list a control is in until the whole of it shows.
func _in_list(c: Control) -> bool:
	var sc: Node = c.get_parent()
	while sc != null and not sc is ScrollContainer:
		sc = sc.get_parent()
	if sc == null:
		return true
	for i in 200:
		var view: Rect2 = QA.rect_of(sc as Control).intersection(Rect2(Vector2.ZERO, Vector2(root.size)))
		var r: Rect2 = QA.rect_of(c)
		if r.position.y >= view.position.y - 1.0 and r.end.y <= view.end.y + 1.0:
			return true
		await qa.wheel(view.get_center(), r.position.y < view.position.y, 1)
		await qa.frames(2)
	return false

## A title button of the Create page, by its node name.
func _pick(nm: String) -> bool:
	var c = await TitleMore.find(qa, nm)
	if not check("the Create page has '%s'" % nm, c != null):
		return false
	await qa.click(c)
	await qa.wait(0.2)
	return true

## Walk the camera (and, outside Build mode, the hero) until tile t can be clicked.
func _pan_to(t: Vector2i) -> bool:
	var was := Vector2.INF
	var stuck := 0
	for i in 60:
		var sp: Vector2 = main.tile_to_screen(t)
		var mid := Vector2(root.size) * 0.5
		if qa.world_point(t, 90.0) != null:
			return true
		var d := sp - mid
		if sp.distance_to(was) < 2.0:          # a house is in the way: to one side and past it, further each time
			stuck += 1
			var down := absf(d.y) > absf(d.x)
			var sides: Array = [KEY_D, KEY_A] if down else [KEY_S, KEY_W]
			note("the way to %s is blocked at %s, step aside %d" % [t, main.my_hero_tile(), stuck])
			await qa.hold_key(sides[stuck % 2], 0.3 * stuck)
			if down:
				await qa.hold_key(KEY_S if d.y > 0.0 else KEY_W, 0.6)
			else:
				await qa.hold_key(KEY_D if d.x > 0.0 else KEY_A, 0.6)
			await qa.frames(2)
			continue
		was = sp
		if absf(d.x) > 60.0:
			await qa.hold_key(KEY_D if d.x > 0.0 else KEY_A, 0.12)
		if absf(d.y) > 60.0:
			await qa.hold_key(KEY_S if d.y > 0.0 else KEY_W, 0.12)
		await qa.frames(2)
	return qa.world_point(t) != null

func _on_tile(kind: String, t: Vector2i) -> Dictionary:
	for b in main.sim.colony.buildings:
		if String(b.kind) == kind and int(b.x) == t.x and int(b.y) == t.y:
			return b
	return {}

## Build mode: the row, then the place on the map. {} = it does not stand there.
func _place(kind: String, t: Vector2i) -> Dictionary:
	if t.x < 0:
		check("there is a free place for a %s" % kind, false)
		return {}
	if main.build_kind != kind:
		var row = qa.node("Row_" + kind)
		if not check("the Build list has a row %s" % kind, row != null and not main.build_mode.dock.is_locked(kind),
				"no row" if row == null else row.tooltip_text.replace("\n", " / ")):
			return {}
		var dock = main.build_mode.dock
		var chip = qa.node("Cat_" + String(dock._cat_of.get(kind, "")))
		if chip != null:                    # the word at the top of the list ("Transport"): as a player goes there
			await qa.click(chip)
			await qa.wait(0.3)
		var from: int = dock.scroll.scroll_vertical
		var seen := await _in_list(row)
		note("the list: %s, word %s, at %d, then the wheel to %d of %d, row whole %s" % [kind, dock._cat_of.get(kind, ""), from,
			dock.scroll.scroll_vertical, int(dock.scroll.get_v_scroll_bar().max_value - dock.scroll.get_v_scroll_bar().page), seen])
		await qa.click(row)
		await qa.wait(0.3)
		if kind == GEN and gen_lv >= 0:
			row = qa.node("Row_" + kind)       # the list is made again when the hand changes
			var lb = row.find_child("Lv%d" % gen_lv, true, false) if row != null else null
			if not check("the %s row has the level %d button" % [kind, gen_lv], lb != null):
				return {}
			await _in_list(lb)
			await qa.click(lb)
			await qa.wait(0.3)
	if not check("%s is in the hand" % kind, main.build_kind == kind, "'%s'" % main.build_kind):
		return {}
	var sz: Vector2i = Defs.bdef(kind).size
	var aim := t + sz / 2
	if not await _pan_to(aim):
		check("%s: its place can be brought on the screen" % kind, false, "%s at %s" % [t, main.tile_to_screen(aim)])
		return {}
	for i in 6:                            # the pointer until the shown place is the wanted one
		var sp: Vector2 = main.tile_to_screen(aim)
		await qa.point(sp)
		await qa.frames(3)
		var off: Vector2i = t - main.ghost_tile
		off.x = wrapi(off.x + Defs.WORLD_W / 2, 0, Defs.WORLD_W) - Defs.WORLD_W / 2
		if off == Vector2i.ZERO:
			break
		if i == 5:
			note("%s: wanted %s, the shown place is %s" % [kind, t, main.ghost_tile])
		aim += off
	await qa.click(main.tile_to_screen(aim))
	await qa.until(func(): return not _on_tile(kind, t).is_empty(), 4.0)
	var b := _on_tile(kind, t)
	check("%s stands" % kind, not b.is_empty() and bool(b.done), "%s done=%s '%s'" % [t, b.get("done"), main.hud.toast_text()])
	return b

func _count(kind: String) -> int:
	var n := 0
	for b in main.sim.colony.buildings:
		n += int(String(b.kind) == kind)
	return n

func _building(id: int) -> Dictionary:
	var b = main.sim.colony.building(id)
	return b if b != null else {}

## Tiles between a pole at p and a building.
func _far(p: Vector2i, b: Dictionary) -> int:
	var sz: Vector2i = Defs.bdef(String(b.kind)).size
	var dx := maxi(maxi(int(b.x) - p.x, p.x - (int(b.x) + sz.x - 1)), 0)
	var dy := maxi(maxi(int(b.y) - p.y, p.y - (int(b.y) + sz.y - 1)), 0)
	return maxi(dx, dy)

func _tech() -> String:
	var l := PackedStringArray()
	for id in NODES:
		l.append("%s=%s" % [id, main.sim.colony.tech.has(id)])
	return " ".join(l)

# ---------------------------------------------------------------- the panel

func _open(id: int) -> bool:
	if main.build_mode.active:
		await qa.tap(KEY_1)
		await qa.wait(0.6)
		if main.build_mode.active:
			await qa.tap(KEY_ESCAPE)
			await qa.wait(0.6)
	if main.selected_id == id and main.hud_colony.panel.is_visible_in_tree():
		return true
	if main.build_kind != "":              # closing Build mode leaves the building in the hand: a right click only puts it away
		note("still in the hand: %s" % main.build_kind)
		await qa.click(Vector2(root.size) * 0.5, MOUSE_BUTTON_RIGHT)
		await qa.wait(0.3)
		check("a right click empties the hand", main.build_kind == "", "'%s'" % main.build_kind)
	if main.selected_id != 0:              # another panel may lie over this building
		await qa.tap(KEY_ESCAPE)
		await qa.wait(0.3)
	var b := _building(id)
	var at: Vector2i = Vector2i(int(b.x), int(b.y)) + Defs.bdef(String(b.kind)).size / 2
	await _pan_to(at)
	var sp = qa.world_point(at)
	if sp != null:
		await qa.click(sp, MOUSE_BUTTON_RIGHT)
		await qa.wait(0.6)
	return check("a right click opens the panel", main.selected_id == id and main.hud_colony.panel.is_visible_in_tree(), "%s at %s" % [b.kind, sp])

## Press " + " (or Add crew) of a building until its places are full or the button is gone.
func _staff(id: int) -> void:
	if not await _open(id):
		return
	var b := _building(id)
	note("%s workers %d of %d before I touch it; row '+' %s, CrewAdd %s" % [b.kind, int(b.workers), int(Defs.bdef(String(b.kind)).get("cap", 0)),
		_plus() != null, qa.node("CrewAdd") != null])
	for i in 8:
		var p: Button = _plus()
		if p == null:
			p = qa.node("CrewAdd") as Button
		if p == null or p.disabled:
			break
		await _in_list(p)
		await qa.click(p)
		await qa.wait(0.3)
	await qa.wait(1.0)
	note("%s workers now %d" % [b.kind, int(_building(id).workers)])

func _plus() -> Button:
	var row = main.hud_colony._workers_row
	if row == null or not row.is_visible_in_tree():
		return null
	for n in row.find_children("*", "Button", true, false):
		if n.text.strip_edges() == "+" and n.is_visible_in_tree():
			return n
	return null

func _faster() -> void:
	for i in 2:
		await qa.tap(KEY_EQUAL)
		await qa.wait(0.4)
	note("speed %s" % main.uni.speed)

# ---------------------------------------------------------------- the way

func _title() -> bool:
	if not check("the title shows", await qa.until(func(): return main.title != null and main.title.visible, 60.0)):
		return false
	await qa.wait(1.0)
	await qa.shot("00-title")
	var said := PackedStringArray()
	for n in root.find_children("*", "Label", true, false):
		if n.is_visible_in_tree() and (n.text.contains("0.3.2") or n.text.containsn("space test")):
			said.append(n.text)
	note("words about the version on the title: %s" % [said])
	main.title.show_page("create")
	await qa.wait(0.5)
	return check("the Create page is open", qa.node("Create") != null)

func _world() -> bool:
	if not (await _pick("Type_Sandbox") and await _pick("Start_Developedtown")):
		return false
	await qa.shot("01-create")
	var form := PackedStringArray()
	for n in root.find_children("*", "Label", true, false):
		if n.is_visible_in_tree() and n.text.length() > 24:
			form.append(n.text)
	note("the form says: %s" % [form])
	if not await _press("Create"):
		return false
	return await _ready()

## Is one of the two "Loading world..." covers still up? They eat every key and click.
func _covered() -> bool:
	for n in main.find_children("*", "Node", true, false):
		if n.get_script() == LandingCover:
			return true
	for n in main.get_children():
		if n.get_script() == Prewarm and n.cover != null and is_instance_valid(n.cover):
			return true
	return false

func _ready() -> bool:
	if not check("the world is there", await qa.until(func(): return main.sim != null and main.sim.colony != null and not main.title.visible, 180.0)):
		return false
	await qa.wait(3.0)
	if not check("the loading picture goes away", await qa.until(func(): return not _covered(), 180.0)):
		return false
	await qa.wait(1.0)
	await qa.esc_clear()
	return true

func _build(near: Vector2i) -> Dictionary:
	await qa.tap(KEY_1)
	await qa.wait(1.0)
	if not check("1 opens the Build list", main.build_mode.active):
		return {}
	var s = main.sim
	var pad := await _place(Pad.KIND, Sandbox._spot(s, Pad.KIND, near))
	if pad.is_empty():
		return {}
	await qa.shot("03-pad")
	step("the launch pad stands")
	# Power: one pole beside the pad, generators round it, a further pole where the last one does not reach.
	var need := int(Defs.bdef(Pad.KIND).power_use)
	var mid := Vector2i(int(pad.x) + 2, int(pad.y) + 2)
	var poles: Array = []
	var pole := await _place("power_pole", Sandbox._spot(s, "power_pole", mid))
	if pole.is_empty():
		return pad
	poles.append(Vector2i(int(pole.x), int(pole.y)))
	check("the first pole reaches the pad", _far(poles[0], pad) <= Power.reach_range(s.colony), "%d tiles" % _far(poles[0], pad))
	var gives := 0
	for i in 8:
		if gives >= need:
			break
		var g := await _place(GEN, Sandbox._spot(s, GEN, poles.back()))
		if g.is_empty():
			break
		var each := int(Levels.row(g).power_gen)
		gives += each
		note("the pad needs %d; '%s' of level %d gives %d" % [need, Levels.level_name(GEN, Levels.lv(g)), Levels.lv(g), each])
		var far := 999
		for p in poles:
			far = mini(far, _far(p, g))
		if far > Power.reach_range(s.colony):
			pole = await _place("power_pole", Sandbox._spot(s, "power_pole", Vector2i(int(g.x), int(g.y))))
			if not pole.is_empty():
				poles.append(Vector2i(int(pole.x), int(pole.y)))
	note("placed by hand: %d generators, %d poles" % [_count(GEN), poles.size()])
	await qa.shot("04-power")
	step("the power stands")
	return pad

func _rocket(id: int) -> bool:
	if not await _open(id):
		return false
	await qa.shot("05-panel")
	if not await _press("BuildRocket"):
		note("the panel says '%s'" % main.hud_colony.pad_row.why.text)
		return false
	check("the rocket is ordered", await qa.until(func(): return Pad.state(_building(id)) != Pad.EMPTY, 4.0), main.hud_colony.pad_row.why.text)
	await qa.wait(2.0)
	note("after the order, untouched: workers %d, power %d, why '%s'" % [int(_building(id).workers), int(_building(id).get("pw", 0)), Pad.why(main.sim, _building(id))])
	await _staff(id)
	for b in main.sim.colony.buildings:
		if String(b.kind) == GEN and Levels.row(b).has("craft"):   # solar and fusion burn nothing: nobody needed
			await _staff(int(b.id))
	step("the crews are set")
	await _faster()
	var seen := ""
	var moved := int(main.uni.tick)
	var said := 0
	var shot := false
	while Pad.state(_building(id)) != Pad.READY:
		await qa.wait(1.0)
		var b := _building(id)
		if not b.has("rk"):
			return check("the rocket is still on the pad", false)
		var now := "%d/%d/%d" % [int(b.rk.s), int(b.rk.n), int(b.rk.get("w", 0))]
		var tick := int(main.uni.tick)
		if now != seen:
			seen = now
			moved = tick
		if tick - said >= PACE:
			said = tick
			var gens := PackedStringArray()
			for g in main.sim.colony.buildings:
				if String(g.kind) == GEN:
					gens.append(str(int(g.workers)))
			var top := PackedStringArray()
			for n in main.hud.find_children("*", "Label", true, false):
				if n.is_visible_in_tree() and (n.text.contains("asleep") or n.text.begins_with("Day ") or n.text.contains("Health")):
					top.append(n.text.replace("\n", " / "))
			note("tick %d (%s): step %d bundle %d, workers %d, power %d, stokers %s, why '%s'" % [tick, "; ".join(top), int(b.rk.s), int(b.rk.n), int(b.workers), int(b.get("pw", 0)), ",".join(gens), Pad.why(main.sim, b)])
		if not shot and int(b.rk.s) >= 2:
			shot = true
			await qa.shot("06-rocket-half")
		if tick - moved > STUCK:
			await qa.shot("06-stuck")
			return check("the rocket goes on", false, "nothing for %d ticks: '%s', workers %d, power %d" % [STUCK, Pad.why(main.sim, b), int(b.workers), int(b.get("pw", 0))])
	step("the rocket is ready")
	note("the game says '%s'" % main.hud.toast_text())
	await _open(id)
	await qa.shot("07-ready")
	return true

func _fly(id: int) -> void:
	var sp = main.space_ui
	if not await _press("FlightLoad"):
		return
	await qa.wait(0.4)
	await _press("CrewPlus")
	await _press("PackBase")
	await qa.shot("08-load")
	await _press("LoadShip")
	if not check("the ship is loaded", await qa.until(func(): return not main.uni.ships(main.me).is_empty(), 4.0)):
		return
	if sp.load_screen.is_open():
		await qa.tap(KEY_ESCAPE)
		await qa.wait(0.4)
	if not await _open(id) or not await _press("FlightWhere"):
		return
	await qa.wait(0.5)
	await qa.click(sp.space_map.screen_pos(main.uni.target()))
	await qa.wait(0.4)
	await qa.shot("09-map")
	if not await _press("TravelGo"):
		return
	check("the landing places come in", await qa.until(func(): return sp.picker.is_open() and not sp.picker.looking(), 20.0))
	await qa.wait(0.5)
	await _press("Place1")
	await qa.shot("10-landing")
	await _press("LandHere")
	await qa.wait(0.5)
	if not await _open(id):
		return
	await qa.shot("11-launch")
	note("above Launch it says '%s' '%s'" % [main.hud_colony.pad_row.flight_info.text, main.hud_colony.pad_row.flight_why.text])
	if not await _press("FlightLaunch"):
		return
	if not check("the rocket flies", await qa.until(func(): return not main.uni.ships(main.me).is_empty() and int(main.uni.ships(main.me)[0].phase) == 1, 4.0)):
		return
	step("loaded, aimed and launched")
	await qa.wait(1.5)
	await qa.shot("12-flies")
	await qa.wait(12.0)
	await qa.shot("13-under-way")
	var to := int(main.uni.target())
	check("it lands and I am there", await qa.until(func(): return main.uni.where(main.me) == to, 420.0), str(main.uni.where(main.me)))
	finished = main.uni.where(main.me) == to
	step("landed")
	await qa.wait(6.0)
	await qa.shot("14-landed")

func _walk() -> void:
	t0 = Time.get_ticks_msec()
	last_ms = t0
	if not await _title() or not await _world():
		return
	var c = main.sim.colony
	last_tick = int(main.uni.tick)
	step("the world is made")
	await qa.shot("02-town")
	note("researched: %s; people %d; sandbox %s; target %s" % [_tech(), c.population(), c.sandbox, main.uni.target()])
	check("all four space researches are there", NODES.all(func(id): return c.tech.has(id)), _tech())
	var hero := Vector2i(int(main.sim.hero_x) / Defs.SUB, int(main.sim.hero_y) / Defs.SUB)
	var pad := await _build(hero)
	if pad.is_empty():
		return
	if await _rocket(int(pad.id)):
		await _fly(int(pad.id))

func _city() -> void:
	if not check("the title shows", await qa.until(func(): return main.title != null and main.title.visible, 60.0)):
		return
	main.title.show_page("create")
	var tm = main.title
	tm.set_world_type("survival")
	tm.set_survival_start("city")
	await TitleMore.find(qa, "Type_Sandbox")
	await qa.wait(0.4)
	await qa.shot("20-city-form")
	tm.create_from_form("Space test city", "424242", 1, "", "survival", "town", true, "city")
	if not await _ready():
		return
	for when in ["as it starts", "after /sandbox on"]:
		if when != "as it starts":
			main.console.submit("/sandbox on")
			await qa.wait(3.0)
		await qa.tap(KEY_1)
		await qa.wait(1.0)
		check("1 opens the Build list, %s" % when, main.build_mode.active)
		var row = qa.node("Row_" + Pad.KIND)
		note("Developed city %s: %s; stage %s; launch pad %s; people %d; generators %d" % [when, _tech(), main.sim.colony.tech.sandbox,
			"no row" if row == null else "LOCKED '%s'" % main.build_mode.dock._lock_of(Pad.KIND) if main.build_mode.dock.is_locked(Pad.KIND) else "open",
			main.sim.colony.population(), _count(GEN)])
		check("the launch pad can be picked, %s" % when, row != null and not main.build_mode.dock.is_locked(Pad.KIND))
		if when == "as it starts":
			check("a launch pad stands", _count(Pad.KIND) == 1)
		await qa.shot("21-city-%s" % ("before" if when == "as it starts" else "after"))
		await qa.tap(KEY_1)
		await qa.wait(0.6)
	finished = check("the city was looked at", true)

func _run() -> void:
	await process_frame
	if city:
		await _city()
	else:
		await _walk()
	await _end()
