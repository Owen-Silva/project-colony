extends RefCounted
## SPACE: the launch pad and the rocket on it in the world view, from game/art/space_art.gd. Owned by colony_view, which
## calls made() with a pad's record, track() each frame (it only does work when the look changes) and freed().
## The pictures are big and most worlds never show one, so they are not in the start-up atlas: the first pad on the map
## (or in the hand) has them drawn on a worker thread, and the pad shows as soon as they are there.
## Order on a pad (space-art.md): pad, the rocket's shadow, the rocket, the tower's arms, hoses and frost while it fills.

const SpaceArt = preload("res://game/art/space_art.gd")
const KeyMask = preload("res://game/key_mask.gd")
const Pad = preload("res://sim/space/pad.gd")
const Defs = preload("res://sim/defs.gd")
const OrbitArt = preload("res://ui/orbit_art.gd")

const STAGES := ["pad.b1", "pad.b2", "pad.b3", "pad"]      # the building site in three steps, then the finished pad
const NOSE_ROW := 10                                       # the rocket picture's rows from nose to feet
const FOOT_ROW := 214
const SHOES := 60                                          # px right of the rocket's middle its lowest shadow reaches
## A ship on the pad by its kind (Ships.Kind): its picture, the rows from nose to feet, how far right its shadow starts.
const SHIPS := [["rocket", NOSE_ROW, FOOT_ROW, SHOES], ["fighter", 0, 88, 22], ["platform", 0, 80, 68]]
const FUEL := ["pad.fuel", "pad.fuel.fighter", "pad.fuel.platform"]    # its hoses: they end on that ship

static var _made := {}            # name -> {"im": Image, "o": origin, "st": key mask stamps}: written by the worker
static var _task := -1            # the worker's task while it runs
static var _tex := {}             # name -> ImageTexture (main thread)
static var _frames: SpriteFrames = null

var mask                          # the level view's key mask: lit windows on pad and rocket at night
var ports: Dictionary             # colony_view.port_views: the night lamps read it
var stand := {}                    # SPACE: ship id -> the rocket that stands in the open (game/ship_view.gd): it fades too
var _stood := 0                    # how many of them the last time
var _pads := {}                   # building id -> {"s", "sh", "rs", "rk", "arms", "fuel", "look"}

func _init(p_mask, p_ports: Dictionary) -> void:
	mask = p_mask
	ports = p_ports

static func draws(kind: String) -> bool:
	return kind == Pad.KIND

# --- The pictures ----------------------------------------------------------------------------------------

## True once every picture is there; the first call starts the worker.
static func ready() -> bool:
	if not _tex.is_empty():
		return true
	if _task < 0:
		KeyMask.lut()                 # its table is made on the main thread first
		_task = WorkerThreadPool.add_task(_draw_all, false, "launch pad pictures")
		return false
	if not WorkerThreadPool.is_task_completed(_task):
		return false
	finish()
	return true

## Wait for the worker and make the textures (tests and picture tools call it to have them at once).
static func finish() -> void:
	if not _tex.is_empty():
		return
	if _task < 0:
		ready()
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	for n: String in _made:
		_tex[n] = ImageTexture.create_from_image(_made[n].im)
		_made[n].im = null
	_frames = SpriteFrames.new()
	for b: String in FUEL:
		_frames.add_animation(b)
		_frames.set_animation_speed(b, SpaceArt.FPS)
		for n: String in SpaceArt.frames(b):
			_frames.add_frame(b, _tex[n])

