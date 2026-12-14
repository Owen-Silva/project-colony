extends Node2D
## v0.2.2 bridges in the world (view only: reads the sim, never writes it). Code-drawn in the Tiny Swords-like style of
## game/art (palette.gd ramps, 1 px outlines, a lit top and a shaded south face):
##   - wooden footbridge: plank deck on posts, rope rails;
##   - stone bridge: cobbled deck, parapets, arches on the south face;
##   - steel road bridge: dark road deck with a dashed centre line, riveted girders and a trussed face;
##   - a site: posts and scaffold with the deck laid as far as the build has got (an upgrade: over the old deck);
##   - damaged (siege damage >= half its hp): planks / stones missing, scorch, a bent rail;
##   - broken (removed or sieged down while on screen this session): stubs at both banks and wreckage in the water.
## The ground under a deck is drawn as water (chunk_renderer id_map), so the bridge is the only thing on it. It sits
## under the shadows and the y-sorted world: people, the hero and units walk on top of it.
## Cost: no bridge = one scan of each colony's building count per frame; with bridges a few rects each.

const Defs = preload("res://sim/defs.gd")
const Bridges = preload("res://sim/bridges.gd")
const MeView = preload("res://game/me_view.gd")
const P = preload("res://game/art/palette.gd")

const TPX := Defs.TILE_PX
const RUINS_MAX := 32
const RESCAN_FRAMES := 30

var main                     # game/main.gd (colony_view for the floating origin, sim, me)
var _list: Array = []        # [[colony, building dict], ...] bridges and bridge sites
var _counts: Array = []      # each colony's building count at the last scan
var _frame := 0
var _ruins: Array = []       # [{x, y, w, h, ax, lv, id}] bridges that fell while on screen (view memory, not saved)
var _shown := {}             # id -> {x, y, w, h, ax, lv} of the bridges drawn last scan (a vanished done one = ruin)

func _process(_dt: float) -> void:
	if main == null or main.sim == null or main.colony_view == null:
		return
	var s = main.sim
	_frame += 1
	var dirty: bool = _frame % RESCAN_FRAMES == 0 or _counts.size() != s.players.size()
	if not dirty:
		for i in s.players.size():
			var pc = s.players[i].colony
			if (0 if pc == null else pc.buildings.size()) != int(_counts[i]):
				dirty = true
				break
	if dirty:
		_rescan(s)
	if not _list.is_empty() or not _ruins.is_empty():
		queue_redraw()

func reset() -> void:
	_list.clear()
	_counts.clear()
	_ruins.clear()
	_shown.clear()
	queue_redraw()

func _rescan(s) -> void:
	_list.clear()
	_counts.clear()
	var now := {}
	for i in s.players.size():
		var pc = s.players[i].colony
		_counts.append(0 if pc == null else pc.buildings.size())
		if pc == null:
			continue
		for b in pc.buildings:
			if b.has("ax"):
				_list.append([pc, b])
				now[int(b.id)] = true
	for id in _shown.keys():
		if not now.has(id):
			var r: Dictionary = _shown[id]
			if int(r.lv) > 0 and s.world.tile(int(r.x), int(r.y)) == Defs.Terrain.WATER:
				_ruins.append(r)
				if _ruins.size() > RUINS_MAX:
					_ruins.pop_front()
			_shown.erase(id)
	for e in _list:
		var b: Dictionary = e[1]
		var lv := Bridges.deck_level(b)
		_shown[int(b.id)] = {"x": int(b.x), "y": int(b.y), "w": int(b.w), "h": int(b.h), "ax": int(b.get("ax", 0)), "lv": lv, "id": int(b.id)}
		if lv > 0:   # a new deck over an old ruin replaces it
			for j in range(_ruins.size() - 1, -1, -1):
				var r: Dictionary = _ruins[j]
				if int(r.x) == int(b.x) and int(r.y) == int(b.y):
					_ruins.remove_at(j)

