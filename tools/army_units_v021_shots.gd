extends SceneTree
## Lane v021-art L13: checks and sheets for the v0.2.1 soldiers and bandits in game/art/recipes/army_units.gd, plus the
## dragoon in game/art/recipes/army_beasts.gd (cloud: tools/cloud_army_units_v021.sh).
##   godot --path . -s tools/army_units_v021_shots.gd -- --out=shots/v021
## Per new kind: anim counts (idle 2, walk 4, attack 3, down 1), 48x48 RGBA8, rows 45..47 empty, no stray magenta,
## at least one KEY pixel, bake ms. Identity: every kind that existed at base 99c28194 must bake to the same pixels
## (tools/_base_units.gd / tools/_base_beasts.gd are written by the cloud script from git; skipped if missing).
## Silhouettes: XOR of the idle frame 0 alpha masks (a > 0.5) for every pair of kinds, minimum printed.
## Sheets (KEY tinted blue = t0, red = t1, on grass): <kind>_t<team>_1x / _4x strips (idle, walk, attack, down),
## sheet_t<team>_1x (every new kind + the dragoon + militia, swordsman, rifleman, bandit_thug, one row each),
## lineup_t<team>_1x / _4x (idle frame 0 of the same kinds side by side).
## Prints "V021 shots: N, errors: E" at the end.

const P = preload("res://game/art/palette.gd")
const UNITS := "res://game/art/recipes/army_units.gd"
const BEASTS := "res://game/art/recipes/army_beasts.gd"
const BASE_UNITS := "res://tools/_base_units.gd"
const BASE_BEASTS := "res://tools/_base_beasts.gd"
const NEW := ["axeman", "crossbowman", "rifler", "grenadier", "trooper", "machine_gunner", "sniper", "rocket_soldier",
	"engineer", "bandit_musket", "bandit_bomber", "bandit_gunner"]
const REFS := ["militia", "swordsman", "rifleman", "bandit_thug"]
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
			print("V021 error: %s:%d: %s" % [file, line, why if why != "" else code])

var _errs := Errs.new()
var _bad := 0
var _shots := 0
var out := "shots/v021"

func _initialize() -> void:
	OS.add_logger(_errs)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	_run()
	print("V021 shots: %d, errors: %d" % [_shots, _bad + _errs.count])
	quit(1 if _bad + _errs.count > 0 else 0)

func _fail(msg: String) -> void:
	_bad += 1
	print("V021 FAIL: " + msg)

func _key_idx(c: Color) -> int:
	if c.a < 0.01 or c.r8 != 255 or c.g8 != 0:
		return -2
	for i in 4:
		if absi(c.b8 - (200 + i * 10)) <= 2:
			return i
	return -1

func _load(path: String) -> Variant:
	if not ResourceLoader.exists(path):
		return null
	var s = load(path)
	if s == null or not (s as GDScript).can_instantiate():
		return null
	return s

func _seq(fr: Dictionary) -> Array[Image]:
	var seq: Array[Image] = []
	for a: String in ANIMS:
		for im in fr.get(a, []):
			seq.append(im)
	return seq

func _digest(seq: Array[Image]) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_MD5)
	for im in seq:
		ctx.update(("%dx%d" % [im.get_width(), im.get_height()]).to_utf8_buffer())
		ctx.update(im.get_data())
	return ctx.finish().hex_encode()

func _run() -> void:
	var U = _load(UNITS)
	var B = _load(BEASTS)
	if U == null or B == null:
		_fail("recipe does not load or parse (units %s, beasts %s)" % [U != null, B != null])
		return
	for k: String in NEW:
		if not (U.KINDS as Array).has(k):
			_fail("army_units KINDS is missing " + k)
	if (U.KINDS as Array).has("bandit_technical") or (B.KINDS as Array).has("bandit_technical"):
		_fail("bandit_technical must not be drawn")
	if not (B.KINDS as Array).has("dragoon"):
		_fail("army_beasts KINDS is missing dragoon")
	print("V021 kinds: units %d %s, beasts %d %s" % [U.KINDS.size(), U.KINDS, B.KINDS.size(), B.KINDS])
	# bake everything once (ms per kind), keep the frames
	var baked := {}
	for k: String in U.KINDS:
		var t0 := Time.get_ticks_usec()
		var fr: Dictionary = U.frames(k)
		baked[k] = {"fr": fr, "ms": (Time.get_ticks_usec() - t0) / 1000.0}
	for k: String in B.KINDS:
		var t0 := Time.get_ticks_usec()
		var fr: Dictionary = B.frames(k)
		baked["beast:" + k] = {"fr": fr, "ms": (Time.get_ticks_usec() - t0) / 1000.0}
	_identity(U, B, baked)
	for k: String in NEW + ["beast:dragoon"]:
		_check_kind(k, baked[k])
	_silhouettes(U, B, baked)
	_sheets(baked)

