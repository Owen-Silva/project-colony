extends "res://tools/look_shots.gd"
## Lane site-030: the page's still pictures of v0.3.0, taken in the running game (main.tscn). Copied into the game's
## tools/ folder by gameshots.sh; never part of the game. --mode=street: five homes along a road, level 1 to 5, each
## raised with the game's own upgrade code. --mode=city: the Developed city start, its buildings raised to level 5 at most.

const Lv = preload("res://sim/levels.gd")
const Cmd = preload("res://sim/commands.gd")
const DevBuild = preload("res://game/dev_build.gd")
const TOP := 5                   # the highest level a normal world has
var mode := "street"

func _initialize() -> void:
	seed(77)
	OS.add_logger(cap)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--mode="):
			mode = a.trim_prefix("--mode=")
		elif a.begins_with("--out="):
			out = a.trim_prefix("--out=")
	DirAccess.make_dir_recursive_absolute(out)
	if mode == "city":
		DevBuild.force_dev_starts = true
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_run.call_deferred()

func _run() -> void:
	await _frames(2)
	if main.chunks != null:
		main.chunks.async_gen = false
	await _frames(60)
	var spots: Array = []
	if mode == "city":
		spots = await _city()
	else:
		spots = _street()
	var s = main.sim
	main.set_hand("")
	main.hud_hidden = true
	main.mouse_override = Vector2(-4000, -4000)
	s.events.clear()
	s.paused = true
	s.day_time = Defs.NIGHT_START / 2
	var n := 0
	for i in spots.size():
		for z: float in [1.0, 1.5, 2.0]:
			_hero_to(s, spots[i])
			main._set_zoom(z)
			main._reset_view()
			await _frames(30)
			main.colony_view.levels_view.flush()
			await _frames(SETTLE)
			await RenderingServer.frame_post_draw
			var p := "%s/%s_%d_z%s.png" % [out, mode, i, z]
			if root.get_texture().get_image().save_png(p) == OK:
				n += 1
	print("SITESHOT END %s shots=%d errors=%d %s" % [mode, n, cap.errors, cap.first_err])
	quit(0)

func _raise(c, b, to: int) -> String:
	while Lv.lv(b) < mini(to, TOP):
		var e: String = Lv.apply_upgrade(c, Cmd.upgrade(main.sim.tick, int(b.id), Lv.lv(b) + 1, int(b.get("own", 0))))
		if e != "":
			return e
		Lv.finish_upgrade(c, b)
	return ""

func _open(c) -> void:
	c.tech.levels_switch_on()
	c.tech.sandbox = true
	c.tech.unlock_all(true)

func _street() -> Array:
	var s = main.sim
	Bench.build_colony(s, 12, 0)
	s.step()
	var c = s.colony
	_open(c)
	var at := Vector2i(-1, -1)
	for off: Vector2i in load("res://sim/colony.gd")._rings(30):
		var p: Vector2i = c.home + off
		var good := true
		for i in 5:
			if c.placement_error("stone_house", posmod(p.x + i * 4, Defs.WORLD_W), p.y) != "":
				good = false
				break
		for i in 21:
			if not good:
				break
			good = Defs.is_passable(c.world.tile(p.x - 1 + i, p.y + 3)) and not c.world.blocked.has(Defs.tkey(p.x - 1 + i, p.y + 3))
		if good:
			at = p
			break
	if at.x == -1:
		print("SITESHOT street: no flat spot")
		return []
	_hero_to(s, at + Vector2i(9, 6))
	s.enqueue(Cmd.road(s.tick, posmod(at.x - 1, Defs.WORLD_W), at.y + 3, posmod(at.x + 19, Defs.WORLD_W), at.y + 3))
	for i in 5:
		s.step()
	for i in 5:
		var x := posmod(at.x + i * 4, Defs.WORLD_W)
		var id: int = c.place("house", x, at.y + 1)
		c.debug_complete(id)
		var b = c.building(id)
		var e: String = _raise(c, b, i + 1) if b != null else "not placed: " + c.placement_error("house", x, at.y + 1)
		if b != null:
			print("SITESHOT home %d: %s L%d at %d,%d %dx%d %s" % [i, Lv.level_name(String(b.kind), Lv.lv(b)), Lv.lv(b), b.x, b.y, b.w, b.h, e])
		else:
			print("SITESHOT home %d: %s" % [i, e])
	print("SITESHOT road under the row: %s" % str(c.is_road(posmod(at.x, Defs.WORLD_W), at.y + 3)))
	return [at + Vector2i(11, 1), at + Vector2i(11, 0), at + Vector2i(7, 1)]   # the hero stands in a gap between two homes

func _city() -> Array:
	var meta: Dictionary = main.world_store.create_world("Developed city", 4242, Defs.Difficulty.CHILL, "")
	meta["dev_start"] = "city"
	main.world_store.save_meta(meta)
	print("SITESHOT city land_err='%s'" % main._land_new_world(String(meta.id)))
	if main.title != null:
		main.title.visible = false
	await _frames(30)
	var s = main.sim
	var c = s.colony
	_open(c)
	var hall: Vector2i = c.home
	for b in c.buildings:
		if String(b.kind) == "town_hall":
			hall = Vector2i(int(b.x) + 1, int(b.y) + 1)
	var count := {}
	var refused := {}
	for b in c.buildings.duplicate():
		if not Lv.has_levels(String(b.kind)):
			continue
		var d: int = Defs.tile_dist(Vector2i(int(b.x), int(b.y)), hall)
		var to := (5 - int(b.id) % 3) if d <= 9 else ((4 - int(b.id) % 3) if d <= 16 else 1 + int(b.id) % 3)
		var e := _raise(c, b, to)
		if e != "":
			refused[e] = int(refused.get(e, 0)) + 1
		count[Lv.lv(b)] = int(count.get(Lv.lv(b), 0)) + 1
	for i in 150:
		s.step()
	print("SITESHOT city levels=%s refused=%s people=%d" % [count, refused, c.agents.size()])
	return [hall, hall + Vector2i(-9, 4), hall + Vector2i(9, -4), hall + Vector2i(0, 9)]
