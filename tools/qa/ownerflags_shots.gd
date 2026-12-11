extends SceneTree
## v0.2.1 lane ownerflags (Owen 12-11: "i dont need to see whoe owns each building from here i should just see it if i
## press the building"): the owner marks in the real game (main.tscn). Parts (--part=):
##   city  the dev-only Developed city (citizens on, 120 families) at 1920x1080, zoom 0.5 and 2:
##         of_cit_<z>_normal / _selected (one private building selected) / _owners (O pressed); then the Government
##         Works crew tab at 1280x720 and 1920x1080: gov_crew_<tag>_<h>.png (tag from --tag=, default "after")
##   off   a citizens-off world with 4 family shops and 2 public ones next to the landing (as tools/qa/pennant_shots.gd):
##         of_off_<z>_<case>.png, same zooms and cases
##   gov   only the Works crew tab shots (the "before" run swaps in the base ui/gov_screen.gd first)
## Every shot logs "OF SHOT <name> marks=<buildings with an owner mark>"; the crew tab logs "OF CREW ..." lines and
## "OF CLIP ..." for any label or button outside the window's panel or with its text cut. Ends with "OF DONE".
## Run: tools/qa/cloud_ownerflags_shots.sh

const Defs = preload("res://sim/defs.gd")
const DevBuild = preload("res://game/dev_build.gd")
const ColonyArmy = preload("res://sim/colony_army.gd")
const Colony = preload("res://sim/colony.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")

const SEED := 4242
const ZOOMS := [0.5, 2.0]

var main
var out := "shots"
var part := "city"
var tag := "after"
var _q: Array = []
var _t := 0.0
var _shots := 0
var _sel := 0
var _look := Vector2i.ZERO

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--part="):
			part = a.substr(7)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	if part != "off":
		DevBuild.force_dev_starts = true
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_q.append([0.2, func(): root.get_window().size = Vector2i(1920, 1080)])
	if part == "off":
		_q.append([3.0, func(): _boot(); _off_world()])
		_q.append([5.0, func(): pass])   # the research toast fades
		_views("off")
	else:
		_q.append([3.0, func(): _land()])
		_q.append([3.0, func(): pass])
		if part == "city":
			_views("cit")
		_gov()
	_q.append([0.3, func(): print("OF SHOTS total %d" % _shots); print("OF DONE")])

func _process(d: float) -> bool:
	_t += d
	if _q.is_empty():
		return true
	if _t >= float(_q[0][0]):
		var step: Callable = _q.pop_front()[1]
		_t = 0.0
		step.call()
	return _q.is_empty()

func _views(w: String) -> void:
	for z in ZOOMS:
		var zs := str(z).replace(".", "_")
		_q.append([0.1, func(): main.deselect(); main.colony_view.owners_on = false; _at(z)])
		_q.append([1.5, func(): _shot("of_%s_%s_normal" % [w, zs])])
		_q.append([0.1, func(): main.select_building(_sel)])
		_q.append([1.0, func(): _shot("of_%s_%s_selected" % [w, zs])])
		_q.append([0.1, func(): main.deselect(); main.toggle_owners()])
		_q.append([1.0, func(): _shot("of_%s_%s_owners" % [w, zs])])
	_q.append([0.1, func(): main.toggle_owners(); print("OF owners_on after second O: %s" % main.colony_view.owners_on)])

func _boot() -> void:
	if main.title != null:
		main.title.visible = false
	main.mouse_override = Vector2(-4000, -4000)
	if main.get("landing_laws") != null and main.landing_laws.is_open():
		main.landing_laws.close()
	var sh = main.get("hud_survival")
	if sh != null and sh.has_method("close_help"):
		sh.close_help()

