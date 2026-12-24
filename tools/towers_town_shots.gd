extends "res://tools/works_town_shots.gd"
## towers-t2: a real downtown where L5, L6 and L7 of every family stand together, at noon, dusk and midnight, zoom 0.5, 1 and 2
## (needs a real renderer; tools/cloud_towers_shots.sh TOWN=1).
##   <godot> --path . --rendering-driver opengl3 --resolution 1280x720 --fixed-fps 30 -s tools/towers_town_shots.gd -- \
##      --out=<dir> [--sizes=1280x720,1920x1080] [--zooms=0.5,1,2] [--times=noon,dusk,midnight] --no-title --seed=77
const MIX := ["house", "smelter", "farm", "house", "storage", "sawmill", "coal_generator", "house", "research_hut", "bakery",
	"farm", "house", "electronics_plant", "storage", "ranch", "house", "glassworks", "mine", "steel_mill", "house", "weaver",
	"coal_generator", "mill", "farm", "cement_works", "house", "kiln", "machine_shop", "alloy_foundry", "mason"]
const PLOTS := 54

func _run() -> void:
	var zooms := [0.5, 1.0, 2.0]
	var only: PackedStringArray = []
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--zooms="):
			zooms = Array(a.trim_prefix("--zooms=").split(",")).map(func(z): return String(z).to_float())
		elif a.begins_with("--times="):
			only = a.trim_prefix("--times=").split(",")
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
	main.hud_hidden = true
	s.paused = true
	var n := 0
	var want := 0
	var times := {"noon": Defs.NIGHT_START / 2, "dusk": Defs.NIGHT_START - 30 * 12,
		"midnight": Defs.NIGHT_START + (Defs.DAY_TICKS - Defs.NIGHT_START) / 2}
	for zf: float in zooms:
		main._set_zoom(zf)
		await _frames(4)
		main.colony_view.levels_view.flush()
		for t: String in times:
			if not only.is_empty() and not only.has(t):
				continue
			s.day_time = times[t]
			for z: Vector2i in sizes:
				want += 1
				root.size = z
				DisplayServer.window_set_size(z)
				await _frames(SETTLE)
				main.colony_view.levels_view.flush()
				await RenderingServer.frame_post_draw
				if root.get_texture().get_image().save_png("%s/town_z%s_%s_%dx%d.png" % [out, str(zf).replace(".", ""), t, z.x, z.y]) == OK:
					n += 1
	print("WORKSTOWN END towers shots=%d of %d errors=%d %s" % [n, want, cap.errors, cap.first_err])
	quit(0)

## PLOTS finished buildings on the first legal lots round `at`, two tiles apart: every third L5, L6, L7. Returns the middle.
func _town(s, at: Vector2i) -> Vector2i:
	var c = s.colony
	var Lv = load("res://sim/levels.gd")
	var Cmd = load("res://sim/commands.gd")
	c.tech.levels_switch_on()
	c.tech.sandbox = true
	c.tech.unlock_all(true)
	var kinds := MIX.filter(func(k): return Defs.has_kind(k))
	var used: Array = []
	var got: Array = []
	var refused := {}
	var sum := Vector2i.ZERO
	for off: Vector2i in load("res://sim/colony.gd")._rings(32):
		var n := used.size()
		if n >= PLOTS:
			break
		var p := at + off
		var box := Rect2i(p, Vector2i(3, 3))
		if used.any(func(u): return u.intersects(box.grow(1))):
			continue
		var kind: String = kinds[n % kinds.size()]
		var x := posmod(p.x, Defs.WORLD_W)
		if c.placement_error(kind, x, p.y) != "":
			continue
		var id: int = c.place(kind, x, p.y)
		if id == 0:
			continue
		c.debug_complete(id)
		used.append(box)
		sum += p
		var b = c.building(id)
		var to := 5 + (n + n / kinds.size()) % 3
		while Lv.lv(b) < to:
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
	print("WORKSTOWN towers: %d placed: %s; upgrades refused: %s" % [used.size(), ", ".join(got), refused])
	return sum / maxi(used.size(), 1) + Vector2i(1, 1)
