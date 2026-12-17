extends SceneTree
## Lane navy-n8: frame time of the Developed city (sim/dev_city.gd) with the Army screen closed and open (Recruit tab,
## where the Ships section lives), vsync off and no fps cap. Runs on the lane and on its base commit (copied in by
## tools/qa/cloud_navy_ui_bench.sh), only through calls both have. 6 blocks of 3 s: closed / open / closed / ...
## Prints "NAVYBENCH <tag> <block>_<closed|open> mean_ms=.. p50=.. p95=.. frames=.." per block and
## "NAVYBENCH <tag> closed|open ..." over all blocks of that kind.
##   godot --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/navy_ui_bench.gd -- --no-title --tag=lane

const Defs = preload("res://sim/defs.gd")
const DevBuild = preload("res://game/dev_build.gd")

const SEED := 4242
const BLOCK_S := 3.0
const BLOCKS := 6

var main
var tag := "x"
var _t := 0.0
var _step := 0
var _block := 0
var _ms: Array = []
var _by := {"closed": [], "open": []}

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--tag="):
			tag = a.substr(6)
	DevBuild.force_dev_starts = true
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _hall(c) -> Vector2i:
	for b in c.buildings:
		if String(b.kind) == "town_hall":
			return Vector2i(int(b.x) + 1, int(b.y) + 1)
	return c.home

func _stats(ms: Array) -> String:
	if ms.is_empty():
		return "frames=0"
	var s := ms.duplicate()
	s.sort()
	var sum := 0.0
	for v in s:
		sum += float(v)
	return "mean_ms=%.2f p50=%.2f p95=%.2f frames=%d" % [sum / s.size(), s[s.size() / 2], s[int(s.size() * 0.95)], s.size()]

func _kind() -> String:
	return "open" if _block % 2 == 1 else "closed"

func _start_block() -> void:
	_ms = []
	var scr = main.army_screen
	if scr == null:
		return
	if _kind() == "open":
		if not scr.is_open():
			scr.open(main.sim)
		scr.show_tab(0)                # T_RECRUIT (first in the tab enum on both trees)
	elif scr.is_open():
		scr.close()

func _process(d: float) -> bool:
	_t += d
	if _step == 0 and _t > 3.0:
		var meta: Dictionary = main.world_store.create_world("Bench city", SEED, Defs.Difficulty.CHILL, "")
		meta["dev_start"] = "city"
		main.world_store.save_meta(meta)
		var err: String = main._land_new_world(String(meta.id))
		if main.title != null:
			main.title.visible = false
		main.mouse_override = Vector2(-4000, -4000)
		var s = main.sim
		var t := _hall(s.colony)
		s.hero_x = posmod(t.x, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
		s.hero_y = t.y * Defs.SUB + Defs.SUB / 2
		s.prev_x = s.hero_x
		s.prev_y = s.hero_y
		main._set_zoom(1.0)
		main._reset_view()
		print("NAVYBENCH %s land err='%s' window=%s army_screen=%s" % [tag, err, root.get_window().size, main.army_screen != null])
		_step = 1
		_t = 0.0
	elif _step == 1 and _t > 3.0:      # warm-up done: uncap
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		Engine.max_fps = 0
		_step = 2
		_t = 0.0
		_start_block()
	elif _step == 2:
		_ms.append(d * 1000.0)
		Engine.max_fps = 0
		if _t >= BLOCK_S:
			var k := _kind()
			print("NAVYBENCH %s %d_%s open=%s %s" % [tag, _block, k, main.army_screen != null and main.army_screen.is_open(), _stats(_ms)])
			(_by[k] as Array).append_array(_ms)
			_block += 1
			if _block >= BLOCKS:
				for kk in ["closed", "open"]:
					print("NAVYBENCH %s %s %s" % [tag, kk, _stats(_by[kk])])
				return true
			_t = 0.0
			_start_block()
	return false
