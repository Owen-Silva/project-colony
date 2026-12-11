extends SceneTree
## Lane world-fog: proof shots, the chunk-coverage check and the benches of game/world_fog.gd + the army vision
## (sim/explore.gd). Cloud: tools/cloud_world_fog.sh (Linux + xvfb + llvmpipe). Runs on base f4703064 too (copied
## into a clone for the A/B), so it preloads nothing from the lane: the fog is main.get("world_fog") (null there).
##   shots:  godot --path . --resolution 1366x768 -s tools/world_fog_tool.gd -- --no-title --shots --out=shots --tag=1366x768
##   view:   godot --path . --resolution 1920x1080 -s tools/world_fog_tool.gd -- --no-title --view=1|0.25 [--secs=12] [--tag=A]
##   tick:   godot --headless --path . -s tools/world_fog_tool.gd -- --tick [--ticks=3600] [--tag=A]
## World: seed 4242 (--wseed), Chill, PRE_TICKS stepped headless.
## Shots (each: "WFT SHOT <png> zoom=.. view_tiles=..x.. fog_us=.. rects=.."): the fog edge at 0.25x and 1x (the free
## camera, command mode, centred on my explored land's east edge), a squad of my militia 90 tiles east of the hero in
## freshly revealed land (1x, 0.5x), and the same 0.25x view with the fog hidden (what the fog covers). Before every
## shot: "WFT CHUNKS zoom=.. need=N missing=N on_screen_missing=N" = chunks of the renderer's own range not built
## yet; then a fast pan at 0.25x prints the worst on-screen missing count over the pan ("WFT PAN ...").
## View bench: the hero walks east (1.5 tiles/s at 1x, 6 at 0.25x) at a fixed zoom; frame ms = wall time between
## SceneTree _process calls (vsync off, max_fps 0; software GL in the cloud: GPU fill, ignore the absolute ms);
## fog us = world_fog.last_usec (update_view + _draw, CPU). "WFT VIEW tag=.. zoom=.. frames=N avg_ms=.. p99_ms=..
## fog_us=.. fog_p99_us=.. fog_worst_us=.."
## Tick bench: the army-view "big" case (600 of my militia vs 600 bandit thugs, squads of 12, engaging) at ring 12..60
## round home, then `ticks` sim steps timed: Sim.step and Sim.prof slot 6 (explore + civs + orders + families).
## "WFT TICK tag=.. units=N ticks=N step_us=.. step_p99=.. slot6_us=.. slot6_p99=.. army_src=N"

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const AD = preload("res://sim/army/army_defs.gd")

const PRE_TICKS := 2 * 60 * Defs.TICK_RATE

var main
var s
var mode := ""
var tag := "x"
var out := "shots"
var wseed := 4242
var secs := 12.0
var vz := 1.0
var ticks := 3600
var march := false
var _t := 0.0
var _boot := true
var _phase := 0
var _last := 0
var _frames := PackedFloat64Array()
var _fog := PackedFloat64Array()
var _x0 := 0
var _steps: Array = []          # shots: [callable, wait seconds]
var _si := 0
var _wait := 0.0
var _pan_worst := 0
var _pan_need := 0
var fogm := "cache"
var _parts := {}                # view bench: part -> PackedFloat64Array of per-frame us (world_fog.us_*)
var _bt0 := 0
var _bd0 := 0
var _btl := 0                   # view bench: bake_texels at the last frame (per-frame texels)
var _worst := []                # view bench: [fog us, plan, paint, blit, texels] of the worst fog frame

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a == "--shots":
			mode = "shots"
		elif a == "--tick":
			mode = "tick"
		elif a == "--march":             # tick bench variant: both blocks are my militia, walking (every unit a live source)
			march = true
		elif a.begins_with("--view="):
			mode = "view"
			vz = a.substr(7).to_float()
		elif a.begins_with("--fog="):          # view bench: cache (default) | noblit (bake, no blit) | direct | off (hidden)
			fogm = a.substr(6)
		elif a.begins_with("--tag="):
			tag = a.substr(6)
		elif a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--wseed="):
			wseed = a.substr(8).to_int()
		elif a.begins_with("--secs="):
			secs = a.substr(7).to_float()
		elif a.begins_with("--ticks="):
			ticks = a.substr(8).to_int()
	if mode == "tick":
		_tick_bench()
		quit()
		return
	Engine.max_fps = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)

