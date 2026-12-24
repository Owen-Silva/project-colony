extends RefCounted
## SPACE: the ships in the world I see: one that stands in the open, one that goes up from its pad, one that comes down.
## Rocket, fighter and platform each with its own picture (SpaceView.SHIPS). A ship on its pad is the pad's own picture
## (game/space_view.gd), one in orbit is not here. Everybody near sees the same show: it is worked out
## from the ship's row alone (start and end tick), so nothing here is sent or saved.
## game/space_ui.gd owns it, game/main.gd steps it each frame while any ship exists. No ship in the game = no work.

const SpaceView = preload("res://game/space_view.gd")
const SpaceArt = preload("res://game/art/space_art.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Ships = preload("res://sim/space/ship.gd")
const Pad = preload("res://sim/space/pad.gd")
const Defs = preload("res://sim/defs.gd")
const MeView = preload("res://game/me_view.gd")
const TPX := Defs.TILE_PX

enum {STAND, UP, DOWN, GONE}
const LOOK_S := 0.25                   # seconds between two looks at the ships (at once when one starts or lands)
const FIRE_S := 1.5                    # engines burn this long before the rocket leaves the ground
const UP_S := 10.0                     # the whole launch, smoke included
const DOWN_S := 6.0                    # the last seconds of a flight, coming down
const LATE_S := 4.0                    # a ship in orbit is down in the tick of its order: my eyes see it come down this much later
const SMOKE_S := 2.0                   # smoke left over after a landing
const GONE_S := 2.5                    # a used up rocket stands this long, then it is taken away
const PULL := 60.0                     # px per second squared, half of the climb
const FADE_AT := 550.0                 # px up: it starts to fade
const FADE_PX := 400.0                 # and is gone this much higher, 5.5 seconds after the start
const LOOK_AWAY_S := 6.0               # a launch is over for my eyes: the camera rests, the flight screen opens
const TURN_S := 4.5                    # so long before a landing my eyes turn to the place
const FLY_Z := 3                       # in the air: over the fog and the selection (= game/army_view.gd's planes)
const ENGINE := Vector2(0, -8)
const TO_PAD := Vector2(0, 55)         # from the rocket's foot to the foot of the pad under it: smoke counts from there
const ONE_FLAME := 32                  # px wide: the middle one of the rocket's three flames, for the two small ships

var main
var _v := {}                           # ship id -> its record
var _from := {}                        # ship id -> where it stood last: a launch goes up from there
var _high := {}                        # ship id -> its row (Universe.ships()): the last time I looked it was in orbit
var _full := {}                        # the pads of the planet on the screen with something on them: pad id -> true
var _full_known := false               # looked at since I came to this planet
var _uni                               # the game the places above belong to
var _sim                               # the world whose ships stand here
var _sig := 0
var _wait := 0.0

func _init(p_main) -> void:
	main = p_main

## Something is still on the screen though the last ship is gone from the lists.
func busy() -> bool:
	return not _v.is_empty()

## One was in orbit when I looked last: when it lands empty its row is gone at once, and I still have to look once more.
func due() -> bool:
	return busy() or not _high.is_empty()

## Another planet, another game: nothing of the old one stays.
func reset() -> void:
	for id: int in _v.keys():
		_free(id)
	_wait = 0.0
	_full_known = false
	_sim = main.sim
	if _uni != main.uni:
		_uni = main.uni
		_from.clear()
		_high.clear()

## Have I looked at the ships of the planet on the screen yet? (always, before their pictures are made)
func looked() -> bool:
	return _sim == main.sim or not SpaceView.ready()

func step(delta: float) -> void:
	if not SpaceView.ready():
		return
	if _sim != main.sim:
		reset()
	var sig := 0
	for r: Dictionary in main.uni.fleet.rows:
		sig = sig * 31 + int(r.id) * 7 + int(r.ph) * 5 + int(r.get("pad", 0))
	_wait -= delta
	if sig != _sig or _wait <= 0.0:
		_sig = sig
		look()
	for id: int in _v.keys():
		_move(id)

## Which ships are here and what each one does.
func look() -> void:
	_wait = LOOK_S
	if not SpaceView.ready() or _sim != main.sim:
		return
	var uni = main.uni
	var body: int = main.space_ui.here()
	var there := {}
	var up := {}                         # on their way into orbit: they do not come down here
	for r: Dictionary in uni.fleet.rows:
		if r.has("stay"):
			up[int(r.id)] = true
	for r: Dictionary in uni.ships():
		var id := int(r.id)
		there[id] = true
		if int(r.phase) == Ships.Ph.ORBIT:
			_from.erase(id)              # it comes down from there: no launch from where it stood long ago
			_high[id] = r
		elif int(r.phase) == 1:
			_high.erase(id)
		if int(r.phase) == 0:
			_loading(r, body)
		elif int(r.phase) == 1:
			var left := (int(r.end) - int(uni.tick)) / float(Defs.TICK_RATE)
			if up.has(id) and int(r["from"]) == body and not _from.has(id):
				_left_pad(r, body)
			if int(r["from"]) == body and _from.has(id) and int(_from[id].body) == body and _secs(int(r.start)) < UP_S:
				_make(id, UP, _from[id], r)
			elif int(r.to) == body and left <= DOWN_S and not up.has(id):
				var p := _landing(r)
				if not p.is_empty():
					_make(id, DOWN, p, r)
				elif _v.has(id):
					_free(id)
			elif _v.has(id) and (_v[id].mode != UP or _secs(_v[id].t0) >= UP_S):
				_free(id)
		elif _v.has(id) and (int(r.phase) != 2 or _v[id].mode == UP):
			_end(id)
		elif _v.has(id):
			_free(id)                    # it found no place and waits up there
	for id: int in _v.keys():
		if not there.has(id):
			if _v[id].has("late") and _v[id].mode == DOWN:
				_on_its_pad(id)
			else:
				_end(id)
	for id: int in _from.keys():
		if not there.has(id):
			_from.erase(id)
	for id: int in _high.keys():
		if not there.has(id):
			if int(_high[id].to) == body and _full_known:
				_given_back(id, _high[id])
			_high.erase(id)
	_full.clear()
	_full_known = not _high.is_empty()
	for r: Dictionary in _high.values():
		if int(r.to) == body:
			for pad: int in Pad.of(main.sim, int(r.owner)):
				if main.sim.player(int(r.owner)).colony.building(pad).has("rk"):
					_full[pad] = true

## An empty ship that lands on a pad at home is no ship any more, the pad has it (Flights._used_up). It came down on the
## pad of its owner that was empty when I looked last. A ship shot down has none.
func _given_back(id: int, r: Dictionary) -> void:
	for pad: int in Pad.of(main.sim, int(r.owner)):
		var b: Dictionary = main.sim.player(int(r.owner)).colony.building(pad)
		if not _full.has(pad) and Pad.state(b) >= Pad.FILLING and Pad.kind_of(b) == int(r.kind):
			_full[pad] = true
			_comes_down(id, {"body": int(r.to), "pad": {"x": b.x, "y": b.y, "w": b.w, "h": b.h}, "at": Vector2i(-1, -1)}, r, int(main.uni.tick), b)
			return

## Out of orbit: down since tick `now`, for my eyes LATE_S later. b: the pad it came down on, null = in the open.
func _comes_down(id: int, p: Dictionary, r: Dictionary, now: int, b) -> void:
	_make(id, DOWN, p, r, now + int(LATE_S * Defs.TICK_RATE))
	if b != null and _v.has(id):
		_v[id].b = b
		_v[id].late = true
		main.colony_view.space_view.coming(b, true)

## It came down on a pad: the pad shows the ship, here only the smoke is left. Out of orbit it is still in the air before my
## eyes for a while, and its pad looks empty.
func _on_its_pad(id: int) -> void:
	var r: Dictionary = _v[id]
	if r.has("b"):
		if not r.landed:
			main.colony_view.space_view.coming(r.b, true)     # the pad's picture may have been made only now
			return
		_show_on_pad(r)
	r.rocket.visible = false
	r.shadow.visible = false
	if r.mode != DOWN or _secs(r.t0) >= SMOKE_S:
		_free(id)

func _loading(r: Dictionary, body: int) -> void:
	var id := int(r.id)
	var fell := _high.erase(id)
	var p := {}
	var b = null
	if int(r.pad) < 0:
		p = {"body": int(r["from"]), "pad": {}, "at": r.at}
	else:
		var s = main.uni.bodies.get(int(r["from"]))
		var c = s.player(int(r.owner)).colony if s != null else null
		b = c.building(int(r.pad)) if c != null else null
		if b != null:
			p = {"body": int(r["from"]), "pad": {"x": b.x, "y": b.y, "w": b.w, "h": b.h}, "at": Vector2i(-1, -1)}
	if not p.is_empty():
		_from[id] = p
		if fell and int(p.body) == body:
			_comes_down(id, p, r, int(r.end), b)
	if p.is_empty() or int(p.body) != body or (int(r.pad) >= 0 and not _v.has(id)):
		if _v.has(id):
			_free(id)
		return
	if int(r.pad) >= 0:
		_on_its_pad(id)
		return
	if _v.has(id) and _v[id].mode == DOWN:
		if _secs(_v[id].t0) >= SMOKE_S:
			_v[id].mode = STAND
	else:                                # it came down only just now, and my eyes came with it: the last smoke is still there
		_make(id, DOWN if _secs(int(r.end)) < SMOKE_S - 0.5 else STAND, p, r)

func _show_on_pad(r: Dictionary) -> void:
	main.colony_view.space_view.coming(r.b, false)
	r.erase("b")

## A ship nobody loaded goes up in the tick of its order: I never saw its row on the pad. It is the pad of its owner that
## emptied last, since that order.
func _left_pad(r: Dictionary, body: int) -> void:
	var s = main.sim
	var last: int = int(s.tick) - (int(main.uni.tick) - int(r.start)) - 1
	var from := 0
	for pad: int in Pad.of(s, int(r.owner)):
		var went := int(main.colony_view.space_view._pads.get(pad, {}).get("went", -1))
		if went > last:
			last = went
			from = pad
	if from > 0:
		main.colony_view.space_view._pads[from].erase("went")
		var b: Dictionary = s.player(int(r.owner)).colony.building(from)
		_from[int(r.id)] = {"body": body, "pad": {"x": b.x, "y": b.y, "w": b.w, "h": b.h}, "at": Vector2i(-1, -1)}

## Where a ship on its way comes down: {} = nobody knows yet.
func _landing(r: Dictionary) -> Dictionary:
	var s = main.sim
	var at: Vector2i = r.at if r.at.x >= 0 else Manifest.pad_at(s, int(r.owner))
	if at.x < 0:
		return {}
	var pad: int = Manifest.pad_under(s, int(r.owner), at)
	if pad > 0:
		var b: Dictionary = s.player(int(r.owner)).colony.building(pad)
		return {"body": int(r.to), "pad": {"x": b.x, "y": b.y, "w": b.w, "h": b.h}, "at": at}
	return {"body": int(r.to), "pad": {}, "at": at}

## Its row is gone, or it waits up there: what I still show ends.
func _end(id: int) -> void:
	var r: Dictionary = _v[id]
	if r.mode == GONE:
		return
	if r.mode == UP:
		if _secs(r.t0) >= UP_S:
			_free(id)
		return
	r.mode = GONE
	r.t0 = int(main.uni.tick)

## The tile a ship stands on, starts from or comes down on, (-1, -1) = not known here.
func tile_of(r: Dictionary) -> Vector2i:
	var p: Dictionary = _from.get(int(r.id), {}) if int(r.phase) == 1 and int(r["from"]) == main.space_ui.here() else _landing(r)
	if p.is_empty():
		return Vector2i(-1, -1)
	return p.at if p.pad.is_empty() else Vector2i(int(p.pad.x) + int(p.pad.w) / 2, int(p.pad.y) + int(p.pad.h) / 2)

func _seen(p: Dictionary, owner: int) -> bool:
	if owner == main.me:
		return true
	var t: Vector2i = p.at if p.pad.is_empty() else Vector2i(int(p.pad.x) + int(p.pad.w) / 2, int(p.pad.y) + int(p.pad.h) / 2)
	var ex = main.colony_view.get("_fog_ex")
	return ex == null or MeView.sees_built(ex, t.x, t.y)

## The ship of this row as SpaceView.SHIPS has it: [picture, first row, foot row, half its width].
static func ship_of(row: Dictionary) -> Array:
	return SpaceView.SHIPS[clampi(int(row.get("kind", 0)), 0, SpaceView.SHIPS.size() - 1)]

## The middle of the standing ship, px over its foot.
static func middle(row: Dictionary) -> float:
	var ship := ship_of(row)
	return (SpaceArt.ROCKET_H if ship[0] == "rocket" else int(ship[2])) * 0.5

## t0: the tick of its start or its landing when the picture has one of its own, -1 = the row's.
func _make(id: int, mode: int, p: Dictionary, row: Dictionary, t0 := -1) -> void:
	if _v.has(id):
		if _v[id].mode == mode and _v[id].p == p:
			return
		_free(id)
	if not _seen(p, int(row.owner)):
		return
	var cv = main.colony_view
	var on_pad: bool = not p.pad.is_empty()
	var r := {"mode": mode, "p": p, "row": row, "t0": 0, "on_pad": on_pad, "landed": false, "blast": -1, "puffs": 0, "heard": false}
	r.t0 = t0 if t0 >= 0 else (int(row.start) if mode == UP else (int(row.end) if mode == DOWN else int(main.uni.tick)))
	r.n = Node2D.new()
	r.n.name = "Ship%d" % id
	r.m = Node2D.new()                  # stands where the rocket's foot is: the night's lamps and lit windows count from it
	r.n.add_child(r.m)
	var pic: String = ship_of(row)[0] + ("" if mode == UP and on_pad else ".down")
	r.shadow = SpaceView._sprite(pic + ".shadow")
	if on_pad:
		r.n.add_child(r.shadow)         # it falls on the pad
	else:
		cv.shadows.add_child(r.shadow)  # on the ground, under everybody
	r.smoke = SpaceView._sprite("pad.start0")
	r.smoke.visible = false
	r.n.add_child(r.smoke)
	r.trail = Node2D.new()
	r.n.add_child(r.trail)
	r.flame = SpaceView._sprite("flame.up0")
	r.flame.visible = false
	r.flame.region_enabled = true
	r.n.add_child(r.flame)
	r.rocket = SpaceView._sprite(pic)
	r.n.add_child(r.rocket)
	r.host = Node2D.new()               # the lit windows are counted in the y-sorted world's own px
	cv.ysort.add_child(r.host)
	cv.ysort.add_child(r.n)
	_v[id] = r
	_move(id)

func _free(id: int) -> void:
	var r: Dictionary = _v[id]
	_v.erase(id)
	if r.has("b"):
		_show_on_pad(r)
	for n in [r.n, r.host, r.shadow]:
		if is_instance_valid(n):
			n.queue_free()
	var cv = main.colony_view
	cv.space_view.stand.erase(id)
	cv.port_views.erase("space:ship%d" % id)
	if cv.space_view.mask.more.erase("ship%d" % id):
		cv.space_view.mask.dirty = true

## Seconds since tick t0, smooth between two ticks (minus = still to come).
func _secs(t0: int) -> float:
	return (int(main.uni.tick) - t0 - 1 + float(main.colony_view.alpha)) / float(Defs.TICK_RATE)

## How high it is over its place, px.
static func _rise(mode: int, t: float) -> float:
	var s := maxf(t - FIRE_S, 0.0) if mode == UP else (minf(t, 0.0) if mode == DOWN else 0.0)
	return PULL * s * s

## For the camera (game/planet_view.gd ride()): {} = this ship does not start or land here, else {"up", "t" = seconds since
## the start or the landing, "at" = the middle of the standing rocket in world px, "rise"}.
func ride_spot(id: int) -> Dictionary:
	var r: Dictionary = _v.get(id, {})
	if r.is_empty() or not int(r.mode) in [UP, DOWN]:
		return {}
	var p: Dictionary = r.p
	var foot := Vector2(p.at.x + 0.5, p.at.y + 1) * TPX if p.pad.is_empty() \
		else Vector2(p.pad.x + p.pad.w * 0.5, p.pad.y + p.pad.h) * TPX + Vector2(0, -56)
	var t := _secs(r.t0)
	return {"up": r.mode == UP, "t": t, "at": foot - Vector2(0, middle(r.row)), "rise": _rise(r.mode, t)}

func _foot(p: Dictionary) -> Vector2:
	var cv = main.colony_view
	if not p.pad.is_empty():
		return cv._building_foot(p.pad) + Vector2(0, 1)      # one px in front of the pad: drawn over it
	return cv._tile_pos(p.at.x, p.at.y) + Vector2(TPX * 0.5, TPX - 1)

func _move(id: int) -> void:
	var r: Dictionary = _v[id]
	var t := _secs(r.t0)
	var foot := _foot(r.p)
	if r.mode == STAND and r.get("still", Vector2.INF) == foot:
		return                          # it stands there: nothing moves
	r.still = foot if r.mode == STAND else Vector2.INF
	var base := Vector2(0, -56) if r.on_pad else Vector2.ZERO    # the rocket's foot from the node's
	var rise := 0.0
	var alpha := 1.0
	var fire := false
	var smoke := ""
	var haze := 1.0
	match int(r.mode):
		UP:
			if t >= UP_S:
				_free(id)
				return
			if t < FIRE_S:
				smoke = "pad.start"
			else:
				rise = _rise(UP, t)
				smoke = "pad.launch"
				haze = clampf((UP_S - t) / 3.5, 0.0, 1.0)
			fire = t >= 0.4
			_puffs(r, base, rise, t)
			_hear(r, foot, t >= 0.0 and t < 1.0)
		DOWN:
			rise = _rise(DOWN, t)
			fire = t < 0.0
			if t >= 0.0 and not r.landed:
				r.landed = true
				if r.has("b"):
					_wait = 0.0             # the pad takes over in the next picture
			if rise < 260.0 and t < SMOKE_S:
				smoke = "pad.start"
				haze = clampf(1.0 - rise / 260.0, 0.0, 1.0) if t < 0.0 else 1.0 - t / SMOKE_S
			_hear(r, foot, t > -2.5 and t < 0.0)
		GONE:
			if t >= GONE_S + 1.0:
				_free(id)
				return
			alpha = clampf(GONE_S + 1.0 - t, 0.0, 1.0)
			if t >= GONE_S - 0.3:
				smoke = "pad.start"
				haze = 0.7 * alpha
	if rise > FADE_AT:
		alpha *= clampf(1.0 - (rise - FADE_AT) / FADE_PX, 0.0, 1.0)
	var frame := int(main.uni.tick) / 3 % 4
	if r.n.position != foot:
		r.n.position = foot
	var at := base + Vector2(0, -roundf(rise))
	r.m.position = at
	var z := FLY_Z if rise > 60.0 else 0
	if r.rocket.z_index != z:
		for n: CanvasItem in [r.rocket, r.flame, r.trail]:
			n.z_index = z
	r.rocket.position = at
	r.rocket.modulate.a = alpha
	var slide := Vector2(SpaceArt.shadow_slide(int(rise)))
	r.shadow.position = (Vector2.ZERO if r.on_pad else foot) + base + slide
	r.shadow.modulate.a = alpha * clampf(1.0 - rise / 700.0, 0.0, 1.0)
	r.smoke.visible = smoke != "" and haze > 0.0
	if r.smoke.visible:
		SpaceView._show(r.smoke, smoke + str(frame))
		r.smoke.position = base + TO_PAD
		r.smoke.modulate.a = haze
	r.flame.visible = fire and alpha > 0.0
	if r.flame.visible:
		SpaceView._show(r.flame, ("flame.up" if r.mode == UP else "flame.down") + str(frame))
		var w: int = r.flame.texture.get_width() if ship_of(r.row)[0] == "rocket" else ONE_FLAME
		r.flame.region_rect = Rect2((r.flame.texture.get_width() - w) / 2, 0, w, SpaceArt.flame_rows(int(rise)))
		r.flame.offset.x = -w / 2
		r.flame.position = at + ENGINE
		r.flame.modulate.a = alpha
	_night(id, r, foot + at, smoke, haze, rise, alpha)

## Smoke left on its way up: one puff every 40 px, each lives 1.4 s.
func _puffs(r: Dictionary, base: Vector2, rise: float, t: float) -> void:
	while r.puffs * 40.0 + 60.0 < minf(rise, FADE_AT):
		var p := SpaceView._sprite("trail0", base + Vector2((r.puffs * 7) % 5 - 2, 70.0 - (r.puffs * 40.0 + 60.0)))
		p.set_meta("t", t)
		r.trail.add_child(p)
		r.puffs += 1
	for p: Sprite2D in r.trail.get_children():
		var age := t - float(p.get_meta("t"))
		if age >= 1.4:
			p.queue_free()
		else:
			SpaceView._show(p, "trail%d" % clampi(int(age / 0.35), 0, 3))
			p.modulate.a = clampf((1.4 - age) / 0.6, 0.0, 1.0)

func _hear(r: Dictionary, foot: Vector2, now: bool) -> void:
	if now and not r.heard:
		r.heard = true
		var s = main.get("sfx")
		if s != null and s.has_method("play_at"):
			s.play_at("amb_thunder", foot)

## The night: its windows shine, its lamp and its fire light the ground.
func _night(id: int, r: Dictionary, at: Vector2, smoke: String, haze: float, rise: float, alpha: float) -> void:
	var sv = main.colony_view.space_view
	var key := "ship%d" % id
	if r.mode == STAND and not r.has("open"):
		r.open = true
		sv.stand[id] = r.rocket
	elif r.mode != STAND and r.has("open"):
		r.erase("open")
		sv.stand.erase(id)
		r.rocket.material = null
	if r.get("lit_at", Vector2.INF) != at:
		r.lit_at = at
		r.host.position = at
		sv.mask.more[key] = [SpaceView._lit(r.host, ship_of(r.row)[0] + ".down", null)] if alpha > 0.5 and r.rocket.visible else []
		sv.mask.dirty = true
	var lamps: Array = []
	if r.flame.visible:
		var f: Array = SpaceArt.lights("flame.up" if r.mode == UP else "flame.down")[0]
		lamps.append([r.m, ENGINE + Vector2(f[0]), f[1], float(f[2]) * alpha])
	if smoke != "":
		var l: Array = SpaceArt.lights(smoke)[0]
		if r.mode == UP or (r.mode == DOWN and not r.landed):
			lamps.append([r.n, r.smoke.position + Vector2(l[0]), l[1], float(l[2]) * haze])
	if r.rocket.visible and alpha > 0.0:
		var k: Array = SpaceArt.lights("rocket")[0]
		var spot := Vector2(k[0]) if ship_of(r.row)[0] == "rocket" else Vector2(0, -middle(r.row))
		lamps.append([r.m, spot, k[1], float(k[2]) * alpha])
	main.colony_view.port_views["space:" + key] = {"glows": [], "lamps": lamps, "space": true}

## My ship in the open under this point of the screen, 0 = none: its body or the ground it stands on.
func at_screen(sp: Vector2) -> int:
	var p: Vector2 = main.camera.position + (sp - main.screen_center()) / float(main.zoom)
	for id: int in _v:
		var r: Dictionary = _v[id]
		var ship := ship_of(r.row)
		var body := Rect2(-40, -200, 80, 212) if ship[0] == "rocket" else Rect2(-ship[3], -ship[2], ship[3] * 2, ship[2] + 12)
		if r.mode == STAND and int(r.row.owner) == int(main.me) and body.has_point(p - r.n.position):
			return id
	return 0
