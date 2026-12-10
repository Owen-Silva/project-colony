extends SceneTree
## Army walls proof shots (lane army-walls): every wall mask x stage for both kinds, gates, towers (pieces_3x.png)
## and a small fort on grass at 1x and 3x. Team KEY pixels are tinted (blue / red) like the team shader does.
##   <godot> --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/army_walls_shots.gd -- --out=shots/walls
## Prints "ARMY WALLS shot: name WxH digest" per file and "ARMY WALLS shots: N, errors: E".

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const TINTS := [Color(0.30, 0.55, 0.95), Color(0.90, 0.30, 0.25)]

var _out := "shots/walls"
var _shots := 0
var _errors := 0
var S

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="): _out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(_out)
	S = load("res://game/art/recipes/army_walls.gd")
	if S == null or not (S as GDScript).can_instantiate():
		_err("army_walls.gd failed to compile")
	else:
		var t0 := Time.get_ticks_msec()
		_pieces()
		_fort()
		print("ARMY WALLS bake+compose ms: %d" % (Time.get_ticks_msec() - t0))
	print("ARMY WALLS shots: %d, errors: %d" % [_shots, _errors])
	quit(0 if _errors == 0 else 1)

func _err(msg: String) -> void:
	_errors += 1
	print("ARMY WALLS ERROR: " + msg)

func _save(im: Image, name: String) -> void:
	var p := _out.path_join(name + ".png")
	if im.save_png(p) != OK:
		_err("save failed: " + p); return
	_shots += 1
	print("ARMY WALLS shot: %s %dx%d %s" % [name, im.get_width(), im.get_height(), Px.digest(im)])

## Size + key-colour checks, then tint KEY -> team colour.
func _check(im: Image, want: Vector2i, what: String, tint: Color) -> Image:
	if im.get_size() != want:
		_err("%s size %s, want %s" % [what, im.get_size(), want])
	var out := im.duplicate() as Image
	var ramp := [tint * 0.45, tint * 0.72, tint, tint.lerp(P.WHITE, 0.38)]
	for y in im.get_height():
		for x in im.get_width():
			var c := im.get_pixel(x, y)
			if c.a < 0.5 or c.r8 != 255 or c.g8 != 0:
				continue
			var k := [200, 210, 220, 230].find(c.b8)
			if k < 0:
				_err("%s pixel %d,%d r255 g0 b%d off the KEY ramp" % [what, x, y, c.b8]); return out
			var t: Color = ramp[k]
			t.a = 1.0
			out.set_pixel(x, y, t)
	return out

func _wall(kind: String, mask: int, st: int, tint: int) -> Image:
	return _check(S.wall(kind, mask, st), S.WALL_SIZE, "%s m%d s%d" % [kind, mask, st], TINTS[tint])

func _gate(axis: int, open: bool, tint: int) -> Image:
	return _check(S.gate(axis, open), S.WALL_SIZE, "gate a%d %s" % [axis, open], TINTS[tint])

func _tower(mask: int, st: int, tint: int) -> Image:
	return _check(S.tower(mask, st), S.TOWER_SIZE, "tower m%d s%d" % [mask, st], TINTS[tint])

func _grass(w: int, h: int) -> Image:
	var im := Image.create(w, h, false, Image.FORMAT_RGBA8)
	im.fill(P.GRASS[2])
	for y in h:
		for x in w:
			var r := Px.hash3(x, y, 77) % 97
			if r == 0: im.set_pixel(x, y, P.GRASS[3])
			elif r == 1: im.set_pixel(x, y, P.GRASS[1])
	return im

func _pieces() -> void:
	var tiles: Array = []
	for kind: String in ["stone_wall", "palisade"]:
		for st in 2:
			for mask in 16:
				tiles.append(_wall(kind, mask, st, 0))
	for axis in 2:
		for open: bool in [false, true]:
			tiles.append(_gate(axis, open, axis))
	var towers: Array = []
	for st in 2:
		for mask: int in [0, 5, 10, 15, 6, 9]:
			towers.append(_tower(mask, st, st))
	var a := Px.sheet(tiles, 16, 4, P.GRASS[2])
	var b := Px.sheet(towers, 12, 4, P.GRASS[2])
	var im := _grass(maxi(a.get_width(), b.get_width()), a.get_height() + b.get_height())
	Px.paste(im, a, 0, 0)
	Px.paste(im, b, 0, a.get_height())
	_save(Px.scaled(im, 3), "pieces_3x")

## 10x8 fort: stone N/E/W sides with corner towers, palisade along the south with a gate, a dirt road.
func _fort() -> void:
	var cw := 12
	var chh := 10
	var grid := {}   # Vector2i -> [type, kind, stage]
	for x in range(1, 11):
		grid[Vector2i(x, 1)] = ["wall", "stone_wall", 1 if x == 4 else 0]
		grid[Vector2i(x, 8)] = ["wall", "palisade", 1 if x == 8 else 0]
	for y in range(1, 9):
		grid[Vector2i(1, y)] = ["wall", "stone_wall", 1 if y == 5 else 0]
		grid[Vector2i(10, y)] = ["wall", "stone_wall", 0]
	for c: Vector2i in [Vector2i(1, 1), Vector2i(10, 1), Vector2i(1, 8), Vector2i(10, 8)]:
		grid[c] = ["tower", "", 1 if c == Vector2i(10, 1) else 0]
	grid[Vector2i(5, 8)] = ["gate", "", 0]
	grid[Vector2i(6, 8)] = ["gate", "", 1]
	grid[Vector2i(1, 4)] = ["gate1", "", 0]
	var top := 32   # one tile of margin: the north towers rise 48 px above their tile
	var im := _grass(cw * 32, chh * 32 + top)
	for y in chh * 32 + top:
		for x in range(5 * 32 + 4, 7 * 32 - 4):
			if Px.hash3(x, y, 5) % 7 != 0: im.set_pixel(x, y, P.DIRT[2] if Px.hash3(x, y, 6) % 5 else P.DIRT[3])
	for ty in chh:
		for tx in cw:
			var c := Vector2i(tx, ty)
			if not grid.has(c): continue
			var g: Array = grid[c]
			var mask := 0
			for i in 4:
				var d: Vector2i = [Vector2i(0, -1), Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0)][i]
				if grid.has(c + d): mask |= 1 << i
			var piece: Image
			var origin: Vector2i = S.WALL_ORIGIN
			match String(g[0]):
				"wall": piece = _wall(g[1], mask, g[2], 0)
				"tower":
					piece = _tower(mask, g[2], 0); origin = S.TOWER_ORIGIN
				"gate": piece = _gate(0, g[2] == 1, 0)
				_: piece = _gate(1, false, 0)
			Px.paste(im, piece, tx * 32 + 16 - origin.x, top + ty * 32 + 16 - origin.y)
	_save(im, "fort_1x")
	_save(Px.scaled(im, 3), "fort_3x")
