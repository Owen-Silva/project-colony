extends Node2D
## Draws the landing at one moment `t` of the cycle (see timeline.gd): flattened grass, thruster
## light, shadows, dust, the craft with its jets and hatch, supply drops, colonists, steam.
## The design keeps two of these, each under its own CanvasGroup, and crossfades them at the loop end
## (a CanvasGroup fades the whole picture at once, so overlapping parts never show through).
## Coordinates are art px (the parent World node scales by the UI scale).

const TL = preload("res://ui/home/designs/landing_day/timeline.gd")
const LA = preload("res://ui/home/designs/landing_day/lander_art.gd")
const D = preload("res://ui/home/designs/landing_day/draw_util.gd")
const P = preload("res://game/art/palette.gd")

const DUST_DT := 0.018          # one dust puff slot per this many seconds
const DUST_LIFE := 1.1
const BURST := 30               # puffs in the touchdown burst
const STEAM_DT := 0.11
const STEAM_LIFE := 1.6
const STRETCH_SEQ := [0, 1, 2, 2, 3, 3, 2, 2, 1, 0]

var t := 0.0                    # cycle time to draw (may be negative: the approach before t = 0)
var pad := Vector2(256, 236)    # landing point G in art px
var art                         # the game's ArtSet (colonists, hero, shadows)
var mine                        # LanderArt set

var _glow_node: Node2D

func _ready() -> void:
	# Thruster light pool: its own child so it can be drawn additively (it brightens the grass).
	_glow_node = Node2D.new()
	_glow_node.show_behind_parent = true
	var m := CanvasItemMaterial.new()
	m.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	_glow_node.material = m
	add_child(_glow_node)
	_glow_node.draw.connect(_draw_glow)

func _draw_glow() -> void:
	var thrust := TL.ground_thrust(t)
	if thrust < 0.02 or mine == null:
		return
	var fl := 0.85 + 0.15 * sin(t * 53.0)
	D.spr(_glow_node, mine, "glow", pad + TL.craft_ground(t) + Vector2(0, -6), 1, Color(1, 1, 1, 0.55 * thrust * fl))

func show_at(time: float) -> void:
	t = time
	queue_redraw()
	if _glow_node:
		_glow_node.queue_redraw()

func _draw() -> void:
	if art == null or mine == null:
		return
	var g := pad
	var ground := g + TL.craft_ground(t)
	var h := TL.craft_alt(t)
	var thrust := TL.ground_thrust(t)
	# 1. Ground-level marks: the pressed grass ring and the thruster light pool.
	var flat := TL.flattened(t)
	if flat > 0.01:
		D.spr(self, mine, "flat", g + Vector2(0, -5), 1, Color(1, 1, 1, flat))
	_glow_node.queue_redraw()
	# 2. Shadows: craft (grows and darkens as it comes down), crates, people.
	var hn := clampf(h / TL.START_H, 0.0, 1.0)
	var sh_scale := lerpf(1.0, 0.55, hn)
	D.spr(self, mine, "lander.shadow", ground + Vector2(maxf(h, 0.0) * TL.SHADOW_SLANT, 0),
		1, Color(1, 1, 1, lerpf(1.0, 0.35, hn)), sh_scale)
	var items: Array = []     # [sort y, kind, data]
	for i in TL.CRATES.size():
		var c := TL.crate(i, t)
		if not c["visible"]:
			continue
		var cp: Vector2 = g + c["pos"]
		D.spr(self, art, "shadow/s", cp + Vector2(0, -1), 1, Color(1, 1, 1, 0.4 + 0.6 * c["shadow"]),
			0.6 + 0.4 * c["shadow"])
		items.append([cp.y, "crate", [i, c, cp]])
	for i in TL.PEOPLE.size():
		var q := TL.person(i, t)
		if not q["visible"]:
			continue
		var pp: Vector2 = g + q["pos"]
		if not q["on_ramp"]:
			D.spr(self, art, "shadow/s", pp, 1, Color(1, 1, 1, q["alpha"]))
		items.append([g.y + 2.0 + i * 0.01 if q["on_ramp"] else pp.y, "person", [i, q, pp]])
	# 3. Dust kicked out by the jets + the touchdown burst + crate landings.
	_collect_dust(items, g)
	# 4. The craft itself, y-sorted with everything on the ground.
	items.append([g.y + TL.craft_ground(t).y, "craft", [ground, h]])
	items.sort_custom(func(a, b): return a[0] < b[0])
	for it in items:
		match it[1]:
			"craft": _draw_craft(it[2][1])
			"crate": _draw_crate(it[2])
			"person": _draw_person(it[2])
			"puff": D.spr(self, mine, it[2][0], it[2][1], 1, it[2][2])
			"bit": draw_rect(Rect2(it[2][0].round(), it[2][1]), it[2][2])
	# 5. Steam venting from the pods while the engines cool (in the air, over everything).
	_draw_steam(g)

