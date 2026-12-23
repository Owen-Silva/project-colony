extends RefCounted
## v0.2.4 LV-E: where the night grade may light the KEYED colours (palette.gd KEYED: lit glass, neon, beacons).
## Below 1x zoom the screen is mip-blended, so grade.gdshader's keyed() has to match a WINDOW of colours, and beach
## sand, sandstone, planks and brass all fall inside it: the ground sparkled at 0.5x and 0.25x. No numbers separate
## them, so the grade now also asks this mask WHERE a keyed pixel really is: a small L8 texture over the screen plus a
## margin, one texel per CELL art px (FAR_CELL below 0.5x), made from the level sprites' own keyed pixels.
##   255 = a keyed pixel lies in this cell (or within CORE px of it): the pixel itself may be emissive
##   128 = near one: only the halo taps run
##   0   = nothing lit here: the shader does no key work at all (most of the screen, so it is cheaper too)
## Stamps per sprite are made on the atlas worker (stamps()); the texture is rebuilt only when a lit building is
## placed, changed, moved or cut, or the camera leaves the window, never per frame. The shader's default for the
## texture is white: a grade without this mask (the art sample) behaves as before.

const P = preload("res://game/art/palette.gd")
const CELL := 4               # art px per texel at >= 0.5x zoom
const FAR_CELL := 8           # ... below it (4x the ground on screen, no halo taps)
const CORE := 2               # art px round a keyed pixel that may still show its (blended) colour
const HALO := 4               # art px round it the halo taps can reach (2 art px, plus the core's slack)
const KEY_TOL := 0.025        # grade.gdshader keyed(), exact mode
const L_HALO := 0.5
const STEP := 32              # window sizes are multiples of this many cells (few texture re-allocations)

var tex: ImageTexture = null
var img: Image = null
var dirty := true
var more := {}                # SPACE: building id -> [entries like the level records, each with its own stamps "st"]
var rebuilds := 0             # tests: never per frame
var cell := 0                 # art px per texel now
var org := Vector2i.ZERO      # window corner, in cells (colony view local px / cell)
var size := Vector2i.ZERO     # window size in cells
var _mat: ShaderMaterial = null
var _key_org := Vector2.ZERO
var _key_inv := Vector2.ZERO
static var _lut := {}

## Int RGB (r | g << 8 | b << 16) -> true for every colour the exact key match takes. Main thread first (LevelsAtlas).
static func lut() -> Dictionary:
	if not _lut.is_empty():
		return _lut
	var out := {}
	var lim := KEY_TOL * 255.0
	var rad := int(ceil(lim))
	for c: Color in P.KEYED:
		var k := Vector3i(roundi(c.r * 255.0), roundi(c.g * 255.0), roundi(c.b * 255.0))
		for dr in range(-rad, rad + 1):
			for dg in range(-rad, rad + 1):
				for db in range(-rad, rad + 1):
					var v := k + Vector3i(dr, dg, db)
					if float(dr * dr + dg * dg + db * db) < lim * lim and v == v.clampi(0, 255):
						out[v.x | (v.y << 8) | (v.z << 16)] = true
	_lut = out
	return _lut

## The keyed pixels of a sprite image.
static func key_pixels(im: Image) -> Array[Vector2i]:
	var src := im
	if src.get_format() != Image.FORMAT_RGBA8 or src.has_mipmaps():
		src = im.duplicate()
		src.clear_mipmaps()
		src.convert(Image.FORMAT_RGBA8)
	var out: Array[Vector2i] = []
	var l := lut()
	var w := src.get_width()
	var i := 0
	for v: int in src.get_data().to_int32_array():
		if ((v >> 24) & 0xFF) > 127 and l.has(v & 0xFFFFFF):
			out.append(Vector2i(i % w, i / w))
		i += 1
	return out

## {cell: [halo stamp or null, core stamp]} for a level sprite whose foot is at image px `origin`; a stamp is
## [cell offset from the foot's cell, L8 image, LA8 mask]. Empty when nothing on the sprite is keyed. Thread-safe.
static func stamps(im: Image, origin: Vector2i) -> Dictionary:
	var px := key_pixels(im)
	if px.is_empty():
		return {}
	return {CELL: [_stamp(px, origin, CELL, HALO, L_HALO), _stamp(px, origin, CELL, CORE, 1.0)],
		FAR_CELL: [null, _stamp(px, origin, FAR_CELL, CORE, 1.0)]}

static func _stamp(px: Array[Vector2i], origin: Vector2i, c: int, grow: int, val: float) -> Array:
	var cells := {}
	var lo := Vector2i(1 << 20, 1 << 20)
	var hi := -lo
	for p in px:
		# A building's foot is on a tile edge less one px in y (colony_view.gd _building_foot): + 1 puts it on the grid.
		var r := p - origin - Vector2i(0, 1)
		var a := Vector2i(floori(float(r.x - grow) / c), floori(float(r.y - grow) / c))
		var b := Vector2i(floori(float(r.x + grow) / c), floori(float(r.y + grow) / c))
		for y in range(a.y, b.y + 1):
			for x in range(a.x, b.x + 1):
				cells[Vector2i(x, y)] = true
		lo = lo.min(a)
		hi = hi.max(b)
	var s := hi - lo + Vector2i.ONE
	var im := Image.create_empty(s.x, s.y, false, Image.FORMAT_L8)
	im.fill(Color(val, val, val))
	var m := Image.create_empty(s.x, s.y, false, Image.FORMAT_LA8)
	m.fill(Color(0, 0, 0, 0))
	for k: Vector2i in cells:
		m.set_pixelv(k - lo, Color.WHITE)
	return [lo, im, m]

