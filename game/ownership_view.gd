extends Node2D
## Lane pub-priv (Owen 12-09: "there needs to be an abvious thing so you can tell public stuff from private stuff
## the government cant use"). In a citizens world every building and site is public (own 0: the government's, the
## works crew work there) or private (own = a household: that family's, the government can't use it). One look,
## from game/art/own_marks.gd: BRASS + the slate standard = public; the family CREST + its swallowtail pennant =
## private. Three places say it:
##   World marks (game/citizen_view.gd): the standard or the pennant on every thing's front-left corner, always on,
##     scaled up by mark_k() when zoomed out so they still read at 0.5x and 0.25x.
##   This overlay, in command mode only (V): every footprint framed. Public = a solid brass frame with heavy brass
##     corner brackets on an ink under-stroke; private = a dashed frame in the family's colour on ink, the lot
##     hatched with light ink diagonals (a fence and a hatch: reads colour-blind too). A family that is gone: grey.
##   Words: own_line() leads every building tooltip and the colony HUD's building panel (with_own_line()).
## Cost: flag off = nothing (citizen_view makes this node only when citizens are on). On: sync() at the view's
## SYNC_HZ builds a flat list + checksum (no allocation unless it changed); tick() a frame is a few compares;
## _draw runs only when the list, zoom, ui scale or floating origin changed or the view left the culled area
## (the view grown CULL_GROW views each side), never while the camera is still.