func _land() -> void:
	var meta: Dictionary = main.world_store.create_world("Developed city", SEED, Defs.Difficulty.CHILL, "")
	meta["dev_start"] = "city"
	main.world_store.save_meta(meta)
	var err: String = main._land_new_world(String(meta.id))
	_boot()
	var c = main.sim.colony
	var priv := 0
	for b in c.buildings:
		if int(b.get("own", 0)) > 0:
			priv += 1
	print("OF land err='%s' buildings %d private %d families %d citizens %s" % [err, c.buildings.size(), priv,
		UiApi.family_ids(main.sim).size(), UiApi.on(main.sim)])
	_look = _hall(c)
	_sel = _private_near(c, _look)

func _off_world() -> void:
	var s = main.sim
	var c = s.players[int(main.me)].colony
	print("OF off world citizens %s" % UiApi.on(s))
	for i in c.stock.size():
		c.stock[i] = 8
	if c.get("arms_market") == null:
		ColonyArmy.arms_init(c)
	if c.tech != null:
		c.tech.unlock_all(true)
	var rows := [["smithy", 2, 0, 3], ["smithy", 3, 5, 3], ["smithy", 5, 10, 3],
		["arsenal", 8, 0, 8], ["smithy", 0, 5, 8], ["arsenal", 0, 10, 8]]
	var at := Vector2i(-1, -1)
	for off: Vector2i in Colony._rings(60):
		if _legal(c, c.home.x + off.x, c.home.y + off.y, rows):
			at = Vector2i(c.home.x + off.x, c.home.y + off.y)
			break
	if at.x < 0:
		print("OF off no patch")
		return
	for row in rows:
		var x: int = at.x + int(row[2])
		var y: int = at.y + int(row[3])
		var id: int = c.place_for(String(row[0]), x, y, int(row[1])) if int(row[1]) > 0 else c.place(String(row[0]), x, y)
		if id > 0:
			c.complete(c.building(id))
			if _sel == 0 and int(row[1]) > 0:
				_sel = id
	_look = at + Vector2i(7, 6)
	s.paused = true   # QA only: the town stays as built while shooting
	print("OF off placed at %s, select %d" % [at, _sel])

static func _legal(c, x: int, y: int, rows: Array) -> bool:
	for row in rows:
		if c.placement_error(String(row[0]), x + int(row[2]), y + int(row[3])) != "":
			return false
	return true