func _new_sim():
	var n = Sim.new()
	n.new_game(wseed)
	n.enqueue({"type": "difficulty", "tick": 0, "value": Defs.Difficulty.CHILL})
	for i in PRE_TICKS:
		n.step()
	return n

func _pass(tx: int, ty: int) -> bool:
	return ty >= 1 and ty < Defs.WORLD_H - 1 and s.world.passable(posmod(tx, Defs.WORLD_W), ty)

## Top-left of a w x h all-passable box on rings rmin..rmax round (cx, cy); (-1, -1) when none.
func _box(cx0: int, cy0: int, w: int, h: int, rmin: int, rmax: int) -> Vector2i:
	for r in range(rmin, rmax + 1, 2):
		for k in range(-r, r + 1, 2):
			for side in 4:
				var cx := cx0 + (k if side < 2 else (r if side == 2 else -r))
				var cy := cy0 + ((r if side == 0 else -r) if side < 2 else k)
				var bx := cx - w / 2
				var by := cy - h / 2
				if by < 2 or by + h >= Defs.WORLD_H - 2:
					continue
				var ok := true
				for yy in h:
					for xx in w:
						if not _pass(bx + xx, by + yy):
							ok = false
							break
					if not ok:
						break
				if ok:
					return Vector2i(bx, by)
	return Vector2i(-1, -1)

# --- Tick bench -------------------------------------------------------------------------------------------------

func _tick_bench() -> void:
	s = _new_sim()
	var h: Vector2i = s.colony.home
	var b := _box(h.x, h.y, 70, 22, 12, 60)
	var units := 0
	if b.x < 0 and b.y < 0:
		b = Vector2i(h.x - 35, h.y - 11)
	var left := []
	var right := []
	for side in 2:
		var x0 := b.x + (0 if side == 0 else 40)
		var placed := 0
		var sq := -1
		var i := 0
		while placed < 600 and i < 30 * 24:
			var tx := x0 + i % 30
			var ty := b.y + i / 30
			i += 1
			if not _pass(tx, ty):
				continue
			var fac: int = AD.Faction.PLAYER if side == 0 or march else AD.Faction.BANDIT
			if placed % 12 == 0:
				sq = s.army.squads.create(fac)
				(left if side == 0 else right).append(sq)
			s.army.spawn("militia" if side == 0 or march else "bandit_thug", fac,
				posmod(tx, Defs.WORLD_W) * AD.SUB + AD.SUB / 2, ty * AD.SUB + AD.SUB / 2, sq)
			placed += 1
			units += 1
	var op: int = AD.Op.MOVE if march else AD.Op.ENGAGE
	for sq in left:
		s.army.set_order(int(sq), op, posmod(b.x + 50, Defs.WORLD_W), b.y + 10)
	for sq in right:
		s.army.set_order(int(sq), op, posmod(b.x + 20, Defs.WORLD_W), b.y + 10)
	Sim.prof_on = true
	var st := PackedInt64Array()
	var s6 := PackedInt64Array()
	for i in ticks:
		if march and i > 0 and i % 900 == 0:   # march: the blocks swap ends again (keeps every unit walking)
			var back := (i / 900) % 2 == 1
			for sq in left:
				s.army.set_order(int(sq), AD.Op.MOVE, posmod(b.x + (10 if back else 50), Defs.WORLD_W), b.y + 10)
			for sq in right:
				s.army.set_order(int(sq), AD.Op.MOVE, posmod(b.x + (60 if back else 20), Defs.WORLD_W), b.y + 10)
		var t0 := Time.get_ticks_usec()
		s.step()
		st.append(Time.get_ticks_usec() - t0)
		s6.append(Sim.prof[6])
		if i % 600 == 0 or i == ticks - 1:   # army sources over the run + my rows by state (is the bench measuring them?)
			var sc = s.explore.get("src_c")
			var by := {}
			for u in s.army.n:
				if s.army.faction[u] == AD.Faction.PLAYER:
					var k: int = s.army.state[u]
					by[k] = int(by.get(k, 0)) + 1
			print("WFT SRC tag=%s tick=%d army_src=%d acting=%s mine_by_state=%s" % [tag, s.tick, sc.size() if sc != null else -1, s.get("_acting"), by])
	var src = s.explore.get("src_c")
	print("WFT TICK tag=%s%s units=%d live=%d ticks=%d step_us=%.1f step_p99=%d slot6_us=%.1f slot6_p99=%d army_src=%d hash=%d" % [
		tag, "/march" if march else "", units, s.army.live, ticks, _mean(st), _pct(st, 0.99), _mean(s6), _pct(s6, 0.99),
		src.size() if src != null else -1, s.state_hash() if s.has_method("state_hash") else 0])