func _draw() -> void:
	if main == null or main.sim == null or main.colony_view == null:
		return
	var cv = main.colony_view
	var view := Rect2(Vector2(cv.cam_ux - cv.origin.x, 0.0) - Vector2(3000, 0), Vector2(6000, 0))   # x only (cheap far-off-screen cut)
	for r in _ruins:
		_draw_one(cv, view, r, -1, 0.0, 0.0, "")
	for e in _list:
		var c = e[0]
		var b: Dictionary = e[1]
		if c.building(int(b.id)) == null:
			continue
		var frac := 0.0
		if not b.done:
			frac = clampf(float(b.progress) / float(maxi(1, Defs.build_of(b) * 100)), 0.0, 1.0)
		var dmg := 0.0
		if main.sim.get("relations") != null and main.sim.relations != null:
			dmg = float(main.sim.relations.bld_damage(int(c.pid), int(b.id))) / float(maxi(1, Bridges.hp_of(b)))
		var g := {"x": int(b.x), "y": int(b.y), "w": int(b.w), "h": int(b.h), "ax": int(b.get("ax", 0)), "lv": Bridges.deck_level(b), "id": int(b.id)}
		_draw_one(cv, view, g, Bridges.level_of(String(b.kind)), frac, dmg, "site" if not b.done else "")

## One bridge. g: {x, y, w, h, ax, lv (deck level drawn, 0 = none), id}; to_lv: the kind being built (-1 = a ruin);
## frac: build progress of a site; dmg: damage / hp.
func _draw_one(cv, view: Rect2, g: Dictionary, to_lv: int, frac: float, dmg: float, state: String) -> void:
	var n: int = maxi(int(g.w), int(g.h))
	var tl: Vector2 = cv._tile_pos(int(g.x), int(g.y))
	if absf(tl.x - view.get_center().x) > 3000.0 + n * TPX:   # far off screen (x wraps: _tile_pos is the nearest copy)
		return
	if int(g.ax) == 0:
		draw_set_transform(tl, 0.0, Vector2.ONE)
	else:   # vertical: the local deck frame turned a quarter (u runs down, v runs right to left)
		draw_set_transform(tl + Vector2(TPX, 0), PI * 0.5, Vector2.ONE)
	var length := float(n * TPX)
	var lv := int(g.lv)
	if to_lv < 0:
		draw_ruin(self, length, lv, int(g.id))
	else:
		if lv > 0:
			draw_deck(self, length, lv, int(g.id))
			if dmg >= 0.5:
				draw_damage(self, length, lv, int(g.id), dmg)
		if state == "site":
			draw_site(self, length, to_lv, frac, lv > 0)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

# --- art (static, local deck frame: u along the deck from the first water tile's edge, v across 0..TPX) ----------

static func _r(ci: CanvasItem, x: float, y: float, w: float, h: float, col: Color) -> void:
	ci.draw_rect(Rect2(x, y, w, h), col)

## A finished deck of level lv over `length` px of water (plus abutments 8 px onto each bank).
static func draw_deck(ci: CanvasItem, length: float, lv: int, id: int) -> void:
	match lv:
		1: _wood(ci, length, id)
		2: _stone(ci, length, id)
		_: _steel(ci, length, id)

