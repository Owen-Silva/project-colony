extends "res://tools/qa/mp_play2.gd"
## lane join-hitch: does the ground blink or go dark when a friend joins? Three real games (tools/qa/cloud_mp_blink.sh):
## host (a town with buildings), alice (in the world already) and late (joins, leaves, joins again). Around both joins
## every DRAWN frame is kept small, on the two that are playing and on the joiner from her Join press on. The first time
## the host and alice stand still, the second time they walk.
## Writes sheets to LOOK at (<role>_<join>_all: frames spread over the whole time; _near: every frame round the biggest
## change) and counts cells (32 x 18) that leave their look for at most HOLD frames and come back ("blinks").
## control: before the first join each still machine hides its ground for two frames itself; that must be counted.
## calm: 15 s without a join, the base rate (people walk, trees fade). Cells of the minimap are counted apart from the rest.
## solo (its own run): two single player landings, how long the loading picture stays up.

const Bench = preload("res://game/bench.gd")
const SW := 320
const SH := 180
const CX := 32
const CY := 18
const HOLD := 12
const FAR := 0.12          # how far a cell's mean colour goes (0..1) to count
const COLS := 6
const MapV = preload("res://game/map_view.gd")
const Cover = preload("res://game/landing_cover.gd")

var frames: Array = []      # [ms, small Image, cells PackedVector3Array, covered or not playing, cover 0 none / 1 up / 2 fading, objects waiting, map colours waiting, the planet's art still being made]
var rec := false
var calm := [0, 0]          # most cells blinking in one frame without a join: [ground, minimap]
var _mini := {}             # cell -> true: under the minimap

func _grab() -> void:
	if not rec or main == null or frames.size() >= 3000:
		return
	var img: Image = root.get_texture().get_image()
	if img == null or img.is_empty():
		return
	img.convert(Image.FORMAT_RGB8)
	img.resize(SW, SH, Image.INTERPOLATE_BILINEAR)
	var c := img.duplicate() as Image
	c.resize(CX, CY, Image.INTERPOLATE_TRILINEAR)
	var cells := PackedVector3Array()
	for y in CY:
		for x in CX:
			var p := c.get_pixel(x, y)
			cells.append(Vector3(p.r, p.g, p.b))
	var up := 0
	if main.chunks != null:
		for n in main.chunks.get_children():       # not chunks.cover: that lets go of it when it begins to fade
			if n.get_script() == Cover and not n.is_queued_for_deletion() and n.visible:
				up = 2 if n.fading else 1
	var art: bool = main.chunks != null and main.chunks.bake_pending()
	var obj := -1
	if main.chunks != null and main.chunks.get("objects") != null and main.chunks.objects.has_method("pending"):
		obj = main.chunks.objects.pending()
	frames.append([Time.get_ticks_msec(), img, cells, up > 0 or not main.playing, up, obj, MapV._pal_todo.size(), art])

## The cells under the minimap (none while it is hidden).
func _mini_cells() -> Dictionary:
	var d := {}
	var m = main.minimap
	if not (m is Control) or not m.is_visible_in_tree():
		return d
	var v := root.get_visible_rect().size
	var r: Rect2 = m.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, m.size)
	for y in CY:
		for x in CX:
			if r.intersects(Rect2(x * v.x / CX, y * v.y / CY, v.x / CX, v.y / CY)):
				d[y * CX + x] = true
	return d

## How long the loading picture stayed (the last time it was up), the longest frame under it, and what was still to come
## when it began to fade. The renderer's own times tell the making of the art apart from the wait for trees and colours.
func _cover_note(name: String) -> void:
	var z := -1                      # the last frame it was fully up
	for i in frames.size():
		if frames[i][4] == 1:
			z = i
	if z < 0:
		var fades := frames.filter(func(f): return f[4] == 2).size()
		note("COVER %s: %s" % [name, "none" if fades == 0 else "only seen fading, %d frames" % fades])
		return
	if z == frames.size() - 1:
		note("COVER %s: still up at the end" % name)
		return
	var a := z
	while a > 0 and frames[a - 1][4] == 1:
		a -= 1
	var gone := z + 1
	var gap := 0
	var art := gone                  # the first frame under it with the planet's art made: from here it hides plain ground
	for i in range(gone - 1, a - 1, -1):
		gap = maxi(gap, int(frames[i + 1][0]) - int(frames[i][0]))
		if art == i + 1 and not frames[i][7]:
			art = i
	note("COVER %s: up %d ms, %d frames, longest %d ms, %d ms of it after the art was made; the art took %.0f ms, its swap %.0f ms; when it went %d object chunks and %d map colours were waiting" % [
			name, int(frames[gone][0]) - int(frames[a][0]), gone - a, gap, int(frames[gone][0]) - int(frames[art][0]),
			main.chunks.landing_wait_ms, main.chunks.landing_swap_ms, frames[gone][5], frames[gone][6]])

static func _gap(a: Vector3, b: Vector3) -> float:
	var d := (a - b).abs()
	return maxf(d.x, maxf(d.y, d.z))

