extends SceneTree
## Stage 3 view screenshots (WINDOWED: needs a real renderer; ~15 s). Builds a small stage 3 colony
## in a fresh sim (no stepping: a still life), then captures:
##   tech_720 / tech_1080          the research tree mid-game (2 done, 1 researching, 2 queued)
##   tech_1080_right               the same tree scrolled sideways to its right end (v0.2.1 modern columns)
##   automation_720 / _1080        a mock building panel with the automation panel: unlocked + locked
##   map_power_720                 the map view zoomed in with the power overlay on
##   map_deposits_720              the map view zoomed out: ore deposits, one used up (dimmed)
##   <console exe> --path . -s tools/s3view_shots.gd -- --out=C:/Users/owens/project-colony-ref/shots/s3view
## Then quits. Visual only; never saves a game.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Power = preload("res://sim/power.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const TechScreen = preload("res://ui/tech_screen.gd")
const AutomationPanel = preload("res://ui/automation_panel.gd")
const MapView = preload("res://game/map_view.gd")
const Art = preload("res://game/art/art.gd")

var out_dir := "user://s3view_shots"
var sim

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out_dir = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out_dir)
	Art.get_set()
	_run.call_deferred()

func _run() -> void:
	sim = Sim.new()
	sim.new_game(4242)
	sim.step()
	var info := _colony()
	await _frames(2)
	# --- tech screen ---
	var tech = sim.colony.tech
	tech.queue.clear()
	tech.current = ""
	tech.done.clear()
	tech.unlock("mining")
	tech.unlock("smelting")
	tech.unlock("work_orders")
	tech.set_current("power")
	tech.points["power"] = 25
	tech.points["roads"] = 10
	tech.queue_add("machining")
	tech.queue_add("wind_power")
	var ts = TechScreen.new()
	root.add_child(ts)
	ts.open(sim)
	ts.hovered = "machining"
	for sz in [Vector2i(1280, 720), Vector2i(1920, 1080)]:
		await _size(sz)
		ts.refresh(sim)
		await _shot("tech_%d" % sz.y)
	# v0.2.1: the 12-column tree scrolled to its right end (the modern military columns), still at 1920x1080
	ts.tree_scroll.scroll_horizontal = 100000
	await _frames(3)
	await _shot("tech_1080_right")
	ts.queue_free()
	# --- automation panel in a mock building panel (two buildings: rules open, rules locked) ---
	var layer := CanvasLayer.new()
	root.add_child(layer)
	var ui := Control.new()
	ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	GameTheme.apply(ui)
	layer.add_child(ui)
	var bg := ColorRect.new()
	bg.color = Color("#4a8a46")
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ui.add_child(bg)
	var row := HBoxContainer.new()
	row.position = Vector2(24, 24)
	GameTheme.set_sep(row, 8)
	ui.add_child(row)
	var sim2 = Sim.new()
	sim2.new_game(4242)
	sim2.step()
	var sm2 := _put(sim2, "smelter", sim2.hero_tile() + Vector2i(5, 5))
	_mock_panel(row, sim, info.smelter, "Smelter (rules researched)")
	_mock_panel(row, sim2, sm2, "Smelter (before Work orders)")
	tech.unlock("logistics")
	sim.colony.auto_assign = true
	info.smelter["target"] = 40
	info.smelter["prio"] = 2
	for sz in [Vector2i(1280, 720), Vector2i(1920, 1080)]:
		await _size(sz)
		for p in row.get_children():
			p.get_meta("auto").refresh(p.get_meta("sim"))
		await _shot("automation_%d" % sz.y)
	layer.queue_free()
	# --- map: power overlay zoomed in, deposits zoomed out ---
	var ml := CanvasLayer.new()
	root.add_child(ml)
	var mv = MapView.new()
	ml.add_child(mv)
	await _size(Vector2i(1280, 720))
	var ctr: Vector2 = info.centre
	mv.open(sim, ctr.x, ctr.y)
	mv.ppt = 8.0
	for i in 60:
		mv.update_frame(0.016)
		if mv.regions.pending.is_empty():
			break
	mv.set_power_overlay(true)
	mv.update_frame(0.016)
	await _frames(2)
	await _shot("map_power_720")
	mv.set_power_overlay(false)
	mv.ppt = 3.0
	mv.update_frame(0.016)
	await _frames(2)
	await _shot("map_deposits_720")
	print("S3VIEW SHOTS done: ", ProjectSettings.globalize_path(out_dir))
	quit(0)