static func _draw_all() -> void:
	var out := {}
	var moving: Array = ["rocket.down"]
	for n: String in FUEL + ["pad.start", "pad.launch", "flame.up", "flame.down", "trail"]:
		moving.append_array(SpaceArt.frames(n))
	for n: String in STAGES + ["rocket", "pad.arms"] + moving:
		var im := SpaceArt.make(n)
		var o := SpaceArt.origin(n)
		var at := o - (SpaceArt.ROCKET_ON_PAD if n == "rocket" else Vector2i.ZERO)   # the mask counts from the pad's foot
		out[n] = {"o": o, "st": {} if n in moving and n != "rocket.down" else KeyMask.stamps(im, at)}
		im.generate_mipmaps()
		out[n]["im"] = im
	for n: String in STAGES + ["rocket", "rocket.down"]:
		var sh := SpaceArt.make_shadow(n)
		(sh.im as Image).generate_mipmaps()
		out[n + ".shadow"] = {"im": sh.im, "o": sh.o, "st": {}}
	for k in range(1, SHIPS.size()):
		_draw_craft(out, SHIPS[k][0])
	_made = out

## Fighter and platform: their own pictures from the orbit screen, four times as big. "<name>" stands on a pad,
## "<name>.down" in the open or flies: only the place their lit windows count from differs.
static func _draw_craft(out: Dictionary, n: String) -> void:
	var im := OrbitArt._map_image(OrbitArt._inks(), n + ".own")
	im = im.get_region(im.get_used_rect())
	if n == "fighter":
		im.rotate_90(COUNTERCLOCKWISE)                       # nose up: it stands on its tail
	im = _twice(_twice(im))
	var o := Vector2i(im.get_width() / 2, im.get_height())
	var sh := Image.create_empty(o.x * 2 + o.y * 3 / 10 + 12, o.y + o.y / 10 + 12, false, Image.FORMAT_RGBA8)
	SpaceArt._sh_solid(sh, im, o, 1, 0.34, 9.0, 6)
	var on_pad := KeyMask.stamps(im, o - SpaceArt.ROCKET_ON_PAD)
	var alone := KeyMask.stamps(im, o)
	im.generate_mipmaps()
	sh.generate_mipmaps()
	out[n] = {"im": im, "o": o, "st": on_pad}
	out[n + ".down"] = {"im": im, "o": o, "st": alone}
	for s: String in [n, n + ".down"]:
		out[s + ".shadow"] = {"im": sh, "o": o, "st": {}}

## A picture twice as big with its slanting edges kept clean (Scale2x): no new colours, so lit windows stay lit.
static func _twice(im: Image) -> Image:
	var w := im.get_width()
	var h := im.get_height()
	var out := Image.create_empty(w * 2, h * 2, false, Image.FORMAT_RGBA8)
	for y in h:
		for x in w:
			var c := im.get_pixel(x, y)
			var up := im.get_pixel(x, maxi(y - 1, 0))
			var dn := im.get_pixel(x, mini(y + 1, h - 1))
			var le := im.get_pixel(maxi(x - 1, 0), y)
			var ri := im.get_pixel(mini(x + 1, w - 1), y)
			var edge := up != dn and le != ri
			out.set_pixel(x * 2, y * 2, le if edge and le == up else c)
			out.set_pixel(x * 2 + 1, y * 2, ri if edge and ri == up else c)
			out.set_pixel(x * 2, y * 2 + 1, le if edge and le == dn else c)
			out.set_pixel(x * 2 + 1, y * 2 + 1, ri if edge and ri == dn else c)
	return out

static func _sprite(n: String, at := Vector2.ZERO) -> Sprite2D:
	var s := Sprite2D.new()
	s.centered = false
	s.position = at
	s.set_meta("n", "")
	_show(s, n)
	return s

static func _show(s: Sprite2D, n: String) -> void:
	if String(s.get_meta("n")) == n or not _tex.has(n):
		return
	s.set_meta("n", n)
	s.texture = _tex[n]
	s.offset = -Vector2(_made[n].o)

## The finished pad for the building in hand: [texture, its top left from the foot], or [] while it is being drawn.
static func ghost() -> Array:
	return [_tex["pad"], -Vector2(_made["pad"].o)] if ready() else []

# --- A pad on the map ------------------------------------------------------------------------------------