## The cells that blinked, ground (index 0) and minimap (1) apart: [[in all, the frame with the most, its cells], same]
func _blinks(from: int) -> Array:
	var res := [[0, from, []], [0, from, []]]
	for i in range(from + 1, frames.size() - 1):
		var hit := [[], []]
		for k in CX * CY:
			var was: Vector3 = frames[i - 1][2][k]
			if _gap(was, frames[i][2][k]) < FAR:
				continue
			for j in range(i + 1, mini(i + HOLD + 1, frames.size())):
				if _gap(was, frames[j][2][k]) < FAR * 0.4:
					hit[1 if _mini.has(k) else 0].append(k)
					break
		for q in 2:
			res[q][0] += hit[q].size()
			if hit[q].size() > res[q][2].size():
				res[q][1] = i
				res[q][2] = hit[q]
	return res

static func _places(cells: Array) -> String:
	return " ".join(cells.slice(0, 40).map(func(k): return "%d,%d" % [k % CX, k / CX]))

## The cells that look different some seconds after the picture came up: what changed under the player's eyes.
func _changed(from: int) -> Array:
	var n := [0, 0]
	var to := from
	while to < frames.size() - 1 and int(frames[to][0]) - int(frames[from][0]) < 6000:
		to += 1
	for k in CX * CY:
		if _gap(frames[from][2][k], frames[to][2][k]) >= FAR:
			n[1 if _mini.has(k) else 0] += 1
	return n

func _sheet(name: String, idx: Array, at := -1, cells := []) -> void:
	if idx.is_empty():
		return
	var rows := ceili(float(idx.size()) / COLS)
	var out_img := Image.create(COLS * (SW + 4), rows * (SH + 4), false, Image.FORMAT_RGB8)
	out_img.fill(Color(1, 0, 1))
	for n in idx.size():
		out_img.blit_rect(frames[idx[n]][1], Rect2i(0, 0, SW, SH), Vector2i((n % COLS) * (SW + 4), (n / COLS) * (SH + 4)))
		if idx[n] == at:                 # the counted cells, outlined
			for k: int in cells:
				var c := Vector2i((n % COLS) * (SW + 4) + (k % CX) * 10, (n / COLS) * (SH + 4) + (k / CX) * 10)
				for e in [Rect2i(c, Vector2i(10, 1)), Rect2i(c, Vector2i(1, 10)), Rect2i(c + Vector2i(0, 9), Vector2i(10, 1)), Rect2i(c + Vector2i(9, 0), Vector2i(1, 10))]:
					out_img.fill_rect(e, Color(1, 0, 0))
	out_img.save_png(out.path_join("shots").path_join("blink_%s_%s.png" % [role, name]))
	var t0: int = frames[0][0]
	note("sheet %s: ms %s" % [name, idx.map(func(q): return int(frames[q][0]) - t0)])

func _begin() -> void:
	frames = []
	_mini = {}
	rec = true

## Stops and reports. from = the first frame that counts (the joiner: once the loading picture is gone).
func _end(name: String, still: bool, control := 0) -> void:
	rec = false
	_mini = _mini_cells()
	if role == "late":
		_cover_note(name)
	var from := 0
	if role == "late":
		for i in frames.size():
			if frames[i][3]:
				from = i + 1
	var n := frames.size()
	if not check(name + ": frames kept", "50 or more after the start", "%d of %d" % [n - from, n], n - from >= 50):
		return
	var dark := 1.0
	var dark_at := from
	var gap := 0
	for i in range(from, n):
		var l := 0.0
		for v: Vector3 in frames[i][2]:
			l += (v.x + v.y + v.z) / 3.0
		l /= CX * CY
		if l < dark:
			dark = l
			dark_at = i
		if i > from:
			gap = maxi(gap, int(frames[i][0]) - int(frames[i - 1][0]))
	var b := _blinks(from)
	var g: Array = b[0]
	var mm: Array = b[1]
	note("%s: %d frames, longest %d ms, darkest %.3f at frame %d" % [name, n - from, gap, dark, dark_at - from])
	note("%s: ground blinks %d, most %d cells at frame %d: %s" % [name, g[0], g[2].size(), g[1] - from, _places(g[2])])
	note("%s: minimap (%d cells) blinks %d, most %d cells at frame %d: %s" % [name, _mini.size(), mm[0], mm[2].size(), mm[1] - from, _places(mm[2])])
	var ch := _changed(from)
	note("%s: 6 s after the first frame %d ground cells and %d minimap cells look different" % [name, ch[0], ch[1]])
	if control == 1:
		check(name + ": the hidden ground is seen", "over 200 cells", str(g[0]), int(g[0]) > 200)
	elif control == 2:
		calm = [g[2].size(), mm[2].size()]
	elif still:
		var lim := maxi(12, 2 * int(calm[0]))
		check(name + ": the ground does not blink", "at most %d cells in one frame (%d without a join)" % [lim, calm[0]], str(g[2].size()), g[2].size() <= lim)
		check(name + ": the minimap is there to look at", "over 8 cells", str(_mini.size()), _mini.size() > 8)
		var ml := maxi(3, 2 * int(calm[1]))
		check(name + ": the minimap does not blink", "at most %d cells in one frame (%d without a join)" % [ml, calm[1]], str(mm[2].size()), mm[2].size() <= ml)
	var every: Array = []
	for i in 36:
		every.append(from + i * (n - from - 1) / 35)
	if role == "late":
		every = range(maxi(0, from - 6), from) + every.slice(0, 30)
	if control == 0:
		_sheet(name + "_all", every)
		for q in 2:
			var w: int = b[q][1]
			if not b[q][2].is_empty():
				_sheet(name + ["_ground", "_minimap"][q], range(maxi(0, w - 3), mini(n, w + 9)), w, b[q][2])

