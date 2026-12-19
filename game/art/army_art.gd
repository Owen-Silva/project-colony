extends RefCounted
## Army art atlas (lane army-art). Every army unit, wall, gate and tower is drawn in code by the recipes in
## game/art/recipes/army_*.gd and baked ONCE, lazily, into one texture. The view lane draws regions of it.
##
## Team colour: the recipes paint team parts in the KEY ramp (r 255, g 0, b 200/210/220/230, dark -> light). The bake
## splits every KEY pixel into a white FILL mask (right half of the texture, at x + HW) and a DETAIL overlay (left half:
## tone 0 INK a0.55, tone 1 INK a0.28, tone 2 clear, tone 3 WHITE a0.38); everything else stays as drawn in the detail
## half. material() blends the two with the draw call's vertex colour, so pass team_tint(pid) as the colour:
## Sprite2D.modulate / self_modulate, draw_texture_rect_region(..., modulate), or a MultiMesh instance colour.
## Without material() the KEY parts draw as faint shading only. composite_rect() is the same blend on the CPU.
##
## Layout (all rects are in the detail half; never address the fill half directly):
##   units:    one block per non-vehicle sprite, two blocks side by side per band (x 0 and x UNIT_BLOCK_W): 2 rows
##             (row 0 faces right, row 1 = the same frames flipped, faces left), 10 cells of CELL x CELL at PITCH:
##             idle 0-1, walk 2-5, attack 6-8, down 9. Ground point UNIT_ORIGIN.
##   vehicles: below the units, one block per vehicle recipe kind (army_vehicles.gd KINDS, in that order: the UNITS
##             rows it draws plus EXTRA kinds such as the arms cart): 2 rows (right, then flipped) of 10 cells of
##             VEH_SIZE at VPX x VPY, same frame columns. Ground point VEH_ORIGIN.
##   walls:    below the vehicles (from UNITS_H): stone_wall and palisade rows (16 masks each, stage 0 then 1), one gate
##             row (E-W closed, E-W open, N-S closed, N-S open, then the same four damaged), then two tower rows (16
##             masks, stage 0 then 1).
## Lookups are arithmetic on ints and packed arrays and return Rect2 values: nothing allocates per call. Resolve a
## unit once with sprite_index(id, cls) and keep the int; frame_rect() returns the right cell size for it and
## dest_rect() the matching draw rect around its ground point.

const Px = preload("res://game/art/px.gd")
const Defs = preload("res://sim/army/army_defs.gd")
const AU = preload("res://game/art/recipes/army_units.gd")
const AV = preload("res://game/art/recipes/army_vehicles.gd")
const BEASTS_PATH := "res://game/art/recipes/army_beasts.gd"
const WALLS_PATH := "res://game/art/recipes/army_walls.gd"
const ShipSkins = preload("res://game/art/ship_skins.gd")   # lane navy-art warships (own textures, not the atlas)
const AirSkins = preload("res://game/art/air_skins.gd")     # lane navy-n7b warplanes (own textures, not the atlas)

## Player colours, pid 0..5 (== sim/player.gd COLORS; no preload, that is a sim file; a test checks they agree).
const TEAM_COLORS := [Color(0.90, 0.70, 0.25), Color(0.30, 0.55, 0.95), Color(0.90, 0.30, 0.25),
	Color(0.35, 0.75, 0.35), Color(0.65, 0.40, 0.85), Color(0.25, 0.80, 0.80)]
const NEUTRAL_TINT := Color(0.55, 0.16, 0.20)   # bandits / beasts with no owner (pid < 0)

enum Anim { IDLE, WALK, ATTACK, DOWN }
const ANIM_NAMES := ["idle", "walk", "attack", "down"]
const ANIM_START := [0, 2, 6, 9]
const ANIM_COUNT := [2, 4, 3, 1]
const ANIM_FPS := [3.0, 8.0, 10.0, 1.0]