const Defs = preload("res://sim/defs.gd")
const ViewApi = preload("res://sim/citizens/view_api.gd")
const CitArt = preload("res://game/art/citizens_art.gd")
const OwnMarks = preload("res://game/art/own_marks.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const P = preload("res://game/art/palette.gd")
const MeView = preload("res://game/me_view.gd")
const Contract = preload("res://ui/contract.gd")
const EconUi = preload("res://ui/econ/econ_ui.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const TPX := Defs.TILE_PX

const MARK_C := 1.0                         # world marks: scale k = clamp(MARK_C / zoom, 1, MARK_KMAX[size])
const MARK_KMAX := [0.0, 2.0, 3.0, 4.0]     # by the footprint's longer side in tiles (1, 2, 3+)
const NO_MARK := {"power_pole": true}       # public line pieces: words only (a standard on every pole is clutter)
const CULL_GROW := 0.75
const HATCH_A := 0.26
const STRIDE := 4                           # items: [id, code, w, h] per thing

var main
var me := 0                                 # MP: whose colony is framed (main sets it; never derived here)
var items := PackedInt32Array()
var _sprites: Array = []                    # the building sprite of each item (its foot anchors the frame)
var draws := 0
var redraws := 0
var _sum := 0
var _dirty := true
var _key := Vector4.INF
var _cull := Rect2()

# --- Words (static: the tooltip, the colony HUD and tests share them) ----------------------------------------------

## Lane owner-panel: who owns a building is decided here and nowhere else. Codes (-2 is citizen_view's "plain" tip):
const PUBLIC := -1            # the government's, its works crew staffs it
const COMPANY := -3           # a working company's ("eo" > 0)
const COMPANY_CLOSED := -4    # its company closed: it stands empty ("ab")
const STATE_WORK := -5        # the state ordered it through the economy ("eo" 0): the government's, but no crew can staff it
const FAMILY := 0             # owner_kind only: some family's, living or gone (code says which)

## Whose building b is, from b alone: PUBLIC, FAMILY, COMPANY, COMPANY_CLOSED or STATE_WORK. A family's comes first
## (a company never takes one over: Colony.econ_upgrade_begin).
static func owner_kind(b: Dictionary) -> int:
	if int(b.get("own", 0)) != 0:
		return FAMILY
	if not b.has("eo"):
		return PUBLIC
	if int(b.eo) <= 0:
		return STATE_WORK
	return COMPANY_CLOSED if b.has("ab") else COMPANY

## owner_kind, with a family's as its number: n > 0 the owning family's crest; 0 private but its family is gone.
static func code(sim, b: Dictionary) -> int:
	var k := owner_kind(b)
	return ViewApi.crest(_mine(sim), int(b.own)) if k == FAMILY else k

## The economy put this one up (code or owner_kind): the sim refuses every staffing order there.
static func is_econ(k: int) -> bool:
	return k <= COMPANY

## The government's own (code or owner_kind): it wears the public marks.
static func is_public(k: int) -> bool:
	return k == PUBLIC or k == STATE_WORK

## Friends' games: a sim whose .colony is the one this player belongs to (families are numbered per colony).
class Mine:
	var colony
static var _my: Mine
static func _mine(sim):
	if sim == null or Contract.me(sim) == 0:
		return sim
	if _my == null:
		_my = Mine.new()
	_my.colony = Contract.colony(sim)
	return _my

## The company that owns (or owned) b, as the Businesses page has it: {name, here, workers, posts, wage (one worker's day
## pay, as text)}; here = its staff work in b (a company works at one place). {} = not a company's, or it can't be told
## for sure. A closed company leaves the books within about a day and its number goes to the next one, which needs days
## to build: past CLOSED_NAME_DAYS the name could be another company's.
const CLOSED_NAME_DAYS := 2
static func company(sim, b: Dictionary) -> Dictionary:
	var k := owner_kind(b)
	if k != COMPANY and k != COMPANY_CLOSED:
		return {}
	var c = _mine(sim).colony if sim != null else null
	if c == null or c.get("econ") == null:
		return {}
	var fid := int(b.eo) - DE.ACC_FIRM
	var snap: Dictionary = c.econ.snapshot()
	if fid < 0 or EconUi.firm_row(snap, fid) < 0:
		return {}
	var closing: bool = EconUi.firm_col(snap, fid, "status") == DE.FS_LIQUIDATING
	if closing != (k == COMPANY_CLOSED) or (closing and int(c.tick) / Defs.DAY_TICKS - int(b.ab) > CLOSED_NAME_DAYS):
		return {}
	var at = c.econ_building_at(c.econ.firms.site(fid))
	return {"name": EconUi.firm_name(snap, fid), "here": at != null and int(at.id) == int(b.id),
		"workers": EconUi.firm_col(snap, fid, "workers"), "posts": EconUi.firm_col(snap, fid, "want"),
		"wage": EconUi.money(snap, EconUi.firm_col(snap, fid, "wage"))}

## The owner line of the economy's building code k; name "" = not known.
static func econ_line(k: int, name_: String) -> String:
	if k == STATE_WORK:
		return OwnMarks.STATE_WORK_LINE
	if k == COMPANY:
		return OwnMarks.COMPANY_LINE % name_ if name_ != "" else OwnMarks.COMPANY_LINE_NO_NAME
	return OwnMarks.CLOSED_LINE % name_ if name_ != "" else OwnMarks.CLOSED_LINE_NO_NAME

## The ownership line. A private thing says whose it is in both modes (v0.2.1 arms2: with citizens off a family
## arms shop's owner id is its family number, ViewApi.crest). The public line only with citizens on: with them off
## everything else is the government's and there is no works crew to name, so it stays "".
static func own_line(sim, b) -> String:
	if b == null:
		return ""
	var k := code(sim, b)
	if is_econ(k):
		return econ_line(k, String(company(sim, b).get("name", "")))
	if k == PUBLIC:
		if ViewApi.cit(_mine(sim)) == null:
			return ""
		# lane simp-b (review: the Storage panel said "Your works crew work here" with no crew controls): a finished
		# building with no jobs (storage, warehouse, crate: cap 0, so no crew section) drops the crew sentence
		var d: Dictionary = Defs.bdef(String(b.kind)) if b is Dictionary and Defs.has_kind(String(b.get("kind", ""))) else {}
		if not d.is_empty() and int(d.get("cap", 0)) == 0 and bool(b.get("done", true)):
			return OwnMarks.PUBLIC_LINE_NO_JOBS
		return OwnMarks.PUBLIC_LINE
	if k > 0 and b is Dictionary and not bool(b.get("done", true)):
		return OwnMarks.SITE_LINE % k        # map-1222: a site says who is building it
	return OwnMarks.PRIVATE_GONE_LINE if k == 0 else OwnMarks.PRIVATE_LINE % k

## Why the works crew can't work a thing ("" when it is public or citizens are off).
static func crew_line(sim, b) -> String:
	if b == null or ViewApi.cit(_mine(sim)) == null:
		return ""
	var k := code(sim, b)
	match k:
		PUBLIC: return ""
		COMPANY: return OwnMarks.CREW_NO_COMPANY_LINE
		COMPANY_CLOSED: return OwnMarks.CREW_NO_CLOSED_LINE
		STATE_WORK: return OwnMarks.CREW_NO_STATE_WORK_LINE
	return OwnMarks.CREW_NO_GONE_LINE if k == 0 else OwnMarks.CREW_NO_LINE % k

## text with the ownership line on top (own_line: a private thing in both modes, a public one with citizens on only).
## ui/colony_hud.gd show_building; the only place the building panel gets the line (arms shops included).
static func with_own_line(sim, b, text: String) -> String:
	var l := own_line(sim, b)
	if l == "":
		return text
	return l if text == "" else l + "\n" + text

## v0.2.1 arms2: the family number of the pennant colony_view flies on b (0 = none). Citizens off only: a private
## building's family (ViewApi.crest, its owner id); public = none. Citizens on: 0 (citizen_view draws every mark).
static func pennant_n(sim, b) -> int:
	if b == null or int(b.get("own", 0)) == 0 or ViewApi.cit(sim) != null:
		return 0
	return maxi(0, ViewApi.crest(sim, int(b.own)))

## v0.2.1 pennant: pin mark sprite f (centered off) so image pixel top lands on pole top t (building-local px) and it
## scales about image pixel pivot. Returns the node position (a child's position, or citizen_view's pin position).
static func pin_mark(f: Sprite2D, t: Vector2, top: Vector2i, pivot: Vector2i) -> Vector2:
	f.centered = false
	f.offset = -Vector2(pivot)
	return t - Vector2(top) + Vector2(pivot)

## A family / vacant flag (OwnMarks.FLAG_SIZE) flying from pole top t: grows up and out from the hoist when zoomed out.
static func pin_flag(f: Sprite2D, t: Vector2) -> Vector2:
	return pin_mark(f, t, OwnMarks.FLAG_HOIST, OwnMarks.FLAG_ANCHOR)

## The public standard (citizens on) on the same pole top: its own pole runs down the pole, it grows up from its foot.
static func pin_standard(f: Sprite2D, t: Vector2) -> Vector2:
	return pin_mark(f, t, OwnMarks.STANDARD_TOP, OwnMarks.STANDARD_ORIGIN)

## A bare pole h px tall whose top is t (for art without its own pole): a child sprite of the building, never scaled.
static func make_pole(t: Vector2, h: int) -> Sprite2D:
	var p := Sprite2D.new()
	p.name = "FlagPole"
	p.texture = OwnMarks.flag_pole(h)
	var foot := OwnMarks.pole_foot(h)
	p.position = pin_mark(p, t, foot + Vector2i(1, 2 - maxi(h, 8)), foot)
	return p

## World mark scale at a zoom, for a footprint whose longer side is side tiles.
static func mark_k(zoom: float, side: int) -> float:
	return clampf(MARK_C / maxf(zoom, 0.01), 1.0, MARK_KMAX[clampi(side, 1, 3)])

# --- Overlay --------------------------------------------------------------------------------------------------------

func setup(m) -> void:
	main = m
	name = "OwnershipOverlay"
	z_index = -2                              # under the marks (-1) and the plan tags (0)
	visible = false

func clear() -> void:
	items.clear()
	_sprites.clear()
	_sum = 0
	_dirty = true
	visible = false

## The list of framed things (SYNC_HZ, from citizen_view.sync_now). Marks _dirty when anything drawn changed.
func sync(sim) -> void:
	var bl: Dictionary = main.colony_view._bld
	var n := 0
	var sum := 17
	var col = MeView.colony(sim, me) if MeView.is_mp(sim) else sim.colony   # MP: my colony (colony_view's ids)
	for b in (col.buildings if col != null else []):
		if NO_MARK.has(String(b.kind)) and int(b.get("own", 0)) == 0:
			continue
		var e = bl.get(b.id)
		if e == null or e.s == null:
			continue
		var k := code(sim, b)
		var w := int(b.w)
		var h := int(b.h)
		if items.size() < (n + 1) * STRIDE:
			items.resize((n + 1) * STRIDE)
		if _sprites.size() <= n:
			_sprites.resize(n + 1)
		_sprites[n] = e.s
		var i := n * STRIDE
		items[i] = int(b.id)
		items[i + 1] = k
		items[i + 2] = w
		items[i + 3] = h
		n += 1
		sum = posmod(sum * 31 + int(b.id), 1000000007)
		sum = posmod(sum * 31 + k + 6, 1000000007)
		sum = posmod(sum * 31 + int(b.x) * 7 + int(b.y) * 13 + w * 3 + h + (1 if b.done else 0) * 97, 1000000007)
		sum = posmod(sum * 31 + (e.s.get_instance_id() & 0xFFFFFF), 1000000007)   # a rebuilt sprite: draw again
	if items.size() != n * STRIDE:
		items.resize(n * STRIDE)
		_sprites.resize(n)
	sum = posmod(sum * 31 + n, 1000000007)
	if sum != _sum:
		_sum = sum
		_dirty = true

## A frame: shown in command mode only; redraws only on a change (see the header).
func tick() -> void:
	var on: bool = main.command != null and main.command.active
	if visible != on:
		visible = on
	if not on:
		return
	var z: float = main.zoom
	var o: Vector2 = main.colony_view.origin
	var key := Vector4(z, float(GameTheme.ui_scale), o.x, o.y)
	var view := _view_rect()
	if _dirty or key != _key or not _cull.encloses(view):
		_dirty = false
		_key = key
		_cull = view.grow_individual(view.size.x * CULL_GROW, view.size.y * CULL_GROW,
			view.size.x * CULL_GROW, view.size.y * CULL_GROW)
		redraws += 1
		queue_redraw()

func _view_rect() -> Rect2:
	var z: float = maxf(main.zoom, 0.01)
	var vs: Vector2 = main.get_viewport().get_visible_rect().size / z
	return Rect2(main.camera.position - vs * 0.5, vs)

func _draw() -> void:
	draws += 1
	var z: float = maxf(main.zoom, 0.01)
	var px := 1.0 / z                                          # one screen pixel in art px
	var n := maxi(1, roundi(GameTheme.ui_scale * 0.5))          # line unit in screen px (1 at 720p, 2 at 1080p)
	var hatch := PackedVector2Array()
	var frames: Array = []                                     # [rect, code, t, side on screen] over the hatch
	for j in _sprites.size():
		var i := j * STRIDE
		var s = _sprites[j]
		if s == null or not is_instance_valid(s):
			continue
		var w := items[i + 2]
		var h := items[i + 3]
		var foot: Vector2 = s.position
		var r := Rect2(foot.x - w * TPX * 0.5, foot.y - h * TPX + 1.0, w * TPX, h * TPX)
		if not _cull.intersects(r):
			continue
		var side_s := minf(r.size.x, r.size.y) * z
		var u := n if side_s >= 12.0 * n else 1                # small on screen: the thinnest line
		var t := u * px
		var k := items[i + 1]
		if not is_public(k):
			_hatch(hatch, r.grow(-t), 6.0 * t)
		frames.append([r, k, t, side_s])
	if not hatch.is_empty():
		draw_multiline(hatch, Color(P.INK, HATCH_A), n * px)
	for f in frames:
		if is_public(int(f[1])):
			_public(f[0], f[2], f[3])
		else:
			_private(f[0], maxi(int(f[1]), 0), f[2], f[3])   # a company's: the plain grey frame, no family's colour

## Diagonal hatch segments (x + y = c, every step art px) clipped to r.
func _hatch(out: PackedVector2Array, r: Rect2, step: float) -> void:
	if r.size.x <= 0.0 or r.size.y <= 0.0:
		return
	var x0 := r.position.x
	var y0 := r.position.y
	var x1 := r.end.x
	var y1 := r.end.y
	var c := x0 + y0 + step * 0.5
	while c < x1 + y1:
		var xa := maxf(x0, c - y1)
		var xb := minf(x1, c - y0)
		if xb > xa:
			out.append(Vector2(xa, c - xa))
			out.append(Vector2(xb, c - xb))
		c += step

## A ring of thickness th just inside r.
func _ring(r: Rect2, th: float, col: Color) -> void:
	draw_rect(Rect2(r.position.x, r.position.y, r.size.x, th), col)
	draw_rect(Rect2(r.position.x, r.end.y - th, r.size.x, th), col)
	draw_rect(Rect2(r.position.x, r.position.y + th, th, r.size.y - 2.0 * th), col)
	draw_rect(Rect2(r.end.x - th, r.position.y + th, th, r.size.y - 2.0 * th), col)

## A rect at (x, y) inward from one corner of r (sx / sy: +1 = the left / top corner, -1 = the right / bottom).
func _cr(r: Rect2, sx: int, sy: int, x: float, y: float, w: float, h: float, col: Color) -> void:
	var ox := r.position.x + x if sx > 0 else r.end.x - x - w
	var oy := r.position.y + y if sy > 0 else r.end.y - y - h
	draw_rect(Rect2(ox, oy, w, h), col)

## Public: ink | brass | ink frame, heavy brass corner brackets on ink.
func _public(r: Rect2, t: float, side_s: float) -> void:
	if side_s < 20.0:                         # tiny on screen: ink + brass, no brackets
		_ring(r, t, P.INK)
		_ring(r.grow(-t), t, OwnMarks.PUBLIC_LINE_COLOR)
		return
	_ring(r, t, P.INK)
	_ring(r.grow(-t), 2.0 * t, OwnMarks.PUBLIC_LINE_COLOR)
	_ring(r.grow(-3.0 * t), t, Color(P.INK, 0.55))
	var arm := clampf(minf(r.size.x, r.size.y) * 0.3, 6.0 * t, 12.0 * t)
	for sx in [1, -1]:
		for sy in [1, -1]:
			_cr(r, sx, sy, 0.0, 0.0, arm, 6.0 * t, P.INK)
			_cr(r, sx, sy, 0.0, 0.0, 6.0 * t, arm, P.INK)
			_cr(r, sx, sy, t, t, arm - 2.0 * t, 4.0 * t, P.BRASS[3])
			_cr(r, sx, sy, t, t, 4.0 * t, arm - 2.0 * t, P.BRASS[3])
			_cr(r, sx, sy, t, 4.0 * t, arm - 2.0 * t, t, P.BRASS[2])    # a shaded lower lip on each arm
			_cr(r, sx, sy, 4.0 * t, 5.0 * t, t, arm - 6.0 * t, P.BRASS[2])

## Private: a dashed frame (ink under, the family's colour on top) starting at every corner. Gone family: grey.
func _private(r: Rect2, k: int, t: float, side_s: float) -> void:
	var col: Color = CitArt.color(k).lerp(P.STONE[2], 0.1) if k > 0 else P.STONE[2]
	var small := side_s < 20.0
	var dash := (5.0 if small else 8.0) * t     # long dashes: read as a border at 0.5x, not as specks (shots 12-09)
	var th := (3.0 if small else 5.0) * t
	for pass_ in 2:
		var c: Color = P.INK if pass_ == 0 else col
		var g := 0.0 if pass_ == 0 else t
		for side in 4:
			var horiz := side < 2
			var length := r.size.x if horiz else r.size.y
			var m := maxi(2, roundi((length + dash) / (dash * 2.0)))
			var stepd := (length - dash) / float(m - 1)
			for j in m:
				var a := j * stepd
				var rr: Rect2
				match side:
					0: rr = Rect2(r.position.x + a, r.position.y, dash, th)
					1: rr = Rect2(r.position.x + a, r.end.y - th, dash, th)
					2: rr = Rect2(r.position.x, r.position.y + a, th, dash)
					_: rr = Rect2(r.end.x - th, r.position.y + a, th, dash)
				draw_rect(rr.grow(-g), c)
