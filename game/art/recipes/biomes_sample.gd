extends RefCounted
## BIOME STYLE SAMPLE (lane biomes-art): eight small hand-laid biome scenes drawn ONLY with the code-made
## art system, to judge new biomes next to today's temperate valley. Sample only: the game never loads this.
## Cloud render: tools/biomes_sample_shots.gd via tools/cloud_biomes_sample.sh (1920x1080, 4 x 2 panels).
## Local headless preview (Image ops only, no GPU): tools/biomes_sample_dump.gd.
##
## Biome files (each owns its biomes' colour ramps, ground materials, sprites and scenes):
##   biomes_dry.gd (savanna, desert) · biomes_wet.gd (jungle, swamp) · biomes_cold.gd (tundra)
##   · biomes_glow.gd (volcanic, alien). Temperate (today's game, existing recipes unchanged) lives here.
## Each biome file has:
##   static func build(s, seed: int) -> void
##       s = the sample ArtSet (game/art/art_set.gd). Grounds: s.add_ground("<biome>_<name>", 64x64 tileable
##       Image). Sprites: s.add("bio/<biome>/<name>", img, origin_at_the_foot) and optional
##       "bio/<biome>/<name>.shadow" (same origin, drawn on the shadow layer). The 11 existing grounds
##       (grass forest rock sand water mountain ice dirt gravel farmland cliff) are already in the set.
##   static func panels() -> Array      # one Dictionary per biome (PANEL CONTRACT below)
##
## PANEL CONTRACT (one Dictionary):
##   "id": "savanna"            "title": "Savanna"          "tag": "start planet" | "later planets"
##   "grounds": {char: [layer name, priority, spread px, wobble px, edge Color]}  (max 16; shader rules as
##       game/art/terrain_material.gd look(): higher priority spills over lower; >= 6.5 casts no drop shadow)
##   "water": char  (optional) drawn by the shader's water path: shallows band, animated foam line, glints
##   "shallow": Color, "foam": Color   (optional water-path colours; default P.WATER[3], P.FOAM)
##   "mountain": char (optional) gets the cliff face on its south edges; "cliff": wall layer name
##       (default "cliff"); "cliff_top": Color of the lit lip (default P.MOUNTAIN[4])
##   "nomirror": [layer names] whose 64 px cells must not be mirrored (default ["cliff", "farmland"])
##   "map": MAP_H Strings of MAP_W chars (tile rows; use the helpers below)
##   "objects": [[name, x, y, flip=false, sway=false], ...] world px of the sprite's origin (foot), y-sorted.
##       Names resolve in the sample set first, then the game's set ("tree/0", "sheep/graze", "shadow/l").
##       Animations play. Names starting "shadow/" or ending ".shadow" go on the shadow layer.
##   "over": [[name, x, y, alpha], ...] (optional) drawn above everything, unsorted (fog, haze, snow, rain)
##   "rain": 0..1 (optional) the game's storm streaks from game/art/grade.gdshader
## Every panel view is centred on FOCUS. At the default 2x zoom a panel shows VIEW_2X (about 7 x 8 tiles);
## the label plaque sits over PLAQUE. The 0.5x strategy shot shows almost the whole MAP_W x MAP_H map.

const P = preload("res://game/art/palette.gd")
const Px = preload("res://game/art/px.gd")
const ArtSet = preload("res://game/art/art_set.gd")
const Art = preload("res://game/art/art.gd")
const Terrain = preload("res://game/art/recipes/terrain.gd")
const TM = preload("res://game/art/terrain_material.gd")

const MAP_W := 32
const MAP_H := 36
const TILE := 32
const FOCUS := Vector2(512, 576)
const VIEW_2X := Rect2i(395, 444, 235, 264)
const PLAQUE := Rect2i(395, 444, 92, 30)
const ORDER := ["temperate", "savanna", "desert", "jungle", "swamp", "tundra", "volcanic", "alien"]
const FILES := ["res://game/art/recipes/biomes_dry.gd", "res://game/art/recipes/biomes_wet.gd",
	"res://game/art/recipes/biomes_cold.gd", "res://game/art/recipes/biomes_glow.gd",
	"res://game/art/recipes/biomes_mild.gd"]

## The sample ArtSet: the game's ground materials + every biome file present (or only `only`).
static func build_set(only: Array = [], pack: bool = true):
	var s = ArtSet.new()
	Terrain.build(s, Art.ART_SEED)
	for f: String in FILES:
		if (only.is_empty() or only.has(f)) and ResourceLoader.exists(f):
			var t := Time.get_ticks_usec()
			load(f).build(s, Art.ART_SEED + 4242)
			s.ms[f.get_file().get_basename()] = (Time.get_ticks_usec() - t) / 1000.0
	if pack:
		s.pack()
	return s