const CELL := 48
const PITCH := 50
const UNIT_ORIGIN := Vector2(24, 42)
const FRAMES := 10
const SPRITES := 45                     # == Defs.UNITS.size() (checked by tests); sprite s draws UNITS row s
## Vehicle recipe kinds that are not UNITS rows: sprite SPRITES + i (sprite_index("arms_cart") finds them).
const EXTRA := ["arms_cart"]
const UNIT_SLOTS := 36                  # UNITS rows without a vehicle recipe (checked by tests); navy/air N1 +7 (no art yet)
const VEH_SLOTS := 10                   # == AV.KINDS.size() (checked by tests)

const VEH_SIZE := Vector2i(96, 64)      # == AV.W x AV.H
const VEH_ORIGIN := Vector2(48, 56)     # == AV.ORIGIN
const VPX := 98                         # vehicle cell pitch
const VPY := 66
## Top pixel of the arms cart's pennant pole (columns x, x + 1) in its right-facing cell; pennant_offset() is the
## same point relative to the ground point for either facing.
const PENNANT_ANCHOR := AV.PENNANT_ANCHOR

enum Wall { STONE, PALISADE }
const WALL_KINDS := ["stone_wall", "palisade"]
const WALL_SIZE := Vector2i(32, 56)
const WALL_ORIGIN := Vector2(16, 40)
const TOWER_SIZE := Vector2i(32, 80)
const TOWER_ORIGIN := Vector2(16, 64)
const WPX := 34                         # wall / tower column pitch
const WPY := 58                         # wall row pitch
const TPY := 82                         # tower row pitch
const UNIT_BLOCK_W := FRAMES * PITCH     # 500
const UNIT_BAND := 2 * PITCH            # 100: one unit block's two facing rows
const VEH_Y := (UNIT_SLOTS + 1) / 2 * UNIT_BAND              # 1800: vehicles start
const UNITS_H := VEH_Y + VEH_SLOTS * 2 * VPY                 # 3120: walls start
const GATE_Y := UNITS_H + 4 * WPY       # after 2 kinds x 2 stages of walls
const TOWER_Y := GATE_Y + WPY
const HW := 2 * UNIT_BLOCK_W            # 1000: half width (two unit blocks; a vehicle row is 980, walls 544)
const SIZE := Vector2i(2 * HW, TOWER_Y + 2 * TPY)            # 2000 x 3574

## Representative sprite per Defs.Cls (SPEAR, BLADE, ARCHER, RIFLE, CAVALRY, MEDIC, BEAST, SWARM, FIXED, ARMOR, ARTY,
## AT, SHIP, PLANE) for an id the atlas has never heard of.
const CLASS_REP := ["militia", "swordsman", "archer", "rifleman", "rider", "medic", "brute", "swarmer", "gun_turret",
	"light_tank", "cannon", "rocket_soldier", "patrol_boat", "fighter"]
## Recipe kind baked for a UNITS id no recipe draws yet, per class (army_units.gd kinds first, then army_beasts.gd).
## Since the L13 soldier art merged, every UNITS row has its own recipe (baked_from() says "units:", "beasts:" or
## "vehicles:"); a "fallback:<kind>" placeholder only guards a future row with no recipe. bandit_* ids use the bandit
## archer (ranged classes) or the thug. ARMOR / ARTY rows all have vehicle art; their soldier fallback only guards a
## future row that has none (a 48 px cell can not hold a vehicle). Navy/air N1: SHIP and PLANE rows have no recipe
## until N2/N3 draw them, so they bake a 48 px rifleman placeholder (crew) in the meantime; nothing spawns them yet.
const BAKE_FALLBACK := ["militia", "swordsman", "archer", "rifleman", "rider", "medic", "brute", "swarmer",
	"gun_turret", "guard", "rifleman", "rifleman", "rifleman", "rifleman"]