## Every kind present at base must bake to identical frames.
func _identity(U, B, baked: Dictionary) -> void:
	var BU = _load(BASE_UNITS)
	var BB = _load(BASE_BEASTS)
	if BU == null or BB == null:
		print("V021 identity: SKIPPED (base recipes not found: units %s, beasts %s)" % [BU != null, BB != null])
		return
	var same := 0
	var diff := 0
	for k: String in BU.KINDS:
		var a := _digest(_seq(BU.frames(k)))
		var b := _digest(_seq(baked[k]["fr"]))
		print("V021 digest units:%s base %s now %s %s" % [k, a, b, "same" if a == b else "CHANGED"])
		if a == b:
			same += 1
		else:
			diff += 1
			_fail("units:%s changed vs base" % k)
	for k: String in BB.KINDS:
		var a := _digest(_seq(BB.frames(k)))
		var b := _digest(_seq(baked["beast:" + k]["fr"]))
		print("V021 digest beasts:%s base %s now %s %s" % [k, a, b, "same" if a == b else "CHANGED"])
		if a == b:
			same += 1
		else:
			diff += 1
			_fail("beasts:%s changed vs base" % k)
	print("V021 identity: %d same, %d changed (base kinds: units %d, beasts %d)" % [same, diff, BU.KINDS.size(),
		BB.KINDS.size()])

func _check_kind(kind: String, b: Dictionary) -> void:
	var fr: Dictionary = b["fr"]
	var seq: Array[Image] = []
	for a: String in ANIMS:
		if not fr.has(a):
			_fail("%s: missing anim %s" % [kind, a])
			continue
		var arr: Array = fr[a]
		if arr.size() != COUNTS[a]:
			_fail("%s: %s has %d frames, want %d" % [kind, a, arr.size(), COUNTS[a]])
		for im in arr:
			seq.append(im)
	var keys := 0
	var stray := 0
	var x0 := 99
	var x1 := -1
	var y0 := 99
	var distinct := {}
	for i in seq.size():
		var im: Image = seq[i]
		if im.get_width() != 48 or im.get_height() != 48 or im.get_format() != Image.FORMAT_RGBA8:
			_fail("%s frame %d: bad size/format" % [kind, i])
			continue
		distinct[hash(im.get_data())] = true
		for y in 48:
			for x in 48:
				var c := im.get_pixel(x, y)
				if c.a < 0.01:
					continue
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
	if keys == 0:
		_fail("%s: no KEY pixels" % kind)
	if stray > 0:
		_fail("%s: %d stray magenta pixels" % [kind, stray])
	print("V021 kind %s: bake %.1f ms, frames %d (distinct %d), bbox x %d..%d top %d, key px %d" % [kind, b["ms"],
		seq.size(), distinct.size(), x0, x1, y0, keys])

func _mask(im: Image) -> PackedByteArray:
	var m := PackedByteArray()
	m.resize(48 * 48)
	for y in 48:
		for x in 48:
			m[y * 48 + x] = 1 if im.get_pixel(x, y).a > 0.5 else 0
	return m

func _silhouettes(U, B, baked: Dictionary) -> void:
	var names: Array = []
	var masks: Array = []
	for k: String in U.KINDS:
		names.append(k)
		masks.append(_mask(baked[k]["fr"]["idle"][0]))
	for k: String in B.KINDS:
		names.append("beast:" + k)
		masks.append(_mask(baked["beast:" + k]["fr"]["idle"][0]))
	var pairs: Array = []
	for i in names.size():
		for j in range(i + 1, names.size()):
			var a: PackedByteArray = masks[i]
			var b: PackedByteArray = masks[j]
			var d := 0
			for p in a.size():
				if a[p] != b[p]:
					d += 1
			pairs.append([d, names[i], names[j]])
	pairs.sort_custom(func(x, y): return x[0] < y[0])
	var low: Array = []
	for p in pairs.slice(0, 12):
		low.append("%s/%s %d" % [p[1], p[2], p[0]])
	print("V021 silhouettes: %d pairs, min %d; lowest: %s" % [pairs.size(), pairs[0][0], ", ".join(low)])
	var lown: Array = []
	for p in pairs:
		if (NEW.has(p[1]) or NEW.has(p[2]) or p[1] == "beast:dragoon" or p[2] == "beast:dragoon") and lown.size() < 8:
			lown.append("%s/%s %d" % [p[1], p[2], p[0]])
	print("V021 silhouettes (pairs with a new kind), lowest: %s" % ", ".join(lown))

func _sheets(baked: Dictionary) -> void:
	var kinds: Array = NEW + ["beast:dragoon"] + REFS
	for t in 2:
		var rows: Array[Image] = []
		var lineup: Array[Image] = []
		for k: String in kinds:
			var tinted: Array[Image] = []
			for im in _seq(baked[k]["fr"]):
				tinted.append(_tint(im, TEAMS[t]))
			lineup.append(tinted[0])
			var strip := _strip(tinted)
			rows.append(strip)
			if NEW.has(k) or k == "beast:dragoon":
				var nm := k.replace("beast:", "")
				_save(strip, "%s_t%d_1x" % [nm, t])
				_save(_zoom(strip, 4), "%s_t%d_4x" % [nm, t])
		var w := 0
		for r in rows:
			w = maxi(w, r.get_width())
		var h: int = rows[0].get_height()
		var sheet := Image.create(w, h * rows.size(), false, Image.FORMAT_RGBA8)
		sheet.fill(P.GRASS[2])
		for i in rows.size():
			sheet.blit_rect(rows[i], Rect2i(0, 0, rows[i].get_width(), h), Vector2i(0, i * h))
		_save(sheet, "sheet_t%d_1x" % t)
		var line := _strip(lineup)
		_save(line, "lineup_t%d_1x" % t)
		_save(_zoom(line, 4), "lineup_t%d_4x" % t)

func _zoom(src: Image, f: int) -> Image:
	var big := src.duplicate() as Image
	big.resize(src.get_width() * f, src.get_height() * f, Image.INTERPOLATE_NEAREST)
	return big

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
