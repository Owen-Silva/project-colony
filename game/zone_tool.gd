extends RefCounted
## Lane own-levers (2026-12-23): the thinking behind Command mode's zone tool (game/command_mode.gd holds the buttons and
## the drag). View only: it works out what a drag may paint and says it in words; the paint itself is econ_zone_paint.
## The sim leaves out open sea itself (Zoning.sea_in, asked here too for the drawing) but lets a town paint any land, so
## leaving out another player's is done here, on the screen.

const Defs = preload("res://sim/defs.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Charter = preload("res://sim/charter.gd")
const Outposts = preload("res://sim/outposts.gd")
const AreaStyle = preload("res://game/area_style.gd")
const DistrictLayer = preload("res://game/district_layer.gd")
const MeView = preload("res://game/me_view.gd")
const EconUi = preload("res://ui/econ/econ_ui.gd")
const Zoning = preload("res://sim/econ/zoning.gd")

const Z_OF := {"zone_homes": DE.Z_RES, "zone_shops": DE.Z_COM, "zone_workshops": DE.Z_IND, "zone_farms": DE.Z_FARM}
## Who a painted kind is for (DE.SECTORS, by zone).
const WHO := {"zone_homes": "companies that build homes", "zone_shops": "shops, bakeries, taverns and other stores",
	"zone_workshops": "mines, mills and workshops", "zone_farms": "farms, ranches and food gatherers"}
const TIP := "Zones: choose where new companies may build.\nPaint land for homes, shops, workshops or farms, or clear it again.\nOnce you paint a kind, new companies of that kind only start on free 3x3 lots inside it.\nA kind you never paint can start anywhere."

static func open_for(c) -> bool:
	return c != null and Charter.chartered(c)

## Zone number a tool paints (clear = DE.Z_NONE).
static func z_of(kind: String) -> int:
	return int(Z_OF.get(kind, DE.Z_NONE))

static func tip(kind: String) -> String:
	if kind == AreaStyle.ZONE_CLEAR:
		return "Clear: drag to take the paint away.\nWith none of a kind left, new companies of that kind can start anywhere again.\nCompanies already there stay."
	return "%s: drag to paint land for %s.\nNew ones then only start on free 3x3 lots inside this paint.\nWith no free lot left, no new one starts." % [AreaStyle.name_of(kind), WHO[kind]]

static func drag_words(kind: String) -> String:
	if kind == AreaStyle.ZONE_CLEAR:
		return "take the paint away"
	return "paint land for %s  New ones then only start on free 3x3 lots inside it" % WHO[kind]

## A colony's painted zones, tile key -> DE.Z_*. Read only.
static func painted(c) -> Dictionary:
	var econ = c.get("econ") if c != null else null
	var z = econ.get("zoning") if econ != null else null
	return z._zone if z != null else {}

## The same by zone: DE.Z_* -> {tile key: 1}.
static func split(all: Dictionary) -> Dictionary:
	var out := {}
	for k in all:
		var z := int(all[k])
		if not out.has(z):
			out[z] = {}
		out[z][k] = 1
	return out

## Does the circle or square of radius `rad` round `c` reach the box [x0, y0, w, h, ..]? (May say yes a little early.)
static func _near(c: Vector2i, rad: int, r: Array) -> bool:
	var w := int(r[2])
	var h := int(r[3])
	return absi(Defs.wrap_dx(c.x, int(r[0]) + w / 2)) <= rad + w / 2 + 1 and absi(c.y - int(r[1]) - h / 2) <= rad + h / 2 + 1

## Could any tile of the box be another player's? Keeps a drag at home, and every drag in a world of one, cheap.
static func others_near(sim, me: int, r: Array) -> bool:
	if sim.players.size() < 2:
		return false
	for p in sim.players:
		if int(p.pid) == me or p.colony == null:
			continue
		if _near(p.colony.home, Defs.COLONY_RADIUS, r):
			return true
		for e in Outposts.claims_of(p.colony):
			if _near(e.c, int(e.r), r):
				return true
	return false

## What painting z over the box does: {change: tiles that turn, allowed: tiles I may paint, refused: {tile key: 1} of
## another player's land, who: that player (-1 = nobody), sea: {tile key: 1} of open sea in the box,
## boxes: Rect2i to send, x may run past the seam; none when no tile would turn}.
static func plan(sim, me: int, c, r: Array, z: int) -> Dictionary:
	var now := painted(c)
	var x0 := int(r[0])
	var y0 := maxi(int(r[1]), 0)
	var y1 := mini(int(r[1]) + int(r[3]), Defs.WORLD_H)
	var ask := others_near(sim, me, r)
	var sea: Dictionary = Zoning.sea_in(sim.world, x0, y0, int(r[2]), y1 - y0) if z != DE.Z_NONE else {}
	var ok := {}
	var refused := {}
	var who := -1
	var allowed := 0
	var change := 0
	for y in range(y0, y1):
		for x in range(x0, x0 + int(r[2])):
			var key := Defs.tkey(x, y)
			if sea.has(key):
				continue
			if ask:
				var own := Outposts.land_owner(sim, Vector2i(x, y))
				if own >= 0 and own != me:
					refused[key] = 1
					who = own
					continue
				ok[key] = 1
			allowed += 1
			if int(now.get(key, DE.Z_NONE)) != z:
				change += 1
	var boxes: Array = []
	if change > 0 and refused.is_empty():
		boxes.append(Rect2i(x0, y0, int(r[2]), y1 - y0))
	elif change > 0:
		var sh := DistrictLayer.shape(ok)
		for b: Rect2 in sh.rects:
			boxes.append(Rect2i(Vector2i(b.position) + sh.at, Vector2i(b.size)))
	return {"change": change, "allowed": allowed, "refused": refused, "who": who, "sea": sea, "boxes": boxes}

static func _land(sim, who: int) -> String:
	return "%s's land" % MeView.label(sim, who)

## The words on the box while it is dragged.
static func tag(sim, pl: Dictionary, kind: String) -> String:
	if int(pl.allowed) == 0:
		if int(pl.who) >= 0:
			return "%s: you can't zone here" % _land(sim, int(pl.who))
		return "Nothing here" if pl.sea.is_empty() else "Open sea: you can't zone here"
	var n := int(pl.change)
	var what := "%s %s" % [EconUi.num(n), "tile" if n == 1 else "tiles"]
	if n == 0:
		what = "nothing to clear" if kind == AreaStyle.ZONE_CLEAR else "already painted"
	var no := PackedStringArray()
	if not pl.refused.is_empty():
		no.append(_land(sim, int(pl.who)))
	if not pl.sea.is_empty():
		no.append("the sea")
	return "%s: %s%s" % [AreaStyle.name_of(kind), what, "" if no.is_empty() else ", not on " + " or ".join(no)]

## What to say once the button is let go; "" = it did just what the box said.
static func after(sim, pl: Dictionary, kind: String) -> String:
	if not pl.refused.is_empty():
		if int(pl.change) == 0:
			return "That is %s. You can't zone there." % _land(sim, int(pl.who))
		return "%s was left out. You can't zone there." % _land(sim, int(pl.who))
	if int(pl.allowed) == 0 and not pl.sea.is_empty():
		return Zoning.SEA_ONLY
	if int(pl.change) == 0:
		return "Nothing is painted there." if kind == AreaStyle.ZONE_CLEAR else "That land is already painted for %s." % AreaStyle.name_of(kind).to_lower()
	return ""