const SHADER := """shader_type canvas_item;
uniform vec2 fill_offset = vec2(0.5, 0.0);
varying vec4 tint;
void vertex() { tint = COLOR; }
void fragment() {
	vec4 d = texture(TEXTURE, UV);
	float m = texture(TEXTURE, UV + fill_offset).a;
	float a = d.a + m * (1.0 - d.a);
	vec3 rgb = a > 0.0 ? (d.rgb * d.a + tint.rgb * m * (1.0 - d.a)) / a : vec3(0.0);
	COLOR = vec4(rgb, a * tint.a);
}
"""
const _INK8 := [0x1d, 0x17, 0x28]       # P.INK
const _WHITE8 := [0xff, 0xf8, 0xea]     # P.WHITE
const _TONE_A := [0.55, 0.28, 0.0, 0.38]

static var _img: Image
static var _tex: ImageTexture
static var _mat: ShaderMaterial
static var _index := {}
static var _src := PackedStringArray()   # what each sprite was baked from ("units:militia", "fallback:swordsman")
static var _walls_ok := false
static var build_ms := 0.0
static var _bake_lock := Mutex.new()
## Per sprite (SPRITES + EXTRA.size()): top-left of its block and 1 for a vehicle block. Built once at load from
## Defs.UNITS and AV.KINDS (pure ints, so frame_rect works before the bake).
static var _bx := PackedInt32Array()
static var _by := PackedInt32Array()
static var _bv := PackedInt32Array()
static var _layout_ok := _layout()

static func _layout() -> bool:
	var n := Defs.UNITS.size() + EXTRA.size()
	_bx.resize(n)
	_by.resize(n)
	_bv.resize(n)
	var nu := 0
	for s in n:
		var id: String = Defs.UNITS[s].id if s < Defs.UNITS.size() else EXTRA[s - Defs.UNITS.size()]
		var v := AV.KINDS.find(id)
		if v >= 0:
			_bv[s] = 1
			_bx[s] = 0
			_by[s] = VEH_Y + v * 2 * VPY
		else:
			_bv[s] = 0
			_bx[s] = (nu & 1) * UNIT_BLOCK_W
			_by[s] = (nu >> 1) * UNIT_BAND
			nu += 1
	return true

## --- lookups (no allocation) ---------------------------------------------------------------------------------

## Sprite block for a unit_def id (or an EXTRA vehicle kind). Unknown id: the class representative when cls (a
## Defs.Cls) is given, else 0.
static func sprite_index(id: String, cls: int = -1) -> int:
	if _index.is_empty():
		for s in Defs.UNITS.size():
			_index[String(Defs.UNITS[s].id)] = s
		for e in EXTRA.size():
			_index[String(EXTRA[e])] = Defs.UNITS.size() + e
	var s: int = _index.get(id, -1)
	if s < 0 and cls >= 0 and cls < CLASS_REP.size():
		s = _index.get(CLASS_REP[cls], 0)
	return maxi(s, 0)

static func sprite_count() -> int:
	return _bx.size()

static func frame_count(anim: int) -> int:
	var c: int = ANIM_COUNT[anim]
	return c

## True when sprite `kind` is a vehicle (VEH_SIZE cell, VEH_ORIGIN ground point).
static func is_vehicle(kind: int) -> bool:
	return kind >= 0 and kind < _bv.size() and _bv[kind] == 1

## Atlas region of frame i (wrapped) of anim for sprite `kind` (from sprite_index). facing >= 0 right, < 0 left.
## CELL x CELL for a unit, VEH_SIZE for a vehicle.
static func frame_rect(kind: int, anim: int, i: int, facing: int) -> Rect2:
	var c: int = ANIM_COUNT[anim]
	var col: int = ANIM_START[anim] + posmod(i, c)
	if kind < 0 or kind >= _bx.size():
		kind = 0
	if _bv[kind] == 1:
		return Rect2(_bx[kind] + col * VPX, _by[kind] + (VPY if facing < 0 else 0), VEH_SIZE.x, VEH_SIZE.y)
	return Rect2(_bx[kind] + col * PITCH, _by[kind] + (PITCH if facing < 0 else 0), CELL, CELL)