static func _mean(a) -> float:
	var sum := 0.0
	for v in a:
		sum += v
	return sum / maxf(1.0, a.size())

static func _pct(a, p: float):
	var b = a.duplicate()
	b.sort()
	return b[mini(b.size() - 1, int(b.size() * p))] if b.size() > 0 else 0

# --- Windowed: boot -----------------------------------------------------------------------------------------------

func _attach() -> void:
	s = _new_sim()
	main._attach(s)
	main.set_hand("")
	main.mouse_override = Vector2(-4000, -4000)
	_x0 = s.hero_x
	print("WFT world tag=%s seed %d tick %d fog %s" % [tag, wseed, s.tick, main.get("world_fog") != null])

func _quiet() -> void:
	s.storm_t = 0
	s.storm_next = s.tick + 30 * 3600
	s.day_time = Defs.DAY_TICKS * 3 / 10

func _process(d: float) -> bool:
	_t += d
	if _boot:
		if _t < 3.0:
			return false
		_boot = false
		_attach()
		_t = 0.0
		if mode == "shots":
			_plan_shots()
		else:
			main._set_zoom(vz)
			main._reset_view()
		return false
	_quiet()
	if mode == "view":
		return _view_frame(d)
	return _shots_frame(d)

# --- View bench ---------------------------------------------------------------------------------------------------

func _view_frame(_d: float) -> bool:
	var now := Time.get_ticks_usec()
	var wf = main.get("world_fog")
	if _phase == 1 and _last > 0:
		_frames.append((now - _last) / 1000.0)
		if wf != null:
			_fog.append(float(wf.last_usec))
			for k in ["us_reg", "us_plan", "us_paint", "us_blit"]:
				if wf.get(k) != null:
					if not _parts.has(k):
						_parts[k] = PackedFloat64Array()
					_parts[k].append(float(wf.get(k)))
			if wf.get("bake_texels") != null:
				var tx: int = wf.bake_texels - _btl
				_btl = wf.bake_texels
				if _worst.is_empty() or wf.last_usec > _worst[0]:
					_worst = [wf.last_usec, wf.us_plan, wf.us_paint, wf.us_blit, tx]
	_last = now
	if _phase == 0:
		if wf != null:
			match fogm:
				"noblit":
					if wf.get("show_blit") != null:
						wf.show_blit = false
				"direct":
					if wf.get("legacy") != null:
						wf.legacy = true
				"off":
					wf.visible = false
		if _t > 3.0:                                     # warm-up: chunks streamed, fog regions built
			_phase = 1
			_t = 0.0
			if wf != null and wf.get("bake_texels") != null:
				_bt0 = wf.bake_texels
				_bd0 = wf.blit_draws
				_btl = wf.bake_texels
		return false
	var tps := 1.5 / vz
	s.hero_x = int(_x0 + _t * tps * Defs.SUB)
	s.prev_x = s.hero_x
	if _t >= secs:
		var f := _frames.duplicate()
		f.sort()
		var g := _fog.duplicate()
		g.sort()
		print("WFT VIEW tag=%s zoom=%.2f frames=%d avg_ms=%.2f p99_ms=%.2f fog_us=%.1f fog_p99_us=%.0f fog_worst_us=%.0f" % [
			tag, vz, f.size(), _mean(f), _pct(f, 0.99), _mean(g) if g.size() > 0 else -1.0,
			_pct(g, 0.99) if g.size() > 0 else -1.0, g[g.size() - 1] if g.size() > 0 else -1.0])
		if not _parts.is_empty():
			var ln := "WFT PARTS tag=%s zoom=%.2f fog=%s" % [tag, vz, fogm]
			for k in _parts:
				var a: PackedFloat64Array = _parts[k].duplicate()
				a.sort()
				ln += " %s=%.1f/p99=%.0f/max=%.0f" % [k.substr(3), _mean(a), _pct(a, 0.99), a[a.size() - 1]]
			ln += " bake_texels_per_frame=%.0f blit_draws=%d" % [float(wf.bake_texels - _bt0) / maxi(1, f.size()), wf.blit_draws - _bd0]
			print(ln)
		if not _worst.is_empty():
			print("WFT WORST tag=%s zoom=%.2f fog=%s us=%d plan=%d paint=%d blit=%d texels=%d" % [tag, vz, fogm,
				_worst[0], _worst[1], _worst[2], _worst[3], _worst[4]])
		return true
	return false