static func _wood(ci: CanvasItem, L: float, _id: int) -> void:
	var post_d: Color = P.WOOD[0]
	# posts into the water at every tile edge, with a ripple
	var i := 0
	while i * TPX <= int(L):
		var u := float(i * TPX)
		for v0 in [6.0, 23.0]:
			_r(ci, u - 2, v0, 4, 9, post_d)
			_r(ci, u - 1, v0, 2, 8, P.WOOD[1])
		_r(ci, u - 4, 31, 8, 1, Color(P.WATER[4], 0.55))
		i += 1
	# abutment beams on the banks
	_r(ci, -9, 7, 9, 19, P.WOOD[0])
	_r(ci, L, 7, 9, 19, P.WOOD[0])
	# deck: planks across, outline, south face
	_r(ci, -8, 8, L + 16, 17, P.PLANK[0])
	_r(ci, -7, 9, L + 14, 14, P.PLANK[2])
	var k := 0
	var u2 := -7.0
	while u2 < L + 7:
		var col: Color = P.PLANK[3] if k % 3 == 0 else (P.PLANK[2] if k % 3 == 1 else P.PLANK[1].lerp(P.PLANK[2], 0.6))
		_r(ci, u2, 9, 3, 14, col)
		_r(ci, u2, 9, 3, 1, P.PLANK[3])
		_r(ci, u2 + 3, 9, 1, 14, P.PLANK[1])
		k += 1
		u2 += 4.0
	_r(ci, -8, 23, L + 16, 3, P.WOOD[1])
	_r(ci, -8, 26, L + 16, 1, P.WOOD[0])
	# rope rails on posts
	var j := 0
	var u3 := -6.0
	while u3 <= L + 6:
		for v1 in [5.0, 20.0]:
			_r(ci, u3 - 1, v1, 3, 6, P.WOOD[0])
			_r(ci, u3, v1, 1, 5, P.WOOD[2])
		j += 1
		u3 += 16.0
	_r(ci, -6, 6, L + 12, 1, P.ROPE[1])
	_r(ci, -6, 21, L + 12, 1, P.ROPE[1])
	_r(ci, -6, 7, L + 12, 1, Color(P.ROPE[0], 0.6))

static func _stone(ci: CanvasItem, L: float, id: int) -> void:
	# south face with arches (one per tile), water seen through them
	_r(ci, -10, 26, L + 20, 6, P.STONE[1])
	var i := 0
	while i * TPX < int(L):
		var cx := float(i * TPX) + TPX * 0.5
		var pts := PackedVector2Array()
		for a in 9:
			var ang := PI + PI * float(a) / 8.0
			pts.append(Vector2(cx + cos(ang) * 11.0, 33.0 + sin(ang) * 6.0))
		ci.draw_colored_polygon(pts, P.WATER[0])
		_r(ci, cx - 11, 32, 22, 1, Color(P.WATER[3], 0.5))
		i += 1
	_r(ci, -10, 26, L + 20, 1, P.STONE[2])
	# cobbled deck
	_r(ci, -10, 2, L + 20, 25, P.STONE[0])
	_r(ci, -9, 3, L + 18, 23, P.GRAVEL[2])
	var row := 0
	var v := 7.0
	while v < 22.0:
		var off := 3.0 if row % 2 == 1 else 0.0
		var u := -9.0 - off
		var k := 0
		while u < L + 9:
			var w := 6.0
			var x0 := maxf(u, -9.0)
			var x1 := minf(u + w, L + 9.0)
			if x1 > x0 + 1:
				var shade := (k * 7 + row * 3 + id) % 5
				var col: Color = P.GRAVEL[3] if shade == 0 else (P.GRAVEL[2] if shade < 3 else P.STONE[3])
				_r(ci, x0, v, x1 - x0 - 1, 3, col)
				_r(ci, x0, v, x1 - x0 - 1, 1, P.GRAVEL[3])
			u += w
			k += 1
		v += 4.0
		row += 1
	# parapets: lit top, shaded inner edge
	for p0 in [2.0, 22.0]:
		_r(ci, -10, p0, L + 20, 5, P.STONE[2])
		_r(ci, -10, p0, L + 20, 2, P.STONE[4])
		_r(ci, -10, p0 + 4, L + 20, 1, P.STONE[1])
		var u2 := -6.0
		while u2 < L + 8:
			_r(ci, u2, p0 + 2, 1, 2, P.STONE[1])
			u2 += 8.0
	# end piers on the banks
	_r(ci, -12, 1, 4, 27, P.STONE[1])
	_r(ci, L + 8, 1, 4, 27, P.STONE[1])
	_r(ci, -12, 1, 4, 2, P.STONE[4])
	_r(ci, L + 8, 1, 4, 2, P.STONE[4])

