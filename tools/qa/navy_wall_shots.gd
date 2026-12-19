extends SceneTree
## navy-n5 step 2b proof shots: the three navy defence pieces (Walls 10 aa_gun, 11 coastal_gun, 12 radar_post) drawn
## by the running game (main.tscn, game/army_view.gd: MOD_DEFS cells 42-47; before navy-n5 they fell back to the
## landmine cell). Pattern of tools/qa/ship_view_shots.gd: a fresh CHILL game run 1 minute, a shore painted away from
## home before the view attaches (shot-only edits to the tool's own sim): grass, a sand beach, then sea. The pieces
## go up through the real wall command (Commands.wall -> sim._wall_run, stock topped up for the command): two coastal
## guns on the beach's shore row, then two AA guns and two radar posts inland, an MG nest and an AT gun beside them
## for scale; one of each navy piece knocked under half hp (damage stage 1). A coastal gun inland must be refused
## (the shore rule). Riflemen and a patrol boat for scale. Tech: unlock_all(true) plus the two navy nodes (naval_yards,
## radar_aa), which unlock_all does not cover.
##   godot --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/navy_wall_shots.gd --no-title -- \
##     --out=shots/navy_walls --tag=1280x720
## Writes <out>/navywall_<job>_<tag>.png and (once per run) <out>/navywall_cells_<tag>.png: the view's side-atlas
## cells (mod_image) for bunker .. radar_post, stage 0 over stage 1, x4. Prints "NAVYWALL ..." lines (placements,
## the cell check: each navy cell drawn and unlike the landmine cell) and ONE closing line
## "NAVYWALL SHOTS errors: N" (script errors + setup failures; 0 = good). Cloud: tools/cloud_navy_wall_shots.sh.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Walls = preload("res://sim/army/walls.gd")
const Commands = preload("res://sim/commands.gd")
const Explore = preload("res://sim/explore.gd")

const PRE_TICKS := 60 * Defs.TICK_RATE
const BW := 44                # painted box: grass rows 0..13, sand rows 14..15 (15 = the shore row), sea 16..
const BH := 30
const SHORE := 15
const INLAND := 12
const SETTLE_S := 1.6

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("NAVYWALL error: %s:%d: %s" % [file, line, why if why != "" else code])

var main
var s
var out := "shots/navy_walls"
var tag := "x"
var _errs := Errs.new()
var _t := 0.0
var _boot := true
var _ok := true
var _home := Vector2i.ZERO
var _box := Vector2i(-1, -1)
var _jobs: Array = [
	{"name": "day_1x", "night": false, "zoom": 1.0},
	{"name": "day_zoom", "night": false, "zoom": 2.0},
	{"name": "night_zoom", "night": true, "zoom": 2.0},
]
var _j := -1

