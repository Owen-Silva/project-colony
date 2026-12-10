extends SceneTree
## Lane army-beasts: checks and sheets for game/art/recipes/army_beasts.gd (cloud: tools/cloud_army_beasts.sh).
##   godot --headless --path . -s tools/army_beasts_shots.gd -- --out=shots/beasts
## Per kind: anim counts (idle 2, walk 4, attack 3, down 1), 48x48 RGBA8, rows 45..47 empty, no stray magenta that is
## not a KEY placeholder, at least one KEY pixel. Tints KEY per team, saves <kind>_t<team>_1x.png / _3x.png strips
## (idle, walk, attack, down left to right) and all_2x.png (every kind, both teams). Prints one "BEASTS kind" line per
## kind (lowest ink row per frame, bbox) and "BEASTS shots: N, errors: E" at the end.

const P = preload("res://game/art/palette.gd")
const RECIPE := "res://game/art/recipes/army_beasts.gd"
const ANIMS := ["idle", "walk", "attack", "down"]
const COUNTS := {"idle": 2, "walk": 4, "attack": 3, "down": 1}
const SHADE := [0.55, 0.72, 0.88, 1.0]
const TEAMS := [Color(0.30, 0.55, 0.95), Color(0.90, 0.30, 0.25)]
const PAD := 2

class Errs extends Logger:
	var count := 0
	func _log_error(_f: String, file: String, line: int, code: String, why: String, _e: bool, kind: int,
			_bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_ERROR or kind == ERROR_TYPE_SCRIPT:
			count += 1
			print("BEASTS error: %s:%d: %s" % [file, line, why if why != "" else code])

var _errs := Errs.new()
var _bad := 0
var _shots := 0
var out := "shots/beasts"

func _initialize() -> void:
	OS.add_logger(_errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	_run()
	print("BEASTS shots: %d, errors: %d" % [_shots, _bad + _errs.count])
	quit(1 if _bad + _errs.count > 0 else 0)

func _fail(msg: String) -> void:
	_bad += 1
	print("BEASTS FAIL: " + msg)

func _key_idx(c: Color) -> int:
	if c.a < 0.01 or c.r8 != 255 or c.g8 != 0:
		return -2
	for i in 4:
		if absi(c.b8 - (200 + i * 10)) <= 2:
			return i
	return -1

func _run() -> void:
	var S = load(RECIPE)
	if S == null or not (S as GDScript).can_instantiate():
		_fail("recipe does not load or parse")
		return
	var kinds: Array = S.KINDS
	if kinds != ["rider", "bandit_rider", "brute", "swarmer", "gun_turret", "arc_turret", "dragoon"]:
		_fail("KINDS mismatch: %s" % [kinds])
	if not S.frames("nope").is_empty():
		_fail("unknown kind did not return {}")
	var rows: Array = []
	for kind: String in kinds:
		var t0 := Time.get_ticks_usec()
		var fr: Dictionary = S.frames(kind)
		var ms := (Time.get_ticks_usec() - t0) / 1000.0
		var seq: Array[Image] = []
		for a: String in ANIMS:
			if not fr.has(a):
				_fail("%s: missing anim %s" % [kind, a])
				continue
			var arr: Array = fr[a]
			if arr.size() != COUNTS[a]:
				_fail("%s: %s has %d frames, want %d" % [kind, a, arr.size(), COUNTS[a]])
			for im in arr:
				if not (im is Image):
					_fail("%s: %s frame is not an Image" % [kind, a])
					continue
				seq.append(im)
		var lows: Array = []
		var keys := 0
		var stray := 0
		var x0 := 99
		var x1 := -1
		var y0 := 99
		var distinct := {}
		for i in seq.size():
			var im: Image = seq[i]
			if im.get_width() != 48 or im.get_height() != 48 or im.get_format() != Image.FORMAT_RGBA8:
				_fail("%s frame %d: %dx%d fmt %d" % [kind, i, im.get_width(), im.get_height(), im.get_format()])
				continue
			distinct[hash(im.get_data())] = true
			var low := -1
			for y in 48:
				for x in 48:
					var c := im.get_pixel(x, y)
					if c.a < 0.01:
						continue
					low = y
					x0 = mini(x0, x)
					x1 = maxi(x1, x)
					y0 = mini(y0, y)
					var k := _key_idx(c)
					if k >= 0:
						keys += 1
					elif k == -1:
						stray += 1
					if y >= 45:
						_fail("%s frame %d: pixel at (%d,%d) below row 44" % [kind, i, x, y])
			lows.append(low)
		if keys == 0:
			_fail("%s: no KEY pixels" % kind)
		if stray > 0:
			_fail("%s: %d stray magenta pixels" % [kind, stray])
		print("BEASTS kind %s: %.1f ms, frames %d (distinct %d), lowest rows %s, bbox x %d..%d top %d, key px %d" % [
				kind, ms, seq.size(), distinct.size(), lows, x0, x1, y0, keys])
		for t in 2:
			var tinted: Array[Image] = []
			for im in seq:
				tinted.append(_tint(im, TEAMS[t]))
			var strip := _strip(tinted)
			_save(strip, "%s_t%d_1x" % [kind, t])
			var big := strip.duplicate() as Image
			big.resize(strip.get_width() * 3, strip.get_height() * 3, Image.INTERPOLATE_NEAREST)
			_save(big, "%s_t%d_3x" % [kind, t])
			rows.append(strip)
	if rows.is_empty():
		return
	var w := 0
	for r: Image in rows:
		w = maxi(w, r.get_width())
	var h: int = rows[0].get_height()
	var all := Image.create(w, h * rows.size(), false, Image.FORMAT_RGBA8)
	all.fill(P.GRASS[2])
	for i in rows.size():
		var r: Image = rows[i]
		all.blit_rect(r, Rect2i(0, 0, r.get_width(), h), Vector2i(0, i * h))
	all.resize(all.get_width() * 2, all.get_height() * 2, Image.INTERPOLATE_NEAREST)
	_save(all, "all_2x")

func _tint(src: Image, team: Color) -> Image:
	var im := src.duplicate() as Image
	for y in 48:
		for x in 48:
			var c := im.get_pixel(x, y)
			var k := _key_idx(c)
			if k >= 0:
				var s: float = SHADE[k]
				im.set_pixel(x, y, Color(team.r * s, team.g * s, team.b * s, c.a))
	return im

func _strip(seq: Array[Image]) -> Image:
	var n := seq.size()
	var im := Image.create(PAD + n * (48 + PAD), 48 + PAD * 2, false, Image.FORMAT_RGBA8)
	im.fill(P.GRASS[2])
	var guide: Color = P.GRASS[1]
	for i in n:
		var ox := PAD + i * (48 + PAD)
		# ground guide: a darker tick under the ground point (24, 42), drawn below the sprite
		for dx in [-3, -2, 2, 3]:
			im.set_pixel(ox + 24 + dx, PAD + 42, guide)
		im.blend_rect(seq[i], Rect2i(0, 0, 48, 48), Vector2i(ox, PAD))
	return im

func _save(im: Image, name: String) -> void:
	var p := out.path_join(name + ".png")
	if im.save_png(p) != OK:
		_fail("could not save " + p)
		return
	_shots += 1
