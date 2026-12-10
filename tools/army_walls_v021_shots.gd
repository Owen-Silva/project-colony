extends SceneTree
## v0.2.1 walls + defences proof shots (lane v021-art-L15): concrete_wall masks x stages beside stone_wall, the
## four modern defences (bunker, mg_nest, at_gun, landmine) at stages 0/1 at 1x on grass and a nearest x4 zoom,
## a rifleman (army_units idle frame 0) for scale, a small field in context, bake ms per sprite kind, the
## silhouette XOR matrix (min pixels) and a pixel-identity check of every pre-v0.2.1 wall sprite against the
## base file (res://tools/_walls_base.gd, fetched by tools/cloud_army_walls_v021.sh; skipped if absent).
##   <godot> --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/army_walls_v021_shots.gd -- --out=shots/walls_v021
## Prints "WALLS V021 shot: name WxH digest" per file and "WALLS V021 shots: N, errors: E".

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const TINTS := [Color(0.30, 0.55, 0.95), Color(0.90, 0.30, 0.25)]
const MIN_XOR := 40   # same N as tests/test_army_walls.gd

var _out := "shots/walls_v021"
var _shots := 0
var _errors := 0
var S
var AU

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="): _out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(_out)
	S = load("res://game/art/recipes/army_walls.gd")
	AU = load("res://game/art/recipes/army_units.gd")
	if S == null or not (S as GDScript).can_instantiate():
		_err("army_walls.gd failed to compile")
	else:
		_base_identity()
		_bake_ms()
		_silhouettes()
		_concrete_sheet()
		_defences()
		_field()
	print("WALLS V021 shots: %d, errors: %d" % [_shots, _errors])
	quit(0 if _errors == 0 else 1)

func _err(msg: String) -> void:
	_errors += 1
	print("WALLS V021 ERROR: " + msg)

func _save(im: Image, name: String) -> void:
	var p := _out.path_join(name + ".png")
	if im.save_png(p) != OK:
		_err("save failed: " + p); return
	_shots += 1
	print("WALLS V021 shot: %s %dx%d %s" % [name, im.get_width(), im.get_height(), Px.digest(im)])

## KEY -> team colour. strict = error on any r255/g0 pixel off the KEY ramp (our sprites); the soldier is not strict.
func _tint(im: Image, tint: Color, what: String, strict: bool = true) -> Image:
	var out := im.duplicate() as Image
	var ramp := [tint * 0.45, tint * 0.72, tint, tint.lerp(P.WHITE, 0.38)]
	for y in im.get_height():
		for x in im.get_width():
			var c := im.get_pixel(x, y)
			if c.a < 0.5 or c.r8 != 255 or c.g8 != 0:
				continue
			var k := [200, 210, 220, 230].find(c.b8)
			if k < 0:
				if strict:
					_err("%s pixel %d,%d r255 g0 b%d off the KEY ramp" % [what, x, y, c.b8]); return out
				continue
			var t: Color = ramp[k]
			t.a = 1.0
			out.set_pixel(x, y, t)
	return out

func _sized(im: Image, what: String) -> Image:
	if im.get_size() != S.WALL_SIZE:
		_err("%s size %s, want %s" % [what, im.get_size(), S.WALL_SIZE])
	return im

func _wall(kind: String, mask: int, st: int, tint: int = 0) -> Image:
	var what := "%s m%d s%d" % [kind, mask, st]
	return _tint(_sized(S.wall(kind, mask, st), what), TINTS[tint], what)

func _def(kind: String, st: int, tint: int = 0) -> Image:
	var what := "%s s%d" % [kind, st]
	return _tint(_sized(S.defence(kind, st), what), TINTS[tint], what)

func _soldier(tint: int = 0) -> Image:
	var f: Dictionary = AU.frames("rifleman")
	return _tint(f["idle"][0], TINTS[tint], "rifleman", false)

func _grass(w: int, h: int) -> Image:
	var im := Image.create(w, h, false, Image.FORMAT_RGBA8)
	im.fill(P.GRASS[2])
	for y in h:
		for x in w:
			var r := Px.hash3(x, y, 77) % 97
			if r == 0: im.set_pixel(x, y, P.GRASS[3])
			elif r == 1: im.set_pixel(x, y, P.GRASS[1])
	return im