## Every panel in ORDER (a missing biome file just leaves its panels out).
static func panels(only: Array = []) -> Array:
	var all := {"temperate": temperate()}
	for f: String in FILES:
		if (only.is_empty() or only.has(f)) and ResourceLoader.exists(f):
			for p: Dictionary in load(f).panels():
				all[p["id"]] = p
	var out: Array = []
	for id: String in ORDER:
		if all.has(id):
			out.append(all[id])
	return out

# --- Map helpers (biome files may use these) -------------------------------------------------------

## A MAP_H x MAP_W grid of one-char Strings filled with `ch` (mutable; turn into rows() at the end).
static func grid(ch: String) -> Array:
	var m: Array = []
	for y in MAP_H:
		var r: Array = []
		r.resize(MAP_W)
		r.fill(ch)
		m.append(r)
	return m

static func put(m: Array, x: int, y: int, ch: String) -> void:
	if x >= 0 and y >= 0 and x < MAP_W and y < MAP_H:
		m[y][x] = ch

static func at(m: Array, x: int, y: int) -> String:
	return m[clampi(y, 0, MAP_H - 1)][clampi(x, 0, MAP_W - 1)]

## Inclusive tile rectangle.
static func fill_rect(m: Array, x0: int, y0: int, x1: int, y1: int, ch: String) -> void:
	for y in range(y0, y1 + 1):
		for x in range(x0, x1 + 1):
			put(m, x, y, ch)

## Noisy ellipse of tiles (rough 0 = clean ellipse). `under` (optional) limits it to those chars.
static func blob(m: Array, cx: float, cy: float, rx: float, ry: float, ch: String, seed: int,
		rough: float = 0.35, under: String = "") -> void:
	for y in range(floori(cy - ry) - 2, ceili(cy + ry) + 3):
		for x in range(floori(cx - rx) - 2, ceili(cx + rx) + 3):
			var d := Vector2((x + 0.5 - cx) / rx, (y + 0.5 - cy) / ry).length()
			var n := (Px.noise(x, y, seed, 2.5) - 0.5) * 2.0 * rough
			if d < 1.0 + n and (under == "" or under.contains(at(m, x, y))):
				put(m, x, y, ch)

## Paste hand-laid rows at tile (x, y); a space keeps what is there.
static func stamp(m: Array, x: int, y: int, rows_in: Array) -> void:
	for j in rows_in.size():
		var r: String = rows_in[j]
		for i in r.length():
			if r[i] != " ":
				put(m, x + i, y + j, r[i])

static func rows(m: Array) -> Array:
	var out: Array = []
	for r: Array in m:
		out.append("".join(PackedStringArray(r)))
	return out

## One object per tile whose char is in `chars` (probability `chance`), named names[hash % n], at the
## tile's foot point (x*32+16, y*32+foot_dy) +- `jit` px. Tiles whose centre lies in `skip` (default: the
## hand-laid 2x view) are left alone. Appends [name, x, y, flip, sway] to `out`.
static func scatter(m: Array, chars: String, names: Array, chance: float, seed: int, out: Array,
		sway: bool = false, skip: Rect2i = VIEW_2X, foot_dy: int = 26, jit: int = 3) -> void:
	for y in MAP_H:
		for x in MAP_W:
			if not chars.contains(m[y][x]) or skip.has_point(Vector2i(x * TILE + 16, y * TILE + 16)):
				continue
			if Px.rand01(x, y, seed) >= chance:
				continue
			var h := Px.hash3(x, y, seed + 1)
			var j := Vector2i(h % (jit * 2 + 1) - jit, (h >> 5) % (jit + 1) - jit / 2) if jit > 0 else Vector2i.ZERO
			out.append([names[(h >> 9) % names.size()], x * TILE + 16 + j.x, y * TILE + foot_dy + j.y, (h >> 13) % 2 == 0, sway])

## Tile coords (fractional) -> world px object entry.
static func obj(name: String, tx: float, ty: float, flip: bool = false, sway: bool = false) -> Array:
	return [name, roundi(tx * TILE), roundi(ty * TILE), flip, sway]

# --- Temperate valley (today's game, existing recipes only) ----------------------------------------

