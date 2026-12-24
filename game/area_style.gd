extends RefCounted
## Work area look (lane command, 2026-12-05): one place for the colour, icon and name of each area kind, so the
## area overlay (game/selection_layer.gd), the command-mode toolbar (game/command_mode.gd) and the area menu
## (ui/area_menu.gd) always agree. Kinds come from sim/orders.gd (Orders.KINDS).

const P = preload("res://game/art/palette.gd")
const Art = preload("res://game/art/art.gd")

const KINDS := ["chop", "mine", "gather", "clear"]          # toolbar order (keys Z X F K in command mode)
const NAMES := {"chop": "Chop", "mine": "Mine", "gather": "Gather", "clear": "Clear all", "stumps": "Dig stumps"}   # (stumps: sim-made, no toolbar key)
## Dashes / fills: leaf green, stone blue-grey, berry pink, brass (the old work-area colour).
const COLOR := {"chop": P.LEAF[3], "mine": P.STONE[3], "gather": P.BERRY[3], "clear": P.BRASS[3], "stumps": P.LEAF[2]}
## Art set icon per kind (what the area yields); "clear" has none in the set: icon() draws one.
const ICON := {"chop": "icon/logs", "mine": "icon/stone", "gather": "icon/food", "stumps": "icon/logs"}
const PRIO_NAMES := ["Low", "Normal", "High"]
## Lane qol-zones: command mode's erase tool (not an area kind: its drag removes areas). Red, a code-drawn X.
const ERASE := "erase"
const ERASE_NAME := "Erase"
const ERASE_COLOR := P.CLOTH_RED[2]
## Lane tower2: command mode's tower district tool (not an area kind either: its drag paints town land). The blue of
## the tint, the map and the button all come from here; the light step is the edge line.
const DISTRICT := "district"
const DISTRICT_NAME := "Tower district"
const DISTRICT_COLOR := P.TEAL[2]
const DISTRICT_EDGE := P.TEAL[4]
## Lane own-levers: command mode's zone tool (not area kinds: a drag paints my town's land for one kind of company, or
## clears it). ZONES is the card's button; the kinds sit in their own row. The four colours are the tint, the box and
## the button's foot; none is the district's blue or the eraser's red.
const ZONES := "zones"
const ZONE_CLEAR := "zone_clear"
const ZONE_KINDS := ["zone_homes", "zone_shops", "zone_workshops", "zone_farms", ZONE_CLEAR]
const ZONE_NAMES := {"zone_homes": "Homes", "zone_shops": "Shops", "zone_workshops": "Workshops", "zone_farms": "Farms",
	ZONE_CLEAR: "Clear"}
const ZONE_COLOR := {"zone_homes": P.BERRY[3], "zone_shops": P.STALKER[3], "zone_workshops": P.FIRE[2],
	"zone_farms": P.WHEAT[3], ZONE_CLEAR: P.CANVAS[1]}
const ZONE_EDGE := {"zone_homes": P.FLOWER[1], "zone_shops": P.WOOL[1], "zone_workshops": P.FIRE[3],
	"zone_farms": P.FIRE[4], ZONE_CLEAR: P.CANVAS[3]}
const ZONE_ICON := {"zone_homes": "icon/house", "zone_shops": "icon/bakery", "zone_workshops": "icon/sawmill",
	"zone_farms": "icon/wheat"}

static var _icons := {}

static func is_zone(kind: String) -> bool:
	return ZONE_NAMES.has(kind)

static func color(kind: String) -> Color:
	if is_zone(kind):
		return ZONE_COLOR[kind]
	if kind == ERASE:
		return ERASE_COLOR
	if kind == DISTRICT:
		return DISTRICT_COLOR
	return COLOR.get(kind, P.BRASS[3])

static func name_of(kind: String) -> String:
	if is_zone(kind):
		return ZONE_NAMES[kind]
	if kind == ERASE:
		return ERASE_NAME
	if kind == DISTRICT:
		return DISTRICT_NAME
	return String(NAMES.get(kind, "Work"))