## Draw rect for sprite `kind` with its ground point at (0, 0): pass it with frame_rect() to the draw call.
static func dest_rect(kind: int) -> Rect2:
	if is_vehicle(kind):
		return Rect2(-VEH_ORIGIN, Vector2(VEH_SIZE))
	return Rect2(-UNIT_ORIGIN, Vector2(CELL, CELL))

## Ground point of sprite `kind` inside its cell.
static func sprite_origin(kind: int) -> Vector2:
	return VEH_ORIGIN if is_vehicle(kind) else UNIT_ORIGIN

## Top of the arms cart's pennant pole relative to its ground point, for the given facing (the left-facing cell is
## the right one flipped; the pole is 2 px wide, so its left column mirrors to W - 2 - x).
static func pennant_offset(facing: int) -> Vector2:
	var x: int = PENNANT_ANCHOR.x if facing >= 0 else VEH_SIZE.x - 2 - PENNANT_ANCHOR.x
	return Vector2(x, PENNANT_ANCHOR.y) - VEH_ORIGIN

static func wall_kind(id: String) -> int:
	return Wall.PALISADE if id == "palisade" else Wall.STONE

## mask bits N=1 E=2 S=4 W=8 (connected neighbours); stage 0 intact, 1 damaged. Origin WALL_ORIGIN.
static func wall_rect(kind: int, mask: int, stage: int) -> Rect2:
	return Rect2((mask & 15) * WPX, UNITS_H + (kind * 2 + (stage & 1)) * WPY, WALL_SIZE.x, WALL_SIZE.y)

## axis 0 = gate in an E-W wall, 1 = in an N-S wall; stage 0 intact, 1 damaged (cells 4-7, baked by _damage_gate).
## Origin WALL_ORIGIN.
static func gate_rect(axis: int, open: bool, stage: int = 0) -> Rect2:
	return Rect2(((stage & 1) * 4 + (axis & 1) * 2 + (1 if open else 0)) * WPX, GATE_Y, WALL_SIZE.x, WALL_SIZE.y)

## Origin TOWER_ORIGIN.
static func tower_rect(mask: int, stage: int) -> Rect2:
	return Rect2((mask & 15) * WPX, TOWER_Y + (stage & 1) * TPY, TOWER_SIZE.x, TOWER_SIZE.y)

static func team_tint(pid: int) -> Color:
	if pid < 0:
		return NEUTRAL_TINT
	var c: Color = TEAM_COLORS[posmod(pid, TEAM_COLORS.size())]
	return c

static func ship_look(id: String, facing8: int) -> Dictionary: return ShipSkins.texture_for(id, facing8) if ShipSkins.has_kind(id) else {}
static func air_look(id: String, facing8: int) -> Dictionary: return AirSkins.texture_for(id, facing8) if AirSkins.has_kind(id) else {}

## --- the atlas ------------------------------------------------------------------------------------------------

static func texture() -> Texture2D:
	if _tex == null:
		_tex = ImageTexture.create_from_image(image())
	return _tex

## The shared team material (one for every army sprite; the tint rides on the vertex colour).
static func material() -> ShaderMaterial:
	if _mat == null:
		var sh := Shader.new()
		sh.code = SHADER
		_mat = ShaderMaterial.new()
		_mat.shader = sh
		_mat.set_shader_parameter("fill_offset", Vector2(float(HW) / SIZE.x, 0.0))
	return _mat

## The baked atlas image (CPU side; tools and tests read it). Thread-safe: the view bakes it on a worker thread at boot
## (game/army_view.gd _ready) so the first army frame never waits ~1 s on the bake; a caller that comes while that bake
## runs waits for it instead of baking twice.
static func image() -> Image:
	_bake_lock.lock()
	if _img == null:
		_build()
	var im := _img
	_bake_lock.unlock()
	return im

static func baked_from(kind: int) -> String:
	image()
	return _src[kind] if kind >= 0 and kind < _src.size() else ""

static func walls_baked() -> bool:
	image()
	return _walls_ok