# --- Shots --------------------------------------------------------------------------------------------------------

## The free camera (command mode) at zoom z, centred on world px p.
func _cam(p: Vector2, z: float) -> void:
	if not main.command.active:
		main.command.enter()
	main.command._z_t = 1.0
	main.command._gliding = false
	main._set_zoom(z)
	main.command._cx = p.x
	main.command._cy = p.y
	main.command._vx = 0.0
	main.command._vy = 0.0

func _hero_px() -> Vector2:
	return Vector2(float(s.hero_x) / Defs.SUB * Defs.TILE_PX, float(s.hero_y) / Defs.SUB * Defs.TILE_PX)

## World px of my explored land's east edge on the hero's row (+ a few tiles), from the fog's box when there is one.
func _east_edge() -> Vector2:
	var wf = main.world_fog
	var b: PackedFloat64Array = wf.explored_box_px()
	var hp := _hero_px()
	var wpx := float(Defs.WORLD_W * Defs.TILE_PX)
	var x1 := b[1] + roundf((hp.x - (b[0] + b[1]) * 0.5) / wpx) * wpx
	return Vector2(x1 - 4.0 * Defs.TILE_PX, hp.y)

func _plan_shots() -> void:
	var edge := func(z: float, name: String):
		_cam(_east_edge(), z)
		_after(1.5, _shot_diff.bind(name))
	_steps = [
		[func(): edge.call(0.25, "edge_025"), 0.0],
		[func(): edge.call(1.0, "edge_1x"), 0.5],
		[func(): _army(), 0.5],
		[func(): _cam(_army_px, 1.0), 2.0],
		[_shot_diff.bind("army_1x"), 0.0],
		[func(): _cam(_army_px, 0.5), 1.5],
		[_shot_diff.bind("army_05"), 0.0],
		[func(): _cam(_hero_px(), 0.25), 2.0],
		[func(): main.world_fog.visible = false, 0.2],
		[func(): _shot("nofog_025"), 0.0],
		[func(): _pan_start(), 0.0],
		[func(): _pan_end(), 4.0],
		[func(): _diff("pan_025"), 0.0],
		[func(): _done(), 0.0],
	]
	_si = 0
	_wait = 0.5

var _pending: Callable
var _pend_t := -1.0
var _pend_f := 0                 # frames the pending call also waits (slow software-GL frames: time alone is too few)
var _army_px := Vector2.ZERO
var _panning := false

func _after(w: float, f: Callable) -> void:
	_pending = f
	_pend_t = w
	_pend_f = Engine.get_process_frames() + (1 if w <= 0.0 else 3)

