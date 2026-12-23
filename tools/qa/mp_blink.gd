extends "res://tools/qa/mp_play2.gd"
## lane join-hitch: does the ground blink or go dark when a friend joins? Three real games (tools/qa/cloud_mp_blink.sh):
## host (a town with buildings), alice (in the world already) and late (joins, leaves, joins again). Around both joins
## every DRAWN frame is kept small, on the two that are playing and on the joiner from her Join press on. The first time
## the host and alice stand still, the second time they walk.
## Writes sheets to LOOK at (<role>_<join>_all: frames spread over the whole time; _near: every frame round the biggest
## change) and counts cells (32 x 18) that leave their look for at most HOLD frames and come back ("blinks").
## control: before the first join each still machine hides its ground for two frames itself; that must be counted.

const Bench = preload("res://game/bench.gd")
const SW := 320
const SH := 180
const CX := 32
const CY := 18
const HOLD := 12
const FAR := 0.12          # how far a cell's mean colour goes (0..1) to count
const COLS := 6

var frames: Array = []      # [ms, small Image, cells PackedVector3Array, covered]
var rec := false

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
	var cov: bool = main.chunks != null and is_instance_valid(main.chunks.cover) and main.chunks.cover != null
	frames.append([Time.get_ticks_msec(), img, cells, cov or not main.playing])

static func _gap(a: Vector3, b: Vector3) -> float:
	var d := (a - b).abs()
	return maxf(d.x, maxf(d.y, d.z))

## [cells that blinked, the frame with the most of them, how many there]
func _blinks(from: int) -> Array:
	var total := 0
	var worst := from
	var most := 0
	var i := from + 1
	while i < frames.size() - 1:
		var hit := 0
		for k in CX * CY:
			var was: Vector3 = frames[i - 1][2][k]
			if _gap(was, frames[i][2][k]) < FAR:
				continue
			for j in range(i + 1, mini(i + HOLD + 1, frames.size())):
				if _gap(was, frames[j][2][k]) < FAR * 0.4:
					hit += 1
					break
		total += hit
		if hit > most:
			most = hit
			worst = i
		i += 1
	return [total, worst, most]

func _sheet(name: String, idx: Array) -> void:
	if idx.is_empty():
		return
	var rows := ceili(float(idx.size()) / COLS)
	var out_img := Image.create(COLS * (SW + 4), rows * (SH + 4), false, Image.FORMAT_RGB8)
	out_img.fill(Color(1, 0, 1))
	for n in idx.size():
		out_img.blit_rect(frames[idx[n]][1], Rect2i(0, 0, SW, SH), Vector2i((n % COLS) * (SW + 4), (n / COLS) * (SH + 4)))
	out_img.save_png(out.path_join("shots").path_join("blink_%s_%s.png" % [role, name]))
	var t0: int = frames[0][0]
	note("sheet %s: ms %s" % [name, idx.map(func(q): return int(frames[q][0]) - t0)])

func _begin() -> void:
	frames = []
	rec = true

## Stops and reports. from = the first frame that counts (the joiner: once the loading picture is gone).
func _end(name: String, still: bool, control := 0) -> void:
	rec = false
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
	note("%s: %d frames, longest %d ms, darkest %.3f at frame %d, blinks %d (most %d cells at frame %d)" % [name, n - from, gap, dark, dark_at - from, b[0], b[2], b[1] - from])
	if control != 0:
		check(name + ": the hidden ground is seen", "over 200 cells", str(b[0]), int(b[0]) > 200)
	elif still:
		check(name + ": the ground does not blink", "under 12 cells in one frame", str(b[2]), int(b[2]) < 12)
	var every: Array = []
	for i in 36:
		every.append(from + i * (n - from - 1) / 35)
	if role == "late":
		every = range(maxi(0, from - 6), from) + every.slice(0, 30)
	if control == 0:
		_sheet(name + "_all", every)
	var near: Array = range(maxi(0, int(b[1]) - 5), mini(n, int(b[1]) + 13))
	_sheet(name + "_near", near)

func _control() -> void:
	_begin()
	await qa.frames(30)
	main.chunks.visible = false
	await qa.frames(2)
	main.chunks.visible = true
	await qa.frames(40)
	_end("control", true, 1)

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
	_finish()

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
