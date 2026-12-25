extends SceneTree
## Lane play-1225: which building panels cut the line that says why nothing happens, and Research with long news up.
## Runs on this tree and on v0.3.2's, so it names nothing that is new here (the reason line of small-9: h.get("_why")).
## "P25 <tag> <kind>: cut [...] reason [...]" per building; a line counts as cut when less than 90 % of its height is
## inside the scroll boxes and the window. Staged: the buildings are finished by debug_complete, the news is a fixed text.
## small-9: a kind that is not in the game yet (the electronics plant) is named and passed over; the kiln, cement works and
## glassworks are researched first, and when only the rule "companies build these first" is in the way they are set down by
## hand, which is said. They are also shown in the build menu ("menu_<kind>"). --only=a,b: just those kinds, no more steps.
## --map: the minimap is put back over each open card, as the N key does (a card hides it otherwise). "work:kind": full crew
## and power. Ends with "P25 DONE <tag> shots=N". Run: tools/qa/cloud_small9_shots.sh

const QaLib = preload("res://tools/qa/qa_lib.gd")
const Town = preload("res://tests/test_crew_wage.gd")
const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")
const Spot = preload("res://sim/sandbox.gd")
const LONG := "The town charter is signed. The town's money is the crown. Your families can now earn, spend and save it, and the Economy screen shows where it goes."
const KINDS := ["coal_generator", "smelter", "machine_shop", "glassworks", "cement_works", "electronics_plant", "kiln",
	"wind_turbine", "farm", "mill", "bakery", "sawmill", "quarry", "warehouse", "house"]
const PLANTS := ["glassworks", "cement_works", "kiln"]
const REASONS := ["not connected", "no power", "status", "no ore", "worked out", "nothing left", "waiting", "needs a", "no worker", "stopped"]

var main
var s
var qa
var out := "shots"
var tag := "x"
var only := PackedStringArray()
var map := false

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
		elif a.begins_with("--only="):
			only = a.substr(7).split(",", false)
		elif a == "--map":
			map = true
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	qa = QaLib.new(self, out)
	qa.main = main
	_run.call_deferred()

func say(what: String) -> void:
	print("P25 %s %s" % [tag, what])

func _run() -> void:
	await qa.frames(30)
	s = Town._town(43, true)
	main.prefs.path = "user://p25_prefs.cfg"
	main._attach(s)
	if main.title != null and main.title.visible:
		main.title.visible = false
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.hud_survival.close_help()
	s.paused = true
	s.colony.tech.levels_switch_on()
	s.colony.tech.unlock_all(true)
	for node: String in ["brickmaking", "cement", "glassmaking"]:
		s.colony.tech.done[node] = true
	await qa.wait(2.0)
	for k: String in KINDS:
		if not only.is_empty() and not only.has(k):
			continue
		if PLANTS.has(k):
			await _menu(k)
		var id := _put(k)
		if id > 0:
			await _panel(k, id)
	for k: String in only:                  # "menu:house": just its card in the build menu
		if k.begins_with("menu:"):
			await _menu(k.substr(5))
		elif k.begins_with("red:"):         # "red:mine": its card with every red line: water all round it, worn, on fire
			var bad := _put(k.substr(4))
			if bad > 0:
				_all_red(s.colony.building(bad))
				await _panel("red_" + k.substr(4), bad)
		elif k.begins_with("work:"):
			var good := _put(k.substr(5))
			if good > 0:
				_all_well(s.colony.building(good))
				await _panel("work_" + k.substr(5), good)
	if only.is_empty() or only.has("mines"):
		await _mines()
	if only.is_empty():
		await _research()
	print("P25 DONE %s shots=%d" % [tag, qa.shots.size()])
	quit(0)