## Once a frame while the keyed colours are lit: rebuild if needed, then tell the shader where the window is.
## cam = the camera in colony view local px (the screen centre), vs = the viewport size.
func feed(mat: ShaderMaterial, lv: Dictionary, stamp_of: Dictionary, cam: Vector2, zoom: float, vs: Vector2) -> void:
	var half := vs * 0.5 / zoom
	var c := CELL if zoom >= 0.5 else FAR_CELL
	var a := Vector2i(((cam - half) / c).floor()) - Vector2i.ONE
	var b := Vector2i(((cam + half) / c).ceil()) + Vector2i.ONE
	if c != cell or tex == null or a.x < org.x or a.y < org.y or b.x > org.x + size.x or b.y > org.y + size.y:
		cell = c
		size = (Vector2((b - a) * 3 / 2) / STEP).ceil() * STEP
		org = (a + b - size) / 2
		dirty = true
	if dirty:
		rebuild(lv, stamp_of)
	var bind := _mat != mat
	if bind:
		_mat = mat
		mat.set_shader_parameter("key_mask", tex)
	var key_org := (Vector2(org * cell) - cam) * zoom + vs * 0.5
	var key_inv := Vector2.ONE / (Vector2(size * cell) * zoom)
	if bind or key_org != _key_org:
		_key_org = key_org
		mat.set_shader_parameter("key_org", key_org)
	if bind or key_inv != _key_inv:
		_key_inv = key_inv
		mat.set_shader_parameter("key_inv", key_inv)

func rebuild(lv: Dictionary, stamp_of: Dictionary) -> void:
	dirty = false
	rebuilds += 1
	if img == null or img.get_size() != size:
		img = Image.create_empty(size.x, size.y, false, Image.FORMAT_L8)
	else:
		img.fill(Color.BLACK)
	for pass_i in 2:              # halos first: a core always wins over a neighbour's halo
		if pass_i == 0 and cell != CELL:
			continue
		for id in lv:
			_put(lv[id], stamp_of, pass_i)
		for id in more:
			for e: Dictionary in more[id]:
				_put(e, {e.key: e.st}, pass_i)
	if tex == null:
		tex = ImageTexture.create_from_image(img)
	elif tex.get_width() != size.x or tex.get_height() != size.y:
		tex.set_image(img)
	else:
		tex.update(img)

func _put(e: Dictionary, stamp_of: Dictionary, pass_i: int) -> void:
	if e.s == null or not is_instance_valid(e.s):
		return
	var at := Vector2i(((e.s.position + Vector2(0, 1)) / cell).round()) - org
	var st: Dictionary = stamp_of.get(String(e.key), {})
	if not st.is_empty():
		var s: Array = st[cell][pass_i]
		var im: Image = s[1]
		var dst: Vector2i = at + s[0]
		var src := Rect2i(Vector2i.ZERO, im.get_size())
		if e.cut != null:          # cut away: the rows above the cut are not drawn
			var row := floori(float(int(e.cut) - int(e.oy) - 1) / cell) - int(s[0].y)
			if row > 0:
				src = Rect2i(0, row, src.size.x, src.size.y - row)
				dst.y += row
		if src.size.y > 0 and Rect2i(dst, src.size).intersects(Rect2i(Vector2i.ZERO, size)):
			img.blit_rect_mask(im, s[2], src, dst)
	if e.sc != null and is_instance_valid(e.sc):
		light_rects(e.sc.lights(), Vector2(at + org) * cell, pass_i)

## Lit px rects drawn by code (a crane's cab and beacons), relative to `foot`.
func light_rects(rects: Array, foot: Vector2, pass_i: int) -> void:
	var g := float(HALO if pass_i == 0 else CORE)
	var v := L_HALO if pass_i == 0 else 1.0
	for r: Rect2 in rects:
		var a := Vector2i(((foot + r.position - Vector2(g, g + 1.0)) / cell).floor()) - org
		var b := Vector2i(((foot + r.end + Vector2(g, g - 1.0)) / cell).ceil()) - org
		img.fill_rect(Rect2i(a, b - a).intersection(Rect2i(Vector2i.ZERO, size)), Color(v, v, v))

## The mask value (0, 0.5, 1) at colony view local px p (tests).
func at_px(p: Vector2) -> float:
	var q := Vector2i((p / cell).floor()) - org
	if img == null or q.x < 0 or q.y < 0 or q.x >= size.x or q.y >= size.y:
		return 0.0
	return snappedf(img.get_pixelv(q).r, 0.5)