## The kind's icon (cached). Falls back to a code-drawn brass star when the art set has no such name.
static func icon(kind: String) -> Texture2D:
	if _icons.has(kind):
		return _icons[kind]
	var tex: Texture2D = null
	if kind == ERASE or kind == DISTRICT:
		tex = _cross() if kind == ERASE else _towers()
		_icons[kind] = tex
		return tex
	if kind == ZONES or kind == ZONE_CLEAR:
		tex = _plots() if kind == ZONES else _cross()
		_icons[kind] = tex
		return tex
	var set = Art.get_set()
	var pic := String(ICON.get(kind, ZONE_ICON.get(kind, "")))
	if pic != "" and set != null and set.has(pic):
		tex = set.tex(pic)
	if tex == null:
		tex = _star()
	_icons[kind] = tex
	return tex

## Lane qol-zones: 12 x 12 red X with an ink edge (the erase tool's icon).
static func _cross() -> Texture2D:
	var img := Image.create_empty(12, 12, false, Image.FORMAT_RGBA8)
	for y in 12:
		for x in 12:
			var d := minf(absf(float(x - y)), absf(float(x + y - 11)))   # distance to either diagonal
			if x < 1 or y < 1 or x > 10 or y > 10:
				if d <= 0.5:
					img.set_pixel(x, y, P.INK)
			elif d <= 1.0:
				img.set_pixel(x, y, P.CLOTH_RED[3] if y < 6 else P.CLOTH_RED[2])
			elif d <= 2.0:
				img.set_pixel(x, y, P.INK)
	return ImageTexture.create_from_image(img)

## Lane tower2: 12 x 12, two towers on a street line with lit windows and an ink edge (the tower district tool's icon).
static func _towers() -> Texture2D:
	var img := Image.create_empty(12, 12, false, Image.FORMAT_RGBA8)
	for r: Rect2i in [Rect2i(1, 4, 5, 8), Rect2i(5, 0, 6, 12)]:
		img.fill_rect(r, P.INK)
		img.fill_rect(Rect2i(r.position + Vector2i.ONE, r.size - Vector2i(2, 2)), P.TEAL[2])
		img.fill_rect(Rect2i(r.position + Vector2i.ONE, Vector2i(1, r.size.y - 2)), P.TEAL[3])
	for w: Vector2i in [Vector2i(3, 6), Vector2i(3, 8), Vector2i(8, 2), Vector2i(8, 4), Vector2i(8, 6), Vector2i(8, 8)]:
		img.set_pixelv(w, P.FIRE[4])
	return ImageTexture.create_from_image(img)

## Lane own-levers: 12 x 12, four painted plots with an ink edge (the Zones button's icon).
static func _plots() -> Texture2D:
	var img := Image.create_empty(12, 12, false, Image.FORMAT_RGBA8)
	img.fill(P.INK)
	for i in 4:
		var kind: String = ZONE_KINDS[i]
		var at := Vector2i(1 + 5 * (i % 2), 1 + 5 * (i / 2))
		img.fill_rect(Rect2i(at, Vector2i(5, 5)), P.INK)
		img.fill_rect(Rect2i(at, Vector2i(4, 4) + Vector2i(i % 2, i / 2)), ZONE_COLOR[kind])
	return ImageTexture.create_from_image(img)

## 12 x 12 brass four-point star on ink ("everything": the Clear all icon).
static func _star() -> Texture2D:
	var img := Image.create_empty(12, 12, false, Image.FORMAT_RGBA8)
	for y in 12:
		for x in 12:
			var dx := absf(x + 0.5 - 6.0)
			var dy := absf(y + 0.5 - 6.0)
			var d := dx + dy + minf(dx, dy) * 1.6
			if d <= 4.6:
				img.set_pixel(x, y, P.BRASS[4] if x + y < 11 else P.BRASS[3])
			elif d <= 6.4:
				img.set_pixel(x, y, P.INK)
	return ImageTexture.create_from_image(img)