func _shots_frame(d: float) -> bool:
	if _panning:
		main.command._cx += 48.0 * Defs.TILE_PX * d    # 48 world tiles/s (a fast edge-scroll at 0.25x), unclamped
		var c := _chunks()
		_pan_worst = maxi(_pan_worst, c[2])
		_pan_need = c[0]
	if _pend_t >= 0.0:
		_pend_t -= d
		if _pend_t < 0.0 and Engine.get_process_frames() >= _pend_f:
			_pend_t = -1.0
			_pending.call()
		return false
	_wait -= d
	if _wait > 0.0:
		return false
	if _si >= _steps.size():
		return true
	var st: Array = _steps[_si]
	_si += 1
	st[0].call()
	_wait = float(st[1])
	return _si > _steps.size()

func _army() -> void:
	var hp := _hero_px()
	var tx := int(hp.x / Defs.TILE_PX) + 90
	var ty := int(hp.y / Defs.TILE_PX)
	var b := _box(tx, ty, 4, 3, 0, 30)
	if b.x < 0 and b.y < 0:
		b = Vector2i(tx, ty)
	var sq: int = s.army.squads.create(AD.Faction.PLAYER)
	for i in 12:
		s.army.spawn("militia", AD.Faction.PLAYER, posmod(b.x + i % 4, Defs.WORLD_W) * AD.SUB + AD.SUB / 2,
			(b.y + i / 4) * AD.SUB + AD.SUB / 2, sq)
	s.explore.reveal_now(s)
	_army_px = Vector2((b.x + 2) * Defs.TILE_PX, (b.y + 1.5) * Defs.TILE_PX)
	print("WFT ARMY squad %d at %s, 90 tiles east of the hero; src_c %d" % [sq, b, s.explore.src_c.size()])

## [need, missing, on-screen missing]: chunks of the renderer's own range (update_view's x0..x1, y0..y1).
func _chunks() -> Array:
	var ch = main.chunks
	var vs: Vector2 = main.get_viewport().get_visible_rect().size / float(main.zoom)
	var cpx: float = ch.CHUNK_PX
	var c: Vector2 = main.camera.position + Vector2(ch.origin_x, ch.origin_y)
	var half := vs * 0.5
	var x0 := floori((c.x - half.x) / cpx) - 1
	var x1 := floori((c.x + half.x) / cpx) + 1
	var y0 := maxi(floori((c.y - half.y) / cpx) - 1, 0)
	var y1 := mini(floori((c.y + half.y) / cpx) + 1, Defs.WORLD_HEIGHT_CHUNKS - 1)
	var need := 0
	var miss := 0
	var onm := 0
	var view := Rect2(c - half, vs)
	for cy in range(y0, y1 + 1):
		for cx in range(x0, x1 + 1):
			need += 1
			if not ch._live.has(Vector2i(cx, cy)):
				miss += 1
				if view.intersects(Rect2(cx * cpx, cy * cpx, cpx, cpx)):
					onm += 1
	return [need, miss, onm]

func _shot(name: String) -> void:
	var c := _chunks()
	var vs: Vector2 = main.get_viewport().get_visible_rect().size / float(main.zoom) / Defs.TILE_PX
	print("WFT CHUNKS tag=%s shot=%s zoom=%.2f need=%d missing=%d on_screen_missing=%d" % [tag, name, main.zoom, c[0], c[1], c[2]])
	var img: Image = root.get_texture().get_image()
	DirAccess.make_dir_recursive_absolute(out)
	var p := "%s/wf_%s_%s.png" % [out, tag, name]
	img.save_png(p)
	var wf = main.world_fog
	print("WFT SHOT %s zoom=%.2f view_tiles=%dx%d fog_us=%d rects=%d" % [p, main.zoom, int(vs.x), int(vs.y), wf.last_usec, wf.get("rects") if wf.get("rects") != null else -1])

func _pan_start() -> void:
	main.world_fog.visible = true
	_cam(_hero_px(), 0.25)
	_pan_worst = 0
	_panning = true

func _pan_end() -> void:
	_panning = false
	print("WFT PAN tag=%s zoom=0.25 4 s at 48 tiles/s: need=%d worst_on_screen_missing=%d" % [tag, _pan_need, _pan_worst])