static func _steel(ci: CanvasItem, L: float, _id: int) -> void:
	var road := Color("#3b3e52")
	# trussed south face: girder with X bracing over the water
	_r(ci, -10, 28, L + 20, 6, P.METAL[0])
	var u := 0.0
	while u < L:
		ci.draw_line(Vector2(u, 29), Vector2(u + 8, 33), P.METAL[2], 1.0)
		ci.draw_line(Vector2(u + 8, 29), Vector2(u, 33), P.METAL[1], 1.0)
		u += 8.0
	_r(ci, -10, 28, L + 20, 1, P.METAL[2])
	_r(ci, -10, 34, L + 20, 1, Color(P.WATER[4], 0.5))
	# road deck
	_r(ci, -10, 1, L + 20, 28, P.METAL[0])
	_r(ci, -9, 5, L + 18, 20, road)
	_r(ci, -9, 5, L + 18, 1, road.lightened(0.12))
	var d := -6.0
	while d < L + 6:
		_r(ci, d, 14, 6, 2, P.BRASS[3])
		d += 12.0
	# kerbs and girders with rivets
	for g0 in [1.0, 25.0]:
		_r(ci, -10, g0, L + 20, 4, P.METAL[1])
		_r(ci, -10, g0, L + 20, 1, P.METAL[3])
		var r := -8.0
		while r < L + 9:
			_r(ci, r, g0 + 2, 1, 1, P.METAL[4])
			r += 6.0
	# portal posts every tile
	var i := 0
	while i * TPX <= int(L):
		var pu := float(i * TPX)
		for v0 in [0.0, 25.0]:
			_r(ci, pu - 2, v0, 4, 5, P.METAL[2])
			_r(ci, pu - 2, v0, 4, 1, P.METAL[4])
		i += 1
	_r(ci, -12, 0, 3, 30, P.STONE[1])
	_r(ci, L + 9, 0, 3, 30, P.STONE[1])

## A site: posts and scaffold; the new deck laid from both banks as far as frac. over_deck: an upgrade (old deck under).
static func draw_site(ci: CanvasItem, L: float, to_lv: int, frac: float, over_deck: bool) -> void:
	var tint := Color(1, 1, 1, 0.85)
	var laid := L * frac * 0.5
	if laid >= 1.0:
		var col: Color = P.PLANK[2] if to_lv == 1 else (P.GRAVEL[2] if to_lv == 2 else Color("#3b3e52"))
		var edge: Color = P.PLANK[0] if to_lv == 1 else (P.STONE[1] if to_lv == 2 else P.METAL[1])
		for side in 2:
			var x0 := 0.0 if side == 0 else L - laid
			_r(ci, x0, 7, laid, 19, edge)
			_r(ci, x0, 8, laid, 15, col * tint)
	var i := 0
	while i * TPX <= int(L):
		var u := float(i * TPX)
		for v0 in [3.0, 21.0]:
			_r(ci, u - 2, v0, 4, 12, P.WOOD[0])
			_r(ci, u - 1, v0, 2, 11, P.WOOD[2])
		if not over_deck:
			_r(ci, u - 5, 31, 10, 1, Color(P.WATER[4], 0.55))
		i += 1
	# scaffold poles along both sides, cross braces
	_r(ci, -4, 4, L + 8, 1, P.WOOD[1])
	_r(ci, -4, 26, L + 8, 1, P.WOOD[1])
	var j := 0
	while j * TPX < int(L):
		var a := float(j * TPX)
		ci.draw_line(Vector2(a, 5), Vector2(a + TPX, 25), Color(P.ROPE[1], 0.7), 1.0)
		j += 1