func _at(zoom: float) -> void:
	var s = main.sim
	s.hero_x = posmod(_look.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = _look.y * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	main._set_zoom(zoom)
	main._reset_view()

func _hall(c) -> Vector2i:
	for b in c.buildings:
		if String(b.kind) == "town_hall":
			return Vector2i(int(b.x) + 1, int(b.y) + 1)
	return c.home

func _private_near(c, h: Vector2i) -> int:
	var best := 0
	var bd := 1 << 30
	for b in c.buildings:
		if int(b.get("own", 0)) <= 0 or not b.done or String(b.kind) in ["house", "stone_house", "shelter"]:
			continue
		var d: int = (Vector2i(int(b.x), int(b.y)) - h).length_squared()
		if d < bd:
			bd = d
			best = int(b.id)
	print("OF select private %d" % best)
	return best

## Buildings that show an owner mark now: citizens on = citizen_view's flag / pin / pole; off = colony_view's pennant.
func _marks() -> String:
	var cv = main.get_node_or_null("CitizenLabels/CitizenView")
	var n := 0
	var ids: Array = []
	if cv != null and UiApi.on(main.sim):
		for id in cv._builds:
			var rec: Dictionary = cv._builds[id]
			for k in ["flag", "pin", "pole"]:
				if rec.get(k) != null:
					n += 1
					ids.append(id)
					break
	else:
		for id in main.colony_view._bld:
			var e: Dictionary = main.colony_view._bld[id]
			if e.get("pen") != null or e.get("pole") != null:
				n += 1
				ids.append(id)
	return "%d %s" % [n, str(ids.slice(0, 6))]

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	var p := out.path_join("%s.png" % name)
	img.save_png(p)
	_shots += 1
	print("OF SHOT %s %s marks=%s selected=%d owners_on=%s" % [name, img.get_size(), _marks(),
		int(main.colony_view.selected_id), main.colony_view.owners_on])

# --- the Government window's Works crew tab -----------------------------------------------------------------------

func _gov() -> void:
	_q.append([0.1, func(): main.deselect(); _crew_setup()])
	for sz: Vector2i in [Vector2i(1280, 720), Vector2i(1920, 1080)]:
		_q.append([0.1, func(): root.get_window().size = sz])
		_q.append([0.6, func(): _open_gov()])
		_q.append([0.8, func(): _gov_shot(sz)])
	_q.append([0.1, func(): _close_gov()])

func _close_gov() -> void:
	var g = main.cit_ui.gov
	if g.is_open():
		g.close()

func _crew_setup() -> void:
	var s = main.sim
	if not UiApi.on(s):
		print("OF CREW citizens off")
		return
	var cr := UiApi.crew(s)
	print("OF CREW dev city %s" % str(cr))
	if int(cr.get("places", 0)) <= int(cr.slots):
		# QA only: fewer set places than the public buildings' jobs, the case Owen read as "144 of 50"
		s.colony.cit.gov.crew_slots = maxi(1, int(cr.slots) / 3)
		print("OF CREW slots set to %d: %s" % [s.colony.cit.gov.crew_slots, str(UiApi.crew(s))])
	s.paused = true

func _open_gov() -> void:
	var g = main.cit_ui.gov
	if not g.is_open():
		g.open()
	g.show_tab("crew")
	g.refresh()

func _gov_shot(sz: Vector2i) -> void:
	var g = main.cit_ui.gov
	g.refresh()
	var name := "gov_crew_%s_%d" % [tag, sz.y]
	var img: Image = root.get_texture().get_image()
	img.save_png(out.path_join("%s.png" % name))
	_shots += 1
	print("OF SHOT %s %s" % [name, img.get_size()])
	var st = g.get("crew_status")
	print("OF CREW status '%s'" % (st.text if st != null else "?"))
	print("OF CREW footer '%s'" % String(g.status_label.text))
	var panel: Control = null
	for n in g.root.find_children("*", "PanelContainer", true, false):
		if (n as Control).is_visible_in_tree() and (panel == null or n.get_global_rect().get_area() > panel.get_global_rect().get_area()):
			panel = n
	var pr: Rect2 = panel.get_global_rect() if panel != null else Rect2(Vector2.ZERO, Vector2(sz))
	print("OF CREW panel %s" % pr)
	for nm in ["CrewPlacesHead", "CrewFireAll", "PayUp", "CrewStatus", "Roster"]:
		var c: Control = g.root.find_child(nm, true, false)
		if c != null:
			print("OF CREW %s %s" % [nm, c.get_global_rect()])
	var cut := 0
	for n in g.root.find_children("*", "Control", true, false):
		var c: Control = n
		if not c.is_visible_in_tree() or not (c is Label or c is Button):
			continue
		var r := c.get_global_rect()
		var why := ""
		if r.position.x < pr.position.x - 0.5 or r.end.x > pr.end.x + 0.5:
			why = "outside the panel"
		elif c is Label and (c as Label).clip_text and (c as Label).text != "":
			var f: Font = c.get_theme_font(&"font")
			var w: float = f.get_string_size((c as Label).text, HORIZONTAL_ALIGNMENT_LEFT, -1,
				c.get_theme_font_size(&"font_size")).x
			if w > r.size.x + 1.0:
				why = "text cut (%.0f > %.0f)" % [w, r.size.x]
		if why != "":
			cut += 1
			if cut <= 12:
				print("OF CLIP %s '%s' %s %s" % [c.name, String(c.get("text")).left(40), r, why])
	print("OF CREW clipped %d at %s" % [cut, sz])