## CPU copy of what material() draws for region r with tint (for UI icons, sheets and tests). Allocates.
static func composite_rect(r: Rect2, tint: Color) -> Image:
	var im := image()
	var ri := Rect2i(r)
	var out := Image.create(ri.size.x, ri.size.y, false, Image.FORMAT_RGBA8)
	for y in ri.size.y:
		for x in ri.size.x:
			var d := im.get_pixel(ri.position.x + x, ri.position.y + y)
			var m := im.get_pixel(ri.position.x + x + HW, ri.position.y + y).a
			var a := d.a + m * (1.0 - d.a)
			if a <= 0.0:
				continue
			var rgb := Color(d.r * d.a + tint.r * m * (1.0 - d.a), d.g * d.a + tint.g * m * (1.0 - d.a),
				d.b * d.a + tint.b * m * (1.0 - d.a)) / a
			out.set_pixel(x, y, Color(rgb.r, rgb.g, rgb.b, a * tint.a))
	return out

static func _recipe(path: String) -> Script:
	if not ResourceLoader.exists(path):
		return null
	var s := load(path) as GDScript
	return s if s != null and s.can_instantiate() else null

static func _build() -> void:
	var t0 := Time.get_ticks_usec()
	var im := Image.create(SIZE.x, SIZE.y, false, Image.FORMAT_RGBA8)
	var beasts: Variant = _recipe(BEASTS_PATH)
	var walls: Variant = _recipe(WALLS_PATH)
	var baked := {}                         # source key -> frames dict
	var split := {}                         # source frame Image -> [detail, fill, detail flipped, fill flipped]
	var nu := Defs.UNITS.size()
	_src = PackedStringArray()
	for s in _bx.size():
		var id: String = Defs.UNITS[s].id if s < nu else EXTRA[s - nu]
		var key := ""
		if _bv[s] == 1:
			key = "vehicles:" + id
		elif AU.KINDS.has(id):
			key = "units:" + id
		elif beasts != null and beasts.KINDS.has(id):
			key = "beasts:" + id
		else:
			var cls: int = clampi(int(Defs.UNITS[s].cls), 0, BAKE_FALLBACK.size() - 1)
			var fb: String = BAKE_FALLBACK[cls]
			if id.begins_with("bandit_"):
				fb = "bandit_archer" if cls == Defs.Cls.ARCHER or cls == Defs.Cls.RIFLE or cls == Defs.Cls.AT \
					else "bandit_thug"
			key = "fallback:" + fb
		_src.append(key)
		if not baked.has(key):
			var kind := key.get_slice(":", 1)
			if key.begins_with("vehicles:"):
				baked[key] = AV.frames(kind)
			elif key.begins_with("beasts:") or (key.begins_with("fallback:") and not AU.KINDS.has(kind) \
					and beasts != null and beasts.KINDS.has(kind)):
				baked[key] = beasts.frames(kind)
			else:
				baked[key] = AU.frames(kind if AU.KINDS.has(kind) else "militia")
		var fr: Dictionary = baked[key]
		var veh := _bv[s] == 1
		for a in ANIM_NAMES.size():
			var arr: Array = fr.get(ANIM_NAMES[a], [])
			if arr.is_empty():
				continue
			for i in int(ANIM_COUNT[a]):
				var f: Image = arr[mini(i, arr.size() - 1)]
				if not split.has(f):
					split[f] = _split(f, true)
				var r := frame_rect(s, a, i, 1)
				_put(im, split[f], int(r.position.x), int(r.position.y), VPY if veh else PITCH)
	_walls_ok = walls != null
	if _walls_ok:
		for k in WALL_KINDS.size():
			for st in 2:
				for mask in 16:
					var r := wall_rect(k, mask, st)
					_blit_split(im, walls.wall(WALL_KINDS[k], mask, st), int(r.position.x), int(r.position.y), false)
		for g in 4:
			var gi: Image = walls.gate(g >> 1, (g & 1) == 1)
			var r := gate_rect(g >> 1, (g & 1) == 1)
			_blit_split(im, gi, int(r.position.x), int(r.position.y), false)
			r = gate_rect(g >> 1, (g & 1) == 1, 1)
			_blit_split(im, _damage_gate(gi, (g & 1) == 1), int(r.position.x), int(r.position.y), false)
		for st in 2:
			for mask in 16:
				var r := tower_rect(mask, st)
				_blit_split(im, walls.tower(mask, st), int(r.position.x), int(r.position.y), false)
	ShipSkins.bake_images()   # warships baked on the same worker
	AirSkins.bake_images()    # lane navy-n7b: warplanes too
	_img = im
	build_ms = (Time.get_ticks_usec() - t0) / 1000.0