func _control() -> void:
	_begin()
	await qa.frames(30)
	main.chunks.visible = false
	await qa.frames(2)
	main.chunks.visible = true
	await qa.frames(40)
	_end("control", true, 1)
	_begin()
	await qa.wait(15.0)
	_end("calm", true, 2)

func _run() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--late="):
			late_s = a.substr(7).to_float()
	Engine.max_fps = 30
	RenderingServer.frame_post_draw.connect(_grab)
	note("start blink role=%s display=%s" % [role, DisplayServer.get_name()])
	await until(func(): return main.title != null and main.title.visible, 30.0)
	await qa.wait(1.0)
	match role:
		"host": await _b_host()
		"alice": await _b_alice()
		"late": await _b_late()
		"solo": await _b_solo()
	_finish()

## Single player: a landing (the planet's art is made), then the same planet again (it is made already).
func _b_solo() -> void:
	for j in [1, 2]:
		_begin()
		main.start_new_game(424242, 0, -1, 2)
		await qa.wait(1.0)
		await until(func(): return main.chunks.cover == null or not is_instance_valid(main.chunks.cover), 60.0)
		await qa.wait(8.0)
		rec = false
		_mini = _mini_cells()
		_cover_note("solo%d" % j)
		var from := 0
		for i in frames.size():
			if frames[i][3]:
				from = i + 1
		if check("solo%d: frames kept" % j, "20 or more", str(frames.size() - from), frames.size() - from >= 20):
			var ch := _changed(from)
			note("solo%d: 6 s after the first frame %d ground cells and %d minimap cells look different" % [j, ch[0], ch[1]])
			_sheet("solo%d" % j, range(maxi(0, from - 6), mini(frames.size(), from + 12)))

## Both that are playing: the picture round each join.
func _watch() -> void:
	await clear_ui()
	await _control()
	flag("ready_" + role)
	for j in [1, 2]:
		if await wait_flag("press_%d" % j, 600.0) == "":
			return
		_begin()
		if j == 2:
			for t in 12:                 # to and fro: ground comes in at the edges while the world is taken over
				await qa.hold_key(KEY_D if t % 2 == 0 else KEY_A, 2.5)
			await wait_flag("seen_2", 120.0)
		else:
			await wait_flag("seen_1", 200.0)
		_end("join%d" % j, j == 1)
		flag("saved_%d_%s" % [j, role])

func _b_host() -> void:
	var code := await _host_start()
	if code == "":
		return
	# a town to look at: built past the wire while nobody else is here
	var wire = main.sim.net_out
	main.sim.net_out = null
	Bench.build_colony(main.sim, 6, 0, ["storage", "shelter", "house", "campfire", "sawmill", "mill", "farm"])
	main.sim.net_out = wire
	note("the host's town: %d buildings" % main.sim.players[0].colony.buildings.size())
	await qa.wait(late_s)
	flag("code", code)
	if await wait_flag("in_alice", 300.0) == "":
		return
	await qa.wait(10.0)
	await _watch()
	await wait_flag("late_done", 300.0)
	note("roster at the end: %s" % roster_names())
	flag("end", "done")

func _b_alice() -> void:
	var code := await wait_code(600.0)
	if code == "" or not await _join_new(code, "Alice"):
		return
	flag("in_alice")
	await qa.wait(10.0)
	await _watch()
	await wait_flag("end", 300.0)

func _b_late() -> void:
	var code := await wait_code(900.0)
	if code == "":
		return
	await wait_flag("ready_host", 600.0)
	await wait_flag("ready_alice", 600.0)
	for j in [1, 2]:
		await go_multiplayer()
		flag("press_%d" % j)
		await qa.wait(1.5)
		_begin()
		var r := await ui_join(code, 90.0)
		if r == "names":
			r = await names_continue("Lata")
		var ok := await until(func(): return main.playing, 120.0)
		check("join %d: she is in" % j, "playing", r, ok)
		if ok:
			await until(func(): return main.chunks.cover == null or not is_instance_valid(main.chunks.cover), 60.0)
			await qa.wait(20.0)
		flag("seen_%d" % j)
		_end("join%d" % j, false)
		await wait_flag("saved_%d_host" % j, 200.0)
		await wait_flag("saved_%d_alice" % j, 200.0)
		if j == 1:
			await clear_ui()
			await leave_game("she leaves")
			await qa.wait(5.0)
	flag("late_done")