func _initialize() -> void:
	OS.add_logger(_errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
	Engine.max_fps = 0
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _process(d: float) -> bool:
	_t += d
	if _boot:
		if _t < 3.0:
			return false
		_boot = false
		_build()
		_cells()
		_next()
		return false
	if _j >= _jobs.size():
		print("NAVYWALL SHOTS errors: %d%s" % [_errs.count + (0 if _ok else 1), "" if _ok else " (setup failed)"])
		return true
	var job: Dictionary = _jobs[_j]
	_light(bool(job.night))
	_centre()
	if _t > SETTLE_S:
		_shot(String(job.name))
		_next()
	return false

# --- world ---------------------------------------------------------------------------------------------------

func _build() -> void:
	s = Sim.new()
	s.new_game(4242)
	s.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	for i in PRE_TICKS:
		s.step()
	_home = s.colony.home
	_box = _find()
	if _box.x < 0 and _box.y < 0:
		return
	_paint()
	s.colony.tech.unlock_all(true)   # the v0.2.1 modern pieces (MG nest, AT gun) ...
	s.colony.tech.unlock("naval_yards")   # ... and the navy pieces' nodes, which unlock_all leaves out
	s.colony.tech.unlock("radar_aa")
	var y_sh := _box.y + SHORE
	var y_in := _box.y + INLAND
	var x0 := _box.x
	_wall(x0 + 14, y_sh, "coastal_gun", true)
	_wall(x0 + 17, y_sh, "coastal_gun", true)
	_wall(x0 + 14, y_in, "aa_gun", true)
	_wall(x0 + 17, y_in, "aa_gun", true)
	_wall(x0 + 20, y_in, "radar_post", true)
	_wall(x0 + 23, y_in, "radar_post", true)
	_wall(x0 + 26, y_in, "mg_nest", true)
	_wall(x0 + 29, y_in, "at_gun", true)
	_wall(x0 + 26, y_in - 5, "coastal_gun", false)   # inland: the shore rule refuses it
	for x in [x0 + 17, x0 + 23]:
		_hurt(x, y_in, 35)
	_hurt(x0 + 17, y_sh, 35)
	var a = s.army
	var sq: int = a.squads.create(AD.Faction.PLAYER)
	for k in 3:
		a.spawn("rifleman", AD.Faction.PLAYER, (x0 + 20 + k) * AD.SUB + AD.SUB / 2, (y_in + 2) * AD.SUB + AD.SUB / 2, sq)
	var bq: int = a.squads.create(AD.Faction.PLAYER)
	var b: int = a.spawn_ship("patrol_boat", AD.Faction.PLAYER, x0 + 23, _box.y + SHORE + 3, bq)
	if b < 0:
		print("NAVYWALL patrol boat refused at %d,%d" % [x0 + 23, _box.y + SHORE + 3])
	main._attach(s)
	var g = s.players[int(main.me)].goals
	if g != null:
		g.dismissed = true
	var al = main.get_node_or_null("Alerts")
	if al != null and "goal_ui" in al and al.goal_ui != null:
		al.goal_ui.refresh()
	if "wp_markers" in main and main.wp_markers != null:
		main.wp_markers.visible = false
	main.set_hand("")
	main.mouse_override = Vector2(-4000, -4000)
	_sight()
	print("NAVYWALL world tag=%s tick %d home %s box %s (%dx%d) wall pieces %d" % [tag, s.tick, _home, _box, BW, BH,
		s.colony.walls.size()])

## Places `kind` on one tile through the real wall command; `want` = expected to stand. Logs either way.
func _wall(x: int, y: int, kind: String, want: bool) -> void:
	var keep = s.colony.stock
	var st = keep.duplicate()
	for i in st.size():
		st[i] = maxi(int(st[i]), 5000)
	s.colony.stock = st
	s.events.clear()   # view-only (never saved or hashed), capped at 20: start empty so this command's lines show
	s.event_to.clear()
	s.enqueue(Commands.wall(s.tick, posmod(x, Defs.WORLD_W), y, posmod(x, Defs.WORLD_W), y, kind))
	s.apply_due()
	s.colony.stock = keep
	var k: int = s.colony.walls.kind_at(posmod(x, Defs.WORLD_W), y)
	var got := k >= 0 and Walls.kind_name(k) == kind
	var msg := " | ".join(PackedStringArray(s.events)) if s.events.size() > 0 else "-"
	print("NAVYWALL place %s at +%d,+%d shore=%s -> %s (want %s) events: %s" % [kind, x - _box.x, y - _box.y,
		s.shore_tile(posmod(x, Defs.WORLD_W), y), "placed" if got else "refused", "placed" if want else "refused", msg])
	if got != want:
		_ok = false

func _hurt(x: int, y: int, pct: int) -> void:
	var w = s.colony.walls
	var tx := posmod(x, Defs.WORLD_W)
	if w.piece_at(tx, y) < 0:
		print("NAVYWALL no piece at %d,%d to damage" % [tx, y])
		_ok = false
		return
	var hm: int = w.hpmax_at(tx, y)
	w.damage(tx, y, hm - hm * pct / 100)

## Top-left tile of a BW x BH box of passable tiles (no building, no water already) round home. Rings 26..50: the
## pieces sit at most 12 tiles from the box centre and walls stay within COLONY_RADIUS (64) of home (_wall_tile_why).
func _find() -> Vector2i:
	for r in range(26, 51, 2):
		for k in range(-r, r + 1, 2):
			for side in 4:
				var cx := _home.x + (k if side < 2 else (r if side == 2 else -r))
				var cy := _home.y + ((r if side == 0 else -r) if side < 2 else k)
				var bx := cx - BW / 2
				var by := cy - BH / 2
				if by < 4 or by + BH >= Defs.WORLD_H - 4:
					continue
				var bad := false
				for yy in BH:
					for xx in BW:
						if not s.world.passable(posmod(bx + xx, Defs.WORLD_W), by + yy):
							bad = true
							break
					if bad:
						break
				if not bad:
					return Vector2i(bx, by)
	print("NAVYWALL no %dx%d passable box round home" % [BW, BH])
	_ok = false
	return Vector2i(-1, -1)

func _paint() -> void:
	for yy in BH:
		for xx in BW:
			var t := Defs.Terrain.GRASS
			if yy >= SHORE - 1:
				t = Defs.Terrain.SAND
			if yy > SHORE and xx >= 2 and xx < BW - 2 and yy < BH - 2:
				t = Defs.Terrain.WATER
			s.world.set_tile(posmod(_box.x + xx, Defs.WORLD_W), _box.y + yy, t)

## Vision over the box (shot-only: the mapfog is lit by the hero, colonists and buildings only).
func _sight() -> void:
	var ex = s.players[int(main.me)].explore
	if ex == null:
		return
	for yy in [6, BH - 6]:
		for xx in range(6, BW, 14):
			var tx: int = posmod(_box.x + xx, Defs.WORLD_W)
			var ty: int = clampi(_box.y + yy, 0, Defs.WORLD_H - 1)
			ex._move(Vector3i(-1, -1, 0), Vector3i(tx / Explore.CELL, ty / Explore.CELL, Explore.COLONIST_VISION))
	ex._settle(s.world)

func _light(night: bool) -> void:
	s.storm_t = 0
	s.storm_next = s.tick + 30 * 3600
	s.day_time = (Defs.NIGHT_START + 30 * 40) if night else (Defs.DAY_TICKS * 3 / 10)

# --- the view's side atlas ------------------------------------------------------------------------------------

## The cells game/army_view.gd draws defences from: bunker .. radar_post, stage 0 over stage 1, scaled x4. Each navy
## cell must hold pixels and differ from the landmine cell (the old fallback).
func _cells() -> void:
	var AV = load("res://game/army_view.gd")
	var im: Image = AV.mod_image()
	var defs: Array = AV.MOD_DEFS
	var kds := [Walls.BUNKER, Walls.MG_NEST, Walls.AT_GUN, AV.KD_MINE, AV.KD_SPIKE, Walls.AA_GUN, Walls.COASTAL_GUN,
		Walls.RADAR]
	var r0: Rect2 = AV.mod_rect(Walls.BUNKER, 0, 0)
	var cw := int(r0.size.x)
	var ch := int(r0.size.y)
	var sheet := Image.create(defs.size() * (cw + 4) + 4, 2 * (ch + 4) + 4, false, Image.FORMAT_RGBA8)
	sheet.fill(Color(0.55, 0.62, 0.45))
	var mine: Array = [im.get_region(Rect2i(AV.mod_rect(AV.KD_MINE, 0, 0))), im.get_region(Rect2i(AV.mod_rect(AV.KD_MINE, 0, 1)))]
	var rows: Array = []
	for i in defs.size():
		for st in 2:
			var r: Rect2 = AV.mod_rect(kds[i], 0, st)
			var cell := im.get_region(Rect2i(r))
			sheet.blend_rect(cell, Rect2i(Vector2i.ZERO, cell.get_size()), Vector2i(4 + i * (cw + 4), 4 + st * (ch + 4)))
			if i >= 5:
				var px := 0
				for y in cell.get_height():
					for x in cell.get_width():
						if cell.get_pixel(x, y).a > 0.1:
							px += 1
				var same: bool = cell.get_data() == (mine[st] as Image).get_data()
				rows.append("%s s%d cell %d px %d like_mine %s" % [defs[i], st, AV.mod_cell(kds[i], 0, st), px, same])
				if px < 20 or same:
					_ok = false
	sheet.resize(sheet.get_width() * 4, sheet.get_height() * 4, Image.INTERPOLATE_NEAREST)
	var p := out.path_join("navywall_cells_%s.png" % tag)
	sheet.save_png(p)
	print("NAVYWALL cells: %s -> %s" % [" | ".join(rows), p])

# --- camera + shots -------------------------------------------------------------------------------------------

func _next() -> void:
	_j += 1
	_t = 0.0
	if _j >= _jobs.size():
		return
	var job: Dictionary = _jobs[_j]
	_light(bool(job.night))
	_centre()   # first: entering command mode starts its own zoom glide, which the line below cancels
	main.command._z_t = 1.0
	main._set_zoom(float(job.zoom))

func _centre() -> void:
	if _box.x < 0 and _box.y < 0:
		return
	var tp := float(Defs.TILE_PX)
	var f := Vector2(float(_box.x + 21), float(_box.y + 14))
	main.command.centre_on(Vector2(fposmod(f.x, float(Defs.WORLD_W)) * tp + tp * 0.5, f.y * tp + tp * 0.5))

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	var p := out.path_join("navywall_%s_%s.png" % [name, tag])
	img.save_png(p)
	var av = main.get("army_view")
	print("NAVYWALL %s tick %d day_time %d zoom %.2f %dx%d walls %d view %d us -> %s" % [name, s.tick, s.day_time,
		float(main.zoom), img.get_width(), img.get_height(), s.colony.walls.size(), av.last_usec if av != null else -1, p])