## Split one frame into detail + fill and blit both at (x, y) (fill at x + HW); with `mirror`, also the flipped pair
## one PITCH row down.
static func _blit_split(dst: Image, src: Image, x: int, y: int, mirror: bool) -> void:
	_put(dst, _split(src, mirror), x, y, PITCH if mirror else 0)

## Blit a split frame at (x, y) (fill at x + HW); dy > 0 also blits the flipped pair dy rows down.
static func _put(dst: Image, p: Array, x: int, y: int, dy: int) -> void:
	var det: Image = p[0]
	var full := Rect2i(Vector2i.ZERO, det.get_size())
	dst.blit_rect(det, full, Vector2i(x, y))
	dst.blit_rect(p[1], full, Vector2i(x + HW, y))
	if dy > 0 and p.size() > 2:
		dst.blit_rect(p[2], full, Vector2i(x, y + dy))
		dst.blit_rect(p[3], full, Vector2i(x + HW, y + dy))

## [detail, fill] of one frame (+ [detail flipped, fill flipped] with `mirror`). Only the frame's used rect is
## scanned (the rest is clear in both halves).
static func _split(src: Image, mirror: bool) -> Array:
	var f := src
	if f.get_format() != Image.FORMAT_RGBA8:
		f = src.duplicate() as Image
		f.convert(Image.FORMAT_RGBA8)
	var w := f.get_width()
	var h := f.get_height()
	var d := f.get_data()
	var m := PackedByteArray()
	m.resize(d.size())
	var used := f.get_used_rect()
	var stride := w * 4
	for y in range(used.position.y, used.end.y):
		var k := y * stride + used.position.x * 4
		var n := y * stride + used.end.x * 4
		while k < n:
			if d[k] == 255 and d[k + 1] == 0 and d[k + 3] > 0 and d[k + 2] >= 195 and d[k + 2] <= 235:
				var tone: int = clampi(int((d[k + 2] - 195) * 0.1), 0, 3)
				var al: int = d[k + 3]
				m[k] = 255
				m[k + 1] = 255
				m[k + 2] = 255
				m[k + 3] = al
				var c: Array = _WHITE8 if tone == 3 else _INK8
				d[k] = c[0]
				d[k + 1] = c[1]
				d[k + 2] = c[2]
				d[k + 3] = int(round(float(_TONE_A[tone]) * al))
			k += 4
	var det := Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, d)
	var fil := Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, m)
	if not mirror:
		return [det, fil]
	var detf := det.duplicate() as Image
	var filf := fil.duplicate() as Image
	detf.flip_x()
	filf.flip_x()
	return [det, fil, detf, filf]