func _put(kind: String, as_kind := "") -> int:
	var c = s.colony
	if not Defs.has_kind(kind):
		say("%s: not a building of the game" % kind)
		return 0
	var p: Vector2i = Spot._spot(s, as_kind if as_kind != "" else kind, c.home)
	var by_hand := false
	if p.x < 0 and PLANTS.has(kind) and c.works_refused(kind) != "":
		say("%s: set down by hand, the game says '%s'" % [kind, c.works_refused(kind)])
		p = Spot._spot(s, "smelter", c.home)
		by_hand = true
	if p.x < 0:
		say("%s: no place found, at the town '%s'" % [kind, s.placement_error(kind, c.home.x + 6, c.home.y + 6)])
		return 0
	var id: int = c.place(kind, p.x, p.y) if by_hand else c.place_checked(kind, p.x, p.y)
	if id <= 0:
		say("%s: not placed" % kind)
		return 0
	c.debug_complete(id)
	return id

func _all_well(b: Dictionary) -> void:
	var c = s.colony
	var gen: Dictionary = c._new_building("coal_generator", posmod(int(b.x) - 5, Defs.WORLD_W), int(b.y))
	gen["fuel"] = 1000
	gen.workers = Levels.crew_max(gen)
	for x: Dictionary in [gen, c._new_building("power_pole", posmod(int(b.x) - 1, Defs.WORLD_W), int(b.y))]:
		x.done = true
		c._add_building(x)
	b.workers = Levels.crew_max(b)
	c.power.refresh(c)

func _all_red(b: Dictionary) -> void:
	var c = s.colony
	for y in range(int(b.y) - 1, int(b.y) + int(b.h) + 1):
		for x in range(int(b.x) - 1, int(b.x) + int(b.w) + 1):
			if not Rect2i(int(b.x), int(b.y), int(b.w), int(b.h)).has_point(Vector2i(x, y)):
				c.world.set_tile(x, y, Defs.Terrain.WATER)
	b["wear"] = 90
	b["fire"] = 12
	b["unreach"] = c.tick + 100000

func _panel(name: String, id: int) -> void:
	main.select_building(id)
	await qa.wait(0.8)
	if map and main.minimap != null and not main.minimap.visible:
		main.toggle_minimap()
		await qa.wait(0.8)
	var h = main.hud_colony
	if h.panel == null or not h.panel.is_visible_in_tree():
		say("%s: no panel" % name)
		return
	var box: Rect2 = root.get_visible_rect()
	for r: Control in [h._info_box, h._mid_box]:
		box = box.intersection(r.get_global_rect())
	var cut := []
	var why := []
	for l: Array in _lines(h._info):
		var r: Rect2 = l[1]
		var seen := maxf(0.0, r.intersection(box).size.y) / maxf(1.0, r.size.y) if r.intersects(box) else 0.0
		var pct := int(round(seen * 100.0))
		if pct < 90:
			cut.append("%d%% %s" % [pct, l[0]])
		for w: String in REASONS:
			if w in String(l[0]).to_lower():
				why.append("%d%% %s" % [pct, l[0]])
				break
	var top = h.get("_why")       # small-9: the reason, above everything that scrolls
	if top != null and (top as Label).is_visible_in_tree():
		for l: Array in _lines(top):
			var r: Rect2 = l[1]
			var seen := r.intersection(root.get_visible_rect().intersection(h.panel.get_global_rect())).size.y / maxf(1.0, r.size.y)
			why.append("%d%% top: %s" % [int(round(seen * 100.0)), l[0]])
			if seen < 0.9:
				cut.append("%d%% top: %s" % [int(round(seen * 100.0)), l[0]])
	var alert: Label = h._alert
	say("%s: cut %s | reason %s | red %s | panel %s | map %s | mid %d of %d" % [name, cut, why, alert.text if alert.is_visible_in_tree() else "none", h.panel.get_global_rect(),
		main.minimap != null and main.minimap.is_visible_in_tree(), h._mid_box.size.y, h._mid.size.y])
	await qa.shot("%s_%s" % [tag, name])
	for b: ScrollContainer in [h._mid_box, h._info_box]:      # what scrolls, at its end
		if b.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED and b.get_v_scroll_bar().max_value > b.size.y:
			b.scroll_vertical = int(b.get_v_scroll_bar().max_value)
			await qa.frames(4)
			await qa.shot("%s_%s_end" % [tag, name])
			break
	main.deselect()
	await qa.frames(4)