static func temperate() -> Dictionary:
	var lk := TM.look()
	var g := {}
	for e in [[".", "grass"], ["f", "forest"], ["~", "water"], ["s", "sand"], ["r", "rock"], ["d", "dirt"], ["F", "farmland"]]:
		var l: Array = lk[e[1]]
		g[e[0]] = [e[1], l[0], l[1], l[2], l[3]]
	var m := grid(".")
	for y in MAP_H:
		for x in MAP_W:
			var n := Px.noise(x, y, 3, 4.0)
			if y < 11 + int(n * 4.0) or x < 4 + int(n * 4.0):
				put(m, x, y, "f")
	blob(m, 25.0, 23.0, 7.5, 10.0, "s", 5, 0.25)
	blob(m, 25.5, 23.5, 6.0, 8.4, "~", 6, 0.25)
	blob(m, 7.0, 31.0, 3.2, 2.2, "r", 7, 0.3)
	blob(m, 20.0, 10.0, 3.0, 2.0, "r", 8, 0.3, "f")
	# the hand-laid valley (cols 12..19 = the 2x view)
	stamp(m, 11, 12, [
		"fffffffff",
		"fffffffff",
		"fffffffff.",
		"ffffff.ff.",
		"ff.......s",
		".......ss~",
		"..FFF.ss~~",
		"..FFF.s~~~",
		"..FFF..s~~",
		"........s~",
		"........ss",
	])
	var o: Array = []
	var trees := ["tree/0", "tree/1", "tree/2", "tree/3", "tree/4", "tree/5"]
	scatter(m, "f", trees, 1.0, 11, o, true, Rect2i(380, 420, 270, 140))
	# hand-laid forest edge: back row, then a front row whose canopies fill the top of the 2x view
	for t in [["tree/1", 12.2, 14.55], ["tree/0", 13.6, 14.45], ["tree/2", 15.0, 14.6], ["tree/4", 16.4, 14.35],
			["tree/3", 17.8, 14.5], ["tree/5", 19.2, 14.4], ["tree/2", 20.3, 14.9],
			["tree/0", 12.5, 15.75], ["tree/4", 13.95, 15.9], ["tree/3", 15.6, 15.6], ["tree/0", 18.1, 15.7],
			["tree/1", 19.45, 15.95]]:
		o.append(obj(t[0], t[1], t[2], int(t[1] * 10.0) % 2 == 0, true))
	o.append(obj("bush/berries", 16.9, 16.85))
	o.append(obj("bush/picked", 12.6, 17.2, true))
	o.append(obj("boulder/2", 14.4, 21.55))
	o.append(obj("boulder/1", 17.6, 21.75, true))
	for x in range(13, 16):
		o.append(["crop/ripe", x * TILE + 16, 18 * TILE + 31, false, false])
		o.append(["crop/ripe", x * TILE + 16, 19 * TILE + 31, false, false])
		o.append(["crop/young", x * TILE + 16, 20 * TILE + 31, false, false])
	o.append(obj("sheep/graze", 16.7, 19.1))
	o.append(obj("shadow/m", 16.7, 19.1))
	o.append(obj("sheep/idle", 15.7, 21.0, true))
	o.append(obj("shadow/m", 15.7, 21.0))
	o.append(obj("sheep/graze", 12.6, 21.3, true))
	o.append(obj("shadow/m", 12.6, 21.3))
	# grass tufts and flowers on open grass (like tools/art_sample.gd)
	for y in MAP_H:
		for x in MAP_W:
			if m[y][x] != ".":
				continue
			var h := Px.hash3(x, y, 99)
			var r := Px.rand01(x, y, 7)
			var p := [x * TILE + 4 + h % 24, y * TILE + 8 + (h >> 5) % 22]
			if r < 0.24:
				o.append(["tuft/%d" % (h % 4), p[0], p[1], h % 2 == 0, true])
			elif r < 0.30:
				o.append(["flower/%d" % (h % 3), p[0], p[1], false, true])
	return {"id": "temperate", "title": "Temperate valley", "tag": "start planet", "grounds": g, "water": "~",
		"map": rows(m), "objects": o}

# --- Checks and CPU preview (used by the dump tool and the cloud shots) ----------------------------

static func find(name: String, sets: Array):
	for s in sets:
		if s != null and s.has(name):
			return s
	return null

## Image of a sprite or the first frame of an animation, plus its origin.
static func frame(name: String, sets: Array) -> Array:
	var s = find(name, sets)
	if s == null:
		return []
	var key: String = s.anims[name]["frames"][0] if s.anims.has(name) else name
	return [s.images[key], s.origin(name)]