## The wall recipe draws gates intact only, so the bake breaks a copy for stage 1 (hp under half, as walls and
## towers): a closed gate's door / gatehouse face gets a smashed, jagged top and a split down its middle; every
## gate loses a bite from its right-hand post and drops splinters at its foot. Cut edges get the 1 px INK outline
## like the recipes' own notches. Same cell and origin; nothing cut at or below the ground line (paving, road).
static func _damage_gate(src: Image, open: bool) -> Image:
	var im := src.duplicate() as Image
	if im.get_format() != Image.FORMAT_RGBA8:
		im.convert(Image.FORMAT_RGBA8)
	var w := im.get_width()
	var h := im.get_height()
	var used := im.get_used_rect()
	if used.size.x < 10:
		return im
	var ink := Color8(_INK8[0], _INK8[1], _INK8[2])
	var none := Color(0, 0, 0, 0)
	var ground := WALL_ORIGIN.y - 3
	var x0 := used.position.x
	var uw := used.size.x
	var cut := PackedByteArray()
	cut.resize(w * h)
	var top := PackedInt32Array()
	top.resize(w)
	for x in w:
		top[x] = -1
		for y in h:
			if im.get_pixel(x, y).a > 0.5:
				top[x] = y
				break
	var chip := Color(0, 0, 0, 0)
	var spans: Array = [[x0 + uw - 7, x0 + uw - 3, [5, 5, 5, 5]]]   # [from, to, depth per column]
	if not open:
		var jag := [3, 6, 9, 5, 2, 7, 10, 6, 4, 8, 5, 3]
		var a := x0 + uw * 3 / 10
		var b := x0 + uw * 7 / 10
		var d := []
		for x in range(a, b):
			d.append(jag[(x - a) % jag.size()])
		spans.append([a, b, d])
	for sp in spans:
		var dd: Array = sp[2]
		for x in range(int(sp[0]), int(sp[1])):
			if x < 0 or x >= w or top[x] < 0:
				continue
			for y in range(top[x], mini(top[x] + int(dd[x - int(sp[0])]), ground)):
				var c := im.get_pixel(x, y)
				if chip.a == 0.0 and c.a > 0.5 and not (c.r > 0.99 and c.g < 0.01):
					chip = c
				im.set_pixel(x, y, none)
				cut[y * w + x] = 1
	# Ink every surviving pixel that now borders a cut one.
	for y in h:
		for x in w:
			if cut[y * w + x] == 1 or im.get_pixel(x, y).a <= 0.5:
				continue
			if (x > 0 and cut[y * w + x - 1] == 1) or (x < w - 1 and cut[y * w + x + 1] == 1) \
					or (y > 0 and cut[(y - 1) * w + x] == 1) or (y < h - 1 and cut[(y + 1) * w + x] == 1):
				im.set_pixel(x, y, ink)
	# The split: a zig-zag ink line down the middle of a closed door, from the broken top toward the ground.
	if not open:
		var cx := x0 + uw / 2
		var y := 0
		while y < h and (cut[y * w + cx] == 1 or im.get_pixel(cx, y).a <= 0.5):
			y += 1
		var zig := [0, 0, 1, 1, 0, 0, -1, -1, 0, 0, 1, 1]
		for i in zig.size():
			var yy := y + i
			var xx := cx + int(zig[i])
			if yy >= ground or yy >= h:
				break
			if im.get_pixel(xx, yy).a > 0.5:
				im.set_pixel(xx, yy, ink)
	# Splinters / broken stone at the foot, in front of the gate: three ink-ringed chips of what broke off.
	if chip.a == 0.0:
		chip = Color8(0x6f, 0x6c, 0x78)
	var foot := WALL_ORIGIN.y + 5
	var chx := [4, uw / 2 + 2, uw - 9]
	var chy := [1, 4, 0]
	for k in 3:
		var cx2: int = x0 + int(chx[k])
		var cy2: int = foot + int(chy[k])
		var cells := [Vector2i(0, 0), Vector2i(1, 0), Vector2i(-1, 1), Vector2i(0, 1), Vector2i(1, 1), Vector2i(2, 1)]
		if k == 1:
			cells = [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1)]
		for o in cells:
			for n in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]:
				var q: Vector2i = Vector2i(cx2, cy2) + o + n
				if q.x >= 0 and q.x < w and q.y >= 0 and q.y < h and not cells.has(o + n):
					im.set_pixelv(q, ink)
		for o in cells:
			var q: Vector2i = Vector2i(cx2, cy2) + o
			if q.x >= 0 and q.x < w and q.y >= 0 and q.y < h:
				im.set_pixelv(q, chip)
	return im