## The kind in the build menu, the mouse on its tile: name, cost and what is in the way.
func _menu(kind: String) -> void:
	var inv = main.inventory
	inv.open(s)
	await qa.wait(0.6)
	var tile: Control = inv.tiles.get(kind)
	if tile == null:
		say("%s: not in the build menu" % kind)
	else:
		var box: Node = tile.get_parent()
		while box != null and not box is ScrollContainer:
			box = box.get_parent()
		if box != null:
			(box as ScrollContainer).ensure_control_visible(tile)
		await qa.frames(3)
		inv._hover(kind, tile)
		await qa.wait(0.4)
		var words := []
		for l: Node in inv.tip.find_children("*", "Label", true, false):
			if (l as Label).is_visible_in_tree() and (l as Label).text != "":
				words.append((l as Label).text)
		say("menu %s: tip %s %s" % [kind, inv.tip.get_global_rect() if inv.tip.is_visible_in_tree() else "not up", words])
		await qa.shot("%s_menu_%s" % [tag, kind])
	inv.close()
	await qa.frames(4)

## The label's text by the lines it is wrapped into: [text, place on the screen].
func _lines(lab: Label) -> Array:
	var res := []
	if not lab.is_visible_in_tree():
		return res
	var at := lab.get_global_rect().position
	var t := lab.text
	var y := -1.0e9
	for i in t.length():
		var b: Rect2 = lab.get_character_bounds(i)
		if b.size.y <= 0.0 or t[i] == "\n":
			continue
		if absf(b.position.y - y) > 1.0:
			y = b.position.y
			res.append(["", Rect2(at + b.position, b.size)])
		res[-1][0] += t[i]
		res[-1][1] = (res[-1][1] as Rect2).merge(Rect2(at + b.position, b.size))
	return res

func _mines() -> void:
	var c = s.colony
	var dep := {}
	for r: int in [40, 80, 160]:
		for d: Dictionary in c.world.deposits_in_rect(c.home.x - r, c.home.y - r, 2 * r + 1, 2 * r + 1):
			if dep.is_empty() and c.deposit_left(int(d.id)) > 0:
				dep = d
	var id := _put("mine", "sawmill")
	if id <= 0 or dep.is_empty():
		say("mine: deposit %s id %d" % [dep, id])
		return
	c.building(id)["dep"] = int(dep.id)
	await _panel("mine_digs", id)
	c.mined[int(dep.id)] = int(dep.amount)
	c.cit_host.recount_places()
	await _panel("mine_worked_out", id)
	var q := _put("quarry")
	if q > 0:
		c.building(q)["dry"] = 1
		c.cit_host.recount_places()
		await _panel("quarry_worked_out", q)

func _research() -> void:
	main.tech_screen.open(s)
	await qa.wait(0.8)
	await qa.shot("%s_research" % tag)
	main.hud.toast(LONG, [], 600000)
	await qa.wait(0.8)
	var n: Rect2 = main.hud.toast_box.get_global_rect()
	var under := []
	for x: Node in main.tech_screen.find_children("*", "Control", true, false) if main.tech_screen is Node else []:
		if (x is Button or x is Label) and (x as Control).is_visible_in_tree() and n.intersects((x as Control).get_global_rect()):
			under.append("%s '%s'" % [x.get_class(), String(x.get("text")).left(30)])
	say("research with news %s: under it %s" % [n if main.hud.toast_box.is_visible_in_tree() else "not up", under])
	await qa.shot("%s_research_news" % tag)
	main.tech_screen.show_stage(6)
	await qa.wait(0.8)
	await qa.shot("%s_research_stage6_news" % tag)
	main.tech_screen.close()