func _grey(im: Image) -> Image:
	var out := im.duplicate() as Image
	for y in im.get_height():
		for x in im.get_width():
			var c := out.get_pixel(x, y)
			var l := c.r * 0.299 + c.g * 0.587 + c.b * 0.114
			out.set_pixel(x, y, Color(l, l, l, c.a))
	return out

# --- checks ------------------------------------------------------------------------------------------

## Every sprite that existed before v0.2.1 must stay pixel-identical: digest each against the base file.
func _base_identity() -> void:
	if not FileAccess.file_exists("res://tools/_walls_base.gd"):
		print("WALLS V021 base identity: SKIPPED (res://tools/_walls_base.gd absent)")
		return
	var B = load("res://tools/_walls_base.gd")
	if B == null or not (B as GDScript).can_instantiate():
		_err("base army_walls.gd failed to compile"); return
	var same := 0
	var diff := 0
	var pairs: Array = []
	for kind: String in ["stone_wall", "palisade"]:
		for st in 2:
			for mask in 16:
				pairs.append(["%s m%d s%d" % [kind, mask, st], B.wall(kind, mask, st), S.wall(kind, mask, st)])
	for axis in 2:
		for open: bool in [false, true]:
			pairs.append(["gate a%d %s" % [axis, open], B.gate(axis, open), S.gate(axis, open)])
	for st in 2:
		for mask in 16:
			pairs.append(["tower m%d s%d" % [mask, st], B.tower(mask, st), S.tower(mask, st)])
	for p: Array in pairs:
		if Px.digest(p[1]) == Px.digest(p[2]): same += 1
		else:
			diff += 1
			_err("pre-v0.2.1 sprite changed: " + String(p[0]))
	print("WALLS V021 base identity: %d same, %d differ (stone_wall, palisade, gate, tower)" % [same, diff])

func _bake_ms() -> void:
	var t0 := Time.get_ticks_usec()
	for st in 2:
		for mask in 16:
			S.wall("concrete_wall", mask, st)
	var t1 := Time.get_ticks_usec()
	print("WALLS V021 bake: concrete_wall 32 sprites %.1f ms (%.2f ms each)" % [(t1 - t0) / 1000.0, (t1 - t0) / 32000.0])
	for kind: String in S.DEFENCE_KINDS:
		var a := Time.get_ticks_usec()
		for st in 2:
			S.defence(kind, st)
		var b := Time.get_ticks_usec()
		print("WALLS V021 bake: %s 2 sprites %.2f ms (%.2f ms each)" % [kind, (b - a) / 1000.0, (b - a) / 2000.0])
	var s0 := Time.get_ticks_usec()
	for st in 2:
		for mask in 16:
			S.wall("stone_wall", mask, st)
	print("WALLS V021 bake: stone_wall 32 sprites %.1f ms (reference)" % [(Time.get_ticks_usec() - s0) / 1000.0])

## Pairwise alpha-mask XOR (same canvas, same origin) between kinds, both stages each, every new kind against
## every other kind (old wall kinds included).
func _silhouettes() -> void:
	var names: Array = []
	var ims: Array = []
	for kind: String in ["stone_wall", "palisade", "concrete_wall"]:
		for st in 2:
			names.append("%s m10 s%d" % [kind, st]); ims.append(S.wall(kind, 10, st))
	for kind: String in S.DEFENCE_KINDS:
		for st in 2:
			names.append("%s s%d" % [kind, st]); ims.append(S.defence(kind, st))
	var lo := 1 << 30
	var lo_pair := ""
	for i in ims.size():
		for j in range(i + 1, ims.size()):
			var ki := String(names[i]).get_slice(" ", 0)
			var kj := String(names[j]).get_slice(" ", 0)
			if ki == kj or (ki in ["stone_wall", "palisade"] and kj in ["stone_wall", "palisade"]):
				continue   # kinds vs other kinds only (stages of one kind may share a shape); old vs old is not ours
			var n := _xor(ims[i], ims[j])
			if n < lo:
				lo = n; lo_pair = "%s vs %s" % [names[i], names[j]]
			if n < MIN_XOR:
				_err("silhouette %s vs %s differ by %d px < %d" % [names[i], names[j], n, MIN_XOR])
	print("WALLS V021 silhouettes: %d sprites, min XOR %d px (%s), N=%d" % [ims.size(), lo, lo_pair, MIN_XOR])