# --- Craft -------------------------------------------------------------------------------------

func _draw_craft(h: float) -> void:
	var cd := TL.craft_draw(t)
	var base: Vector2 = (pad + cd[0]).round()
	var sc: float = cd[1]
	var pw := TL.power(t)
	var heat := TL.heat(t)
	var fr := int(floor(fposmod(t, 60.0) * 24.0)) % LA.FLAME_FLICKER
	# Jets first (they hang below the nozzles; the hull's pods cover their tops).
	if pw > 0.03:
		for sx: int in [-1, 1]:
			var noz := base + Vector2(sx * LA.POD_DX, LA.NOZZLE_Y) * sc
			var want := pw * (26.0 + 5.0 * sin(t * 37.0 + sx))
			var room := float(LA.POD_GROUND_Y - LA.NOZZLE_Y) + maxf(h, 0.0) + 3.0
			var L := int(clampf(minf(want, room), 0.0, LA.FLAME_MAX)) / LA.FLAME_STEP * LA.FLAME_STEP
			if L >= LA.FLAME_STEP:
				D.spr(self, mine, "flame/%d/%d" % [L, (fr + (1 if sx > 0 else 0)) % LA.FLAME_FLICKER], noz, 1, Color.WHITE, sc)
	D.spr(self, mine, "lander", base, 1, Color.WHITE, sc)
	# Hatch / ramp.
	var rp := TL.ramp(t)
	var hf := clampi(int(round(rp * (LA.HATCH_FRAMES - 1))), 0, LA.HATCH_FRAMES - 1)
	D.spr(self, mine, "hatch/%d" % hf, base, 1, Color.WHITE, sc)
	# Nozzle heat: white-yellow while firing, cooling through orange to dull red.
	if heat > 0.02:
		var c: Color = P.FIRE[1].lerp(P.FIRE[3], clampf(pw * 1.2, 0.0, 1.0)) if pw < 0.9 else P.FIRE[4]
		c.a = clampf(heat * 1.3, 0.0, 1.0)
		for sx: int in [-1, 1]:
			var n := base + Vector2(sx * LA.POD_DX, LA.NOZZLE_Y) * sc
			draw_rect(Rect2(n + Vector2(-6, -1) * sc, Vector2(13, 1) * sc), c)
			draw_rect(Rect2(n + Vector2(-5, -2) * sc, Vector2(11, 1) * sc), Color(c, c.a * 0.7))
	# Antenna beacon: amber while flying, green once down. Blinks.
	var on := fposmod(t, 1.0) < 0.3
	if on:
		var bc: Color = P.STAMINA[3] if t >= TL.T_TOUCH + 0.4 else P.BRASS[3]
		var a := (base + Vector2(LA.ANTENNA) * sc).round()
		draw_rect(Rect2(a + Vector2(-2, -1), Vector2(5, 3)), Color(bc, 0.35))
		draw_rect(Rect2(a + Vector2(-1, -1), Vector2(3, 2)), bc)
		draw_rect(Rect2(a + Vector2(-1, -1), Vector2(1, 1)), P.WHITE)

# --- Supply drops ------------------------------------------------------------------------------

func _draw_crate(d: Array) -> void:
	var i: int = d[0]
	var c: Dictionary = d[1]
	var cp: Vector2 = d[2]
	var kind: String = TL.CRATES[i][0]
	var foot: Vector2 = cp + Vector2(0, -float(c["lift"]))
	D.spr_pivot(self, mine, kind, foot, Vector2(0, -7), float(c["spin"]))

# --- People ------------------------------------------------------------------------------------

func _draw_person(d: Array) -> void:
	var i: int = d[0]
	var q: Dictionary = d[1]
	var pp: Vector2 = d[2]
	var who: String = TL.PEOPLE[i][0]
	var ft: float = q["ft"]
	var name: String
	match q["anim"]:
		"walk":
			name = "%s/walk#%d" % [who, int(ft * 10.0) % 6]
		"stretch":
			var k := clampi(int(ft / TL.STRETCH_LEN * STRETCH_SEQ.size()), 0, STRETCH_SEQ.size() - 1)
			D.spr(self, mine, "stretch/%s/%d" % [who, STRETCH_SEQ[k]], pp, int(q["face"]), Color(1, 1, 1, q["alpha"]))
			return
		_:
			name = "%s/idle#%d" % [who, int((ft + i * 0.37) * 10.0) % 6]
	D.spr(self, art, name, pp, int(q["face"]), Color(1, 1, 1, q["alpha"]))