## The sprites of pad b, made with its record e (colony_view frees e.s and e.sh; the parts are children of e.s).
func made(b: Dictionary, e: Dictionary, ysort: Node, shadows: Node) -> void:
	e.s = _sprite("")
	ysort.add_child(e.s)
	e.sh = _sprite("")
	shadows.add_child(e.sh)
	_pads[int(b.id)] = {"s": e.s, "sh": e.sh, "rs": null, "rk": null, "arms": null, "fuel": null, "look": -1}

## What pad b looks like, in one number: the site's step, or the ship's kind, its state and how much of it stands.
static func look_of(b: Dictionary) -> int:
	if not b.done:
		return clampi(int(b.progress) * 3 / maxi(1, Defs.build_of(b) * 100), 0, 2)
	return 10000 * Pad.kind_of(b) + 1000 * (1 + Pad.state(b)) + (Pad.built_pct(b) if b.has("rk") else 0)

## The ship on pad b is still in the air before my eyes (game/ship_view.gd): the pad stands empty until it is down.
func coming(b: Dictionary, on: bool) -> void:
	var r = _pads.get(int(b.id))
	if r != null and r.get("coming", false) != on:
		r["coming"] = on
		r.look = -1
		track(b)

func track(b: Dictionary, now := 0) -> void:
	var r = _pads.get(int(b.id))
	if r == null or not ready():
		return
	var look := look_of(b)
	if look == int(r.look):
		return
	if not b.has("rk") and int(r.look) >= 2000:
		r["went"] = now                  # what stood here is gone since this tick (game/ship_view.gd _left_pad)
	r.look = look
	var n: String = STAGES[look] if look < 1000 else "pad"
	_show(r.s, n)
	_show(r.sh, n + ".shadow")
	var st := Pad.state(b) if look >= 1000 and not r.get("coming", false) else Pad.EMPTY
	if st != Pad.EMPTY and r.rk == null:
		var at := Vector2(SpaceArt.ROCKET_ON_PAD)
		r.rs = _sprite("rocket.shadow", at)
		r.rk = _sprite("rocket", at)
		r.arms = _sprite("pad.arms")
		var f := AnimatedSprite2D.new()
		f.sprite_frames = _frames
		f.centered = false
		f.offset = -Vector2(_made["pad.fuel0"].o)
		r.fuel = f
		for k in ["rs", "rk", "arms", "fuel"]:
			r.s.add_child(r[k])
	var ship: Array = SHIPS[Pad.kind_of(b)]
	if r.rk != null:
		var top := _top_row(b)
		if st != Pad.EMPTY:
			_show(r.rk, ship[0])
			_show(r.rs, ship[0] + ".shadow")
		r.rk.visible = st != Pad.EMPTY and top < ship[2]
		r.rs.visible = r.rk.visible
		r.arms.visible = st != Pad.EMPTY and ship[0] == "rocket"      # the tower's arms reach for a tall hull only
		r.fuel.visible = st == Pad.FILLING
		if r.fuel.visible:
			r.fuel.play(FUEL[Pad.kind_of(b)])
		if r.rk.visible:
			_cut(r, ship, top)
	_night(int(b.id), r, look, st, ship[0], _top_row(b))
	r.tall = r.rk != null and r.rk.visible and top_of(r) < -TALL_PX

const TALL_PX := 208                 # art this high over the pad's foot (48 px over its back edge) hides people behind it

func top_of(r: Dictionary) -> int:
	return int(r.rk.position.y + r.rk.offset.y)