func _xor(a: Image, b: Image) -> int:
	var n := 0
	for y in a.get_height():
		for x in a.get_width():
			if (a.get_pixel(x, y).a > 0.5) != (b.get_pixel(x, y).a > 0.5): n += 1
	return n

# --- sheets ------------------------------------------------------------------------------------------

## Stone (old) and concrete (new), every mask, stage 0 then stage 1, at x3.
func _concrete_sheet() -> void:
	var tiles: Array = []
	for st in 2:
		for kind: String in ["stone_wall", "concrete_wall"]:
			for mask in 16:
				tiles.append(_wall(kind, mask, st, st))
	var a := Px.sheet(tiles, 16, 4, P.GRASS[2])
	var im := _grass(a.get_width(), a.get_height())
	Px.paste(im, a, 0, 0)
	_save(Px.scaled(im, 3), "concrete_vs_stone_3x")

## One row per stage at 1x on grass: rifleman, each defence, concrete m10; then the red team; saved 1x and x4,
## plus a greyscale copy (shape/value must read without colour).
func _defences() -> void:
	var cols: int = 1 + S.DEFENCE_KINDS.size() + 1
	var cw := 40
	var rh := 60
	var im := _grass(cols * cw + 8, 4 * rh)
	for row in 4:
		var st := row % 2
		var tint := row / 2
		var y := row * rh + 2
		var s := _soldier(tint)
		Px.paste(im, s, 4 + 20 - AU.ORIGIN.x, y + 40 - AU.ORIGIN.y)
		var c := 1
		for kind: String in S.DEFENCE_KINDS:
			Px.paste(im, _def(kind, st, tint), 4 + c * cw + 4, y)
			c += 1
		Px.paste(im, _wall("concrete_wall", 10, st, tint), 4 + c * cw + 4, y)
	_save(im, "defences_1x")
	_save(Px.scaled(im, 4), "defences_4x")
	_save(Px.scaled(_grey(im), 4), "defences_grey_4x")

## A 10x6 field: a concrete line with a breach, a bunker, MG nests and an AT gun behind it, a minefield in front,
## riflemen for scale. 1x and x3.
func _field() -> void:
	var w := 10
	var h := 6
	var top := 32
	var grid := {}
	for x in range(0, 10):
		if x != 6: grid[Vector2i(x, 2)] = ["wall", "concrete_wall", 1 if x == 3 else 0]
	grid[Vector2i(2, 1)] = ["def", "bunker", 0]
	grid[Vector2i(5, 1)] = ["def", "mg_nest", 0]
	grid[Vector2i(8, 1)] = ["def", "at_gun", 0]
	grid[Vector2i(1, 0)] = ["def", "bunker", 1]
	grid[Vector2i(7, 0)] = ["def", "mg_nest", 1]
	grid[Vector2i(4, 0)] = ["def", "at_gun", 1]
	for p: Vector2i in [Vector2i(1, 4), Vector2i(3, 4), Vector2i(5, 5), Vector2i(7, 4), Vector2i(8, 5)]:
		grid[p] = ["def", "landmine", 0]
	grid[Vector2i(4, 5)] = ["def", "landmine", 1]
	var im := _grass(w * 32, h * 32 + top)
	for ty in h:
		for tx in w:
			var c := Vector2i(tx, ty)
			if not grid.has(c): continue
			var g: Array = grid[c]
			var piece: Image
			if g[0] == "wall":
				var mask := 0
				for i in 4:
					var d: Vector2i = [Vector2i(0, -1), Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0)][i]
					if grid.has(c + d) and grid[c + d][0] == "wall": mask |= 1 << i
				piece = _wall(g[1], mask, g[2])
			else:
				piece = _def(g[1], g[2])
			Px.paste(im, piece, tx * 32 + 16 - S.WALL_ORIGIN.x, top + ty * 32 + 16 - S.WALL_ORIGIN.y)
		if ty == 3:
			for sx: int in [3, 6, 9]:
				Px.paste(im, _soldier(1), sx * 32 - AU.ORIGIN.x, top + ty * 32 + 20 - AU.ORIGIN.y)
		if ty == 1:
			Px.paste(im, _soldier(0), 6 * 32 + 16 - AU.ORIGIN.x, top + ty * 32 + 20 - AU.ORIGIN.y)
	_save(im, "field_1x")
	_save(Px.scaled(im, 3), "field_3x")