# --- Dust and steam ----------------------------------------------------------------------------

func _collect_dust(items: Array, g: Vector2) -> void:
	# Continuous wash under the jets: slot k is emitted at k * DUST_DT if the thrust then wins a roll.
	var k0 := int(floor((t - DUST_LIFE) / DUST_DT))
	var k1 := int(floor(t / DUST_DT))
	for k in range(k0 + 1, k1 + 1):
		var e := k * DUST_DT
		var thr := TL.ground_thrust(e)
		var kk := k + 100000
		if thr < 0.05 or D.rnd(kk, 1) > thr:
			continue
		var age := (t - e) / DUST_LIFE
		var src := g + TL.craft_ground(e) + Vector2(0, -7)
		var ang := D.rnd(kk, 2) * TAU
		var spd := 70.0 + 70.0 * D.rnd(kk, 3)
		var dist := 26.0 + spd * DUST_LIFE * age * (1.0 - 0.5 * age)
		var p := src + Vector2(cos(ang) * dist, sin(ang) * dist * 0.42 - 10.0 * age)
		_puff(items, p, age, D.rnd(kk, 4))
		if D.rnd(kk, 5) < 0.5:           # a few torn grass bits fly with the wash
			var bp := src + Vector2(cos(ang + 0.3) * dist * 1.15, sin(ang + 0.3) * dist * 0.5 - 14.0 * sin(PI * age))
			var gc: Color = P.GRASS[3] if D.rnd(kk, 6) < 0.5 else P.GRASS[4]
			items.append([bp.y, "bit", [bp, Vector2(2 if D.rnd(kk, 7) < 0.4 else 1, 1), Color(gc, 1.0 - age)]])
	# Touchdown burst: a ring that rolls out fast and settles.
	var bt := t - TL.T_TOUCH
	if bt >= 0.0 and bt < 1.6:
		for b in BURST:
			var age := bt / (1.2 + 0.4 * D.rnd(b, 11))
			if age >= 1.0:
				continue
			var ang := (b + D.rnd(b, 12) * 0.6) / BURST * TAU
			var dist := 30.0 + 62.0 * (1.0 - pow(1.0 - age, 2.2)) * (0.8 + 0.4 * D.rnd(b, 13))
			var p := g + Vector2(cos(ang) * dist, sin(ang) * dist * 0.42 - 6.0 - 8.0 * age)
			_puff(items, p, age, 0.6 + 0.4 * D.rnd(b, 14))
	# Each crate lands with a little puff on both sides.
	for i in TL.CRATES.size():
		var lt := t - float(TL.CRATES[i][1]) - TL.CRATE_FLIGHT
		if lt < 0.0 or lt > 0.6:
			continue
		var age := lt / 0.6
		for sx: int in [-1, 1]:
			var p: Vector2 = g + TL.CRATES[i][2] + Vector2(sx * (7.0 + 9.0 * age), -2.0 - 3.0 * age)
			_puff(items, p, age, 0.2)

func _puff(items: Array, p: Vector2, age: float, size_r: float) -> void:
	var r := clampi(int(3.0 + age * 5.0 + size_r * 2.0), 2, 9)
	var a := pow(1.0 - age, 1.1)
	items.append([p.y, "puff", ["puff/%d" % r, p, Color(1, 1, 1, a)]])

func _draw_steam(g: Vector2) -> void:
	var t0 := TL.T_TOUCH + 0.3
	var t1 := TL.T_SPOOL + 1.0
	if t < t0 or t > t1 + STEAM_LIFE:
		return
	var k0 := int(ceil(maxf(t - STEAM_LIFE, t0) / STEAM_DT))
	var k1 := int(floor(minf(t, t1) / STEAM_DT))
	for k in range(k0, k1 + 1):
		var e := k * STEAM_DT
		var age := (t - e) / STEAM_LIFE
		if age < 0.0 or age >= 1.0:
			continue
		var sx := -1 if k % 2 == 0 else 1
		var p := g + Vector2(sx * LA.POD_DX + (D.rnd(k, 21) - 0.5) * 8.0 + 10.0 * age, -60.0 - 30.0 * age)
		var r := clampi(int(2.0 + age * 4.0), 2, 7)
		D.spr(self, mine, "puff/%d" % r, p, 1, Color(1.0, 1.0, 1.0, 0.85 * pow(1.0 - age, 1.5)))