## A stage 3 corner of the colony: a mine on the nearest deposit, smelter, coal generator, poles,
## two machine shops (one wired, one too far: flagged), a turbine, a well, a research hut; the
## nearest other deposit used up. Buildings are dropped in finished (still life, no stepping).
func _colony() -> Dictionary:
	var c = sim.colony
	c.tech.unlock_all(true)
	var ht: Vector2i = sim.hero_tile()
	# explore a wide area so the map has terrain and deposits round the colony
	var wc := Defs.WORLD_WIDTH_CHUNKS
	var hc := Vector2i(ht.x / Defs.CHUNK_SIZE, ht.y / Defs.CHUNK_SIZE)
	for dy in range(-5, 6):
		for dx in range(-8, 9):
			var cy := hc.y + dy
			if cy >= 0 and cy < Defs.WORLD_H / Defs.CHUNK_SIZE:
				sim.explored[cy * wc + posmod(hc.x + dx, wc)] = true
	var deps: Array = sim.world.deposits_in_rect(ht.x - 120, maxi(0, ht.y - 80), 240, 160)
	deps.sort_custom(func(a, b): return Vector2(a.cx - ht.x, a.cy - ht.y).length() < Vector2(b.cx - ht.x, b.cy - ht.y).length())
	var base := ht + Vector2i(4, 4)
	var mine := {}
	if not deps.is_empty():
		var d: Dictionary = deps[0]
		mine = _put(sim, "mine", d.tiles[0])
		mine["ore"] = Defs.DEPOSIT_RES[int(d.kind)]
		mine["dep"] = int(d.id)
		base = Vector2i(d.cx, d.cy) + Vector2i(4, 2)
		if deps.size() > 1:
			c.mined[int(deps[1].id)] = int(deps[1].amount)     # used up: dimmed on the map
	var sm := _put(sim, "smelter", base)
	var gen := _put(sim, "coal_generator", base + Vector2i(4, 0))
	gen["fuel"] = 120
	var p1 := _put(sim, "power_pole", base + Vector2i(7, 3))
	var p2 := _put(sim, "power_pole", base + Vector2i(13, 3))
	var shop := _put(sim, "machine_shop", base + Vector2i(15, 1))
	var tb := _put(sim, "wind_turbine", base + Vector2i(10, 6))
	_put(sim, "machine_shop", base + Vector2i(30, 8))      # out of reach: "no power"
	_put(sim, "well", base + Vector2i(2, 5))
	_put(sim, "research_hut", base + Vector2i(-4, 4))
	shop["workers"] = 2
	gen["workers"] = 1
	gen["pw"] = 10                                         # still life: outputs as a running sim would set them
	tb["pw"] = 2
	var _unused := [p1, p2, tb, mine]
	c.power.refresh(c)
	return {"smelter": sm, "centre": Vector2(base.x + 10, base.y + 4)}

func _put(s, kind: String, at: Vector2i) -> Dictionary:
	var b: Dictionary = s.colony._new_building(kind, at.x, at.y)
	b.done = true
	s.colony._add_building(b)
	return b

func _mock_panel(parent: Control, s, b: Dictionary, title: String) -> void:
	var p := PanelContainer.new()
	p.theme_type_variation = &"GamePanel"
	parent.add_child(p)
	var col := VBoxContainer.new()
	GameTheme.set_sep(col, 3)
	p.add_child(col)
	var t := Label.new()
	t.text = title
	GameTheme.set_font(t, 1)
	col.add_child(t)
	var l := Label.new()
	l.text = "Workers 2 / 2    iron ore + coal -> iron"
	GameTheme.set_font(l, 1)
	col.add_child(l)
	col.add_child(HSeparator.new())
	var ap = AutomationPanel.new()
	col.add_child(ap)
	ap.show_building(s, b.id)
	p.set_meta("auto", ap)
	p.set_meta("sim", s)

func _size(sz: Vector2i) -> void:
	root.size = sz
	await _frames(3)

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img: Image = root.get_texture().get_image()
	var p := out_dir.path_join(name + ".png")
	img.save_png(p)
	print("S3VIEW SHOT ", p, " ", img.get_size())