static func check(p: Dictionary, B, main) -> PackedStringArray:
	var w := PackedStringArray()
	var id: String = p.get("id", "?")
	var g: Dictionary = p.get("grounds", {})
	if g.size() > 16:
		w.append("%s: %d grounds (max 16)" % [id, g.size()])
	for ch in g:
		if B.ground_layer(g[ch][0]) < 0:
			w.append("%s: ground '%s' -> unknown layer %s" % [id, ch, g[ch][0]])
	for k in ["water", "mountain"]:
		if p.has(k) and not g.has(p[k]):
			w.append("%s: %s char '%s' not in grounds" % [id, k, p[k]])
	var mp: Array = p.get("map", [])
	if mp.size() != MAP_H:
		w.append("%s: map has %d rows (want %d)" % [id, mp.size(), MAP_H])
	var bad := {}
	for y in mp.size():
		var r: String = mp[y]
		if r.length() != MAP_W:
			w.append("%s: row %d has %d chars (want %d)" % [id, y, r.length(), MAP_W])
		for i in r.length():
			if not g.has(r[i]):
				bad[r[i]] = true
	for ch in bad:
		w.append("%s: map char '%s' not in grounds" % [id, ch])
	var missing := {}
	for e in p.get("objects", []) + p.get("over", []):
		if find(e[0], [B, main]) == null:
			missing[e[0]] = true
	for n in missing:
		w.append("%s: unknown sprite %s" % [id, n])
	return w

## CPU approximation of a panel's view (hard tile edges, no shader transitions or grade), scaled by k.
static func cpu_view(p: Dictionary, B, main, k: int = 2, view: Rect2i = VIEW_2X) -> Image:
	var im := Px.img(view.size.x, view.size.y)
	var g: Dictionary = p["grounds"]
	var mp: Array = p["map"]
	for y in view.size.y:
		for x in view.size.x:
			var wx := view.position.x + x
			var wy := view.position.y + y
			var r: String = mp[clampi(wy / TILE, 0, mp.size() - 1)]
			var ch := r[clampi(wx / TILE, 0, r.length() - 1)]
			var li: int = B.ground_layer(g[ch][0]) if g.has(ch) else -1
			im.set_pixel(x, y, B.ground_images[li].get_pixel(wx % 64, wy % 64) if li >= 0 else Color.MAGENTA)
	var objs: Array = p.get("objects", []).duplicate()
	var sh: Array = objs.filter(func(e): return (e[0] as String).begins_with("shadow/") or (e[0] as String).ends_with(".shadow"))
	var fg: Array = objs.filter(func(e): return not sh.has(e))
	for e in fg:
		var sn: String = e[0] + ".shadow"
		if find(sn, [B, main]) != null:
			sh.append([sn, e[1], e[2], e.size() > 3 and e[3]])
	fg.sort_custom(func(a, b): return a[2] < b[2])
	for e in sh + fg:
		_blit(im, e, [B, main], view.position, 1.0)
	for e in p.get("over", []):
		_blit(im, [e[0], e[1], e[2], false], [B, main], view.position, e[3] if e.size() > 3 else 1.0)
	return Px.scaled(im, k)

static func _blit(im: Image, e: Array, sets: Array, o: Vector2i, alpha: float) -> void:
	var f := frame(e[0], sets)
	if f.is_empty():
		return
	var src: Image = f[0]
	var org: Vector2i = f[1]
	var flip: bool = e.size() > 3 and e[3]
	if flip:
		src = Px.flipped(src)
		org.x = src.get_width() - 1 - org.x
	if alpha < 0.999:
		src = src.duplicate()
		for y in src.get_height():
			for x in src.get_width():
				var c := src.get_pixel(x, y)
				c.a *= alpha
				src.set_pixel(x, y, c)
	Px.paste(im, src, int(e[1]) - org.x - o.x, int(e[2]) - org.y - o.y)

## Every sprite of one biome (bio/<id>/..., first frame of animations), scaled by k, on its first ground.
static func sprite_sheet(B, id: String, k: int = 3, bg_layer: String = "") -> Image:
	var frames: Array = []
	var names: Array = []
	for n: String in B.images:
		if n.begins_with("bio/%s/" % id) and not n.contains("#"):
			names.append(n)
	for n: String in B.anims:
		if n.begins_with("bio/%s/" % id):
			names.append(n)
	names.sort()
	for n: String in names:
		var f := frame(n, [B])
		frames.append(Px.scaled(f[0], k))
	var sheet := Px.sheet(frames, 10, 4 * k, Color(0, 0, 0, 0))
	var out := Px.img(sheet.get_width(), sheet.get_height())
	var li: int = B.ground_layer(bg_layer)
	for y in out.get_height():
		for x in out.get_width():
			out.set_pixel(x, y, B.ground_images[li].get_pixel((x / k) % 64, (y / k) % 64) if li >= 0 else Color("#6c6478"))
	Px.paste(out, sheet, 0, 0)
	return out
