extends "res://tools/look_shots.gd"
## works-art: a real town with workshops and factories among houses, at noon, dusk and midnight (needs a real renderer).
##   <godot> --path . --rendering-driver opengl3 --resolution 1280x720 --fixed-fps 30 -s tools/works_town_shots.gd -- \
##      --town=<young|mixed> --out=<dir> [--sizes=1280x720,1920x1080] --no-title --seed=77
##   young = every building at the level it is built at; mixed = the i-th building raised to L1 + i % 7 where its lot
##   allows. The town stands around game/bench.gd's scripted colony; the world is paused, camera at 2x zoom.
const TOWN := ["house", "sawmill", "stone_house", "smelter", "house", "bakery", "machine_shop", "house", "weaver",
	"mason", "stone_house", "steel_mill", "mill", "house", "kiln", "cement_works", "house", "glassworks",
	"electronics_plant", "stone_house", "alloy_foundry"]
const LOTS := 42
var town := "young"

func _initialize() -> void:
	seed(77)
	OS.add_logger(cap)
	var sz := "1280x720,1920x1080"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--town="):
			town = a.trim_prefix("--town=")
		elif a.begins_with("--out="):
			out = a.trim_prefix("--out=")
		elif a.begins_with("--sizes="):
			sz = a.trim_prefix("--sizes=")
	for s in sz.split(",", false):
		sizes.append(Vector2i(s.get_slice("x", 0).to_int(), s.get_slice("x", 1).to_int()))
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()

func _run() -> void:
	await _frames(2)
	if main.chunks != null:
		main.chunks.async_gen = false
	await _frames(BOOT)
	var s = main.sim
	Bench.build_colony(s, 12, 0)
	s.step()
	var at := _town(s, s.colony.home + Vector2i(2, 2))
	_hero_to(s, at)
	main.set_hand("")
	main.hud_hidden = true                 # F1: the town, not the menus
	s.paused = true
	main._set_zoom(zoom)
	await _frames(2)
	main.colony_view.levels_view.flush()
	var n := 0
	var times := {"noon": Defs.NIGHT_START / 2, "dusk": Defs.NIGHT_START - 30 * 12,
		"midnight": Defs.NIGHT_START + (Defs.DAY_TICKS - Defs.NIGHT_START) / 2}
	for t: String in times:
		s.day_time = times[t]
		for z: Vector2i in sizes:
			root.size = z
			DisplayServer.window_set_size(z)
			await _frames(SETTLE)
			await RenderingServer.frame_post_draw
			if root.get_texture().get_image().save_png("%s/town_%s_%s_%dx%d.png" % [out, town, t, z.x, z.y]) == OK:
				n += 1
	print("WORKSTOWN END %s shots=%d of %d errors=%d %s" % [town, n, times.size() * sizes.size(), cap.errors, cap.first_err])
	quit(0)

## LOTS finished buildings on the first legal lots round `at`, one tile apart; returns the middle of them.
func _town(s, at: Vector2i) -> Vector2i:
	var c = s.colony
	var Lv = load("res://sim/levels.gd")
	var Cmd = load("res://sim/commands.gd")
	c.tech.levels_switch_on()
	c.tech.sandbox = true
	c.tech.unlock_all(true)
	var kinds := TOWN.filter(func(k): return Defs.has_kind(k))
	var used: Array = []
	var got: Array = []
	var refused := {}
	var sum := Vector2i.ZERO
	for off: Vector2i in load("res://sim/colony.gd")._rings(26):
		var n := used.size()
		if n >= LOTS:
			break
		var p := at + off
		var box := Rect2i(p, Vector2i(3, 3))
		if used.any(func(u): return u.intersects(box.grow(1))):
			continue
		var kind: String = kinds[n % kinds.size()]
		var x := posmod(p.x, Defs.WORLD_W)
		var err: String = c.placement_error(kind, x, p.y)
		if err != "":
			refused[err] = int(refused.get(err, 0)) + 1
			continue
		var id: int = c.place(kind, x, p.y)
		if id == 0:
			continue
		c.debug_complete(id)
		used.append(box)
		sum += p
		var b = c.building(id)
		while town == "mixed" and Lv.lv(b) < 1 + n % 7:
			if Lv.needs_district(String(b.kind), Lv.lv(b) + 1):
				c.set_lv(b, Lv.lv(b) + 1)       # picture hook: the level 7 rule (a tower district) is not what this shows
				continue
			var e: String = Lv.apply_upgrade(c, Cmd.upgrade(s.tick, id, Lv.lv(b) + 1))
			if e != "":
				refused[e] = int(refused.get(e, 0)) + 1
				break
			Lv.finish_upgrade(c, b)
		got.append("%s L%d" % [kind, Lv.lv(b)])
	s.events.clear()
	print("WORKSTOWN %s: %d placed: %s" % [town, used.size(), ", ".join(got)])
	print("WORKSTOWN %s refused: %s; kinds not in this build: %s" % [town, refused, TOWN.filter(func(k): return not Defs.has_kind(k))])
	return sum / maxi(used.size(), 1) + Vector2i(1, 1)
