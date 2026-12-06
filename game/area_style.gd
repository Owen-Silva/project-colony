extends RefCounted
## Work area look (lane command, 2026-12-05): one place for the colour, icon and name of each area kind, so the
## area overlay (game/selection_layer.gd), the command-mode toolbar (game/command_mode.gd) and the area menu
## (ui/area_menu.gd) always agree. Kinds come from sim/orders.gd (Orders.KINDS).

const P = preload("res://game/art/palette.gd")
const Art = preload("res://game/art/art.gd")

const KINDS := ["chop", "mine", "gather", "clear"]          # toolbar order (keys Z X F K in command mode)
const NAMES := {"chop": "Chop", "mine": "Mine", "gather": "Gather", "clear": "Clear all"}
## Dashes / fills: leaf green, stone blue-grey, berry pink, brass (the old work-area colour).
const COLOR := {"chop": P.LEAF[3], "mine": P.STONE[3], "gather": P.BERRY[3], "clear": P.BRASS[3]}
## Art set icon per kind (what the area yields); "clear" has none in the set: icon() draws one.
const ICON := {"chop": "icon/logs", "mine": "icon/stone", "gather": "icon/food"}
const PRIO_NAMES := ["Low", "Normal", "High"]

static var _icons := {}

static func color(kind: String) -> Color:
	return COLOR.get(kind, P.BRASS[3])

static func name_of(kind: String) -> String:
	return String(NAMES.get(kind, "Work"))

## The kind's icon (cached). Falls back to a code-drawn brass star when the art set has no such name.
static func icon(kind: String) -> Texture2D:
	if _icons.has(kind):
		return _icons[kind]
	var tex: Texture2D = null
	var set = Art.get_set()
	if ICON.has(kind) and set != null and set.has(ICON[kind]):
		tex = set.tex(ICON[kind])
	if tex == null:
		tex = _star()
	_icons[kind] = tex
	return tex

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