## The pads whose rocket fades in front of the hero and my people (game/tall_fade.gd), as its entries: e.s is the pad, its
## parts wear the same material.
func tall_in(out: Dictionary, fade) -> void:
	for id: int in _pads:
		var r: Dictionary = _pads[id]
		if not r.get("tall", false) or not is_instance_valid(r.s):
			if out.erase(id):
				fade.forget(id)
				if is_instance_valid(r.s):
					r.s.material = null
			continue
		if not out.has(id):
			for k in ["rk", "arms"]:
				r[k].use_parent_material = true
			out[id] = entry(r.s, Rect2(-Vector2(_made["pad"].o), r.s.texture.get_size()))
		out[id].gbox = Rect2(r.s.global_position + out[id].box.position, out[id].box.size)
	for id: int in stand:                # under its minus number: no building has that
		var s: Sprite2D = stand[id]
		if is_instance_valid(s):
			if not out.has(-id):
				out[-id] = entry(s, Rect2(s.offset, s.texture.get_size()))
			out[-id].gbox = Rect2(s.global_position + s.offset, s.texture.get_size())
	if out.size() > 0 and _stood > 0:
		for id in out.keys():
			if int(id) < 0 and not stand.has(-int(id)):
				out.erase(id)
				fade.forget(id)
	_stood = stand.size()

static func entry(s: Sprite2D, box: Rect2) -> Dictionary:
	return {"s": s, "key": "", "box": box, "gbox": Rect2(), "cut": null, "oy": 0, "tall": 0, "sc": null, "whole": true}

## The first row of the ship's picture that is built: it grows from its feet up.
static func _top_row(b: Dictionary) -> int:
	var p := Pad.built_pct(b) if b.has("rk") else 0
	var ship: Array = SHIPS[Pad.kind_of(b)]
	return 0 if p >= 100 else ship[2] - (ship[2] - ship[1]) * p / 100

func _cut(r: Dictionary, ship: Array, top: int) -> void:
	var o := Vector2(_made[ship[0]].o)
	r.rk.region_enabled = top > 0
	r.rk.region_rect = Rect2(0, top, r.rk.texture.get_width(), r.rk.texture.get_height() - top)
	r.rk.offset = Vector2(-o.x, top - o.y)
	r.rs.region_enabled = top > 0       # its shadow falls to the right: 3 px for every 10 px of height
	r.rs.region_rect = Rect2(0, 0, minf(o.x + ship[3] + (ship[2] - top) * 0.3, r.rs.texture.get_width()), r.rs.texture.get_height())

## The night: which pixels of pad and ship may shine, and the lamps' pools of light. The main lamp comes first. The two
## small ships stand in the light of the pad's own lamp, the rocket is too tall for it and has one more.
func _night(id: int, r: Dictionary, look: int, st: int, ship: String, top: int) -> void:
	var foot_row: int = _made[ship].o.y - SpaceArt.ROCKET_ON_PAD.y
	var on: Array = [_lit(r.s, STAGES[look] if look < 1000 else "pad", null)]
	if st != Pad.EMPTY:
		on.append(_lit(r.s, ship, null if top == 0 else top - foot_row))
		if ship == "rocket":
			on.append(_lit(r.s, "pad.arms", null))
	mask.more[id] = on
	mask.dirty = true
	var key := "space:%d" % id
	if look < 1000:
		ports.erase(key)
		return
	var lamps: Array = []
	if st != Pad.EMPTY and top == 0 and ship == "rocket":
		for l: Array in SpaceArt.lights("rocket"):
			lamps.append([r.s, Vector2(l[0] + SpaceArt.ROCKET_ON_PAD), l[1], l[2]])
	var pl := SpaceArt.lights("pad")
	for i in pl.size():                 # the floodlight on the table is the last of the pad's: it goes before the others
		var l: Array = pl[(i + pl.size() - 1) % pl.size()]
		lamps.append([r.s, Vector2(l[0]), l[1], l[2]])
	ports[key] = {"glows": [], "lamps": lamps, "space": true}

static func _lit(host: Node2D, n: String, cut) -> Dictionary:
	return {"s": host, "key": n, "cut": cut, "oy": 0, "sc": null, "st": _made[n].st}

func freed(id: int) -> void:
	if _pads.erase(id):
		ports.erase("space:%d" % id)
		mask.more.erase(id)
		mask.dirty = true

## The pad moved on the screen's own ground (the floating origin): the mask has to be made again.
func moved(id: int) -> void:
	if _pads.has(id):
		mask.dirty = true