## Siege damage: planks / stones gone (water shows), scorch, a bent rail. Deterministic by id.
static func draw_damage(ci: CanvasItem, L: float, lv: int, id: int, dmg: float) -> void:
	# run 4 LOOK: 6x4 holes read as specks at 1x; now whole planks / blocks gone (deck depth), splintered edges, soot
	var holes := clampi(int(L / TPX * (dmg - 0.2) * 1.5) + 1, 1, 12)
	var step := L / float(holes)
	var edge: Color = P.WOOD[0] if lv == 1 else P.STONE[0]
	for h in holes:
		var u := floorf(step * (float(h) + 0.5)) - 4.0 + float((id * 37 + h * 53) % 7) - 3.0
		u = clampf(u, 2.0, maxf(2.0, L - 10.0))
		_r(ci, u - 5, 7, 18, 19, Color(0.10, 0.06, 0.08, 0.30))      # soot round the gap
		_r(ci, u, 9, 8, 14, P.WATER[1])                               # the water through it
		_r(ci, u, 9, 8, 2, P.WATER[0])
		_r(ci, u + 2, 15, 3, 1, P.WATER[3])
		_r(ci, u - 1, 9, 1, 14, edge)                                 # broken ends
		_r(ci, u + 8, 9, 1, 14, edge)
		_r(ci, u + 8, 11 + (id + h) % 3, 2, 1, edge)                  # a splinter each side
		_r(ci, u - 2, 17 + (id + h) % 4, 2, 1, edge)
	var bu := float((id * 19) % maxi(1, int(L) - 12)) + 4.0
	if lv == 1:
		ci.draw_line(Vector2(bu, 6), Vector2(bu + 10, 9), P.ROPE[0], 1.0)
	else:
		ci.draw_line(Vector2(bu, 3), Vector2(bu + 6, 6), P.STONE[0], 1.0)
		ci.draw_line(Vector2(bu + 6, 6), Vector2(bu + 12, 4), P.STONE[0], 1.0)

## A fallen bridge: a stub at each bank with a jagged end, wreckage in the water between.
static func draw_ruin(ci: CanvasItem, L: float, lv: int, id: int) -> void:
	var stub := minf(18.0, L * 0.3)
	var top: Color = P.PLANK[1] if lv == 1 else (P.GRAVEL[1] if lv == 2 else P.METAL[1])
	var dark: Color = P.WOOD[0] if lv == 1 else (P.STONE[0] if lv == 2 else P.METAL[0])
	for side in 2:
		var x0 := -8.0 if side == 0 else L - stub
		var w := stub + 8.0
		_r(ci, x0, 8, w, 17, dark)
		_r(ci, x0 + 1, 9, w - 2, 13, top)
		# jagged broken end
		var ex := x0 + w if side == 0 else x0
		for k in 4:
			var dv := 9.0 + k * 4.0
			var dx := float((id + k * 3) % 4)
			_r(ci, ex - (dx if side == 0 else -1.0) - 1.0, dv, dx + 1.0, 3, dark)
	# wreckage: posts / piers / a girder half under water
	var i := 1
	while i * TPX < int(L):
		var u := float(i * TPX)
		if lv == 1:
			_r(ci, u - 2, 18 + (i % 2) * 3, 4, 7, P.WOOD[0])
			_r(ci, u - 1, 18 + (i % 2) * 3, 2, 1, P.WOOD[2])
		elif lv == 2:
			_r(ci, u - 4, 16, 8, 12, P.STONE[1])
			_r(ci, u - 4, 16, 8, 2, P.STONE[3])
		else:
			ci.draw_line(Vector2(u - 10, 12), Vector2(u + 8, 24), P.METAL[2], 2.0)
		_r(ci, u - 6, 27, 12, 1, Color(P.WATER[4], 0.6))
		i += 1
	var fl := float((id * 29) % maxi(1, int(L) - 8)) + 4.0
	_r(ci, fl, 14, 5, 2, Color(P.PLANK[2] if lv == 1 else P.GRAVEL[2], 0.8))