func _done() -> void:
	print("WFT SHOTS done tag=%s" % tag)

## Lane world-fog2: the block cache against the direct draw, everything but the fog hidden: L1 (direct), C (cache),
## L2 (direct again: what moved on its own). "WFT DIFF ... <pair>=<pixels differing>/<of them by more than 8>/<max>".
var _d_name := ""
var _d_hid := []
var _d_l1: Image
var _d_c: Image
var _d_c0: Image
var _d_bakes := 0

func _shot_diff(name: String) -> void:
	_shot(name)
	_diff(name)

func _diff(name: String) -> void:
	var wf = main.world_fog
	if wf.get("legacy") == null:
		print("WFT DIFF tag=%s shot=%s skipped (no cache)" % [tag, name])
		return
	_d_name = name
	_d_hid = []
	for c in main.world_root.get_children():
		if c != wf and c is CanvasItem and c.visible:
			c.visible = false
			_d_hid.append(c)
	for c in root.find_children("*", "CanvasLayer", true, false):
		if c.visible:
			c.visible = false
			_d_hid.append(c)
	wf.legacy = true
	_after(0.4, _diff_l1)

func _diff_l1() -> void:
	_d_l1 = root.get_texture().get_image()
	main.world_fog.legacy = false
	_after(0.0, _diff_c0)

## The first frame the cache shows after the switch (it re-bakes from nothing): a one-frame-stale cache shows here.
func _diff_c0() -> void:
	_d_c0 = root.get_texture().get_image()
	_after(0.4, _diff_c)

func _diff_c() -> void:
	_d_c = root.get_texture().get_image()
	_d_bakes = main.world_fog.bakes
	main.world_fog.legacy = true
	_after(0.4, _diff_l2)

func _diff_l2() -> void:
	var l2: Image = root.get_texture().get_image()
	main.world_fog.legacy = false
	for n in _d_hid:
		n.visible = true
	_d_hid = []
	var a := _ndiff(_d_l1, _d_c)
	var b := _ndiff(_d_c, l2)
	var c := _ndiff(_d_l1, l2)
	var f := _ndiff(_d_l1, _d_c0)
	print("WFT DIFF tag=%s shot=%s l1_c=%d/%d/%d c_l2=%d/%d/%d l1_l2=%d/%d/%d l1_c0=%d/%d/%d bakes=%d" % [tag, _d_name,
		a[0], a[1], a[2], b[0], b[1], b[2], c[0], c[1], c[2], f[0], f[1], f[2], _d_bakes])
	if _d_name == "edge_1x" or _d_name == "edge_025" or a[1] > 1000 or f[1] > 1000:
		DirAccess.make_dir_recursive_absolute(out)
		if f[1] > 1000:
			_d_c0.save_png("%s/wf_%s_%s_fogC0.png" % [out, tag, _d_name])
		_d_l1.save_png("%s/wf_%s_%s_fogL.png" % [out, tag, _d_name])
		_d_c.save_png("%s/wf_%s_%s_fogC.png" % [out, tag, _d_name])

## [pixels differing, of them by more than 8 in a channel, the largest channel difference] (-1s: sizes differ).
static func _ndiff(a: Image, b: Image) -> Array:
	if a.get_size() != b.get_size():
		return [-1, -1, -1]
	a = a.duplicate()
	b = b.duplicate()
	a.convert(Image.FORMAT_RGB8)
	b.convert(Image.FORMAT_RGB8)
	var da := a.get_data()
	var db := b.get_data()
	var w := a.get_width() * 3
	var n := 0
	var big := 0
	var mx := 0
	for y in a.get_height():
		var o := y * w
		if da.slice(o, o + w) == db.slice(o, o + w):
			continue
		for i in range(o, o + w, 3):
			var d := maxi(absi(da[i] - db[i]), maxi(absi(da[i + 1] - db[i + 1]), absi(da[i + 2] - db[i + 2])))
			if d > 0:
				n += 1
				mx = maxi(mx, d)
				if d > 8:
					big += 1
	return [n, big, mx]
